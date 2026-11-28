"""Sintetizadores das camadas melódicas, inspirados nos timbres de EDM comercial.

- supersaw: 7 serras desafinadas abertas no estéreo (big room, future rave, trance).
- pluck: harmônicos que apagam do agudo para o grave (future house, brazilian bass).
- piano: parciais levemente inarmônicas, 3 cordas por nota e martelo (piano house).
- orgao: órgão de house dos anos 90, com percussão nos harmônicos.
- nota_slap: baixo de FM com "puxada" de afinação (slap house, brazilian bass).

Tudo é gerado nota a nota em numpy, de forma determinística (sementes fixas).
"""
from __future__ import annotations

from functools import lru_cache

import numpy as np
from scipy.signal import butter, sosfilt

SR = 44100
INSTRUMENTOS = ("supersaw", "pluck", "piano", "orgao")


def hz(midi: float) -> float:
    return 440.0 * 2 ** ((midi - 69) / 12)


def tocar(instrumento: str, notas: list[float], n: int, sr: int = SR) -> np.ndarray:
    """Um acorde (ou uma nota) de `n` amostras, estéreo (2, n)."""
    if not notas or n <= 0:
        return np.zeros((2, max(n, 0)), np.float32)
    gerador = {"supersaw": _supersaw, "pluck": _pluck, "piano": _piano, "orgao": _orgao}[instrumento]
    saida = sum(gerador(nota, n, sr, i) for i, nota in enumerate(notas))
    return (saida / max(1.0, np.sqrt(len(notas)))).astype(np.float32)


def _serra(freq: float, n: int, sr: int, fase: float) -> np.ndarray:
    """Dente de serra sem aliasing grosseiro (PolyBLEP)."""
    passo = freq / sr
    t = (fase + passo * np.arange(1, n + 1)) % 1.0
    onda = 2 * t - 1
    inicio = t < passo
    x = t[inicio] / passo
    onda[inicio] -= x + x - x * x - 1
    fim = t > 1 - passo
    x = (t[fim] - 1) / passo
    onda[fim] -= x * x + x + x + 1
    return onda


