"""Converte o SwiftF0 (ONNX, MIT) para CoreML FP32 (`swift-f0-fp32-v1.mlmodelc`),
valida contra o `swift_f0.SwiftF0()` em sinais sintéticos, faz benchmark de
compute units, empacota o `.mlmodelc.zip` e grava opcionalmente a referência do
vocal real (--referencia).

Uso:
  tools/treino-bnns/.venv/bin/python -I tools/conversao-coreml/converter_swift_f0.py \
      [--saida tools/conversao-coreml/saida] [--referencia]
"""
import argparse
import hashlib
import json
import os
import shutil
import subprocess
import time

import coremltools as ct
import numpy as np
import onnx
import onnxruntime as ort
import swift_f0
import torch
import torch.nn as nn
import torch.nn.functional as F
from onnx import numpy_helper

TAXA_HZ = 16000
HOP_AMOSTRAS = 256
AMOSTRAS_JANELA = 16000
QUADROS_JANELA = 62
IDENTIFICADOR = "swift-f0-fp32-v1"
REPO_RAIZ = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
VOCAL_REAL_PADRAO = os.path.join(
    REPO_RAIZ, ".stems", "htdemucs", "Guess_featuring_billie_eilish_-_Charli_XCX_5cda6c05", "vocals.wav"
)
REF_JSON_PADRAO = os.path.join(
    REPO_RAIZ, ".stems", "referencias", "guess", "pitch-vocal", "swift-f0.json"
)


def _fatores_fft2d(n1: int, n2: int):
    k1 = np.arange(n1)[:, None]
    n1_idx = np.arange(n1)[None, :]
    a1 = ((k1 * n1_idx) % n1).astype(np.float32) * np.float32(2.0 * np.pi / n1)
    c1, s1 = np.cos(a1), -np.sin(a1)

    n2_idx = np.arange(n2)[None, :]
    at = ((k1 * n2_idx) % (n1 * n2)).astype(np.float32) * np.float32(2.0 * np.pi / (n1 * n2))
    ct_w, st_w = np.cos(at), -np.sin(at)

    k2 = np.arange(n2)[None, :]
    n2c = np.arange(n2)[:, None]
    a2 = ((n2c * k2) % n2).astype(np.float32) * np.float32(2.0 * np.pi / n2)
    c2, s2 = np.cos(a2), -np.sin(a2)
    return tuple(torch.from_numpy(x.astype(np.float32)) for x in (c1, s1, ct_w, st_w, c2, s2))


class STFTCooleyTukey(nn.Module):
    """STFT real em 2D Cooley-Tukey sem ops complexos para baixar limpo no CoreML MIL."""

    def __init__(self, n_fft: int, n1: int, n2: int, win_arr: np.ndarray, proj_arr: np.ndarray):
        super().__init__()
        self.n_fft = n_fft
        self.n1 = n1
        self.n2 = n2
        self.pad_l = n_fft // 2
        self.total_len = (QUADROS_JANELA - 1) * HOP_AMOSTRAS + n_fft
        self.pad_r = max(0, self.total_len - (self.pad_l + AMOSTRAS_JANELA))
        self.n_bins = n_fft // 2 + 1
        self.register_buffer("win", torch.from_numpy(win_arr.astype(np.float32)))
        c1, s1, ct_w, st_w, c2, s2 = _fatores_fft2d(n1, n2)
        for nome, tensor in (("c1", c1), ("s1", s1), ("ct_w", ct_w), ("st_w", st_w), ("c2", c2), ("s2", s2)):
            self.register_buffer(nome, tensor)
        self.register_buffer("proj", torch.from_numpy(proj_arr.astype(np.float32)))

    def forward(self, audio: torch.Tensor) -> torch.Tensor:
        xp = F.pad(audio, (self.pad_l, self.pad_r))[:, : self.total_len]
        hops = xp.view(-1, HOP_AMOSTRAS)
        n_hops = self.n_fft // HOP_AMOSTRAS
        frames = torch.cat([hops[i : i + QUADROS_JANELA] for i in range(n_hops)], dim=1)
        wframes = (frames * self.win).view(QUADROS_JANELA, self.n1, self.n2)
        r1 = torch.matmul(self.c1, wframes)
        i1 = torch.matmul(self.s1, wframes)
        r2 = r1 * self.ct_w - i1 * self.st_w
        i2 = r1 * self.st_w + i1 * self.ct_w
        r3 = torch.matmul(r2, self.c2) - torch.matmul(i2, self.s2)
        i3 = torch.matmul(r2, self.s2) + torch.matmul(i2, self.c2)
        mag2 = (r3 * r3 + i3 * i3).transpose(1, 2).reshape(QUADROS_JANELA, self.n_fft)[:, : self.n_bins]
        mag = torch.sqrt(mag2).unsqueeze(0)
        spec = torch.log(torch.matmul(mag, self.proj) + 1e-8)
        return spec.transpose(1, 2).unsqueeze(1)


