"""Modelos CoreML sintéticos para os testes (tarefas 47.8 e 47.9): pequenos, sem pesos treinados, com a mesma interface dos de verdade.

- grade-sintetica: a interface do Beat This! convertido (design, Frente C2): `mel_spec` Float32 [1, 1500, 128] (30 s a 50 quadros por
  segundo) e `beat_logits` e `downbeat_logits` [1, 1500]. O logit de beat é 8 x - 4 na banda 0 do quadro e o de downbeat, na banda 1:
  com 1 na banda, o logit é 4 (probabilidade de 0,98); com 0, -4.

- calor, fita e clube: a interface dos modelos da F-SAT-NEURAL (Frente E3): `audio` [1, 1, 2048] e `drive` [1, 1, 1], e
  `saida` [1, 1, 2048]: tanh(audio (1 + 2 drive)), tanh(audio (1 + 3 drive)) e tanh((0,6 x[i] + 0,4 x[i - 256]) (1 + 6 drive)), para o teste
  do BNNS Graph, o do overlap-save (o clube tem memória) e o todasJuntas() rodarem sem os modelos treinados.

- separacao-fp32 e separacao-fp16: a interface do separador CoreML (Frente E1, provisória até a conversão do HTDemucs): `mix` Float32
  [1, 2, 4096] e `stems` [1, 4, 2, 4096] na ordem drums, bass, other e vocals, em Float32 ou Float16. Sem memória: drums = 0,5 mix,
  bass = -0,25 mix, other = 0,125 mix com os canais trocados e vocals = mix com o canal direito invertido. Cada stem é diferente e a troca dos
  canais pega um erro de layout ou de strides na leitura da saída.

- pitch-sintetico: a interface do SwiftF0 convertido (`F-CHOPS-PITCH-NEURAL`): `audio` Float32 [1, 16000] e saídas `pitch_hz` e `confidence`
  [1, 62] (1 s a 16 kHz, hop 256).

- roformer-fp16: a interface do Mel-Band RoFormer (`RefinadorVocalCoreML`, Frente 3A): `mix` Float32 [1, 2, 4096] e saída `vocals` Float16
  [1, 2, 4096] (0,6 × canal L e 0,6 × canal R com pequeno contraste estéreo para testar strides e FP16).

Uso: tools/treino-bnns/.venv/bin/python -I tools/conversao-coreml/modelos_sinteticos.py <pasta de saída> [todos|grade|saturacao|separacao|pitch|roformer]
Grava <nome>.mlpackage e compila com `xcrun coremlcompiler compile` para <nome>.mlmodelc.
"""
import os
import shutil
import subprocess
import sys

import coremltools as ct
from coremltools.converters.mil import Builder as mb
from coremltools.converters.mil.mil import types

QUADROS = 1500
BANDAS = 128


def grade_sintetica():
    @mb.program(input_specs=[mb.TensorSpec(shape=(1, QUADROS, BANDAS), dtype=types.fp32)], opset_version=ct.target.macOS13)
    def programa(mel_spec):
        def banda(i, nome):
            x = mb.slice_by_index(x=mel_spec, begin=[0, 0, i], end=[1, QUADROS, i + 1])
            x = mb.squeeze(x=x, axes=[2])
            x = mb.mul(x=x, y=8.0)
            return mb.sub(x=x, y=4.0, name=nome)
        return banda(0, "beat_logits"), banda(1, "downbeat_logits")

    return ct.convert(programa, convert_to="mlprogram", compute_precision=ct.precision.FLOAT32,
                      minimum_deployment_target=ct.target.macOS13)


def saturacao_sintetica(inclinacao, eco=0):
    """A interface dos modelos da F-SAT-NEURAL (design, Frente E3): `audio` [1, 1, 2048] e `drive` [1, 1, 1] entram e `saida` [1, 1, 2048]
    sai. Sem eco, sem campo receptivo: saida = tanh(audio (1 + inclinacao drive)). Com `eco` amostras, a entrada vira 0,6 x[i] + 0,4 x[i - eco]
    antes do tanh (zeros antes do começo do bloco): um modelo causal com campo receptivo de eco + 1 amostras, para o teste do overlap-save."""
    @mb.program(input_specs=[mb.TensorSpec(shape=(1, 1, 2048), dtype=types.fp32), mb.TensorSpec(shape=(1, 1, 1), dtype=types.fp32)],
                opset_version=ct.target.macOS13)
    def programa(audio, drive):
        ganho = mb.add(x=mb.mul(x=drive, y=float(inclinacao)), y=1.0)
        entrada = audio
        if eco:
            atrasado = mb.slice_by_size(x=mb.pad(x=audio, pad=[0, 0, 0, 0, eco, 0]), begin=[0, 0, 0], size=[1, 1, 2048])
            entrada = mb.add(x=mb.mul(x=audio, y=0.6), y=mb.mul(x=atrasado, y=0.4))
        return mb.tanh(x=mb.mul(x=entrada, y=ganho), name="saida")

    return ct.convert(programa, convert_to="mlprogram", compute_precision=ct.precision.FLOAT32,
                      minimum_deployment_target=ct.target.macOS13)


