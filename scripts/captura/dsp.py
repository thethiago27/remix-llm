"""Tarefa 2.5: DSP, efeitos, esticamento e loudness.

* `butter`: cada configuração que o código usa de fato, registrada durante a geração da música sintética, uma
  análise e os renders dos planos `completo_house` e `completo_funk` (o kit funk usa outros filtros), interceptando o nome no namespace de cada módulo (os módulos fazem
  `from scipy.signal import butter`). Cada uma passa por `sosfilt` e `sosfiltfilt` em cinco sinais (float64).
* Efeitos do render (pedalboard), as varreduras do `LadderFilter` de `_varrer_filtro_com_cauda`, o limiter.
* `time_stretch` com as três opções por stem, cinco fatores e três transposições; afinação com formantes.
* pyloudnorm em senoides, ruído e estéreo assimétrico.

Os sinais são curtos de propósito: o orçamento das fixtures versionadas é de 2 MB por arquivo e 25 MB no total.
"""
from __future__ import annotations

import inspect
import json
import re
from pathlib import Path
from typing import Any

import numpy as np
import pedalboard as pb
import pyloudnorm as pyln
import scipy.signal as ss
import soundfile as sf

from remixer import analise as A
from remixer import chops as Ch
from remixer import instrumentos as I
from remixer import render as R
from remixer import sintese as S
from remixer import web
from remixer.dominio import Analise, Plano
from remixer.separacao import Stems

from . import base, planos

GRUPO = "dsp"
DESCRICAO = "butter registrado, sosfilt/sosfiltfilt, efeitos, ladder, limiter, time_stretch, formantes e pyloudnorm"

SR = 44100
LEN = {"impulso": 256, "ruido": 1024, "varredura": 1024, "seno": 512, "vocal": 2048}
N_EFEITO = 6615  # 0,15 s, estéreo
N_LADDER = 13230  # 0,3 s, estéreo
N_STRETCH = 4410  # 0,1 s, estéreo
FATORES = (0.85, 0.95, 1.0, 1.05, 1.2)
TRANSPOSICOES = (-2, 0, 3)
FORMANTES = (-12.0, -5.5, 0.0, 7.0)
MAX_CONFIGS_DE_CHOPS = 3  # o corte do passa-alta dos chops depende de cada sílaba; guarda só as três primeiras


def _vocal_mais_forte(vocal: np.ndarray, n: int) -> np.ndarray:
    """A janela de n amostras de maior RMS entre 50 s e 60 s do vocal (refrão), para ter voz de verdade."""
    a, b = int(50 * SR), int(60 * SR)
    passo = n // 2
    inicios = range(a, b - n, passo)
    melhor = max(inicios, key=lambda i: float(np.sum(vocal[i:i + n].astype(np.float64) ** 2)))
    return vocal[melhor:melhor + n]


def _sinais(vocal_mono: np.ndarray) -> dict[str, np.ndarray]:
    n = LEN
    t = np.arange(n["varredura"]) / SR
    impulso = np.zeros(n["impulso"]); impulso[0] = 1.0
    sinais = {
        "impulso": impulso,
        "ruido": np.random.default_rng(7).standard_normal(n["ruido"]),
        "varredura": ss.chirp(t, f0=20.0, t1=t[-1], f1=20000.0, method="logarithmic"),
        "seno": 10 ** (-20 / 20) * np.sin(2 * np.pi * 1000.0 * np.arange(n["seno"]) / SR),
        "vocal": _vocal_mais_forte(vocal_mono, n["vocal"]).astype(np.float64),
    }
    return sinais


def _normalizar_butter(args: tuple, kwargs: dict) -> dict:
    ligado = inspect.signature(ss.butter).bind(*args, **kwargs)
    ligado.apply_defaults()
    p = dict(ligado.arguments)
    wn = p["Wn"]
    p["Wn"] = [float(x) for x in np.atleast_1d(wn)] if np.ndim(wn) else float(wn)
    return {"N": int(p["N"]), "Wn": p["Wn"], "btype": p["btype"], "analog": bool(p["analog"]), "output": p["output"],
            "fs": None if p["fs"] is None else float(p["fs"])}


