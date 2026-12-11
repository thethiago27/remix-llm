"""O palco determinístico, a guarda física e as métricas espaciais do app, em Python (tarefa 48.5): as contas de
macos/RemixStudio/Sources/RemixCore/Espacial/DiretorEspacial.swift e MasterAtmos.swift (Apêndice A.4–A.6 do design), para o treino medir o
modelo com a mesma régua do `atmos.json` e compará-lo ao fallback que o app usa sem o `.mlmodelc`.

Licença MIT.
"""

import math

import numpy as np

from contrato_espacial import N_PARES, PAPEIS, POSICAO_DO_BED, SLOT_DA_VOZ, TAMANHO_MAXIMO

PRIORS = ((0.70, 0.40, 0.40, 0.20), (0.80, 0.15, 0.35, 0.35), (0.75, 0.10, 0.45, 0.30), (0.60, 0.30, 0.55, 0.15), (0.80, -0.25, 0.65, 0.50),
          (0.70, 0.00, 0.70, 0.30))
MARGEM = 0.01
ZONA_X, ZONA_Y, ZONA_Z = 0.25, 0.7, 0.25
SIGMA = 0.45


def papeis_por_batida(entrada):
    return [PAPEIS[int(np.argmax(entrada[0, t, 18:24]))] for t in range(entrada.shape[1])]


def dirigir_fallback(entrada, condicao):
    """`DiretorEspacialFallback.dirigir`: [6, T, 5] em float32."""
    t_total = entrada.shape[1]
    papeis = papeis_por_batida(entrada)
    saida = np.zeros((N_PARES, t_total, 5), dtype=np.float32)
    for p, (spread0, y0, z0, tamanho0) in enumerate(PRIORS):
        periodo = 16.0 if p % 2 == 0 else 32.0
        fase = p * math.pi / 3
        sobe = p in (2, 5)
        for b in range(t_total):
            abertura, movimento, altura = (float(v) for v in condicao[b, :3])
            u = float(entrada[0, b, 16])
            energia = float(entrada[3 + p, b, 8])
            papel = papeis[b]
            largura, dy, dz, dtam = {
                "intro": (0.90, -0.15, 0.05, 0.05), "verso": (0.80, 0.10, -0.05, -0.05),
                "build": (0.90 + 0.20 * u, 0.0, (0.25 if sobe else 0.10) * u, 0.0), "drop": (1.15, -0.05, 0.05, 0.05),
                "breque": (1.00, -0.25, 0.10, 0.10), "outro": (0.90, -0.20, 0.05, 0.05)}[papel]
            amplitude = 0.25 * movimento * (1.5 if papel == "drop" else 1.0)
            angulo = 2 * math.pi * b / periodo + fase
            saida[p, b] = (min(max(amplitude * math.sin(angulo), -0.85), 0.85),
                           min(max(spread0 * largura * (0.55 + 0.9 * abertura) * (0.8 + 0.2 * energia), 0.05), 1.0),
                           min(max(y0 + dy - 0.3 * (abertura - 0.5) + 0.1 * movimento * math.sin(angulo / 2), -1.0), 1.0),
                           min(max((z0 + dz) * (0.4 + 1.2 * altura), 0.0), 1.0),
                           min(max(tamanho0 + dtam + 0.1 * (abertura - 0.5), 0.0), TAMANHO_MAXIMO))
    return saida


def _na_zona(p, margem=MARGEM):
    return abs(p[0]) < ZONA_X + margem and p[1] > ZONA_Y - margem and p[2] < ZONA_Z + margem


def _segmento_cruza(a, b):
    de, ate = 0.0, 1.0
    for p0, p1, minimo, maximo in ((a[0], b[0], -(ZONA_X + MARGEM), ZONA_X + MARGEM), (a[1], b[1], ZONA_Y - MARGEM, math.inf),
                                   (a[2], b[2], -math.inf, ZONA_Z + MARGEM)):
        d = p1 - p0
        if abs(d) < 1e-15:
            if not (minimo < p0 < maximo):
                return False
            continue
        t0, t1 = (minimo - p0) / d, (maximo - p0) / d
        if t0 > t1:
            t0, t1 = t1, t0
        de, ate = max(de, t0), min(ate, t1)
        if not de < ate:
            return False
    return True


