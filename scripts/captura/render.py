"""Tarefa 2.7: render, crítica e MIDI.

Para a música sintética (versionado): cada plano de teste (`planos.py`: os 6 estilos das regras e dois planos que
exercitam todos os campos) é renderizado e resumido: comprimento, `fim_musical`, marcos, LUFS por bus e por seção,
RMS por compasso do master, energia por oitava em cada seção, `para_dict` da crítica, as métricas brutas no formato
`metricas` do `render.json` (Modelo 4) e as posições dos cortes do vocal. Mais os bytes de `exportar_midi`.

Para as músicas reais (local): os planos dos jobs de 27/11 com a análise real, o WAV completo (PCM_24, como a GUI
grava) e a comparação com o `remix.wav` e o `arranjo.mid` que o job gravou.

O render é um só caminho de código: a instrumentação só registra argumentos e resultados de `_recortar` e
`_resolver_sobreposicoes`; um render sem ela dá o mesmo SHA-256 do master (conferido).
"""
from __future__ import annotations

import json
from dataclasses import asdict
from pathlib import Path

import numpy as np
import pyloudnorm as pyln
import soundfile as sf

from remixer import analise as A
from remixer import critica as K
from remixer import render as R
from remixer.dominio import Analise, Plano
from remixer.midi import exportar_midi
from remixer.separacao import Stems
from remixer.validacao import validar_plano

from . import base, planos

GRUPO = "render"
DESCRICAO = "render de cada plano de teste, crítica, métricas brutas, cortes do vocal e MIDI"

SR = R.SR
BANDAS_HZ = (20, 40, 80, 160, 320, 640, 1280, 2560, 5120, 10240, 20480)  # 10 oitavas
RAIZ = base.RAIZ


def _energia_por_oitava(trecho: np.ndarray) -> list[float | None]:
    x = trecho.mean(axis=0).astype(np.float64)
    if len(x) < 64:
        return [None] * (len(BANDAS_HZ) - 1)
    potencia = np.abs(np.fft.rfft(x)) ** 2 / len(x)
    freqs = np.fft.rfftfreq(len(x), 1 / SR)
    return [float(10 * np.log10(potencia[(freqs >= a) & (freqs < b)].sum() + 1e-20)) for a, b in zip(BANDAS_HZ[:-1], BANDAS_HZ[1:])]


def _carregar_audio(stems: Stems, plano: Plano) -> dict[str, np.ndarray]:
    audio = {"vocal": stems.carregar("vocals", SR)}
    if stems.tem("drums"):
        audio["bateria"] = stems.carregar("drums", SR)
    if any(s.harmonia_original for s in plano.secoes):
        harmonia = stems.carregar_harmonia(SR)
        if harmonia is not None:
            audio["harmonia"] = harmonia
    return audio


def _resumo_do_render(plano_dict: dict, plano: Plano, analise: Analise, resultado, relatorio, reg: base.Registrador) -> dict:
    grade = R._Grade(plano.bpm, SR, plano.swing)
    master = resultado.audio
    fim = resultado.fim_musical
    medidor = pyln.Meter(SR)
    secoes = []
    inicio = 0
    for secao in plano.secoes:
        a, b = grade.amostra(inicio), min(grade.amostra(inicio + secao.compassos), master.shape[1])
        secoes.append({
            "nome": secao.nome, "inicio_amostra": a, "fim_amostra": b,
            "lufs_mix": K._medir_lufs(medidor, master[:, a:b], SR),
            "lufs_por_bus": {nome: K._medir_lufs(medidor, bus[:, a:b], SR) for nome, bus in resultado.buses.items()},
            "energia_por_oitava_db": _energia_por_oitava(master[:, a:b]),
        })
        inicio += secao.compassos
    compassos = [(grade.amostra(k), grade.amostra(k + 1)) for k in range(plano.total_compassos)]
    cortes = [asdict(c.args[1]) if hasattr(c.args[1], "__dataclass_fields__") else repr(c.args[1])
              for c in reg.chamadas if c.nome.endswith("_recortar")]
    trechos = [[{"posicao": t.posicao, "inicio_som": t.inicio_som, "fim_som": t.fim_som, "picotado": bool(t.picotado),
                 "amostras_do_audio": int(t.audio.shape[1])} for t in c.resultado]
               for c in reg.chamadas if c.nome.endswith("_resolver_sobreposicoes")]
    return {
        "plano": plano_dict,
        "comprimento_amostras": int(master.shape[1]), "fim_musical": int(fim), "lufs_alvo": resultado.lufs_alvo,
        "taxa": SR, "marcos": [asdict(m) for m in resultado.marcos], "buses": sorted(resultado.buses),
        "lufs_integrado_por_bus": {nome: K._medir_lufs(medidor, bus[:, :fim], SR) for nome, bus in resultado.buses.items()},
        "secoes": secoes,
        "rms_por_compasso_do_master": [float(np.sqrt(np.mean(master[:, a:b].astype(np.float64) ** 2))) if b > a else 0.0 for a, b in compassos],
        "pico_do_master": float(np.max(np.abs(master))),
        "sha256_do_master_float32": base.sha256_array(master),
        # Modelo 4: números brutos; o arredondamento e os problemas ficam no julgarCritica (Swift)
        "metricas": {
            "lufs_integrado": relatorio.lufs_integrado, "pico_dbfs": relatorio.pico_dbfs,
            "secoes": [{"nome": s.nome, "compassos": s.compassos, "inicio_s": s.inicio_s, "fim_s": s.fim_s, "lufs_mix": s.lufs_mix,
                        "lufs_vocal": s.lufs_vocal, "lufs_base": s.lufs_base, "vocal_exposto_frac": s.vocal_exposto_frac}
                       for s in relatorio.secoes]},
        "critica": relatorio.para_dict(), "critica_resumo_texto": relatorio.resumo_texto(), "critica_ok": relatorio.ok,
        "cortes_do_vocal": {"recortar": cortes, "trechos_depois_de_resolver_sobreposicoes": trechos},
    }