def _registrar_butter(ctx: base.Contexto, analise: Analise, planos_dict: list[dict]) -> tuple[list[dict], dict]:
    """Roda geração da música, análise e renders (house e funk, porque o kit funk usa outros filtros) sob interceptação."""
    reg = base.Registrador()
    alvos = [(M, "butter") for M in (R, Ch, I, S)] + [(ss, "butter")]
    pasta = ctx.musica_sintetica()
    with base.interceptar(alvos, reg):
        web._gerar_musica_demo(ctx.scratch / "sintetica_dsp")  # `from scipy.signal import butter` dentro da função
        A.analisar(pasta / "musica_teste.wav", pasta / "stems" / "vocals.wav", pasta / "stems" / "bass.wav",
                   pasta / "stems" / "other.wav")
        n_antes_do_render = len(reg.chamadas)
        stems = Stems(pasta / "stems")
        audio = {"vocal": stems.carregar("vocals", SR), "bateria": stems.carregar("drums", SR),
                 "harmonia": stems.carregar_harmonia(SR)}
        for plano_dict in planos_dict:
            R.Renderizador(analise, audio).renderizar_com_buses(Plano.de_dict(plano_dict))
    # a análise só pode ter chamado butter entre a geração da música e o início do render
    unicas: dict[str, dict] = {}
    contagem: dict[str, int] = {}
    chops_vistos = 0
    for c in reg.chamadas:
        contagem[c.nome] = contagem.get(c.nome, 0) + 1
        cfg = _normalizar_butter(c.args, c.kwargs)
        chave = json.dumps(cfg, sort_keys=True)
        if chave not in unicas:
            if c.nome.startswith("remixer.chops"):
                if chops_vistos >= MAX_CONFIGS_DE_CHOPS:
                    continue
                chops_vistos += 1
            unicas[chave] = {**cfg, "origens": []}
        if c.nome not in unicas[chave]["origens"]:
            unicas[chave]["origens"].append(c.nome)
    print(f"  butter: {len(reg.chamadas)} chamadas, {len(unicas)} configurações únicas; por módulo: {contagem}")
    return list(unicas.values()), {**contagem, "_antes_do_render": n_antes_do_render}


def _butter_e_filtros(ctx: base.Contexto, analise: Analise, planos_dict: list[dict], sinais: dict[str, np.ndarray]) -> None:
    configs, contagem = _registrar_butter(ctx, analise, planos_dict)
    ordem = list(sinais)
    deslocamentos, i = {}, 0
    for nome in ordem:
        deslocamentos[nome] = [i, i + len(sinais[nome])]
        i += len(sinais[nome])
    todos = np.concatenate([sinais[n] for n in ordem])
    sosfilt_out = np.zeros((len(configs), len(todos)))
    sosfiltfilt_out = np.zeros((len(configs), len(todos)))
    for k, cfg in enumerate(configs):
        sos = ss.butter(cfg["N"], cfg["Wn"], cfg["btype"], analog=cfg["analog"], output=cfg["output"], fs=cfg["fs"])
        cfg["sos"] = np.asarray(sos).tolist()
        for nome, (a, b) in deslocamentos.items():
            sosfilt_out[k, a:b] = ss.sosfilt(sos, sinais[nome])
            sosfiltfilt_out[k, a:b] = ss.sosfiltfilt(sos, sinais[nome])
    ctx.npy("dsp/butter_sosfilt.npy", sosfilt_out, origem="scipy.signal.sosfilt(butter(...), sinal), float64",
            tolerancia="filtros", extra={"layout": "configuracoes x (impulso|ruido|varredura|seno|vocal)"})
    ctx.npy("dsp/butter_sosfiltfilt.npy", sosfiltfilt_out, origem="scipy.signal.sosfiltfilt(butter(...), sinal), float64",
            tolerancia="filtros", extra={"layout": "configuracoes x (impulso|ruido|varredura|seno|vocal)"})
    ctx.json("dsp/butter.json", {
        "descricao": "Configurações únicas de scipy.signal.butter usadas por remixer.render, chops, instrumentos e sintese.",
        "chamadas_por_modulo": contagem, "sinais": {n: {"amostras": len(sinais[n]), "intervalo": deslocamentos[n]} for n in ordem},
        "taxa": SR, "configuracoes": configs,
    }, origem="captura/dsp.py: butter interceptado no namespace de cada módulo", tolerancia="filtros", indentar=True)
    ctx.json("dsp/sinais.json", {
        "taxa": SR,
        "impulso": {"amostras": LEN["impulso"], "formula": "x[0] = 1"},
        "ruido": {"amostras": LEN["ruido"], "formula": "numpy.random.default_rng(7).standard_normal(n), float64"},
        "varredura": {"amostras": LEN["varredura"], "formula": "scipy.signal.chirp(t, f0=20, t1=t[-1], f1=20000, method='logarithmic'), t = arange(n)/sr"},
        "seno": {"amostras": LEN["seno"], "formula": "10**(-20/20) * sin(2*pi*1000*arange(n)/sr)"},
        "vocal": {"amostras": LEN["vocal"], "formula": "janela de maior energia entre 50 s e 60 s do stem vocals.wav sintético (PCM_16 -> float32 -> float64)"},
        "sha256": {n: base.sha256_array(v) for n, v in sinais.items()},
    }, origem="captura/dsp.py", tolerancia="exato", indentar=True)
    ctx.npy("dsp/sinais_entrada.npy", todos, origem="concatenação dos cinco sinais de teste, float64", tolerancia="exato",
            extra={"intervalos": deslocamentos})