class SwiftF0Torch(nn.Module):
    def __init__(self, inits: dict, proj1024: np.ndarray, proj2048: np.ndarray, proj512: np.ndarray):
        super().__init__()
        self.stft0 = STFTCooleyTukey(1024, 32, 32, inits["v41"], proj1024)
        self.stft1 = STFTCooleyTukey(2048, 64, 32, inits["v161"], proj2048)
        self.stft2 = STFTCooleyTukey(512, 32, 16, inits["v262"], proj512)

        def mc2(w, b, p, d=(1, 1)):
            wi, bi = inits[w], inits[b]
            conv = nn.Conv2d(wi.shape[1], wi.shape[0], wi.shape[2:], padding=p, dilation=d)
            conv.weight.data.copy_(torch.from_numpy(wi))
            conv.bias.data.copy_(torch.from_numpy(bi))
            return conv

        def mc1(w, b, p):
            wi, bi = inits[w], inits[b]
            conv = nn.Conv1d(wi.shape[1], wi.shape[0], wi.shape[2], padding=p)
            conv.weight.data.copy_(torch.from_numpy(wi))
            conv.bias.data.copy_(torch.from_numpy(bi))
            return conv

        self.conv0 = mc2("v353", "v354", (1, 1))
        self.res1_a = mc2("v357", "v358", (3, 1))
        self.res1_b = mc2("v361", "v362", (3, 1))
        self.res2_a = mc2("v366", "v367", (51, 0), (17, 1))
        self.res2_b = mc2("v370", "v371", (51, 0), (17, 1))
        self.res3_a = mc2("v375", "v376", (54, 0), (27, 1))
        self.res3_b = mc2("v379", "v380", (54, 0), (27, 1))
        self.res4_a = mc2("v384", "v385", (40, 0), (40, 1))
        self.res4_b = mc2("v388", "v389", (40, 0), (40, 1))
        self.res5_a = mc2("v393", "v394", (48, 0), (48, 1))
        self.res5_b = mc2("v397", "v398", (48, 0), (48, 1))
        self.res6_a = mc2("v402", "v403", (6, 1), (2, 1))
        self.res6_b = mc2("v406", "v407", (6, 1), (2, 1))
        self.conv_head1 = mc2("v413", "v414", 0)
        self.conv_conf_sub = mc2("v417", "v418", (2, 0))
        self.conv_pitch = mc2("v425", "v426", 0)
        self.conv1d_a = mc1("v430", "v431", 1)
        self.conv1d_b = mc1("v434", "v435", 0)
        self.register_buffer("log_freqs", torch.from_numpy(inits["v455"].astype(np.float32)))
        self.register_buffer("offsets", torch.tensor([0, 1, 2], dtype=torch.long).view(1, 1, 3))

    def forward(self, audio: torch.Tensor):
        spec = torch.cat([self.stft0(audio), self.stft1(audio), self.stft2(audio)], dim=1)
        h = F.relu(self.conv0(spec))
        h = F.relu(h + self.res1_b(F.relu(self.res1_a(h))))
        h = F.relu(h + self.res2_b(F.relu(self.res2_a(h))))
        h = F.relu(h + self.res3_b(F.relu(self.res3_a(h))))
        h = F.relu(h + self.res4_b(F.relu(self.res4_a(h))))
        h = F.relu(h + self.res5_b(F.relu(self.res5_a(h))))
        h = F.relu(h + self.res6_b(F.relu(self.res6_a(h))))
        h = h[:, :, :96, :]
        h = F.relu(self.conv_head1(F.pad(h, (1, 1, 1, 0))))
        logits = self.conv_pitch(h).squeeze(1).transpose(1, 2)

        max_conf = self.conv_conf_sub(h).amax(dim=2)
        mean_spec = spec.mean(dim=(1, 2), keepdim=True).squeeze(1)
        conf_in = torch.cat([max_conf, mean_spec], dim=1)
        confidence = torch.sigmoid(self.conv1d_b(F.relu(self.conv1d_a(conf_in))).squeeze(1))
        hops_peak = audio[:, : QUADROS_JANELA * HOP_AMOSTRAS].view(1, QUADROS_JANELA, HOP_AMOSTRAS).abs().amax(dim=-1)
        confidence = torch.where(hops_peak >= 1e-3, confidence, torch.zeros_like(confidence))

        best = torch.argmax(logits, dim=-1, keepdim=True)
        padded_logits = F.pad(logits, (1, 1), value=-1e9)
        local_logits = torch.gather(padded_logits, dim=-1, index=best + self.offsets)
        probs = F.softmax(local_logits, dim=-1)
        freq_idx = torch.clamp(best - 1 + self.offsets, 0, 94)
        pitch_hz = torch.exp((probs * self.log_freqs[freq_idx]).sum(dim=-1))
        return pitch_hz, confidence


