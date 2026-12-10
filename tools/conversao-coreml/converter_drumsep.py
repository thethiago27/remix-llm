"""Converte o DrumSep (`inagoy/drumsep`, checkpoint MIT `49469ca8.th`, arquitetura HDemucs)
para CoreML FP16 na interface do `ModeloDeSeparacaoCoreML` do Swift:
  `drums` Float32 [1, 2, 343980] -> `stems` Float32/Float16 [1, 4, 2, 343980]
na ordem fixa da ABI 7: `kick`, `snare`, `toms`, `cymbals`.
(O checkpoint original usa a ordem espanhola `['bombo', 'redoblante', 'platillos', 'toms']`;
o wrapper permuta `[0, 1, 3, 2]` dentro do próprio grafo CoreML.)

Uso:
  tools/treino-bnns/.venv/bin/python -I tools/conversao-coreml/converter_drumsep.py \
      tools/conversao-coreml/saida \
      --bateria .stems/htdemucs/Guess_featuring_billie_eilish_-_Charli_XCX_5cda6c05/drums.wav \
      --referencia .stems/referencias/guess/drumsep
"""

import argparse
import hashlib
import math
import shutil
import subprocess
import sys
import tempfile
import time
import types
from pathlib import Path

import numpy as np
import torch
import torch.nn as nn
import torch.nn.functional as F

AQUI = Path(__file__).resolve().parent
CHECKPOINT = AQUI / "checkpoints" / "drumsep" / "49469ca8.th"
SHA256_DO_CHECKPOINT = "aefaa8543c9b9c75e22f5f32b53ab86dfe416457849af1383ff1aef83401423f"
URL_DO_CHECKPOINT = "https://huggingface.co/vincewin/drumsep/resolve/main/49469ca8.th"
STEMS_ORIGINAIS = ("bombo", "redoblante", "platillos", "toms")
PERMUTACAO_ABI7 = (0, 1, 3, 2)  # bombo->kick, redoblante->snare, toms->toms, platillos->cymbals
STEMS = ("kick", "snare", "toms", "cymbals")
COMPRIMENTO_BLOCO = 343980  # 7,8 s a 44,1 kHz (igual ao HTDemucs)

MAXIMO_DA_TROCA = 1e-4
SDR_MINIMO_FP32 = 55.0
SDR_MINIMO_FP16 = 30.0


def sha256(caminho: Path) -> str:
    h = hashlib.sha256()
    with open(caminho, "rb") as f:
        for bloco in iter(lambda: f.read(1 << 20), b""):
            h.update(bloco)
    return h.hexdigest()


def carregar_drumsep():
    if sha256(CHECKPOINT) != SHA256_DO_CHECKPOINT:
        sys.exit(f"{CHECKPOINT.name}: SHA-256 diferente do esperado ({SHA256_DO_CHECKPOINT[:12]}…). Baixe de {URL_DO_CHECKPOINT}.")
    from demucs.hdemucs import HDemucs
    from demucs.states import load_model

    pedidas = set(torch.serialization.get_unsafe_globals_in_checkpoint(str(CHECKPOINT)))
    conhecidas = {"demucs.hdemucs.HDemucs"}
    if not pedidas <= conhecidas:
        sys.exit(f"o checkpoint pede classes não conferidas: {sorted(pedidas - conhecidas)}")
    with torch.serialization.safe_globals([HDemucs]):
        pacote = torch.load(str(CHECKPOINT), map_location="cpu", weights_only=True)
    modelo = load_model(pacote)
    if not isinstance(modelo, HDemucs) or not modelo.cac or tuple(modelo.sources) != STEMS_ORIGINAIS:
        sys.exit(f"checkpoint inesperado: type={type(modelo)} cac={getattr(modelo, 'cac', None)} sources={getattr(modelo, 'sources', None)}")
    return modelo.eval()