def _envelope(n: int, sr: int, ataque: float, decaimento: float, sustentacao: float, soltura: float) -> np.ndarray:
    t = np.arange(n) / sr
    env = np.where(t < ataque, t / max(ataque, 1e-6),
                   sustentacao + (1 - sustentacao) * np.exp(-(t - ataque) / max(decaimento, 1e-6)))
    r = min(int(soltura * sr), n // 2)
    if r:
        env[-r:] *= np.linspace(1, 0, r)
    return env


def _supersaw(midi: float, n: int, sr: int, indice: int) -> np.ndarray:
    rng = np.random.default_rng(1000 + int(midi * 10) + indice)
    desafinacoes = (-24, -14, -6, 0, 6, 14, 24)  # cents
    esquerda, direita = np.zeros(n), np.zeros(n)
    for v, cents in enumerate(desafinacoes):
        onda = _serra(hz(midi) * 2 ** (cents / 1200), n, sr, rng.random())
        lado = (v - 3) / 3  # -1 (esquerda) … +1 (direita)
        esquerda += onda * (1 - 0.6 * max(lado, 0))
        direita += onda * (1 + 0.6 * min(lado, 0))
    estereo = np.stack([esquerda, direita]) / np.sqrt(len(desafinacoes))
    estereo = sosfilt(butter(2, 7000, "lowpass", fs=sr, output="sos"), estereo, axis=1)
    return estereo * _envelope(n, sr, 0.008, 0.25, 0.75, 0.06)


def _pluck(midi: float, n: int, sr: int, indice: int) -> np.ndarray:
    t = np.arange(n, dtype=np.float64) / sr
    f0 = hz(midi)
    som = np.zeros((2, n), dtype=np.float64)
    for lado, cents in ((0, -7), (1, 7)):
        f = f0 * 2 ** (cents / 1200)
        n_harm = int(min(9000.0, sr * 0.45) / f)
        if n_harm < 1:
            continue
        k = np.arange(1, n_harm + 1, dtype=np.float64)[:, None]
        # agudo apaga antes (vetorizado em k)
        som[lado] = np.sum(np.sin(2 * np.pi * f * k * t[None, :]) / k * np.exp(-t[None, :] * (4.0 + 9.0 * k)), axis=0)
    return som * _envelope(n, sr, 0.002, 0.3, 0.0, 0.03) * 1.3


def _piano(midi: float, n: int, sr: int, indice: int) -> np.ndarray:
    t = np.arange(n, dtype=np.float64) / sr
    f0 = hz(midi)
    inarmonicidade = 0.0004
    som = np.zeros(n, dtype=np.float64)
    limite_hz = min(10000.0, sr * 0.45)
    for cents in (-1.5, 0.0, 1.5):  # três cordas por nota
        f = f0 * 2 ** (cents / 1200)
        n_harm = min(24, int(limite_hz / f))
        if n_harm < 1:
            continue
        k = np.arange(1, n_harm + 1, dtype=np.float64)[:, None]
        fk = k * f * np.sqrt(1.0 + inarmonicidade * k * k)
        som += np.sum(
            np.sin(2 * np.pi * fk * t[None, :]) / (k ** 1.2) * np.exp(-t[None, :] * (0.9 + 0.45 * k)),
            axis=0,
        )
    seed_martelo = 7 + abs(int(round(midi * 10))) + indice * 31  # evita ruído idêntico em fase nas notas do acorde
    martelo = sosfilt(butter(2, [1500, 5000], "bandpass", fs=sr, output="sos"),
                      np.random.default_rng(seed_martelo).standard_normal(n)) * np.exp(-t / 0.004) * 0.3
    som = (som / 3 + martelo) * _envelope(n, sr, 0.002, 10.0, 1.0, 0.08)
    lado = np.clip((midi - 60) / 24, -1, 1)  # graves à esquerda, agudos à direita, como num piano
    return np.stack([som * (1 - 0.3 * max(lado, 0)), som * (1 + 0.3 * min(lado, 0))]) * 0.9


def _orgao(midi: float, n: int, sr: int, indice: int) -> np.ndarray:
    t = np.arange(n, dtype=np.float64) / sr
    f0 = hz(midi)
    harmonicos = ((1, 1.0), (2, 0.8), (3, 0.55), (4, 0.35), (6, 0.2), (8, 0.12))
    env = _envelope(n, sr, 0.003, 0.15, 0.6, 0.04)
    canais = []
    for cents in (-4.0, 4.0):  # leve abertura estéreo (chorus/rotary)
        f = f0 * 2 ** (cents / 1200)
        som = np.zeros(n, dtype=np.float64)
        for k, amp in harmonicos:
            if f * k >= sr * 0.45:
                continue
            percussao = 1 + (1.5 * np.exp(-t / 0.06) if k in (2, 3) else 0)  # o "clique" do órgão de house
            som += amp * percussao * np.sin(2 * np.pi * f * k * t)
        canais.append(np.tanh(0.6 * som) * env)
    return np.stack(canais) * 0.8


@lru_cache(maxsize=256)
def nota_slap(midi: int, n: int, sr: int = SR) -> np.ndarray:
    """Baixo de brazilian bass / slap house: FM com índice que cai rápido (o "estalo") e uma puxada
    de afinação de meio tom para cima no ataque."""
    if n <= 0:
        return np.zeros(0, np.float32)
    t = np.arange(n) / sr
    f0 = hz(midi)
    frequencia = f0 * 2 ** (-0.5 * np.exp(-t / 0.02) / 12)
    fase = 2 * np.pi * np.cumsum(frequencia) / sr
    indice = 4.5 * np.exp(-t / 0.035) + 0.7
    som = np.sin(fase + indice * np.sin(fase))
    som = np.tanh(1.8 * som) * _envelope(n, sr, 0.002, 0.18, 0.35, 0.02)
    return sosfilt(butter(2, 3200, "lowpass", fs=sr, output="sos"), som).astype(np.float32) * 0.9


def caixa_de_rolo(sr: int = SR, pitch_semitons: float = 0.0) -> np.ndarray:
    """Caixa curta e brilhante para o rufar do build (big room)."""
    t = np.arange(int(0.12 * sr)) / sr
    fator = 2 ** (pitch_semitons / 12)
    baixa, alta = min(1800 * fator, sr * 0.42), min(9000 * fator, sr * 0.46)
    ruido = sosfilt(butter(2, [baixa, alta], "bandpass", fs=sr, output="sos"),
                    np.random.default_rng(21).standard_normal(len(t))) * np.exp(-t / 0.035)
    corpo = np.sin(2 * np.pi * (210 * fator) * t) * np.exp(-t / 0.03) * 0.6
    som = np.tanh(2.0 * (ruido / (np.abs(ruido).max() + 1e-9) + corpo))
    r = min(int(0.006 * sr), len(som) // 2)
    if r > 0:
        som[-r:] *= np.linspace(1, 0, r)
    return (som / (np.abs(som).max() + 1e-9)).astype(np.float32)


def impacto(n: int, sr: int = SR) -> np.ndarray:
    """Impacto do drop: sub mono que despenca de 90 para 35 Hz + prato de ruído estéreo aberto."""
    if n <= 0:
        return np.zeros((2, 0), np.float32)
    t = np.arange(n) / sr
    frequencia = 35 + 55 * np.exp(-t / 0.15)
    sub = np.tanh(1.5 * np.sin(2 * np.pi * np.cumsum(frequencia) / sr) * np.exp(-t / 0.7))
    sos = butter(2, 3500, "highpass", fs=sr, output="sos")
    decaimento = np.exp(-t / 0.9) * 0.25
    prato_l = sosfilt(sos, np.random.default_rng(22).standard_normal(n)) * decaimento
    prato_r = sosfilt(sos, np.random.default_rng(23).standard_normal(n)) * decaimento
    return np.stack([sub + prato_l, sub + prato_r]).astype(np.float32)
