"""Testes da saturação v3 (plano de 26/12/2026, tarefas C1 a C3). Sem pytest: o arquivo roda sozinho.

Uso (da raiz do repositório):
  tools/treino-bnns/.venv/bin/python -I tools/treino-bnns/test_v3.py [parte do nome de um teste]

Licença MIT.
"""

import hashlib
import json
import math
import sys
import tempfile
import time
import traceback
from pathlib import Path

import numpy as np
import soundfile
import torch

AQUI = Path(__file__).resolve().parent
sys.path.insert(0, str(AQUI))

from contrato import NIVEL_DE_ENTRADA_DBFS, TAXA  # noqa: E402
from dados_v3 import ErroDoPar, carregar, ler_pares  # noqa: E402
from avaliar_v3 import avaliar, medir  # noqa: E402

N = 2 * TAXA


def recusa(funcao, trecho):
    """A função tem de falhar com ErroDoPar, e a mensagem tem de dizer por quê."""
    try:
        funcao()
    except ErroDoPar as erro:
        assert trecho in str(erro), f"esperava '{trecho}' em '{erro}'"
        return
    raise AssertionError(f"esperava ErroDoPar com '{trecho}'")


def musica(semente=0, n=N):
    """Estéreo com ataques: ruído com decaimento a cada 0,25 s e um tom diferente em cada canal."""
    g = np.random.default_rng(semente)
    t = np.arange(n) / TAXA
    golpe = np.exp(-(t % 0.25) * 30) * g.standard_normal(n)
    esquerdo = 0.1 * golpe + 0.05 * np.sin(2 * np.pi * 220 * t)
    direito = 0.06 * golpe + 0.05 * np.sin(2 * np.pi * 330 * t) + 0.02 * g.standard_normal(n)
    return np.stack([esquerdo, direito]).astype(np.float32)


def saturar(x):
    return (np.tanh(3 * x) / 3).astype(np.float32)


class Bancada:
    """Uma pasta com áudios e o manifesto da frente."""

    def __init__(self, pasta):
        self.pasta = Path(pasta)
        self.pares, self.execucoes = [], {}

    def arquivo(self, nome, x, taxa=TAXA):
        caminho = self.pasta / nome
        soundfile.write(caminho, np.atleast_2d(x).T, taxa, subtype="FLOAT")
        dados = caminho.read_bytes()
        return {"caminho": nome, "bytes": len(dados), "sha256": hashlib.sha256(dados).hexdigest(), "taxa": taxa,
                "canais": int(np.atleast_2d(x).shape[0]), "duracao": np.atleast_2d(x).shape[1] / taxa}

    def par(self, id, entrada, saida, grupo=None, particao="validacao", atraso=0, ganhos=(0.0, 0.0), treino=True, avaliacao=True, **outros):
        self.pares.append({
            "id": id, "grupo": grupo or id, "particao": particao, "perfil": "fita", "drive": 0.5, "alvo": "real",
            "autorizacao": {"treino": treino, "avaliacao": avaliacao, "base": "gravação própria"},
            "processador": "gravador de teste", "configuracao": {"entrada": 5}, "atraso_amostras": atraso,
            "entrada": self.arquivo(f"{id}-entrada.wav", entrada) | {"ganho_db": ganhos[0]},
            "saida": self.arquivo(f"{id}-saida.wav", saida) | {"ganho_db": ganhos[1]}, **outros})

    def gravar(self):
        manifesto = self.pasta / "manifesto.json"
        manifesto.write_text(json.dumps({"versao": 1, "frente": "saturacao", "pares": self.pares, "execucoes": self.execucoes}))
        return manifesto

    def ler(self, particao="validacao"):
        return ler_pares(self.gravar(), particao)


def com_bancada(funcao):
    def teste():
        with tempfile.TemporaryDirectory() as pasta:
            funcao(Bancada(pasta))
    teste.__name__ = funcao.__name__
    return teste


# ---------- C1: os pares ----------


@com_bancada
def test_par_desalinhado(b):
    x = musica()
    y = saturar(x)
    atrasada = np.concatenate([np.zeros((2, 64), np.float32), y], axis=1)
    b.par("documentado", x, atrasada, atraso=64)
    b.par("calado", x, atrasada, atraso=0)
    b.par("errado", x, atrasada, atraso=50)
    pares = {p.id: p for p in b.ler()}
    entrada, alvo = carregar(pares["documentado"])
    # a latência sai do alvo, e sobra a interseção
    assert entrada.shape == alvo.shape == (2, N)
    assert np.array_equal(alvo.numpy(), y)
    recusa(lambda: carregar(pares["calado"]), "desalinhado")
    recusa(lambda: carregar(pares["errado"]), "desalinhado")


