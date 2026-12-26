"""Mede as saídas já processadas de uma ou duas versões da saturação contra os alvos do manifesto e grava o relatório da execução.

Uso (da raiz do repositório):
  tools/treino-bnns/.venv/bin/python -I tools/treino-bnns/avaliar_v3.py --pares .stems/avaliacao-ml/saturacao/manifesto.json \
      --particao validacao --execucao controle-v2
A partição de teste é reservada: só depois de congelar a candidata.

Licença MIT.
"""

import argparse
import json
import math
import platform
import subprocess
import sys
from collections import defaultdict
from pathlib import Path

import numpy as np
import torch

AQUI = Path(__file__).resolve().parent
sys.path.insert(0, str(AQUI))

from contrato import TAXA  # noqa: E402
from dados_v3 import ErroDoPar, abrir_manifesto, carregar, carregar_resultado, conferir_arquivo, ler_pares, sha256  # noqa: E402
from treinar import stft_multirresolucao  # noqa: E402

QUADRO = TAXA // 200     # 5 ms, para os ataques
SUBIDA_DB = 6.0          # um ataque sobe isto sobre a média dos quatro quadros de antes
FAIXA_DO_ATAQUE_DB = 40  # e fica até isto abaixo do quadro mais forte
SILENCIO = 1e-12         # potência média: −120 dBFS


def _db(x):
    return 10 * math.log10(max(x, 1e-18))


def _quadros_db(x):
    n = x.shape[-1] // QUADRO * QUADRO
    energia = x[:, :n].reshape(x.shape[0], -1, QUADRO).square().mean((0, 2))
    return 10 * torch.log10(energia.clamp_min(1e-18))


def _erro_de_ataque(saida, alvo):
    """A mediana, em dB, da diferença de nível nos quadros em que o alvo ataca. Nula sem ataques."""
    a, s = _quadros_db(alvo), _quadros_db(saida)
    if len(a) < 5:
        return None
    antes = a.unfold(0, 4, 1).mean(-1)[:-1]
    ataques = (a[4:] - antes >= SUBIDA_DB) & (a[4:] >= a.max() - FAIXA_DO_ATAQUE_DB)
    return float((s[4:] - a[4:])[ataques].abs().median()) if ataques.any() else None


def medir(saida: torch.Tensor, alvo: torch.Tensor) -> dict[str, float | None]:
    """As medidas de um par, [canais, n]. Todas são erros: zero é igual ao alvo. Com o alvo mudo, só a energia espúria existe."""
    if saida.shape != alvo.shape:
        raise ErroDoPar(f"saída {tuple(saida.shape)} e alvo {tuple(alvo.shape)} com formas diferentes")
    s, a = saida.double(), alvo.double()
    if not (torch.isfinite(s).all() and torch.isfinite(a).all()):
        raise ErroDoPar("há valor não finito na saída ou no alvo")
    medidas = dict.fromkeys(("esr", "espectral", "pico_db", "crista_db", "ataque_db", "lateral", "mono", "energia_espuria"))
    if float(a.square().mean()) <= SILENCIO:
        medidas["energia_espuria"] = float(s.square().mean())
        return medidas
    energia = float(a.square().sum())
    pico_s, pico_a = (_db(float(x.abs().max()) ** 2) for x in (s, a))
    medidas["esr"] = float((a - s).square().sum()) / energia
    medidas["espectral"] = float(stft_multirresolucao(a, s))
    medidas["pico_db"] = abs(pico_s - pico_a)
    medidas["crista_db"] = abs((pico_s - _db(float(s.square().mean()))) - (pico_a - _db(float(a.square().mean()))))
    medidas["ataque_db"] = _erro_de_ataque(s, a)
    if a.shape[0] == 2:
        def parte(x, sinal):
            return float((x[0] + sinal * x[1]).square().sum()) / 2

        medidas["lateral"] = abs(parte(s, -1) - parte(a, -1)) / energia
        medidas["mono"] = abs(parte(s, 1) - parte(a, 1)) / energia
    return medidas


def _resumo(por_origem, total):
    """Mediana, P90 e pior caso entre as origens: os trechos e os drives da mesma origem contam uma vez."""
    valores = [float(np.median(v)) for v in por_origem.values() if v]
    if not valores:
        return {"medidos": 0, "total": total}
    return {"mediana": float(np.median(valores)), "p90": float(np.percentile(valores, 90)), "pior": max(valores),
            "medidos": len(valores), "total": total}


