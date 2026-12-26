"""Os pares (entrada seca, saída processada) da saturação v3, lidos do manifesto local e conferidos antes de qualquer treino ou medida.

O material é local e autorizado, fora do git, em .stems/avaliacao-ml/saturacao/ (README.md, "Os pares da v3"). Um par só vale se a única
diferença entre os dois arquivos for o processamento: latência constante e documentada, o mesmo ganho nos dois, canais no lugar e nada estourado.

Licença MIT.
"""

import hashlib
import json
import math
import sys
from dataclasses import dataclass, field
from pathlib import Path

import numpy as np
import soundfile
import torch

sys.path.insert(0, str(Path(__file__).resolve().parent))

from cadeias import processar  # noqa: E402
from contrato import NIVEL_DE_ENTRADA_DBFS, PERFIS, TAXA  # noqa: E402

PARTICOES = ("treino", "validacao", "teste")
ALVOS = ("real", "simulado")

JANELAS = 8            # onde a latência é conferida, espalhadas pela música
JANELA = 16_384
BUSCA = 2048           # amostras para cada lado do atraso documentado
TOLERANCIA = 2         # o processamento pode deslocar o pico da correlação em uma ou duas amostras
PARTE_DO_PICO = 0.98   # num som periódico, o atraso certo empata com os outros: basta ele chegar perto do maior


class ErroDoPar(Exception):
    """O manifesto ou um par não serve, com o motivo."""


@dataclass(frozen=True)
class ParDeSaturacao:
    id: str
    origem: str
    particao: str
    perfil: str
    drive: float
    alvo: str
    entrada: Path
    saida: Path
    autorizado_treino: bool
    autorizado_avaliacao: bool
    processador: str
    configuracao: dict = field(hash=False)
    ganho_entrada_db: float = 0.0
    ganho_saida_db: float = 0.0
    atraso: int = 0

    @staticmethod
    def calibracao(entrada: torch.Tensor) -> float:
        """O ganho que leva o RMS da entrada (os canais juntos, como o motor mede o bus) ao nível do contrato. Vale igual para o alvo."""
        rms = math.sqrt(float(entrada.double().square().mean()))
        if rms <= 0:
            raise ErroDoPar("a entrada é muda: não há como calibrar o nível")
        return 10 ** (NIVEL_DE_ENTRADA_DBFS / 20) / rms


def sha256(arquivo):
    h = hashlib.sha256()
    with open(arquivo, "rb") as f:
        for pedaco in iter(lambda: f.read(1 << 20), b""):
            h.update(pedaco)
    return h.hexdigest()


def abrir_manifesto(manifesto):
    manifesto = Path(manifesto)
    conteudo = json.loads(manifesto.read_text())
    if conteudo.get("frente") != "saturacao" or conteudo.get("versao") != 1:
        raise ErroDoPar(f"{manifesto} não é o manifesto da frente saturacao, versão 1")
    return conteudo


def conferir_arquivo(pasta, item):
    """O caminho absoluto de um arquivo do manifesto, com o tamanho e o SHA-256 conferidos."""
    caminho = Path(item["caminho"])
    if caminho.is_absolute() or ".." in caminho.parts:
        raise ErroDoPar(f"caminho fora da pasta da frente: {caminho}")
    arquivo = Path(pasta) / caminho
    if not arquivo.is_file():
        raise ErroDoPar(f"{caminho} não existe")
    if arquivo.stat().st_size != item["bytes"] or sha256(arquivo) != item["sha256"].lower():
        raise ErroDoPar(f"{caminho}: o tamanho ou o SHA-256 não confere")
    return arquivo


def ler_pares(manifesto: Path, particao: str) -> list[ParDeSaturacao]:
    """Os pares de uma partição. O manifesto inteiro é conferido antes: uma origem, ou um mesmo arquivo, nunca fica em duas partições."""
    if particao not in PARTICOES:
        raise ErroDoPar(f"partição desconhecida: {particao}")
    pasta = Path(manifesto).parent
    origens, arquivos, ids, pares = {}, {}, set(), []
    for item in abrir_manifesto(manifesto)["pares"]:
        nome = item["id"]
        if nome in ids:
            raise ErroDoPar(f"ID repetido: {nome}")
        ids.add(nome)
        if item["particao"] not in PARTICOES or item["perfil"] not in PERFIS or item["alvo"] not in ALVOS or not 0 <= item["drive"] <= 1:
            raise ErroDoPar(f"{nome}: partição, perfil, alvo ou drive fora do contrato")
        if origens.setdefault(item["grupo"], item["particao"]) != item["particao"]:
            raise ErroDoPar(f"a origem {item['grupo']} está em duas partições")
        for lado in ("entrada", "saida"):
            if arquivos.setdefault(item[lado]["sha256"].lower(), item["particao"]) != item["particao"]:
                raise ErroDoPar(f"{nome}: o mesmo arquivo de {lado} está em duas partições")
        if item["particao"] != particao:
            continue
        autorizacao = item["autorizacao"]
        if not autorizacao["treino" if particao == "treino" else "avaliacao"] or not autorizacao.get("base", "").strip():
            raise ErroDoPar(f"{nome}: sem autorização para {particao}")
        pares.append(ParDeSaturacao(
            id=nome, origem=item["grupo"], particao=particao, perfil=item["perfil"], drive=float(item["drive"]), alvo=item["alvo"],
            entrada=conferir_arquivo(pasta, item["entrada"]), saida=conferir_arquivo(pasta, item["saida"]),
            autorizado_treino=autorizacao["treino"], autorizado_avaliacao=autorizacao["avaliacao"],
            processador=item["processador"], configuracao=item["configuracao"], ganho_entrada_db=float(item["entrada"].get("ganho_db", 0)),
            ganho_saida_db=float(item["saida"].get("ganho_db", 0)), atraso=int(item["atraso_amostras"])))
    return pares


