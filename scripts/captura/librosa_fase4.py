"""Captura (tarefa 18) as portas do librosa da Fase 4 sobre um sinal sintético determinístico.

Uso: .venv/bin/python scripts/captura/librosa_fase4.py
Grava em macos/RemixStudio/Tests/Referencias/librosa_fase4/: sinal.npy (22.050 Hz, float32) e uma saída por primitiva.
"""
from __future__ import annotations

import json
from pathlib import Path

import librosa
import numpy as np

RAIZ = Path(__file__).resolve().parents[2]
SAIDA = RAIZ / "macos/RemixStudio/Tests/Referencias/librosa_fase4"
SR = 22050


def sinal_sintetico() -> np.ndarray:
    rng = np.random.default_rng(7)
    bpm, dur = 118.0, 6.0
    n = int(dur * SR)
    t = np.arange(n) / SR
    y = np.zeros(n)
    beat = 60.0 / bpm
    for k in range(int(dur / beat)):
        i = int(k * beat * SR)
        m = min(int(0.25 * SR), n - i)
        tt = np.arange(m) / SR
        y[i:i + m] += 0.8 * np.sin(2 * np.pi * (50 + 80 * np.exp(-tt * 30)) * tt) * np.exp(-tt * 14)
        j = int((k + 0.5) * beat * SR)
        m = min(int(0.06 * SR), n - j)
        if m > 0:
            y[j:j + m] += 0.25 * rng.standard_normal(m) * np.exp(-np.arange(m) / SR * 80)
    acordes = [(57, 60, 64), (53, 57, 60), (48, 52, 55), (55, 59, 62)]
    compasso = 4 * beat
    for k in range(int(dur / compasso) + 1):
        a, b = int(k * compasso * SR), min(int((k + 1) * compasso * SR), n)
        if a >= n:
            break
        tt = t[a:b]
        env = np.minimum(1.0, (tt - tt[0]) * 30) * np.minimum(1.0, (tt[-1] - tt + 1e-3) * 30)
        for nota in acordes[k % 4]:
            f = 440.0 * 2 ** ((nota - 69 + 0.15) / 12)  # 15 cents acima do A440
            for h, g in ((1, 1.0), (2, 0.4), (3, 0.2)):
                y[a:b] += 0.08 * g * np.sin(2 * np.pi * f * h * tt) * env
        fb = 440.0 * 2 ** ((acordes[k % 4][0] - 24 - 69 + 0.15) / 12)
        y[a:b] += 0.2 * np.sin(2 * np.pi * fb * tt) * env
    y += 0.003 * rng.standard_normal(n)
    return (y / np.max(np.abs(y)) * 0.9).astype(np.float32)


def salvar(nome: str, a) -> None:
    np.save(SAIDA / f"{nome}.npy", np.ascontiguousarray(a))


ORIGENS = {
    "sinal": "sinal sintético determinístico (scripts/captura/librosa_fase4.py), 22.050 Hz, float32",
    "onset_mediana": "librosa.onset.onset_strength(y, sr, aggregate=np.median)",
    "autocorrelacao": "librosa.autocorrelate do envelope de ataques (hop 256) centrado",
    "batidas": "librosa.beat.beat_track(y, sr, units='time')",
    "batidas_bpm": "librosa.beat.beat_track(y, sr, bpm=121, units='time')",
    "cqt_abs": "np.abs(librosa.cqt(y, hop_length=128, fmin=C2, n_bins=60, tuning=0))",
    "mfcc": "librosa.feature.mfcc(y, sr, n_mfcc=13)",
}
TOLERANCIAS = {
    "batidas": {"tipo": "discretas", "comparacao": "batidas em segundos (BPM a 0,1%)", "meta": 1e-9},
    "cqt": {"tipo": "espectral", "comparacao": "erro relativo por quadro (CQT, croma, HPSS)", "meta": 1e-3},
    "mfcc": {"tipo": "espectral", "comparacao": "erro relativo por quadro (STFT, mel, onset, MFCC)", "meta": 1e-4},
}


