"""Tarefa 2.2: música sintética (D19) e decodificação dos MP3 reais.

Versionado: hash do mix e dos 4 stems em PCM_16, RMS por compasso e três trechos de 0,5 s por stem.
Local: para cada MP3 das sessões, o número de amostras e os 2 s iniciais decodificados pelo libsndfile.
"""
from __future__ import annotations

import numpy as np
import soundfile as sf

from . import base

GRUPO = "musica"
DESCRICAO = "música sintética (web._gerar_musica_demo) e decodificação dos MP3 pelo libsndfile"

SR = 44100
BPM = 118
TEMPO = 60 / BPM
ANACRUSE = 2 * TEMPO
COMPASSOS = 8 + 16 + 8 + 8 + 8 + 4  # estrutura de _gerar_musica_demo
CAUDA_S = 2.0
TRECHO_S = 0.5
# Três trechos por sinal, em segundos: verso, refrão e segundo refrão (todos com bateria, baixo, harmonia e voz).
INICIOS_DOS_TRECHOS_S = (30.0, 60.0, 90.0)
STEMS = ("drums", "bass", "other", "vocals")


def _pcm16(arquivo) -> np.ndarray:
    dados, sr = sf.read(arquivo, dtype="int16", always_2d=False)
    assert sr == SR, (arquivo, sr)
    assert dados.ndim == 1, f"{arquivo}: esperava mono"
    return dados


def _rms_por_compasso(pcm: np.ndarray) -> list[float]:
    """RMS linear (float64, amostras de PCM_16 divididas por 32768) de cada um dos 52 compassos.

    O compasso k vai de `round((ANACRUSE + 4*k*TEMPO) * SR)` a `round((ANACRUSE + 4*(k+1)*TEMPO) * SR)`.
    """
    x = pcm.astype(np.float64) / 32768.0
    limites = [int(round((ANACRUSE + 4 * k * TEMPO) * SR)) for k in range(COMPASSOS + 1)]
    return [float(np.sqrt(np.mean(x[a:b] ** 2))) for a, b in zip(limites[:-1], limites[1:])]


def _sintetica(ctx: base.Contexto) -> None:
    pasta = ctx.musica_sintetica()
    sinais = {"mix": pasta / "musica_teste.wav", **{nome: pasta / "stems" / f"{nome}.wav" for nome in STEMS}}
    esperado = int(round((ANACRUSE + COMPASSOS * 4 * TEMPO + CAUDA_S) * SR))
    resumo: dict[str, dict] = {}
    for nome, arquivo in sinais.items():
        pcm = _pcm16(arquivo)
        assert len(pcm) == esperado, f"{nome}: {len(pcm)} amostras, esperava {esperado}"
        trechos = np.stack([pcm[int(i * SR): int(i * SR) + int(TRECHO_S * SR)] for i in INICIOS_DOS_TRECHOS_S])
        ctx.npy(f"musica/trechos_{nome}.npy", trechos.astype(np.int32),
                origem=f"web._gerar_musica_demo -> {arquivo.name}, 3 trechos de 0,5 s em PCM_16 (inteiros de -32768 a 32767)",
                tolerancia="exato", extra={"inicios_s": list(INICIOS_DOS_TRECHOS_S), "taxa": SR})
        resumo[nome] = {
            "arquivo_original": arquivo.name,
            "amostras": int(len(pcm)),
            "sha256_pcm16": base.sha256_bytes(pcm.astype("<i2").tobytes()),
            "sha256_arquivo_wav": base.sha256_arquivo(arquivo),
            "pico_pcm16": int(np.max(np.abs(pcm.astype(np.int32)))),
            "rms_por_compasso": _rms_por_compasso(pcm),
        }
    ctx.json("musica/musica.json", {
        "descricao": "Faixa sintética de web._gerar_musica_demo: 118 BPM, Lá menor, anacruse de 2 tempos, rng default_rng(3).",
        "taxa": SR, "bpm": BPM, "anacruse_s": ANACRUSE, "compassos": COMPASSOS, "cauda_s": CAUDA_S,
        "hash": "SHA-256 dos bytes int16 little-endian de cada WAV em PCM_16 (sem o cabeçalho)",
        "rms": "linear, float64, sobre as amostras PCM_16 / 32768, compasso k de round((anacruse+4k*tempo)*sr) a round((anacruse+4(k+1)*tempo)*sr)",
        "sinais": resumo,
    }, origem="web._gerar_musica_demo, lido de volta com soundfile em int16", tolerancia="exato", indentar=True)


def _mp3(ctx: base.Contexto) -> None:
    for musica in ctx.musicas_reais():
        info = sf.info(musica.mp3)
        # O número de amostras de um MP3 não é a `info.frames` dos metadados: é o que a decodificação entrega.
        with base.capturar_stderr_nativo() as avisos_c:
            decodificado, sr = sf.read(musica.mp3, dtype="float32", always_2d=True)
        dois_s = decodificado[: 2 * sr].T  # (canais, amostras), float32 não intercalado
        ctx.npy("decodificacao_inicio_2s.npy", np.ascontiguousarray(dois_s), musica=musica.chave, versionado=False,
                origem=f"soundfile {sf.__version__} (libsndfile {sf.__libsndfile_version__}), sf.read(dtype='float32')[:2*sr]",
                tolerancia="informativo", extra={"layout": "canais x amostras", "taxa": sr})
        ctx.json("decodificacao.json", {
            "arquivo": musica.mp3.name,
            "titulo": musica.titulo,
            "sha256_mp3": base.sha256_arquivo(musica.mp3),
            "bytes_mp3": musica.mp3.stat().st_size,
            "taxa": sr,
            "canais": int(decodificado.shape[1]),
            "formato": info.format, "subtipo": info.subtype,
            "frames_segundo_os_metadados": int(info.frames),
            "amostras_decodificadas": int(decodificado.shape[0]),
            "duracao_s": decodificado.shape[0] / sr,
            "diferenca_metadados_menos_decodificado": int(info.frames) - int(decodificado.shape[0]),
            "avisos_do_decodificador": avisos_c,
        }, musica=musica.chave, versionado=False, origem="soundfile.info e sf.read do MP3 inteiro", tolerancia="exato",
            indentar=True)


def rodar(ctx: base.Contexto) -> None:
    _sintetica(ctx)
    _mp3(ctx)
