"""Exporta os perfis treinados para o motor: PyTorch -> coremltools (mlprogram, float32) -> xcrun coremlcompiler -> <perfil>.mlmodelc, confere
cada um pelo código do motor (verificar_bnns.cpp, o mesmo overlap-save do render) contra uma passada longa do PyTorch e empacota a pasta em
sat-bnns-v1.mlmodelc.zip, com o tamanho e o SHA-256 para o descritor `ModelosOpcionais.saturacaoNeural`.

Uso (do repositório, com o ambiente de tools/treino-bnns):
  tools/treino-bnns/.venv/bin/python -I tools/treino-bnns/exportar.py --fumaca
      um modelo sem treino, só para provar que o BNNS Graph aceita a arquitetura e que o campo receptivo cabe no overlap-save
  tools/treino-bnns/.venv/bin/python -I tools/treino-bnns/exportar.py --pontos tools/treino-bnns/saida/pontos
      os três perfis treinados por treinar.py, conferidos e empacotados em tools/treino-bnns/saida/

`--motor` aponta a pasta Sources/RemixMotor de onde vem o efeitos/saturacao_bnns.cpp (por padrão, a deste repositório).

Licença MIT.
"""

import argparse
import hashlib
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

import numpy as np
import torch

AQUI = Path(__file__).resolve().parent
sys.path.insert(0, str(AQUI))

from contrato import BLOCO, HISTORICO, NIVEL_DE_ENTRADA_DBFS, PASTA_DOS_PESOS, PERFIS, TAXA  # noqa: E402
from modelo import ParaExportar, TCNDeSaturacao  # noqa: E402

REPOSITORIO = AQUI.parent.parent
MOTOR_PADRAO = REPOSITORIO / "macos" / "RemixStudio" / "Sources" / "RemixMotor"
TOLERANCIA = 1e-4


def para_mlmodelc(modelo, destino):
    """O modelo no contrato (`audio` [1, 1, 2048], `drive` [1, 1, 1] -> `saida`), compilado em `destino` (<perfil>.mlmodelc)."""
    import coremltools as ct

    modelo = ParaExportar(modelo).eval()
    exemplo = (torch.zeros(1, 1, BLOCO), torch.full((1, 1, 1), 0.5))
    with torch.no_grad():
        rastreado = torch.jit.trace(modelo, exemplo)
    convertido = ct.convert(
        rastreado,
        inputs=[ct.TensorType(name="audio", shape=(1, 1, BLOCO)), ct.TensorType(name="drive", shape=(1, 1, 1))],
        outputs=[ct.TensorType(name="saida")],
        convert_to="mlprogram",
        compute_precision=ct.precision.FLOAT32,
        minimum_deployment_target=ct.target.macOS15,
    )
    destino = Path(destino)
    with tempfile.TemporaryDirectory() as pasta:
        pacote = Path(pasta) / (destino.stem + ".mlpackage")
        convertido.save(str(pacote))
        subprocess.run(["xcrun", "coremlcompiler", "compile", str(pacote), pasta], check=True, capture_output=True)
        if destino.exists():
            shutil.rmtree(destino)
        shutil.move(str(Path(pasta) / (destino.stem + ".mlmodelc")), destino)
    return destino


def compilar_verificador(motor, saida):
    fonte = AQUI / "verificar_bnns.cpp"
    efeito = Path(motor) / "efeitos" / "saturacao_bnns.cpp"
    subprocess.run(["clang++", "-std=c++20", "-O2", f"-I{motor}", str(fonte), str(efeito), "-framework", "Accelerate", "-o", str(saida)],
                   check=True)
    return saida


def sinal_de_conferencia(n=20_000, semente=7):
    """Tons, um varrido, ruído e transientes, no nível do contrato: o mesmo tipo de sinal que o motor manda."""
    gerador = np.random.default_rng(semente)
    t = np.arange(n) / TAXA
    x = 0.5 * np.sin(2 * np.pi * 60 * t) + 0.3 * np.sin(2 * np.pi * (200 + 3000 * t) * t) + 0.2 * gerador.standard_normal(n)
    for inicio in range(0, n, 4410):
        x[inicio:inicio + 300] += np.exp(-np.arange(min(300, n - inicio)) / 60) * 2.0
    alvo = 10 ** (NIVEL_DE_ENTRADA_DBFS / 20)
    return (x * alvo / np.sqrt(np.mean(x**2))).astype(np.float32)


