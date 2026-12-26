"""Converte o Beat This! (checkpoint small0, do CPJKU; ou o final0, com --variante) para o CoreML, no contrato do `ModeloDeGradeCoreML` do Swift: `mel_spec`
Float32 [1, 1500, 128] (30 s de log-mel) -> `beat_logits` e `downbeat_logits` [1, 1500].

O modelo publicado é o FP32 (8 MB): em FP16 os logits se afastam até 0,8, alguns quadros mudam de lado no limiar e uma janela perde um
downbeat, e o modelo é pequeno o bastante para não precisar da economia. A conferência:
  1. o CoreML em FP32 reproduz os logits do PyTorch nas janelas de uma música de verdade, nas unidades .all e .cpuOnly (obrigatório);
  2. o CoreML em FP16, só medido, para registro.
Com --referencia, grava também os beats e downbeats da música inteira pelo pipeline do próprio beat_this (Audio2Beats, sem DBN), para o
teste do Swift comparar com o caminho dele (log-mel do Swift, janelas, CoreML e picos). No fim grava
<saida>/beat-this-small-fp32-v1.mlmodelc.zip e imprime o descritor do `ModelosOpcionais.gradeNeural`.

    tools/treino-bnns/.venv/bin/python -I tools/conversao-coreml/converter_beat_this.py <saida> --musica <arquivo> [--referencia <json>]
        [--variante small0|final0] [--checkpoint <ckpt>] [--manifesto <json>]

O final0 é só para comparar: pede um manifesto local com a identidade do arquivo e grava em <saida>/final0. O script nunca baixa pesos.

A música e a referência ficam fora do git (.stems/). Licença MIT (o Beat This! também é MIT, código e pesos).
"""

import argparse
import hashlib
import json
import shutil
import subprocess
import sys
import tempfile
import time
from dataclasses import dataclass
from pathlib import Path

import numpy as np
import torch

AQUI = Path(__file__).resolve().parent
ATRASO_DO_MP3 = 529  # MotorNativo.atrasoDoDecodificadorMP3
CHECKPOINT = AQUI / "checkpoints" / "beat-this" / "small0.ckpt"  # baixado em 10/12/2026 de URL_DO_CHECKPOINT
URL_DO_CHECKPOINT = "https://cloud.cp.jku.at/public.php/dav/files/7ik4RrBKTS273gp/small0.ckpt"
SHA256_DO_CHECKPOINT = "6074be2c4d490c5f6101fcc374a1ec72ae93456e23bb6019783b849f5dc7d47b"
BYTES_DO_CHECKPOINT = 8451101
QUADROS = 1500
BANDAS = 128
TOLERANCIA_DOS_PICOS = 0.07  # a do alinhamento do Swift (±70 ms)

MAXIMO_FP32 = 1e-3  # etapa 1: a maior diferença de logit


@dataclass(frozen=True)
class Variante:
    identificador: str
    """O prefixo dos pacotes intermediários."""
    pacote: str
    """O mínimo e o máximo de parâmetros: um checkpoint de outra variante abriria sem erro, porque os hiperparâmetros vêm dele."""
    parametros: tuple[int, int]


VARIANTES = {
    "small0": Variante("beat-this-small-fp32-v1", "beat-this-small", (1_500_000, 3_000_000)),
    "final0": Variante("beat-this-final-fp32-v1", "beat-this-final", (15_000_000, 25_000_000)),
}


class ErroDaVariante(Exception):
    """O checkpoint ou o manifesto não é o esperado. Nada foi aberto nem convertido."""


def sha256(caminho):
    h = hashlib.sha256()
    with open(caminho, "rb") as f:
        for bloco in iter(lambda: f.read(1 << 20), b""):
            h.update(bloco)
    return h.hexdigest()


def abrir_checkpoint(caminho):
    from beat_this.inference import load_model

    return load_model(str(caminho), device="cpu")  # torch.load com weights_only=True


