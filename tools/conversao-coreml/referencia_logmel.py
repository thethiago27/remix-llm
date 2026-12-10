"""Referência do log-mel do Beat This! para o teste do Swift (tarefa 47.8, Frente C2).

Gera um sinal sintético que o teste do Swift sabe gerar igual (duas senoides e um clique a cada 0,25 s), calcula o log-mel com o
torchaudio, com os parâmetros do `LogMelSpect` do Beat This! (22.050 Hz, n_fft 1024, hop 441, 128 bandas de 30 a 11.000 Hz, escala
slaney, magnitude normalizada pelo tamanho do quadro, log1p(1000 x)), e grava os quadros num JSON.

Uso: tools/treino-bnns/.venv/bin/python -I tools/conversao-coreml/referencia_logmel.py <saida.json>
"""
import json
import math
import sys

import numpy as np
import torch
import torchaudio

TAXA = 22050
AMOSTRAS = TAXA  # 1 s


def sinal() -> np.ndarray:
    n = np.arange(AMOSTRAS, dtype=np.float64)
    t = n / TAXA
    x = 0.5 * np.sin(2 * math.pi * 220 * t) + 0.25 * np.sin(2 * math.pi * 1760 * t + 0.3)
    fase = n % 5512
    clique = np.where(fase < 110, 0.8 * np.exp(-fase / 20.0) * np.sin(2 * math.pi * 3000 * fase / TAXA), 0.0)
    return (x + clique).astype(np.float32)


def main() -> None:
    saida = sys.argv[1]
    mel = torchaudio.transforms.MelSpectrogram(
        sample_rate=TAXA, n_fft=1024, hop_length=441, f_min=30, f_max=11000, n_mels=128,
        mel_scale="slaney", normalized="frame_length", power=1,
    )
    x = torch.from_numpy(sinal())
    logmel = torch.log1p(1000 * mel(x)).T  # [quadros, 128]
    quadros = [[round(float(v), 6) for v in linha] for linha in logmel.numpy()]
    with open(saida, "w") as f:
        json.dump({
            "torch": torch.__version__, "torchaudio": torchaudio.__version__,
            "sinal": "0,5 sen(2π 220 t) + 0,25 sen(2π 1760 t + 0,3) + clique de 3 kHz (0,8 e^(-f/20)) nas 110 primeiras amostras de cada 5512",
            "taxa": TAXA, "amostras": AMOSTRAS, "quadros": quadros,
        }, f, separators=(",", ":"))
    print(f"{len(quadros)} quadros de {len(quadros[0])} bandas em {saida}")


if __name__ == "__main__":
    main()
