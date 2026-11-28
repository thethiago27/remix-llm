"""Gera uma música de teste (118 BPM, Lá menor) com stems separados, para rodar o pipeline sem Demucs.

Estrutura: intro 8 · verso 16 · refrão 8 · verso 8 · refrão 8 · outro 4 compassos,
com 2 tempos de anacruse no começo para testar a detecção do "1" do compasso.

    python scripts/gerar_musica_teste.py teste/
    python -m remixer teste/musica_teste.wav --stems teste/stems --planejador regras
"""
import sys
from pathlib import Path

import numpy as np
import soundfile as sf
from scipy.signal import butter, sosfilt

SR = 44100
BPM = 118
TEMPO = 60 / BPM
ANACRUSE = 2 * TEMPO
ACORDES = [(57, 60, 64), (53, 57, 60), (48, 52, 55), (55, 59, 62)]  # Am F C G
RAIZES = [45, 41, 36, 43]
# (compassos, tipo)
ESTRUTURA = [(8, "intro"), (16, "verso"), (8, "refrao"), (8, "verso"), (8, "refrao"), (4, "outro")]
# melodias: (passo em colcheias, duração em colcheias, nota midi) num ciclo de 2 compassos
MELODIA_VERSO = [(0, 2, 57), (2, 1, 59), (3, 1, 60), (4, 3, 60), (8, 2, 64), (10, 2, 62), (12, 3, 60)]
MELODIA_REFRAO = [(0, 2, 69), (2, 2, 67), (4, 3, 64), (8, 1, 65), (9, 1, 67), (10, 2, 69), (12, 4, 72)]

rng = np.random.default_rng(3)


def hz(midi):
    return 440 * 2 ** ((midi - 69) / 12)


def amostra(segundos):
    return int(round(segundos * SR))


def somar(bus, inicio_s, som, ganho=1.0):
    a = amostra(inicio_s)
    b = min(a + len(som), len(bus))
    bus[a:b] += som[: b - a] * ganho


def kick():
    t = np.arange(amostra(0.3)) / SR
    f = 50 + 90 * np.exp(-t / 0.04)
    return np.sin(2 * np.pi * np.cumsum(f) / SR) * np.exp(-t / 0.15)


def caixa():
    t = np.arange(amostra(0.2)) / SR
    ruido = sosfilt(butter(2, [1500, 6000], "bandpass", fs=SR, output="sos"), rng.standard_normal(len(t)))
    return (ruido + 0.4 * np.sin(2 * np.pi * 190 * t)) * np.exp(-t / 0.05)


def chimbal():
    t = np.arange(amostra(0.05)) / SR
    return sosfilt(butter(4, 8000, "highpass", fs=SR, output="sos"), rng.standard_normal(len(t))) * np.exp(-t / 0.012)


def serra(f, dur, harmonicos=12):
    t = np.arange(amostra(dur)) / SR
    return sum(np.sin(2 * np.pi * f * h * t) / h for h in range(1, harmonicos))


def voz(midi, dur):
    """Dente de serra com vibrato passando por formantes de "a": soa vagamente como uma voz."""
    t = np.arange(amostra(dur)) / SR
    f = hz(midi) * (1 + 0.006 * np.sin(2 * np.pi * 5.5 * t))
    fase = 2 * np.pi * np.cumsum(f) / SR
    fonte = sum(np.sin(h * fase) / h for h in range(1, 25) if hz(midi) * h < 9000)
    formantes = sum(
        g * sosfilt(butter(2, [c * 0.85, c * 1.15], "bandpass", fs=SR, output="sos"), fonte)
        for c, g in ((800, 1.0), (1200, 0.6), (2600, 0.25))
    )
    envelope = np.minimum(1, np.minimum(t / 0.03, (dur - t) / 0.06))
    return formantes * np.clip(envelope, 0, 1)


def main(pasta: Path):
    compassos = sum(c for c, _ in ESTRUTURA)
    total = ANACRUSE + compassos * 4 * TEMPO + 2
    n = amostra(total)
    bateria, baixo, outros, vocal = (np.zeros(n) for _ in range(4))

    # anacruse: dois chimbais e uma caixa antes do primeiro "1"
    somar(bateria, 0, chimbal(), 0.3)
    somar(bateria, TEMPO, caixa(), 0.3)

    compasso = 0
    for duracao, tipo in ESTRUTURA:
        for k in range(duracao):
            t0 = ANACRUSE + compasso * 4 * TEMPO
            acorde = compasso % 4
            for tempo in range(4):
                tb = t0 + tempo * TEMPO
                if tipo == "intro" or tipo == "outro":
                    if tempo == 0:
                        somar(bateria, tb, kick(), 0.9)
                else:
                    if tempo in (0, 2):
                        somar(bateria, tb, kick(), 1.0)
                    if tempo in (1, 3):
                        somar(bateria, tb, caixa(), 0.6 if tipo == "verso" else 0.8)
                for meio in (0, 0.5):
                    somar(bateria, tb + meio * TEMPO, chimbal(), 0.25 if tipo != "refrao" else 0.35)
                if tipo != "intro":
                    somar(baixo, tb, serra(hz(RAIZES[acorde]), TEMPO * 0.9, 8) * np.exp(-np.arange(amostra(TEMPO * 0.9)) / SR / 0.4), 0.5)
            for nota in ACORDES[acorde]:
                somar(outros, t0, serra(hz(nota), 4 * TEMPO, 6), 0.06 if tipo != "refrao" else 0.09)

            if tipo in ("verso", "refrao"):
                melodia = MELODIA_VERSO if tipo == "verso" else MELODIA_REFRAO
                meia = (compasso % 2) * 8
                for passo, dur, nota in melodia:
                    if meia <= passo < meia + 8:
                        somar(vocal, t0 + (passo - meia) * TEMPO / 2, voz(nota, dur * TEMPO / 2), 0.25 if tipo == "verso" else 0.4)
            compasso += 1

    stems = {"drums": bateria, "bass": baixo, "other": outros, "vocals": vocal}
    pasta_stems = pasta / "stems"
    pasta_stems.mkdir(parents=True, exist_ok=True)
    pico = max(np.abs(sum(stems.values())).max(), 1e-9) / 0.9
    for nome, audio in stems.items():
        sf.write(pasta_stems / f"{nome}.wav", (audio / pico).astype(np.float32), SR)
    sf.write(pasta / "musica_teste.wav", (sum(stems.values()) / pico).astype(np.float32), SR)
    print(f"Música de teste em {pasta / 'musica_teste.wav'} ({total:.0f} s, {compassos} compassos)")


if __name__ == "__main__":
    main(Path(sys.argv[1] if len(sys.argv) > 1 else "teste"))
