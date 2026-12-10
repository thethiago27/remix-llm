"""Converte o HTDemucs de 4 stems (checkpoint 955717e8, o mesmo de onde saiu o ggml do htdemucs-cpp) para o CoreML, na interface do
`ModeloDeSeparacaoCoreML` do Swift: `mix` Float32 [1, 2, L] -> `stems` [1, 4, 2, L] (drums, bass, other, vocals), com L o trecho de treino do
modelo (7,8 s = 343.980 amostras a 44,1 kHz).

O CoreML não converte números complexos, e o HTDemucs passa o espectrograma complexo do STFT ao iSTFT. Aqui os quatro métodos que tocam nele
(`_spec`, `_magnitude`, `_mask` e `_ispec`) são trocados por versões reais: a parte real e a imaginária andam numa dimensão própria, o STFT é
uma conv1d com a base de Fourier janelada (Hann) e o iSTFT é a conv_transpose1d com a mesma base, dividida pela soma das janelas ao quadrado,
como no torch.istft. O resto do modelo roda o código do demucs sem mudança. O lote é sempre 1, para nenhum tensor passar do posto 5.

Cada etapa tem de passar antes da próxima, sempre na CPU (a unidade do app: na GPU, o FP32 levou 118 s por trecho, e a Neural Engine ficou
entre 3,7 e 8 s):
  1. o modelo trocado reproduz o original no PyTorch (num trecho da música);
  2. o CoreML em FP32 reproduz o PyTorch na música inteira, separada do jeito do app (abaixo), pelo SDR de cada stem;
  3. com --precisao fp16, o CoreML em FP16 fica perto do PyTorch na música inteira. O SDR de um trecho só sai como informação: o erro do FP16
     não é uniforme (no Guess, o other dá 19 dB no trecho dos 60 s e 33 dB na música inteira).
No fim grava <saida>/htdemucs-4s-<precisao>-v1.mlmodelc.zip e imprime o descritor do `ModelosOpcionais.separacaoCoreML`. O publicado é o
FP16: na música inteira, ele fica a 33 dB ou mais do PyTorch em todos os stems, bem abaixo da diferença entre dois separadores (16 dB no
other).

A música inteira é separada pelo PyTorch (o modelo original, em FP32) do mesmo jeito que o `SeparacaoEmBlocos.separar` do Swift: a
normalização da música inteira, os blocos com avanço de três quartos, a sobreposição com seno² e cosseno² e o último bloco completado com
zeros. Com --referencia <pasta>, esses stems ficam gravados lá: são a referência do `ModelosReaisTests/separacao`, e ficam em `.stems/`, fora
do git.

    tools/treino-bnns/.venv/bin/python -I tools/conversao-coreml/converter_htdemucs.py <saida> --musica <arquivo de áudio> \
        [--inicio 60] [--precisao fp16|fp32] [--referencia <pasta>]

A música só serve para a conferência e não sai daqui. Licença MIT (o HTDemucs também é MIT, código e pesos).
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
import torch.nn.functional as F

AQUI = Path(__file__).resolve().parent
ATRASO_DO_MP3 = 529  # MotorNativo.atrasoDoDecodificadorMP3
CHECKPOINT = AQUI / "checkpoints" / "htdemucs" / "955717e8-8726e21a.th"
SHA256_DO_CHECKPOINT = "8726e21a993978c7ba086d3872e7608d7d5bfca646ca4aca459ffda844faa8b4"  # o nome traz o prefixo, que o demucs confere
URL_DO_CHECKPOINT = "https://dl.fbaipublicfiles.com/demucs/hybrid_transformer/955717e8-8726e21a.th"
STEMS = ("drums", "bass", "other", "vocals")

# Os limites das etapas. O SDR é o do stem convertido contra o do PyTorch em FP32, no mesmo trecho.
MAXIMO_DA_TROCA = 1e-4   # etapa 1: a diferença absoluta entre o modelo trocado e o original
SDR_MINIMO_FP32 = 60.0   # etapa 2, na música inteira (medido no Guess: 94 a 108 dB)
SDR_MINIMO_FP16 = 30.0   # etapa 3, na música inteira (medido no Guess: 34 dB no other, 39 a 46 dB nos outros); o mesmo do ModelosReaisTests


def sha256(caminho):
    h = hashlib.sha256()
    with open(caminho, "rb") as f:
        for bloco in iter(lambda: f.read(1 << 20), b""):
            h.update(bloco)
    return h.hexdigest()


def carregar_htdemucs():
    """O HTDemucs do checkpoint conferido, em modo de avaliação. O checkpoint é um pickle: abre com weights_only=True, liberando só as classes
    que ele declara (nenhuma executa código ao carregar)."""
    if sha256(CHECKPOINT) != SHA256_DO_CHECKPOINT:
        sys.exit(f"{CHECKPOINT.name}: o SHA-256 não é o publicado ({SHA256_DO_CHECKPOINT[:8]}…). Baixe de novo de {URL_DO_CHECKPOINT}.")
    import fractions

    from demucs.htdemucs import HTDemucs
    from demucs.states import load_model

    # O pickle nomeia o escalar do numpy pelo caminho antigo (numpy.core), que no numpy 2 mora em numpy._core.
    liberadas = [HTDemucs, fractions.Fraction, np.dtype, (np._core.multiarray.scalar, "numpy.core.multiarray.scalar"),
                 type(np.dtype(np.float64)), type(np.dtype(np.float32)), type(np.dtype(np.int64))]
    pedidas = set(torch.serialization.get_unsafe_globals_in_checkpoint(str(CHECKPOINT)))
    conhecidas = {"numpy.dtype", "demucs.htdemucs.HTDemucs", "fractions.Fraction", "numpy.core.multiarray.scalar"}
    if not pedidas <= conhecidas:
        sys.exit(f"o checkpoint pede classes não conferidas: {sorted(pedidas - conhecidas)}")
    with torch.serialization.safe_globals(liberadas):
        pacote = torch.load(str(CHECKPOINT), map_location="cpu", weights_only=True)
    modelo = load_model(pacote)
    if not isinstance(modelo, HTDemucs) or not modelo.cac or list(modelo.sources) != list(STEMS):
        sys.exit("o checkpoint não é o HTDemucs de 4 stems com cac")
    return modelo.eval()


class BaseDeFourier(torch.nn.Module):
    """A base do STFT de `nfft` pontos sem o bin de Nyquist (o HTDemucs o descarta): `nfft` saídas, a parte real dos `nfft/2` bins e depois a
    imaginária, já com a janela de Hann e o 1/sqrt(nfft) do `normalized=True`. A mesma base serve ao iSTFT (conv_transpose1d)."""

    def __init__(self, nfft):
        super().__init__()
        n = torch.arange(nfft, dtype=torch.float64)
        f = torch.arange(nfft // 2, dtype=torch.float64)
        janela = torch.hann_window(nfft, periodic=True, dtype=torch.float64)
        angulo = 2 * math.pi * f[:, None] * n[None, :] / nfft
        base = torch.cat([janela * torch.cos(angulo), -janela * torch.sin(angulo)]) / math.sqrt(nfft)
        self.register_buffer("base", base.float()[:, None, :])
        # Na volta, cada bin conta duas vezes (o espectro de um lado só), menos o DC; a parte imaginária do DC não entra (a base dele é zero).
        dobro = torch.full((nfft // 2,), 2.0)
        dobro[0] = 1.0
        self.register_buffer("dobro", torch.cat([dobro, dobro])[None, :, None])
        self.register_buffer("janela2", (janela ** 2).float()[None, None, :])


def _spec_real(self, x):
    """O `_spec` do HTDemucs com o espectro real: (canais, 2, bins, quadros), a parte real e a imaginária na segunda dimensão."""
    hl, nfft = self.hop_length, self.nfft
    le = int(math.ceil(x.shape[-1] / hl))
    pad = hl // 2 * 3
    x = F.pad(x, (pad, pad + le * hl - x.shape[-1]), mode="reflect")
    x = F.pad(x, (nfft // 2, nfft // 2), mode="reflect")  # o center=True do torch.stft
    canais = x.shape[1]
    z = F.conv1d(x.reshape(canais, 1, -1), self.base_de_fourier.base, stride=hl)
    z = z.reshape(canais, 2, nfft // 2, -1)
    return z[..., 2: 2 + le]


def _magnitude_real(self, z):
    """O `_magnitude` com cac: (1, canais × 2, bins, quadros), na ordem do view_as_real (real e imaginária de cada canal)."""
    canais, _, bins, quadros = z.shape
    return z.reshape(1, canais * 2, bins, quadros)


def _mask_real(self, z, m):
    """O `_mask` com cac: a saída do ramo de frequência já é o espectro; (stems × canais, 2, bins, quadros)."""
    _, stems, _, bins, quadros = m.shape
    return m.reshape(stems * self.audio_channels, 2, bins, quadros)


def _ispec_real(self, z, length=None, scale=0):
    """O `_ispec` (bin de Nyquist zerado, dois quadros vazios de cada lado) com o iSTFT do torch.istft(normalized=True, center=True) feito
    como conv_transpose1d e a divisão pela soma das janelas ao quadrado."""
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


def trocar_o_espectro(modelo):
    modelo.base_de_fourier = BaseDeFourier(modelo.nfft)
    for nome, funcao in (("_spec", _spec_real), ("_magnitude", _magnitude_real), ("_mask", _mask_real), ("_ispec", _ispec_real)):
        setattr(modelo, nome, types.MethodType(funcao, modelo))
    return modelo


def ler_musica(caminho, taxa=44100):
    """A música em float32 estéreo a 44,1 kHz (2, n), pelo afconvert do macOS (o mesmo decodificador do app, em float32) numa pasta temporária."""
    import soundfile

    with tempfile.TemporaryDirectory() as pasta:
        wav = Path(pasta) / "musica.wav"
        subprocess.run(["/usr/bin/afconvert", "-f", "WAVE", "-d", f"LEF32@{taxa}", "-c", "2", str(caminho), str(wav)], check=True)
        dados, lida = soundfile.read(str(wav), dtype="float32", always_2d=True)
        assert dados.shape[1] == 2 and lida == taxa
    musica = dados.T
    if Path(caminho).suffix.lower() == ".mp3":
        # o alinhamento do app (MotorNativo.decodificar): 529 amostras de silêncio no começo e as 529 últimas fora
        musica = np.concatenate([np.zeros((2, ATRASO_DO_MP3), np.float32), musica[:, :-ATRASO_DO_MP3]], axis=1)
    return musica.copy()


def trecho_normalizado(musica, inicio_s, comprimento, taxa=44100):
    """O trecho de `comprimento` amostras a partir de `inicio_s`, normalizado pela média e pelo desvio do mix mono da música inteira, como o
    demucs e o htdemucs-cpp fazem antes de separar."""
    referencia = musica.mean(axis=0)
    media, desvio = float(referencia.mean()), float(referencia.std(ddof=1))
    a = int(inicio_s * taxa)
    trecho = musica[:, a: a + comprimento]
    if trecho.shape[1] != comprimento:
        sys.exit(f"a música não tem {comprimento} amostras a partir de {inicio_s} s")
    return ((trecho - media) / desvio)[None].astype(np.float32)


def separar_como_o_app(separar_bloco, musica, comprimento):
    """Os stems (4, 2, n) da música inteira, na conta do `SeparacaoEmBlocos.separar` do Swift. `separar_bloco` leva o mix normalizado
    [1, 2, comprimento] aos stems [1, 4, 2, comprimento], em numpy."""
    n = musica.shape[1]
    mono = musica.astype(np.float64).mean(axis=0)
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
        entrada[0, :, :m] = (musica[:, inicio:inicio + m] - media) / desvio
        saida = np.asarray(separar_bloco(entrada), np.float32)[0, :, :, :m] * desvio + media
        peso = np.ones(m, np.float32)
        if w > 0:
            peso[:cruzamento] = sobe
        if w < len(inicios) - 1:
            peso[comprimento - cruzamento:] = desce
        stems[:, :, inicio:inicio + m] += peso * saida
    return stems


def sdr(referencia, estimado):
    referencia, estimado = np.asarray(referencia, np.float64), np.asarray(estimado, np.float64)
    erro = np.sum((referencia - estimado) ** 2)
    return float("inf") if erro == 0 else 10 * math.log10(np.sum(referencia ** 2) / erro)


def sdr_por_stem(referencia, estimado):
    return {nome: sdr(referencia[0, i], estimado[0, i]) for i, nome in enumerate(STEMS)}


def converter(rastreado, comprimento, precisao):
    import coremltools as ct

    return ct.convert(
        rastreado,
        inputs=[ct.TensorType(name="mix", shape=(1, 2, comprimento), dtype=np.float32)],
        outputs=[ct.TensorType(name="stems", dtype=np.float32)],
        convert_to="mlprogram",
        compute_precision=precisao,
        minimum_deployment_target=ct.target.macOS15,
    )


def compilar(pacote, destino):
    """Compila o .mlpackage para `destino` (<nome>.mlmodelc) com o xcrun coremlcompiler."""
    with tempfile.TemporaryDirectory() as pasta:
        subprocess.run(["xcrun", "coremlcompiler", "compile", str(pacote), pasta], check=True, capture_output=True)
        if destino.exists():
            shutil.rmtree(destino)
        shutil.move(str(Path(pasta) / (Path(pacote).stem + ".mlmodelc")), destino)
    return destino


def prever(pacote, mix, unidades):
    import coremltools as ct

    modelo = ct.models.MLModel(str(pacote), compute_units=unidades)
    modelo.predict({"mix": mix})  # a primeira previsão prepara o modelo nas unidades
    comeco = time.perf_counter()
    saida = modelo.predict({"mix": mix})["stems"]
    return np.asarray(saida, dtype=np.float32), time.perf_counter() - comeco


def formatar(sdrs):
    return ", ".join(f"{nome} {valor:.1f} dB" for nome, valor in sdrs.items())


def main():
    import coremltools as ct

    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("saida", type=Path)
    parser.add_argument("--musica", type=Path, required=True, help="a música da conferência (não sai daqui)")
    parser.add_argument("--inicio", type=float, default=60.0, help="o começo do trecho de conferência, em segundos")
    parser.add_argument("--precisao", choices=("fp16", "fp32"), default="fp16", help="a precisão do modelo publicado")
    parser.add_argument("--referencia", type=Path, help="a pasta onde gravar os stems da música inteira pelo PyTorch (fica fora do git)")
    args = parser.parse_args()
    args.saida.mkdir(parents=True, exist_ok=True)
    torch.set_grad_enabled(False)

    modelo = carregar_htdemucs()
    comprimento = int(modelo.segment * modelo.samplerate)
    print(f"HTDemucs {CHECKPOINT.name}: {sum(p.numel() for p in modelo.parameters()) / 1e6:.1f} M parâmetros, trecho de {comprimento} amostras")
    musica = ler_musica(args.musica)
    comeco = time.perf_counter()
    inteira = separar_como_o_app(lambda entrada: modelo(torch.from_numpy(entrada)).numpy(), musica, comprimento)
    print(f"a música inteira pelo PyTorch: {musica.shape[1]} amostras em {time.perf_counter() - comeco:.0f} s", flush=True)
    if args.referencia:
        import soundfile

        args.referencia.mkdir(parents=True, exist_ok=True)
        for i, nome in enumerate(STEMS):
            soundfile.write(str(args.referencia / f"{nome}.wav"), inteira[i].T, 44100, subtype="FLOAT")
        print(f"referência: os {len(STEMS)} stems em {args.referencia}", flush=True)
    mix = trecho_normalizado(musica, args.inicio, comprimento)

    original = modelo(torch.from_numpy(mix)).numpy()
    trocar_o_espectro(modelo)
    trocado = modelo(torch.from_numpy(mix)).numpy()
    diferenca = float(np.abs(original - trocado).max())
    print(f"1. troca do espectro: maior diferença {diferenca:.3g} (escala dos stems {np.abs(original).max():.3g}); "
          f"SDR {formatar(sdr_por_stem(original, trocado))}")
    if diferenca > MAXIMO_DA_TROCA:
        sys.exit(f"o modelo trocado não reproduz o original ({diferenca:.3g} > {MAXIMO_DA_TROCA})")

    # O atalho do nn.MultiheadAttention (_native_multi_head_attention) não tem conversão no coremltools; sem ele, a atenção sai em operações
    # comuns (matmul e softmax), com o mesmo resultado.
    torch.backends.mha.set_fastpath_enabled(False)
    rastreado = torch.jit.trace(modelo, torch.from_numpy(mix), check_trace=False)
    pacotes = {}
    etapas = [("fp32", ct.precision.FLOAT32, SDR_MINIMO_FP32)]
    if args.precisao == "fp16":
        etapas.append(("fp16", ct.precision.FLOAT16, SDR_MINIMO_FP16))
    for nome, precisao, minimo in etapas:
        pacote = args.saida / f"htdemucs-4s-{nome}.mlpackage"
        if pacote.exists():
            shutil.rmtree(pacote)
        converter(rastreado, comprimento, precisao).save(str(pacote))
        pacotes[nome] = pacote
        saida, segundos = prever(pacote, mix, ct.ComputeUnit.CPU_ONLY)
        ml = ct.models.MLModel(str(pacote), compute_units=ct.ComputeUnit.CPU_ONLY)
        pelo_coreml = separar_como_o_app(lambda entrada: ml.predict({"mix": entrada})["stems"], musica, comprimento)
        sdrs = {n: sdr(inteira[i], pelo_coreml[i]) for i, n in enumerate(STEMS)}
        print(f"{'2' if nome == 'fp32' else '3'}. CoreML {nome} na CPU: {segundos:.2f} s por trecho; SDR na música inteira {formatar(sdrs)} "
              f"(no trecho dos {args.inicio:.0f} s: {formatar(sdr_por_stem(original, saida))})", flush=True)
        if min(sdrs.values()) < minimo:
            sys.exit(f"o CoreML {nome} se afasta do PyTorch na música inteira (SDR {min(sdrs.values()):.1f} dB < {minimo} dB)")

    identificador = f"htdemucs-4s-{args.precisao}-v1"
    compilado = compilar(pacotes[args.precisao], args.saida / f"{identificador}.mlmodelc")
    zip_ = args.saida / f"{identificador}.mlmodelc.zip"
    zip_.unlink(missing_ok=True)
    subprocess.run(["/usr/bin/ditto", "-c", "-k", "--keepParent", str(compilado), str(zip_)], check=True)
    print(f"{zip_.name}: {zip_.stat().st_size} bytes, SHA-256 {sha256(zip_)}")
    print(f'descritor: PesoDoModelo(arquivo: "{zip_.name}", tamanho: {zip_.stat().st_size}, sha256: "{sha256(zip_)}", '
          f'base: <onde for publicado>, pastaDoModelo: "{compilado.name}")')


if __name__ == "__main__":
    main()
