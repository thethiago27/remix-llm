"""Tarefa 2.3: análise etapa por etapa (Algoritmo 7 do design).

O script roda o próprio `remixer.analise.analisar()` com os passos privados e as funções do librosa
interceptados no namespace onde são chamados. Assim a sequência é exatamente a do Python, na mesma ordem.
O que nenhuma função devolve (pontuação das 16 semicolcheias, correlações das 24 tonalidades, novidade de
cada deslocamento, pico da autocorrelação) é recomputado aqui com as mesmas fórmulas e conferido contra o
resultado real; se não bater, a captura falha em vez de gravar uma referência errada.

Os nomes das etapas são os do `Rastro` do C++: batidas, grade, features, energia, vocal, segmentacao,
hpss_base, hpss_acordes, notas_baixo, acordes, tonalidade.

Música sintética (versionada), três variantes de stems para cobrir os ramos do código:
  completa      vocals + bass + other (o que o Demucs entrega)
  instrumental  vocals + instrumental, com base == harmonia (o caso do UVR; o HPSS é reaproveitado)
  so-mix        só o mix (sem vocal, base e harmonia saem do próprio mix)
Músicas reais (local): vocals + bass + other do htdemucs.
"""
from __future__ import annotations

import importlib
import json
from pathlib import Path
from typing import Any

import librosa
import numpy as np
import soundfile as sf

from remixer import analise as A

from . import base

GRUPO = "analise"
DESCRICAO = "análise etapa por etapa: sinal, batidas, grade, features, segmentação, HPSS, baixo, acordes e tom"

SR = A.SR_ANALISE
ETAPAS_RASTRO = ("batidas", "grade", "features", "energia", "vocal", "segmentacao",
                 "hpss_base", "hpss_acordes", "notas_baixo", "acordes", "tonalidade")


# --------------------------------------------------------------------------------------------------
# Resumo de chamadas
# --------------------------------------------------------------------------------------------------

def _resumo(v: Any) -> Any:
    if isinstance(v, np.ndarray):
        return {"array": True, "forma": list(v.shape), "dtype": v.dtype.str, "sha256": base.sha256_array(v)}
    if isinstance(v, Path):
        return v.name
    if isinstance(v, (np.integer, np.floating, np.bool_)):
        return v.item()
    if isinstance(v, (tuple, list)):
        return [_resumo(x) for x in v]
    if isinstance(v, dict):
        return {str(k): _resumo(x) for k, x in v.items()}
    if v is None or isinstance(v, (int, float, str, bool)):
        return v
    return repr(v)


def _kwargs_simples(chamada: base.Chamada) -> dict:
    return {k: _resumo(v) for k, v in chamada.kwargs.items() if not isinstance(v, np.ndarray)}


# --------------------------------------------------------------------------------------------------
# Recomputações dos internos (mesmas fórmulas de analise.py; conferidas contra o resultado real)
# --------------------------------------------------------------------------------------------------

def _pico_do_bpm(autocorrelacao: np.ndarray, hop: int = 256) -> dict:
    """Passo a passo de `_bpm_pelo_compasso` depois de `librosa.autocorrelate`."""
    ac = autocorrelacao / autocorrelacao[0]
    atrasos = np.arange(len(ac)) * hop / SR
    faixa = np.flatnonzero((atrasos >= 1.3) & (atrasos <= 3.2))
    from scipy.signal import find_peaks

    picos, _ = find_peaks(ac[faixa])
    j = int(faixa[picos[np.argmax(ac[faixa][picos])]])
    pico_principal = float(ac[j])
    a, b, c = ac[j - 1: j + 2]
    denom = a - 2 * b + c
    delta = float(np.clip(0.5 * (a - c) / denom, -0.5, 0.5)) if abs(denom) > 1e-12 else 0.0
    atraso = (j + delta) * hop / SR
    bpm_bruto = 240.0 / atraso
    desambiguado = None
    if not 92.0 <= bpm_bruto <= 152.0:
        for fator in (0.5, 2.0):
            cand = atraso * fator
            if 1.3 <= cand <= 3.2 and 92.0 <= 240.0 / cand <= 152.0:
                idx = int(round(cand * SR / hop))
                janela = ac[max(idx - 2, 0): min(idx + 3, len(ac))]
                if len(janela) and float(janela.max()) >= 0.85 * pico_principal:
                    atraso = cand
                    desambiguado = fator
                    break
    return {"indice_do_pico": j, "valor_do_pico": pico_principal, "delta_parabolico": delta, "atraso_s_bruto": (j + delta) * hop / SR,
            "bpm_bruto": bpm_bruto, "fator_de_oitava_aplicado": desambiguado, "atraso_s_final": atraso, "bpm": 240.0 / atraso,
            "n_picos_na_faixa": int(len(picos))}


