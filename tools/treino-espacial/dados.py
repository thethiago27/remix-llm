"""Músicas sintéticas multi-stem para o treino do diretor espacial (tarefa 48.5): os 9 sub-buses da Seção 5.3, renderizados em 44,1 kHz
sobre a grade do motor, e as entradas da rede calculadas por contrato_espacial.py, a mesma conta do app.

Cada música sorteia um estilo (house ou funk, o `kit_denso`), o BPM, um arranjo de seções com os 6 papéis e o condicionamento `espacial` de
cada seção (o padrão do kit na metade das seções, um sorteio uniforme em [0, 1] na outra metade, para a rede ver toda a faixa dos controles).
O que toca em cada seção segue o papel: a voz entra em frases no verso e no drop, o riser sobe no build, o impacto abre o drop, o breque fica
com o pad e a ambiência. Às vezes um bus some (ausente, como no app quando o plano não o tem).

Os sinais são simples de propósito (senos com harmônicos, ruído filtrado no domínio da frequência, envelopes exponenciais): o que a rede
aprende vem das features por batida (bandas, energia, caráter, estéreo e seção), não do timbre.

Licença MIT.
"""

import math
import os
from concurrent.futures import ProcessPoolExecutor
from pathlib import Path

import numpy as np

from contrato_espacial import N_CONDICOES, N_FEATURES, N_SLOTS, PAPEIS, SLOTS, TAXA, extrair, fronteiras

ESTILOS = ("house", "funk")
PADRAO = {"house": (0.72, 0.55, 0.65), "funk": (0.55, 0.40, 0.50)}
# os arranjos: (papel, compassos); a música corta os compassos pelo orçamento de batidas
ARRANJOS = (
    (("intro", 2), ("verso", 4), ("build", 2), ("drop", 4), ("breque", 2), ("build", 2), ("drop", 4), ("outro", 2)),
    (("intro", 2), ("build", 2), ("drop", 4), ("verso", 4), ("build", 1), ("drop", 4), ("outro", 2)),
    (("verso", 4), ("build", 2), ("drop", 4), ("breque", 2), ("drop", 2), ("outro", 1)),
    (("intro", 4), ("verso", 2), ("drop", 2), ("breque", 2), ("build", 2), ("drop", 4)),
)
# o quanto cada bus toca em cada papel (ganho linear; 0 cala)
PRESENCA = {
    "intro": {"bateria_chao": 0.3, "baixo_espacial": 0.0, "vocal_seco": 0.0, "bateria_aereos": 0.6, "harmonia_espacial": 0.9,
              "sintes_espacial": 0.3, "chops_espacial": 0.0, "vocal_ambiencia": 0.3, "fx": 0.4},
    "verso": {"bateria_chao": 0.8, "baixo_espacial": 0.8, "vocal_seco": 1.0, "bateria_aereos": 0.6, "harmonia_espacial": 0.6,
              "sintes_espacial": 0.3, "chops_espacial": 0.2, "vocal_ambiencia": 0.7, "fx": 0.2},
    "build": {"bateria_chao": 0.6, "baixo_espacial": 0.5, "vocal_seco": 0.5, "bateria_aereos": 0.9, "harmonia_espacial": 0.6,
              "sintes_espacial": 0.8, "chops_espacial": 0.5, "vocal_ambiencia": 0.6, "fx": 1.0},
    "drop": {"bateria_chao": 1.0, "baixo_espacial": 1.0, "vocal_seco": 0.8, "bateria_aereos": 1.0, "harmonia_espacial": 0.7,
             "sintes_espacial": 1.0, "chops_espacial": 0.9, "vocal_ambiencia": 0.7, "fx": 0.6},
    "breque": {"bateria_chao": 0.0, "baixo_espacial": 0.2, "vocal_seco": 0.6, "bateria_aereos": 0.2, "harmonia_espacial": 1.0,
               "sintes_espacial": 0.4, "chops_espacial": 0.3, "vocal_ambiencia": 1.0, "fx": 0.6},
    "outro": {"bateria_chao": 0.5, "baixo_espacial": 0.4, "vocal_seco": 0.0, "bateria_aereos": 0.5, "harmonia_espacial": 0.8,
              "sintes_espacial": 0.2, "chops_espacial": 0.0, "vocal_ambiencia": 0.4, "fx": 0.5},
}
AUSENTES_POSSIVEIS = ("sintes_espacial", "chops_espacial", "fx", "vocal_seco", "harmonia_espacial")