def saturacao_stateful_sintetica():
    """A interface v2 stateful da F-SAT-NEURAL: `audio` [1, 1, 2048], `drive` [1, 1, 1], `estado_in_0` [1, 1, 300] e `estado_in_1` [1, 1, 2500]
    -> `saida` [1, 1, 2048], `estado_out_0` [1, 1, 300] e `estado_out_1` [1, 1, 2500].
    O estado 1 tem 2500 > 2048 amostras (atravessa mais de um bloco inteiro), e inclui termo assimétrico que gera DC offset real para validar
    o streaming ping-pong e o DC blocker 5 Hz."""
    @mb.program(
        input_specs=[
            mb.TensorSpec(shape=(1, 1, 2048), dtype=types.fp32),
            mb.TensorSpec(shape=(1, 1, 1), dtype=types.fp32),
            mb.TensorSpec(shape=(1, 1, 300), dtype=types.fp32),
            mb.TensorSpec(shape=(1, 1, 2500), dtype=types.fp32),
        ],
        opset_version=ct.target.macOS13,
    )
    def programa(audio, drive, estado_in_0, estado_in_1):
        cat0 = mb.concat(values=[estado_in_0, audio], axis=2)
        x_lag = mb.slice_by_size(x=cat0, begin=[0, 0, 0], size=[1, 1, 2048])
        z = mb.add(x=mb.mul(x=audio, y=0.7), y=mb.mul(x=x_lag, y=0.3))
        estado_out_0 = mb.slice_by_size(x=cat0, begin=[0, 0, 2048], size=[1, 1, 300], name="estado_out_0")

        cat1 = mb.concat(values=[estado_in_1, z], axis=2)
        z_lag = mb.slice_by_size(x=cat1, begin=[0, 0, 0], size=[1, 1, 2048])
        estado_out_1 = mb.slice_by_size(x=cat1, begin=[0, 0, 2048], size=[1, 1, 2500], name="estado_out_1")

        ganho = mb.add(x=mb.mul(x=drive, y=4.0), y=1.0)
        u = mb.mul(x=mb.add(x=mb.mul(x=z, y=0.75), y=mb.mul(x=z_lag, y=0.25)), y=ganho)
        softsign = mb.real_div(x=u, y=mb.add(x=mb.abs(x=u), y=1.0))
        u2 = mb.mul(x=u, y=u)
        assimetria = mb.mul(x=mb.mul(x=drive, y=0.12), y=mb.real_div(x=u2, y=mb.add(x=u2, y=1.0)))
        saida = mb.add(x=softsign, y=assimetria, name="saida")
        return saida, estado_out_0, estado_out_1

    return ct.convert(programa, convert_to="mlprogram", compute_precision=ct.precision.FLOAT32,
                      minimum_deployment_target=ct.target.macOS13)


BLOCO_DA_SEPARACAO = 4096


def separacao_sintetica(saida_fp16):
    """A interface provisória do separador CoreML (Frente E1): `mix` [1, 2, L] entra, `stems` [1, 4, 2, L] sai (drums, bass, other, vocals)."""
    import numpy as np

    @mb.program(input_specs=[mb.TensorSpec(shape=(1, 2, BLOCO_DA_SEPARACAO), dtype=types.fp32)], opset_version=ct.target.macOS13)
    def programa(mix):
        esquerdo = mb.slice_by_index(x=mix, begin=[0, 0, 0], end=[1, 1, BLOCO_DA_SEPARACAO])
        direito = mb.slice_by_index(x=mix, begin=[0, 1, 0], end=[1, 2, BLOCO_DA_SEPARACAO])
        trocado = mb.concat(values=[direito, esquerdo], axis=1)
        stems = [
            mb.mul(x=mix, y=0.5),
            mb.mul(x=mix, y=-0.25),
            mb.mul(x=trocado, y=0.125),
            mb.mul(x=mix, y=np.array([1.0, -1.0], dtype=np.float32).reshape(1, 2, 1)),
        ]
        juntos = mb.concat(values=[mb.expand_dims(x=s, axes=[1]) for s in stems], axis=1)
        if saida_fp16:
            return mb.cast(x=juntos, dtype="fp16", name="stems")
        return mb.identity(x=juntos, name="stems")

    return ct.convert(programa, convert_to="mlprogram", compute_precision=ct.precision.FLOAT32,
                      minimum_deployment_target=ct.target.macOS13)