def _pontuacao_das_16(graves: np.ndarray, croma: np.ndarray, semicolcheias: np.ndarray, periodo: float) -> dict:
    """Passo a passo de `_semicolcheia_do_um`: força do grave, mudança harmônica e média por posição do compasso."""
    hop = 128
    frames = librosa.time_to_frames(semicolcheias, sr=SR, hop_length=hop)
    frames = frames[(frames >= 0) & (frames < len(graves))]
    janela = max(1, int(0.06 * SR / hop))
    forca = np.array([graves[f: f + janela].max() for f in frames])
    largura = max(1, int(periodo * SR / hop))
    mudanca = np.array([
        np.linalg.norm(croma[:, f: f + largura].mean(axis=1) - croma[:, f - largura: f].mean(axis=1))
        if largura <= f < croma.shape[1] - largura else np.nan
        for f in frames
    ])
    pontuacao = A._zscore_nan(forca) + (0.0 if np.all(np.isnan(mudanca)) else A._zscore_nan(mudanca))
    medias = [float(np.nanmean(pontuacao[k::16])) if np.any(~np.isnan(pontuacao[k::16])) else float("-inf")
              for k in range(16)]
    return {"n_semicolcheias_usadas": int(len(frames)), "janela_frames": janela, "largura_frames": largura,
            "medias_das_16": medias, "fase_um": int(np.argmax(medias)) if any(np.isfinite(m) for m in medias) else 0}


def _correlacoes_das_24(croma_medio: np.ndarray) -> dict:
    """Ordem do código: maior com t = 0..11, depois menor com t = 0..11 (np.roll do perfil por t)."""
    corr = np.array([[np.corrcoef(croma_medio, np.roll(perfil, t))[0, 1] for t in range(12)]
                     for perfil in (A.PERFIL_MAIOR, A.PERFIL_MENOR)])
    melhor = max(((corr[m, t], t, modo) for m, modo in enumerate(("maior", "menor")) for t in range(12)))
    return {"correlacoes_maior_e_menor_por_tonica": corr, "melhor": {"tonica": int(melhor[1]), "modo": melhor[2],
                                                                      "correlacao": float(melhor[0])}}


def _deslocamentos_da_segmentacao(features: np.ndarray, energia_db: np.ndarray, vocal: np.ndarray) -> dict:
    """Passo a passo de `_segmentar`: novidade, nitidez e limiar de cada um dos 4 deslocamentos."""
    por_deslocamento = []
    melhor = None
    for deslocamento in range(A.FRASE):
        frases = A._frases(features, energia_db, vocal, deslocamento)
        item: dict[str, Any] = {"deslocamento": deslocamento, "n_frases": int(frases.matriz.shape[1]),
                                "inicios_das_frases": list(map(int, frases.inicios))}
        if frases.matriz.shape[1] < 3:
            item["pulado"] = True
            por_deslocamento.append(item)
            continue
        novidade = np.linalg.norm(np.diff(frases.matriz, axis=1), axis=0)
        mediana = np.median(novidade)
        nitidez = np.sort(novidade)[-3:].mean() / (mediana + 1e-9)
        limiar = float(mediana + 1.5 * np.median(np.abs(novidade - mediana)))
        item.update(novidade=novidade.tolist(), mediana=float(mediana), nitidez=float(nitidez), limiar=limiar)
        por_deslocamento.append(item)
        if melhor is None or nitidez > melhor[0]:
            melhor = (nitidez, deslocamento)
    return {"por_deslocamento": por_deslocamento, "deslocamento_escolhido": melhor[1] if melhor else None}


# --------------------------------------------------------------------------------------------------
# Uma análise instrumentada
# --------------------------------------------------------------------------------------------------