class BaseDeFourier(nn.Module):
    def __init__(self, nfft: int):
        super().__init__()
        n = torch.arange(nfft, dtype=torch.float64)
        f = torch.arange(nfft // 2, dtype=torch.float64)
        janela = torch.hann_window(nfft, periodic=True, dtype=torch.float64)
        angulo = 2 * math.pi * f[:, None] * n[None, :] / nfft
        base = torch.cat([janela * torch.cos(angulo), -janela * torch.sin(angulo)]) / math.sqrt(nfft)
        self.register_buffer("base", base.float()[:, None, :])
        dobro = torch.full((nfft // 2,), 2.0)
        dobro[0] = 1.0
        self.register_buffer("dobro", torch.cat([dobro, dobro])[None, :, None])
        self.register_buffer("janela2", (janela ** 2).float()[None, None, :])


def _spec_real(self, x):
    hl, nfft = self.hop_length, self.nfft
    le = int(math.ceil(x.shape[-1] / hl))
    pad = hl // 2 * 3
    x = F.pad(x, (pad, pad + le * hl - x.shape[-1]), mode="reflect")
    x = F.pad(x, (nfft // 2, nfft // 2), mode="reflect")
    canais = x.shape[1]
    z = F.conv1d(x.reshape(canais, 1, -1), self.base_de_fourier.base, stride=hl)
    z = z.reshape(canais, 2, nfft // 2, -1)
    return z[..., 2: 2 + le]


def _magnitude_real(self, z):
    canais, _, bins, quadros = z.shape
    return z.reshape(1, canais * 2, bins, quadros)


def _mask_real(self, z, m):
    _, stems, _, bins, quadros = m.shape
    return m.reshape(stems * self.audio_channels, 2, bins, quadros)


def _ispec_real(self, z, length=None, scale=0):
    assert scale == 0
    hl, nfft = self.hop_length, self.nfft
    faixas, _, bins, quadros = z.shape
    z = z.reshape(faixas, 2 * bins, quadros) * self.base_de_fourier.dobro
    z = F.pad(z, (2, 2))
    pad = hl // 2 * 3
    le = hl * int(math.ceil(length / hl)) + 2 * pad
    y = F.conv_transpose1d(z, self.base_de_fourier.base, stride=hl)
    envelope = F.conv_transpose1d(torch.ones(1, 1, quadros + 4), self.base_de_fourier.janela2, stride=hl)
    y = y[..., nfft // 2: nfft // 2 + le] / envelope[..., nfft // 2: nfft // 2 + le]
    x = y[..., pad: pad + length]
    return x.reshape(1, -1, self.audio_channels, length)


def _unfold_sem_strided(a, kernel_size, stride):
    length = a.shape[-1]
    n_frames = math.ceil(length / stride)
    tgt_length = (n_frames - 1) * stride + kernel_size
    a = F.pad(a, (0, tgt_length - length))
    return torch.stack([a[..., i * stride : i * stride + kernel_size] for i in range(n_frames)], dim=-2)


def _local_state_seguro(self, x):
    """Versão numericamente equivalente de `LocalState.forward` que divide Q e K por sqrt(d)^0.5
    antes do produto escalar para não estourar o teto de FP16 (65504) em `einsum`."""
    B, C, T = x.shape
    heads = self.heads
    indexes = torch.arange(T, device=x.device, dtype=x.dtype)
    delta = indexes[:, None] - indexes[None, :]

    queries = self.query(x).view(B, heads, -1, T)
    keys = self.key(x).view(B, heads, -1, T)
    escala = keys.shape[2] ** -0.25
    dots = torch.einsum("bhct,bhcs->bhts", keys * escala, queries * escala)
    if self.nfreqs:
        periods = torch.arange(1, self.nfreqs + 1, device=x.device, dtype=x.dtype)
        freq_kernel = torch.cos(2 * math.pi * delta / periods.view(-1, 1, 1))
        freq_q = self.query_freqs(x).view(B, heads, -1, T) / (self.nfreqs ** 0.5)
        dots = dots + torch.einsum("fts,bhfs->bhts", freq_kernel, freq_q)
    if self.ndecay:
        decays = torch.arange(1, self.ndecay + 1, device=x.device, dtype=x.dtype)
        decay_q = torch.sigmoid(self.query_decay(x).view(B, heads, -1, T)) / 2
        decay_kernel = -decays.view(-1, 1, 1) * delta.abs() / (self.ndecay ** 0.5)
        dots = dots + torch.einsum("fts,bhfs->bhts", decay_kernel, decay_q)

    dots = dots.masked_fill(torch.eye(T, device=dots.device, dtype=torch.bool), -100.0)
    weights = torch.softmax(dots, dim=2)

    content = self.content(x).view(B, heads, -1, T)
    result = torch.einsum("bhts,bhct->bhcs", weights, content)
    if self.nfreqs:
        time_sig = torch.einsum("bhts,fts->bhfs", weights, freq_kernel)
        result = torch.cat([result, time_sig], 2)
    result = result.reshape(B, -1, T)
    return x + self.proj(result)


def trocar_o_espectro(modelo):
    import demucs.demucs
    import demucs.utils

    demucs.utils.unfold = _unfold_sem_strided
    demucs.demucs.unfold = _unfold_sem_strided
    modelo.base_de_fourier = BaseDeFourier(modelo.nfft)
    for nome, funcao in (("_spec", _spec_real), ("_magnitude", _magnitude_real), ("_mask", _mask_real), ("_ispec", _ispec_real)):
        setattr(modelo, nome, types.MethodType(funcao, modelo))
    for mod in modelo.modules():
        if isinstance(mod, demucs.demucs.LocalState):
            mod.forward = types.MethodType(_local_state_seguro, mod)
    return modelo


class DrumSepExport(nn.Module):
    """Reordena os 4 sub-stems de [bombo, redoblante, platillos, toms] para [kick, snare, toms, cymbals]."""

    def __init__(self, modelo):
        super().__init__()
        self.modelo = modelo
        self.register_buffer("ordem", torch.tensor(PERMUTACAO_ABI7, dtype=torch.long))

    def forward(self, drums: torch.Tensor) -> torch.Tensor:
        out = self.modelo(drums)
        return torch.index_select(out, dim=1, index=self.ordem)


def ler_wav_estereo(caminho: Path, taxa: int = 44100) -> np.ndarray:
    import soundfile
    dados, sr = soundfile.read(str(caminho), dtype="float32", always_2d=True)
    if sr != taxa or dados.shape[1] != 2:
        with tempfile.TemporaryDirectory() as pasta:
            wav = Path(pasta) / "drums.wav"
            subprocess.run(["/usr/bin/afconvert", "-f", "WAVE", "-d", f"LEF32@{taxa}", "-c", "2", str(caminho), str(wav)], check=True)
            dados, sr = soundfile.read(str(wav), dtype="float32", always_2d=True)
    return dados.T.copy()


def separar_como_o_app(separar_bloco, audio: np.ndarray, comprimento: int) -> np.ndarray:
    n = audio.shape[1]
    mono = audio.astype(np.float64).mean(axis=0)
    media, desvio = np.float32(mono.mean()), np.float32(mono.std(ddof=1) if n > 1 else 0)
    if not desvio > 1e-8:
        desvio = np.float32(1)
    cruzamento = comprimento // 4
    inicios = list(range(0, max(n - cruzamento, 1), comprimento - cruzamento))
    i = np.arange(cruzamento, dtype=np.float64)
    sobe = (np.sin(np.pi / 2 * (i + 0.5) / cruzamento) ** 2).astype(np.float32)
    desce = (np.cos(np.pi / 2 * (i + 0.5) / cruzamento) ** 2).astype(np.float32)
    stems = np.zeros((len(STEMS), 2, n), np.float32)
    for w, inicio in enumerate(inicios):
        m = min(comprimento, n - inicio)
        entrada = np.zeros((1, 2, comprimento), np.float32)
        entrada[0, :, :m] = (audio[:, inicio:inicio + m] - media) / desvio
        saida = np.asarray(separar_bloco(entrada), np.float32)[0, :, :, :m] * desvio + media
        peso = np.ones(m, np.float32)
        if w > 0:
            peso[:cruzamento] = sobe
        if w < len(inicios) - 1:
            peso[comprimento - cruzamento:] = desce
        stems[:, :, inicio:inicio + m] += peso * saida
    return stems


def sdr(referencia, estimado) -> float:
    ref = np.asarray(referencia, np.float64)
    est = np.asarray(estimado, np.float64)
    erro = np.sum((ref - est) ** 2)
    return float("inf") if erro == 0 else 10.0 * math.log10(np.sum(ref ** 2) / erro)


def formatar(sdrs: dict) -> str:
    return ", ".join(f"{nome} {valor:.1f} dB" for nome, valor in sdrs.items())


def compilar(pacote: Path, destino: Path) -> Path:
    with tempfile.TemporaryDirectory() as pasta:
        subprocess.run(["xcrun", "coremlcompiler", "compile", str(pacote), pasta], check=True, capture_output=True)
        if destino.exists():
            shutil.rmtree(destino)
        shutil.move(str(Path(pasta) / (pacote.stem + ".mlmodelc")), destino)
    return destino


def main():
    import coremltools as ct

    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("saida", type=Path)
    parser.add_argument("--bateria", type=Path, required=True, help="stem drums.wav para conferência")
    parser.add_argument("--inicio", type=float, default=30.0)
    parser.add_argument("--precisao", choices=("fp16", "fp32"), default="fp16")
    parser.add_argument("--referencia", type=Path, help="pasta onde salvar os 4 sub-stems de referência do PyTorch")
    args = parser.parse_args()
    args.saida.mkdir(parents=True, exist_ok=True)
    torch.set_grad_enabled(False)

    modelo_base = carregar_drumsep()
    export_orig = DrumSepExport(modelo_base).eval()
    comprimento = COMPRIMENTO_BLOCO
    print(f"DrumSep {CHECKPOINT.name}: {sum(p.numel() for p in modelo_base.parameters()) / 1e6:.1f} M params, bloco {comprimento} amostras", flush=True)

    bateria = ler_wav_estereo(args.bateria)
    t0 = time.perf_counter()
    inteira = separar_como_o_app(lambda entrada: export_orig(torch.from_numpy(entrada)).numpy(), bateria, comprimento)
    print(f"bateria inteira pelo PyTorch: {bateria.shape[1]} amostras em {time.perf_counter() - t0:.1f} s", flush=True)
    if args.referencia:
        import soundfile
        args.referencia.mkdir(parents=True, exist_ok=True)
        for i, nome in enumerate(STEMS):
            soundfile.write(str(args.referencia / f"{nome}.wav"), inteira[i].T, 44100, subtype="FLOAT")
        print(f"referência gravada em {args.referencia}", flush=True)

    mono = bateria.mean(axis=0)
    media, desvio = float(mono.mean()), float(mono.std(ddof=1))
    a = min(int(args.inicio * 44100), max(0, bateria.shape[1] - comprimento))
    trecho = ((bateria[:, a:a + comprimento] - media) / max(desvio, 1e-8))[None].astype(np.float32)

    original = export_orig(torch.from_numpy(trecho)).numpy()
    trocar_o_espectro(modelo_base)
    trocado = export_orig(torch.from_numpy(trecho)).numpy()
    diff = float(np.abs(original - trocado).max())
    sdrs_troca = {nome: sdr(original[0, i], trocado[0, i]) for i, nome in enumerate(STEMS)}
    print(f"1. troca do espectro: max_diff={diff:.3g} | SDR {formatar(sdrs_troca)}", flush=True)
    if diff > MAXIMO_DA_TROCA:
        sys.exit(f"troca do espectro divergiu ({diff:.3g} > {MAXIMO_DA_TROCA})")

    torch.backends.mha.set_fastpath_enabled(False)
    rastreado = torch.jit.trace(export_orig, torch.from_numpy(trecho), check_trace=False)

    pacotes = {}
    # Armazena pesos grandes (>= 256 elementos) em FP16 via `constexpr_cast` com execução em FP32:
    # reduz o artefato quase pela metade (~185 MB zip), evita overflow FP16 do `LocalState`/bottleneck do HDemucs
    # e mantém SDR > 60 dB em todos os 4 sub-stems na CPU.
    from coremltools.converters.mil.mil import Builder as mb
    from coremltools.converters.mil.mil.passes.graph_pass import AbstractGraphPass
    from coremltools.converters.mil.mil.passes.helper import block_context_manager
    from coremltools.converters.mil.mil.passes.pass_pipeline import PassPipeline
    from coremltools.converters.mil.mil.passes.pass_registry import PASS_REGISTRY, register_pass

    if "custom::comprimir_pesos_fp16" not in PASS_REGISTRY.passes:
        @register_pass(namespace="custom")
        class comprimir_pesos_fp16(AbstractGraphPass):
            def apply(self, prog):
                for f in prog.functions.values():
                    self._aplicar_bloco(f)

            @block_context_manager
            def _aplicar_bloco(self, block):
                for op in list(block.operations):
                    for sub in op.blocks:
                        self._aplicar_bloco(sub)
                    if op.op_type == "const" and op.val is not None and op.val.val is not None:
                        arr = op.val.val
                        if isinstance(arr, np.ndarray) and arr.dtype == np.float32 and arr.size >= 256:
                            if np.all(np.isfinite(arr)) and float(np.max(np.abs(arr))) < 65000.0:
                                novo = mb.constexpr_cast(
                                    source_val=arr.astype(np.float16),
                                    output_dtype="fp32",
                                    before_op=op,
                                    name=op.name + "_fp16",
                                )
                                op.enclosing_block.replace_uses_of_var_after_op(
                                    anchor_op=op, old_var=op.outputs[0], new_var=novo
                                )
                                block.remove_ops([op])

    etapas = [("fp32", False, SDR_MINIMO_FP32)]
    if args.precisao == "fp16":
        etapas.append(("fp16", True, SDR_MINIMO_FP16))
    for nome, comprimir_fp16, minimo in etapas:
        pacote = args.saida / f"drumsep-4s-{nome}.mlpackage"
        if pacote.exists():
            shutil.rmtree(pacote)
        kwargs_pass = {}
        if comprimir_fp16:
            pipeline = PassPipeline.DEFAULT
            pipeline.append_pass("custom::comprimir_pesos_fp16")
            kwargs_pass["pass_pipeline"] = pipeline
        mlmodel = ct.convert(
            rastreado,
            inputs=[ct.TensorType(name="drums", shape=(1, 2, comprimento), dtype=np.float32)],
            outputs=[ct.TensorType(name="stems", dtype=np.float32)],
            convert_to="mlprogram",
            compute_precision=ct.precision.FLOAT32,
            minimum_deployment_target=ct.target.macOS15,
            **kwargs_pass,
        )
        mlmodel.short_description = "DrumSep (inagoy/drumsep, MIT) em CoreML: drums [1,2,L] -> [kick, snare, toms, cymbals]"
        mlmodel.save(str(pacote))
        pacotes[nome] = pacote

        ml = ct.models.MLModel(str(pacote), compute_units=ct.ComputeUnit.CPU_ONLY)
        _ = ml.predict({"drums": trecho})
        t_pred = time.perf_counter()
        saida_trecho = np.asarray(ml.predict({"drums": trecho})["stems"], dtype=np.float32)
        dt = time.perf_counter() - t_pred
        pelo_coreml = separar_como_o_app(lambda entrada: ml.predict({"drums": entrada})["stems"], bateria, comprimento)
        sdrs = {n: sdr(inteira[i], pelo_coreml[i]) for i, n in enumerate(STEMS)}
        sdrs_tr = {n: sdr(original[0, i], saida_trecho[0, i]) for i, n in enumerate(STEMS)}
        print(f"{'2' if nome == 'fp32' else '3'}. CoreML {nome} CPU: {dt:.2f} s/bloco | SDR bateria inteira {formatar(sdrs)} (trecho: {formatar(sdrs_tr)})", flush=True)
        if any((not math.isfinite(v)) or v < minimo for v in sdrs.values()):
            sys.exit(f"CoreML {nome} abaixo do limite ou NaN ({formatar(sdrs)}; mínimo {minimo} dB)")

    identificador = f"drumsep-4s-{args.precisao}-v1"
    compilado = compilar(pacotes[args.precisao], args.saida / f"{identificador}.mlmodelc")
    zip_ = args.saida / f"{identificador}.mlmodelc.zip"
    zip_.unlink(missing_ok=True)
    subprocess.run(["/usr/bin/ditto", "-c", "-k", "--keepParent", str(compilado), str(zip_)], check=True)
    # Remove .mlpackage temporários para não ocupar espaço extra
    for p in pacotes.values():
        shutil.rmtree(p, ignore_errors=True)
    h = sha256(zip_)
    print(f"\nArtefato: {zip_}")
    print(f"Tamanho:  {zip_.stat().st_size} bytes")
    print(f"SHA-256:  {h}")


if __name__ == "__main__":
    main()