def guardar(objetos, entrada, condicao, voz_ativa):
    """`GuardaFisicaEspacial.aplicar` sobre [12, T, 4] (x, y, z, size): o clamp, o passo máximo fora das bordas de seção e a zona vocal."""
    saida = np.nan_to_num(np.array(objetos, dtype=np.float64), nan=0.0, posinf=0.0, neginf=0.0)  # o `limitada`: o que não é finito vale 0
    abre = entrada[0, :, 17] >= 0.5
    for o in range(saida.shape[0]):
        for t in range(saida.shape[1]):
            q = saida[o, t].copy()
            q[0:2] = np.clip(q[0:2], -1, 1)
            q[2] = min(max(q[2], 0.0), 1.0)
            q[3] = min(max(q[3], 0.0), TAMANHO_MAXIMO)
            if t > 0 and not abre[t]:
                anterior = saida[o, t - 1]
                delta = 0.20 + 0.35 * float(condicao[t, 1])
                d = q[0:3] - anterior[0:3]
                norma = float(np.sqrt(np.dot(d, d)))
                if norma > delta:
                    q[0:3] = anterior[0:3] + d * (delta / norma)
                q[3] = min(max(q[3], anterior[3] - delta), anterior[3] + delta)
            if voz_ativa[t]:
                if _na_zona(q):
                    para = (ZONA_X + MARGEM - abs(q[0]), q[1] - (ZONA_Y - MARGEM), ZONA_Z + MARGEM - q[2])
                    if para[0] <= para[1] and para[0] <= para[2]:
                        q[0] = -(ZONA_X + MARGEM) if q[0] < 0 else ZONA_X + MARGEM
                    elif para[1] <= para[2]:
                        q[1] = ZONA_Y - MARGEM
                    else:
                        q[2] = ZONA_Z + MARGEM
                if t > 0 and _segmento_cruza(saida[o, t - 1], q):
                    q[2] = max(q[2], ZONA_Z + MARGEM)
                    saida[o, t - 1, 2] = max(saida[o, t - 1, 2], ZONA_Z + MARGEM)
            saida[o, t] = q
    return saida


def metricas(entrada, objetos, voz_ativa):
    """O desmascaramento vocal médio e o desequilíbrio L/R médio do Apêndice A.6 (as fórmulas de `L_unmask` e `L_balance`)."""
    t_total = entrada.shape[1]
    bed = np.array(POSICAO_DO_BED)

    def lados(s, b):
        return [bed] if s < 3 else [objetos[2 * (s - 3), b, :3], objetos[2 * (s - 3) + 1, b, :3]]

    def proximidade(i, j, b):
        return float(np.mean([math.exp(-float(np.sum((p - q) ** 2)) / (2 * SIGMA * SIGMA)) for p in lados(i, b) for q in lados(j, b)]))

    pesos_da_voz = np.array([1, 1, 1, 1, 2, 2, 1, 1], dtype=np.float64)
    desmascaramento = []
    for b in range(t_total):
        if not voz_ativa[b]:
            continue
        num = den = 0.0
        for j in range(3, 9):
            o = float(np.sum(pesos_da_voz * entrada[SLOT_DA_VOZ, b, :8].astype(np.float64) * entrada[j, b, :8].astype(np.float64)))
            num += o * (1 - proximidade(SLOT_DA_VOZ, j, b))
            den += o
        desmascaramento.append(num / (den + 1e-9))
    desequilibrio = []
    for b in range(t_total):
        e = entrada[:, b, 8].astype(np.float64)
        centros = [(objetos[2 * p, b, 0] + objetos[2 * p + 1, b, 0]) / 2 for p in range(N_PARES)]
        desequilibrio.append(abs(float(np.dot(e[3:], centros))) / (float(e.sum()) + 1e-9))
    return {"desmascaramento_vocal_medio": float(np.mean(desmascaramento)) if desmascaramento else None,
            "desequilibrio_lr_medio": float(np.mean(desequilibrio))}