def registrar_no_manifesto() -> None:
    """Entra no manifesto.json (hash, tamanho, origem, tolerância) cada arquivo desta captura e o `analise/empates.json`."""
    import hashlib

    caminho = RAIZ / "macos/RemixStudio/Tests/Referencias/manifesto.json"
    manifesto = json.loads(caminho.read_text())
    arquivos = manifesto["arquivos"]
    base = caminho.parent
    novos = sorted(SAIDA.glob("*")) + [base / "analise/empates.json"]
    for arquivo in novos:
        relativo = str(arquivo.relative_to(base))
        nome = arquivo.stem
        if nome.startswith(("batidas", "autocorrelacao", "onset")):
            tol = TOLERANCIAS["batidas"]
        elif nome.startswith(("cqt", "chroma", "piptrack", "harmonic")):
            tol = TOLERANCIAS["cqt"]
        else:
            tol = TOLERANCIAS["mfcc"]
        entrada = {
            "sha256": hashlib.sha256(arquivo.read_bytes()).hexdigest(),
            "bytes": arquivo.stat().st_size,
            "origem": ORIGENS.get(nome, "librosa 0.11.0 sobre o sinal sintético (scripts/captura/librosa_fase4.py)")
            if arquivo.parent == SAIDA else "empates registrados da cascata da análise (tarefa 19.5)",
            "grupo": "librosa_fase4" if arquivo.parent == SAIDA else "analise",
            "tolerancia": tol,
            "versionado": True,
        }
        if arquivo.suffix == ".npy":
            a = np.load(arquivo)
            entrada["dtype"] = a.dtype.str
            entrada["forma"] = list(a.shape)
        arquivos[relativo] = entrada
    total = sum(e["bytes"] for e in arquivos.values())
    manifesto["orcamento"]["total_bytes"] = total
    manifesto["orcamento"]["maior_bytes"] = max(e["bytes"] for e in arquivos.values())
    caminho.write_text(json.dumps(manifesto, indent=2, ensure_ascii=False) + "\n")


def main() -> None:
    SAIDA.mkdir(parents=True, exist_ok=True)
    y = sinal_sintetico()
    salvar("sinal", y)
    meta: dict = {"sr": SR, "librosa": librosa.__version__, "numpy": np.__version__}

    # 18.1
    env = librosa.onset.onset_strength(y=y, sr=SR, aggregate=np.median)
    salvar("onset_mediana", env)
    centrado = librosa.onset.onset_strength(y=y, sr=SR, hop_length=256)
    centrado = centrado - centrado.mean()
    salvar("autocorrelacao", librosa.autocorrelate(centrado))
    tempo, batidas = librosa.beat.beat_track(y=y, sr=SR, units="time")
    meta["beat_track"] = {"tempo": float(np.atleast_1d(tempo)[0])}
    salvar("batidas", batidas)
    tempo2, batidas2 = librosa.beat.beat_track(y=y, sr=SR, bpm=121.0, units="time")
    meta["beat_track_bpm"] = {"bpm": 121.0, "tempo": float(np.atleast_1d(tempo2)[0])}
    salvar("batidas_bpm", batidas2)
    meta["tempo"] = float(np.atleast_1d(librosa.feature.tempo(onset_envelope=env, sr=SR))[0])

    # 18.2
    c = np.abs(librosa.cqt(y, sr=SR, hop_length=128, fmin=librosa.note_to_hz("C2"), n_bins=60, bins_per_octave=12, tuning=0.0))
    salvar("cqt_abs", c)
    salvar("chroma_cqt", librosa.feature.chroma_cqt(y=y, sr=SR))
    salvar("chroma_cqt_hop128", librosa.feature.chroma_cqt(y=y, sr=SR, hop_length=128))
    salvar("chroma_cqt_acordes", librosa.feature.chroma_cqt(y=y, sr=SR, fmin=librosa.note_to_hz("C2"), n_octaves=5))
    salvar("chroma_cqt_baixo", librosa.feature.chroma_cqt(y=y, sr=SR, fmin=librosa.note_to_hz("E1"), n_octaves=3,
                                                          bins_per_octave=24, norm=None))
    meta["estimate_tuning"] = float(librosa.estimate_tuning(y=y, sr=SR, bins_per_octave=36))
    meta["estimate_tuning_12"] = float(librosa.estimate_tuning(y=y, sr=SR))
    pitch, mag = librosa.piptrack(y=y, sr=SR)
    meta["piptrack_forma"] = list(pitch.shape)
    indices = np.flatnonzero(pitch.ravel() > 0).astype(np.int32)  # só os picos: a matriz inteira passaria do orçamento de 2 MB
    salvar("piptrack_indices", indices)
    salvar("piptrack_pitch", pitch.ravel()[indices])
    salvar("piptrack_mag", mag.ravel()[indices])
    frequencias = [440.0 * 2 ** ((k + 0.2) / 12) for k in range(-12, 13)] + [0.0, 441.5, 439.0]
    meta["pitch_tuning_entrada"] = frequencias
    meta["pitch_tuning"] = float(librosa.pitch_tuning(np.array(frequencias)))

    # 18.3
    salvar("mfcc", librosa.feature.mfcc(y=y, sr=SR, n_mfcc=13))
    curto = y[: 3 * SR]  # 3 s bastam para o HPSS e mantêm cada arquivo longe do teto de 2 MB
    salvar("harmonic_m1", librosa.effects.harmonic(curto))
    salvar("harmonic_m3", librosa.effects.harmonic(curto, margin=3.0))
    salvar("harmonic_m4", librosa.effects.harmonic(curto, margin=4.0))
    (SAIDA / "meta.json").write_text(json.dumps(meta, indent=1))
    registrar_no_manifesto()


if __name__ == "__main__":
    main()