def pitch_sintetico():
    """A interface do SwiftF0 (`F-CHOPS-PITCH-NEURAL`, Frente 2): `audio` [1, 16000] entra, `pitch_hz` [1, 62] e `confidence` [1, 62] saem."""
    @mb.program(input_specs=[mb.TensorSpec(shape=(1, 16000), dtype=types.fp32)], opset_version=ct.target.macOS13)
    def programa(audio):
        cortado = mb.slice_by_index(x=audio, begin=[0, 0], end=[1, 15872])
        hops = mb.reshape(x=cortado, shape=[1, 62, 256])
        ativo = mb.reduce_mean(x=mb.abs(x=hops), axes=[2], keep_dims=False)
        confianca = mb.clip(x=mb.mul(x=ativo, y=10.0), alpha=0.0, beta=1.0, name="confidence")
        pitch = mb.add(x=mb.mul(x=ativo, y=100.0), y=220.0, name="pitch_hz")
        return pitch, confianca

    return ct.convert(programa, convert_to="mlprogram", compute_precision=ct.precision.FLOAT32,
                      minimum_deployment_target=ct.target.macOS13)


def roformer_sintetico():
    """A interface do Mel-Band RoFormer (`RefinadorVocalCoreML`, Frente 3A): `mix` [1, 2, 4096] Float32 -> `vocals` [1, 2, 4096] Float16."""
    import numpy as np

    @mb.program(input_specs=[mb.TensorSpec(shape=(1, 2, BLOCO_DA_SEPARACAO), dtype=types.fp32)], opset_version=ct.target.macOS13)
    def programa(mix):
        escala = np.array([0.6, 0.4], dtype=np.float32).reshape(1, 2, 1)
        return mb.cast(x=mb.mul(x=mix, y=escala), dtype="fp16", name="vocals")

    return ct.convert(programa, convert_to="mlprogram", compute_precision=ct.precision.FLOAT32,
                      minimum_deployment_target=ct.target.macOS13)


def salvar(modelo, pasta, nome):
    pacote = os.path.join(pasta, nome + ".mlpackage")
    compilado = os.path.join(pasta, nome + ".mlmodelc")
    for caminho in (pacote, compilado):
        shutil.rmtree(caminho, ignore_errors=True)
    modelo.short_description = "Modelo sintético de teste do RemixStudio (" + nome + "), sem pesos treinados."
    modelo.save(pacote)
    subprocess.run(["xcrun", "coremlcompiler", "compile", pacote, pasta], check=True, capture_output=True)
    shutil.rmtree(pacote)
    print(compilado)


def main():
    pasta = sys.argv[1]
    os.makedirs(pasta, exist_ok=True)
    alvo = sys.argv[2] if len(sys.argv) > 2 else "todos"
    if alvo in ("todos", "grade"):
        salvar(grade_sintetica(), pasta, "grade-sintetica")
    if alvo in ("todos", "saturacao"):
        # os três perfis da F-SAT-NEURAL, com os nomes que o motor procura na pasta dos pesos
        salvar(saturacao_sintetica(2), pasta, "calor")
        salvar(saturacao_sintetica(3), pasta, "fita")
        salvar(saturacao_sintetica(6, eco=256), pasta, "clube")
    if alvo in ("todos", "saturacao_v2"):
        salvar(saturacao_stateful_sintetica(), pasta, "stateful-v2")
    if alvo in ("todos", "separacao"):
        salvar(separacao_sintetica(False), pasta, "separacao-fp32")
        salvar(separacao_sintetica(True), pasta, "separacao-fp16")
    if alvo in ("todos", "pitch"):
        salvar(pitch_sintetico(), pasta, "pitch-sintetico")
    if alvo in ("todos", "roformer"):
        salvar(roformer_sintetico(), pasta, "roformer-fp16")


if __name__ == "__main__":
    main()
