"""A "lib de instrumentos" do exemplo.

Bateria: usa kick.wav, clap.wav, hat.wav e perc.wav de uma pasta, se você tiver; senão sintetiza em código.
Baixo: sempre sintetizado, porque precisa seguir o tom da música. Três timbres: sintetizado (curto,
seno + dente de serra, para house), 808 (seno com queda de afinação e cauda longa, para funk e trap)
e slap (FM estalado em instrumentos.py, para brazilian bass).
"""
from __future__ import annotations

from dataclasses import dataclass
from functools import lru_cache
from pathlib import Path

import librosa
import numpy as np
from scipy.signal import butter, sosfilt

SR = 44100


@dataclass(frozen=True)
class KitDeBateria:
    kick: np.ndarray
    clap: np.ndarray
    hat: np.ndarray
    perc: np.ndarray

    @classmethod
    def carregar(cls, pasta: Path | None, sr: int = SR, estilo: str = "house") -> KitDeBateria:
        if estilo == "funk":
            sintetizado = {"kick": _kick_funk(sr), "clap": _tapa_funk(sr), "hat": _hat_funk(sr), "perc": _tambor_funk(sr)}
        else:
            sintetizado = {"kick": _kick(sr), "clap": _clap(sr), "hat": _hat(sr), "perc": _tambor(sr)}
        if pasta:
            for nome in sintetizado:
                arquivo = pasta / f"{nome}.wav"
                if arquivo.exists():
                    audio, _ = librosa.load(arquivo, sr=sr, mono=False)
                    if audio.ndim == 2 and audio.shape[0] > 2:
                        audio = audio[:2]
                    sintetizado[nome] = _normalizar(audio)
        return cls(**sintetizado)


def _kick(sr: int) -> np.ndarray:
    t = np.arange(int(0.35 * sr)) / sr
    frequencia = 48 + 110 * np.exp(-t / 0.03)  # queda rápida de afinação = o "tum"
    corpo = np.sin(2 * np.pi * np.cumsum(frequencia) / sr) * np.exp(-t / 0.13)
    clique = np.random.default_rng(1).standard_normal(len(t)) * np.exp(-t / 0.002) * 0.2
    return _normalizar(np.tanh(1.8 * (corpo + clique)))


def _clap(sr: int) -> np.ndarray:
    t = np.arange(int(0.25 * sr)) / sr
    envelope = np.exp(-t / 0.06)
    for atraso in (0.0, 0.011, 0.022):  # três "mãos" quase juntas
        envelope += 0.8 * np.exp(-np.clip(t - atraso, 0, None) / 0.004) * (t >= atraso)
    ruido = _passa_banda(np.random.default_rng(2).standard_normal(len(t)), 900, 5000, sr)
    return _normalizar(ruido * envelope)


def _hat(sr: int) -> np.ndarray:
    t = np.arange(int(0.08 * sr)) / sr
    ruido = sosfilt(butter(4, 7000, "highpass", fs=sr, output="sos"), np.random.default_rng(3).standard_normal(len(t)))
    return _normalizar(ruido * np.exp(-t / 0.018)) * 0.6


def _tambor(sr: int) -> np.ndarray:
    """Atabaque: corpo afinado com leve queda de afinação + tapa de ruído médio."""
    t = np.arange(int(0.3 * sr)) / sr
    frequencia = 190 + 60 * np.exp(-t / 0.015)
    corpo = np.sin(2 * np.pi * np.cumsum(frequencia) / sr) * np.exp(-t / 0.09)
    corpo += 0.3 * np.sin(2 * np.pi * np.cumsum(frequencia * 2.3) / sr) * np.exp(-t / 0.04)
    tapa = _passa_banda(np.random.default_rng(4).standard_normal(len(t)), 800, 3500, sr) * np.exp(-t / 0.012)
    return _normalizar(np.tanh(1.4 * (corpo + 0.5 * tapa)))


