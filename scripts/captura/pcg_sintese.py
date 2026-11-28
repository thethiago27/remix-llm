"""Tarefa 2.6: PCG64 do NumPy e síntese (kits, 808, baixo, slap, instrumentos, caixa de rolo, impacto, sirene).

PCG64: primeiros 4.096 valores de `standard_normal` e `random()` para cada semente fixa do código. Para as famílias
de sementes (risers, supersaw, piano), só os primeiros valores de cada semente, porque são centenas delas e o
orçamento das fixtures é de 25 MB. Também grava o estado do gerador depois de semeado, para achar defeitos
na porta do `SeedSequence`.
"""
from __future__ import annotations

import numpy as np

from remixer import instrumentos as I
from remixer import sintese as S

from . import base

GRUPO = "pcg_sintese"
DESCRICAO = "PCG64 (sementes do código), kits house e funk, 808, baixo, slap, instrumentos, caixa de rolo, impacto e sirene"

SR = 44100
SEMENTES_FIXAS = (1, 2, 3, 4, 7, 11, 12, 13, 14, 21, 22, 23)  # kits, ruido_branco padrão, caixa de rolo, impacto, música de teste
N_FIXO = 4096
SEMENTES_RISER = tuple(range(100, 164))  # 100 + 2*secao e 101 + 2*secao, até 32 seções
N_RISER = 256
NOTAS_SUPERSAW = range(36, 101)  # seed = 1000 + int(midi*10) + indice
NOTAS_PIANO = range(36, 101)  # seed = 7 + round(midi*10) + 31*indice
INDICES = range(4)
N_SUPERSAW, N_PIANO = 16, 256
NOTAS_808 = tuple(range(28, 40))
DURACOES_808 = (1764, 4410, 11025)  # 0,04 s, 0,1 s e 0,25 s
DURACAO_BAIXO = 6615  # 0,15 s
DURACAO_TOCAR = 6615  # 0,15 s
AFINACOES_ROLO = (0.0, 0.75, 1.5, 2.25, 3.0)
N_IMPACTO = 22050  # 0,5 s
N_SIRENE = 22050


def _empacotar(arrays: dict[str, np.ndarray]) -> tuple[np.ndarray, list[dict]]:
    """Concatena (achatando) arrays float32 de formas diferentes num vetor e devolve o índice para desfazer."""
    indice, partes, inicio = [], [], 0
    for nome, a in arrays.items():
        a = np.ascontiguousarray(a, dtype=np.float32)
        indice.append({"nome": nome, "forma": list(a.shape), "inicio": inicio, "amostras": int(a.size)})
        partes.append(a.reshape(-1))
        inicio += a.size
    return np.concatenate(partes), indice


def _pcg64(ctx: base.Contexto) -> None:
    fixas = np.zeros((len(SEMENTES_FIXAS), 2, N_FIXO))
    estados = {}
    for k, semente in enumerate(SEMENTES_FIXAS):
        fixas[k, 0] = np.random.default_rng(semente).standard_normal(N_FIXO)
        fixas[k, 1] = np.random.default_rng(semente).random(N_FIXO)
        estado = np.random.PCG64(semente).state["state"]
        estados[str(semente)] = {"state": str(estado["state"]), "inc": str(estado["inc"])}
    ctx.npy("pcg64/sementes_fixas.npy", fixas, origem="numpy.random.default_rng(semente).standard_normal(4096) e .random(4096)",
            tolerancia="exato", extra={"sementes": list(SEMENTES_FIXAS), "layout": "sementes x (standard_normal|random) x 4096"})
    risers = np.stack([np.random.default_rng(s).standard_normal(N_RISER) for s in SEMENTES_RISER])
    ctx.npy("pcg64/risers.npy", risers, origem="default_rng(s).standard_normal(256), s = 100..163 (ruido_branco dos risers)",
            tolerancia="exato", extra={"sementes": [SEMENTES_RISER[0], SEMENTES_RISER[-1]], "layout": "sementes x valores"})
    chaves_saw = [1000 + int(m * 10) + i for m in NOTAS_SUPERSAW for i in INDICES]
    ctx.npy("pcg64/supersaw_random.npy", np.stack([np.random.default_rng(s).random(N_SUPERSAW) for s in chaves_saw]),
            origem="default_rng(1000 + int(midi*10) + indice).random(16)", tolerancia="exato",
            extra={"sementes": chaves_saw, "layout": "(nota, indice) x valores; nota 36..100 e indice 0..3, nota varia mais devagar"})
    chaves_piano = [7 + abs(int(round(m * 10))) + i * 31 for m in NOTAS_PIANO for i in INDICES]
    ctx.npy("pcg64/piano_normal.npy", np.stack([np.random.default_rng(s).standard_normal(N_PIANO) for s in chaves_piano]),
            origem="default_rng(7 + round(midi*10) + 31*indice).standard_normal(256)", tolerancia="exato",
            extra={"sementes": chaves_piano, "layout": "(nota, indice) x valores"})
    longas = {}
    for semente in (3, 7, 100):
        v = np.random.default_rng(semente).standard_normal(1_000_000)
        longas[str(semente)] = {"n": 1_000_000, "sha256_float64": base.sha256_array(v), "media": float(v.mean()), "desvio": float(v.std())}
    # ruido_branco devolve float32: a conversão é parte do contrato
    rb = S.ruido_branco(4096, seed=7)
    ctx.json("pcg64/pcg64.json", {
        "numpy": np.__version__, "estado_depois_de_semear": estados, "longas": longas,
        "ruido_branco_semente_7_float32_sha256": base.sha256_array(rb),
        "sementes_do_codigo": {
            "fixas": list(SEMENTES_FIXAS), "risers": "100 + 2*indice_da_secao e 101 + 2*indice_da_secao",
            "supersaw": "1000 + int(midi*10) + indice", "piano": "7 + abs(round(midi*10)) + indice*31",
            "musica_de_teste": 3, "caixa_de_rolo": 21, "impacto": [22, 23], "kit_house": [1, 2, 3, 4], "kit_funk": [11, 12, 13, 14],
            "ruido_branco_padrao": 7},
    }, origem="numpy.random.PCG64(semente).state", tolerancia="exato", indentar=True)


