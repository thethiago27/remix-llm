"""Treina o `espacial-atmos-v1` (tarefa 48.5; o treino de verdade é a parada 48.6): AdamW (lr 1e-3, decaimento cosseno pelo tempo), lotes de
músicas sintéticas (dados.py) com padding e máscara, as 6 perdas de perdas.py e, com `--adm-ref`, a supervisão pelos ADM editados no Logic
(adm_ref.py, `L_sup` com peso 3).

No fim, compara o modelo ao palco determinístico do app (fallback.py, a mesma régua do `atmos.json`) em músicas de validação nunca vistas:
o desmascaramento vocal médio (maior é melhor), o desequilíbrio L/R médio (menor é melhor), os termos da perda, e a resposta aos três
controles (abrir a `abertura` abre o spread, subir a `altura` sobe o z, subir o `movimento` move mais).

Uso (do repositório):
  tools/treino-bnns/.venv/bin/python -I tools/treino-espacial/treinar.py --minutos 12
  tools/treino-bnns/.venv/bin/python -I tools/treino-espacial/treinar.py --minutos 12 --adm-ref ~/Music/RemixStudio/renders/power-trip

O ponto sai em tools/treino-espacial/saida/pontos/espacial-atmos-v1.pt e o relatório em saida/avaliacao.json; exportar.py o converte.

Licença MIT.
"""

import argparse
import json
import math
import random
import sys
import time
from pathlib import Path

import numpy as np
import torch

AQUI = Path(__file__).resolve().parent
sys.path.insert(0, str(AQUI))

import perdas  # noqa: E402
from contrato_espacial import objetos_da_saida  # noqa: E402
from dados import conjunto  # noqa: E402
from fallback import dirigir_fallback, guardar, metricas  # noqa: E402
from modelo import CrossStemSpatialTransformer, parametros  # noqa: E402

NOME = "espacial-atmos-v1"


def lote(amostras, dispositivo, recorte=None, rng=None):
    """As amostras (entrada [9, T, 24], condicao [T, 4], ... ) com padding até o maior T, a máscara e, se houver, os alvos do ADM."""
    if recorte and rng is not None:
        cortadas = []
        for a in amostras:
            t = a[0].shape[1]
            if t > recorte:
                i = rng.randrange(t - recorte + 1)
                a = (a[0][:, i:i + recorte], a[1][i:i + recorte]) + tuple(x[:, i:i + recorte] if x.ndim > 1 and x.shape[1] == t else x
                                                                            for x in a[2:])
            cortadas.append(a)
        amostras = cortadas
    t_maior = max(a[0].shape[1] for a in amostras)
    b = len(amostras)
    entrada = np.zeros((b, 9, t_maior, 24), dtype=np.float32)
    condicao = np.zeros((b, t_maior, 4), dtype=np.float32)
    mascara = np.zeros((b, t_maior), dtype=np.float32)
    supervisao = len(amostras[0]) == 5
    alvo = np.zeros((b, 12, t_maior, 4), dtype=np.float32) if supervisao else None
    validos = np.zeros((b, 12), dtype=np.float32) if supervisao else None
    for k, a in enumerate(amostras):
        t = a[0].shape[1]
        entrada[k, :, :t] = a[0]
        condicao[k, :t] = a[1]
        mascara[k, :t] = 1
        if supervisao:
            alvo[k, :, :t] = a[3]
            validos[k] = a[4]
    para = lambda x: None if x is None else torch.from_numpy(x).to(dispositivo)  # noqa: E731
    return para(entrada), para(condicao), para(mascara), para(alvo), para(validos)


@torch.no_grad()
def prever(modelo, entrada, condicao):
    """A saída [6, T, 5] do modelo (no CPU, em float32) para uma música."""
    e = torch.from_numpy(entrada)[None]
    c = torch.from_numpy(condicao)[None]
    return modelo(e, c, torch.ones(1, entrada.shape[1]))[0].numpy()


