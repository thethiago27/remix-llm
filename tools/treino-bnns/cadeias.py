"""As três cadeias analógicas de referência dos perfis da F-SAT-NEURAL, em numpy/scipy, com sobreamostragem de 8x contra o aliasing.

Cada cadeia recebe o sinal no nível do contrato (o motor põe o bus inteiro em -18 dBFS de RMS antes do modelo) e o `drive` de 0 a 1, e só
usa memória curta: tudo o que ela lembra cabe nos 512 de campo receptivo do modelo (11,6 ms a 44,1 kHz). Um compressor de bus de verdade
(ataque de 30 ms, release de centenas de ms) não cabe e só daria um piso de erro, então a "cola" do clube tem constantes de poucos ms.

- calor: o transformador de entrada (o grave satura um pouco antes) e um triodo assimétrico (harmônicos pares), com a parte par sem o
  DC por uma média móvel de 256 amostras, que o modelo consegue aprender (cabe no campo receptivo).
- fita: histerese de primeira ordem (a magnetização atrasa e satura), os agudos comprimidos de leve acima de 6 kHz e um corpo no grave
  (pico de +2 dB em 90 Hz com o drive).
- clube: soft-clipper paralelo em três bandas (150 Hz e 3 kHz), cada uma com o próprio drive, e uma cola rápida (envelope de 1 ms de
  ataque e 6 ms de release).

Licença MIT.
"""

import numpy as np
from scipy import signal

from contrato import TAXA

SOBREAMOSTRAGEM = 8


def _passa_baixa_1polo(x, corte, taxa):
    a = np.exp(-2 * np.pi * corte / taxa)
    return signal.lfilter([1 - a], [1, -a], x)


def _pico(x, frequencia, ganho_db, q, taxa):
    """Um biquad de pico (RBJ)."""
    amplitude = 10 ** (ganho_db / 40)
    w = 2 * np.pi * frequencia / taxa
    alfa = np.sin(w) / (2 * q)
    b = [1 + alfa * amplitude, -2 * np.cos(w), 1 - alfa * amplitude]
    a = [1 + alfa / amplitude, -2 * np.cos(w), 1 - alfa / amplitude]
    return signal.lfilter(np.array(b) / a[0], np.array(a) / a[0], x)


def _calor(x, drive, taxa):
    grave = _passa_baixa_1polo(x, 120, taxa)
    x = x + 0.35 * drive * (np.tanh(2.5 * grave) / 2.5 - grave)  # o transformador
    ganho = 10 ** ((3 + 18 * drive) / 20)
    u = x * ganho
    impar = np.tanh(u)
    par = impar**2
    janela = 256 * SOBREAMOSTRAGEM
    media = signal.lfilter(np.ones(janela) / janela, [1], par)  # causal, dentro do campo receptivo
    return (impar + (0.08 + 0.17 * drive) * (par - media)) / ganho**0.5


def _fita(x, drive, taxa):
    ganho = 10 ** ((2 + 14 * drive) / 20)
    u = x * ganho
    # histerese: a magnetização segue a entrada com atraso e satura; a constante (0,35 por amostra a 44,1 kHz) é bem menor que 1 ms
    alfa = 1 - (1 - 0.35) ** (1 / SOBREAMOSTRAGEM)
    m = np.empty_like(u)
    estado = 0.0
    for i, v in enumerate(u):
        estado += alfa * (np.tanh(v + 0.4 * estado) - estado)
        m[i] = estado
    agudos = m - _passa_baixa_1polo(m, 6000, taxa)
    k = 1 + 4 * drive
    m = m - agudos + np.tanh(k * agudos) / k  # os agudos comprimidos de leve
    return _pico(m, 90, 2 * drive, 0.7, taxa) / ganho**0.5


def _clube(x, drive, taxa):
    grave = _passa_baixa_1polo(x, 150, taxa)
    agudo = x - _passa_baixa_1polo(x, 3000, taxa)
    medio = x - grave - agudo
    molhado = 0.0
    for banda, k in ((grave, 1 + 4 * drive), (medio, 1 + 8 * drive), (agudo, 1 + 6 * drive)):
        molhado = molhado + np.tanh(k * 3 * banda) / (k * 3) * 3
    y = (1 - 0.6 * drive) * x + 0.6 * drive * molhado
    ataque, release = np.exp(-1 / (0.001 * taxa)), np.exp(-1 / (0.006 * taxa))
    envelope = np.empty_like(y)
    e = 0.0
    for i, v in enumerate(np.abs(y)):
        e = (ataque if v > e else release) * e + (1 - (ataque if v > e else release)) * v
        envelope[i] = e
    return y / (1 + 0.8 * drive * envelope)


_CADEIAS = {"calor": _calor, "fita": _fita, "clube": _clube}


def processar(perfil, x, drive):
    """`x` (mono, float, no nível do contrato) pela cadeia do perfil, com sobreamostragem de 8x; mesmo comprimento na saída."""
    alto = signal.resample_poly(np.asarray(x, dtype=np.float64), SOBREAMOSTRAGEM, 1)
    y = _CADEIAS[perfil](alto, float(drive), TAXA * SOBREAMOSTRAGEM)
    return signal.resample_poly(y, 1, SOBREAMOSTRAGEM)[: len(x)].astype(np.float32)