def abrir_audio(arquivo):
    """[2, n] em float32, a 44.100 Hz, finito e sem topo achatado."""
    x, taxa = soundfile.read(str(arquivo), dtype="float32", always_2d=True)
    nome = Path(arquivo).name
    if taxa != TAXA:
        raise ErroDoPar(f"{nome}: {taxa} Hz no lugar de {TAXA}")
    if x.shape[1] != 2:
        raise ErroDoPar(f"{nome}: {x.shape[1]} canais no lugar de 2")
    if not np.isfinite(x).all():
        raise ErroDoPar(f"{nome}: há valor não finito")
    topo = (np.abs(x) >= 0.99) & (x == np.roll(x, 1, axis=0))
    topo[0] = False
    if (topo[1:] & topo[:-1]).any():  # três amostras iguais seguidas no teto
        raise ErroDoPar(f"{nome}: a gravação satura no digital")
    return x.T


def _pre_enfase(x):
    return np.diff(x.astype(np.float64), axis=-1, prepend=0)


def _mono(x):
    soma = x.sum(0)
    return soma if (soma**2).sum() > 0.01 * (x**2).sum() else x[0]


def _conferir_atraso(entrada, saida, atraso):
    """Em cada janela com sinal, o atraso documentado tem de ser o da correlação. Um erro igual em todas é latência; um que muda é deriva."""
    e, s = _pre_enfase(_mono(entrada)), _pre_enfase(_mono(saida))
    # a saída, com folga dos dois lados, no tempo da entrada
    s = np.concatenate([np.zeros(BUSCA + max(0, -atraso)), s, np.zeros(BUSCA + JANELA)])[max(0, atraso):]
    n = min(len(e), len(s) - 2 * BUSCA)
    if n < JANELA:
        raise ErroDoPar("o par é curto demais para conferir a latência")
    piso = 1e-4 * np.mean(e[:n] ** 2)
    desvios, conferem = [], []
    for inicio in np.linspace(0, n - JANELA, JANELAS).astype(int):
        a, b = e[inicio : inicio + JANELA], s[inicio : inicio + JANELA + 2 * BUSCA]
        if np.mean(a**2) <= piso or not b.any():
            continue
        tamanho = 2 * len(b)
        cruzada = np.fft.irfft(np.fft.rfft(b, tamanho) * np.conj(np.fft.rfft(a, tamanho)), tamanho)[: 2 * BUSCA + 1]
        soma = np.concatenate([[0.0], np.cumsum(b**2)])
        energia = soma[JANELA:] - soma[:-JANELA]
        correlacao = cruzada / np.sqrt(np.maximum(energia * np.sum(a**2), 1e-30))
        pico = int(np.argmax(correlacao))
        if correlacao[pico] < 0.1:
            raise ErroDoPar("a entrada e a saída não se correspondem")
        desvios.append(pico - BUSCA)
        conferem.append(correlacao[BUSCA - TOLERANCIA : BUSCA + TOLERANCIA + 1].max() >= PARTE_DO_PICO * correlacao[pico])
    if not desvios:
        raise ErroDoPar("não há sinal para conferir a latência")
    if all(conferem):
        return
    if max(desvios) - min(desvios) <= 2 * TOLERANCIA:
        raise ErroDoPar(f"par desalinhado: o atraso documentado é {atraso} e o medido, {atraso + int(np.median(desvios))} amostras")
    raise ErroDoPar(f"há deriva entre a entrada e a saída: o atraso muda de {min(desvios)} a {max(desvios)} amostras ao longo da música")


