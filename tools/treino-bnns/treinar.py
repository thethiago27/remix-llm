"""Treina os perfis da F-SAT-NEURAL (calor, fita e clube) contra as cadeias de referência, com a loss híbrida ESR (com pré-ênfase) +
multi-resolution STFT, e grava em saida/pontos/<perfil>.pt o melhor ponto na validação. O tempo de cada perfil tem teto (`--minutos`).

Uso (do repositório):
  tools/treino-bnns/.venv/bin/python -I tools/treino-bnns/treinar.py [--perfis calor fita clube] [--minutos 25] [--musica <pasta de WAVs>]
Depois: exportar.py --pontos tools/treino-bnns/saida/pontos

Licença MIT.
"""

import argparse
import math
import sys
import time
from pathlib import Path

import numpy as np
import torch

AQUI = Path(__file__).resolve().parent
sys.path.insert(0, str(AQUI))

from contrato import PERFIS  # noqa: E402
from dados import conjunto  # noqa: E402
from modelo import TCNDeSaturacao  # noqa: E402

TRECHO = 8192  # amostras por exemplo: o modelo aquece nas primeiras 512 (a loss não as conta)
AQUECIMENTO = 512


def pre_enfase(x):
    return x[..., 1:] - 0.85 * x[..., :-1]


def esr(alvo, saida):
    a, s = pre_enfase(alvo), pre_enfase(saida)
    return ((a - s) ** 2).sum(-1).mean() / ((a**2).sum(-1).mean() + 1e-8)


def stft_multirresolucao(alvo, saida, tamanhos=(256, 1024, 4096)):
    total = 0.0
    for n in tamanhos:
        janela = torch.hann_window(n, device=alvo.device)
        A = torch.stft(alvo.reshape(-1, alvo.shape[-1]), n, n // 4, window=janela, return_complex=True).abs()
        S = torch.stft(saida.reshape(-1, saida.shape[-1]), n, n // 4, window=janela, return_complex=True).abs()
        convergencia = torch.linalg.norm(A - S) / (torch.linalg.norm(A) + 1e-8)
        log = (torch.log(A + 1e-5) - torch.log(S + 1e-5)).abs().mean()
        total = total + convergencia + log
    return total / len(tamanhos)


def treinar(perfil, args, dispositivo):
    inicio = time.time()
    print(f"[{perfil}] gerando {args.exemplos} pares de {TRECHO} amostras...", flush=True)
    x, y, drive = conjunto(perfil, args.exemplos, TRECHO, semente=1000 * PERFIS.index(perfil), musica=args.musica, processos=args.processos)
    validacao = max(16, args.exemplos // 10)
    xt, yt, dt = (torch.from_numpy(v) for v in (x, y, drive))
    print(f"[{perfil}] dados prontos em {time.time() - inicio:.0f} s", flush=True)

    torch.manual_seed(PERFIS.index(perfil))
    arquitetura = dict(canais=args.canais)
    modelo = TCNDeSaturacao(**arquitetura).to(dispositivo)
    otimizador = torch.optim.Adam(modelo.parameters(), lr=args.lr)
    agenda = torch.optim.lr_scheduler.LambdaLR(otimizador, lambda p: 0.5 * (1 + math.cos(math.pi * min(p / args.passos, 1.0))) * 0.99 + 0.01)
    melhor, melhores_pesos, passo = float("inf"), None, 0
    teto = time.time() + 60 * args.minutos

    def avaliar():
        modelo.eval()
        with torch.no_grad():
            erros = []
            for i in range(0, validacao, args.lote):
                xv = xt[i:i + args.lote].unsqueeze(1).to(dispositivo)
                yv = yt[i:i + args.lote].unsqueeze(1).to(dispositivo)
                dv = dt[i:i + args.lote].reshape(-1, 1, 1).to(dispositivo)
                erros.append(esr(yv[..., AQUECIMENTO:], modelo(xv, dv)[..., AQUECIMENTO:]).item())
        modelo.train()
        return float(np.mean(erros))

    gerador = torch.Generator().manual_seed(7)
    while passo < args.passos and time.time() < teto:
        indices = torch.randint(validacao, args.exemplos, (args.lote,), generator=gerador)
        xb = xt[indices].unsqueeze(1).to(dispositivo)
        yb = yt[indices].unsqueeze(1).to(dispositivo)
        db = dt[indices].reshape(-1, 1, 1).to(dispositivo)
        saida = modelo(xb, db)[..., AQUECIMENTO:]
        alvo = yb[..., AQUECIMENTO:]
        perda = esr(alvo, saida) + 0.5 * stft_multirresolucao(alvo, saida)
        otimizador.zero_grad()
        perda.backward()
        torch.nn.utils.clip_grad_norm_(modelo.parameters(), 1.0)
        otimizador.step()
        agenda.step()
        passo += 1
        if passo % args.avaliar == 0 or passo == args.passos:
            erro = avaliar()
            if erro < melhor:
                melhor = erro
                melhores_pesos = {k: v.detach().cpu().clone() for k, v in modelo.state_dict().items()}
            print(f"[{perfil}] passo {passo}: perda {perda.item():.4f}, ESR de validação {erro:.4f} (melhor {melhor:.4f}), "
                  f"{(time.time() - inicio) / 60:.1f} min", flush=True)
    if melhores_pesos is None:
        melhor = avaliar()
        melhores_pesos = {k: v.detach().cpu().clone() for k, v in modelo.state_dict().items()}
    destino = args.saida / "pontos" / f"{perfil}.pt"
    destino.parent.mkdir(parents=True, exist_ok=True)
    torch.save({"arquitetura": arquitetura, "pesos": melhores_pesos, "esr": melhor, "passos": passo}, destino)
    print(f"[{perfil}] fim: {passo} passos, ESR de validação {melhor:.4f}, em {destino}", flush=True)


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--perfis", nargs="+", choices=PERFIS, default=list(PERFIS))
    p.add_argument("--passos", type=int, default=6000)
    p.add_argument("--minutos", type=float, default=25, help="teto de tempo por perfil")
    p.add_argument("--lote", type=int, default=16)
    p.add_argument("--exemplos", type=int, default=2400)
    p.add_argument("--canais", type=int, default=16)
    p.add_argument("--lr", type=float, default=2e-3)
    p.add_argument("--avaliar", type=int, default=250)
    p.add_argument("--processos", type=int, default=8)
    p.add_argument("--musica", type=Path, help="uma pasta de WAVs a 44,1 kHz de direitos livres, para misturar aos sinais sintéticos")
    p.add_argument("--saida", type=Path, default=AQUI / "saida")
    p.add_argument("--dispositivo", default="mps" if torch.backends.mps.is_available() else "cpu")
    args = p.parse_args()
    dispositivo = torch.device(args.dispositivo)
    print(f"treino em {dispositivo}, perfis {args.perfis}", flush=True)
    for perfil in args.perfis:
        treinar(perfil, args, dispositivo)


if __name__ == "__main__":
    main()
