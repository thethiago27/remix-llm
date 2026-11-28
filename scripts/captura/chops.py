"""Tarefa 2.4: chops (`remixer.chops.BancoDeSilabas`).

Para cada seção escolhida: sinal da seção a 22.050 Hz, envelope, picos, ataques, `f0` e `voiced` do pYIN,
as sílabas candidatas (com a ordem em que o Python as devolve), as decisões de `fundamental` (série ímpar contra
par de cada candidato) e as saídas de `tocar` para alguns ajustes de afinação.

A música sintética usa trechos curtos (4 compassos) para caber no orçamento; as reais usam as duas seções com
mais voz, inteiras.
"""
from __future__ import annotations

import json
from pathlib import Path
from typing import Any

import librosa
import numpy as np

from remixer import analise as A
from remixer import chops as C
from remixer.dominio import Analise, Secao
from remixer.separacao import Stems

from . import base

GRUPO = "chops"
DESCRICAO = "chops: pYIN, ataques, candidatas, fundamental e tocar"

SR_VOCAL = 44100
# Ajustes de afinação (em semitons, em relação à nota medida de cada sílaba). Inclui os extremos do clip de ±12.
AJUSTES_ALVO = (-12, -7, -2, 0, +3, +9, +14)  # +14 e -12 passam do clip e exercitam o `np.clip`


def _analise(ctx: base.Contexto, relativo_json: str, versionado: bool, musica: str | None, recalcular) -> Analise:
    """A análise que o grupo 'analise' gravou; se o arquivo não existe, calcula de novo."""
    caminho = (ctx.versionado if versionado else ctx.local / (musica or "")) / relativo_json
    if caminho.is_file():
        return Analise.de_dict(json.loads(caminho.read_text(encoding="utf-8")))
    return recalcular()


def _detalhe_fundamental(trecho: np.ndarray, sr: int, f0: float) -> dict:
    """Mesma lógica de `chops.fundamental`, devolvendo os números de cada candidato em vez de só o vencedor."""
    espectro = np.abs(np.fft.rfft(trecho * np.hanning(len(trecho)), 16384))
    freqs = np.fft.rfftfreq(16384, 1 / sr)
    nyquist = sr * 0.48

    def amplitude(f: float) -> float:
        tol = min(f * 0.03, 25.0)
        return float(espectro[(freqs > f - tol) & (freqs < f + tol)].max(initial=0.0))

    candidatos = []
    escolhido = f0
    decidido = False
    for candidato in (f0 / 2, f0, f0 * 2):
        item: dict[str, Any] = {"candidato_hz": candidato}
        if not 60 < candidato < 1500:
            item["descartado"] = "fora de 60-1500 Hz"
            candidatos.append(item)
            continue
        imp_f = [candidato * k for k in (1, 3, 5, 7) if candidato * k < nyquist]
        par_f = [candidato * k for k in (2, 4, 6, 8) if candidato * k < nyquist]
        if not imp_f or not par_f:
            item["descartado"] = "sem harmônicos abaixo do limite"
            candidatos.append(item)
            continue
        impares = float(np.mean([amplitude(f) for f in imp_f]))
        pares = float(np.mean([amplitude(f) for f in par_f]))
        item.update(impares=impares, pares=pares, aceito=bool(impares > 0.25 * pares))
        candidatos.append(item)
        if item["aceito"] and not decidido:
            escolhido, decidido = candidato, True
            break
    return {"candidatos": candidatos, "fundamental_hz": float(escolhido)}


def _silaba_para_dict(s: C.Silaba) -> dict:
    return {"inicio": s.inicio, "fim": s.fim, "midi": s.midi, "instabilidade": s.instabilidade, "nivel_db": s.nivel_db}