# --------------------------------------------------------------------------------------------------
# Efeitos
# --------------------------------------------------------------------------------------------------

def _efeitos(bpm: float = 124.0) -> dict[str, list]:
    tempo = 60.0 / bpm
    reverb_sinte = lambda sala, molhado: pb.Reverb(room_size=sala, wet_level=molhado, dry_level=0.9, width=1.0)  # noqa: E731
    return {
        "hp_150": [pb.HighpassFilter(cutoff_frequency_hz=150)],
        "hp_200": [pb.HighpassFilter(cutoff_frequency_hz=200)],
        "lp_2500": [pb.LowpassFilter(cutoff_frequency_hz=2500)],
        "compressor_vocal": [pb.Compressor(threshold_db=-20, ratio=3, attack_ms=5, release_ms=120)],
        "compressor_master_funk": [pb.Compressor(threshold_db=-12, ratio=3, attack_ms=30, release_ms=80)],
        "compressor_master_house": [pb.Compressor(threshold_db=-14, ratio=2, attack_ms=15, release_ms=150)],
        "compressor_chops": [pb.Compressor(threshold_db=-18, ratio=3, attack_ms=3, release_ms=80)],
        "compressor_bateria_funk": [pb.Compressor(threshold_db=-16, ratio=4, attack_ms=6, release_ms=50)],
        "reverb_vocal_house": [pb.Reverb(room_size=0.4, wet_level=0.12, dry_level=0.95)],
        "reverb_vocal_funk": [pb.Reverb(room_size=0.4, wet_level=0.04, dry_level=0.95)],
        "reverb_vocal_distante": [pb.Reverb(room_size=0.9, damping=0.4, wet_level=0.35, dry_level=0.7)],
        "reverb_sinte_supersaw": [reverb_sinte(0.75, 0.22)],
        "reverb_sinte_pluck": [reverb_sinte(0.5, 0.15)],
        "reverb_sinte_piano": [reverb_sinte(0.4, 0.12)],
        "reverb_sinte_orgao": [reverb_sinte(0.3, 0.08)],
        "reverb_chops": [pb.Reverb(room_size=0.3, wet_level=0.1, dry_level=0.95)],
        "delay_chops": [pb.Delay(delay_seconds=0.75 * tempo, feedback=0.3, mix=0.22)],
        "delay_sinte_pluck": [pb.Delay(delay_seconds=0.75 * tempo, feedback=0.3, mix=0.25)],
        "distorcao_bateria_funk": [pb.Distortion(drive_db=9)],
        "distorcao_808_funk": [pb.Distortion(drive_db=6)],
        "ganho_menos_6": [pb.Gain(gain_db=-6)],
        "ganho_menos_4": [pb.Gain(gain_db=-4)],
        # cadeias como o render monta (a CadeiaOffline do C++ precisa casar com elas, com latência e blocos)
        "cadeia_vocal_seco": [pb.HighpassFilter(cutoff_frequency_hz=150), pb.Compressor(threshold_db=-20, ratio=3, attack_ms=5, release_ms=120)],
        "cadeia_chops": [pb.HighpassFilter(cutoff_frequency_hz=200), pb.Compressor(threshold_db=-18, ratio=3, attack_ms=3, release_ms=80),
                         pb.Delay(delay_seconds=0.75 * tempo, feedback=0.3, mix=0.22), pb.Reverb(room_size=0.3, wet_level=0.1, dry_level=0.95)],
        "cadeia_sinte_pluck": [pb.HighpassFilter(cutoff_frequency_hz=150), pb.Delay(delay_seconds=0.75 * tempo, feedback=0.3, mix=0.25),
                               reverb_sinte(0.5, 0.15)],
        "cadeia_bateria_funk": [pb.Compressor(threshold_db=-16, ratio=4, attack_ms=6, release_ms=50), pb.Distortion(drive_db=9),
                                pb.Gain(gain_db=-6)],
        "cadeia_808_funk": [pb.Distortion(drive_db=6), pb.LowpassFilter(cutoff_frequency_hz=2500), pb.Gain(gain_db=-4)],
    }


