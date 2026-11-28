"""Orquestra o pipeline: separar → analisar → planejar → validar → renderizar."""
from __future__ import annotations

import argparse
import json
import os
import sys
from pathlib import Path

import soundfile as sf

from .analise import AnaliseError, analisar, analisar_com_cache
from .critica import analisar_render
from .dominio import Analise, Plano
from .midi import exportar_midi
from .planejamento import (
    ESTILOS,
    IDS_MODELOS_GEMINI,
    NIVEIS_THINKING,
    ErroAntigravity,
    PlanejadorAntigravity,
    PlanejadorPorRegras,
    PlanoInvalido,
    tem_chave_gemini,
)
from .render import MarcoDoRemix, Renderizador
from .separacao import PastaDeStems, SeparadorDemucs, SeparadorUVR
from .sintese import SR
from .validacao import validar_plano

MODELO_PADRAO = os.environ.get("REMIX_MODELO", "")


def main(argv: list[str] | None = None) -> int:
    args = _argumentos().parse_args(argv)
    musica = Path(args.musica)
    if not musica.is_file():
        print(f"Arquivo de áudio não encontrado: {musica}", file=sys.stderr)
        return 1
    if args.plano and not Path(args.plano).is_file():
        print(f"Arquivo de plano não encontrado: {args.plano}", file=sys.stderr)
        return 1
    if args.stems and not Path(args.stems).is_dir():
        print(f"Pasta de stems não encontrada: {args.stems}", file=sys.stderr)
        return 1
    if args.samples and not Path(args.samples).is_dir():
        print(f"Pasta de samples não encontrada: {args.samples}", file=sys.stderr)
        return 1

    saida = Path(args.saida)
    saida.parent.mkdir(parents=True, exist_ok=True)
    if args.salvar_plano:
        Path(args.salvar_plano).parent.mkdir(parents=True, exist_ok=True)
    pasta_exportar_stems = Path(args.exportar_stems) if args.exportar_stems else None
    if pasta_exportar_stems:
        pasta_exportar_stems.mkdir(parents=True, exist_ok=True)
    caminho_midi = Path(args.exportar_midi) if args.exportar_midi else None
    if caminho_midi:
        caminho_midi.parent.mkdir(parents=True, exist_ok=True)

    try:
        if args.stems:
            separador = PastaDeStems(Path(args.stems))
        elif args.separador == "uvr":
            separador = SeparadorUVR(Path(args.cache))
        else:
            separador = SeparadorDemucs(Path(args.cache))
        stems = separador.separar(musica)
    except FileNotFoundError as erro:
        print(erro, file=sys.stderr)
        return 1

    print("Analisando...")
    base = next((stems.caminho(n) for n in ("bass", "instrumental") if stems.tem(n)), None)
    harmonia = next((stems.caminho(n) for n in ("other", "instrumental") if stems.tem(n)), None)
    try:
        if args.sem_cache_analise:
            analise = analisar(musica, stems.caminho("vocals"), base, harmonia)
            em_cache = False
        else:
            analise, em_cache = analisar_com_cache(Path(args.cache), musica, stems.caminho("vocals"), base, harmonia)
    except AnaliseError as erro:
        print(f"Falha na análise: {erro}", file=sys.stderr)
        return 1
    if em_cache:
        print("  (análise carregada do cache)")
    _imprimir_analise(analise)

    stems_disponiveis = stems.disponiveis()
    try:
        dados, planejador_llm, nome_modelo = _obter_plano(args, analise, stems_disponiveis)
    except (PlanoInvalido, ErroAntigravity, json.JSONDecodeError, ValueError, RuntimeError) as erro:
        print(erro, file=sys.stderr)
        return 1

    resultado = validar_plano(dados, analise, stems_disponiveis=stems_disponiveis)
    for aviso in resultado.avisos:
        print(f"  aviso: {aviso}")
    if not resultado.ok:
        print("Plano inválido:\n- " + "\n- ".join(resultado.erros), file=sys.stderr)
        return 1
    plano_completo = Plano.de_dict(dados)
    try:
        plano = plano_completo.filtrar_secoes(args.secoes) if args.secoes else plano_completo
    except ValueError as erro:
        print(erro, file=sys.stderr)
        return 1
    if plano.justificativa:
        print(f"\nIdeia do arranjo: {plano.justificativa}")
    if args.secoes:
        print(f"  (preview parcial: {len(plano.secoes)}/{len(plano_completo.secoes)} seções — "
              + ", ".join(s.nome for s in plano.secoes) + ")")

    print("\nRenderizando...")
    audio_stems = {"vocal": stems.carregar("vocals", SR)}
    if stems.tem("drums"):
        audio_stems["bateria"] = stems.carregar("drums", SR)
    if any(s.harmonia_original for s in plano.secoes) or (args.revisar and planejador_llm is not None):
        harm = stems.carregar_harmonia(SR)
        if harm is not None:
            audio_stems["harmonia"] = harm
    renderizador = Renderizador(analise, audio_stems, pasta_samples=Path(args.samples) if args.samples else None)
    render = renderizador.renderizar_com_buses(plano)

    if args.relatorio or args.revisar:
        relatorio = analisar_render(render, plano, analise, SR)
        print("\n" + relatorio.resumo_texto())
        if args.revisar and not relatorio.ok:
            if planejador_llm is None:
                print("  (aviso: --revisar requer um planejador LLM; mantendo render inicial)")
            else:
                print(f"\nRevisando plano com {nome_modelo} a partir do relatório...")
                try:
                    dados_rev = planejador_llm.revisar(
                        analise, args.pedido, dados, relatorio.para_dict(), stems_disponiveis=stems_disponiveis
                    )
                except (PlanoInvalido, ErroAntigravity, RuntimeError) as erro:
                    print(f"  aviso: revisão falhou ({erro}); mantendo render inicial.", file=sys.stderr)
                else:
                    res_rev = validar_plano(dados_rev, analise, stems_disponiveis=stems_disponiveis)
                    if res_rev.ok:
                        dados = dados_rev
                        plano_completo = Plano.de_dict(dados)
                        plano = plano_completo.filtrar_secoes(args.secoes) if args.secoes else plano_completo
                        if plano.justificativa:
                            print(f"\nIdeia revisada: {plano.justificativa}")
                        print("\nRe-renderizando plano revisado...")
                        render = renderizador.renderizar_com_buses(plano)
                        print("\n" + analisar_render(render, plano, analise, SR).resumo_texto())

    if args.salvar_plano:
        Path(args.salvar_plano).write_text(json.dumps(dados, ensure_ascii=False, indent=2))
    sf.write(saida, render.audio.T, SR, subtype="PCM_24")
    if pasta_exportar_stems:
        for nome, bus in sorted(render.buses.items()):
            sf.write(pasta_exportar_stems / f"{nome}.wav", bus.T, SR, subtype="PCM_24")
        print(f"  stems do remix salvos em {pasta_exportar_stems} ({', '.join(sorted(render.buses))})")
    if caminho_midi:
        exportar_midi(plano, analise, caminho_midi)
        print(f"  MIDI salvo em {caminho_midi}")
    _imprimir_marcos(render.marcos, plano)
    print(f"\nRemix salvo em {saida} ({render.audio.shape[1] / SR:.0f} s)")
    return 0


