"""Tarefa 6.4 (acrescentada depois da Fase 1): fixtures para a porta do `rm_audio_converter`.

Cada caso é um array float32 (canais x 8.000 amostras) e a saída de `librosa.resample(..., res_type="soxr_hq")` canal a canal
(com `fix_length` para `ceil(N * razão)`), que é o que `librosa.load(sr=..., mono=False)` faz. Mais `librosa.to_mono` para 2 e 3 canais.
"""
from __future__ import annotations

import librosa
import numpy as np

from . import base

GRUPO = "reamostragem"
DESCRICAO = "librosa.resample (soxr_hq) e to_mono em casos curtos, para a porta do rm_audio_converter"

N = 8000
CASOS = [  # (taxa de entrada, taxa de saída, canais)
    (44100, 22050, 1), (44100, 22050, 2), (22050, 44100, 2), (48000, 44100, 2), (44100, 48000, 1), (96000, 22050, 2),
    (32000, 44100, 2), (44100, 44100, 2), (88200, 22050, 1), (44100, 22050, 3),
]


def rodar(ctx: base.Contexto) -> None:
    indice = []
    for i, (a, b, canais) in enumerate(CASOS):
        rng = np.random.default_rng(100 + i)
        t = np.arange(N) / a
        x = np.stack([0.4 * np.sin(2 * np.pi * (440 * (c + 1)) * t) + 0.2 * rng.standard_normal(N) for c in range(canais)]).astype(np.float32)
        saida = np.stack([librosa.resample(x[c], orig_sr=a, target_sr=b, res_type="soxr_hq") for c in range(canais)])
        assert saida.dtype == np.float32
        ctx.npy(f"reamostragem/entrada_{i}.npy", x, origem="float32 (canais x 8000): senoide + ruído com semente 100 + i",
                tolerancia="espectral", extra={"taxa": a})
        ctx.npy(f"reamostragem/saida_{i}.npy", saida, origem=f"librosa.resample(canal, orig_sr={a}, target_sr={b}, res_type='soxr_hq') por canal",
                tolerancia="espectral", extra={"taxa": b})
        indice.append({"caso": i, "taxa_entrada": a, "taxa_saida": b, "canais": canais, "amostras_entrada": N, "amostras_saida": int(saida.shape[1]),
                       "amostras_esperadas": int(np.ceil(N * (b / a)))})
    mono = {}
    for canais in (2, 3):
        rng = np.random.default_rng(900 + canais)
        y = (rng.standard_normal((canais, 1000)) * 0.3).astype(np.float32)
        m = librosa.to_mono(y)
        assert m.dtype == np.float32
        ctx.npy(f"reamostragem/mono_entrada_{canais}.npy", y, origem="float32 aleatório", tolerancia="exato")
        ctx.npy(f"reamostragem/mono_saida_{canais}.npy", m, origem="librosa.to_mono(y) = np.mean(y, axis=0), float32", tolerancia="exato")
        mono[str(canais)] = {"arquivo_entrada": f"mono_entrada_{canais}.npy", "arquivo_saida": f"mono_saida_{canais}.npy"}
    ctx.json("reamostragem/reamostragem.json", {"casos": indice, "mono": mono, "res_type": "soxr_hq", "soxr": "1.1.0 (libsoxr 0.1.3-14-ga66f3ee)"},
             origem="captura/reamostragem.py", tolerancia="exato", indentar=True)