def _analisar_instrumentado(mix: Path, vocal: Path | None, baixo: Path | None, harmonia: Path | None):
    reg = base.Registrador()
    constantq = importlib.import_module("librosa.core.constantq")
    alvos: list[tuple[Any, str]] = [
        (librosa, "load"), (librosa, "autocorrelate"),
        (librosa.beat, "beat_track"),
        (librosa.onset, "onset_strength"), (librosa.onset, "onset_detect"), (librosa.onset, "onset_backtrack"),
        (librosa.feature, "chroma_cqt"), (librosa.feature, "mfcc"),
        (librosa.effects, "harmonic"),
        (constantq, "estimate_tuning"),
    ]
    alvos += [(A, nome) for nome in (
        "_batidas", "_bpm_pelo_compasso", "_grade_de_compassos", "_andamento_estavel", "_grade_de_semicolcheias",
        "_ataques", "_semicolcheia_do_um", "_fase_do_downbeat", "_features_por_compasso", "_rms_db_por_compasso",
        "_presenca_vocal", "_segmentar", "_notas_do_baixo", "_acordes", "_estimar_tonalidade", "_montar_secoes")]
    with base.interceptar(alvos, reg):
        resultado = A.analisar(mix, vocal, baixo, harmonia)
    return resultado, reg


def _primeiro(reg: base.Registrador, nome: str) -> base.Chamada:
    achadas = [c for c in reg.chamadas if c.nome.endswith(nome)]
    if not achadas:
        raise base.ErroDeCaptura(f"Chamada {nome} não aconteceu.")
    return achadas[0]


def _todas(reg: base.Registrador, nome: str) -> list[base.Chamada]:
    return [c for c in reg.chamadas if c.nome.endswith(nome)]


