"""Testes das variantes do Beat This! no conversor (plano de 26/12/2026, tarefa B2). Sem pytest, sem rede e sem os checkpoints de verdade.

    tools/treino-bnns/.venv/bin/python -I tools/conversao-coreml/test_variantes_grade.py [parte do nome de um teste]

Licença MIT.
"""

import hashlib
import json
import sys
import tempfile
import traceback
from pathlib import Path

import torch

AQUI = Path(__file__).resolve().parent
sys.path.insert(0, str(AQUI))

import converter_beat_this as conversor  # noqa: E402


class Falso(torch.nn.Module):
    """A interface do BeatThis: `mel` [1, quadros, 128] -> `beat` e `downbeat` [1, quadros]."""

    def __init__(self, parametros, quadros_a_menos=0, saidas=("beat", "downbeat")):
        super().__init__()
        self.pesos = torch.nn.Parameter(torch.zeros(parametros))
        self.quadros_a_menos, self.saidas = quadros_a_menos, saidas

    def forward(self, mel):
        assert mel.shape == (1, 1500, 128), mel.shape
        return {nome: torch.zeros(1, 1500 - self.quadros_a_menos) for nome in self.saidas}


class Carga:
    """No lugar do `load_model` do beat_this: conta as chamadas."""

    def __init__(self, modelo=None):
        self.modelo, self.chamadas = modelo, []

    def __enter__(self):
        self.original, conversor.abrir_checkpoint = conversor.abrir_checkpoint, self
        return self

    def __exit__(self, *_):
        conversor.abrir_checkpoint = self.original

    def __call__(self, caminho):
        self.chamadas.append(Path(caminho))
        return self.modelo


def recusa(funcao, trecho):
    try:
        funcao()
    except conversor.ErroDaVariante as erro:
        assert trecho in str(erro), f"esperava '{trecho}' em '{erro}'"
    else:
        raise AssertionError(f"devia recusar com '{trecho}'")


def arquivo(pasta, conteudo=b"pesos"):
    caminho = Path(pasta) / "x.ckpt"
    caminho.write_bytes(conteudo)
    return caminho, hashlib.sha256(conteudo).hexdigest(), len(conteudo)


def parametros(variante):
    return sum(conversor.VARIANTES[variante].parametros) // 2


def test_arquivo_divergente():
    with tempfile.TemporaryDirectory() as pasta, Carga() as carga:
        caminho, sha, tamanho = arquivo(pasta)
        recusa(lambda: conversor.carregar_variante("final0", caminho, "0" * 64, tamanho), "SHA-256")
        recusa(lambda: conversor.carregar_variante("final0", caminho, sha, tamanho + 1), "bytes")
        assert carga.chamadas == [], "abriu um arquivo que não confere"


def test_variante_desconhecida():
    with tempfile.TemporaryDirectory() as pasta, Carga() as carga:
        caminho, sha, tamanho = arquivo(pasta)
        recusa(lambda: conversor.carregar_variante("final1", caminho, sha, tamanho), "final1")
        assert carga.chamadas == []


def test_arquivo_ausente():
    # o load_model do beat_this baixa da rede quando o caminho não existe: a recusa vem antes dele
    with tempfile.TemporaryDirectory() as pasta, Carga() as carga:
        recusa(lambda: conversor.carregar_variante("final0", Path(pasta) / "final0.ckpt", "0" * 64, 1), "não existe")
        assert carga.chamadas == []


def test_arquivo_certo():
    for variante in conversor.VARIANTES:
        with tempfile.TemporaryDirectory() as pasta, Carga(Falso(parametros(variante))) as carga:
            caminho, sha, tamanho = arquivo(pasta)
            modelo = conversor.carregar_variante(variante, caminho, sha.upper(), tamanho)
            assert carga.chamadas == [caminho] and not modelo.training


def test_dimensoes_incompativeis():
    with tempfile.TemporaryDirectory() as pasta:
        caminho, sha, tamanho = arquivo(pasta)
        for variante, modelo, motivo in (("final0", Falso(parametros("small0")), "parâmetros"), ("small0", Falso(parametros("final0")), "parâmetros"),
                                         ("small0", Falso(parametros("small0"), quadros_a_menos=1), "1500"),
                                         ("small0", Falso(parametros("small0"), saidas=("beat",)), "downbeat")):
            with Carga(modelo):
                recusa(lambda: conversor.carregar_variante(variante, caminho, sha, tamanho), motivo)


def test_small0_preservado():
    # o comando de sempre continua com o mesmo checkpoint, a mesma pasta e o mesmo nome publicado
    a = conversor.ler_argumentos(["saida", "--musica", "x.mp3"])
    assert (a.variante, a.checkpoint, a.pasta) == ("small0", conversor.AQUI / "checkpoints" / "beat-this" / "small0.ckpt", Path("saida"))
    assert (a.sha256, a.bytes) == ("6074be2c4d490c5f6101fcc374a1ec72ae93456e23bb6019783b849f5dc7d47b", 8451101)
    assert conversor.VARIANTES["small0"].identificador == "beat-this-small-fp32-v1"
    assert conversor.VARIANTES["small0"].pacote == "beat-this-small"


def test_manifesto_da_variante():
    with tempfile.TemporaryDirectory() as pasta:
        manifesto = Path(pasta) / "final0.json"
        certo = {"variante": "final0", "arquivo": "final0.ckpt", "bytes": 5, "sha256": "ab" * 32, "origem": "https://exemplo", "licenca": "MIT"}
        manifesto.write_text(json.dumps(certo))
        a = conversor.ler_argumentos(["saida", "--musica", "x.mp3", "--variante", "final0", "--manifesto", str(manifesto)])
        assert (a.checkpoint, a.sha256, a.bytes) == (Path(pasta) / "final0.ckpt", "ab" * 32, 5)
        # cada variante na sua pasta: pacotes, metadados e referência não se misturam
        assert a.pasta == Path("saida") / "final0"
        assert conversor.VARIANTES["final0"].identificador != conversor.VARIANTES["small0"].identificador
        base = ["saida", "--musica", "x.mp3", "--variante", "final0"]
        recusa(lambda: conversor.ler_argumentos(base), "--manifesto")
        for troca, motivo in (({"variante": "small0"}, "small0"), ({"origem": ""}, "origem"), ({"licenca": None}, "licenca"), ({"sha256": "ab"}, "sha256"),
                              ({"bytes": 0}, "bytes")):
            manifesto.write_text(json.dumps({**certo, **troca}))
            recusa(lambda: conversor.ler_argumentos([*base, "--manifesto", str(manifesto)]), motivo)


def main():
    pedido = sys.argv[1] if len(sys.argv) > 1 else ""
    testes = [(n, f) for n, f in globals().items() if n.startswith("test_") and pedido in n]
    falhas = 0
    for nome, funcao in testes:
        try:
            funcao()
            print(f"ok    {nome}")
        except Exception:
            falhas += 1
            print(f"FALHA {nome}\n{traceback.format_exc()}")
    print(f"{len(testes) - falhas} de {len(testes)} testes passaram")
    sys.exit(1 if falhas or not testes else 0)


if __name__ == "__main__":
    main()