def _filtro(sinal, de_hz, ate_hz, inclinacao=1.0):
    """Um passa-faixa suave no domínio da frequência (o ruído colorido e os timbres): ganho 1 dentro, queda em potência fora."""
    n = sinal.shape[-1]
    f = np.fft.rfftfreq(n, 1 / TAXA)
    ganho = np.ones_like(f)
    if de_hz > 0:
        ganho *= 1 / (1 + (de_hz / np.maximum(f, 1e-3)) ** (2 * inclinacao))
    if ate_hz < TAXA / 2:
        ganho *= 1 / (1 + (f / ate_hz) ** (2 * inclinacao))
    return np.fft.irfft(np.fft.rfft(sinal, axis=-1) * ganho, n=n, axis=-1)


def _envelope(n, ataque_s, queda_s):
    t = np.arange(n) / TAXA
    return np.minimum(1, t / max(ataque_s, 1e-4)) * np.exp(-t / queda_s)


def _colocar(destino, inicio, evento):
    if inicio >= destino.shape[-1]:
        return
    fim = min(destino.shape[-1], inicio + evento.shape[-1])
    destino[..., inicio:fim] += evento[..., :fim - inicio]


def _tom(n, f0, harmonicos, rng, vibrato=0.0):
    t = np.arange(n) / TAXA
    fase = 2 * math.pi * f0 * (t + vibrato * np.sin(2 * math.pi * 5.5 * t) / (2 * math.pi * 5.5))
    return sum(a * np.sin(k * fase + rng.uniform(0, 2 * math.pi)) for k, a in harmonicos)


