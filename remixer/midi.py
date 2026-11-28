"""Exportação MIDI (Standard MIDI File, Format 1) em Python puro, sem dependências extras.

Gera um arquivo .mid pronto para importar em qualquer DAW (Ableton Live, FL Studio, Logic Pro,
Reaper) com marcadores de seção, bateria no canal 10 (GM), baixo, camadas de sintes e chops,
usando exatamente a mesma lógica harmônica, voice-leading e swing do renderizador de áudio.
"""
from __future__ import annotations

import struct
from pathlib import Path

from .dominio import Analise, Plano
from .render import (
    ESCALAS,
    PASSOS,
    VELOCIDADE,
    _padrao_do_compasso,
    resolver_nota_baixo,
    resolver_notas_camada,
)

TPQN = 480  # ticks por semínima (1 compasso 4/4 = 1920 ticks; 1 semicolcheia = 120 ticks)
TICKS_COMPASSO = TPQN * 4
TICKS_PASSO = TPQN // 4

NOTAS_BATERIA_GM = {"kick": 36, "clap": 39, "hat": 42, "perc": 64, "caixa_rolo": 38}
PROGRAMAS_GM = {"piano": 0, "orgao": 17, "pluck": 80, "supersaw": 81}


def exportar_midi(plano: Plano, analise: Analise, caminho: Path) -> Path:
    """Exporta o plano de arranjo como arquivo MIDI Format 1 multi-track."""
    tom = plano.tom or analise.tonalidade
    swing = plano.swing

    def tick_passo(compasso: int, passo: int) -> int:
        atraso = swing if passo % 2 == 1 else 0.0
        return compasso * TICKS_COMPASSO + int(round((passo + atraso) * TICKS_PASSO))

    # Eventos coletados por faixa: (tick, prioridade, bytes_do_evento)
    meta_eventos: list[tuple[int, int, bytes]] = [
        (0, 0, _meta_tempo(plano.bpm)),
        (0, 1, b"\xff\x58\x04\x04\x02\x18\x08"),  # compasso 4/4
    ]
    notas_bateria: list[tuple[int, int, int, int]] = []  # (inicio_tick, duracao_tick, nota, vel)
    notas_baixo: list[tuple[int, int, int, int]] = []
    notas_chops: list[tuple[int, int, int, int]] = []
    notas_sintes: dict[str, list[tuple[int, int, int, int]]] = {}

    inicio = 0
    for secao in plano.secoes:
        t_secao = inicio * TICKS_COMPASSO
        t_fim_secao = (inicio + secao.compassos) * TICKS_COMPASSO
        limite_pausa = t_fim_secao - TPQN if "pausa_antes_do_drop" in secao.fx else t_fim_secao
        meta_eventos.append((t_secao, 2, _meta_texto(0x06, secao.nome)))

        fonte = analise.secao(secao.fonte) if secao.fonte else None

        # Bateria (canal 10 GM = índice 9)
        for k in range(secao.compassos):
            virada = "virada" in secao.fx and k == secao.compassos - 1
            padroes = {
                nome: _padrao_do_compasso(p, k)
                for nome, p in (("kick", secao.kick), ("clap", secao.clap), ("hat", secao.hat), ("perc", secao.perc))
            }
            if virada:
                padroes["clap"] = "x" * PASSOS
            for nome, padrao in padroes.items():
                nota = NOTAS_BATERIA_GM[nome]
                for i, simbolo in enumerate(padrao):
                    if simbolo == ".":
                        continue
                    t0 = tick_passo(inicio + k, i)
                    if t0 >= limite_pausa:
                        continue
                    ganho = VELOCIDADE[simbolo]
                    if nome == "clap" and virada:
                        ganho *= 0.3 + 0.7 * i / (PASSOS - 1)
                    notas_bateria.append((t0, TICKS_PASSO // 2, nota, _vel(ganho)))
            if "rolo_de_caixa" in secao.fx:
                fracao = k / secao.compassos
                passo = 4 if fracao < 0.25 else 2 if fracao < 0.5 else 1 if k < secao.compassos - 1 else 0.5
                for j in range(int(PASSOS / passo)):
                    progresso = (k + j * passo / PASSOS) / secao.compassos
                    t0 = int(round((inicio + k + j * passo / PASSOS) * TICKS_COMPASSO))
                    if t0 < limite_pausa:
                        notas_bateria.append((t0, max(30, int(TICKS_PASSO * passo * 0.5)),
                                              NOTAS_BATERIA_GM["caixa_rolo"], _vel(0.2 + 0.75 * progresso)))

        # Baixo
        if secao.baixo.padrao:
            midis = [resolver_nota_baixo(analise, tom, secao, fonte, k, plano.transpor_semitons)
                     for k in range(secao.compassos)]
            batidas = [(k, i, c) for k in range(secao.compassos)
                       for i, c in enumerate(_padrao_do_compasso(secao.baixo.padrao, k)) if c != "."]
            for n, (k, i, simbolo) in enumerate(batidas):
                t0 = tick_passo(inicio + k, i)
                if t0 >= limite_pausa:
                    continue
                if n + 1 < len(batidas):
                    pk, pi, _ = batidas[n + 1]
                    t1 = tick_passo(inicio + pk, pi)
                    if pk > k and midis[k + 1] != midis[k]:
                        t1 = min(t1, (inicio + k + 1) * TICKS_COMPASSO)
                else:
                    t1 = t_fim_secao
                t1 = min(t1, limite_pausa, t0 + TICKS_COMPASSO)
                dur = max(30, int((t1 - t0) * 0.95))
                notas_baixo.append((t0, dur, midis[k], _vel(VELOCIDADE[simbolo] * secao.baixo.volume)))

        # Sintes (com voice-leading e tétrades idênticos ao render)
        for camada in secao.sintes:
            lista = notas_sintes.setdefault(camada.instrumento, [])
            batidas = [(k, i, c) for k in range(secao.compassos)
                       for i, c in enumerate(_padrao_do_compasso(camada.padrao, k)) if c != "."]
            acorde_anterior: list[float] | None = None
            for n, (k, i, simbolo) in enumerate(batidas):
                t0 = tick_passo(inicio + k, i)
                if t0 >= limite_pausa:
                    continue
                if n + 1 < len(batidas):
                    t1 = tick_passo(inicio + batidas[n + 1][0], batidas[n + 1][1])
                else:
                    t1 = t_fim_secao
                t1 = min(t1, limite_pausa)
                dur = max(30, int((t1 - t0) * 0.95))
                notas = resolver_notas_camada(
                    analise, tom, camada, secao, fonte, k, n, plano.transpor_semitons, anterior=acorde_anterior
                )
                if camada.papel == "acordes":
                    acorde_anterior = notas
                vel = _vel(VELOCIDADE[simbolo] * camada.volume)
                for nota in notas:
                    lista.append((t0, dur, int(round(nota)), vel))

        # Vocal chops (melodia alvo em MIDI)
        if secao.chops and secao.chops.padrao:
            escala = ESCALAS[tom.modo]
            base = 60 + (tom.tonica % 12)
            base -= 12 if base > 66 else 0
            batidas = [(k, i, c) for k in range(secao.compassos)
                       for i, c in enumerate(_padrao_do_compasso(secao.chops.padrao, k)) if c != "."]
            for n, (k, i, simbolo) in enumerate(batidas):
                t0 = tick_passo(inicio + k, i)
                if t0 >= limite_pausa:
                    continue
                t1 = tick_passo(inicio + batidas[n + 1][0], batidas[n + 1][1]) if n + 1 < len(batidas) else t_fim_secao
                t1 = min(t1, limite_pausa, t0 + 2 * TICKS_PASSO)
                grau = secao.chops.graus[n % len(secao.chops.graus)]
                nota = base + escala[(grau - 1) % 7] + 12 * ((grau - 1) // 7) + plano.transpor_semitons
                notas_chops.append((t0, max(30, int((t1 - t0) * 0.92)), nota, _vel(VELOCIDADE[simbolo] * secao.chops.volume)))

        inicio += secao.compassos

    faixas = [_montar_track_eventos("Estrutura", meta_eventos)]
    if notas_bateria:
        faixas.append(_montar_track_notas("Bateria", canal=9, programa=None, notas=notas_bateria))
    if notas_baixo:
        faixas.append(_montar_track_notas("Baixo", canal=0, programa=38, notas=notas_baixo))
    for idx_inst, (instrumento, notas) in enumerate(sorted(notas_sintes.items()), start=1):
        if notas:
            canal = idx_inst if idx_inst < 9 else idx_inst + 1  # pula canal 9 (bateria GM)
            faixas.append(_montar_track_notas(
                instrumento.capitalize(),
                canal=canal % 16,
                programa=PROGRAMAS_GM.get(instrumento, 80),
                notas=notas,
            ))
    if notas_chops:
        faixas.append(_montar_track_notas("Vocal Chops", canal=5, programa=54, notas=notas_chops))

    cabecalho = b"MThd" + struct.pack(">IHHH", 6, 1, len(faixas), TPQN)
    caminho.parent.mkdir(parents=True, exist_ok=True)
    caminho.write_bytes(cabecalho + b"".join(faixas))
    return caminho


def _vel(ganho: float) -> int:
    return max(1, min(127, int(round(ganho * 100))))


def _vlq(valor: int) -> bytes:
    """Codifica inteiro não-negativo como Variable-Length Quantity (padrão SMF)."""
    valor = max(0, int(valor))
    grupos = [valor & 0x7F]
    valor >>= 7
    while valor:
        grupos.append((valor & 0x7F) | 0x80)
        valor >>= 7
    return bytes(reversed(grupos))


def _meta_tempo(bpm: float) -> bytes:
    us_por_seminima = max(1, int(round(60_000_000 / bpm)))
    return b"\xff\x51\x03" + us_por_seminima.to_bytes(3, "big")


def _meta_texto(tipo: int, texto: str) -> bytes:
    dados = texto.encode("utf-8")
    return bytes([0xFF, tipo]) + _vlq(len(dados)) + dados


def _montar_track_eventos(nome: str, eventos: list[tuple[int, int, bytes]]) -> bytes:
    todos = [(0, -1, _meta_texto(0x03, nome)), *eventos]
    todos.sort(key=lambda e: (e[0], e[1]))
    corpo = bytearray()
    ultimo_tick = 0
    for tick, _, dados in todos:
        corpo.extend(_vlq(tick - ultimo_tick))
        corpo.extend(dados)
        ultimo_tick = tick
    corpo.extend(b"\x00\xff\x2f\x00")  # End of Track
    return b"MTrk" + struct.pack(">I", len(corpo)) + bytes(corpo)


def _montar_track_notas(
    nome: str,
    canal: int,
    programa: int | None,
    notas: list[tuple[int, int, int, int]],
) -> bytes:
    eventos: list[tuple[int, int, bytes]] = []
    if programa is not None:
        eventos.append((0, 0, bytes([0xC0 | (canal & 0x0F), programa & 0x7F])))
    # Note Off (prioridade 1) vem antes de Note On (prioridade 2) no mesmo tick para evitar sobreposição
    for inicio, duracao, nota, vel in notas:
        n_clamped = max(0, min(127, int(nota)))
        v_clamped = max(1, min(127, int(vel)))
        eventos.append((inicio, 2, bytes([0x90 | (canal & 0x0F), n_clamped, v_clamped])))
        eventos.append((inicio + max(1, duracao), 1, bytes([0x80 | (canal & 0x0F), n_clamped, 0])))
    return _montar_track_eventos(nome, eventos)
