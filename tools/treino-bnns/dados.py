"""Os pares (limpo, processado, drive) do treino v2, gerados na memória:
- ruído colorido com envelope, transientes percussivos (kick, caixa, hat), senoides varridas, acordes harmônicos,
  rajadas dinâmicas (para exercitar o sag de 15/180 ms e o VCA bus glue de 20/150 ms!) e misturas deles.
- Augmentação espectral: ~70% full-band e ~30% com passa-alta LR4 em 90..140 Hz renormalizados a -18 dBFS, garantindo
  generalização fiel tanto no padrão full-band quanto quando `saturacao.bypass_below_hz > 0` estiver ativo no plano.

Licença MIT.
"""

from concurrent.futures import ProcessPoolExecutor
from pathlib import Path

import numpy as np
from scipy import signal

from contrato import NIVEL_DE_ENTRADA_DBFS, TAXA
from cadeias import processar


def _envelope(gerador, n):
    pontos = np.sort(gerador.uniform(0, n, gerador.integers(2, 10)))
    valores = gerador.uniform(0.05, 1.0, len(pontos))
    return np.interp(np.arange(n), pontos, valores)


def _ruido_colorido(gerador, n):
    espectro = np.fft.rfft(gerador.standard_normal(n))
    f = np.maximum(np.fft.rfftfreq(n, 1 / TAXA), 20.0)
    espectro /= f ** (gerador.uniform(0, 2) / 2)
    return np.fft.irfft(espectro, n) * _envelope(gerador, n)


def _percussao(gerador, n):
    x = np.zeros(n)
    t = np.arange(n) / TAXA
    for _ in range(gerador.integers(4, 16)):
        inicio = int(gerador.integers(0, n))
        resto = n - inicio
        tt = t[:resto]
        tipo = gerador.integers(0, 3)
        if tipo == 0:  # kick: varrida de 150 a 45 Hz, decaimento exponencial
            fase = 2 * np.pi * (45 * tt + 105 * 0.03 * (1 - np.exp(-tt / 0.03)))
            golpe = np.sin(fase) * np.exp(-tt / gerador.uniform(0.08, 0.4))
        elif tipo == 1:  # caixa: ruído e um tom de 200 Hz
            golpe = (gerador.standard_normal(resto) * 0.6 + np.sin(2 * np.pi * 200 * tt)) * np.exp(-tt / gerador.uniform(0.05, 0.15))
        else:  # hat: ruído agudo curto
            ruido = gerador.standard_normal(resto)
            golpe = np.diff(ruido, prepend=0) * np.exp(-tt / gerador.uniform(0.01, 0.06))
        x[inicio:] += golpe * gerador.uniform(0.3, 1.0)
    return x


def _varrida(gerador, n):
    f1, f2 = np.exp(gerador.uniform(np.log(30), np.log(12000), 2))
    t = np.arange(n) / TAXA
    duracao = n / TAXA
    fase = 2 * np.pi * f1 * duracao / np.log(f2 / f1) * (np.exp(t / duracao * np.log(f2 / f1)) - 1) if f1 != f2 else 2 * np.pi * f1 * t
    return np.sin(fase) * _envelope(gerador, n)


def _acorde(gerador, n):
    t = np.arange(n) / TAXA
    x = np.zeros(n)
    for _ in range(gerador.integers(2, 5)):
        f0 = 55 * 2 ** (gerador.integers(0, 48) / 12)
        for h in range(1, int(min(20, 8000 // f0)) + 1):
            x += np.sin(2 * np.pi * f0 * h * t + gerador.uniform(0, 2 * np.pi)) / h ** gerador.uniform(0.8, 2.0)
    return x * _envelope(gerador, n)


def _rajada_dinamica(gerador, n):
    """Alterna rajadas fortes (kick/acorde) com trechos baixos (~150-250 ms) para treinar sag e VCA bus glue."""
    base = _acorde(gerador, n) * 0.5 + _percussao(gerador, n) * 0.7
    gate = np.full(n, 0.15, dtype=np.float64)
    pos = int(gerador.integers(0, max(1, n // 6)))
    while pos < n:
        dur_on = int(gerador.uniform(0.04, 0.22) * TAXA)
        dur_off = int(gerador.uniform(0.10, 0.28) * TAXA)
        fim = min(n, pos + dur_on)
        gate[pos:fim] = gerador.uniform(0.7, 1.3)
        pos += dur_on + dur_off
    # Suaviza bordas do gate em 4 ms para evitar cliques
    k = max(1, int(0.004 * TAXA))
    gate = np.convolve(gate, np.ones(k) / k, mode="same")
    return base * gate


_FONTES = (_ruido_colorido, _percussao, _varrida, _acorde, _rajada_dinamica)


def _aplicar_hpf_lr4(x, corte_hz):
    """Passa-alta Linkwitz-Riley de 4ª ordem (2x Butterworth 2ª ordem em cascata, causal)."""
    sos = signal.butter(2, corte_hz, btype="highpass", fs=TAXA, output="sos")
    return signal.sosfilt(sos, signal.sosfilt(sos, x))


def _trecho_de_musica(gerador, arquivos, n):
    import soundfile

    arquivo = arquivos[int(gerador.integers(0, len(arquivos)))]
    info = soundfile.info(str(arquivo))
    if info.samplerate != TAXA or info.frames <= n:
        return None
    inicio = int(gerador.integers(0, info.frames - n))
    trecho, _ = soundfile.read(str(arquivo), start=inicio, frames=n, always_2d=True)
    return trecho.mean(axis=1)


def exemplo(semente, perfil, n, musica=None):
    """Um par (x, y, drive): x no nível do contrato (70% full-band, 30% HPF LR4 90-140 Hz), y a cadeia v2 do perfil."""
    gerador = np.random.default_rng(semente)
    arquivos = sorted(Path(musica).glob("*.wav")) if musica else []
    x = None
    if arquivos and gerador.uniform() < 0.4:
        x = _trecho_de_musica(gerador, arquivos, n)
    if x is None:
        x = _FONTES[int(gerador.integers(0, len(_FONTES)))](gerador, n)
        if gerador.uniform() < 0.35:
            x = x + _FONTES[int(gerador.integers(0, len(_FONTES)))](gerador, n) * gerador.uniform(0.3, 1.0)
    # 30% dos exemplos simulam a banda alta de `saturacao.bypass_below_hz` (HPF LR4 90..140 Hz)
    if gerador.uniform() < 0.30:
        x = _aplicar_hpf_lr4(x, float(gerador.uniform(90.0, 140.0)))
    rms = np.sqrt(np.mean(x**2)) or 1.0
    x = x / rms * 10 ** ((NIVEL_DE_ENTRADA_DBFS + gerador.uniform(-12, 6)) / 20)
    drive = float(gerador.uniform(0, 1))
    return x.astype(np.float32), processar(perfil, x, drive), drive


def conjunto(perfil, quantos, n, semente, musica=None, processos=8):
    """`quantos` pares em paralelo: (x [quantos, n], y [quantos, n], drive [quantos])."""
    with ProcessPoolExecutor(processos) as pool:
        pares = list(pool.map(exemplo, range(semente, semente + quantos), [perfil] * quantos, [n] * quantos, [musica] * quantos,
                              chunksize=8))
    x, y, drive = zip(*pares)
    return np.stack(x), np.stack(y), np.array(drive, dtype=np.float32)