def carregar_variante(variante: str, checkpoint: Path, sha256_esperado: str, bytes_esperados: int) -> torch.nn.Module:
    """O modelo de um checkpoint local já conferido. A conferência vem antes de abrir: o `load_model` do beat_this baixa da rede o que não acha."""
    if variante not in VARIANTES:
        raise ErroDaVariante(f"variante desconhecida: {variante} (use {' ou '.join(VARIANTES)})")
    checkpoint = Path(checkpoint)
    if not checkpoint.is_file():
        raise ErroDaVariante(f"{checkpoint} não existe. Os pesos não são baixados aqui: veja a origem no README.")
    if checkpoint.stat().st_size != bytes_esperados:
        raise ErroDaVariante(f"{checkpoint.name} tem {checkpoint.stat().st_size} bytes, e não {bytes_esperados}")
    if sha256(checkpoint) != sha256_esperado.lower():
        raise ErroDaVariante(f"{checkpoint.name}: o SHA-256 não é o conferido")
    modelo = abrir_checkpoint(checkpoint).eval()
    minimo, maximo = VARIANTES[variante].parametros
    total = sum(p.numel() for p in modelo.parameters())
    if not minimo <= total <= maximo:
        raise ErroDaVariante(f"{checkpoint.name} tem {total} parâmetros, fora do tamanho do {variante} ({minimo} a {maximo})")
    with torch.no_grad():
        saida = modelo(torch.zeros(1, QUADROS, BANDAS))
    for nome in ("beat", "downbeat"):
        if nome not in saida or tuple(saida[nome].shape) != (1, QUADROS):
            raise ErroDaVariante(f"{checkpoint.name}: a saída {nome} não é [1, {QUADROS}]")
    return modelo


def ler_manifesto(caminho, variante):
    """A identidade local de um checkpoint: `variante`, `arquivo` (ao lado do manifesto), `bytes`, `sha256`, `origem` e `licenca`."""
    dados = json.loads(Path(caminho).read_text())
    if dados.get("variante") != variante:
        raise ErroDaVariante(f"{Path(caminho).name} é da variante {dados.get('variante')}, e não da {variante}")
    for campo in ("arquivo", "origem", "licenca"):
        if not isinstance(dados.get(campo), str) or not dados[campo].strip():
            raise ErroDaVariante(f"{Path(caminho).name}: falta {campo}")
    if not isinstance(dados.get("sha256"), str) or len(dados["sha256"]) != 64:
        raise ErroDaVariante(f"{Path(caminho).name}: sha256 inválido")
    if not isinstance(dados.get("bytes"), int) or dados["bytes"] <= 0:
        raise ErroDaVariante(f"{Path(caminho).name}: bytes inválido")
    return dados


def ler_argumentos(argumentos=None):
    """Os argumentos com `checkpoint`, `sha256`, `bytes` e `pasta` já resolvidos. Sem opções novas, é a conversão do small0 de sempre."""
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("saida", type=Path)
    parser.add_argument("--musica", type=Path, required=True)
    parser.add_argument("--referencia", type=Path, help="onde gravar os beats e downbeats do beat_this para a música (fora do git)")
    parser.add_argument("--variante", choices=list(VARIANTES), default="small0")
    parser.add_argument("--checkpoint", type=Path, help="o arquivo dos pesos, quando não está no lugar de sempre")
    parser.add_argument("--manifesto", type=Path, help="a identidade local do checkpoint (obrigatório fora do small0)")
    args = parser.parse_args(argumentos)
    if args.manifesto:
        dados = ler_manifesto(args.manifesto, args.variante)
        args.checkpoint = args.checkpoint or args.manifesto.parent / dados["arquivo"]
        args.sha256, args.bytes = dados["sha256"], dados["bytes"]
    elif args.variante == "small0":
        args.checkpoint = args.checkpoint or CHECKPOINT
        args.sha256, args.bytes = SHA256_DO_CHECKPOINT, BYTES_DO_CHECKPOINT
    else:
        raise ErroDaVariante(f"o {args.variante} precisa de --manifesto, com o tamanho, o SHA-256, a origem e a licença do arquivo")
    args.pasta = args.saida if args.variante == "small0" else args.saida / args.variante
    return args


class ParaExportar(torch.nn.Module):
    def __init__(self, modelo):
        super().__init__()
        self.modelo = modelo

    def forward(self, mel_spec):
        saida = self.modelo(mel_spec)
        return saida["beat"], saida["downbeat"]