def _descrever(plugin) -> str:
    """Classe e parâmetros públicos do plugin, sem o endereço de memória que o repr() traz."""
    parametros = {n: getattr(plugin, n) for n in sorted(dir(plugin)) if not n.startswith("_") and not callable(getattr(plugin, n))
                  and isinstance(getattr(plugin, n), (int, float, bool, str))}
    return f"{type(plugin).__name__}({', '.join(f'{k}={v!r}' for k, v in parametros.items())})"


def _conferir_cobertura_de_efeitos() -> list[str]:
    """Toda classe do pedalboard que o código usa precisa estar coberta aqui."""
    usadas: set[str] = set()
    for arquivo in Path(R.__file__).parent.glob("*.py"):
        usadas |= set(re.findall(r"\bpb\.([A-Z][A-Za-z]+)\(", arquivo.read_text(encoding="utf-8")))
        usadas |= set(re.findall(r"\bpb\.(LadderFilter|BrickwallLimiter)\b", arquivo.read_text(encoding="utf-8")))
    cobertas = {"HighpassFilter", "LowpassFilter", "Compressor", "Reverb", "Delay", "Distortion", "Gain", "Pedalboard",
                "LadderFilter", "BrickwallLimiter"}
    faltando = sorted(usadas - cobertas)
    if faltando:
        raise base.ErroDeCaptura(f"Classes do pedalboard usadas no código e sem fixture: {faltando}")
    return sorted(usadas)


def _estereo(sinais: dict[str, np.ndarray], n: int) -> np.ndarray:
    """L = ruído (semente 7, -12 dB), R = vocal (pico em 0,5): níveis acima do limiar dos compressores e canais descorrelacionados."""
    esq = np.random.default_rng(7).standard_normal(n) * 0.25
    voc = _VOCAL_LONGO[:n].astype(np.float64)
    voc = voc / (np.max(np.abs(voc)) + 1e-12) * 0.5
    return np.stack([esq, voc]).astype(np.float32)


_VOCAL_LONGO: np.ndarray = np.zeros(0)


