"""O contrato do diretor espacial `espacial-atmos-v1` com o app (tarefa 48.5, design de 10/12/2026,
docs/superpowers/specs/2026-12-10-dolby-atmos-espacial-neural-design.md, seção 5.3 e Apêndice A).

Os mesmos números e as mesmas contas de macos/RemixStudio/Sources/RemixCore/Espacial/ExtratorDeFeaturesEspaciais.swift: as batidas da grade
do motor, as 24 features de cada slot em cada batida (FFT de Hann periódica de 2048, salto de 1024, tudo em float64), a condição, as faixas
da saída da rede e o sidecar `atmos_features.bin`. O texto que manda é o Apêndice A do design; a paridade com o Swift é conferida pelas
fixtures de Tests/Referencias/espacial-atmos/ (gerar_fixtures.py), a menos de 1e-4.

Licença MIT, como o resto de tools/treino-espacial.
"""

import struct
from pathlib import Path

import numpy as np
import torch

TAXA = 44_100
SLOTS = ("bateria_chao", "baixo_espacial", "vocal_seco", "bateria_aereos", "harmonia_espacial", "sintes_espacial", "chops_espacial",
         "vocal_ambiencia", "fx")
PARES = SLOTS[3:]
NOMES_DOS_PARES = ("Drums Air", "Harmony", "Synths", "Vocal Chops", "Vocal Ambience", "FX")
NOMES_DOS_OBJETOS = tuple(f"{nome} {lado}" for nome in NOMES_DOS_PARES for lado in ("L", "R"))
N_SLOTS, N_FEATURES, N_CONDICOES, N_PARES, N_SAIDAS = 9, 24, 4, 6, 5
T_MAX = 1024
FFT, SALTO = 2048, 1024
LIMITES_DAS_BANDAS_HZ = (0.0, 80.0, 160.0, 350.0, 800.0, 2000.0, 4500.0, 9000.0)
PAPEIS = ("intro", "verso", "build", "drop", "breque", "outro")
SLOT_DA_VOZ = 2
LIMIAR_DA_VOZ_ATIVA_DB = -36.0
# a saída da rede (Apêndice A.4) e a guarda (A.5)
X_CENTRO_MAXIMO = 0.85
SPREAD_MINIMO = 0.05
TAMANHO_MAXIMO = 0.65
POSICAO_DO_BED = (0.0, 1.0, 0.0)
# o sidecar (A.8)
MARCA_DO_SIDECAR = b"RSAF"
VERSAO_DO_SIDECAR = 1