def ler_musica(caminho, taxa=44100):
    """A música em float32 estéreo a 44,1 kHz (n, 2), pelo afconvert do macOS (o mesmo decodificador do app, em float32)."""
    import soundfile

    with tempfile.TemporaryDirectory() as pasta:
        wav = Path(pasta) / "musica.wav"
        subprocess.run(["/usr/bin/afconvert", "-f", "WAVE", "-d", f"LEF32@{taxa}", "-c", "2", str(caminho), str(wav)], check=True)
        musica, lida = soundfile.read(str(wav), dtype="float32", always_2d=True)
        assert musica.shape[1] == 2 and lida == taxa
    if Path(caminho).suffix.lower() == ".mp3":
        # como o decodificador do app (MotorNativo.decodificar): o Core Audio descarta o atraso do decodificador de MP3 e o libsndfile do
        # Python antigo o mantém; o app põe 529 amostras de silêncio no começo e tira as 529 últimas, e a análise está nesse alinhamento
        musica = np.concatenate([np.zeros((ATRASO_DO_MP3, 2), np.float32), musica[:-ATRASO_DO_MP3]])
    return musica


def janelas_do_log_mel(estereo, taxa):
    """As janelas de 1500 quadros do log-mel do beat_this (o signal2spect do Audio2Frames: mono pela média, 22.050 Hz pelo soxr), nos inícios
    do `split_predict_aggregate` (borda de 6 quadros, passo de 1488, a primeira em −6 e a última encostada no fim), completadas com zeros, como
    o `AnalisadorDeGrade.iniciosDasJanelas` do Swift."""
    import soxr
    from beat_this.preprocessing import LogMelSpect

    mono = estereo.mean(1)
    if taxa != 22050:
        mono = soxr.resample(mono, in_rate=taxa, out_rate=22050)
    espectro = LogMelSpect()(torch.tensor(mono, dtype=torch.float32))
    quadros = espectro.shape[0]
    borda = 6
    inicios = list(range(-borda, quadros - borda, QUADROS - 2 * borda))
    if quadros > QUADROS - 2 * borda:
        inicios[-1] = quadros - (QUADROS - borda)
    janelas = []
    for inicio in inicios:
        janela = torch.zeros(QUADROS, BANDAS)
        de, ate = max(inicio, 0), min(inicio + QUADROS, quadros)
        janela[de - inicio: ate - inicio] = espectro[de:ate]
        janelas.append(janela[None])
    return janelas


def picos(logits, raio=3):
    """Os quadros com logit > 0 que são o máximo em ±3 quadros (o pós-processamento mínimo do beat_this, sem a fusão de vizinhos)."""
    x = np.asarray(logits, dtype=np.float64)
    resultado = []
    for i in range(len(x)):
        if x[i] > 0 and x[i] == x[max(0, i - raio): i + raio + 1].max():
            if not resultado or i - resultado[-1] > raio:
                resultado.append(i)
    return np.array(resultado) / 50.0


def medida_f(referencia, estimado, tolerancia=TOLERANCIA_DOS_PICOS):
    if len(referencia) == 0 and len(estimado) == 0:
        return 1.0
    usados, acertos = set(), 0
    for t in estimado:
        candidatos = [i for i, r in enumerate(referencia) if abs(r - t) <= tolerancia and i not in usados]
        if candidatos:
            usados.add(min(candidatos, key=lambda i: abs(referencia[i] - t)))
            acertos += 1
    if acertos == 0:
        return 0.0
    precisao, revocacao = acertos / len(estimado), acertos / len(referencia)
    return 2 * precisao * revocacao / (precisao + revocacao)


def converter(rastreado, precisao):
    import coremltools as ct

    return ct.convert(
        rastreado,
        inputs=[ct.TensorType(name="mel_spec", shape=(1, QUADROS, BANDAS), dtype=np.float32)],
        outputs=[ct.TensorType(name="beat_logits", dtype=np.float32), ct.TensorType(name="downbeat_logits", dtype=np.float32)],
        convert_to="mlprogram",
        compute_precision=precisao,
        minimum_deployment_target=ct.target.macOS15,
    )


def compilar(pacote, destino):
    with tempfile.TemporaryDirectory() as pasta:
        subprocess.run(["xcrun", "coremlcompiler", "compile", str(pacote), pasta], check=True, capture_output=True)
        if destino.exists():
            shutil.rmtree(destino)
        shutil.move(str(Path(pasta) / (Path(pacote).stem + ".mlmodelc")), destino)
    return destino


