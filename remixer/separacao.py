"""Separação de fontes: o "unzip" aproximado da música mixada.

Fica atrás de um Protocol para dar pra trocar o Demucs por outro modelo (ex.: RoFormer via
o pacote audio-separator) sem mexer no resto. A separação é lenta, então o resultado fica em cache.
"""
from __future__ import annotations

import hashlib
import importlib.util
import shutil
import subprocess
import sys
from dataclasses import dataclass
from pathlib import Path
from typing import Protocol

import librosa
import numpy as np
import soundfile as sf

NOMES_STEMS = ("vocals", "drums", "bass", "other")
TODOS_STEMS = ("vocals", "drums", "bass", "other", "instrumental", "harmonia")


def _chave_cache(musica: Path) -> str:
    """Identificador único do arquivo (stem + hash rápido do conteúdo) para evitar colisões de cache."""
    h = hashlib.sha256()
    stat = musica.stat()
    h.update(str(stat.st_size).encode())
    with musica.open("rb") as f:
        h.update(f.read(65536))
        if stat.st_size > 65536:
            f.seek(max(0, stat.st_size - 65536))
            h.update(f.read(65536))
    return f"{musica.stem}_{h.hexdigest()[:8]}"


@dataclass(frozen=True)
class Stems:
    pasta: Path

    def caminho(self, nome: str) -> Path:
        return self.pasta / f"{nome}.wav"

    def tem(self, nome: str) -> bool:
        return self.caminho(nome).exists()

    def disponiveis(self) -> set[str]:
        return {nome for nome in TODOS_STEMS if self.tem(nome)}

    def carregar_harmonia(self, sr: int) -> np.ndarray | None:
        """O instrumental da original sem percussão: "other" do Demucs, ou o instrumental do UVR
        passado por HPSS (separa o que é sustentado do que é ataque). Fica em cache como harmonia.wav."""
        if self.tem("harmonia"):
            return self.carregar("harmonia", sr)
        if self.tem("other"):
            return self.carregar("other", sr)
        if not self.tem("instrumental"):
            return None
        print("Tirando a percussão do instrumental (HPSS)...")
        instrumental = self.carregar("instrumental", sr)
        harmonia = np.stack([librosa.effects.harmonic(canal, margin=4.0) for canal in instrumental]).astype(np.float32)
        temporario = self.pasta / ".harmonia.tmp.wav"
        sf.write(temporario, harmonia.T, sr)
        temporario.replace(self.caminho("harmonia"))
        return harmonia

    def carregar(self, nome: str, sr: int) -> np.ndarray:
        """Retorna áudio estéreo (2, amostras) em float32."""
        audio, _ = librosa.load(self.caminho(nome), sr=sr, mono=False)
        if audio.ndim == 1:
            audio = np.stack([audio, audio])
        elif audio.shape[0] > 2:
            audio = audio[:2]
        return audio.astype(np.float32)


class Separador(Protocol):
    def separar(self, musica: Path) -> Stems: ...


class PastaDeStems:
    """Stems já separados (por outro modelo, pela DAW ou num teste)."""

    def __init__(self, pasta: Path):
        self._pasta = pasta

    def separar(self, musica: Path) -> Stems:
        if not (self._pasta / "vocals.wav").exists():
            raise FileNotFoundError(f"Falta {self._pasta / 'vocals.wav'} (drums.wav é opcional)")
        return Stems(self._pasta)


class SeparadorDemucs:
    def __init__(self, pasta_cache: Path, modelo: str = "htdemucs"):
        self._cache = pasta_cache
        self._modelo = modelo

    def separar(self, musica: Path) -> Stems:
        chave = _chave_cache(musica)
        pasta = self._cache / self._modelo / chave
        if all((pasta / f"{n}.wav").exists() for n in NOMES_STEMS):
            return Stems(pasta)
        if importlib.util.find_spec("demucs") is None:
            raise RuntimeError(
                "O módulo 'demucs' não está instalado neste ambiente. "
                "Instale com: uv sync (ou pip install demucs)."
            )
        print(f"Separando stems com {self._modelo} (demora alguns minutos na CPU)...")
        tmp = self._cache / f".tmp_{self._modelo}_{chave}"
        if tmp.exists():
            shutil.rmtree(tmp)
        tmp.mkdir(parents=True, exist_ok=True)
        try:
            subprocess.run(
                [sys.executable, "-m", "demucs", "-n", self._modelo, "-o", str(tmp), str(musica)],
                check=True,
            )
            gerado = tmp / self._modelo / musica.stem
            pasta.parent.mkdir(parents=True, exist_ok=True)
            if pasta.exists():
                shutil.rmtree(pasta)
            gerado.replace(pasta)
        finally:
            if tmp.exists():
                shutil.rmtree(tmp, ignore_errors=True)
        return Stems(pasta)


class SeparadorUVR:
    """Modelos do UVR (MDX-Net, RoFormer...) via pacote audio-separator.

    Os modelos de vocal separam só vocal e instrumental, então não há drums.wav: o remix usa
    a bateria programada. Costumam dar um vocal mais limpo que o Demucs.
    """

    def __init__(self, pasta_cache: Path, modelo: str = "UVR-MDX-NET-Voc_FT.onnx"):
        self._cache = pasta_cache
        self._modelo = modelo

    def separar(self, musica: Path) -> Stems:
        chave = _chave_cache(musica)
        pasta = self._cache / Path(self._modelo).stem / chave
        if (pasta / "vocals.wav").exists() and (pasta / "instrumental.wav").exists():
            return Stems(pasta)
        try:
            from audio_separator.separator import Separator  # import pesado (PyTorch), só quando usado
        except ModuleNotFoundError as e:
            raise RuntimeError(
                "O módulo 'audio-separator' não está instalado para --separador uvr. "
                "Instale com: uv sync --extra uvr (ou pip install 'audio-separator[cpu]')."
            ) from e

        print(f"Separando vocal com {self._modelo} (demora alguns minutos na CPU)...")
        tmp = self._cache / f".tmp_{Path(self._modelo).stem}_{chave}"
        if tmp.exists():
            shutil.rmtree(tmp)
        tmp.mkdir(parents=True, exist_ok=True)
        try:
            separador = Separator(
                output_dir=str(tmp),
                model_file_dir=str(self._cache / "modelos"),
                output_format="WAV",
            )
            separador.load_model(model_filename=self._modelo)
            for arquivo in separador.separate(str(musica)):
                caminho = Path(arquivo) if Path(arquivo).is_absolute() else tmp / arquivo
                nome = "vocals" if "vocal" in caminho.name.lower() else "instrumental"
                caminho.replace(tmp / f"{nome}.wav")
            pasta.parent.mkdir(parents=True, exist_ok=True)
            if pasta.exists():
                shutil.rmtree(pasta)
            tmp.replace(pasta)
        finally:
            if tmp.exists():
                shutil.rmtree(tmp, ignore_errors=True)
        return Stems(pasta)