def _conferir_canais(entrada, saida):
    e, s = _pre_enfase(entrada), _pre_enfase(saida)
    c = (e @ s.T) / np.sqrt(np.maximum(np.outer((e**2).sum(1), (s**2).sum(1)), 1e-30))
    if c[0, 1] + c[1, 0] > c[0, 0] + c[1, 1] + 0.01:
        raise ErroDoPar("os canais da saída estão trocados")


def _conferir_ganho(par, entrada, saida):
    if par.ganho_entrada_db != par.ganho_saida_db:
        raise ErroDoPar(f"ganho independente: {par.ganho_entrada_db} dB na entrada e {par.ganho_saida_db} dB na saída")
    if np.array_equal(entrada, saida):
        return
    # cada arquivo normalizado pelo próprio pico: os picos empatam, mas o sinal mudou de nível
    picos = 20 * np.log10(max(np.abs(entrada).max(), 1e-9) / max(np.abs(saida).max(), 1e-9))
    linear = float((entrada.astype(np.float64) * saida).sum() / max((entrada.astype(np.float64) ** 2).sum(), 1e-30))
    if abs(picos) < 0.01 and abs(20 * np.log10(max(abs(linear), 1e-9))) > 0.5:
        raise ErroDoPar("ganho independente: os dois arquivos parecem normalizados pelo próprio pico")


def _intersecao(par, x, lado, n=None):
    inicio = max(0, par.atraso) if lado == "saida" else max(0, -par.atraso)
    return x[:, inicio:] if n is None else x[:, inicio : inicio + n]


def carregar(par: ParDeSaturacao):
    """(entrada, alvo), [2, n] em float32, alinhados pela latência documentada, com o nível que têm no disco."""
    try:
        entrada, saida = abrir_audio(par.entrada), abrir_audio(par.saida)
        _conferir_atraso(entrada, saida, par.atraso)
        entrada, saida = _intersecao(par, entrada, "entrada"), _intersecao(par, saida, "saida")
        n = min(entrada.shape[1], saida.shape[1])
        entrada, saida = entrada[:, :n], saida[:, :n]
        _conferir_canais(entrada, saida)
        _conferir_ganho(par, entrada, saida)
    except ErroDoPar as erro:
        raise ErroDoPar(f"{par.id}: {erro}") from None
    return torch.from_numpy(entrada.copy()), torch.from_numpy(saida.copy())


def carregar_resultado(par: ParDeSaturacao, arquivo: Path, n: int):
    """A saída de um modelo para a entrada do par, no mesmo recorte que `carregar` devolve."""
    x = abrir_audio(arquivo)
    recorte = _intersecao(par, x, "entrada", n)
    if recorte.shape[1] != n:
        raise ErroDoPar(f"{par.id}: a saída {Path(arquivo).name} é mais curta que a entrada")
    return torch.from_numpy(recorte.copy())


class Trechos:
    """Trechos mono sorteados dos pares de um perfil, no nível do contrato. A semente fixa os trechos: com o alvo `real` ou `simulado` (a cadeia de
    cadeias.py sobre a mesma entrada), as entradas e os drives são os mesmos, e só o alvo muda."""

    def __init__(self, pares, perfil, alvo, n, quantos, semente):
        self.n = n
        self.canais = []  # (entrada, alvo, drive), um por canal de cada par
        for par in pares:
            if par.perfil != perfil:
                continue
            if alvo == "real" and par.alvo != "real":
                raise ErroDoPar(f"{par.id}: o alvo é simulado e o ensaio pede alvos reais")
            entrada, saida = carregar(par)
            if entrada.shape[1] < n:
                raise ErroDoPar(f"{par.id}: {entrada.shape[1]} amostras não cobrem um trecho de {n}")
            ganho = par.calibracao(entrada)
            entrada = entrada * ganho
            if alvo == "simulado":
                saida = torch.from_numpy(np.stack([processar(perfil, canal, par.drive) for canal in entrada.numpy()]))
            else:
                saida = saida * ganho
            self.canais += [(entrada[c], saida[c], par.drive) for c in range(2)]
        if not self.canais:
            raise ErroDoPar(f"não há pares do perfil {perfil}")
        gerador = np.random.default_rng(semente)
        self.sorteio = []
        for _ in range(quantos):
            qual = int(gerador.integers(len(self.canais)))
            self.sorteio.append((qual, int(gerador.integers(len(self.canais[qual][0]) - n + 1))))

    def __len__(self):
        return len(self.sorteio)

    def lote(self, indices):
        """(entrada [B, 1, n], alvo [B, 1, n], drive [B, 1, 1])."""
        escolhidos = [self.sorteio[int(i)] for i in indices]
        x, y = (torch.stack([self.canais[q][lado][inicio : inicio + self.n] for q, inicio in escolhidos]).unsqueeze(1) for lado in (0, 1))
        return x, y, torch.tensor([self.canais[q][2] for q, _ in escolhidos], dtype=torch.float32).reshape(-1, 1, 1)