def carregar_modelo_torch():
    onnx_path = os.path.join(os.path.dirname(swift_f0.__file__), "model.onnx")
    modelo_onnx = onnx.load(onnx_path)
    inits = {i.name: numpy_helper.to_array(i).copy() for i in modelo_onnx.graph.initializer}
    for nome in ("v127", "v245", "v346"):
        modelo_onnx.graph.output.append(onnx.helper.make_tensor_value_info(nome, onnx.TensorProto.FLOAT, None))
    sess = ort.InferenceSession(modelo_onnx.SerializeToString(), providers=["CPUExecutionProvider"])
    nomes = [o.name for o in sess.get_outputs()]
    saidas = dict(
        zip(
            nomes,
            sess.run(
                nomes,
                {
                    "audio": np.zeros((1, AMOSTRAS_JANELA), dtype=np.float32),
                    "fmin": np.array(swift_f0.FMIN, dtype=np.float32),
                    "fmax": np.array(swift_f0.FMAX, dtype=np.float32),
                },
            ),
        )
    )
    return SwiftF0Torch(inits, saidas["v127"], saidas["v245"], saidas["v346"]).eval()


def sinais_de_validacao():
    t = np.arange(AMOSTRAS_JANELA, dtype=np.float32) / TAXA_HZ
    rng = np.random.default_rng(7)
    return [
        ("seno_220", (0.5 * np.sin(2.0 * np.pi * 220.0 * t)).astype(np.float32)),
        (
            "vibrato_440_harm",
            (0.4 * np.sin(2.0 * np.pi * (440.0 + 10.0 * np.sin(2.0 * np.pi * 5.0 * t)) * t) + 0.2 * np.sin(2.0 * np.pi * 880.0 * t)).astype(np.float32),
        ),
        (
            "voz_ruido_180",
            (0.4 * np.sin(2.0 * np.pi * 180.0 * t) + 0.2 * np.sin(2.0 * np.pi * 360.0 * t) + 0.01 * rng.standard_normal(AMOSTRAS_JANELA)).astype(np.float32),
        ),
        ("silencio", np.zeros(AMOSTRAS_JANELA, dtype=np.float32)),
    ]


def validar_e_benchmark(compilado_path: str):
    det = swift_f0.SwiftF0()
    casos = [(nome, audio, det.detect(audio, TAXA_HZ)) for nome, audio in sinais_de_validacao()]

    print("\n=== Validação CoreML vs swift_f0.SwiftF0() e benchmark ===")
    unidades = [
        ("CPU_ONLY", ct.ComputeUnit.CPU_ONLY),
        ("CPU_AND_NE", ct.ComputeUnit.CPU_AND_NE),
        ("ALL", ct.ComputeUnit.ALL),
    ]
    for rotulo, unidade in unidades:
        modelo = ct.models.CompiledMLModel(compilado_path, compute_units=unidade)
        # warmup
        _ = modelo.predict({"audio": casos[0][1][None, :]})
        t0 = time.perf_counter()
        iters = 30
        for _ in range(iters):
            _ = modelo.predict({"audio": casos[0][1][None, :]})
        ms = (time.perf_counter() - t0) * 1000.0 / iters

        pior_mediana_cents = 0.0
        pior_conf_diff = 0.0
        for nome, audio, ref in casos:
            out = modelo.predict({"audio": audio[None, :]})
            p_cm = np.asarray(out["pitch_hz"][0], dtype=np.float64)
            c_cm = np.asarray(out["confidence"][0], dtype=np.float64)
            diff_c = float(np.max(np.abs(c_cm - ref.confidence)))
            pior_conf_diff = max(pior_conf_diff, diff_c)
            voiced = ref.confidence >= 0.5
            if voiced.any():
                cents = np.abs(1200.0 * np.log2(np.maximum(p_cm[voiced], 1e-6) / np.maximum(ref.pitch_hz[voiced], 1e-6)))
                med = float(np.median(cents))
                pior_mediana_cents = max(pior_mediana_cents, med)
                print(f"  [{rotulo}] {nome}: mediana={med:.4f} cents, max={np.max(cents):.4f} cents, max_conf_diff={diff_c:.5f}")
            else:
                assert np.all(c_cm < 0.05), f"{nome} em {rotulo} deu voz em silêncio: max={c_cm.max()}"
                print(f"  [{rotulo}] {nome}: sem voz (max_conf={c_cm.max():.5f}, diff={diff_c:.5f})")

        print(f"  [{rotulo}] latência={ms:.3f} ms/janela | pior mediana={pior_mediana_cents:.4f} cents | pior conf diff={pior_conf_diff:.5f}")
        assert pior_mediana_cents <= 5.0, f"{rotulo}: mediana {pior_mediana_cents} > 5 cents"
        assert pior_conf_diff <= 0.02, f"{rotulo}: conf diff {pior_conf_diff} > 0.02"