def _efeitos_e_ladder(ctx: base.Contexto) -> None:
    usadas = _conferir_cobertura_de_efeitos()
    entrada = _estereo({}, N_EFEITO)
    efeitos = _efeitos()
    saidas = np.zeros((len(efeitos), 2, N_EFEITO), np.float32)
    for k, (nome, cadeia) in enumerate(efeitos.items()):
        saidas[k] = pb.Pedalboard(cadeia)(entrada, SR)
    ctx.npy("dsp/efeitos_entrada.npy", entrada, origem="estéreo: L ruído semente 7 x0,25; R vocal sintético com pico 0,5", tolerancia="exato",
            extra={"layout": "canais x amostras", "taxa": SR})
    ctx.npy("dsp/efeitos_saidas.npy", saidas, origem="pedalboard.Pedalboard(cadeia)(entrada, 44100)", tolerancia="efeitos",
            extra={"layout": "efeitos x canais x amostras", "taxa": SR})
    ctx.json("dsp/efeitos.json", {"classes_do_pedalboard_usadas_no_codigo": usadas, "efeitos": list(efeitos),
                                  "descricao": {n: [_descrever(p) for p in c] for n, c in efeitos.items()}, "pedalboard": pb.__version__},
             origem="captura/dsp.py", tolerancia="efeitos", indentar=True)

    # LadderFilter com as varreduras de `_varrer_filtro_com_cauda`
    audio = _estereo({}, N_LADDER)
    casos = [
        ("lpf24_abrindo", pb.LadderFilter.Mode.LPF24, 250.0, 0.15, 250.0, 18000.0, N_LADDER, 0),
        ("hpf24_fechando", pb.LadderFilter.Mode.HPF24, 30.0, 0.12, 30.0, 1100.0, N_LADDER, 0),
        ("hpf12_riser", pb.LadderFilter.Mode.HPF12, 300.0, 0.2, 300.0, 7000.0, N_LADDER, 0),
        ("lpf24_com_cauda_e_crossfade", pb.LadderFilter.Mode.LPF24, 250.0, 0.15, 250.0, 18000.0, 9000, 661),
    ]
    saida_ladder = np.zeros((len(casos), 2, N_LADDER), np.float32)
    for k, (nome, modo, corte, res, ini, fim, dur, cf) in enumerate(casos):
        filtro = pb.LadderFilter(mode=modo, cutoff_hz=corte, resonance=res)
        saida_ladder[k] = R._varrer_filtro_com_cauda(audio.copy(), filtro, ini, fim, dur, SR, crossfade_fim=cf)
    ctx.npy("dsp/ladder_entrada.npy", audio, origem="estéreo de efeitos_entrada, 0,3 s", tolerancia="exato")
    ctx.npy("dsp/ladder_saidas.npy", saida_ladder, origem="remixer.render._varrer_filtro_com_cauda(audio, LadderFilter, ...)",
            tolerancia="efeitos", extra={"layout": "casos x canais x amostras"})
    ctx.json("dsp/ladder.json", {"bloco": 128, "casos": [{"nome": c[0], "modo": str(c[1]), "corte_inicial_hz": c[2], "ressonancia": c[3],
                                                         "inicio_hz": c[4], "fim_hz": c[5], "duracao_varredura": c[6], "crossfade_fim": c[7]}
                                                        for c in casos]},
             origem="captura/dsp.py", tolerancia="efeitos", indentar=True)

    # BrickwallLimiter (true peak) num sinal que estoura o teto
    forte = np.stack([np.random.default_rng(11).standard_normal(N_LADDER), np.random.default_rng(12).standard_normal(N_LADDER)]) * 1.2
    forte = forte.astype(np.float32)
    teto = pb.BrickwallLimiter(ceiling_db=-1.0, release_ms=80, lookahead_ms=5.0, true_peak=True)
    ctx.npy("dsp/limiter_entrada.npy", forte, origem="ruído semente 11 (L) e 12 (R) x1,2, float32", tolerancia="exato")
    ctx.npy("dsp/limiter_saida.npy", teto(forte.copy(), SR), origem="pedalboard.BrickwallLimiter(ceiling_db=-1, release_ms=80, lookahead_ms=5, true_peak=True)",
            tolerancia="efeitos")


# --------------------------------------------------------------------------------------------------
# Esticamento, afinação e loudness
# --------------------------------------------------------------------------------------------------

def _trecho_estereo(stems: Stems, nome: str, n: int, inicio_s: float = 60.0) -> np.ndarray:
    return np.ascontiguousarray(stems.carregar(nome, SR)[:, int(inicio_s * SR): int(inicio_s * SR) + n])


def _time_stretch(ctx: base.Contexto) -> None:
    stems = Stems(ctx.musica_sintetica() / "stems")
    entradas = {"vocal": _trecho_estereo(stems, "vocals", N_STRETCH), "bateria": _trecho_estereo(stems, "drums", N_STRETCH),
                "outros": _trecho_estereo(stems, "other", N_STRETCH)}
    ctx.npy("dsp/time_stretch_entradas.npy", np.stack(list(entradas.values())), origem="stems sintéticos a partir de 60 s, 0,1 s estéreo",
            tolerancia="exato", extra={"ordem": list(entradas), "layout": "stems x canais x amostras"})
    indice = []
    for nome, trecho in entradas.items():
        stem = {"vocal": "vocal", "bateria": "bateria", "outros": "harmonia"}[nome]
        opcoes = R._opcoes_time_stretch(stem)
        pedacos = []
        for fator in FATORES:
            for transposicao in TRANSPOSICOES:
                saida = pb.time_stretch(np.ascontiguousarray(trecho), SR, stretch_factor=fator,
                                        pitch_shift_in_semitones=float(transposicao), **opcoes)
                indice.append({"stem": nome, "fator": fator, "transposicao": transposicao, "amostras_de_saida": int(saida.shape[1]),
                               "opcoes": opcoes, "inicio_no_arquivo": sum(p.shape[1] for p in pedacos)})
                pedacos.append(saida.astype(np.float32))
        ctx.npy(f"dsp/time_stretch_{nome}.npy", np.concatenate(pedacos, axis=1),
                origem=f"pedalboard.time_stretch(trecho, 44100, stretch_factor, pitch_shift_in_semitones, **{opcoes})",
                tolerancia="rubberband", extra={"layout": "canais x amostras concatenadas na ordem de time_stretch.json"})
    formantes = np.stack([pb.time_stretch(np.ascontiguousarray(entradas["vocal"]), SR, stretch_factor=1.0, pitch_shift_in_semitones=s,
                                          preserve_formants=True) for s in FORMANTES])
    ctx.npy("dsp/afinacao_formantes.npy", formantes.astype(np.float32),
            origem="pedalboard.time_stretch(vocal, stretch_factor=1.0, pitch_shift_in_semitones=s, preserve_formants=True)",
            tolerancia="rubberband", extra={"semitons": list(FORMANTES), "layout": "ajustes x canais x amostras"})
    ctx.json("dsp/time_stretch.json", {"taxa": SR, "fatores": FATORES, "transposicoes": TRANSPOSICOES, "formantes_semitons": FORMANTES,
                                       "pedalboard": pb.__version__, "chamadas": indice},
             origem="captura/dsp.py", tolerancia="rubberband", indentar=True)