@lru_cache(maxsize=256)
def nota_808(midi: int, duracao_amostras: int, sr: int = SR, seco: bool = False) -> np.ndarray:
    """Grave 808: começa uma oitava acima e cai rápido; saturação para aparecer em caixinha de som.

    seco (funk): queda mais rápida, cauda curta e mais distorção, para bater e sumir em vez de zumbir.
    """
    if duracao_amostras <= 0:
        return np.zeros(0, np.float32)
    t = np.arange(duracao_amostras) / sr
    f0 = 440.0 * 2 ** ((midi - 69) / 12)
    queda, cauda, drive = (0.012, 0.2, 3.5) if seco else (0.025, 0.9, 2.2)
    frequencia = f0 * (1 + np.exp(-t / queda))
    som = np.tanh(drive * np.sin(2 * np.pi * np.cumsum(frequencia) / sr) * np.exp(-t / cauda))
    if seco:
        som *= np.exp(-t / 0.09)  # envelope depois da saturação: senão a distorção segura a cauda
    soltura = min(int(0.02 * sr), duracao_amostras // 3)
    if soltura > 0:
        som[-soltura:] *= np.linspace(1, 0, soltura)
    ataque = min(int(0.002 * sr), duracao_amostras // 2)
    if ataque > 0:
        som[:ataque] *= np.linspace(0, 1, ataque)
    return (som * 0.85).astype(np.float32)


# ---------- kit de funk: tudo curto, com ataque duro e saturado ----------

def _kick_funk(sr: int) -> np.ndarray:
    t = np.arange(int(0.22 * sr)) / sr
    frequencia = 50 + 240 * np.exp(-t / 0.011)  # queda bem rápida = soco
    corpo = np.sin(2 * np.pi * np.cumsum(frequencia) / sr) * np.exp(-t / 0.07)
    clique = sosfilt(butter(2, 2000, "highpass", fs=sr, output="sos"),
                     np.random.default_rng(11).standard_normal(len(t))) * np.exp(-t / 0.0015) * 0.6
    som = np.tanh(4.0 * (corpo + clique)) * np.exp(-t / 0.045)  # envelope depois da saturação: seco
    som[-int(0.01 * sr):] *= np.linspace(1, 0, int(0.01 * sr))
    return _normalizar(som)


def _tapa_funk(sr: int) -> np.ndarray:
    """O "tá" do funk: ruído brilhante bem curto + um corpo grave rápido, saturado."""
    t = np.arange(int(0.14 * sr)) / sr
    ruido = _passa_banda(np.random.default_rng(12).standard_normal(len(t)), 1500, 7500, sr) * np.exp(-t / 0.028)
    corpo = np.sin(2 * np.pi * 230 * t) * np.exp(-t / 0.022) * 0.7
    som = np.tanh(3.0 * (ruido / (np.abs(ruido).max() + 1e-9) + corpo))
    som[-int(0.008 * sr):] *= np.linspace(1, 0, int(0.008 * sr))
    return _normalizar(som)


def _hat_funk(sr: int) -> np.ndarray:
    t = np.arange(int(0.035 * sr)) / sr
    ruido = sosfilt(butter(4, 8500, "highpass", fs=sr, output="sos"), np.random.default_rng(13).standard_normal(len(t)))
    return _normalizar(ruido * np.exp(-t / 0.006)) * 0.6


def _tambor_funk(sr: int) -> np.ndarray:
    """Atabaque estalado: ataque de tapa e corpo curto, sem sobra."""
    t = np.arange(int(0.12 * sr)) / sr
    frequencia = 205 + 130 * np.exp(-t / 0.008)
    corpo = np.sin(2 * np.pi * np.cumsum(frequencia) / sr) * np.exp(-t / 0.055)
    tapa = _passa_banda(np.random.default_rng(14).standard_normal(len(t)), 1000, 4500, sr) * np.exp(-t / 0.005)
    som = np.tanh(3.0 * (corpo + 0.9 * tapa / (np.abs(tapa).max() + 1e-9)))
    som[-int(0.008 * sr):] *= np.linspace(1, 0, int(0.008 * sr))
    return _normalizar(som)


def sirene(n: int, tempo_s: float, sr: int = SR) -> np.ndarray:
    """Sirene de baile: tom quadrado que sobe e desce uma vez a cada 2 tempos."""
    if n <= 0:
        return np.zeros(0, np.float32)
    t = np.arange(n) / sr
    frequencia = 950 + 380 * np.sin(2 * np.pi * t / (2 * tempo_s) - np.pi / 2)
    fase = 2 * np.pi * np.cumsum(frequencia) / sr
    som = sum(np.sin(h * fase) / h for h in (1, 3, 5, 7))
    saida = (sosfilt(butter(2, 3500, "lowpass", fs=sr, output="sos"), som) * 0.5).astype(np.float32)
    fade_in = min(int(0.01 * sr), n // 2)
    fade_out = min(int(0.02 * sr), n // 2)
    if fade_in > 0:
        saida[:fade_in] *= np.linspace(0, 1, fade_in, dtype=np.float32)
    if fade_out > 0:
        saida[-fade_out:] *= np.linspace(1, 0, fade_out, dtype=np.float32)
    return saida


@lru_cache(maxsize=256)
def nota_de_baixo(midi: int, duracao_amostras: int, sr: int = SR) -> np.ndarray:
    if duracao_amostras <= 0:
        return np.zeros(0, np.float32)
    t = np.arange(duracao_amostras) / sr
    f0 = 440.0 * 2 ** ((midi - 69) / 12)
    seno = np.sin(2 * np.pi * f0 * t)
    harmonicos = range(2, max(3, min(12, int(4000 / f0))))
    serra = sum(np.sin(2 * np.pi * f0 * h * t) / h for h in harmonicos)
    som = 0.75 * seno + 0.25 * serra
    ataque = min(int(0.004 * sr), duracao_amostras // 2)
    soltura = min(int(0.02 * sr), duracao_amostras // 4)
    envelope = np.full(duracao_amostras, 0.85)
    if ataque > 0:
        envelope[:ataque] = np.linspace(0, 1, ataque)
    fim_decaimento = min(ataque + int(0.05 * sr), duracao_amostras)
    if fim_decaimento > ataque:
        envelope[ataque:fim_decaimento] = np.linspace(1, 0.85, fim_decaimento - ataque)
    if soltura > 0:
        envelope[-soltura:] *= np.linspace(1, 0, soltura)
    return (np.tanh(1.5 * som * envelope) * 0.8).astype(np.float32)


def ruido_branco(n: int, seed: int = 7) -> np.ndarray:
    return np.random.default_rng(seed).standard_normal(n).astype(np.float32)


def _passa_banda(x, baixa, alta, sr):
    return sosfilt(butter(2, [baixa, alta], "bandpass", fs=sr, output="sos"), x)


def _normalizar(x: np.ndarray) -> np.ndarray:
    return (x / (np.abs(x).max() + 1e-9)).astype(np.float32)