def _capturar_secao(ctx: base.Contexto, banco_vocal: np.ndarray, analise: Analise, fonte: Secao, *, pasta: str,
                    versionado: bool, musica: str | None, guardar_sinal: bool, n_tocar: int, duracao_max_s: float) -> None:
    print(f"  {musica or 'sintetica'}/{fonte.id}: compassos {fonte.compasso_inicio}..{fonte.compasso_inicio + fonte.compassos}")
    reg = base.Registrador()
    banco = C.BancoDeSilabas(banco_vocal, SR_VOCAL, analise)

    def npy(nome: str, arr: np.ndarray, tol: str, origem: str, extra: dict | None = None) -> str:
        ctx.npy(f"{pasta}/{nome}.npy", arr, versionado=versionado, musica=musica, origem=origem, tolerancia=tol, extra=extra)
        return f"{nome}.npy"

    with base.interceptar([(librosa, "resample"), (librosa.onset, "onset_strength"), (librosa.onset, "onset_detect"),
                           (librosa.onset, "onset_backtrack"), (librosa, "pyin"), (C, "fundamental")], reg):
        candidatas = banco._extrair(fonte)  # todas, na ordem devolvida
    finais = candidatas[:5]
    resumo: dict[str, Any] = {"secao": {"id": fonte.id, "compasso_inicio": fonte.compasso_inicio, "compassos": fonte.compassos},
                              "tonalidade": {"tonica": analise.tonalidade.tonica, "modo": analise.tonalidade.modo}}

    primeiro = lambda nome: next((c for c in reg.chamadas if c.nome.endswith(nome)), None)  # noqa: E731
    reamostrado = primeiro("librosa.resample")
    if reamostrado is None:  # seção vazia ou silenciosa: o Python devolve [] antes de qualquer cálculo
        resumo["vazia"] = True
        ctx.json(f"{pasta}/chops.json", resumo, versionado=versionado, musica=musica, indentar=True,
                 origem="remixer.chops.BancoDeSilabas._extrair", tolerancia="discretas")
        return
    mono = reamostrado.resultado
    resumo["sinal"] = {"taxa": C.SR_ANALISE, "amostras": int(len(mono)), "dtype": mono.dtype.str, "sha256": base.sha256_array(mono)}
    if guardar_sinal:
        resumo["sinal"]["arquivo"] = npy("sinal_22050", mono, "espectral", "librosa.resample(vocal.mean(axis=0), 44100->22050)")
    env = primeiro("onset_strength").resultado
    picos = primeiro("onset_detect").resultado
    backtrack = primeiro("onset_backtrack").resultado
    ataques = librosa.frames_to_samples(backtrack, hop_length=256)
    resumo["envelope"] = npy("envelope", env, "espectral", "librosa.onset.onset_strength(mono, sr=22050, hop_length=256)")
    resumo["picos"] = npy("picos", np.asarray(picos, dtype=np.int64), "exato", "librosa.onset.onset_detect(hop_length=256)")
    resumo["ataques"] = npy("ataques", np.asarray(ataques, dtype=np.int64), "exato",
                            "librosa.frames_to_samples(librosa.onset.onset_backtrack(picos, envelope), hop_length=256)")
    resumo["referencia_p99"] = float(np.percentile(np.abs(mono), 99) + 1e-9)
    pyin = primeiro("librosa.pyin")
    f0, sonoro, prob = pyin.resultado
    resumo["pyin"] = {"kwargs": {k: v for k, v in pyin.kwargs.items() if not isinstance(v, np.ndarray)},
                      "f0": npy("pyin_f0", np.asarray(f0, dtype=np.float64), "cqt", "librosa.pyin(...)[0], NaN onde não vozeado"),
                      "voiced": npy("pyin_voiced", np.asarray(sonoro, dtype=bool), "exato", "librosa.pyin(...)[1]"),
                      "voiced_prob": npy("pyin_voiced_prob", np.asarray(prob), "cqt", "librosa.pyin(...)[2]")}

    # `fundamental`: cada chamada, na ordem, com o passo a passo recomputado e conferido.
    decisoes = []
    for chamada in (c for c in reg.chamadas if c.nome.endswith("fundamental")):
        trecho, sr, medido = chamada.args
        detalhe = _detalhe_fundamental(trecho, sr, medido)
        if detalhe["fundamental_hz"] != chamada.resultado:
            raise base.ErroDeCaptura(f"fundamental: recomputação {detalhe['fundamental_hz']} difere do Python {chamada.resultado}")
        decisoes.append({"medido_hz": float(medido), "amostras_do_trecho": int(len(trecho)), "sha256_do_trecho": base.sha256_array(trecho),
                         "resultado_hz": float(chamada.resultado), **detalhe})
    resumo["decisoes_de_fundamental"] = decisoes
    resumo["candidatas_em_ordem"] = [_silaba_para_dict(s) for s in candidatas]
    resumo["silabas_finais"] = [_silaba_para_dict(s) for s in finais]
    if finais:
        base_midi = banco.nota_base(finais)
        resumo["nota_base"] = base_midi
        resumo["alvo_por_grau_1_a_14"] = [banco.alvo(base_midi, g) for g in range(1, 15)]

    # `tocar` para alguns ajustes de afinação (ajuste = clip(alvo - midi_medido, -12, 12)).
    tocadas = []
    for i, silaba in enumerate(finais[:n_tocar]):
        duracao = min(silaba.fim - silaba.inicio, int(duracao_max_s * SR_VOCAL))
        for deslocamento in AJUSTES_ALVO:
            alvo = int(round(silaba.midi)) + deslocamento
            saida = banco.tocar(silaba, alvo, duracao)
            nome = f"tocar_s{i}_alvo{alvo}"
            ajuste = float(np.clip(alvo - silaba.midi, -12, 12))
            tocadas.append({"silaba": i, "alvo_midi": alvo, "duracao": duracao, "ajuste_semitons": ajuste,
                            "corte_passa_alta_hz": float(min(0.75 * librosa.midi_to_hz(silaba.midi), SR_VOCAL * 0.45)),
                            "arquivo": npy(f"tocar/{nome}", saida, "efeitos",
                                           f"BancoDeSilabas.tocar(silaba {i}, alvo {alvo}, duracao {duracao}) -> (2, duracao) float32",
                                           {"layout": "canais x amostras", "taxa": SR_VOCAL})})
    resumo["tocar"] = tocadas
    ctx.json(f"{pasta}/chops.json", resumo, versionado=versionado, musica=musica, indentar=True,
             origem="remixer.chops.BancoDeSilabas", tolerancia="discretas")
    print(f"    {len(candidatas)} candidatas, {len(decisoes)} decisões de fundamental, {len(tocadas)} saídas de tocar")


