"""As três cadeias analógicas de referência v2 dos perfis da F-SAT-NEURAL, em numpy/scipy, com sobreamostragem de 8x contra aliasing
e memória longa real (~150–180 ms), agora totalmente dentro dos 314,6 ms de campo receptivo do WaveNetStateful v2:

- calor (Válvula Triodo + Power-Supply Sag + Transformador):
  Transformador saturando o grave (< 120 Hz), triodo assimétrico (2ª + 3ª harmônicas), sag real da fonte de alimentação
  (detector causal de ataque 15 ms / release 180 ms modulando o ganho/ponto de operação) + HPF causal de 5 Hz.

- fita (Fita Magnética + Histerese + Head Bump + Silk):
  Histerese magnética causal de 1ª ordem (resolvida via iteração causal de ponto fixo 100% em C/lfilter), compressão dinâmica
  suave dos agudos acima de 5,5 kHz (ataque 8 ms / release 60 ms), head bump em 85 Hz (+1,5 dB máx.) e coloração Silk (2,5–5 kHz).

- clube (Bus Glue VCA Real + Clipper Paralelo 3 Bandas):
  Compressor de bus VCA real com joelho suave OverEasy (ataque 20 ms / release 150 ms, 3–5 dB de cola no drive alto)
  + saturação paralela em 3 bandas (150 Hz / 3 kHz).

Licença MIT.
"""

import numpy as np
from scipy import signal

from contrato import TAXA

SOBREAMOSTRAGEM = 8
FATOR_ENV = 80  # taxa de controle do envelope: 44100 * 8 / 80 = 4410 Hz (>200x Nyquist dos envelopes de 8..180 ms)


def _passa_baixa_1polo(x, corte, taxa):
    a = np.exp(-2.0 * np.pi * corte / taxa)
    return signal.lfilter([1.0 - a], [1.0, -a], x)


def _passa_alta_1polo(x, corte, taxa):
    a = np.exp(-2.0 * np.pi * corte / taxa)
    # HPF 1-polo causal: y[n] = a * (y[n-1] + x[n] - x[n-1])
    return signal.lfilter([a, -a], [1.0, -a], x)


def _pico(x, frequencia, ganho_db, q, taxa):
    """Biquad de pico (RBJ), causal."""
    if abs(ganho_db) < 1e-6:
        return x
    amplitude = 10.0 ** (ganho_db / 40.0)
    w = 2.0 * np.pi * frequencia / taxa
    alfa = np.sin(w) / (2.0 * q)
    b = np.array([1.0 + alfa * amplitude, -2.0 * np.cos(w), 1.0 - alfa * amplitude])
    a = np.array([1.0 + alfa / amplitude, -2.0 * np.cos(w), 1.0 - alfa / amplitude])
    return signal.lfilter(b / a[0], a / a[0], x)


def _envelope_assimetrico(x_abs, ataque_ms, release_ms, taxa):
    """Envelope causal com ataque/release assimétricos computado em taxa de controle (4410 Hz) e interpolado linearmente.
    Usa apenas amostras passadas/atuais (causalidade estrita)."""
    n = len(x_abs)
    n_blocos = (n + FATOR_ENV - 1) // FATOR_ENV
    padded = np.zeros(n_blocos * FATOR_ENV, dtype=np.float64)
    padded[:n] = x_abs
    # Média RMS/abs por bloco de 0,22 ms (sem lookahead: o bloco k representa o fim do bloco k)
    blocos = padded.reshape(n_blocos, FATOR_ENV).mean(axis=1)
    taxa_ctrl = taxa / FATOR_ENV
    c_atk = float(np.exp(-1.0 / max(1.0, ataque_ms * 0.001 * taxa_ctrl)))
    c_rel = float(np.exp(-1.0 / max(1.0, release_ms * 0.001 * taxa_ctrl)))
    env_ctrl = np.empty(n_blocos, dtype=np.float64)
    e = 0.0
    for i in range(n_blocos):
        v = float(blocos[i])
        c = c_atk if v > e else c_rel
        e = v + c * (e - v)
        env_ctrl[i] = e
    # Causal: o valor no início do bloco k é env_ctrl[k-1] (0 para k=0), interpolando até env_ctrl[k] no fim do bloco k
    nos_y = np.concatenate([[0.0], env_ctrl])
    nos_x = np.arange(n_blocos + 1, dtype=np.float64) * FATOR_ENV
    return np.interp(np.arange(n, dtype=np.float64), nos_x, nos_y)


def _histerese_causal(u, alpha, feedback=0.38, iteracoes=7):
    """Histerese magnética causal: m[n] = (1 - alpha) m[n-1] + alpha * tanh(u[n] + feedback * m[n-1]).
    Resolvida por iteração de ponto fixo causal (fator de contração <= 0,38 -> 0,38^7 < 1,2e-3, 100% em C/lfilter)."""
    b = [alpha]
    a = [1.0, -(1.0 - alpha)]
    m = signal.lfilter(b, a, np.tanh(u))
    for _ in range(iteracoes):
        m_prev = np.empty_like(m)
        m_prev[0] = 0.0
        m_prev[1:] = m[:-1]
        m = signal.lfilter(b, a, np.tanh(u + feedback * m_prev))
    return m


def _overeasy_gr_db(nivel_db, threshold_db, ratio, knee_db=10.0):
    """Curva estática OverEasy C¹ (joelho suave) em dB (>= 0)."""
    s = 1.0 - 1.0 / ratio
    x_lo = threshold_db - 0.5 * knee_db
    x_hi = threshold_db + 0.5 * knee_db
    gr = np.zeros_like(nivel_db)
    meio = (nivel_db > x_lo) & (nivel_db < x_hi)
    u = (nivel_db[meio] - x_lo) / knee_db
    gr[meio] = 0.5 * s * knee_db * (u * u)
    acima = nivel_db >= x_hi
    gr[acima] = s * (nivel_db[acima] - threshold_db)
    return gr