def _obter_plano(args, analise: Analise, stems_disponiveis: set[str]) -> tuple[dict, PlanejadorAntigravity | None, str]:
    if args.plano:
        print(f"\nUsando o plano de {args.plano}")
        try:
            return json.loads(Path(args.plano).read_text()), None, ""
        except json.JSONDecodeError as erro:
            raise json.JSONDecodeError(f"JSON inválido em {args.plano}: {erro.msg}", erro.doc, erro.pos) from erro

    planejador = args.planejador
    if planejador == "auto":
        planejador = "gemini" if tem_chave_gemini() else "regras"

    if planejador == "regras":
        print(f"\nPlanejando com o preset '{args.estilo}'...")
        return PlanejadorPorRegras(bpm_alvo=args.bpm, estilo=args.estilo).planejar(
            analise, stems_disponiveis=stems_disponiveis
        ), None, ""

    llm = PlanejadorAntigravity(modelo=args.modelo or None, thinking_level=args.thinking or None)
    print(f"\nPedindo o plano ao Antigravity SDK ({llm.rotulo_modelo})...")
    return llm.planejar(analise, args.pedido, stems_disponiveis=stems_disponiveis), llm, llm.rotulo_modelo


def _imprimir_analise(analise: Analise) -> None:
    t = analise.tonalidade
    print(f"  {analise.bpm:.1f} BPM · {t.nome} ({t.camelot}) · {analise.n_compassos} compassos")
    for s in analise.secoes:
        inicio = analise.inicios_compasso[s.compasso_inicio]
        print(f"  {s.id:>3} [{s.rotulo}] {inicio:6.1f}s  {s.compassos:>2} comp.  "
              f"energia {s.energia:.2f}  vocal {s.vocal:.0%}")