class Musica:
    """Uma música sintética: o arranjo, a grade, os buses e as entradas da rede."""

    def __init__(self, semente, batidas_maximas=128):
        rng = np.random.default_rng(semente)
        self.estilo = ESTILOS[int(rng.integers(2))]
        self.bpm = float(rng.uniform(118, 128) if self.estilo == "house" else rng.uniform(96, 132))
        arranjo = ARRANJOS[int(rng.integers(len(ARRANJOS)))]
        escala = float(rng.choice([0.5, 1.0]))
        secoes, total = [], 0
        for papel, compassos in arranjo:
            c = max(1, int(round(compassos * escala)))
            if 4 * (total + c) > batidas_maximas:
                break
            secoes.append([papel, c])
            total += c
        self.secoes = secoes
        self.compassos = total
        self.fronteiras = fronteiras(self.bpm, total)
        self.n = self.fronteiras[-1]
        base = PADRAO[self.estilo]
        self.espacial = []
        for _ in secoes:
            if rng.random() < 0.5:
                self.espacial.append(tuple(float(np.clip(v + rng.normal(0, 0.05), 0, 1)) for v in base))
            else:
                self.espacial.append(tuple(float(v) for v in rng.uniform(0, 1, 3)))
        self.ausentes = {b for b in AUSENTES_POSSIVEIS if rng.random() < 0.15}
        self.rng = rng

    # o início e o papel de cada compasso
    def _compassos(self):
        k = 0
        for s, (papel, c) in enumerate(self.secoes):
            for u in range(c):
                yield k, s, papel, u, c
                k += 1

    def _batida(self, compasso, posicao):
        """A amostra de uma posição em batidas (fracionária) dentro do compasso."""
        a = self.fronteiras
        t = 4 * compasso + int(posicao)
        frac = posicao - int(posicao)
        return int(a[t] + frac * (a[t + 1] - a[t]))

    def renderizar(self):
        """Os 9 buses, [2, n] em float32 (o vocal seco mono, como no app); os ausentes ficam de fora."""
        rng, n = self.rng, self.n
        buses = {nome: np.zeros((2, n)) for nome in SLOTS}
        raiz = float(rng.uniform(41, 62))  # a nota do baixo, em Hz
        acordes = [raiz * 2 ** (g / 12) for g in rng.choice([0, 3, 5, 7, 8, 10], size=4, replace=False)]
        f0_da_voz = float(rng.uniform(150, 330))
        voz_em_frase = np.zeros(n)
        denso = self.estilo == "funk"
        for compasso, s, papel, u, c in self._compassos():
            p = PRESENCA[papel]
            nota = acordes[(compasso // 2) % len(acordes)]
            # o chão: bumbo (e o corpo da caixa) — o padrão do funk é mais quebrado
            posicoes_do_bumbo = [0, 1, 2, 3] if not denso else sorted(rng.choice([0, 0.75, 1.5, 2, 2.5, 3, 3.75], size=4, replace=False))
            for pos in posicoes_do_bumbo:
                m = int(0.35 * TAXA)
                t = np.arange(m) / TAXA
                fase = 2 * math.pi * np.cumsum(48 + 110 * np.exp(-t / 0.03)) / TAXA
                bumbo = np.sin(fase) * _envelope(m, 0.001, 0.18) * 0.9 * p["bateria_chao"]
                _colocar(buses["bateria_chao"], self._batida(compasso, pos), np.stack([bumbo, bumbo]))
            for pos in (1, 3):
                m = int(0.2 * TAXA)
                corpo = (np.sin(2 * math.pi * 185 * np.arange(m) / TAXA) * 0.4 + _filtro(rng.normal(0, 0.3, m), 0, 900)) * _envelope(m, 0.001, 0.07)
                _colocar(buses["bateria_chao"], self._batida(compasso, pos), np.stack([corpo, corpo]) * 0.6 * p["bateria_chao"])
                ar = _filtro(rng.normal(0, 0.5, (2, m)), 1500, 9000) * _envelope(m, 0.001, 0.09)
                _colocar(buses["bateria_aereos"], self._batida(compasso, pos), ar * 0.7 * p["bateria_aereos"])
            # os chimbais: colcheias, semicolcheias no funk e no drop
            passo = 0.25 if denso or papel == "drop" else 0.5
            for k in range(int(4 / passo)):
                m = int(0.06 * TAXA)
                chimbal = _filtro(rng.normal(0, 0.4, (2, m)), 7000, 16000) * _envelope(m, 0.0005, 0.02)
                acento = 1.0 if k % 2 else 0.6
                _colocar(buses["bateria_aereos"], self._batida(compasso, k * passo), chimbal * acento * p["bateria_aereos"])
            if u == 0 and papel in ("drop", "build"):  # o prato da entrada
                m = int(1.5 * TAXA)
                prato = _filtro(rng.normal(0, 0.4, (2, m)), 4000, 18000) * _envelope(m, 0.001, 0.6)
                _colocar(buses["bateria_aereos"], self._batida(compasso, 0), prato * p["bateria_aereos"])
            # o baixo: o contratempo do house, as semínimas sincopadas do funk
            for pos in ([0.5, 1.5, 2.5, 3.5] if not denso else [0, 0.75, 1.5, 2.25, 3]):
                m = int(0.3 * TAXA)
                baixo = _tom(m, nota, [(1, 1.0), (2, 0.35), (3, 0.12)], rng) * _envelope(m, 0.005, 0.15) * 0.6 * p["baixo_espacial"]
                _colocar(buses["baixo_espacial"], self._batida(compasso, pos), np.stack([baixo, baixo]))
            # a harmonia: um pad de compasso inteiro, desafinado entre L e R (a largura natural)
            m = self._batida(compasso, 3.999) - self._batida(compasso, 0)
            pad = np.zeros((2, m))
            for g in (0, 4, 7, 12):
                f = nota * 4 * 2 ** (g / 12)
                for lado, desafino in ((0, -0.004), (1, 0.004)):
                    pad[lado] += _tom(m, f * (1 + desafino), [(1, 0.3), (2, 0.1), (3, 0.05)], rng)
            pad *= np.minimum(1, np.arange(m) / (0.15 * TAXA)) * 0.25 * p["harmonia_espacial"]
            _colocar(buses["harmonia_espacial"], self._batida(compasso, 0), pad)
            # os sintes: arpejo em semicolcheias, brilhante, que abre no build
            if p["sintes_espacial"] > 0:
                for k in range(16):
                    m = int(0.12 * TAXA)
                    f = nota * 8 * 2 ** (int(rng.choice([0, 3, 7, 10, 12])) / 12)
                    brilho = 1 + (u / max(1, c - 1) if papel == "build" else 0)
                    nota_ = _tom(m, f, [(k_, 0.5 / k_ ** (1.2 / brilho)) for k_ in range(1, 9)], rng) * _envelope(m, 0.002, 0.05)
                    lado = 0.5 + 0.4 * math.sin(k * math.pi / 4)
                    _colocar(buses["sintes_espacial"], self._batida(compasso, k / 4),
                             np.stack([nota_ * (1 - lado), nota_ * lado]) * 0.5 * p["sintes_espacial"])
            # os chops: estalos curtos de voz, em semicolcheias sorteadas
            if p["chops_espacial"] > 0:
                for k in rng.choice(16, size=int(rng.integers(2, 7)), replace=False):
                    m = int(rng.uniform(0.06, 0.15) * TAXA)
                    chop = _tom(m, f0_da_voz * 2 ** (int(rng.choice([0, 5, 7, 12])) / 12),
                                [(1, 0.5), (2, 0.4), (3, 0.35), (5, 0.3), (8, 0.2), (12, 0.12)], rng) * _envelope(m, 0.003, 0.05)
                    _colocar(buses["chops_espacial"], self._batida(compasso, k / 4), np.stack([chop, chop * 0.9]) * 0.7 * p["chops_espacial"])
            # a voz: frases de 2 a 6 batidas com sílabas, nos papéis que a têm
            if p["vocal_seco"] > 0 and rng.random() < 0.8:
                inicio = float(rng.choice([0, 0.5, 1]))
                duracao = float(rng.uniform(2, min(4 - inicio, 3.5)))
                a, b = self._batida(compasso, inicio), self._batida(compasso, inicio + duracao)
                m = b - a
                silabas = 0.55 + 0.45 * np.abs(np.sin(math.pi * np.arange(m) / TAXA * rng.uniform(3, 6)))
                voz = _tom(m, f0_da_voz * 2 ** (int(rng.choice([0, 2, 3, 5])) / 12),
                           [(1, 0.6), (2, 0.5), (3, 0.45), (4, 0.4), (6, 0.35), (8, 0.25), (11, 0.18), (14, 0.12)], rng, vibrato=0.01)
                voz *= silabas * np.minimum(1, np.arange(m) / (0.02 * TAXA)) * np.minimum(1, np.arange(m)[::-1] / (0.05 * TAXA))
                voz *= 0.5 * p["vocal_seco"]
                _colocar(buses["vocal_seco"], a, np.stack([voz, voz]))
                _colocar(voz_em_frase, a, np.abs(voz))
            # o fx: riser no build, impacto no drop, varredura no breque
            if papel == "build":
                m = self._batida(compasso, 3.999) - self._batida(compasso, 0)
                progresso = (u + np.arange(m) / m) / c
                riser = _filtro(rng.normal(0, 0.3, (2, m)), 800 + 6000 * float(progresso[-1]) * 0.5, 14000) * progresso ** 2
                riser += 0.2 * np.sin(2 * math.pi * np.cumsum(300 + 2500 * progresso) / TAXA) * progresso
                _colocar(buses["fx"], self._batida(compasso, 0), riser * p["fx"])
            elif u == 0 and papel == "drop":
                m = int(2.0 * TAXA)
                impacto = (np.sin(2 * math.pi * 45 * np.arange(m) / TAXA) * 0.5 + _filtro(rng.normal(0, 0.4, m), 200, 6000)) * _envelope(m, 0.001, 0.5)
                _colocar(buses["fx"], self._batida(compasso, 0), np.stack([impacto, impacto * 0.8]) * p["fx"])
            elif papel in ("breque", "intro", "outro") and u % 2 == 0:
                m = self._batida(compasso, 3.999) - self._batida(compasso, 0)
                varredura = _filtro(rng.normal(0, 0.2, (2, m)), 2000, 12000) * np.sin(math.pi * np.arange(m) / m) * p["fx"]
                _colocar(buses["fx"], self._batida(compasso, 0), varredura)
        # a ambiência da voz: a cauda da voz (ruído descorrelacionado na banda da voz, seguindo o envelope dela) e a do pad
        nucleo = np.exp(-np.arange(int(1.2 * TAXA)) / (0.35 * TAXA))
        tamanho = 1 << int(math.ceil(math.log2(n + len(nucleo))))
        cauda = np.fft.irfft(np.fft.rfft(voz_em_frase, tamanho) * np.fft.rfft(nucleo, tamanho), tamanho)[:n] / (0.35 * TAXA)
        ambiencia = _filtro(rng.normal(0, 1.0, (2, n)), 400, 6000) * cauda * 0.9
        papel_da_amostra = np.zeros(n)
        for compasso, s, papel, u, c in self._compassos():
            papel_da_amostra[self._batida(compasso, 0):self._batida(compasso, 3.999) + 1] = PRESENCA[papel]["vocal_ambiencia"]
        buses["vocal_ambiencia"] = ambiencia * papel_da_amostra + 0.15 * buses["harmonia_espacial"][::-1] * papel_da_amostra
        saida = {}
        for nome, bus in buses.items():
            if nome in self.ausentes:
                continue
            bus = np.clip(bus, -1, 1).astype(np.float32)
            saida[nome] = bus[:1] if nome == "vocal_seco" else bus
        return saida

    def entradas(self):
        """`entrada` [9, T, 24], `condicao` [T, 4], `mascara` [T] (float32) e o dB de energia [9, T]."""
        secoes = [(4 * c, papel, esp) for (papel, c), esp in zip(self.secoes, self.espacial)]
        return extrair(self.renderizar(), self.fronteiras, secoes, self.estilo == "funk")


def _uma(argumentos):
    semente, batidas_maximas = argumentos
    musica = Musica(semente, batidas_maximas)
    entrada, condicao, mascara, energia = musica.entradas()
    return entrada, condicao, energia.astype(np.float32)


def gerar(quantas, semente=0, batidas_maximas=128, processos=4):
    """`quantas` músicas, em paralelo: uma lista de (entrada [9, T, 24], condicao [T, 4], energia_db [9, T]).

    4 processos por padrão: a geração esbarra na banda de memória (o áudio longo em float64), e num Apple Silicon de 16 GB 4 workers
    renderam o mesmo que 10 (0,72 contra 0,70 s por música; 1,0 com um só), com um quarto da RAM.
    """
    trabalhos = [(semente * 1_000_003 + i, batidas_maximas) for i in range(quantas)]
    # Uma thread de BLAS e FFT por processo: sem isso, cada worker abre as suas, e a máquina passa o tempo trocando de thread (em
    # 10/12/2026, 10 workers davam load 50, 20% de CPU cada e mais de uma hora para 4.224 músicas; com uma thread, 1,3 s por música
    # em cada núcleo). Só os workers herdam o ambiente, criados dentro do `with`; o do processo do treino volta como estava.
    antes = {nome: os.environ.get(nome) for nome in _LIMITES_DE_THREADS}
    os.environ.update({nome: "1" for nome in _LIMITES_DE_THREADS})
    try:
        with ProcessPoolExecutor(max_workers=processos) as executor:
            return list(executor.map(_uma, trabalhos, chunksize=2))
    finally:
        for nome, valor in antes.items():
            if valor is None:
                os.environ.pop(nome, None)
            else:
                os.environ[nome] = valor


_LIMITES_DE_THREADS = ("VECLIB_MAXIMUM_THREADS", "OMP_NUM_THREADS", "OPENBLAS_NUM_THREADS", "MKL_NUM_THREADS")


def gravar(caminho, musicas):
    """O conjunto num .npz sem pickle: tudo concatenado no eixo T, com as fronteiras de cada música."""
    t = np.cumsum([0] + [m[0].shape[1] for m in musicas])
    np.savez(caminho, inicios=t, entrada=np.concatenate([m[0] for m in musicas], axis=1),
             condicao=np.concatenate([m[1] for m in musicas], axis=0), energia=np.concatenate([m[2] for m in musicas], axis=1))


def ler(caminho):
    with np.load(caminho, allow_pickle=False) as d:
        t, e, c, g = d["inicios"], d["entrada"], d["condicao"], d["energia"]
    assert e.shape[0] == N_SLOTS and e.shape[2] == N_FEATURES and c.shape[1] == N_CONDICOES
    return [(e[:, a:b], c[a:b], g[:, a:b]) for a, b in zip(t[:-1], t[1:])]


def conjunto(pasta, quantas, semente, batidas_maximas=128):
    """O conjunto em cache em `pasta` (gerado na primeira vez)."""
    caminho = Path(pasta) / f"sinteticas-{quantas}-{semente}-{batidas_maximas}.npz"
    if not caminho.exists():
        caminho.parent.mkdir(parents=True, exist_ok=True)
        gravar(caminho, gerar(quantas, semente, batidas_maximas))
    return ler(caminho)


assert set(PAPEIS) == set(PRESENCA)