def _renderizar(ctx: base.Contexto, nome: str, plano_dict: dict, analise: Analise, stems: Stems, *, pasta: str, versionado: bool,
                musica: str | None, gravar_wav: Path | None = None) -> dict:
    plano = Plano.de_dict(plano_dict)
    audio = _carregar_audio(stems, plano)
    reg = base.Registrador()
    with base.interceptar([(R, "_recortar"), (R, "_resolver_sobreposicoes")], reg):
        resultado = R.Renderizador(analise, audio).renderizar_com_buses(plano)
    relatorio = K.analisar_render(resultado, plano, analise, SR)
    resumo = _resumo_do_render(plano_dict, plano, analise, resultado, relatorio, reg)
    # Prova de que a instrumentação não muda o áudio: o mesmo plano sem embrulho dá o mesmo master.
    simples = R.Renderizador(analise, _carregar_audio(stems, plano)).renderizar_com_buses(plano)
    if base.sha256_array(simples.audio) != resumo["sha256_do_master_float32"]:
        raise base.ErroDeCaptura(f"{nome}: o render instrumentado difere do render simples.")
    resumo["confere_com_o_render_sem_embrulho"] = True
    ctx.json(f"{pasta}/{nome}.json", resumo, versionado=versionado, musica=musica, indentar=False,
             origem=f"remixer.render.Renderizador.renderizar_com_buses + critica.analisar_render ({nome})", tolerancia="render_lufs")
    if gravar_wav is not None:
        gravar_wav.parent.mkdir(parents=True, exist_ok=True)
        sf.write(gravar_wav, resultado.audio.T, SR, subtype="PCM_24")  # como a GUI grava o remix.wav
        ctx.registrar_existente(gravar_wav, origem=f"render completo de {nome}, PCM_24", tolerancia="informativo", versionado=False)
    print(f"  {nome}: {resumo['comprimento_amostras'] / SR:.1f} s, LUFS {relatorio.lufs_integrado:.2f}, problemas: {len(relatorio.problemas)}")
    return {"resumo": resumo, "audio": resultado.audio}


def _midi(ctx: base.Contexto, nome: str, plano_dict: dict, analise: Analise, *, pasta: str, versionado: bool, musica: str | None) -> bytes:
    destino = ctx.scratch / f"{nome}.mid"
    exportar_midi(Plano.de_dict(plano_dict), analise, destino)
    dados = destino.read_bytes()
    ctx.bytes_(f"{pasta}/{nome}.mid", dados, versionado=versionado, musica=musica,
               origem=f"remixer.midi.exportar_midi({nome})", tolerancia="bytes")
    return dados


def _planos_externos() -> dict[str, dict]:
    """Os planos de `exemplos/` e os dos jobs de 27/11: candidatos para a exportação de MIDI contra cada análise."""
    achados = {f"exemplos_{p.stem}": json.loads(p.read_text(encoding="utf-8")) for p in sorted((RAIZ / "exemplos").glob("*.json"))}
    for job in ("5be1a1ff214444f2", "e1358f4eed6c4985"):
        arquivo = RAIZ / ".stems" / "gui" / "jobs" / job / "plano.json"
        if arquivo.is_file():
            achados[f"gui_{job}"] = json.loads(arquivo.read_text(encoding="utf-8"))
    return achados