@com_bancada
def test_deriva(b):
    x = musica(n=4 * TAXA)
    # o relógio do gravador anda 0,02% mais devagar: 35 amostras em 4 s
    posicoes = np.arange(x.shape[1]) * (1 - 2e-4)
    y = np.stack([np.interp(posicoes, np.arange(x.shape[1]), c) for c in saturar(x)]).astype(np.float32)
    b.par("deriva", x, y)
    recusa(lambda: carregar(b.ler()[0]), "deriva")


@com_bancada
def test_origem_em_duas_particoes(b):
    x = musica()
    b.par("a", x, saturar(x), grupo="obra", particao="treino")
    b.par("b", x, saturar(x), grupo="obra", particao="teste")
    recusa(lambda: b.ler("treino"), "obra")


@com_bancada
def test_mesmo_audio_em_duas_particoes(b):
    x = musica()
    b.par("a", x, saturar(x), grupo="obra-1", particao="treino")
    b.par("b", x, saturar(x), grupo="obra-2", particao="teste")
    recusa(lambda: b.ler("treino"), "mesmo arquivo")


@com_bancada
def test_sem_autorizacao(b):
    x = musica()
    b.par("so-avaliacao", x, saturar(x), particao="treino", treino=False)
    b.par("so-treino", musica(1), saturar(musica(1)), particao="teste", avaliacao=False)
    b.par("livre", musica(2), saturar(musica(2)))
    recusa(lambda: b.ler("treino"), "so-avaliacao")
    recusa(lambda: b.ler("teste"), "so-treino")
    assert [p.id for p in b.ler("validacao")] == ["livre"]


@com_bancada
def test_ganho_comum(b):
    x = musica()
    y = saturar(x)
    meio = 10 ** (-6 / 20)
    b.par("comum", x * meio, y * meio, ganhos=(-6.0, -6.0))
    b.par("independente", musica(1), saturar(musica(1)) * 2, ganhos=(0.0, 6.0))
    z = musica(2)
    b.par("normalizado", z / np.abs(z).max(), saturar(z) / np.abs(saturar(z)).max())
    pares = {p.id: p for p in b.ler()}
    entrada, alvo = carregar(pares["comum"])
    # o nível do par fica como está
    assert np.array_equal(entrada.numpy(), (x * meio).astype(np.float32)) and np.array_equal(alvo.numpy(), (y * meio).astype(np.float32))
    # e a calibração leva o RMS dos dois canais juntos da entrada a −18 dBFS, como o motor faz com o bus
    rms = math.sqrt(float((entrada.double() ** 2).mean()))
    assert abs(20 * math.log10(rms * pares["comum"].calibracao(entrada)) - NIVEL_DE_ENTRADA_DBFS) < 1e-6
    recusa(lambda: carregar(pares["independente"]), "ganho")
    recusa(lambda: carregar(pares["normalizado"]), "ganho")


@com_bancada
def test_audio_recusado(b):
    x = musica()
    b.par("trocados", x, saturar(x)[::-1])
    estourada = saturar(musica(1)) * 20
    b.par("estourada", musica(1), np.clip(estourada, -1, 1))
    com_nan = saturar(musica(2))
    com_nan[0, 100] = np.nan
    b.par("nan", musica(2), com_nan)
    b.par("mono", musica(3), saturar(musica(3))[0])
    pares = {p.id: p for p in b.ler()}
    recusa(lambda: carregar(pares["trocados"]), "canais")
    recusa(lambda: carregar(pares["estourada"]), "satura")
    recusa(lambda: carregar(pares["nan"]), "finito")
    recusa(lambda: carregar(pares["mono"]), "canais")


@com_bancada
def test_manifesto_recusado(b):
    x = musica()
    b.par("a", x, saturar(x))
    b.pares[0]["saida"]["sha256"] = "0" * 64
    recusa(b.ler, "SHA-256")
    b.pares[0]["saida"]["caminho"] = "../fora.wav"
    recusa(b.ler, "caminho")


# ---------- C1: as medidas ----------


def test_copia_identica():
    x = torch.from_numpy(musica())
    medidas = medir(x.clone(), x)
    assert medidas["esr"] == 0
    for nome in ("espectral", "pico_db", "crista_db", "ataque_db", "lateral", "mono"):
        assert medidas[nome] == 0, (nome, medidas[nome])
    assert medidas["energia_espuria"] is None


