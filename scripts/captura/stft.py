"""Tarefa 6.1 (acrescentada depois da Fase 1): fixtures de STFT e janelas para a porta de FFT/STFT com vDSP.

`librosa.stft(y, n_fft, hop_length=n_fft // 4, window="hann", center=True, pad_mode="constant")` em float32 (saída complex64, guardada como
float32 com o último eixo (re, im)) e `librosa.istft(..., length=len(y))`; mais `np.hanning(M)` (simétrica) e a Hann periódica
(`scipy.signal.get_window("hann", M, fftbins=True)`), que são as duas janelas que o código Python usa.
"""
from __future__ import annotations

import librosa
import numpy as np
import scipy.signal as ss

from . import base

GRUPO = "stft"
DESCRICAO = "librosa.stft/istft (Hann periódica, center=True, pad constant) e as janelas hanning"

N = 8192
N_FFTS = (512, 1024, 2048, 4096)
TAMANHOS_DE_JANELA = (1, 2, 3, 5, 64, 512, 1024, 2048)


def rodar(ctx: base.Contexto) -> None:
    rng = np.random.default_rng(5)
    t = np.arange(N) / 22050
    sinais = {
        "ruido": (rng.standard_normal(N) * 0.3).astype(np.float32),
        "tons_e_impulso": (0.5 * np.sin(2 * np.pi * 1000 * t) + 0.25 * np.sin(2 * np.pi * 3170 * t) + np.where(np.arange(N) == 3000, 1.0, 0.0)).astype(np.float32),
    }
    indice = []
    for nome, y in sinais.items():
        ctx.npy(f"stft/{nome}.npy", y, origem=f"float32, {N} amostras", tolerancia="espectral")
        for n_fft in N_FFTS:
            hop = n_fft // 4
            S = librosa.stft(y, n_fft=n_fft, hop_length=hop, window="hann", center=True, pad_mode="constant")
            assert S.dtype == np.complex64
            yr = librosa.istft(S, hop_length=hop, window="hann", center=True, length=len(y))
            assert yr.dtype == np.float32
            ctx.npy(f"stft/{nome}_stft_{n_fft}.npy", np.stack([S.real, S.imag], axis=-1).astype(np.float32),
                    origem=f"librosa.stft({nome}, n_fft={n_fft}, hop_length={hop}, window='hann', center=True, pad_mode='constant'), (freq, quadros, 2)",
                    tolerancia="espectral")
            ctx.npy(f"stft/{nome}_istft_{n_fft}.npy", yr, origem=f"librosa.istft(stft, hop_length={hop}, window='hann', center=True, length={N})",
                    tolerancia="espectral")
            indice.append({"sinal": nome, "n_fft": n_fft, "hop": hop, "quadros": int(S.shape[1]), "frequencias": int(S.shape[0])})
    janelas = {}
    for m in TAMANHOS_DE_JANELA:
        janelas[f"hanning_{m}"] = np.hanning(m)
        janelas[f"hann_periodica_{m}"] = ss.get_window("hann", m, fftbins=True)
    ctx.json("stft/janelas.json", {k: v.tolist() for k, v in janelas.items()}, origem="np.hanning(M) e scipy.signal.get_window('hann', M, fftbins=True), float64",
             tolerancia="filtros")
    ctx.json("stft/stft.json", {"casos": indice, "n": N, "janela": "hann periódica", "center": True, "pad_mode": "constant"},
             origem="captura/stft.py", tolerancia="exato", indentar=True)