def _secoes_com_mais_voz(analise: Analise, quantas: int = 2) -> list[Secao]:
    ordem = sorted(analise.secoes, key=lambda s: (-s.vocal, -s.compassos, s.id))
    return [s for s in ordem if s.compassos >= 4][:quantas]


def rodar(ctx: base.Contexto) -> None:
    pasta = ctx.musica_sintetica()
    vocal = Stems(pasta / "stems").carregar("vocals", SR_VOCAL)
    analise = _analise(ctx, "analise/sintetica-completa/analise.json", True, None,
                       lambda: A.analisar(pasta / "musica_teste.wav", pasta / "stems" / "vocals.wav",
                                          pasta / "stems" / "bass.wav", pasta / "stems" / "other.wav"))
    # Trechos de 4 compassos do refrão e do verso; só o primeiro guarda o sinal a 22.050 Hz (os 2 MB por arquivo e os 25 MB no total).
    trechos = [(Secao("T1", "-", 24, 4, 1.0, 1.0), True), (Secao("T2", "-", 8, 4, 1.0, 1.0), False)]
    for fonte, guardar_sinal in trechos:
        _capturar_secao(ctx, vocal, analise, fonte, pasta=f"chops/sintetica/{fonte.id}", versionado=True, musica=None,
                        guardar_sinal=guardar_sinal, n_tocar=1, duracao_max_s=0.2)

    for musica in ctx.musicas_reais():
        if musica.pasta_stems is None:
            continue
        vocal = Stems(musica.pasta_stems).carregar("vocals", SR_VOCAL)
        analise = _analise(ctx, "analise/analise.json", False, musica.chave,
                           lambda m=musica: A.analisar(m.mp3, m.pasta_stems / "vocals.wav", m.pasta_stems / "bass.wav",
                                                       m.pasta_stems / "other.wav"))
        for fonte in _secoes_com_mais_voz(analise):
            _capturar_secao(ctx, vocal, analise, fonte, pasta=f"chops/{fonte.id}", versionado=False, musica=musica.chave,
                            guardar_sinal=True, n_tocar=3, duracao_max_s=0.3)