def avaliar(modelo, validacao):
    """O modelo contra o palco determinístico, nas métricas do `atmos.json` (depois da guarda) e nos termos da perda."""
    modelo = modelo.to("cpu").eval()
    resultado = {}
    for nome, diretor in (("modelo", lambda e, c: prever(modelo, e, c)), ("fallback", dirigir_fallback)):
        desmascaramento, desequilibrio, termos = [], [], {}
        for entrada, condicao, energia in validacao:
            saida = diretor(entrada, condicao)
            voz = energia[2] > -36
            m = metricas(entrada, guardar(objetos_da_saida(saida), entrada, condicao, voz), voz)
            if m["desmascaramento_vocal_medio"] is not None:
                desmascaramento.append(m["desmascaramento_vocal_medio"])
            desequilibrio.append(m["desequilibrio_lr_medio"])
            _, t = perdas.total(torch.from_numpy(np.asarray(saida, dtype=np.float32))[None], torch.from_numpy(entrada)[None],
                                torch.from_numpy(condicao)[None], torch.ones(1, entrada.shape[1]))
            for k, v in t.items():
                termos.setdefault(k, []).append(v)
        resultado[nome] = {"desmascaramento_vocal_medio": float(np.mean(desmascaramento)), "desequilibrio_lr_medio": float(np.mean(desequilibrio)),
                           "perdas": {k: float(np.mean(v)) for k, v in termos.items()}}
    # a resposta aos controles: o mesmo valor em todas as batidas, baixo e alto, e a grandeza que deve subir
    resposta = {}
    for controle, indice, grandeza in (("abertura", 0, lambda s: s[:, :, 1].mean()), ("altura", 2, lambda s: s[:, :, 3].mean()),
                                       ("movimento", 1, lambda s: np.abs(np.diff(s[:, :, 0], axis=1)).mean())):
        sobe = []
        for entrada, condicao, _ in validacao[:32]:
            valores = []
            for v in (0.2, 0.8):
                c = condicao.copy()
                c[:, indice] = v
                valores.append(float(grandeza(prever(modelo, entrada, c))))
            sobe.append(valores[1] > valores[0])
        resposta[controle] = float(np.mean(sobe))
    resultado["resposta_aos_controles"] = resposta
    return resultado


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--minutos", type=float, default=12.0, help="o orçamento de tempo do treino (o cosseno do lr acompanha)")
    p.add_argument("--musicas", type=int, default=768, help="músicas sintéticas de treino (geradas uma vez, em cache)")
    p.add_argument("--validacao", type=int, default=64)
    p.add_argument("--lote", type=int, default=16)
    p.add_argument("--recorte", type=int, default=96, help="o maior trecho de uma música num lote, em batidas")
    p.add_argument("--semente", type=int, default=48)
    p.add_argument("--adm-ref", type=Path, action="append", default=[], help="uma pasta de renders com ADM editado (repetível)")
    p.add_argument("--peso", action="append", default=[], metavar="NOME=VALOR",
                   help="troca o peso de uma perda (unmask, balance, gravity, arc, smooth, prior, sup); repetível")
    p.add_argument("--dispositivo", default="auto", help="auto, mps ou cpu")
    p.add_argument("--saida", type=Path, default=AQUI / "saida")
    args = p.parse_args()
    pesos = dict(perdas.PESOS)
    for item in args.peso:
        nome, _, valor = item.partition("=")
        if nome not in pesos:
            p.error(f"--peso {item}: não há perda {nome}")
        pesos[nome] = float(valor)

    random.seed(args.semente)
    np.random.seed(args.semente)
    torch.manual_seed(args.semente)
    rng = random.Random(args.semente)
    dispositivo = torch.device("mps" if args.dispositivo == "auto" and torch.backends.mps.is_available() else
                               "cpu" if args.dispositivo == "auto" else args.dispositivo)

    t0 = time.time()
    treino = conjunto(args.saida / "dados", args.musicas, args.semente)
    validacao = conjunto(args.saida / "dados", args.validacao, args.semente + 1)
    print(f"{len(treino)} músicas de treino e {len(validacao)} de validação em {time.time() - t0:.0f} s; dispositivo {dispositivo}")
    referencias = []
    if args.adm_ref:
        from adm_ref import carregar
        for pasta in args.adm_ref:
            referencias += carregar(pasta)
        print(f"{len(referencias)} renders com ADM editado para o L_sup")

    modelo = CrossStemSpatialTransformer().to(dispositivo)
    print(f"{parametros(modelo)} parâmetros; pesos " + ", ".join(f"{k} {v:g}" for k, v in pesos.items()))
    otimizador = torch.optim.AdamW(modelo.parameters(), lr=1e-3, weight_decay=1e-4)
    orcamento = args.minutos * 60
    inicio = time.time()
    passo, ultimo_registro, media = 0, inicio, {}
    while (decorrido := time.time() - inicio) < orcamento:
        for grupo in otimizador.param_groups:
            grupo["lr"] = 1e-3 * 0.5 * (1 + math.cos(math.pi * decorrido / orcamento))
        supervisionado = referencias and passo % 4 == 3
        amostras = rng.sample(referencias, min(len(referencias), args.lote)) if supervisionado else rng.sample(treino, args.lote)
        entrada, condicao, mascara, alvo, validos = lote(amostras, dispositivo, args.recorte, rng)
        modelo.train()
        saida = modelo(entrada, condicao, mascara)
        soma, termos = perdas.total(saida, entrada, condicao, mascara, alvo, validos, pesos)
        otimizador.zero_grad(set_to_none=True)
        soma.backward()
        torch.nn.utils.clip_grad_norm_(modelo.parameters(), 1.0)
        otimizador.step()
        passo += 1
        for k, v in list(termos.items()) + [("total", float(soma.detach()))]:
            media[k] = v if k not in media else 0.98 * media[k] + 0.02 * v
        if time.time() - ultimo_registro > 20:
            ultimo_registro = time.time()
            print(f"{decorrido / 60:5.1f} min, passo {passo}: " + ", ".join(f"{k} {v:.4f}" for k, v in media.items()), flush=True)

    avaliacao = avaliar(modelo, validacao)
    avaliacao.update({"pesos": pesos, "passos": passo, "minutos": args.minutos, "musicas": len(treino), "adm_ref": len(referencias),
                      "parametros": parametros(modelo)})
    (args.saida / "pontos").mkdir(parents=True, exist_ok=True)
    ponto = args.saida / "pontos" / f"{NOME}.pt"
    torch.save({"arquitetura": modelo.arquitetura, "pesos": modelo.state_dict(), "avaliacao": avaliacao}, ponto)
    (args.saida / "avaliacao.json").write_text(json.dumps(avaliacao, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")
    m, f = avaliacao["modelo"], avaliacao["fallback"]
    print(f"desmascaramento vocal médio: modelo {m['desmascaramento_vocal_medio']:.4f}, fallback {f['desmascaramento_vocal_medio']:.4f}")
    print(f"desequilíbrio L/R médio: modelo {m['desequilibrio_lr_medio']:.4f}, fallback {f['desequilibrio_lr_medio']:.4f}")
    print("resposta aos controles (fração das músicas em que sobe): " + ", ".join(f"{k} {v:.2f}" for k, v in avaliacao["resposta_aos_controles"].items()))
    print(f"ponto em {ponto}")


if __name__ == "__main__":
    main()