def conferir(modelo, mlmodelc, verificador, drive=0.6):
    """A saída do motor (overlap-save pelo BNNS Graph) contra o modelo do PyTorch na música inteira de uma vez, com o silêncio que o motor
    põe antes do primeiro bloco (512 amostras de entrada zerada, que não é o mesmo que os zeros de cada camada): a maior diferença e onde."""
    x = sinal_de_conferencia()
    com_silencio = np.concatenate([np.zeros(HISTORICO, dtype=np.float32), x])
    with torch.no_grad():
        saida = modelo.eval()(torch.from_numpy(com_silencio).reshape(1, 1, -1), torch.full((1, 1, 1), drive))
        esperado = saida.reshape(-1).numpy()[HISTORICO:]
    with tempfile.TemporaryDirectory() as pasta:
        entrada, saida = Path(pasta) / "entrada.f32", Path(pasta) / "saida.f32"
        x.tofile(entrada)
        subprocess.run([str(verificador), str(mlmodelc), str(drive), str(entrada), str(saida)], check=True)
        motor = np.fromfile(saida, dtype=np.float32)
    diferenca = np.abs(motor - esperado)
    return float(diferenca.max()), int(diferenca.argmax())


def sha256(arquivo):
    h = hashlib.sha256()
    with open(arquivo, "rb") as f:
        for pedaco in iter(lambda: f.read(1 << 20), b""):
            h.update(pedaco)
    return h.hexdigest()


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--fumaca", action="store_true", help="exporta e confere um modelo sem treino, sem empacotar")
    p.add_argument("--pontos", type=Path, help="a pasta com <perfil>.pt de treinar.py")
    p.add_argument("--saida", type=Path, default=AQUI / "saida")
    p.add_argument("--motor", type=Path, default=MOTOR_PADRAO)
    args = p.parse_args()
    if not args.fumaca and not args.pontos:
        p.error("diga --fumaca ou --pontos")

    args.saida.mkdir(parents=True, exist_ok=True)
    verificador = compilar_verificador(args.motor, args.saida / "verificar_bnns")
    if args.fumaca:
        torch.manual_seed(0)
        modelo = TCNDeSaturacao()
        destino = para_mlmodelc(modelo, args.saida / "fumaca" / "fita.mlmodelc")
        erro, onde = conferir(modelo, destino, verificador)
        tamanho = sum(f.stat().st_size for f in destino.rglob("*") if f.is_file())
        print(f"fumaça: campo receptivo {modelo.campo_receptivo}, {sum(q.numel() for q in modelo.parameters())} parâmetros, "
              f"{tamanho} bytes compilado; maior diferença motor x PyTorch {erro:.3g}, na amostra {onde}")
        if erro > TOLERANCIA:
            sys.exit(f"o motor não reproduz o modelo (diferença {erro:.3g} > {TOLERANCIA})")
        return

    pasta = args.saida / PASTA_DOS_PESOS
    if pasta.exists():
        shutil.rmtree(pasta)
    pasta.mkdir(parents=True)
    for perfil in PERFIS:
        ponto = torch.load(args.pontos / f"{perfil}.pt", map_location="cpu", weights_only=True)
        modelo = TCNDeSaturacao(**ponto["arquitetura"])
        modelo.load_state_dict(ponto["pesos"])
        destino = para_mlmodelc(modelo, pasta / f"{perfil}.mlmodelc")
        erro, onde = conferir(modelo, destino, verificador)
        print(f"{perfil}: ESR de validação {ponto.get('esr', float('nan')):.4f}; maior diferença motor x PyTorch {erro:.3g}, na amostra {onde}")
        if erro > TOLERANCIA:
            sys.exit(f"{perfil}: o motor não reproduz o modelo (diferença {erro:.3g} > {TOLERANCIA})")
    pacote = args.saida / f"{PASTA_DOS_PESOS}.mlmodelc.zip"
    pacote.unlink(missing_ok=True)
    subprocess.run(["/usr/bin/ditto", "-c", "-k", "--keepParent", str(pasta), str(pacote)], check=True)
    print(f"{pacote.name}: {pacote.stat().st_size} bytes, SHA-256 {sha256(pacote)}")
    print(f'descritor: PesoDoModelo(arquivo: "{pacote.name}", tamanho: {pacote.stat().st_size}, sha256: "{sha256(pacote)}", '
          f'base: <onde for publicado>, pastaDoModelo: "{PASTA_DOS_PESOS}")')


if __name__ == "__main__":
    main()