def _resumir(linhas):
    """`linhas`: (perfil, origem, {medida: valor ou None}). Devolve {perfil: {medida: resumo}}."""
    grupos = defaultdict(lambda: defaultdict(lambda: defaultdict(list)))
    for perfil, origem, medidas in linhas:
        for nome, valor in medidas.items():
            grupos[perfil][nome][origem] += [] if valor is None else [valor]
    return {perfil: {nome: _resumo(origens, len(origens)) for nome, origens in nomes.items()} for perfil, nomes in grupos.items()}


def _codigo():
    def git(*argumentos):
        r = subprocess.run(["/usr/bin/git", "-C", str(AQUI), *argumentos], capture_output=True, text=True)
        return r.stdout.strip() if r.returncode == 0 else "desconhecido"

    return {"commit": git("rev-parse", "HEAD"), "alterado": bool(git("status", "--porcelain", "--", str(AQUI)))}


def avaliar(manifesto: Path, particao: str, execucao: str) -> Path:
    if particao not in ("validacao", "teste"):
        raise ErroDoPar(f"a partição {particao} não é de avaliação")
    manifesto = Path(manifesto)
    pares = ler_pares(manifesto, particao)
    if not pares:
        raise ErroDoPar(f"a partição {particao} não tem pares")
    descricao = abrir_manifesto(manifesto).get("execucoes", {}).get(execucao)
    if descricao is None:
        raise ErroDoPar(f"o manifesto não tem a execução {execucao}")
    controle, candidata, saidas = descricao["controle"], descricao.get("candidata"), descricao["saidas"]
    versoes = [controle] + ([candidata] if candidata else [])
    ids = {par.id for par in pares}
    for versao in versoes:
        if diferenca := ids ^ set(saidas.get(versao, {})):
            raise ErroDoPar(f"{execucao}: as saídas de {versao} não são as dos pares da partição ({', '.join(sorted(diferenca))})")
    destino = manifesto.parent / "resultados" / execucao / "relatorio.json"
    if destino.exists():
        raise ErroDoPar(f"a execução {execucao} já existe em {destino}")

    linhas, deltas, detalhes = {v: [] for v in versoes}, [], {}
    for par in pares:
        entrada, alvo = carregar(par)
        medidas = {}
        for versao in versoes:
            arquivo = conferir_arquivo(manifesto.parent, saidas[versao][par.id])
            medidas[versao] = medir(carregar_resultado(par, arquivo, alvo.shape[1]), alvo)
            linhas[versao].append((par.perfil, par.origem, medidas[versao]))
        if candidata:
            c, k = medidas[controle], medidas[candidata]
            deltas.append((par.perfil, par.origem, {m: None if c[m] is None or k[m] is None else k[m] - c[m] for m in c}))
        detalhes[par.id] = {
            "origem": par.origem, "perfil": par.perfil, "drive": par.drive, "alvo": par.alvo, "processador": par.processador,
            "configuracao": par.configuracao, "atraso_amostras": par.atraso, "ganho_comum_db": par.ganho_entrada_db,
            "calibracao": par.calibracao(entrada), "medidas": medidas,
            "arquivos": {"alvo": str(par.saida.relative_to(manifesto.parent)), **{v: saidas[v][par.id]["caminho"] for v in versoes}}}
    relatorio = {
        "frente": "saturacao", "execucao": execucao, "particao": particao, "controle": controle, "candidata": candidata,
        "manifesto_sha256": sha256(manifesto), "codigo": _codigo(), "maquina": platform.platform(),
        "resumos": {v: _resumir(linhas[v]) for v in versoes}, "deltas": _resumir(deltas), "pares": detalhes}
    texto = json.dumps(relatorio, ensure_ascii=False, indent=2, allow_nan=False)
    destino.parent.mkdir(parents=True, exist_ok=True)
    destino.write_text(texto + "\n")
    return destino


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--pares", type=Path, required=True, help="o manifesto.json da frente saturacao")
    p.add_argument("--particao", choices=("validacao", "teste"), required=True)
    p.add_argument("--execucao", required=True, help="a entrada de `execucoes` no manifesto")
    args = p.parse_args()
    try:
        print(avaliar(args.pares, args.particao, args.execucao))
    except (ErroDoPar, FileNotFoundError) as erro:
        sys.exit(str(erro))


if __name__ == "__main__":
    main()
