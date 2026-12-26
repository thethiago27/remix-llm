"""Treina os perfis v2 da F-SAT-NEURAL (calor, fita e clube) com WaveNetStateful (Gated-Softsign, 13 blocos híbridos,
RF = 13.873 amostras / 314,6 ms) contra as cadeias analógicas de memória longa (sag 15/180 ms, histerese/head bump/silk,
VCA bus glue 20/150 ms), usando loss híbrida ESR (bruta + pré-ênfase) + multi-resolution STFT.

Uso (do repositório):
  tools/treino-bnns/.venv/bin/python -I tools/treino-bnns/treinar.py [--perfis calor fita clube] [--minutos 20]
  tools/treino-bnns/.venv/bin/python -I tools/treino-bnns/treinar.py --v1 ...   # legado v1 overlap-save
  tools/treino-bnns/.venv/bin/python -I tools/treino-bnns/treinar.py --v3 --variante base|longa --alvo real|simulado \
      --pares .stems/avaliacao-ml/saturacao/manifesto.json   # experimento v3, contra pares gravados
Depois: exportar.py --pontos tools/treino-bnns/saida/pontos-v2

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

from contrato import (  # noqa: E402
    AQUECIMENTO_V3,
    CANAIS_GATE_V2,
    CANAIS_V2,
    CONDICAO_V2,
    DILATACOES_V2,
    DILATACOES_V3,
    KERNEL_V2,
    PERFIS,
    TRECHO_V3,
)
from dados import conjunto  # noqa: E402
from modelo import TCNDeSaturacao, WaveNetStateful, criar_modelo_v3  # noqa: E402

TRECHO_V1 = 8192
AQUECIMENTO_V1 = 512

TRECHO_V2 = 32768       # 743 ms @ 44,1 kHz -> preenche o RF inteiro de 13.873 amostras com 18.768 amostras úteis de loss
AQUECIMENTO_V2 = 14000  # > 13.873 amostras de RF


def pre_enfase(x):
    return x[..., 1:] - 0.85 * x[..., :-1]


def esr_bruta(alvo, saida):
    return ((alvo - saida) ** 2).sum(-1).mean() / ((alvo**2).sum(-1).mean() + 1e-8)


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


def perda_hibrida(alvo, saida):
    """A perda da v2, também na v3: ESR bruta e com pré-ênfase mais a STFT em várias resoluções."""
    return 0.5 * esr_bruta(alvo, saida) + 0.5 * esr(alvo, saida) + 0.35 * stft_multirresolucao(alvo, saida)


def treinar(perfil, args, dispositivo):
    inicio = time.time()
    trecho = TRECHO_V1 if args.v1 else TRECHO_V2
    aquecimento = AQUECIMENTO_V1 if args.v1 else AQUECIMENTO_V2

    print(f"[{perfil}] gerando {args.exemplos} pares de {trecho} amostras ({'v1' if args.v1 else 'v2'})...", flush=True)
    x, y, drive = conjunto(
        perfil,
        args.exemplos,
        trecho,
        semente=2000 + 1000 * PERFIS.index(perfil),
        musica=args.musica,
        processos=args.processos,
    )
    validacao = max(16, args.exemplos // 10)
    xt, yt, dt = (torch.from_numpy(v) for v in (x, y, drive))
    print(f"[{perfil}] dados prontos em {time.time() - inicio:.1f} s", flush=True)

    torch.manual_seed(PERFIS.index(perfil))
    if args.v1:
        arquitetura = dict(canais=args.canais)
        modelo = TCNDeSaturacao(**arquitetura).to(dispositivo)
    else:
        arquitetura = dict(
            canais=args.canais,
            canais_gate=args.canais_gate,
            kernel=KERNEL_V2,
            dilatacoes=list(DILATACOES_V2),
            condicao=CONDICAO_V2,
        )
        modelo = WaveNetStateful(**arquitetura).to(dispositivo)

    n_params = sum(p.numel() for p in modelo.parameters())
    print(f"[{perfil}] modelo {'v1' if args.v1 else 'v2'}: {n_params} parâmetros, RF = {modelo.campo_receptivo} amostras", flush=True)

    subpasta = "pontos" if args.v1 else "pontos-v2"
    destino = args.saida / subpasta / f"{perfil}.pt"
    if args.retomar and destino.exists():
        ckpt = torch.load(destino, map_location="cpu", weights_only=True)
        modelo.load_state_dict(ckpt["pesos"])
        print(f"[{perfil}] retomando de {destino} (ESR anterior={ckpt.get('esr', float('nan')):.4f})", flush=True)

    otimizador = torch.optim.AdamW(modelo.parameters(), lr=args.lr, weight_decay=1e-5)
    agenda = torch.optim.lr_scheduler.LambdaLR(
        otimizador, lambda p: 0.5 * (1 + math.cos(math.pi * min(p / args.passos, 1.0))) * 0.98 + 0.02
    )
    melhor, melhores_pesos, passo = float("inf"), None, 0
    melhor_bruta = float("inf")
    teto = time.time() + 60 * args.minutos

    def avaliar():
        modelo.eval()
        with torch.no_grad():
            erros_pre, erros_bruta = [], []
            for i in range(0, validacao, args.lote):
                xv = xt[i : i + args.lote].unsqueeze(1).to(dispositivo)
                yv = yt[i : i + args.lote].unsqueeze(1).to(dispositivo)
                dv = dt[i : i + args.lote].reshape(-1, 1, 1).to(dispositivo)
                pred = modelo(xv, dv)[..., aquecimento:]
                tgt = yv[..., aquecimento:]
                erros_pre.append(esr(tgt, pred).item())
                erros_bruta.append(esr_bruta(tgt, pred).item())
        modelo.train()
        return float(np.mean(erros_pre)), float(np.mean(erros_bruta))

    gerador = torch.Generator().manual_seed(7)
    while passo < args.passos and time.time() < teto:
        indices = torch.randint(validacao, args.exemplos, (args.lote,), generator=gerador)
        xb = xt[indices].unsqueeze(1).to(dispositivo)
        yb = yt[indices].unsqueeze(1).to(dispositivo)
        db = dt[indices].reshape(-1, 1, 1).to(dispositivo)
        saida = modelo(xb, db)[..., aquecimento:]
        alvo = yb[..., aquecimento:]
        if args.v1:
            perda = esr(alvo, saida) + 0.5 * stft_multirresolucao(alvo, saida)
        else:
            perda = perda_hibrida(alvo, saida)
        otimizador.zero_grad()
        perda.backward()
        torch.nn.utils.clip_grad_norm_(modelo.parameters(), 1.0)
        otimizador.step()
        agenda.step()
        passo += 1
        if passo % args.avaliar == 0 or passo == args.passos:
            erro_pre, erro_raw = avaliar()
            metrica = 0.5 * erro_pre + 0.5 * erro_raw if not args.v1 else erro_pre
            if metrica < melhor:
                melhor = metrica
                melhor_bruta = erro_raw
                melhores_pesos = {k: v.detach().cpu().clone() for k, v in modelo.state_dict().items()}
            print(
                f"[{perfil}] passo {passo}/{args.passos}: perda {perda.item():.4f}, "
                f"val ESR pre={erro_pre:.4f} bruta={erro_raw:.4f} (melhor={melhor:.4f}), "
                f"{(time.time() - inicio) / 60:.1f} min",
                flush=True,
            )

    if melhores_pesos is None:
        erro_pre, erro_raw = avaliar()
        melhor = 0.5 * erro_pre + 0.5 * erro_raw if not args.v1 else erro_pre
        melhor_bruta = erro_raw
        melhores_pesos = {k: v.detach().cpu().clone() for k, v in modelo.state_dict().items()}

    destino.parent.mkdir(parents=True, exist_ok=True)
    torch.save(
        {
            "versao": 1 if args.v1 else 2,
            "arquitetura": arquitetura,
            "pesos": melhores_pesos,
            "esr": melhor,
            "esr_bruta": melhor_bruta,
            "passos": passo,
        },
        destino,
    )
    print(f"[{perfil}] fim: {passo} passos, melhor ESR={melhor:.4f} (bruta={melhor_bruta:.4f}), salvo em {destino}", flush=True)


def treinar_v3(perfil, args, dispositivo, ate=None):
    """Um ensaio da v3: a variante e o alvo escolhidos contra os pares do manifesto. Devolve o arquivo do ponto, que leva a identidade do ensaio
    e o estado para retomar. `ate` para antes do fim (testes)."""
    from dados_v3 import ErroDoPar, Trechos, ler_pares, sha256

    inicio = time.time()
    destino = getattr(args, "ponto", None) or args.saida / "pontos-v3" / f"{args.variante}-{args.alvo}" / f"{perfil}.pt"
    identidade = {
        "manifesto": sha256(args.pares), "perfil": perfil, "variante": args.variante, "alvo": args.alvo, "particao": "treino",
        "semente": args.semente, "passos": args.passos, "lote": args.lote, "exemplos": args.exemplos, "lr": args.lr, "trecho": TRECHO_V3,
        "aquecimento": AQUECIMENTO_V3,
    }
    anterior = None
    if destino.exists():
        if not args.retomar:
            raise ErroDoPar(f"{destino} já existe: use --retomar ou outra --saida")
        anterior = torch.load(destino, map_location="cpu", weights_only=True)
        if diferentes := [k for k, v in identidade.items() if anterior.get("identidade", {}).get(k) != v]:
            raise ErroDoPar(f"{destino} é de outro ensaio: muda {', '.join(diferentes)}")

    # os sorteios não dependem da variante nem do alvo: os três ensaios veem as mesmas entradas, na mesma ordem
    semente = 1000 * args.semente + PERFIS.index(perfil)
    treino = Trechos(ler_pares(args.pares, "treino"), perfil, args.alvo, TRECHO_V3, args.exemplos, semente)
    validacao = Trechos(ler_pares(args.pares, "validacao"), perfil, args.alvo, TRECHO_V3, max(4, args.exemplos // 10), semente=semente + 1)
    torch.manual_seed(semente)
    modelo = criar_modelo_v3(args.variante).to(dispositivo)
    otimizador = torch.optim.AdamW(modelo.parameters(), lr=args.lr, weight_decay=1e-5)
    agenda = torch.optim.lr_scheduler.LambdaLR(
        otimizador, lambda p: 0.5 * (1 + math.cos(math.pi * min(p / args.passos, 1.0))) * 0.98 + 0.02)
    gerador = torch.Generator().manual_seed(semente)
    passo, perda, melhor = 0, float("nan"), {"metrica": float("inf"), "bruta": float("inf"), "pesos": None}
    if anterior:
        estado = anterior["retomada"]
        modelo.load_state_dict(estado["pesos"])
        otimizador.load_state_dict(estado["otimizador"])
        agenda.load_state_dict(estado["agenda"])
        gerador.set_state(estado["gerador"])
        passo, perda = anterior["passos"], anterior["perda"]
        melhor = {"metrica": anterior["esr"], "bruta": anterior["esr_bruta"], "pesos": anterior["pesos"]}
    nome = f"{perfil} {args.variante}-{args.alvo}"
    print(f"[{nome}] {len(treino.canais)} canais de treino, RF = {modelo.campo_receptivo} amostras, a partir do passo {passo}", flush=True)

    def pesos():
        return {k: v.detach().cpu().clone() for k, v in modelo.state_dict().items()}

    def avaliar():
        modelo.eval()
        erros = []
        with torch.no_grad():
            for i in range(0, len(validacao), args.lote):
                x, y, d = (v.to(dispositivo) for v in validacao.lote(range(i, min(i + args.lote, len(validacao)))))
                saida, alvo = modelo(x, d)[..., AQUECIMENTO_V3:], y[..., AQUECIMENTO_V3:]
                erros.append((esr(alvo, saida).item(), esr_bruta(alvo, saida).item()))
        modelo.train()
        pre, bruta = np.mean(erros, axis=0)
        metrica = float(0.5 * pre + 0.5 * bruta)
        if metrica < melhor["metrica"]:
            melhor.update(metrica=metrica, bruta=float(bruta), pesos=pesos())
        print(f"[{nome}] passo {passo}/{args.passos}: perda {perda:.4f}, val ESR pre={pre:.4f} bruta={bruta:.4f} "
              f"(melhor={melhor['metrica']:.4f}), {(time.time() - inicio) / 60:.1f} min", flush=True)

    fim, teto = min(args.passos, ate or args.passos), time.time() + 60 * args.minutos
    while passo < fim and time.time() < teto:
        x, y, d = (v.to(dispositivo) for v in treino.lote(torch.randint(0, len(treino), (args.lote,), generator=gerador)))
        custo = perda_hibrida(y[..., AQUECIMENTO_V3:], modelo(x, d)[..., AQUECIMENTO_V3:])
        perda = custo.item()
        if not math.isfinite(perda):
            raise ErroDoPar(f"[{nome}] a perda deixou de ser finita no passo {passo}")
        otimizador.zero_grad()
        custo.backward()
        torch.nn.utils.clip_grad_norm_(modelo.parameters(), 1.0)
        otimizador.step()
        agenda.step()
        passo += 1
        if passo % args.avaliar == 0 or passo == args.passos:
            avaliar()
    if melhor["pesos"] is None:
        avaliar()

    destino.parent.mkdir(parents=True, exist_ok=True)
    provisorio = destino.with_suffix(".parcial")
    torch.save({
        "versao": 3, "variante": args.variante, "arquitetura": {"dilatacoes": list(DILATACOES_V3[args.variante])}, "identidade": identidade,
        "pesos": melhor["pesos"], "esr": melhor["metrica"], "esr_bruta": melhor["bruta"], "perda": perda, "passos": passo,
        "retomada": {"pesos": pesos(), "otimizador": otimizador.state_dict(), "agenda": agenda.state_dict(), "gerador": gerador.get_state()},
    }, provisorio)
    provisorio.replace(destino)
    print(f"[{nome}] {passo} de {args.passos} passos, melhor ESR={melhor['metrica']:.4f}, salvo em {destino}", flush=True)
    return destino


def ler_argumentos(argv=None):
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    versao = p.add_mutually_exclusive_group()
    versao.add_argument("--v1", action="store_true", help="treina a arquitetura legada v1 (TCN overlap-save)")
    versao.add_argument("--v3", action="store_true", help="experimento v3: treina contra os pares do manifesto (--variante, --alvo e --pares)")
    p.add_argument("--variante", choices=tuple(DILATACOES_V3), help="v3: `base` (a arquitetura da v2) ou `longa` (mais contexto)")
    p.add_argument("--alvo", choices=("real", "simulado"), help="v3: a saída gravada do par ou a cadeia de cadeias.py sobre a mesma entrada")
    p.add_argument("--pares", type=Path, help="v3: o manifesto.json da frente saturacao")
    p.add_argument("--semente", type=int, default=0, help="v3: a mesma nos ensaios que se comparam")
    p.add_argument("--retomar", action="store_true", help="carrega checkpoint existente em saida/pontos[-v2]/<perfil>.pt antes de treinar")
    p.add_argument("--perfis", nargs="+", choices=PERFIS, default=list(PERFIS))
    p.add_argument("--passos", type=int, default=4500)
    p.add_argument("--minutos", type=float, default=15, help="teto de tempo por perfil")
    p.add_argument("--lote", type=int, default=8)
    p.add_argument("--exemplos", type=int, default=1200)
    p.add_argument("--canais", type=int, default=None)
    p.add_argument("--canais-gate", type=int, default=CANAIS_GATE_V2)
    p.add_argument("--lr", type=float, default=3e-3)
    p.add_argument("--avaliar", type=int, default=200)
    p.add_argument("--processos", type=int, default=8)
    p.add_argument("--musica", type=Path, help="pasta opcional de WAVs a 44,1 kHz de direitos livres")
    p.add_argument("--saida", type=Path, default=AQUI / "saida")
    p.add_argument("--dispositivo", default="mps" if torch.backends.mps.is_available() else "cpu")
    args = p.parse_args(argv)
    da_v3 = {"--variante": args.variante, "--alvo": args.alvo, "--pares": args.pares}
    if args.v3 and None in da_v3.values():
        p.error("--v3 precisa de " + ", ".join(k for k, v in da_v3.items() if v is None))
    if not args.v3 and any(v is not None for v in da_v3.values()):
        p.error("--variante, --alvo e --pares são só da --v3")
    if args.canais is None:
        args.canais = 16 if args.v1 else CANAIS_V2
    return args


def main():
    args = ler_argumentos()
    dispositivo = torch.device(args.dispositivo)
    print(f"treino {'v1' if args.v1 else 'v3' if args.v3 else 'v2'} em {dispositivo}, perfis {args.perfis}", flush=True)
    for perfil in args.perfis:
        (treinar_v3 if args.v3 else treinar)(perfil, args, dispositivo)


if __name__ == "__main__":
    main()