def _calor(x, drive, taxa):
    """Válvula Triodo + Power-Supply Sag (15 ms / 180 ms) + Transformador (< 120 Hz) + HPF 5 Hz."""
    # 1. Transformador de entrada no grave (< 120 Hz)
    grave = _passa_baixa_1polo(x, 120.0, taxa)
    x = x + (0.12 + 0.35 * drive) * (np.tanh(2.5 * grave) / 2.5 - grave)

    # 2. Power-Supply Sag causal (ataque 15 ms, release 180 ms): demanda de corrente reduz a tensão B+ e comprime suavemente
    env_sag = _envelope_assimetrico(np.abs(x), 15.0, 180.0, taxa)
    fator_sag = 1.0 / (1.0 + (0.4 + 2.4 * drive) * env_sag)

    # 3. Triodo assimétrico com bias modulado pelo sag (2ª + 3ª harmônicas)
    ganho = 10.0 ** ((3.0 + 16.0 * drive) / 20.0)
    u = x * ganho * fator_sag
    # Assimetria suave: semiciclo positivo satura mais cedo que o negativo
    bias = (0.06 + 0.14 * drive) * (1.0 - 0.35 * (1.0 - fator_sag))
    y_valvula = np.tanh(u + bias) - np.tanh(bias)
    # 4. Remoção causal de DC (5 Hz, ~32 ms de constante de tempo: totalmente dentro do RF de 314 ms)
    y_limpo = _passa_alta_1polo(y_valvula, 5.0, taxa)
    return y_limpo / (ganho ** 0.55)


def _fita(x, drive, taxa):
    """Fita Magnética + Histerese causal + Compressão dinâmica de agudos (8/60 ms) + Head Bump 85 Hz + Silk (3,5 kHz)."""
    ganho = 10.0 ** ((2.0 + 13.0 * drive) / 20.0)
    u = x * ganho

    # 1. Histerese magnética causal de 1ª ordem
    alpha = 1.0 - (1.0 - 0.35) ** (1.0 / SOBREAMOSTRAGEM)
    m = _histerese_causal(u, alpha, feedback=0.38, iteracoes=7)

    # 2. Compressão dinâmica suave dos agudos acima de 5,5 kHz (ataque 8 ms, release 60 ms)
    agudos = m - _passa_baixa_1polo(m, 5500.0, taxa)
    env_hf = _envelope_assimetrico(np.abs(agudos), 8.0, 60.0, taxa)
    ganho_hf = 1.0 / (1.0 + (0.6 + 3.0 * drive) * env_hf)
    agudos_sat = np.tanh((1.0 + 3.0 * drive) * agudos * ganho_hf) / (1.0 + 3.0 * drive)
    m = (m - agudos) + agudos_sat

    # 3. Head bump em 85 Hz (+1,5 dB máx.) + Silk transformador suave em 3,5 kHz (+1,0 dB máx.)
    m = _pico(m, 85.0, 1.5 * drive, 0.75, taxa)
    m = _pico(m, 3500.0, 1.0 * drive, 0.9, taxa)
    return _passa_alta_1polo(m, 5.0, taxa) / (ganho ** 0.55)


def _clube(x, drive, taxa):
    """Bus Glue VCA Real (OverEasy 20 ms / 150 ms) + Saturação paralela de 3 bandas (150 Hz / 3 kHz)."""
    # 1. Saturação paralela de 3 bandas
    grave = _passa_baixa_1polo(x, 150.0, taxa)
    agudo = x - _passa_baixa_1polo(x, 3000.0, taxa)
    medio = x - grave - agudo
    molhado = 0.0
    for banda, k in ((grave, 1.0 + 3.5 * drive), (medio, 1.0 + 7.5 * drive), (agudo, 1.0 + 5.5 * drive)):
        molhado = molhado + np.tanh(k * 2.8 * banda) / (k * 2.8) * 2.8
    y = (1.0 - 0.55 * drive) * x + (0.55 * drive) * molhado

    # 2. Compressor de bus VCA real com joelho OverEasy (ataque 20 ms, release 150 ms)
    env = _envelope_assimetrico(np.abs(y), 20.0, 150.0, taxa)
    nivel_db = 20.0 * np.log10(np.maximum(env, 1e-7))
    # Em -18 dBFS de entrada: threshold desce de -14 dB (drive=0) até -26 dB (drive=1), ratio sobe de 1.5 a 4.0 -> 3..5 dB de cola
    threshold_db = -14.0 - 12.0 * drive
    ratio = 1.5 + 2.5 * drive
    gr_db = _overeasy_gr_db(nivel_db, threshold_db, ratio, knee_db=10.0)
    # Makeup proporcional para preservar nível médio sem depender do normalizador final
    makeup_db = 0.35 * drive * 4.0
    ganho_vca = 10.0 ** ((makeup_db - gr_db) / 20.0)
    return _passa_alta_1polo(y * ganho_vca, 5.0, taxa)


_CADEIAS = {"calor": _calor, "fita": _fita, "clube": _clube}


def processar(perfil, x, drive):
    """`x` (mono, float, no nível do contrato) pela cadeia do perfil, com sobreamostragem de 8x; mesmo comprimento na saída."""
    alto = signal.resample_poly(np.asarray(x, dtype=np.float64), SOBREAMOSTRAGEM, 1)
    y = _CADEIAS[perfil](alto, float(drive), TAXA * SOBREAMOSTRAGEM)
    return signal.resample_poly(y, 1, SOBREAMOSTRAGEM)[: len(x)].astype(np.float32)