def _loudness(ctx: base.Contexto) -> None:
    t = np.arange(3 * SR) / SR
    seno = lambda nivel, f=1000.0: 10 ** (nivel / 20) * np.sin(2 * np.pi * f * t)  # noqa: E731
    casos = {
        "seno_1k_menos_20": seno(-20), "seno_1k_menos_10": seno(-10), "seno_100_menos_6": seno(-6, 100.0), "seno_8k_menos_6": seno(-6, 8000.0),
        "ruido_semente_7": np.random.default_rng(7).standard_normal(len(t)) * 0.1,
        "estereo_assimetrico": np.stack([seno(-12, 440.0), np.random.default_rng(7).standard_normal(len(t)) * 0.05], axis=1),
        "gate_relativo": np.concatenate([seno(-50), seno(-10), seno(-30)]),
        "silencio": np.zeros(len(t)), "curto_0_3_s": seno(-10)[: int(0.3 * SR)],
    }
    resultados = {}
    for nome, sinal in casos.items():
        medidor = pyln.Meter(SR)
        try:
            valor = float(medidor.integrated_loudness(sinal))
            resultados[nome] = {"lufs": None if not np.isfinite(valor) else valor, "valor_bruto": repr(valor)}
        except ValueError as erro:
            resultados[nome] = {"erro": str(erro)}
        resultados[nome]["amostras"] = int(len(sinal)); resultados[nome]["canais"] = 1 if sinal.ndim == 1 else sinal.shape[1]
        resultados[nome]["sha256_da_entrada"] = base.sha256_array(sinal)
    meter = pyln.Meter(SR)
    filtros = {nome: {"b": np.asarray(f.b).tolist(), "a": np.asarray(f.a).tolist()} for nome, f in meter._filters.items()}
    ctx.json("dsp/loudness.json", {"taxa": SR, "pyloudnorm": pyln.__version__ if hasattr(pyln, "__version__") else "0.2.0",
                                   "bloco_s": meter.block_size, "formulas": "seno(nivel, f) = 10**(nivel/20)*sin(2*pi*f*t), t = arange(3*sr)/sr; ruido = default_rng(7).standard_normal*0.1",
                                   "filtros_k": filtros, "casos": resultados}, origem="pyloudnorm.Meter(44100).integrated_loudness",
             tolerancia="lufs", indentar=True)


def rodar(ctx: base.Contexto) -> None:
    global _VOCAL_LONGO
    pasta = ctx.musica_sintetica()
    stems = Stems(pasta / "stems")
    vocal_44 = stems.carregar("vocals", SR).mean(axis=0)
    _VOCAL_LONGO = _vocal_mais_forte(vocal_44, max(N_EFEITO, N_LADDER))
    analise = Analise.de_dict(json.loads((ctx.versionado / "analise/sintetica-completa/analise.json").read_text(encoding="utf-8"))) \
        if (ctx.versionado / "analise/sintetica-completa/analise.json").is_file() else \
        A.analisar(pasta / "musica_teste.wav", pasta / "stems" / "vocals.wav", pasta / "stems" / "bass.wav", pasta / "stems" / "other.wav")
    de_teste = planos.planos_de_teste(analise)
    _butter_e_filtros(ctx, analise, [de_teste["completo_house"], de_teste["completo_funk"]], _sinais(vocal_44))
    _efeitos_e_ladder(ctx)
    _time_stretch(ctx)
    _loudness(ctx)