def _montar_etapas(ctx: base.Contexto, resultado, reg: base.Registrador, *, pasta: str, versionado: bool,
                   musica: str | None, pesado: bool, mix: Path, parcial_do_sinal_s: float | None) -> dict:
    """Extrai os intermediários das chamadas registradas, confere os recomputados e grava os arquivos."""

    def npy(nome: str, arr: np.ndarray, tol: str, origem: str, extra: dict | None = None) -> str:
        ctx.npy(f"{pasta}/etapas/{nome}.npy", arr, origem=origem, tolerancia=tol, versionado=versionado, musica=musica,
                extra=extra)
        return f"etapas/{nome}.npy"

    etapas: dict[str, Any] = {}
    inicios = np.asarray(resultado.inicios_compasso, dtype=float)
    frames_c = librosa.time_to_frames(inicios, sr=SR)

    # ---- sinal a 22.050 Hz ------------------------------------------------------------------------
    carga_do_mix = _primeiro(reg, "librosa.load")
    y = carga_do_mix.resultado[0]
    energia = _primeiro(reg, "_rms_db_por_compasso").resultado
    etapas["sinal"] = {"taxa": SR, "amostras": int(len(y)), "dtype": y.dtype.str, "sha256": base.sha256_array(y),
                       "duracao_s": len(y) / SR, "rms_db_por_compasso": "ver etapas.energia"}
    if pesado and parcial_do_sinal_s is None:
        etapas["sinal"]["arquivo"] = npy("sinal_22050", y, "espectral", "librosa.load(mix, sr=22050, mono=True)")
    elif pesado:
        # Versionado: os 10 s iniciais (cabem nos 2 MB e poupam o orçamento); o resto fica só como hash e como energia por compasso.
        n = int(parcial_do_sinal_s * SR)
        etapas["sinal"]["arquivo_inicio"] = npy(f"sinal_22050_inicio_{int(parcial_do_sinal_s)}s", y[:n], "espectral",
                                                "librosa.load(mix, sr=22050, mono=True)[:n]", {"amostras_do_total": int(len(y))})

    # ---- batidas ----------------------------------------------------------------------------------
    beat_calls = _todas(reg, "librosa.beat.beat_track")
    bpm_compasso = _primeiro(reg, "_bpm_pelo_compasso").resultado
    autocorr = _primeiro(reg, "librosa.autocorrelate").resultado
    pico = _pico_do_bpm(np.asarray(autocorr))
    if bpm_compasso is None or not np.isclose(pico["bpm"], bpm_compasso, rtol=0, atol=1e-12):
        raise base.ErroDeCaptura(f"Recomputação do pico do BPM ({pico['bpm']}) difere do Python ({bpm_compasso}).")
    tempo_do_tracker = float(np.atleast_1d(beat_calls[0].resultado[0])[0])
    etapas["batidas"] = {
        "tempo_do_tracker": tempo_do_tracker,
        "bpm_pelo_compasso": bpm_compasso,
        "chamadas_do_beat_track": [{"kwargs": _kwargs_simples(c), "tempo": float(np.atleast_1d(c.resultado[0])[0]),
                                    "n_batidas": int(len(c.resultado[1]))} for c in beat_calls],
        "autocorrelacao_e_pico": pico,
        "batidas_finais": "etapas/batidas_finais.npy",
    }
    for k, c in enumerate(beat_calls):
        npy(f"beats_chamada_{k + 1}", np.asarray(c.resultado[1], dtype=float), "inicios_compasso",
            f"librosa.beat.beat_track({c.kwargs.get('bpm') and 'bpm=' or ''}units='time') chamada {k + 1}, tempos em s")
    npy("batidas_finais", np.asarray(_primeiro(reg, "_batidas").resultado[0], dtype=float), "inicios_compasso",
        "remixer.analise._batidas: batidas devolvidas")
    onsets = _todas(reg, "librosa.onset.onset_strength")
    etapas["batidas"]["onset_strength"] = []
    for k, c in enumerate(onsets):
        info = {"k": k, "hop_length": c.kwargs.get("hop_length", 512), "fmax": c.kwargs.get("fmax"),
                "n_mels": c.kwargs.get("n_mels"), "forma": list(c.resultado.shape), "dtype": c.resultado.dtype.str}
        if pesado:
            info["arquivo"] = npy(f"onset_strength_{k}_hop{info['hop_length']}", c.resultado, "espectral",
                                  f"librosa.onset.onset_strength {json.dumps(_kwargs_simples(c), ensure_ascii=False)}")
        else:
            info["sha256"] = base.sha256_array(c.resultado)
        etapas["batidas"]["onset_strength"].append(info)
    if pesado:
        npy("autocorrelacao", np.asarray(autocorr), "espectral", "librosa.autocorrelate(envelope centrado, hop 256)")

    # ---- grade ------------------------------------------------------------------------------------
    estavel = _primeiro(reg, "_andamento_estavel")
    semi_call = _primeiro(reg, "_grade_de_semicolcheias") if _todas(reg, "_grade_de_semicolcheias") else None
    grade = {"andamento_estavel": bool(estavel.resultado), "caminho": "rigido" if semi_call else "segue_as_batidas",
             "bpm": float(resultado.bpm), "inicios_compasso": "etapas/inicios_compasso.npy",
             "n_compassos": int(len(inicios) - 1)}
    if semi_call is not None:
        periodo, semicolcheias = semi_call.resultado
        ataques_t, ataques_forca = _primeiro(reg, "_ataques").resultado
        grade.update(periodo_s=float(periodo), fase_s=float(semicolcheias[0]), n_semicolcheias=int(len(semicolcheias)),
                     n_ataques=int(len(ataques_t)))
        graves = next(c for c in onsets if c.kwargs.get("fmax") == 200 and c.kwargs.get("hop_length") == 128).resultado
        croma128 = next(c for c in _todas(reg, "librosa.feature.chroma_cqt") if c.kwargs.get("hop_length") == 128).resultado
        pontuacao = _pontuacao_das_16(graves, croma128, semicolcheias, float(periodo))
        fase_um = _primeiro(reg, "_semicolcheia_do_um").resultado
        if pontuacao["fase_um"] != fase_um:
            raise base.ErroDeCaptura(f"Recomputação do '1' ({pontuacao['fase_um']}) difere do Python ({fase_um}).")
        grade["pontuacao_das_16_semicolcheias"] = pontuacao
        npy("ataques_t", np.asarray(ataques_t, dtype=float), "inicios_compasso", "remixer.analise._ataques: instantes (s)")
        npy("ataques_forca", np.asarray(ataques_forca), "espectral", "remixer.analise._ataques: força")
        npy("semicolcheias", np.asarray(semicolcheias, dtype=float), "inicios_compasso",
            "remixer.analise._grade_de_semicolcheias: grade de semicolcheias (s)")
        if pesado:
            npy("chroma_cqt_hop128", np.asarray(croma128), "cqt", "librosa.feature.chroma_cqt(hop_length=128), usado no '1'")
    npy("inicios_compasso", inicios, "inicios_compasso", "remixer.analise._grade_de_compassos")
    etapas["grade"] = grade

    # ---- features, energia, vocal -----------------------------------------------------------------
    features = _primeiro(reg, "_features_por_compasso").resultado
    npy("features_por_compasso", np.asarray(features), "espectral", "remixer.analise._features_por_compasso (25 x compassos)")
    etapas["features"] = {"forma": list(features.shape), "dtype": features.dtype.str, "arquivo": "etapas/features_por_compasso.npy"}
    npy("energia_db", np.asarray(energia, dtype=float), "espectral", "remixer.analise._rms_db_por_compasso(y)")
    etapas["energia"] = {"arquivo": "etapas/energia_db.npy"}
    presenca = _todas(reg, "_presenca_vocal")
    vocal = np.asarray(presenca[0].resultado) if presenca else np.zeros(len(inicios) - 1)
    npy("presenca_vocal", vocal.astype(float), "discretas", "remixer.analise._presenca_vocal (0/1 por compasso)")
    etapas["vocal"] = {"com_stem_de_voz": bool(presenca), "arquivo": "etapas/presenca_vocal.npy"}
    if pesado:
        crom = next(c for c in _todas(reg, "librosa.feature.chroma_cqt") if set(c.kwargs) == {"y", "sr"})
        npy("chroma_cqt_mix", np.asarray(crom.resultado), "cqt", "librosa.feature.chroma_cqt(y, sr) do mix")
        mf = _primeiro(reg, "librosa.feature.mfcc")
        npy("mfcc", np.asarray(mf.resultado), "espectral", "librosa.feature.mfcc(y, sr, n_mfcc=13)")

    # ---- segmentação ------------------------------------------------------------------------------
    chamada_seg = _primeiro(reg, "_segmentar")
    limites, limiar, frases = chamada_seg.resultado
    seg = _deslocamentos_da_segmentacao(*chamada_seg.args)
    escolhido = next((d for d in seg["por_deslocamento"] if d["deslocamento"] == seg["deslocamento_escolhido"]), None)
    if escolhido is not None and not np.isclose(escolhido["limiar"], limiar, rtol=0, atol=0):
        raise base.ErroDeCaptura(f"Recomputação do limiar da segmentação ({escolhido['limiar']}) difere do Python ({limiar}).")
    npy("matriz_das_frases", np.asarray(frases.matriz), "espectral", "remixer.analise._segmentar: matriz de frases escolhida")
    etapas["segmentacao"] = {"limites": list(map(int, limites)), "limiar": None if not np.isfinite(limiar) else float(limiar),
                             "inicios_das_frases": list(map(int, frases.inicios)), **seg,
                             "matriz_das_frases": "etapas/matriz_das_frases.npy"}

    # ---- HPSS --------------------------------------------------------------------------------------
    hpss = _todas(reg, "librosa.effects.harmonic")
    nomes_hpss = ("hpss_base", "hpss_acordes")
    # Duas chamadas: base e depois acordes. Uma só: base e harmonia são o mesmo arquivo (ou ambos o próprio mix)
    # e o cache local `_harmonico` reaproveita o resultado.
    etapas["hpss_chamadas"] = len(hpss)
    for k, c in enumerate(hpss):
        nome = nomes_hpss[k]
        rms = A._rms_db_por_compasso(c.resultado, SR, inicios)
        npy(f"rms_db_{nome}", rms, "cqt", f"remixer.analise._rms_db_por_compasso(librosa.effects.harmonic(sinal, margin={c.kwargs.get('margin')}))")
        etapas[nome] = {"margin": c.kwargs.get("margin"), "sha256_da_entrada": base.sha256_array(c.args[0]),
                        "amostras": int(len(c.resultado)), "rms_db_por_compasso": f"etapas/rms_db_{nome}.npy"}
    if len(hpss) == 1:
        etapas["hpss_acordes"] = {**etapas["hpss_base"], "reaproveitado_da_base": True}

    # ---- baixo, acordes, tom -----------------------------------------------------------------------
    cromas = _todas(reg, "librosa.feature.chroma_cqt")
    tunings = _todas(reg, "estimate_tuning")
    nb = next(c for c in cromas if c.kwargs.get("bins_per_octave") == 24)
    ac = next(c for c in cromas if c.kwargs.get("n_octaves") == 5)
    for nome, chamada, tol in (("notas_baixo", nb, "cqt"), ("acordes", ac, "cqt")):
        por_compasso = A._agregar_por_compasso(chamada.resultado, frames_c)
        npy(f"chroma_por_compasso_{nome}", por_compasso, tol, f"remixer.analise._agregar_por_compasso(chroma_cqt {nome})")
    if pesado:
        npy("chroma_cqt_baixo", np.asarray(nb.resultado), "cqt", "librosa.feature.chroma_cqt(fmin=E1, n_octaves=3, bins_per_octave=24, norm=None)")
        npy("chroma_cqt_acordes", np.asarray(ac.resultado), "cqt", "librosa.feature.chroma_cqt(fmin=C2, n_octaves=5)")
    etapas["notas_baixo"] = {"notas": list(map(int, _primeiro(reg, "_notas_do_baixo").resultado)),
                             "chroma_por_compasso": "etapas/chroma_por_compasso_notas_baixo.npy"}
    etapas["acordes"] = {"acordes": [[int(t), q] for t, q in _primeiro(reg, "_acordes").resultado],
                         "margem_da_terca": A.MARGEM_DA_TERCA, "chroma_por_compasso": "etapas/chroma_por_compasso_acordes.npy"}
    # O tuning de cada chroma_cqt: `estimate_tuning` roda dentro de `cqt` e termina antes do `chroma_cqt` que o chamou.
    sequencia = [c for c in reg.chamadas if c.nome.endswith(("estimate_tuning", "librosa.feature.chroma_cqt"))]
    tuning_de_cada = []
    for i, c in enumerate(sequencia):
        if c.nome.endswith("librosa.feature.chroma_cqt"):
            anterior = sequencia[i - 1] if i > 0 else None
            tuning_de_cada.append({"kwargs": _kwargs_simples(c), "tuning_em_fracao_de_bin":
                                   float(anterior.resultado) if anterior is not None and anterior.nome.endswith("estimate_tuning") else None,
                                   "bins_por_oitava_do_estimador": anterior.kwargs.get("bins_per_octave") if anterior is not None else None})
    etapas["tuning_dos_chroma_cqt"] = tuning_de_cada

    chamada_tom = _primeiro(reg, "_estimar_tonalidade")
    posicao = {id(c): i for i, c in enumerate(reg.chamadas)}  # `list.index` compararia arrays pelo __eq__ do dataclass
    croma_do_tom = next(c for c in reversed(cromas) if posicao[id(c)] < posicao[id(chamada_tom)])
    corr = _correlacoes_das_24(np.asarray(croma_do_tom.resultado).mean(axis=1))
    tom = chamada_tom.resultado
    if (corr["melhor"]["tonica"], corr["melhor"]["modo"]) != (tom.tonica, tom.modo):
        raise base.ErroDeCaptura(f"Recomputação do tom ({corr['melhor']}) difere do Python ({tom}).")
    npy("correlacoes_das_24_tonalidades", corr["correlacoes_maior_e_menor_por_tonica"], "cqt",
        "np.corrcoef(croma médio, np.roll(perfil, t)): linha 0 maior, linha 1 menor, coluna = tônica")
    etapas["tonalidade"] = {"sha256_do_sinal": base.sha256_array(chamada_tom.args[0]), "croma_medio": np.asarray(croma_do_tom.resultado).mean(axis=1),
                            "melhor": corr["melhor"], "correlacoes": "etapas/correlacoes_das_24_tonalidades.npy",
                            "sinal_do_tom": "soma de harmonia e base" if len(hpss) == 2 else "harmonia"}
    etapas["secoes"] = [s.__dict__ for s in resultado.secoes]
    return etapas