def rodar(ctx: base.Contexto) -> None:
    pasta = ctx.musica_sintetica()
    json_analise = ctx.versionado / "analise/sintetica-completa/analise.json"
    analise = Analise.de_dict(json.loads(json_analise.read_text(encoding="utf-8"))) if json_analise.is_file() else A.analisar(
        pasta / "musica_teste.wav", pasta / "stems" / "vocals.wav", pasta / "stems" / "bass.wav", pasta / "stems" / "other.wav")
    stems = Stems(pasta / "stems")
    de_teste = planos.planos_de_teste(analise)
    for nome, plano_dict in de_teste.items():
        _renderizar(ctx, nome, plano_dict, analise, stems, pasta="render/sintetica", versionado=True, musica=None)
        _midi(ctx, nome, plano_dict, analise, pasta="midi/sintetica", versionado=True, musica=None)

    externos = _planos_externos()
    compat: dict[str, list[str]] = {}
    for nome, plano_dict in externos.items():
        if validar_plano(plano_dict, analise, stems_disponiveis=set(planos.STEMS_SINTETICA)).ok:
            _midi(ctx, f"{nome}__sintetica", plano_dict, analise, pasta="midi/sintetica", versionado=True, musica=None)
            compat.setdefault(nome, []).append("sintetica")

    for musica in ctx.musicas_reais():
        arquivo = ctx.local / musica.chave / "analise" / "analise.json"
        if musica.pasta_stems is None or not arquivo.is_file():
            continue
        analise_real = Analise.de_dict(json.loads(arquivo.read_text(encoding="utf-8")))
        stems_reais = Stems(musica.pasta_stems)
        disponiveis = set(stems_reais.disponiveis())
        for nome, plano_dict in externos.items():
            if validar_plano(plano_dict, analise_real, stems_disponiveis=disponiveis).ok:
                _midi(ctx, f"{nome}__{musica.chave}", plano_dict, analise_real, pasta="midi", versionado=False, musica=musica.chave)
                compat.setdefault(nome, []).append(musica.chave)
        if musica.job_gui is None:
            continue
        job = RAIZ / ".stems" / "gui" / "jobs" / musica.job_gui
        plano_dict = json.loads((job / "plano.json").read_text(encoding="utf-8"))
        wav = ctx.local / musica.chave / "render" / "remix_captura.wav"
        r = _renderizar(ctx, f"job_{musica.job_gui}", plano_dict, analise_real, stems_reais, pasta="render", versionado=False,
                        musica=musica.chave, gravar_wav=wav)
        # O mesmo plano com a mesma análise e os mesmos stems tem de reproduzir o que a GUI gravou em 27/11.
        salvo, _ = sf.read(job / "remix.wav", dtype="int32", always_2d=True)
        novo, _ = sf.read(wav, dtype="int32", always_2d=True)
        n = min(len(salvo), len(novo))
        diff = np.abs(salvo[:n].astype(np.int64) - novo[:n].astype(np.int64))
        midi_novo = (ctx.local / musica.chave / "midi" / f"gui_{musica.job_gui}__{musica.chave}.mid")
        comparacao = {
            "amostras_do_job": int(len(salvo)), "amostras_da_captura": int(len(novo)),
            "wav_identico": bool(len(salvo) == len(novo) and not diff.any()),
            "maior_diferenca_em_degraus_de_24_bits": int(diff.max()) if n else None,
            "correlacao": float(np.corrcoef(salvo[:n, 0].astype(np.float64), novo[:n, 0].astype(np.float64))[0, 1]),
            "midi_identico_ao_arranjo_do_job": midi_novo.is_file() and midi_novo.read_bytes() == (job / "arranjo.mid").read_bytes(),
            "plano_json_do_job_sha256": base.sha256_arquivo(job / "plano.json"),
        }
        ctx.json(f"render/comparacao_com_o_job_{musica.job_gui}.json", comparacao, versionado=False, musica=musica.chave, indentar=True,
                 origem="captura/render.py: render de agora contra o remix.wav e o arranjo.mid gravados pela GUI em 27/11",
                 tolerancia="informativo")
        print(f"    contra o job de 27/11: {comparacao}")
    ctx.json("midi/compatibilidade_dos_planos_externos.json", compat, origem="validar_plano de cada plano de exemplos/ e da GUI contra cada análise",
             tolerancia="exato", indentar=True)
