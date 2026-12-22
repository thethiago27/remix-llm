#!/usr/bin/env python3
"""Mel-Band RoFormer Vocals v2: o mesmo modelo do v1, com o grafo reescrito para rodar na GPU.

O v1 só roda na CPU: o STFT e o iSTFT dele são convoluções de 2.050 canais com núcleo de 2.048 amostras, e o CoreML fica sem memória ao
levá-las para a GPU. Aqui a matemática é a mesma e o grafo é outro:

- STFT: como o salto é um quarto da janela, cada quadro são 4 pedaços vizinhos do áudio; os quadros saem por fatias e a base entra como um
  produto de matrizes. O iSTFT é o caminho inverso, com a soma de 4 cópias deslocadas.
- Atenção: q, k e v separados e o RoPE com os pares lado a lado (a permutação vai para o peso), sem tensores de 5 dimensões.
- Precisão mista: só os transformers e os estimadores de máscara são FP16, com uma RMSNorm que não estoura nele. O STFT, as normas da divisão
  em bandas (valores espectrais muito pequenos) e a aplicação da máscara ficam em FP32.

Os pesos saem do `.mlmodelc` do v1 (o instalado pelo app, por padrão), então o checkpoint original não é necessário. Uso:

    python converter_roformer_v2.py --trecho trecho.npy     # float32 [1, 2, 131584] a 44,1 kHz; sem ele, um sinal sintético
"""
import argparse
import math
import re
import shutil
import struct
import subprocess
import sys
import time
from pathlib import Path

import numpy as np
import torch
import torch.nn as nn
import torch.nn.functional as F

import converter_roformer as v1

IDENTIFICADOR = "melband-roformer-vocals-gpu-v2"
V1_INSTALADO = Path.home() / "Library/Application Support/RemixStudio/Modelos/melband-roformer-vocals-fp16-v1.mlmodelc"
AMOSTRAS, JANELA, SALTO = v1.COMPRIMENTO_BLOCO, 2048, 512
QUADROS = AMOSTRAS // SALTO + 1
BINS = JANELA // 2 + 1
BANDAS, DIM, CABECAS, DIM_CABECA = 60, 192, 8, 64
SDR_MINIMO_DO_GRAFO = 100.0   # o grafo novo em FP32 contra o v1, no PyTorch
SDR_MINIMO_DO_COREML = 40.0   # a precisão mista no CoreML contra o v1, no trecho


# --- os pesos do v1 compilado ---------------------------------------------------------------------------------------------------------------