def _rodar_uma(ctx: base.Contexto, nome: str, mix: Path, vocal: Path | None, baixo: Path | None, harmonia: Path | None,
               *, pasta: str, versionado: bool, musica: str | None, pesado: bool, parcial_do_sinal_s: float | None = None,
               comparar_com_cache: Path | None = None) -> None:
    print(f"  {nome}: analisando {mix.name}")
    resultado, reg = _analisar_instrumentado(mix, vocal, baixo, harmonia)
    texto = json.dumps(resultado.para_dict(), ensure_ascii=False)  # exatamente o que `analisar_com_cache` grava
    # A prova de que a instrumentação não muda nada: a mesma análise sem nenhum embrulho dá o mesmo dicionário.
    simples = A.analisar(mix, vocal, baixo, harmonia)
    if json.dumps(simples.para_dict(), ensure_ascii=False) != texto:
        raise base.ErroDeCaptura(f"{nome}: a análise instrumentada difere da análise simples.")
    ctx.texto(f"{pasta}/analise.json", texto, versionado=versionado, musica=musica,
              origem="json.dumps(analisar(...).para_dict(), ensure_ascii=False), igual ao que analisar_com_cache grava",
              tolerancia="discretas", extra={"stems": {"vocal": vocal and vocal.name, "base": baixo and baixo.name,
                                                       "harmonia": harmonia and harmonia.name}})
    etapas = _montar_etapas(ctx, resultado, reg, pasta=pasta, versionado=versionado, musica=musica, pesado=pesado,
                            mix=mix, parcial_do_sinal_s=parcial_do_sinal_s)
    etapas["entrada"] = {"mix": mix.name, "vocal": vocal and vocal.name, "base": baixo and baixo.name,
                         "harmonia": harmonia and harmonia.name, "variante": nome}
    etapas["confere_com_a_analise_sem_embrulho"] = True
    if comparar_com_cache is not None and comparar_com_cache.is_file():
        em_cache = json.loads(comparar_com_cache.read_text(encoding="utf-8"))
        etapas["igual_ao_cache_de_27_11"] = em_cache == json.loads(texto)
    ctx.json(f"{pasta}/etapas.json", etapas, versionado=versionado, musica=musica, indentar=True,
             origem="captura/analise.py: intermediários de remixer.analise.analisar", tolerancia="discretas")
    print(f"    {resultado.bpm:.2f} BPM, {resultado.tonalidade.nome}, {len(resultado.inicios_compasso) - 1} compassos, "
          f"{len(resultado.secoes)} seções")