_JANELA = 0.5 - 0.5 * np.cos(2 * np.pi * np.arange(FFT) / FFT)  # a Hann periódica pela fórmula, nunca de biblioteca
_SOMA_DOS_QUADRADOS_DA_JANELA = 768.0
_FREQUENCIAS = np.arange(FFT // 2 + 1) * TAXA / FFT
_PESOS_DOS_BINS = np.where((np.arange(FFT // 2 + 1) == 0) | (np.arange(FFT // 2 + 1) == FFT // 2), 1.0, 2.0)
_BANDA_DO_BIN = np.searchsorted(np.array(LIMITES_DAS_BANDAS_HZ), _FREQUENCIAS, side="right") - 1


def fronteiras(bpm, total_compassos):
    """`a_0 … a_T` em amostras de 44,1 kHz, como a `Grade::amostra` do motor: meio para par, na mesma ordem de operações."""
    return [int(round(t / 4 * 240.0 / bpm * TAXA)) for t in range(4 * total_compassos + 1)]


def _clamp(v, a, b):
    return min(max(v, a), b)


def _sigmoide(v):
    return 1.0 / (1.0 + np.exp(-v))


def features_do_bus(l, r, fronteiras_):
    """As 16 features de sinal de cada batida (Apêndice A.3) e o dB de energia: um array [T, 17] em float64.

    `l` e `r` são os dois canais (float32 ou float64; um bus mono passa o mesmo canal duas vezes). As amostras depois do fim valem zero."""
    l = np.asarray(l, dtype=np.float64)
    r = np.asarray(r, dtype=np.float64)
    total = min(len(l), len(r))
    t_total = len(fronteiras_) - 1
    saida = np.zeros((t_total, 17))
    for t in range(t_total):
        a, b = fronteiras_[t], fronteiras_[t + 1]
        m = b - a
        fim = min(b, total)
        x = l[a:fim] if a < total else np.zeros(0)
        y = r[a:fim] if a < total else np.zeros(0)
        sll, srr, slr = float(np.dot(x, x)), float(np.dot(y, y)), float(np.dot(x, y))
        meio, lado = (x + y) / 2, (x - y) / 2
        smm, sdd = float(np.dot(meio, meio)), float(np.dot(lado, lado))
        pico = float(max(np.max(np.abs(x), initial=0.0), np.max(np.abs(y), initial=0.0)))
        v = saida[t]
        ms = (sll + srr) / (2 * m)
        db = 10 * np.log10(ms + 1e-12)
        v[8] = _clamp((db + 60) / 60, 0, 1)
        v[9] = _sigmoide((db + 48) / 6)
        v[10] = _clamp((20 * np.log10(pico + 1e-6) - db) / 30, 0, 1)
        v[14] = sdd / (smm + sdd + 1e-12)
        rho = 0.0 if sll * srr < 1e-24 else slr / np.sqrt(sll * srr)
        v[15] = (rho + 1) / 2
        v[16] = db

        # o espectro do meio: quadros de 2048 com salto de 1024 dentro da janela, zero fora dela
        quadros = 1 + (m - FFT) // SALTO if m >= FFT else 1
        sinal = np.zeros(SALTO * (quadros - 1) + FFT)
        validos = min(len(sinal), m, max(total - a, 0))
        if validos > 0:
            sinal[:validos] = (l[a:a + validos] + r[a:a + validos]) / 2
        indices = np.arange(quadros)[:, None] * SALTO + np.arange(FFT)[None, :]
        espectro = torch.fft.rfft(torch.from_numpy(sinal[indices] * _JANELA[None, :]), dim=-1).numpy()
        amplitude = np.abs(espectro)
        potencia = amplitude ** 2
        media = potencia.mean(axis=0)
        escala = 1.0 / (FFT * _SOMA_DOS_QUADRADOS_DA_JANELA)
        bandas = np.bincount(_BANDA_DO_BIN, weights=_PESOS_DOS_BINS * media, minlength=8)
        v[0:8] = np.clip((10 * np.log10(bandas * escala + 1e-12) + 60) / 60, 0, 1)
        if quadros > 1:
            subida = np.maximum(0, amplitude[1:] - amplitude[:-1]).sum(axis=1)
            v[11] = float(np.mean(subida / (amplitude[1:].sum(axis=1) + 1e-9)))
        if float(np.dot(_PESOS_DOS_BINS, media)) * escala >= 1e-12:
            centroide = float(np.dot(_FREQUENCIAS, media) / media.sum())
            v[12] = _clamp(np.log(max(centroide, 20) / 20) / np.log(1000), 0, 1)
            miolo = media[1:FFT // 2]
            v[13] = _clamp(np.exp(np.mean(np.log(miolo + 1e-20))) / (np.mean(miolo) + 1e-20), 0, 1)
    return saida


def papel_da_secao(nome, efeitos=()):
    """O `PapelDaSecao` do lint mapeado aos 6 papéis (Apêndice A.3); a ordem das conferências é a do Swift."""
    import unicodedata
    n = "".join(c for c in unicodedata.normalize("NFD", nome) if unicodedata.category(c) != "Mn").lower()
    if "breque" in n:
        return "breque"
    if "virada" in n:
        return "build"
    if any(p in n for p in ("build", "subida", "pre_drop", "pre-drop", "predrop")):
        return "build"
    if "drop" in n:
        return "drop"
    if "break" in n:
        return "breque"
    if "intro" in n:
        return "intro"
    if "outro" in n:
        return "outro"
    return "build" if any(e in efeitos for e in ("riser", "filtro_abrindo", "rolo_de_caixa")) else "verso"


def extrair(buses, fronteiras_, secoes, kit_denso):
    """As entradas da rede: `entrada_slots` [9, T, 24], `condicao` [T, 4], `mascara` [T] (float32) e o dB de energia [9, T] (float64).

    `buses` mapeia o nome do slot a um array [2, n] ou [1, n] (ausente vale silêncio); `secoes` é uma lista de
    `(batidas, papel, (abertura, movimento, altura))` somando `T` batidas."""
    t_total = len(fronteiras_) - 1
    assert sum(s[0] for s in secoes) == t_total, "as seções não somam as batidas"
    entrada = np.zeros((N_SLOTS, t_total, N_FEATURES), dtype=np.float64)
    energia = np.full((N_SLOTS, t_total), -120.0)
    for s, nome in enumerate(SLOTS):
        if nome in buses:
            bus = np.asarray(buses[nome])
            valores = features_do_bus(bus[0], bus[min(1, bus.shape[0] - 1)], fronteiras_)
        else:
            valores = features_do_bus(np.zeros(0), np.zeros(0), fronteiras_)
        entrada[s, :, :16] = valores[:, :16]
        energia[s] = valores[:, 16]
    condicao = np.zeros((t_total, N_CONDICOES), dtype=np.float64)
    k = 0
    for batidas, papel, (abertura, movimento, altura) in secoes:
        for u in range(batidas):
            entrada[:, k, 16] = u / max(1, batidas - 1)
            entrada[:, k, 17] = 1.0 if u == 0 else 0.0
            entrada[:, k, 18 + PAPEIS.index(papel)] = 1.0
            # como no Swift, a condição passa por float32 antes de qualquer conta
            condicao[k] = (abertura, movimento, altura, 1.0 if kit_denso else 0.0)
            k += 1
    return entrada.astype(np.float32), condicao.astype(np.float32), np.ones(t_total, dtype=np.float32), energia


def voz_ativa(energia_db):
    return energia_db[SLOT_DA_VOZ] > LIMIAR_DA_VOZ_ATIVA_DB


def objetos_da_saida(saida):
    """`saida` [6, T, 5] (x_centro, spread_x, y, z, size) → as 12 trajetórias [12, T, 4] (x, y, z, size), L e R de cada par (Apêndice A.4)."""
    saida = np.asarray(saida, dtype=np.float64)
    objetos = np.zeros((2 * N_PARES, saida.shape[1], 4))
    for p in range(N_PARES):
        centro, spread = saida[p, :, 0], saida[p, :, 1]
        for lado, sinal in ((0, -1), (1, 1)):
            objetos[2 * p + lado, :, 0] = np.clip(centro + sinal * spread, -1, 1)
            objetos[2 * p + lado, :, 1:] = saida[p, :, 2:5]
    return objetos


def gravar_sidecar(caminho, fronteiras_, entrada, condicao, mascara):
    """O `atmos_features.bin` (Apêndice A.8), igual ao que o app grava."""
    t_total = len(fronteiras_) - 1
    partes = [MARCA_DO_SIDECAR, struct.pack("<6I", VERSAO_DO_SIDECAR, t_total, N_SLOTS, N_FEATURES, N_CONDICOES, TAXA),
              struct.pack(f"<{t_total + 1}q", *fronteiras_), struct.pack(f"<{t_total + 1}d", *[a / TAXA for a in fronteiras_]),
              np.asarray(entrada, dtype="<f4").tobytes(), np.asarray(condicao, dtype="<f4").tobytes(), np.asarray(mascara, dtype="<f4").tobytes()]
    Path(caminho).write_bytes(b"".join(partes))


def ler_sidecar(caminho):
    """O `atmos_features.bin` gravado pelo app: as fronteiras (amostras e segundos), `entrada` [9, T, 24], `condicao` [T, 4] e `mascara` [T]."""
    dados = Path(caminho).read_bytes()
    if dados[:4] != MARCA_DO_SIDECAR:
        raise ValueError(f"{caminho} não é um atmos_features.bin")
    versao, t_total, n, f, c, taxa = struct.unpack_from("<6I", dados, 4)
    if (versao, n, f, c) != (VERSAO_DO_SIDECAR, N_SLOTS, N_FEATURES, N_CONDICOES):
        raise ValueError(f"{caminho}: versão {versao} com forma [{n}, {t_total}, {f}] e {c} condições")
    k = 28
    fronteiras_ = list(struct.unpack_from(f"<{t_total + 1}q", dados, k))
    k += 8 * (t_total + 1)
    segundos = list(struct.unpack_from(f"<{t_total + 1}d", dados, k))
    k += 8 * (t_total + 1)

    def floats(quantos, forma):
        nonlocal k
        v = np.frombuffer(dados, dtype="<f4", count=quantos, offset=k).reshape(forma).astype(np.float32)
        k += 4 * quantos
        return v

    entrada = floats(n * t_total * f, (n, t_total, f))
    condicao = floats(t_total * c, (t_total, c))
    mascara = floats(t_total, (t_total,))
    if k != len(dados):
        raise ValueError(f"{caminho} com {len(dados) - k} bytes a mais")
    return {"taxa": taxa, "fronteiras": fronteiras_, "segundos": segundos, "entrada": entrada, "condicao": condicao, "mascara": mascara}