def main():
    import coremltools as ct

    try:
        args = ler_argumentos()
        torch.set_grad_enabled(False)
        modelo = ParaExportar(carregar_variante(args.variante, args.checkpoint, args.sha256, args.bytes)).eval()
    except ErroDaVariante as erro:
        sys.exit(str(erro))
    variante = VARIANTES[args.variante]
    args.pasta.mkdir(parents=True, exist_ok=True)
    print(f"Beat This! {args.checkpoint.name}: {sum(p.numel() for p in modelo.parameters()) / 1e6:.2f} M parâmetros")
    estereo = ler_musica(args.musica)
    janelas = janelas_do_log_mel(estereo, 44100)
    torch_logits = [tuple(t.numpy() for t in modelo(j)) for j in janelas]

    rastreado = torch.jit.trace(modelo, janelas[0], check_trace=False)
    pacotes = {}
    for nome, precisao in (("fp32", ct.precision.FLOAT32), ("fp16", ct.precision.FLOAT16)):
        pacote = args.pasta / f"{variante.pacote}-{nome}.mlpackage"
        if pacote.exists():
            shutil.rmtree(pacote)
        converter(rastreado, precisao).save(str(pacote))
        pacotes[nome] = pacote
        for unidades in (ct.ComputeUnit.CPU_ONLY, ct.ComputeUnit.ALL):
            coreml = ct.models.MLModel(str(pacote), compute_units=unidades)
            coreml.predict({"mel_spec": janelas[0].numpy()})
            maior, trocas, total, fs = 0.0, 0, 0, []
            comeco = time.perf_counter()
            for janela, (beat, downbeat) in zip(janelas, torch_logits):
                saida = coreml.predict({"mel_spec": janela.numpy()})
                for referencia, estimado in ((beat, saida["beat_logits"]), (downbeat, saida["downbeat_logits"])):
                    referencia, estimado = referencia.reshape(-1), np.asarray(estimado, dtype=np.float32).reshape(-1)
                    maior = max(maior, float(np.abs(referencia - estimado).max()))
                    trocas += int(np.sum((referencia > 0) != (estimado > 0)))
                    total += referencia.size
                    fs.append(medida_f(picos(referencia), picos(estimado)))
            segundos = (time.perf_counter() - comeco) / len(janelas)
            fracao = trocas / total
            print(f"{'1' if nome == 'fp32' else '2'}. CoreML {nome} {unidades.name}: {segundos * 1000:.0f} ms por janela; maior diferença de logit "
                  f"{maior:.3g}; {trocas} de {total} quadros mudam de lado ({fracao:.2%}); F dos picos {min(fs):.4f} (o pior)")
            if nome == "fp32" and (maior > MAXIMO_FP32 or trocas > 0):
                sys.exit(f"o CoreML fp32 em {unidades.name} não reproduz o PyTorch ({maior:.3g} > {MAXIMO_FP32})")

    if args.referencia:
        from beat_this.inference import Audio2Beats

        beats, downbeats = Audio2Beats(checkpoint_path=str(args.checkpoint), device="cpu", dbn=False)(estereo, 44100)
        args.referencia.parent.mkdir(parents=True, exist_ok=True)
        args.referencia.write_text(json.dumps({
            "musica": args.musica.name, "sha256_da_musica": sha256(args.musica),
            "modelo": f"Beat This! {args.variante} (beat_this 1.1.0, Audio2Beats, dbn=False)", "sha256_do_checkpoint": args.sha256,
            "beats": [round(float(t), 4) for t in beats], "downbeats": [round(float(t), 4) for t in downbeats],
        }, ensure_ascii=False, indent=1))
        print(f"referência: {len(beats)} beats e {len(downbeats)} downbeats em {args.referencia}")

    compilado = compilar(pacotes["fp32"], args.pasta / f"{variante.identificador}.mlmodelc")
    zip_ = args.pasta / f"{variante.identificador}.mlmodelc.zip"
    zip_.unlink(missing_ok=True)
    subprocess.run(["/usr/bin/ditto", "-c", "-k", "--keepParent", str(compilado), str(zip_)], check=True)
    print(f"{zip_.name}: {zip_.stat().st_size} bytes, SHA-256 {sha256(zip_)}")
    print(f'descritor: PesoDoModelo(arquivo: "{zip_.name}", tamanho: {zip_.stat().st_size}, sha256: "{sha256(zip_)}", '
          f'base: <onde for publicado>, pastaDoModelo: "{compilado.name}")')


if __name__ == "__main__":
    main()