def test_silencio():
    mudo = torch.zeros(2, N)
    medidas = medir(torch.full((2, N), 0.1), mudo)
    assert medidas["esr"] is None and medidas["espectral"] is None and medidas["pico_db"] is None
    assert abs(medidas["energia_espuria"] - 0.01) < 1e-6
    assert medir(mudo, mudo)["energia_espuria"] == 0


def test_medidas_conhecidas():
    x = torch.from_numpy(musica())
    metade = medir(0.5 * x, x)
    assert abs(metade["esr"] - 0.25) < 1e-6
    assert abs(metade["pico_db"] - 6.0206) < 1e-3 and metade["crista_db"] < 1e-4
    assert abs(metade["ataque_db"] - 6.0206) < 1e-3
    # estéreo que virou mono: a soma mono é a mesma, e toda a energia lateral sumiu
    centro = x.mean(0, keepdim=True).expand(2, -1)
    achatada = medir(centro, x)
    assert achatada["mono"] < 1e-6
    lateral = ((x[0] - x[1]) / 2).double().square().sum() * 2 / x.double().square().sum()
    assert abs(achatada["lateral"] - float(lateral)) < 1e-6


def test_ataque_borrado():
    x = torch.from_numpy(musica())
    nucleo = torch.ones(1, 1, 441) / 441
    borrada = torch.nn.functional.conv1d(x.unsqueeze(1), nucleo, padding=220).squeeze(1)
    assert medir(borrada, x)["ataque_db"] > 3


@com_bancada
def test_execucao(b):
    """Duas versões das mesmas origens: o relatório resume por versão e perfil e pareia os deltas por origem."""
    saidas = {"sat-bnns-v2": {}, "sat-bnns-v3": {}}
    for i, grupo in enumerate(["obra-1", "obra-1", "obra-2"]):
        x = musica(i)
        y = saturar(x)
        b.par(f"p{i}", x, y, grupo=grupo)
        saidas["sat-bnns-v2"][f"p{i}"] = b.arquivo(f"p{i}-v2.wav", 0.5 * y)
        saidas["sat-bnns-v3"][f"p{i}"] = b.arquivo(f"p{i}-v3.wav", 0.9 * y)
    b.execucoes["v2-contra-v3"] = {"controle": "sat-bnns-v2", "candidata": "sat-bnns-v3", "saidas": saidas}
    arquivo = avaliar(b.gravar(), "validacao", "v2-contra-v3")
    assert arquivo == b.pasta / "resultados" / "v2-contra-v3" / "relatorio.json"
    relatorio = json.loads(arquivo.read_text())
    resumo = relatorio["resumos"]["sat-bnns-v2"]["fita"]["esr"]
    assert abs(resumo["mediana"] - 0.25) < 1e-5 and resumo["medidos"] == resumo["total"] == 2  # duas origens, e não três pares
    assert abs(relatorio["deltas"]["fita"]["esr"]["mediana"] - (0.01 - 0.25)) < 1e-5
    assert relatorio["pares"]["p0"]["processador"] == "gravador de teste"
    recusa(lambda: avaliar(b.gravar(), "validacao", "v2-contra-v3"), "já existe")
    recusa(lambda: avaliar(b.gravar(), "teste", "v2-contra-v3"), "partição")
    recusa(lambda: avaliar(b.gravar(), "validacao", "outra"), "outra")
    del b.execucoes["v2-contra-v3"]["saidas"]["sat-bnns-v3"]["p1"]
    b.execucoes["incompleta"] = b.execucoes.pop("v2-contra-v3")
    recusa(lambda: avaliar(b.gravar(), "validacao", "incompleta"), "p1")


def main():
    filtro = sys.argv[1] if len(sys.argv) > 1 else ""
    testes = [(n, f) for n, f in list(globals().items()) if n.startswith("test_") and callable(f) and filtro in n]
    if not testes:
        sys.exit(f"nenhum teste com '{filtro}' no nome")
    falhas = 0
    for nome, funcao in testes:
        inicio = time.time()
        try:
            funcao()
            print(f"ok     {nome} ({time.time() - inicio:.1f} s)", flush=True)
        except Exception:
            falhas += 1
            print(f"FALHOU {nome}\n{traceback.format_exc()}", flush=True)
    print(f"{len(testes) - falhas} de {len(testes)} testes passaram")
    sys.exit(1 if falhas else 0)


if __name__ == "__main__":
    main()