def ler_pesos(modelo: Path) -> dict[str, np.ndarray]:
    """As constantes do `model.mil`: as grandes ficam no `weight.bin`, as pequenas no próprio texto, em hexadecimal."""
    texto = (modelo / "model.mil").read_text()
    blob = (modelo / "weights/weight.bin").read_bytes()
    tipos = {"fp32": np.float32, "fp16": np.float16, "int32": np.int32}
    pesos = {}
    for m in re.finditer(r"^\s*tensor<\w+, \[([\d, ]*)\]> (\w+) = (?:const|constexpr_cast)\((.*)$", texto, re.M):
        forma, nome, resto = [int(v) for v in m[1].split(",") if v.strip()], m[2], m[3]
        no_blob = re.search(r'tensor<(\w+), \[[\d, ]*\]>\(BLOBFILE\(path = string\("[^"]*"\), offset = uint64\((\d+)\)\)\)', resto)
        if no_blob:
            inicio = int(no_blob[2])
            marca, _, tamanho, dados = struct.unpack("<IIQQ", blob[inicio : inicio + 24])
            if marca != 0xDEADBEEF:
                sys.exit(f"cabeçalho inesperado no weight.bin para {nome}")
            tipo = tipos[no_blob[1]]
            valores = np.frombuffer(blob, tipo, tamanho // np.dtype(tipo).itemsize, dados)
        else:
            no_texto = re.search(r"val = tensor<fp32, \[[\d, ]*\]>\(\[([^\]]*)\]\)", resto)
            if not no_texto:
                continue
            valores = np.array([float.fromhex(x.strip()) for x in no_texto[1].split(",")], np.float32)
        pesos[nome.removesuffix("_fp16")] = valores.reshape(forma)
    return pesos


def carregar_v1(modelo: Path) -> nn.Module:
    """O módulo PyTorch do v1 com os pesos do `.mlmodelc`. Recusa se faltar algum."""
    rede, pesos = v1.MelBandRoformerCoreML(usar_stft_real=True), ler_pesos(modelo)
    estado, faltam = rede.state_dict(), []
    for chave in estado:
        nome = chave.replace(".", "_")
        if nome in pesos and tuple(pesos[nome].shape) == tuple(estado[chave].shape):
            estado[chave] = torch.from_numpy(np.array(pesos[nome], np.float32))
        elif not chave.endswith("rotary_embed.freqs"):  # as tabelas prontas do RoPE entram abaixo
            faltam.append(chave)
    # as constantes que o próprio módulo calcula (base do STFT, janela, índices das bandas) podem ter sido dobradas na conversão do v1
    parametros = dict(rede.named_parameters())
    if any(chave in parametros for chave in faltam):
        sys.exit(f"pesos ausentes no v1: {[c for c in faltam if c in parametros]}")
    rede.load_state_dict(estado)
    for bloco in rede.layers:
        for j, transformer in enumerate(bloco):
            rope = transformer.layers[0][0].rotary_embed
            rope.cos_tab.copy_(torch.from_numpy(np.array(pesos[f"layers_0_{j}_layers_0_0_rotary_embed_cos_tab"])))
            rope.sin_tab.copy_(torch.from_numpy(np.array(pesos[f"layers_0_{j}_layers_0_0_rotary_embed_sin_tab"])))
    return rede.eval()


# --- o grafo novo ----------------------------------------------------------------------------------------------------------------------------

class Norma(nn.Module):
    """A RMSNorm do v1. Com `fp16`, divide pelo maior valor antes de somar os quadrados, que senão passam do alcance do FP16."""

    def __init__(self, origem, fp16):
        super().__init__()
        self.fp16 = fp16
        self.ganho = nn.Parameter((origem.gamma * (1 if fp16 else origem.scale)).detach().clone())

    def forward(self, x):
        if self.fp16:
            y = x / x.abs().amax(-1, keepdim=True).clamp_min(1e-4)
            return y * torch.rsqrt((y * y).mean(-1, keepdim=True) + 1e-6) * self.ganho
        return x / torch.sqrt((x * x).sum(-1, keepdim=True)).clamp_min(1e-12) * self.ganho


class Atencao(nn.Module):
    def __init__(self, origem, fp16):
        super().__init__()
        self.norma = Norma(origem.norm, fp16)
        self.portas, self.saida = origem.to_gates, origem.to_out[0]
        self.register_buffer("cos", origem.rotary_embed.cos_tab[..., 0::2].clone())
        self.register_buffer("sen", origem.rotary_embed.sin_tab[..., 0::2].clone())
        # o RoPE gira pares (0,1), (2,3)...; com q e k permutados no peso, as duas metades do vetor são os dois lados dos pares
        pesos = origem.to_qkv.weight.detach().reshape(3, CABECAS, DIM_CABECA, -1)
        pares = torch.cat([torch.arange(0, DIM_CABECA, 2), torch.arange(1, DIM_CABECA, 2)])
        self.q, self.k, self.v = (self._linear(p) for p in (pesos[0][:, pares], pesos[1][:, pares], pesos[2]))

    @staticmethod
    def _linear(peso):
        linear = nn.Linear(DIM, CABECAS * DIM_CABECA, bias=False)
        linear.weight = nn.Parameter(peso.reshape(CABECAS * DIM_CABECA, -1).clone())
        return linear

    def girar(self, x):
        a, b = x[..., : DIM_CABECA // 2], x[..., DIM_CABECA // 2 :]
        return torch.cat([a * self.cos - b * self.sen, b * self.cos + a * self.sen], -1)

    def forward(self, x):
        lote, n, _ = x.shape
        x = self.norma(x)
        q, k, v = (f(x).reshape(lote, n, CABECAS, DIM_CABECA).transpose(1, 2) for f in (self.q, self.k, self.v))
        y = F.scaled_dot_product_attention(self.girar(q), self.girar(k), v)
        y = y * torch.sigmoid(self.portas(x)).transpose(1, 2).unsqueeze(-1)
        return self.saida(y.transpose(1, 2).reshape(lote, n, CABECAS * DIM_CABECA))


class Transformer(nn.Module):
    def __init__(self, origem, fp16):
        super().__init__()
        atencao, denso = origem.layers[0]
        self.atencao = Atencao(atencao, fp16)
        self.norma_do_denso, self.entra, self.sai = Norma(denso.net[0], fp16), denso.net[1], denso.net[4]
        self.norma = Norma(origem.norm, fp16)

    def forward(self, x):
        x = self.atencao(x) + x
        x = self.sai(F.gelu(self.entra(self.norma_do_denso(x)))) + x
        return self.norma(x)


class RoformerParaGPU(nn.Module):
    """`mix` [1, 2, AMOSTRAS] -> `vocals` [1, 2, AMOSTRAS], como o v1."""

    def __init__(self, origem, fp16):
        super().__init__()
        self.register_buffer("base", origem.base_stft[:, 0, :].T.clone())  # [2048, 2050]
        self.register_buffer("inversa", (origem.base_stft[:, 0, :] * origem.escala_istft[0]).clone())
        envelope = F.conv_transpose1d(torch.ones(1, 1, QUADROS), origem.janela2, stride=SALTO)[0, 0, JANELA // 2 : JANELA // 2 + AMOSTRAS]
        self.register_buffer("inverso_do_envelope", (1 / envelope)[None].clone())
        self.register_buffer("mascara_dc", origem.mascara_dc.transpose(1, 2).clone())
        self.register_buffer("matriz_media", origem.matriz_media.clone())
        self.indices, self.dims = origem.freq_indices_stereo, origem.band_split.dim_inputs
        self.normas_das_bandas = nn.ModuleList([Norma(f[0], False) for f in origem.band_split.to_features])
        self.bandas = nn.ModuleList([f[1] for f in origem.band_split.to_features])
        self.camadas = nn.ModuleList([nn.ModuleList([Transformer(t, fp16), Transformer(f, fp16)]) for t, f in origem.layers])
        self.mascaras = origem.mask_estimators[0].to_freqs

    def stft(self, audio):  # [2, AMOSTRAS] -> [2, QUADROS, 2050]
        x = F.pad(audio.unsqueeze(1), (JANELA // 2, JANELA // 2), mode="reflect").reshape(2, (AMOSTRAS + JANELA) // SALTO, SALTO)
        return torch.cat([x[:, i : i + QUADROS] for i in range(4)], -1) @ self.base

    def istft(self, espectro):  # [2, QUADROS, 2050] -> [2, AMOSTRAS]
        y = (espectro @ self.inversa).reshape(2, QUADROS, 4, SALTO)
        y = sum(F.pad(y[:, :, i], (0, 0, i, 3 - i)) for i in range(4)).reshape(2, AMOSTRAS + JANELA)
        return y[:, JANELA // 2 : JANELA // 2 + AMOSTRAS] * self.inverso_do_envelope

    def forward(self, mix):
        espectro = self.stft(mix[0])
        re_, im = espectro[..., :BINS], espectro[..., BINS:]
        x = torch.stack([re_, im], -1).permute(1, 2, 0, 3).reshape(QUADROS, 2 * BINS, 2)
        x = torch.index_select(x, 1, self.indices).reshape(QUADROS, -1)
        partes = zip(x.split(self.dims, -1), self.normas_das_bandas, self.bandas)
        x = torch.stack([linear(norma(parte)) for parte, norma, linear in partes], 0)  # [BANDAS, QUADROS, DIM]
        for no_tempo, nas_bandas in self.camadas:
            x = nas_bandas(no_tempo(x).transpose(0, 1)).transpose(0, 1)
        m = torch.cat([f(parte) for parte, f in zip(x.unbind(0), self.mascaras)], -1).reshape(QUADROS, -1, 4).transpose(1, 2)
        m = (m @ self.matriz_media).reshape(QUADROS, 2, 2, BINS).permute(1, 2, 0, 3)
        mr, mi = m[:, 0], m[:, 1]
        return self.istft(torch.cat([(re_ * mr - im * mi) * self.mascara_dc, (re_ * mi + im * mr) * self.mascara_dc], -1)).unsqueeze(0)


def so_o_miolo_em_fp16():
    """O seletor do coremltools: FP16 entre as bandas empilhadas [60, T, 192] e o produto com a `matriz_media`, fora ele."""
    escolhidas = {}

    def seletor(op):
        bloco = op.enclosing_block
        while bloco.outer_op is not None:
            bloco = bloco.outer_op.enclosing_block
        if id(bloco) not in escolhidas:
            ops = list(bloco.operations)
            forma = lambda o: tuple(o.outputs[0].shape or ())
            inicio = next(i for i, o in enumerate(ops) if o.op_type == "stack" and forma(o) == (BANDAS, QUADROS, DIM))
            fim = next(i for i, o in enumerate(ops) if i > inicio and o.op_type in ("matmul", "linear")
                       and forma(o)[:1] == (QUADROS,) and forma(o)[-1:] == (BINS,))
            escolhidas[id(bloco)] = {id(o) for o in ops[inicio + 1 : fim]}
        return op.op_type != "const" and id(op) in escolhidas[id(bloco)]

    return seletor


# --- a conversão -----------------------------------------------------------------------------------------------------------------------------

def sdr(referencia, estimativa):
    r, e = np.asarray(referencia, np.float64), np.asarray(estimativa, np.float64)
    return 10 * math.log10((r**2).sum() / max(((r - e) ** 2).sum(), 1e-30))


def sinal_sintetico():
    t = np.arange(AMOSTRAS) / 44100
    voz = 0.3 * np.sin(2 * np.pi * (220 * t + 3 * np.sin(2 * np.pi * 5 * t) / 5)) + 0.1 * np.sin(2 * np.pi * 660 * t)
    ruido = np.random.default_rng(0).normal(0, 0.05, (2, AMOSTRAS))
    return (np.stack([voz, voz * 0.8]) + ruido)[None].astype(np.float32)


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--v1", type=Path, default=V1_INSTALADO)
    p.add_argument("--saida", type=Path, default=Path(__file__).parent / "saida")
    p.add_argument("--trecho", type=Path)
    args = p.parse_args()

    import coremltools as ct

    torch.set_grad_enabled(False)
    args.saida.mkdir(parents=True, exist_ok=True)
    trecho = np.load(args.trecho) if args.trecho else sinal_sintetico()
    entrada = torch.from_numpy(trecho)
    esperado = carregar_v1(args.v1)(entrada).numpy()
    do_grafo = sdr(esperado, RoformerParaGPU(carregar_v1(args.v1), fp16=False).eval()(entrada).numpy())
    print(f"1. grafo novo em FP32 contra o v1, no PyTorch: {do_grafo:.1f} dB", flush=True)
    if do_grafo < SDR_MINIMO_DO_GRAFO:
        sys.exit("o grafo novo não é o mesmo modelo")

    rede = RoformerParaGPU(carregar_v1(args.v1), fp16=True).eval()
    convertido = ct.convert(
        torch.jit.trace(rede, entrada, check_trace=False),
        inputs=[ct.TensorType(name="mix", shape=(1, 2, AMOSTRAS), dtype=np.float32)],
        outputs=[ct.TensorType(name="vocals", dtype=np.float32)],
        convert_to="mlprogram",
        compute_precision=ct.transform.FP16ComputePrecision(op_selector=so_o_miolo_em_fp16()),
        minimum_deployment_target=ct.target.macOS15,
        skip_model_load=True,
    )
    convertido.short_description = "Mel-Band RoFormer Vocals (MIT) em CoreML para a GPU: mix [1,2,131584] -> vocals [1,2,131584]"
    pacote = args.saida / f"{IDENTIFICADOR}.mlpackage"
    compilado = args.saida / f"{IDENTIFICADOR}.mlmodelc"
    for antigo in (pacote, compilado):
        shutil.rmtree(antigo, ignore_errors=True)
    convertido.save(str(pacote))
    subprocess.run(["xcrun", "coremlcompiler", "compile", str(pacote), str(args.saida)], check=True, capture_output=True)

    for nome, unidades in (("GPU", ct.ComputeUnit.CPU_AND_GPU), ("CPU", ct.ComputeUnit.CPU_ONLY)):
        modelo = ct.models.CompiledMLModel(str(compilado), compute_units=unidades)
        modelo.predict({"mix": trecho})
        comeco = time.perf_counter()
        saida = modelo.predict({"mix": trecho})["vocals"]
        tempo, fidelidade = time.perf_counter() - comeco, sdr(esperado, saida)
        print(f"2. CoreML na {nome}: {tempo:.2f} s por bloco, {fidelidade:.1f} dB contra o v1", flush=True)
        if nome == "GPU" and not fidelidade >= SDR_MINIMO_DO_COREML:
            sys.exit("a precisão mista ficou abaixo do limite")
        del modelo

    zip_ = args.saida / f"{IDENTIFICADOR}.mlmodelc.zip"
    zip_.unlink(missing_ok=True)
    subprocess.run(["/usr/bin/ditto", "-c", "-k", "--keepParent", str(compilado), str(zip_)], check=True)
    shutil.rmtree(pacote)
    print(f"\nArtefato: {zip_}\nTamanho:  {zip_.stat().st_size} bytes\nSHA-256:  {v1.sha256(zip_)}")


if __name__ == "__main__":
    main()