def gerar_referencia_real():
    if not os.path.exists(VOCAL_REAL_PADRAO):
        print(f"Aviso: vocal real não encontrado em {VOCAL_REAL_PADRAO}; pulando --referencia.")
        return
    try:
        import soundfile as sf
    except ImportError:
        import wave
        with wave.open(VOCAL_REAL_PADRAO, "rb") as w:
            sr = w.getframerate()
            canais = w.getnchannels()
            sw = w.getsampwidth()
            raw = w.readframes(w.getnframes())
            dtype = np.int16 if sw == 2 else np.int32
            arr = np.frombuffer(raw, dtype=dtype).astype(np.float32) / float(1 << (8 * sw - 1))
            if canais > 1:
                arr = arr.reshape(-1, canais)
    else:
        arr, sr = sf.read(VOCAL_REAL_PADRAO, dtype="float32", always_2d=True)

    mono = arr.mean(axis=1) if arr.ndim == 2 else arr
    if sr != TAXA_HZ:
        from scipy.signal import resample_poly
        from math import gcd
        g = gcd(int(sr), TAXA_HZ)
        mono = resample_poly(mono, TAXA_HZ // g, int(sr) // g).astype(np.float32)

    res = swift_f0.SwiftF0().detect(mono, TAXA_HZ)
    os.makedirs(os.path.dirname(REF_JSON_PADRAO), exist_ok=True)
    with open(REF_JSON_PADRAO, "w", encoding="utf-8") as f:
        json.dump(
            {
                "modelo": IDENTIFICADOR,
                "taxa_hz": TAXA_HZ,
                "hop_amostras": HOP_AMOSTRAS,
                "f0_hz": [round(float(x), 4) for x in res.pitch_hz],
                "confianca": [round(float(x), 5) for x in res.confidence],
            },
            f,
        )
    print(f"Referência real gravada em {REF_JSON_PADRAO} ({len(res.pitch_hz)} quadros)")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--saida", default=os.path.join(os.path.dirname(__file__), "saida"))
    parser.add_argument("--referencia", action="store_true")
    args = parser.parse_args()

    os.makedirs(args.saida, exist_ok=True)
    modelo_torch = carregar_modelo_torch()
    exemplo = torch.zeros(1, AMOSTRAS_JANELA, dtype=torch.float32)
    with torch.no_grad():
        traced = torch.jit.trace(modelo_torch, exemplo)

    mlmodel = ct.convert(
        traced,
        convert_to="mlprogram",
        inputs=[ct.TensorType(name="audio", shape=(1, AMOSTRAS_JANELA), dtype=np.float32)],
        outputs=[
            ct.TensorType(name="pitch_hz", dtype=np.float32),
            ct.TensorType(name="confidence", dtype=np.float32),
        ],
        minimum_deployment_target=ct.target.macOS13,
        compute_precision=ct.precision.FLOAT32,
    )
    mlmodel.short_description = "SwiftF0 pitch e confiança em CoreML FP32 (Cooley-Tukey STFT + ResCNN, licença MIT)"

    pacote = os.path.join(args.saida, IDENTIFICADOR + ".mlpackage")
    compilado = os.path.join(args.saida, IDENTIFICADOR + ".mlmodelc")
    zip_path = os.path.join(args.saida, IDENTIFICADOR + ".mlmodelc.zip")
    for p in (pacote, compilado):
        shutil.rmtree(p, ignore_errors=True)
    if os.path.exists(zip_path):
        os.remove(zip_path)

    mlmodel.save(pacote)
    subprocess.run(["xcrun", "coremlcompiler", "compile", pacote, args.saida], check=True, capture_output=True)
    shutil.rmtree(pacote, ignore_errors=True)
    subprocess.run(["ditto", "-c", "-k", "--keepParent", compilado, zip_path], check=True)

    validar_e_benchmark(compilado)

    with open(zip_path, "rb") as f:
        dados = f.read()
    sha256 = hashlib.sha256(dados).hexdigest()
    print(f"\nArtefato: {zip_path}")
    print(f"Tamanho:  {len(dados)} bytes")
    print(f"SHA-256:  {sha256}")

    if args.referencia:
        gerar_referencia_real()


if __name__ == "__main__":
    main()