def _sintese(ctx: base.Contexto) -> None:
    # Kits
    kits = {}
    for estilo in ("house", "funk"):
        kit = S.KitDeBateria.carregar(None, SR, estilo)
        for nome in ("kick", "clap", "hat", "perc"):
            kits[f"{estilo}_{nome}"] = getattr(kit, nome)
    plano, indice = _empacotar(kits)
    ctx.npy("sintese/kits.npy", plano, origem="KitDeBateria.carregar(None, 44100, 'house'|'funk')", tolerancia="sintese",
            extra={"indice": indice, "taxa": SR})
    # 808, baixo e slap
    for seco in (False, True):
        notas = {f"m{m}_n{n}": S.nota_808(m, n, SR, seco=seco) for m in NOTAS_808 for n in DURACOES_808}
        plano, indice = _empacotar(notas)
        ctx.npy(f"sintese/nota_808_{'seca' if seco else 'longa'}.npy", plano, origem=f"nota_808(midi, n, 44100, seco={seco})",
                tolerancia="sintese", extra={"indice": indice, "taxa": SR})
    baixo = {f"m{m}": S.nota_de_baixo(m, DURACAO_BAIXO, SR) for m in NOTAS_808}
    baixo.update({f"slap_m{m}": I.nota_slap(m, DURACAO_BAIXO, SR) for m in NOTAS_808})
    plano, indice = _empacotar(baixo)
    ctx.npy("sintese/baixo_e_slap.npy", plano, origem="nota_de_baixo(midi, 6615) e nota_slap(midi, 6615)", tolerancia="sintese",
            extra={"indice": indice, "taxa": SR})
    # Instrumentos: nota solta, tríade e tétrade em dois registros
    casos = {"solta": [60], "triade": [57, 60, 64], "tetrade": [53, 57, 60, 64], "grave": [40, 47], "agudo": [72, 79, 84]}
    saidas = {f"{inst}_{nome}": I.tocar(inst, [float(x) for x in notas], DURACAO_TOCAR, SR)
              for inst in I.INSTRUMENTOS for nome, notas in casos.items()}
    plano, indice = _empacotar(saidas)
    ctx.npy("sintese/instrumentos.npy", plano, origem="instrumentos.tocar(instrumento, notas, 6615, 44100)", tolerancia="sintese",
            extra={"indice": indice, "taxa": SR, "casos": {k: v for k, v in casos.items()}})
    # Caixa de rolo, impacto, sirene
    efeitos = {f"caixa_de_rolo_{p}": I.caixa_de_rolo(SR, pitch_semitons=p) for p in AFINACOES_ROLO}
    efeitos["impacto"] = I.impacto(N_IMPACTO, SR)
    efeitos["sirene_118"] = S.sirene(N_SIRENE, 60 / 118, SR)
    efeitos["sirene_124"] = S.sirene(N_SIRENE, 60 / 124, SR)
    plano, indice = _empacotar(efeitos)
    ctx.npy("sintese/caixa_impacto_sirene.npy", plano, origem="caixa_de_rolo(44100, p) nas 5 afinações, impacto(22050), sirene(22050, tempo)",
            tolerancia="sintese", extra={"indice": indice, "taxa": SR})
    ctx.json("sintese/sintese.json", {
        "taxa": SR, "notas_808": list(NOTAS_808), "duracoes_808": list(DURACOES_808), "duracao_baixo": DURACAO_BAIXO,
        "duracao_tocar": DURACAO_TOCAR, "afinacoes_do_rolo": list(AFINACOES_ROLO), "impacto_n": N_IMPACTO, "sirene_n": N_SIRENE,
        "dtypes": {k: str(v.dtype) for k, v in {**kits, **efeitos}.items()},
        "formas": {k: list(v.shape) for k, v in {**kits, **efeitos}.items()},
    }, origem="captura/pcg_sintese.py", tolerancia="sintese", indentar=True)


def rodar(ctx: base.Contexto) -> None:
    _pcg64(ctx)
    _sintese(ctx)
