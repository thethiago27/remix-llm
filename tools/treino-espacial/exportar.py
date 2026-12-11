"""Exporta o diretor espacial para o app: PyTorch -> coremltools (mlprogram, float32, eixo T flexível de 1 a 1024 batidas) -> xcrun coremlcompiler
-> espacial-atmos-v1.mlmodelc, confere o compilado (o mesmo arquivo que vai no zip) contra o PyTorch a menos de 1e-4 em vários T, com e sem
padding, no CPU e com todas as unidades, e empacota em espacial-atmos-v1.mlmodelc.zip com o tamanho e o SHA-256 para o descritor
`ModelosOpcionais.diretorEspacial`.

A interface (Seção 5.3 e Apêndice A): `entrada_slots` [1, 9, T, 24], `condicao` [1, T, 4] e `mascara` [1, T] -> `saida` [1, 6, T, 5].

Uso (do repositório, com o ambiente de tools/treino-bnns):
  tools/treino-bnns/.venv/bin/python -I tools/treino-espacial/exportar.py --fumaca
      um modelo sem treino, só para provar que o CoreML aceita a arquitetura com o T flexível e reproduz o PyTorch
  tools/treino-bnns/.venv/bin/python -I tools/treino-espacial/exportar.py --ponto tools/treino-espacial/saida/pontos/espacial-atmos-v1.pt
      o modelo treinado por treinar.py, conferido e empacotado em tools/treino-espacial/saida/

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

from contrato_espacial import N_CONDICOES, N_FEATURES, N_SLOTS, T_MAX  # noqa: E402
from modelo import CrossStemSpatialTransformer, parametros  # noqa: E402

NOME = "espacial-atmos-v1"
TOLERANCIA = 1e-4
CONFERENCIAS = ((1, 0), (7, 0), (64, 0), (333, 40), (T_MAX, 0))  # (T, batidas de padding no fim)


def para_mlmodelc(modelo, destino, descricao=NOME):
    """O modelo no contrato, compilado em `destino` (<nome>.mlmodelc)."""
    import coremltools as ct

    modelo = modelo.to("cpu").eval()
    t = 64
    exemplo = (torch.rand(1, N_SLOTS, t, N_FEATURES), torch.rand(1, t, N_CONDICOES), torch.ones(1, t))
    with torch.no_grad():
        rastreado = torch.jit.trace(modelo, exemplo)
    batidas = ct.RangeDim(lower_bound=1, upper_bound=T_MAX, default=t, symbol="T")
    convertido = ct.convert(
        rastreado,
        inputs=[ct.TensorType(name="entrada_slots", shape=(1, N_SLOTS, batidas, N_FEATURES), dtype=np.float32),
                ct.TensorType(name="condicao", shape=(1, batidas, N_CONDICOES), dtype=np.float32),
                ct.TensorType(name="mascara", shape=(1, batidas), dtype=np.float32)],
        outputs=[ct.TensorType(name="saida", dtype=np.float32)],
        convert_to="mlprogram",
        compute_precision=ct.precision.FLOAT32,
        minimum_deployment_target=ct.target.macOS15,
    )
    convertido.short_description = f"{descricao}: o diretor espacial do master Dolby Atmos do RemixStudio (tarefa 48)"
    destino = Path(destino)
    destino.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory() as pasta:
        pacote = Path(pasta) / (destino.stem + ".mlpackage")
        convertido.save(str(pacote))
        subprocess.run(["xcrun", "coremlcompiler", "compile", str(pacote), pasta], check=True, capture_output=True)
        if destino.exists():
            shutil.rmtree(destino)
        shutil.move(str(Path(pasta) / (destino.stem + ".mlmodelc")), str(destino))
    return destino


def entradas_de_conferencia(t, padding, semente):
    """Features no intervalo do contrato (as 16 de sinal em [0, 1], o contexto da seção coerente), a condição e a máscara."""
    rng = np.random.default_rng(semente)
    entrada = rng.uniform(0, 1, (1, N_SLOTS, t, N_FEATURES)).astype(np.float32)
    entrada[:, :, :, 16:] = 0
    papel = rng.integers(0, 6)
    for k in range(t):
        entrada[:, :, k, 16] = k / max(1, t - 1)
        entrada[:, :, k, 17] = 1.0 if k == 0 else 0.0
        entrada[:, :, k, 18 + papel] = 1.0
    condicao = rng.uniform(0, 1, (1, t, N_CONDICOES)).astype(np.float32)
    condicao[..., 3] = np.round(condicao[..., 3])
    mascara = np.ones((1, t), dtype=np.float32)
    if padding:
        mascara[:, t - padding:] = 0
        entrada[:, :, t - padding:] = 0
        condicao[:, t - padding:] = 0
    return entrada, condicao, mascara


def conferir(modelo, mlmodelc):
    """A maior diferença entre o compilado e o PyTorch nas batidas válidas, em cada unidade de computação e em cada (T, padding)."""
    import coremltools as ct

    modelo = modelo.to("cpu").eval()
    resultado = {}
    for unidade in ("CPU_ONLY", "ALL"):
        compilado = ct.models.CompiledMLModel(str(mlmodelc), compute_units=getattr(ct.ComputeUnit, unidade))
        for k, (t, padding) in enumerate(CONFERENCIAS):
            entrada, condicao, mascara = entradas_de_conferencia(t, padding, 4800 + k)
            with torch.no_grad():
                esperado = modelo(torch.from_numpy(entrada), torch.from_numpy(condicao), torch.from_numpy(mascara)).numpy()
            obtido = compilado.predict({"entrada_slots": entrada, "condicao": condicao, "mascara": mascara})["saida"]
            assert obtido.shape == (1, 6, t, 5), obtido.shape
            validas = t - padding
            resultado[(unidade, t, padding)] = float(np.abs(obtido[:, :, :validas] - esperado[:, :, :validas]).max())
    return resultado


def sha256(arquivo):
    h = hashlib.sha256()
    with open(arquivo, "rb") as f:
        for pedaco in iter(lambda: f.read(1 << 20), b""):
            h.update(pedaco)
    return h.hexdigest()


def tamanho_da_pasta(pasta):
    return sum(f.stat().st_size for f in Path(pasta).rglob("*") if f.is_file())


def relatar(diferencas):
    pior = max(diferencas.values())
    for (unidade, t, padding), d in diferencas.items():
        print(f"  {unidade:8s} T = {t:4d}{f' (com {padding} de padding)' if padding else '':22s} maior diferença {d:.3g}")
    return pior


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--fumaca", action="store_true", help="exporta e confere um modelo sem treino, sem empacotar")
    p.add_argument("--ponto", type=Path, help="o espacial-atmos-v1.pt de treinar.py")
    p.add_argument("--saida", type=Path, default=AQUI / "saida")
    args = p.parse_args()
    if not args.fumaca and not args.ponto:
        p.error("diga --fumaca ou --ponto")

    if args.fumaca:
        torch.manual_seed(0)
        modelo = CrossStemSpatialTransformer()
        destino = para_mlmodelc(modelo, args.saida / "fumaca" / f"{NOME}.mlmodelc")
        print(f"fumaça: {parametros(modelo)} parâmetros, {tamanho_da_pasta(destino)} bytes compilado")
        pior = relatar(conferir(modelo, destino))
        if pior > TOLERANCIA:
            sys.exit(f"o CoreML não reproduz o modelo (diferença {pior:.3g} > {TOLERANCIA})")
        return

    ponto = torch.load(args.ponto, map_location="cpu", weights_only=True)
    modelo = CrossStemSpatialTransformer(**ponto["arquitetura"])
    modelo.load_state_dict(ponto["pesos"])
    destino = para_mlmodelc(modelo, args.saida / f"{NOME}.mlmodelc")
    avaliacao = ponto.get("avaliacao", {})
    if avaliacao:
        m, f = avaliacao["modelo"], avaliacao["fallback"]
        print(f"{NOME}: desmascaramento vocal {m['desmascaramento_vocal_medio']:.4f} (fallback {f['desmascaramento_vocal_medio']:.4f}), "
              f"desequilíbrio L/R {m['desequilibrio_lr_medio']:.4f} (fallback {f['desequilibrio_lr_medio']:.4f})")
    pior = relatar(conferir(modelo, destino))
    if pior > TOLERANCIA:
        sys.exit(f"o CoreML não reproduz o modelo (diferença {pior:.3g} > {TOLERANCIA})")
    pacote = args.saida / f"{NOME}.mlmodelc.zip"
    pacote.unlink(missing_ok=True)
    subprocess.run(["/usr/bin/ditto", "-c", "-k", "--keepParent", str(destino), str(pacote)], check=True)
    # O par entrada/saída do PyTorch para o teste opcional do Swift com o modelo de verdade (REMIX_ESPACIAL_MODELO, em
    # DiretorEspacialCoreMLTests): a mesma conta da fixture de largura 16, agora com os bytes publicados.
    referencia = args.saida / "referencia-swift"
    referencia.mkdir(parents=True, exist_ok=True)
    entrada, condicao, mascara = entradas_de_conferencia(333, 0, 4808)
    with torch.no_grad():
        saida = modelo(torch.from_numpy(entrada), torch.from_numpy(condicao), torch.from_numpy(mascara)).numpy()
    for nome, matriz in (("entrada_slots", entrada), ("condicao", condicao), ("mascara", mascara), ("saida", saida)):
        np.save(referencia / f"{nome}.npy", matriz.astype("<f4"), allow_pickle=False)
    print(f"referência do Swift em {referencia} (T = 333)")
    print(f"{pacote.name}: {pacote.stat().st_size} bytes, SHA-256 {sha256(pacote)}")
    print(f'descritor: PesoDoModelo(arquivo: "{pacote.name}", tamanho: {pacote.stat().st_size}, sha256: "{sha256(pacote)}", '
          f'base: <a release modelos-v3>, pastaDoModelo: "{NOME}.mlmodelc")')


if __name__ == "__main__":
    main()