def _imprimir_marcos(marcos: list[MarcoDoRemix], plano: Plano) -> None:
    print(f"  {plano.bpm:g} BPM · {plano.total_compassos} compassos")
    for m in marcos:
        print(f"  {m.inicio_s:6.1f}s  {m.nome:<8} {m.compassos:>2} comp.  fonte {m.fonte:<3}  vocal {m.vocal}")


def _argumentos() -> argparse.ArgumentParser:
    p = argparse.ArgumentParser(prog="remixer", description="Remix automático com um LLM como produtor.")
    p.add_argument("musica", help="arquivo de áudio da música original (mp3, wav, flac...)")
    p.add_argument("--saida", default="remix.wav")
    p.add_argument("--pedido", default="remix house, 124 BPM, drop forte no refrão",
                   help="o que você quer do remix, em linguagem natural (usado pelo LLM)")
    p.add_argument("--planejador", choices=("auto", "gemini", "regras"), default="auto",
                   help="auto usa Gemini via Antigravity SDK se GEMINI_API_KEY estiver configurada")
    p.add_argument("--modelo", default=MODELO_PADRAO,
                   help="modelo Gemini moderno (ex.: " + ", ".join(IDS_MODELOS_GEMINI[:4]) + "; vazio = padrão SDK)")
    p.add_argument("--thinking", choices=NIVEIS_THINKING, default=None,
                   help="nível de raciocínio do modelo Gemini (minimal, low, medium, high, xhigh)")
    p.add_argument("--estilo", choices=ESTILOS, default="house",
                   help="preset do planejador por regras (house, brazilian_bass, piano_house, big_room, funk, garage)")
    p.add_argument("--bpm", type=float, default=124.0, help="BPM alvo do planejador por regras")
    p.add_argument("--plano", help="usa um plano JSON pronto (pula o planejador)")
    p.add_argument("--secoes", help="preview parcial: renderiza só as seções escolhidas (ex.: 'build,drop' ou '2,3')")
    p.add_argument("--salvar-plano", help="salva o plano gerado em JSON para editar ou reaproveitar")
    p.add_argument("--exportar-stems", help="salva os stems individuais do remix (vocal, bateria, baixo, sintes, fx...) nessa pasta")
    p.add_argument("--exportar-midi", help="exporta o arranjo (bateria, baixo, sintes, chops e marcadores) como arquivo .mid")
    p.add_argument("--relatorio", action="store_true",
                   help="imprime relatório objetivo pós-render (LUFS por seção, relação voz/base, choques)")
    p.add_argument("--revisar", action="store_true",
                   help="loop de crítica: devolve o relatório pós-render ao LLM para revisar problemas e re-renderizar")
    p.add_argument("--separador", choices=("demucs", "uvr"), default="demucs",
                   help="demucs separa 4 stems; uvr (audio-separator, MDX-Net) dá um vocal mais limpo, sem bateria")
    p.add_argument("--stems", help="pasta com vocals.wav (e drums/bass/other/instrumental.wav, opcionais) já separados")
    p.add_argument("--cache", default=".stems", help="onde os stems, análises e modelos ficam guardados")
    p.add_argument("--sem-cache-analise", action="store_true",
                   help="ignora o cache de análise em disco e recalcula do zero")
    p.add_argument("--samples", help="pasta com kick.wav, clap.wav, hat.wav e perc.wav para substituir os sintetizados")
    return p
