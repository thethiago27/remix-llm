"""Exporta os perfis treinados da F-SAT-NEURAL para o motor:
PyTorch -> coremltools (mlprogram, float32, macOS15) -> xcrun coremlcompiler -> <perfil>.mlmodelc,
confere cada perfil pelo código real do motor (`verificar_bnns.cpp` + `efeitos/saturacao_bnns.cpp`) contra
uma passada contínua do PyTorch (44.100 amostras = 22 blocos consecutivos no modo v2 stateful!) e empacota
em `sat-bnns-v2.mlmodelc.zip` (ou `sat-bnns-v1.mlmodelc.zip` sob `--v1`).

Uso (do repositório):
  tools/treino-bnns/.venv/bin/python -I tools/treino-bnns/exportar.py --fumaca
      exporta e confere um WaveNetStateful v2 sem treino contra o BNNS Graph do motor
  tools/treino-bnns/.venv/bin/python -I tools/treino-bnns/exportar.py --pontos tools/treino-bnns/saida/pontos-v2
      exporta, valida (< 1e-4) e empacota os 3 perfis treinados em sat-bnns-v2.mlmodelc.zip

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

from contrato import (  # noqa: E402
    BLOCO,
    HISTORICO,
    NIVEL_DE_ENTRADA_DBFS,
    PASTA_DOS_PESOS,
    PASTA_DOS_PESOS_V1,
    PERFIS,
    TAXA,
)
from modelo import ParaExportar, ParaExportarStateful, TCNDeSaturacao, WaveNetStateful  # noqa: E402

REPOSITORIO = AQUI.parent.parent
MOTOR_PADRAO = REPOSITORIO / "macos" / "RemixStudio" / "Sources" / "RemixMotor"
TOLERANCIA = 1e-4


def _compilar_e_mover(convertido, destino):
    destino = Path(destino)
    destino.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory() as pasta:
        pacote = Path(pasta) / (destino.stem + ".mlpackage")
        convertido.save(str(pacote))
        subprocess.run(["xcrun", "coremlcompiler", "compile", str(pacote), pasta], check=True, capture_output=True)
        if destino.exists():
            shutil.rmtree(destino)
        shutil.move(str(Path(pasta) / (destino.stem + ".mlmodelc")), destino)
    return destino


def para_mlmodelc_v1(modelo, destino):
    """Contrato v1 (`audio` [1, 1, 2048], `drive` [1, 1, 1] -> `saida`), compilado em `destino`."""
    import coremltools as ct

    wrapper = ParaExportar(modelo).eval()
    exemplo = (torch.zeros(1, 1, BLOCO), torch.full((1, 1, 1), 0.5))
    with torch.no_grad():
        rastreado = torch.jit.trace(wrapper, exemplo)
    convertido = ct.convert(
        rastreado,
        inputs=[ct.TensorType(name="audio", shape=(1, 1, BLOCO)), ct.TensorType(name="drive", shape=(1, 1, 1))],
        outputs=[ct.TensorType(name="saida")],
        convert_to="mlprogram",
        compute_precision=ct.precision.FLOAT32,
        minimum_deployment_target=ct.target.macOS15,
    )
    return _compilar_e_mover(convertido, destino)


def para_mlmodelc_v2(modelo: WaveNetStateful, destino):
    """Contrato v2 stateful: `audio`, `drive`, `estado_in_0..B-1` -> `saida`, `estado_out_0..B-1`."""
    import coremltools as ct

    wrapper = ParaExportarStateful(modelo).eval()
    formas = modelo.formas_dos_estados()
    estados_ex = tuple(torch.zeros(f) for f in formas)
    exemplo = (torch.zeros(1, 1, BLOCO), torch.full((1, 1, 1), 0.5), *estados_ex)
    with torch.no_grad():
        rastreado = torch.jit.trace(wrapper, exemplo)

    entradas = [
        ct.TensorType(name="audio", shape=(1, 1, BLOCO)),
        ct.TensorType(name="drive", shape=(1, 1, 1)),
    ] + [ct.TensorType(name=f"estado_in_{i}", shape=f) for i, f in enumerate(formas)]

    saidas = [ct.TensorType(name="saida")] + [ct.TensorType(name=f"estado_out_{i}") for i in range(len(formas))]

    convertido = ct.convert(
        rastreado,
        inputs=entradas,
        outputs=saidas,
        convert_to="mlprogram",
        compute_precision=ct.precision.FLOAT32,
        minimum_deployment_target=ct.target.macOS15,
    )
    return _compilar_e_mover(convertido, destino)


def compilar_verificador(motor, saida):
    fonte = AQUI / "verificar_bnns.cpp"
    efeito = Path(motor) / "efeitos" / "saturacao_bnns.cpp"
    subprocess.run(
        ["clang++", "-std=c++20", "-O2", f"-I{motor}", str(fonte), str(efeito), "-framework", "Accelerate", "-o", str(saida)],
        check=True,
    )
    return saida


def sinal_de_conferencia(n=44_100, semente=7):
    """1,0 s (22 blocos de 2048) com sub, varrido, ruído e transientes no nível do contrato (-18 dBFS)."""
    gerador = np.random.default_rng(semente)
    t = np.arange(n) / TAXA
    x = 0.5 * np.sin(2 * np.pi * 60 * t) + 0.3 * np.sin(2 * np.pi * (200 + 3000 * t) * t) + 0.2 * gerador.standard_normal(n)
    for inicio in range(0, n, 4410):
        x[inicio : inicio + 300] += np.exp(-np.arange(min(300, n - inicio)) / 60) * 2.0
    alvo = 10 ** (NIVEL_DE_ENTRADA_DBFS / 20)
    return (x * alvo / np.sqrt(np.mean(x**2))).astype(np.float32)


def conferir(modelo, mlmodelc, verificador, drive=0.6, versao=2):
    """Compara o BNNS Graph do motor contra uma passada contínua do PyTorch."""
    x = sinal_de_conferencia(n=20_000 if versao == 1 else 44_100)
    with torch.no_grad():
        if versao == 1:
            com_silencio = np.concatenate([np.zeros(HISTORICO, dtype=np.float32), x])
            saida = modelo.eval()(torch.from_numpy(com_silencio).reshape(1, 1, -1), torch.full((1, 1, 1), drive))
            esperado = saida.reshape(-1).numpy()[HISTORICO:]
        else:
            # Em v2 stateful, o streaming com estados zerados coincide exatamente com forward causal sobre x inteiro
            saida = modelo.eval()(torch.from_numpy(x).reshape(1, 1, -1), torch.full((1, 1, 1), drive))
            esperado = saida.reshape(-1).numpy()

    with tempfile.TemporaryDirectory() as pasta:
        entrada, saida_f = Path(pasta) / "entrada.f32", Path(pasta) / "saida.f32"
        x.tofile(entrada)
        subprocess.run([str(verificador), str(mlmodelc), str(drive), str(entrada), str(saida_f)], check=True)
        motor = np.fromfile(saida_f, dtype=np.float32)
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
    p.add_argument("--v1", action="store_true", help="exporta usando contrato legado v1 (overlap-save)")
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
        if args.v1:
            modelo = TCNDeSaturacao()
            destino = para_mlmodelc_v1(modelo, args.saida / "fumaca-v1" / "fita.mlmodelc")
            erro, onde = conferir(modelo, destino, verificador, versao=1)
        else:
            modelo = WaveNetStateful()
            destino = para_mlmodelc_v2(modelo, args.saida / "fumaca-v2" / "fita.mlmodelc")
            erro, onde = conferir(modelo, destino, verificador, versao=2)
        tamanho = sum(f.stat().st_size for f in destino.rglob("*") if f.is_file())
        print(
            f"fumaça {'v1' if args.v1 else 'v2'}: campo receptivo {modelo.campo_receptivo}, "
            f"{sum(q.numel() for q in modelo.parameters())} parâmetros, {tamanho} bytes compilado; "
            f"maior diferença motor x PyTorch {erro:.3g}, na amostra {onde}"
        )
        if erro > TOLERANCIA:
            sys.exit(f"o motor não reproduz o modelo (diferença {erro:.3g} > {TOLERANCIA})")
        return

    pasta_nome = PASTA_DOS_PESOS_V1 if args.v1 else PASTA_DOS_PESOS
    pasta = args.saida / pasta_nome
    if pasta.exists():
        shutil.rmtree(pasta)
    pasta.mkdir(parents=True)

    for perfil in PERFIS:
        ponto = torch.load(args.pontos / f"{perfil}.pt", map_location="cpu", weights_only=True)
        versao = 1 if args.v1 else ponto.get("versao", 2)
        if versao == 1:
            modelo = TCNDeSaturacao(**ponto["arquitetura"])
            modelo.load_state_dict(ponto["pesos"])
            destino = para_mlmodelc_v1(modelo, pasta / f"{perfil}.mlmodelc")
        else:
            modelo = WaveNetStateful(**ponto["arquitetura"])
            modelo.load_state_dict(ponto["pesos"])
            destino = para_mlmodelc_v2(modelo, pasta / f"{perfil}.mlmodelc")
        erro, onde = conferir(modelo, destino, verificador, versao=versao)
        print(
            f"{perfil} (v{versao}): ESR de validação {ponto.get('esr', float('nan')):.4f} "
            f"(bruta {ponto.get('esr_bruta', float('nan')):.4f}); "
            f"maior diferença motor x PyTorch {erro:.3g}, na amostra {onde}"
        )
        if erro > TOLERANCIA:
            sys.exit(f"{perfil}: o motor não reproduz o modelo (diferença {erro:.3g} > {TOLERANCIA})")

    pacote = args.saida / f"{pasta_nome}.mlmodelc.zip"
    pacote.unlink(missing_ok=True)
    subprocess.run(["/usr/bin/ditto", "-c", "-k", "--keepParent", str(pasta), str(pacote)], check=True)
    digest = sha256(pacote)
    print(f"{pacote.name}: {pacote.stat().st_size} bytes, SHA-256 {digest}")
    print(
        f'descritor: PesoDoModelo(arquivo: "{pacote.name}", tamanho: {pacote.stat().st_size}, sha256: "{digest}", '
        f'base: <onde for publicado>, pastaDoModelo: "{pasta_nome}")'
    )


if __name__ == "__main__":
    main()