def _stems_do_instrumental(ctx: base.Contexto) -> tuple[Path, Path]:
    """`instrumental.wav` = tudo menos o vocal, como o UVR entrega, ao lado do vocal do Demucs sintético."""
    pasta = ctx.musica_sintetica()
    destino = ctx.scratch / "sintetica_uvr"
    destino.mkdir(exist_ok=True)
    partes = [sf.read(pasta / "stems" / f"{n}.wav", dtype="float32")[0] for n in ("drums", "bass", "other")]
    sf.write(destino / "instrumental.wav", sum(partes), 44100)
    sf.write(destino / "vocals.wav", sf.read(pasta / "stems" / "vocals.wav", dtype="float32")[0], 44100)
    return destino / "vocals.wav", destino / "instrumental.wav"


def rodar(ctx: base.Contexto) -> None:
    pasta = ctx.musica_sintetica()
    stems = pasta / "stems"
    mix = pasta / "musica_teste.wav"
    # Sintética, versionada. Só a variante completa grava os arrays pesados e o início do sinal a 22.050 Hz.
    _rodar_uma(ctx, "completa", mix, stems / "vocals.wav", stems / "bass.wav", stems / "other.wav",
               pasta="analise/sintetica-completa", versionado=True, musica=None, pesado=True, parcial_do_sinal_s=10.0)
    vocal_uvr, instrumental = _stems_do_instrumental(ctx)
    _rodar_uma(ctx, "instrumental", mix, vocal_uvr, instrumental, instrumental,
               pasta="analise/sintetica-instrumental", versionado=True, musica=None, pesado=False)
    _rodar_uma(ctx, "so-mix", mix, None, None, None,
               pasta="analise/sintetica-so-mix", versionado=True, musica=None, pesado=False)

    # Reais, locais (sem limite de tamanho).
    for musica in ctx.musicas_reais():
        if musica.pasta_stems is None:
            ctx.avisar(f"{musica.titulo}: sem stems em .stems/htdemucs; análise real pulada.")
            continue
        cache = next(iter((base.RAIZ / ".stems" / "analises").glob(f"{musica.mp3.stem}_*.json")), None) \
            if musica.chave == "guess" else None
        _rodar_uma(ctx, musica.chave, musica.mp3, musica.pasta_stems / "vocals.wav", musica.pasta_stems / "bass.wav",
                   musica.pasta_stems / "other.wav", pasta="analise", versionado=False, musica=musica.chave, pesado=True,
                   comparar_com_cache=cache)
