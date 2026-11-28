"""Transforma o plano em áudio. É determinístico: mesmo plano + mesmos stems = mesmo remix.

Ideia central: tudo é posicionado numa grade de compassos no BPM novo. Cada compasso da original
é esticado individualmente até caber exatamente num compasso do remix, o que também corrige
músicas cujo andamento oscila (gravações ao vivo).
"""
from __future__ import annotations

from dataclasses import dataclass
from functools import partial
from pathlib import Path

import numpy as np
import pedalboard as pb
import pyloudnorm as pyln
from scipy.signal import butter, sosfilt, sosfiltfilt

from .chops import BancoDeSilabas
from .dominio import Analise, Plano, SecaoDoPlano, Sinte
from .instrumentos import caixa_de_rolo, impacto, nota_slap, tocar
from .sintese import SR, KitDeBateria, nota_808, nota_de_baixo, ruido_branco, sirene

PASSOS = 16
CROSSFADE = int(0.006 * SR)  # emenda entre compassos esticados
CAUDA = int(2.5 * SR)  # espaço para o reverb terminar depois do último compasso
LUFS_ALVO = {"house": -10.0, "funk": -8.0}  # funk é mais alto e mais esmagado
VELOCIDADE = {"x": 1.0, "o": 0.45}
GANHO_BATERIA = {"kick": 1.0, "clap": 0.55, "hat": 0.4, "perc": 0.5}
GANHO_808 = 0.75
VOCAL_RELATIVO_LUFS = {"house": 1.0, "funk": 0.0}  # house: vocal na frente; funk: batida e voz no mesmo nível
HARMONIA_RELATIVA_LUFS = {"house": -6.0, "funk": -9.0}
CHOPS_RELATIVO_LUFS = -1.0  # os chops são o gancho: quase no nível da base
SINTES_RELATIVO_LUFS = -2.0  # sintetizadores logo abaixo da base, como em EDM comercial
# ganho, profundidade do sidechain, reverb (sala, molhado), delay pontuado (mistura)
TRATAMENTO_DOS_SINTES = {
    "supersaw": (0.5, 0.75, (0.75, 0.22), 0.0),
    "pluck": (0.8, 0.45, (0.5, 0.15), 0.25),
    "piano": (0.9, 0.3, (0.4, 0.12), 0.0),
    "orgao": (0.7, 0.45, (0.3, 0.08), 0.0),
}  # cama por baixo da bateria; no funk, mais baixa
ESCALAS = {"maior": (0, 2, 4, 5, 7, 9, 11), "menor": (0, 2, 3, 5, 7, 8, 10)}


@dataclass(frozen=True)
class MarcoDoRemix:
    nome: str
    inicio_s: float
    compassos: int
    fonte: str
    vocal: str


@dataclass(frozen=True)
class ResultadoRender:
    audio: np.ndarray
    marcos: list[MarcoDoRemix]
    buses: dict[str, np.ndarray]
    fim_musical: int
    lufs_alvo: float


@dataclass
class _Trecho:
    """Um pedaço de vocal já posicionado: audio começa em `posicao`; só [inicio_som, fim_som) soa."""

    posicao: int
    audio: np.ndarray
    inicio_som: int
    fim_som: int
    picotado: bool = False  # stutter: o corte é proposital, então é ele quem cede numa sobreposição


@dataclass(frozen=True)
class _Corte:
    cabeca: int
    cauda: int
    rampa_cabeca: int
    rampa_cauda: int


class _DetectorDePausas:
    """Acha pausas da voz (respirações, fim de frase) para cortar sem picotar palavras.

    O limiar é relativo ao vocal inteiro (24 dB abaixo do percentil 95), então funciona igual em
    qualquer trecho. Prefere pausas longas (fim de frase); se não houver, aceita pausas entre palavras.
    """

    HOP = 0.01
    LIMIAR_DB = -24.0
    PAUSA_DE_FRASE = 0.12
    PAUSA_DE_PALAVRA = 0.05

    def __init__(self, vocal: np.ndarray, sr: int):
        self._sr = sr
        self._hop = int(self.HOP * sr)
        envelope = self._envelope(vocal)
        self._limiar = np.percentile(envelope[envelope > 1e-6], 95) * 10 ** (self.LIMIAR_DB / 20) if (envelope > 1e-6).any() else 0.0

    def _envelope(self, audio: np.ndarray) -> np.ndarray:
        mono = audio.mean(axis=0)
        n = len(mono) // self._hop
        return np.sqrt((mono[: n * self._hop].reshape(n, self._hop) ** 2).mean(axis=1))

    def aparar(self, audio: np.ndarray, comeco: int, fim: int, antes: int, depois: int, janela: int) -> _Corte:
        """Onde o vocal deve começar e terminar (em amostras de `audio`), perto de `comeco` e `fim`.

        antes: quanto o começo pode recuar (anacruse). depois: quanto a frase pode passar do fim.
        janela: até onde procurar uma pausa para pular um pedaço de frase (no começo) ou cortar antes
        dela (no fim). Sem pausa nenhuma (voz contínua), o corte fica no compasso com rampa longa.
        """
        quieto = self._envelope(audio) < self._limiar
        f = lambda amostra: min(max(amostra // self._hop, 0), len(quieto))  # noqa: E731
        a = lambda frame: frame * self._hop  # noqa: E731
        curta, longa = int(0.01 * self._sr), int(0.08 * self._sr)

        # começo: já está quieto? senão a frase começou antes (anacruse) ou é um pedaço a pular
        cabeca, rampa_cabeca = comeco, curta
        if not self._quieto_em(quieto, f(comeco)):
            pausa = self._ultima_pausa(quieto, f(comeco - antes), f(comeco))
            if pausa is not None:
                cabeca = a(pausa[1])  # começa onde a frase começa, mesmo antes do compasso
            else:
                pausa = self._primeira_pausa(quieto, f(comeco), f(comeco + janela))
                cabeca, rampa_cabeca = (a(pausa[0]), curta) if pausa is not None else (comeco, longa)

        # fim: já está quieto? senão deixa a frase terminar ou corta antes de ela começar
        cauda, rampa_cauda = fim, int(0.025 * self._sr)
        if not self._quieto_em(quieto, f(fim)):
            pausa = self._primeira_pausa(quieto, f(fim), f(fim + depois))
            if pausa is not None:
                cauda = a(pausa[0]) + int(0.03 * self._sr)
            else:
                pausa = self._ultima_pausa(quieto, f(max(cabeca, fim - janela)), f(fim))
                cauda, rampa_cauda = (a(pausa[1]), curta) if pausa is not None else (fim, longa)
        return _Corte(cabeca, max(cauda, cabeca), rampa_cabeca, rampa_cauda)

    def pausa_antes(self, audio: np.ndarray, ate: int, desde: int) -> int | None:
        """Amostra onde começa a última pausa da voz em [desde, ate), ou None se já está quieto em `ate`."""
        ate = min(max(ate, 0), audio.shape[1])
        desde = min(max(desde, 0), ate)
        quieto = self._envelope(audio) < self._limiar
        if self._quieto_em(quieto, ate // self._hop):
            return None
        pausa = self._ultima_pausa(quieto, desde // self._hop, ate // self._hop)
        return min(pausa[0] * self._hop + int(0.03 * self._sr), ate) if pausa is not None else None

    def _quieto_em(self, quieto: np.ndarray, frame: int) -> bool:
        janela = quieto[max(frame - 2, 0) : frame + 3]
        return len(janela) > 0 and bool(janela.all())

    def _pausas(self, quieto: np.ndarray, de: int, ate: int, minimo: float) -> list[tuple[int, int]]:
        """Trechos quietos [início, fim) em frames, com pelo menos `minimo` segundos, dentro de [de, ate)."""
        de, ate = max(de, 0), min(ate, len(quieto))
        pausas, inicio = [], None
        for i in range(de, ate):
            if quieto[i] and inicio is None:
                inicio = i
            elif not quieto[i] and inicio is not None:
                pausas.append((inicio, i))
                inicio = None
        if inicio is not None:
            pausas.append((inicio, ate))
        frames_minimos = int(minimo / self.HOP)
        return [p for p in pausas if p[1] - p[0] >= frames_minimos]

    def _primeira_pausa(self, quieto, de, ate):
        for minimo in (self.PAUSA_DE_FRASE, self.PAUSA_DE_PALAVRA):
            pausas = self._pausas(quieto, de, ate, minimo)
            if pausas:
                return pausas[0]
        return None

    def _ultima_pausa(self, quieto, de, ate):
        for minimo in (self.PAUSA_DE_FRASE, self.PAUSA_DE_PALAVRA):
            pausas = self._pausas(quieto, de, ate, minimo)
            if pausas:
                return pausas[-1]
        return None


@dataclass(frozen=True)
class _Grade:
    bpm: float
    sr: int
    swing: float = 0.0  # fração de semicolcheia que as semicolcheias pares (2ª e 4ª de cada tempo) atrasam

    def amostra(self, compasso: float) -> int:
        return int(round(compasso * 240.0 / self.bpm * self.sr))

    def passo(self, compasso: int, passo: int) -> int:
        atraso = self.swing if passo % 2 == 1 else 0.0
        return self.amostra(compasso + (passo + atraso) / PASSOS)


class Renderizador:
    def __init__(self, analise: Analise, stems: dict[str, np.ndarray], kit: KitDeBateria | None = None,
                 sr: int = SR, pasta_samples: Path | None = None):
        self._analise = analise
        self._stems = stems  # "vocal" e, se houver, "bateria" e "harmonia"; estéreo (2, amostras)
        self._kit_fixo = kit  # sem kit fixo, usa o do plano (house/funk), com samples da pasta se houver
        self._pasta_samples = pasta_samples
        self._sr = sr
        self._cache: dict[tuple, np.ndarray] = {}
        self._pausas = _DetectorDePausas(stems["vocal"], sr)
        self._silabas = BancoDeSilabas(stems["vocal"], sr, analise)
        self._notas_cache: dict[tuple, np.ndarray] = {}
        self._caixas_de_rolo = [caixa_de_rolo(sr, pitch_semitons=p) for p in (0.0, 0.75, 1.5, 2.25, 3.0)]

    def renderizar(self, plano: Plano) -> tuple[np.ndarray, list[MarcoDoRemix]]:
        resultado = self.renderizar_com_buses(plano)
        return resultado.audio, resultado.marcos

    def renderizar_com_buses(self, plano: Plano) -> ResultadoRender:
        grade = _Grade(plano.bpm, self._sr, plano.swing)
        self._tom = plano.tom or self._analise.tonalidade  # escala de melodias, chops e graus
        self._silabas.tonalidade = self._tom
        self._kit = self._kit_fixo or KitDeBateria.carregar(self._pasta_samples, self._sr, plano.kit)
        fim_musical = grade.amostra(plano.total_compassos)
        n = fim_musical + CAUDA
        vocal, bateria, bateria_original, baixo, baixo_808, harmonia, chops, fx = (
            np.zeros((2, n), np.float32) for _ in range(8))

        kicks: list[int] = []
        marcos: list[MarcoDoRemix] = []
        trechos_vocal: list[_Trecho] = []
        camadas: dict[str, np.ndarray] = {}
        inicio = 0
        for secao in plano.secoes:
            marcos.append(MarcoDoRemix(secao.nome, grade.amostra(inicio) / self._sr, secao.compassos,
                                       secao.fonte or "-", secao.vocal))
            trechos_vocal += self._trechos_de_vocal(secao, inicio, grade, plano.transpor_semitons)
            if secao.bateria_original:
                self._colocar_bateria_original(secao, inicio, grade, bateria_original)
            if secao.harmonia_original:
                self._colocar_harmonia(secao, inicio, grade, harmonia, plano.transpor_semitons)
            kicks += self._programar_bateria(secao, inicio, grade, bateria)
            if secao.chops:
                self._programar_chops(secao, inicio, grade, chops, plano.transpor_semitons)
            for camada in secao.sintes:
                bus = camadas.setdefault(camada.instrumento, np.zeros((2, n), np.float32))
                self._programar_sinte(camada, secao, inicio, grade, bus, plano.transpor_semitons)
            bus_baixo = baixo_808 if secao.baixo.timbre == "808" else baixo
            self._programar_baixo(secao, inicio, grade, bus_baixo, plano.transpor_semitons, plano.kit == "funk")
            inicio += secao.compassos

        compasso = grade.amostra(1) - grade.amostra(0)
        for trecho in _resolver_sobreposicoes(trechos_vocal, self._pausas, compasso, self._sr):
            _somar(vocal, trecho.posicao, trecho.audio)
        baixo *= self._sidechain(kicks, n)
        if plano.kit == "funk":
            bateria, baixo_808 = _pegada_de_funk(bateria, baixo_808, self._sr)
        elif baixo_808.any() and kicks:
            # no house/big room/garage, o 808 dá espaço ao kick para não embolar o sub-grave
            baixo_808 *= self._sidechain(kicks, n, profundidade=0.65, recuperacao_s=0.06)
        bateria_mix = bateria + 0.9 * bateria_original
        baixo_mix = baixo + GANHO_808 * baixo_808
        base = bateria_mix + baixo_mix
        musica = base.copy()

        buses_instrumentais: dict[str, np.ndarray] = {}
        if bateria_mix.any():
            buses_instrumentais["bateria"] = bateria_mix
        if baixo_mix.any():
            buses_instrumentais["baixo"] = baixo_mix
        if harmonia.any():
            # o grave fica com o baixo novo: passa-alta de 4ª ordem (o do pedalboard é de 1ª e deixa o baixo original vazar)
            harmonia = sosfiltfilt(butter(4, 180, "highpass", fs=self._sr, output="sos"), harmonia, axis=1).astype(np.float32)
            harmonia *= self._sidechain(kicks, n, profundidade=0.6, recuperacao_s=0.12)  # abre espaço para o kick
            harmonia_mix = (harmonia * _ganho_relativo(harmonia, base, HARMONIA_RELATIVA_LUFS[plano.kit], self._sr)).astype(np.float32)
            musica += harmonia_mix
            buses_instrumentais["harmonia"] = harmonia_mix
        if chops.any():
            chops = _tratar_chops(chops, grade, self._sr)
            chops_mix = (chops * _ganho_relativo(chops, base, CHOPS_RELATIVO_LUFS, self._sr)).astype(np.float32)
            musica += chops_mix
            buses_instrumentais["chops"] = chops_mix
        if camadas:
            sintes = self._tratar_sintes(camadas, kicks, grade)
            sintes_mix = (sintes * _ganho_relativo(sintes, base, SINTES_RELATIVO_LUFS, self._sr)).astype(np.float32)
            musica += sintes_mix
            buses_instrumentais["sintes"] = sintes_mix
        self._aplicar_efeitos(plano, grade, musica, fx, list(buses_instrumentais.values()))
        if fx.any() and musica.any():
            ganho_fx = float(np.clip(_ganho_relativo(fx, musica, -6.0, self._sr), 0.35, 2.0))
            fx *= ganho_fx
        vocal = self._tratar_vocal(vocal, plano, grade)
        vocal_mix = (vocal * _ganho_relativo(vocal, musica, VOCAL_RELATIVO_LUFS[plano.kit], self._sr)).astype(np.float32)
        mix = vocal_mix + musica + fx
        lufs_alvo = LUFS_ALVO[plano.kit]
        audio = self._masterizar(mix, fim_musical, lufs_alvo, plano.kit == "funk")

        buses: dict[str, np.ndarray] = dict(buses_instrumentais)
        if vocal_mix.any():
            buses["vocal"] = vocal_mix
        if fx.any():
            buses["fx"] = fx
        return ResultadoRender(audio=audio, marcos=marcos, buses=buses, fim_musical=fim_musical, lufs_alvo=lufs_alvo)

    # ---------- vocal e bateria original: compassos da original esticados para a grade nova ----------

    def _trechos_de_vocal(self, secao: SecaoDoPlano, inicio: int, grade: _Grade, transpor: int) -> list[_Trecho]:
        """O vocal de uma seção, cortado só em pausas da voz.

        normal: a frase que atravessa o fim da seção termina no compasso seguinte (ou é cortada antes
        de começar); a que começa até um tempo antes do compasso (anacruse) entra inteira.
        loop: a unidade do loop é aparada nas pausas antes de repetir.
        stutter: o picotado é proposital, fica como está.
        """
        if secao.vocal == "nenhum":
            return []
        fonte = self._analise.secao(secao.fonte)
        a0 = grade.amostra(inicio)
        if secao.vocal == "stutter":
            trechos = []
            for k in range(secao.compassos):
                a = grade.amostra(inicio + k)
                alvo = grade.amostra(inicio + k + 1) - a
                origem = fonte.compasso_inicio + k % min(2, fonte.compassos)
                picotado = _picotar(self._compasso_esticado("vocal", origem, alvo, transpor), alvo,
                                    _divisoes_do_stutter(k, secao.compassos), self._sr)
                trechos.append(_Trecho(a, picotado, a, a + alvo, picotado=True))
            return trechos

        if secao.vocal == "loop":
            n = min(secao.loop_compassos, fonte.compassos)
            unidade = self._compassos_esticados(fonte.compasso_inicio, n, inicio, grade, transpor)
            compasso = grade.amostra(inicio + 1) - a0
            corte = self._pausas.aparar(unidade, 0, unidade.shape[1] - CROSSFADE, antes=0, depois=0, janela=compasso)
            unidade = _recortar(unidade, corte)
            return [
                _Trecho(grade.amostra(inicio + k), unidade, grade.amostra(inicio + k) + corte.cabeca,
                        grade.amostra(inicio + k) + corte.cauda)
                for k in range(0, secao.compassos, n)
            ]

        # normal: divide por ciclo da fonte para que repetições internas também cortem em pausas da voz
        trechos: list[_Trecho] = []
        compasso = grade.amostra(inicio + 1) - a0
        deslocamento = 0
        while deslocamento < secao.compassos:
            n_bloco = min(fonte.compassos, secao.compassos - deslocamento)
            primeiro = fonte.compasso_inicio
            ultimo = fonte.compasso_inicio + n_bloco - 1
            origens = [primeiro - 1] + list(range(primeiro, ultimo + 1)) + [ultimo + 1]
            ini_bloco = inicio + deslocamento
            buffer = self._compassos_por_origem(origens, ini_bloco - 1, grade, transpor)
            inicio_buffer = grade.amostra(ini_bloco - 1)
            comeco = grade.amostra(ini_bloco) - inicio_buffer
            fim = grade.amostra(ini_bloco + n_bloco) - inicio_buffer
            corte = self._pausas.aparar(buffer, comeco, fim, antes=compasso // 4, depois=compasso, janela=compasso)
            buffer = _recortar(buffer, corte)
            trechos.append(_Trecho(inicio_buffer, buffer, inicio_buffer + corte.cabeca, inicio_buffer + corte.cauda))
            deslocamento += n_bloco
        return trechos

    def _compassos_esticados(self, origem: int, n: int, inicio: int, grade: _Grade, transpor: int) -> np.ndarray:
        return self._compassos_por_origem(list(range(origem, origem + n)), inicio, grade, transpor)

    def _compassos_por_origem(self, origens: list[int], inicio: int, grade: _Grade, transpor: int,
                              stem: str = "vocal") -> np.ndarray:
        """Compassos da original (em qualquer ordem) esticados em sequência na grade nova."""
        a0 = grade.amostra(inicio)
        buffer = np.zeros((2, grade.amostra(inicio + len(origens)) - a0 + CROSSFADE), np.float32)
        for k, origem in enumerate(origens):
            if not 0 <= origem < self._analise.n_compassos:
                continue
            a = grade.amostra(inicio + k)
            alvo = grade.amostra(inicio + k + 1) - a
            _somar(buffer, a - a0, self._compasso_esticado(stem, origem, alvo, transpor))
        return buffer

    def _colocar_harmonia(self, secao: SecaoDoPlano, inicio: int, grade: _Grade, bus: np.ndarray, transpor: int):
        """Os mesmos compassos da fonte que o vocal usa, então acordes e melodia combinam."""
        fonte = self._analise.secao(secao.fonte)
        origens = [fonte.compasso_inicio + k % _ciclo(secao, fonte.compassos) for k in range(secao.compassos)]
        trecho = self._compassos_por_origem(origens, inicio, grade, transpor, stem="harmonia")
        _aplicar_fades(trecho, int(0.015 * self._sr))
        _somar(bus, grade.amostra(inicio), trecho)

    def _colocar_bateria_original(self, secao: SecaoDoPlano, inicio: int, grade: _Grade, bus: np.ndarray):
        fonte = self._analise.secao(secao.fonte)
        origens = [fonte.compasso_inicio + k % fonte.compassos for k in range(secao.compassos)]
        trecho = self._compassos_por_origem(origens, inicio, grade, 0, stem="bateria")
        if secao.kick and trecho.shape[1] >= 16:
            # quando há kick novo, limpa o sub-grave da bateria original para evitar choque de fase
            trecho = sosfiltfilt(butter(4, 140, "highpass", fs=self._sr, output="sos"), trecho, axis=1).astype(np.float32)
        _somar(bus, grade.amostra(inicio), trecho)

    def _compasso_esticado(self, stem: str, indice: int, alvo: int, transpor: int) -> np.ndarray:
        chave = (stem, indice, alvo, transpor)
        if chave in self._cache:
            return self._cache[chave]
        audio = self._stems[stem]
        inicios = self._analise.inicios_compasso
        s0, s1 = int(round(inicios[indice] * self._sr)), int(round(inicios[indice + 1] * self._sr))
        fator = (s1 - s0) / alvo  # > 1 acelera
        trecho = audio[:, s0 : s1 + int(round(CROSSFADE * fator))]
        if trecho.shape[1] < 2048:
            resultado = np.zeros((2, alvo + CROSSFADE), np.float32)
        else:
            opcoes = _opcoes_time_stretch(stem)
            esticado = pb.time_stretch(
                np.ascontiguousarray(trecho),
                self._sr,
                stretch_factor=fator,
                pitch_shift_in_semitones=float(transpor),
                **opcoes,
            )
            resultado = _ajustar_tamanho(esticado, alvo + CROSSFADE)
            _aplicar_fades(resultado, CROSSFADE)
        self._cache[chave] = resultado
        return resultado

    # ---------- partes programadas: é aqui que entra a lib de instrumentos ----------

    def _programar_bateria(self, secao: SecaoDoPlano, inicio: int, grade: _Grade, bus: np.ndarray) -> list[int]:
        kicks = []
        sons = {"kick": self._kit.kick, "clap": self._kit.clap, "hat": self._kit.hat, "perc": self._kit.perc}
        for k in range(secao.compassos):
            virada = "virada" in secao.fx and k == secao.compassos - 1
            padroes = {nome: _padrao_do_compasso(p, k) for nome, p in
                       (("kick", secao.kick), ("clap", secao.clap), ("hat", secao.hat), ("perc", secao.perc))}
            if virada:
                padroes["clap"] = "x" * PASSOS
            for nome, padrao in padroes.items():
                for i, simbolo in enumerate(padrao):
                    if simbolo == ".":
                        continue
                    ganho = GANHO_BATERIA[nome] * VELOCIDADE[simbolo]
                    if nome == "clap" and virada:
                        ganho *= 0.3 + 0.7 * i / (PASSOS - 1)  # rufar crescendo
                    posicao = grade.passo(inicio + k, i)
                    _somar(bus, posicao, sons[nome], ganho)
                    if nome == "kick":
                        kicks.append(posicao)
            if "rolo_de_caixa" in secao.fx:
                self._rolo_de_caixa(k, secao.compassos, inicio, grade, bus)
        return kicks

    def _rolo_de_caixa(self, compasso: int, total: int, inicio: int, grade: _Grade, bus: np.ndarray):
        """Rufar de build que acelera e sobe levemente o tom perto do drop."""
        fracao = compasso / total
        passo = 4 if fracao < 0.25 else 2 if fracao < 0.5 else 1 if compasso < total - 1 else 0.5
        for j in range(int(PASSOS / passo)):
            progresso = (compasso + j * passo / PASSOS) / total
            posicao = grade.amostra(inicio + compasso + j * passo / PASSOS)
            # sobe a afinação gradualmente na metade final do build
            nivel_pitch = max(0.0, (progresso - 0.5) / 0.5)
            idx_caixa = min(int(nivel_pitch * len(self._caixas_de_rolo)), len(self._caixas_de_rolo) - 1)
            _somar(bus, posicao, self._caixas_de_rolo[idx_caixa], 0.15 + 0.6 * progresso)

    def _nota_baixo_compasso(self, secao: SecaoDoPlano, fonte, compasso: int, transpor: int) -> int:
        return resolver_nota_baixo(self._analise, self._tom, secao, fonte, compasso, transpor)

    def _programar_baixo(self, secao: SecaoDoPlano, inicio: int, grade: _Grade, bus: np.ndarray, transpor: int,
                         seco: bool = False):
        if not secao.baixo.padrao:
            return
        sintetizar = {"808": partial(nota_808, seco=seco), "slap": nota_slap}.get(secao.baixo.timbre, nota_de_baixo)
        fonte = self._analise.secao(secao.fonte) if secao.fonte else None
        midis = [self._nota_baixo_compasso(secao, fonte, k, transpor) for k in range(secao.compassos)]
        batidas = [(k, i, c) for k in range(secao.compassos)
                   for i, c in enumerate(_padrao_do_compasso(secao.baixo.padrao, k)) if c != "."]
        for n, (k, i, simbolo) in enumerate(batidas):
            a = grade.passo(inicio + k, i)
            if n + 1 < len(batidas):
                prox_k, prox_i, _ = batidas[n + 1]
                b = grade.passo(inicio + prox_k, prox_i)
                # não deixa a nota atravessar uma troca de acorde/nota no compasso seguinte
                if prox_k > k and midis[k + 1] != midis[k]:
                    b = min(b, grade.amostra(inicio + k + 1))
            else:
                b = grade.amostra(inicio + secao.compassos)
            duracao = int(min(b - a, grade.amostra(inicio + k + 1) - grade.amostra(inicio + k)) * 0.97)
            _somar(bus, a, sintetizar(midis[k], duracao, self._sr), VELOCIDADE[simbolo] * secao.baixo.volume)

    def _programar_sinte(self, camada: Sinte, secao: SecaoDoPlano, inicio: int, grade: _Grade, bus: np.ndarray,
                         transpor: int):
        fonte = self._analise.secao(secao.fonte) if secao.fonte else None
        batidas = [(k, i, c) for k in range(secao.compassos)
                   for i, c in enumerate(_padrao_do_compasso(camada.padrao, k)) if c != "."]
        acorde_anterior: list[float] | None = None
        for n, (k, i, simbolo) in enumerate(batidas):
            a = grade.passo(inicio + k, i)
            if n + 1 < len(batidas):
                proxima = grade.passo(inicio + batidas[n + 1][0], batidas[n + 1][1])
            else:
                proxima = grade.amostra(inicio + secao.compassos)
            duracao = proxima - a
            notas = self._notas_da_camada(camada, secao, fonte, k, n, transpor, anterior=acorde_anterior)
            if camada.papel == "acordes":
                acorde_anterior = notas
            # quantiza a duração em múltiplos de 4 amostras (~0,09 ms) para evitar misses de ±1 amostra da grade
            duracao_cache = ((duracao + 3) // 4) * 4
            chave = (camada.instrumento, tuple(notas), duracao_cache)
            if chave not in self._notas_cache:
                self._notas_cache[chave] = tocar(camada.instrumento, notas, duracao_cache, self._sr)
            _somar(bus, a, self._notas_cache[chave][:, :duracao], VELOCIDADE[simbolo] * camada.volume)

    def _notas_da_camada(self, camada: Sinte, secao: SecaoDoPlano, fonte, compasso: int, batida: int,
                         transpor: int, anterior: list[float] | None = None) -> list[float]:
        return resolver_notas_camada(self._analise, self._tom, camada, secao, fonte, compasso, batida, transpor, anterior)

    def _tratar_sintes(self, camadas: dict[str, np.ndarray], kicks: list[int], grade: _Grade) -> np.ndarray:
        tempo = 60.0 / grade.bpm
        total = None
        for instrumento, bus in camadas.items():
            ganho, profundidade, (sala, molhado), delay = TRATAMENTO_DOS_SINTES[instrumento]
            efeitos = [pb.HighpassFilter(cutoff_frequency_hz=150)]
            if delay:
                efeitos.append(pb.Delay(delay_seconds=0.75 * tempo, feedback=0.3, mix=delay))
            efeitos.append(pb.Reverb(room_size=sala, wet_level=molhado, dry_level=0.9, width=1.0))
            tratado = pb.Pedalboard(efeitos)(bus, self._sr) * ganho
            tratado *= self._sidechain(kicks, bus.shape[1], profundidade=profundidade, recuperacao_s=0.15)
            total = tratado if total is None else total + tratado
        return total

    def _programar_chops(self, secao: SecaoDoPlano, inicio: int, grade: _Grade, bus: np.ndarray, transpor: int):
        fonte = self._analise.secao(secao.chops.fonte or secao.fonte)
        silabas = self._silabas.silabas(fonte)
        if not silabas:
            return
        base = self._silabas.nota_base(silabas)
        batidas = [(k, i) for k in range(secao.compassos)
                   for i, c in enumerate(_padrao_do_compasso(secao.chops.padrao, k)) if c != "."]
        for n, (k, i) in enumerate(batidas):
            a = grade.passo(inicio + k, i)
            if n + 1 < len(batidas):
                proxima = grade.passo(inicio + batidas[n + 1][0], batidas[n + 1][1])
            else:
                proxima = grade.amostra(inicio + secao.compassos)
            duracao = min(proxima - a, grade.passo(inicio + k, i + 2) - a)  # no máximo uma colcheia
            alvo = self._silabas.alvo(base, secao.chops.graus[n % len(secao.chops.graus)])
            silaba = min(silabas, key=lambda x: abs(alvo + transpor - x.midi))  # zona de tecla: afina o mínimo possível
            velocidade = VELOCIDADE[_padrao_do_compasso(secao.chops.padrao, k)[i]] * secao.chops.volume
            _somar(bus, a, self._silabas.tocar(silaba, alvo, int(duracao * 0.95), transpor), velocidade)

    def _sidechain(self, kicks: list[int], n: int, profundidade: float = 0.75, recuperacao_s: float = 0.09):
        """O baixo "abaixa" a cada kick: o bombeado clássico de música de pista."""
        janela, ataque = int(0.35 * self._sr), int(0.003 * self._sr)
        t = np.arange(janela)
        curva = 1 - profundidade * np.exp(-np.maximum(t - ataque, 0) / (recuperacao_s * self._sr))
        curva[:ataque] = 1 - profundidade * t[:ataque] / ataque
        envelope = np.ones(n, np.float32)
        for p in kicks:
            fim = min(p + janela, n)
            envelope[p:fim] = np.minimum(envelope[p:fim], curva[: fim - p])
        return envelope

    # ---------- efeitos, vocal e master ----------

    def _aplicar_efeitos(
        self, plano: Plano, grade: _Grade, musica, fx, buses_pausa: list[np.ndarray] | None = None
    ):
        inicio = 0
        ultima_secao = len(plano.secoes) - 1
        rampa_borda = int(0.015 * self._sr)
        for idx_secao, secao in enumerate(plano.secoes):
            a, b = grade.amostra(inicio), grade.amostra(inicio + secao.compassos)
            # na última seção, estende o filtro sobre a CAUDA para o grave não voltar após o outro
            fim_filtro = musica.shape[1] if idx_secao == ultima_secao else b
            if "filtro_abrindo" in secao.fx:
                filtro = pb.LadderFilter(mode=pb.LadderFilter.Mode.LPF24, cutoff_hz=250.0, resonance=0.15)
                musica[:, a:fim_filtro] = _varrer_filtro_com_cauda(
                    musica[:, a:fim_filtro], filtro, 250.0, 18000.0, b - a, self._sr,
                    crossfade_fim=0 if idx_secao == ultima_secao else rampa_borda,
                )
            if "filtro_fechando" in secao.fx:
                filtro = pb.LadderFilter(mode=pb.LadderFilter.Mode.HPF24, cutoff_hz=30.0, resonance=0.12)
                musica[:, a:fim_filtro] = _varrer_filtro_com_cauda(
                    musica[:, a:fim_filtro], filtro, 30.0, 1100.0, b - a, self._sr,
                    crossfade_fim=0 if idx_secao == ultima_secao else rampa_borda,
                )
            if "impacto" in secao.fx:
                duracao = min(int(2.5 * self._sr), b - a)
                fx[:, a : a + duracao] += impacto(duracao, self._sr) * 0.5
            if "sirene" in secao.fx:
                fx[:, a:b] += sirene(b - a, 60 / grade.bpm, self._sr) * 0.12
            if "riser" in secao.fx:
                ruido = np.stack([
                    ruido_branco(b - a, seed=100 + idx_secao * 2),
                    ruido_branco(b - a, seed=101 + idx_secao * 2),
                ])
                curva = np.linspace(0, 1, b - a, dtype=np.float32) ** 2 * 0.15
                filtro_riser = pb.LadderFilter(mode=pb.LadderFilter.Mode.HPF12, cutoff_hz=300.0, resonance=0.2)
                fx[:, a:b] += _varrer_filtro(ruido, filtro_riser, 300.0, 7000.0, self._sr) * curva
            if "pausa_antes_do_drop" in secao.fx:
                # breque: a base para e a voz segue (a anacruse da próxima frase puxa o drop)
                ultimo_tempo = grade.amostra(inicio + secao.compassos - 0.25)
                for bus in (musica, fx, *(buses_pausa or ())):
                    _silenciar(bus, ultimo_tempo, b, self._sr)
            inicio += secao.compassos

    def _tratar_vocal(self, vocal: np.ndarray, plano: Plano, grade: _Grade) -> np.ndarray:
        """Passa-alta e reverb também servem para esconder o vazamento da separação."""
        seco = pb.Pedalboard([
            pb.HighpassFilter(cutoff_frequency_hz=150),
            pb.Compressor(threshold_db=-20, ratio=3, attack_ms=5, release_ms=120),
        ])(vocal, self._sr)
        molhado = 0.04 if plano.kit == "funk" else 0.12  # funk é seco
        leve = pb.Reverb(room_size=0.4, wet_level=molhado, dry_level=0.95)(seco, self._sr)
        if not any("reverb_no_vocal" in s.fx for s in plano.secoes):
            return leve
        distante = pb.Reverb(room_size=0.9, damping=0.4, wet_level=0.35, dry_level=0.7)(seco, self._sr)

        mascara = np.zeros(vocal.shape[1], np.float32)
        inicio = 0
        for secao in plano.secoes:
            if "reverb_no_vocal" in secao.fx:
                mascara[grade.amostra(inicio) : grade.amostra(inicio + secao.compassos)] = 1.0
            inicio += secao.compassos
        suavizacao = int(0.25 * self._sr)
        mascara = np.convolve(mascara, np.ones(suavizacao) / suavizacao, mode="same").astype(np.float32)
        return leve * (1 - mascara) + distante * mascara

    def _masterizar(self, mix: np.ndarray, fim_musical: int, lufs_alvo: float, agressivo: bool) -> np.ndarray:
        # remove DC offset e energia subsônica (< 28 Hz) que roubam headroom do compressor e do limiter
        mix = sosfilt(butter(2, 28.0, "highpass", fs=self._sr, output="sos"), mix, axis=1).astype(np.float32)
        compressor = (pb.Compressor(threshold_db=-12, ratio=3, attack_ms=30, release_ms=80) if agressivo
                      else pb.Compressor(threshold_db=-14, ratio=2, attack_ms=15, release_ms=150))
        mix = compressor(mix, self._sr)
        mix[:, fim_musical:] *= np.linspace(1, 0, mix.shape[1] - fim_musical, dtype=np.float32)
        medidor = pyln.Meter(self._sr)
        lufs = medidor.integrated_loudness(mix[:, :fim_musical].T)
        if np.isfinite(lufs):
            ganho_db = float(np.clip(lufs_alvo - lufs, -40.0, 24.0))
            mix = (mix * 10 ** (ganho_db / 20)).astype(np.float32)
        teto = pb.BrickwallLimiter(ceiling_db=-1.0, release_ms=80, lookahead_ms=5.0, true_peak=True)
        saida = teto(mix, self._sr)
        if np.isfinite(lufs):
            # compensa a queda de LUFS causada pelos picos absorvidos pelo limiter (até +4 dB)
            lufs_pos = medidor.integrated_loudness(saida[:, :fim_musical].T)
            if np.isfinite(lufs_pos) and lufs_alvo - lufs_pos > 0.5:
                ajuste_db = float(np.clip(lufs_alvo - lufs_pos, 0.0, 4.0))
                saida = teto((saida * 10 ** (ajuste_db / 20)).astype(np.float32), self._sr)
        return np.clip(saida, -0.99, 0.99)


def resolver_nota_baixo(analise: Analise, tonalidade, secao: SecaoDoPlano, fonte, compasso: int, transpor: int) -> int:
    """Resolve a nota MIDI (entre Mi1 e Ré#2) do baixo num compasso; compartilhado com a exportação MIDI."""
    escala = ESCALAS[tonalidade.modo]
    classe = tonalidade.tonica + escala[secao.baixo.graus[compasso % len(secao.baixo.graus)] - 1]
    if secao.baixo.seguir_original and fonte is not None:
        ciclo = _ciclo(secao, fonte.compassos)
        encontrada = -1
        if analise.notas_baixo:
            for recuo in range(4):
                origem = fonte.compasso_inicio + max(compasso - recuo, 0) % ciclo
                if origem < len(analise.notas_baixo) and analise.notas_baixo[origem] >= 0:
                    encontrada = analise.notas_baixo[origem]
                    break
        if encontrada < 0 and analise.acordes:
            origem = fonte.compasso_inicio + compasso % ciclo
            if origem < len(analise.acordes) and analise.acordes[origem][0] >= 0:
                encontrada = analise.acordes[origem][0]
        if encontrada >= 0:
            classe = encontrada
    return 28 + (classe + transpor - 4) % 12  # entre Mi1 e Ré#2, mesmo transposto


def resolver_notas_camada(
    analise: Analise,
    tonalidade,
    camada: Sinte,
    secao: SecaoDoPlano,
    fonte,
    compasso: int,
    batida: int,
    transpor: int,
    anterior: list[float] | None = None,
) -> list[float]:
    """Resolve as notas MIDI de uma camada de sinte (acordes com voice-leading/tétrades, arpejo ou melodia)."""
    escala = ESCALAS[tonalidade.modo]
    if camada.papel == "melodia":
        grau = camada.graus[batida % len(camada.graus)]
        base = 60 + (tonalidade.tonica % 12)  # tônica entre Dó4 e Si4
        base -= 12 if base > 66 else 0
        return [base + escala[(grau - 1) % 7] + 12 * ((grau - 1) // 7) + 12 * camada.oitava + transpor]

    # acorde do compasso: o detectado na original (mesmo ciclo do vocal) ou o grau pedido
    tonica, qualidade = -1, "5"
    if camada.seguir_original and fonte is not None and analise.acordes:
        for recuo in range(4):  # compasso sem harmonia detectada: herda o anterior
            origem = fonte.compasso_inicio + max(compasso - recuo, 0) % _ciclo(secao, fonte.compassos)
            tonica, qualidade = analise.acordes[origem]
            if tonica >= 0:
                break
    if tonica < 0:
        grau = camada.graus[compasso % len(camada.graus)] if camada.graus else 1
        tonica = (tonalidade.tonica + escala[(grau - 1) % 7]) % 12
        terca = (escala[(grau + 1) % 7] - escala[(grau - 1) % 7]) % 12
        quinta = (escala[(grau + 3) % 7] - escala[(grau - 1) % 7]) % 12
        qualidade = "maior" if terca == 4 else "dim" if quinta == 6 else "menor"

    if camada.voicing == "5" or qualidade == "5":
        intervalos: tuple[int, ...] = (0, 7, 12)
    elif camada.voicing == "7":
        notas_escala = {(tonalidade.tonica + iv) % 12 for iv in escala}
        if qualidade == "maior":
            setima = 11 if (tonica + 11) % 12 in notas_escala else 10  # maj7 diatônico ou dominante 7
            intervalos = (0, 4, 7, setima)
        elif qualidade == "dim":
            intervalos = (0, 3, 6, 10)  # meio-diminuto m7b5
        else:
            intervalos = (0, 3, 7, 10)  # m7
    elif qualidade == "dim":
        intervalos = (0, 3, 6)
    else:
        intervalos = (0, 4, 7) if qualidade == "maior" else (0, 3, 7)

    raiz = 53 + (tonica - 5) % 12 + 12 * camada.oitava + transpor  # entre Fá3 e Mi4
    if camada.papel == "arpejo":
        tons = list(intervalos) + ([intervalos[1] + 12] if intervalos[-1] == 12 else [12] if len(intervalos) == 3 else [])
        return [raiz + 12 + tons[batida % len(tons)]]
    notas = [raiz + i for i in intervalos]
    if anterior and camada.voicing != "5":
        return _conduzir_vozes(notas, anterior, centro_min=48 + 12 * camada.oitava, centro_max=76 + 12 * camada.oitava)
    return notas


def _conduzir_vozes(notas: list[float], anterior: list[float], centro_min: int, centro_max: int) -> list[float]:
    """Escolhe inversões suaves que minimizam o salto melódico em relação ao acorde anterior."""
    alvo = sum(anterior) / len(anterior)
    conduzidas = []
    for nota in notas:
        candidatas = [nota + 12 * k for k in (-1, 0, 1) if centro_min <= nota + 12 * k <= centro_max]
        melhor = min(candidatas or [nota], key=lambda c: abs(c - alvo))
        conduzidas.append(melhor)
    return sorted(conduzidas)


def _ciclo(secao: SecaoDoPlano, compassos_da_fonte: int) -> int:
    """Quantos compassos da fonte se repetem: harmonia e baixo seguem o mesmo ciclo do vocal."""
    if secao.vocal == "loop":
        return min(secao.loop_compassos, compassos_da_fonte)
    if secao.vocal == "stutter":
        return min(2, compassos_da_fonte)
    return compassos_da_fonte


def _padrao_do_compasso(padrao: str, compasso: int) -> str:
    """Padrões de 32 passos alternam entre a primeira e a segunda metade a cada compasso."""
    if len(padrao) <= PASSOS:
        return padrao
    metade = compasso % (len(padrao) // PASSOS)
    return padrao[metade * PASSOS : (metade + 1) * PASSOS]


def _ganho_relativo(audio: np.ndarray, referencia: np.ndarray, relativo_lufs: float, sr: int) -> float:
    """Ganho que põe `audio` a `relativo_lufs` da `referencia`, medindo como o ouvido mede (LUFS).

    O vocal e a harmonia separados chegam no nível que tinham dentro da mix original, e a base
    sintetizada sai em escala cheia: sem isso, um 808 enterra a voz.
    """
    medidor = pyln.Meter(sr)
    lufs_audio = medidor.integrated_loudness(audio.T)
    lufs_ref = medidor.integrated_loudness(referencia.T)
    if not np.isfinite(lufs_audio) or not np.isfinite(lufs_ref):
        return 1.0
    return float(np.clip(10 ** ((lufs_ref + relativo_lufs - lufs_audio) / 20), 0.1, 8.0))


def _tratar_chops(chops: np.ndarray, grade: _Grade, sr: int) -> np.ndarray:
    """Chops com delay pontuado (3/4 de tempo) e um pouco de ar: o som clássico de UK garage e future house."""
    tempo = 60.0 / grade.bpm
    return pb.Pedalboard([
        pb.HighpassFilter(cutoff_frequency_hz=200),
        pb.Compressor(threshold_db=-18, ratio=3, attack_ms=3, release_ms=80),
        pb.Delay(delay_seconds=0.75 * tempo, feedback=0.3, mix=0.22),
        pb.Reverb(room_size=0.3, wet_level=0.1, dry_level=0.95),
    ])(chops, sr)


def _pegada_de_funk(bateria: np.ndarray, baixo_808: np.ndarray, sr: int) -> tuple[np.ndarray, np.ndarray]:
    """Bateria esmagada e saturada, 808 sujo: o som seco e agressivo de baile."""
    bateria = pb.Pedalboard([
        pb.Compressor(threshold_db=-16, ratio=4, attack_ms=6, release_ms=50),  # ataque passa, corpo achata
        pb.Distortion(drive_db=9),
        pb.Gain(gain_db=-6),
    ])(bateria, sr)
    baixo_808 = pb.Pedalboard([pb.Distortion(drive_db=6), pb.LowpassFilter(cutoff_frequency_hz=2500),
                               pb.Gain(gain_db=-4)])(baixo_808, sr)
    return bateria, baixo_808


def _recortar(audio: np.ndarray, corte: _Corte) -> np.ndarray:
    """Zera fora de [cabeca, cauda), com rampas (curtas quando caem em pausas, longas quando não há pausa)."""
    saida = audio.copy()
    cabeca, cauda = corte.cabeca, min(corte.cauda, saida.shape[1])
    saida[:, :cabeca] = 0.0
    saida[:, cauda:] = 0.0
    fim_in = min(cabeca + corte.rampa_cabeca, cauda)
    saida[:, cabeca:fim_in] *= np.linspace(0, 1, fim_in - cabeca, dtype=np.float32)
    ini_out = max(cauda - corte.rampa_cauda, fim_in)
    saida[:, ini_out:cauda] *= np.linspace(1, 0, cauda - ini_out, dtype=np.float32)
    return saida


def _resolver_sobreposicoes(trechos: list[_Trecho], pausas: _DetectorDePausas, janela: int, sr: int) -> list[_Trecho]:
    """Se a frase que termina invade a que começa, a que termina cede: sai na última pausa antes
    da outra entrar (ou, sem pausa, em rampa logo antes)."""
    trechos = sorted(trechos, key=lambda t: (t.inicio_som, t.picotado))
    rampa = int(0.02 * sr)
    for idx, seguinte in enumerate(trechos):
        for anterior in trechos[:idx]:
            if anterior.fim_som <= seguinte.inicio_som:
                continue
            if seguinte.picotado and not anterior.picotado:  # a frase termina, o picotado entra depois
                inicio = int(np.clip(anterior.fim_som - seguinte.posicao, 0, seguinte.audio.shape[1]))
                seguinte.audio = seguinte.audio.copy()
                seguinte.audio[:, :inicio] = 0.0
                fim_rampa = min(inicio + rampa // 2, seguinte.audio.shape[1])
                if fim_rampa > inicio:
                    seguinte.audio[:, inicio:fim_rampa] *= np.linspace(0, 1, fim_rampa - inicio, dtype=np.float32)
                seguinte.inicio_som = max(seguinte.inicio_som, seguinte.posicao + inicio)
                seguinte.fim_som = max(seguinte.fim_som, seguinte.inicio_som)
            else:
                limite = int(np.clip(seguinte.inicio_som - anterior.posicao, 0, anterior.audio.shape[1]))
                inicio_som = int(np.clip(anterior.inicio_som - anterior.posicao, 0, limite))
                corte_pausa = pausas.pausa_antes(anterior.audio, limite, max(limite - janela, inicio_som))
                corte = limite if corte_pausa is None else int(np.clip(corte_pausa, inicio_som, limite))
                anterior.audio = anterior.audio.copy()
                ini = max(corte - rampa, inicio_som, 0)
                if corte > ini:
                    anterior.audio[:, ini:corte] *= np.linspace(1, 0, corte - ini, dtype=np.float32)
                anterior.audio[:, corte:] = 0.0
                anterior.fim_som = anterior.posicao + corte
    return trechos


def _opcoes_time_stretch(stem: str) -> dict:
    """Ajuste fino do Rubber Band por tipo de stem."""
    if stem == "vocal":
        return {"preserve_formants": True, "transient_mode": "smooth", "transient_detector": "soft"}
    if stem == "bateria":
        return {"preserve_formants": False, "transient_mode": "crisp", "transient_detector": "percussive"}
    return {"preserve_formants": False, "transient_mode": "mixed", "use_long_fft_window": True}


def _divisoes_do_stutter(compasso: int, total: int) -> int:
    """Picota cada vez mais rápido perto do drop: semínimas, depois colcheias, depois semicolcheias."""
    faltam = total - compasso
    return 16 if faltam == 1 else 8 if faltam == 2 else 4


def _picotar(trecho: np.ndarray, alvo: int, divisoes: int, sr: int) -> np.ndarray:
    tamanho = alvo // divisoes
    inicio_fatia = _primeiro_ataque_vocal(trecho, tamanho, sr)
    fatia = trecho[:, inicio_fatia : inicio_fatia + tamanho].copy()
    if fatia.shape[1] < tamanho:
        fatia = np.pad(fatia, ((0, 0), (0, tamanho - fatia.shape[1]))).astype(np.float32)
    _aplicar_fades(fatia, int(0.0015 * sr))
    saida = np.zeros((2, alvo + CROSSFADE), np.float32)
    for i in range(divisoes):
        posicao = round(i * alvo / divisoes)
        saida[:, posicao : posicao + tamanho] += fatia[:, : saida.shape[1] - posicao]
    return saida


def _primeiro_ataque_vocal(trecho: np.ndarray, tamanho: int, sr: int) -> int:
    """Acha a primeira sílaba audível do compasso para o stutter não picotar silêncio."""
    hop = max(1, int(0.01 * sr))
    mono = trecho.mean(axis=0)
    n_blocos = len(mono) // hop
    if n_blocos == 0:
        return 0
    rms = np.sqrt((mono[: n_blocos * hop].reshape(n_blocos, hop) ** 2).mean(axis=1))
    pico = float(rms.max())
    if pico < 1e-4:
        return 0
    limite_bloco = max(1, (len(mono) - tamanho) // hop + 1)
    ativos = np.flatnonzero(rms[:limite_bloco] >= 0.3 * pico)
    return int(ativos[0] * hop) if len(ativos) else 0


def _definir_corte(filtro, freq_hz: float) -> None:
    if hasattr(filtro, "cutoff_hz"):
        filtro.cutoff_hz = freq_hz
    else:
        filtro.cutoff_frequency_hz = freq_hz


def _varrer_filtro(audio: np.ndarray, filtro, inicio_hz: float, fim_hz: float, sr: int, bloco: int = 128):
    """Muda o corte do filtro bloco a bloco sem resetar o estado, para não estalar."""
    return _varrer_filtro_com_cauda(audio, filtro, inicio_hz, fim_hz, audio.shape[1], sr, bloco=bloco)


def _varrer_filtro_com_cauda(
    audio: np.ndarray,
    filtro,
    inicio_hz: float,
    fim_hz: float,
    duracao_varredura: int,
    sr: int,
    bloco: int = 128,
    crossfade_fim: int = 0,
):
    """Varre o corte durante `duracao_varredura` amostras e segura `fim_hz` no resto (ex.: CAUDA do outro)."""
    saida = np.empty_like(audio)
    n = audio.shape[1]
    denom = max(duracao_varredura - 1, 1)
    for i in range(0, n, bloco):
        progresso = min(i / denom, 1.0)
        _definir_corte(filtro, float(inicio_hz * (fim_hz / inicio_hz) ** progresso))
        saida[:, i : i + bloco] = filtro(np.ascontiguousarray(audio[:, i : i + bloco]), sr, reset=(i == 0))
    if crossfade_fim > 0 and n > 0:
        cf = min(crossfade_fim, n)
        mistura = np.linspace(0.0, 1.0, cf, dtype=np.float32)
        saida[:, -cf:] = saida[:, -cf:] * (1.0 - mistura) + audio[:, -cf:] * mistura
    return saida


def _somar(bus: np.ndarray, posicao: int, som: np.ndarray, ganho: float = 1.0) -> None:
    if posicao < 0:  # anacruse antes do começo do remix: descarta o que ficaria fora
        som, posicao = som[..., -posicao:], 0
    if posicao >= bus.shape[1] or som.shape[-1] == 0:
        return
    fim = min(posicao + som.shape[-1], bus.shape[1])
    bus[:, posicao:fim] += som[..., : fim - posicao] * ganho


def _silenciar(bus: np.ndarray, a: int, b: int, sr: int) -> None:
    a = max(0, min(a, bus.shape[1]))
    b = max(a, min(b, bus.shape[1]))
    rampa = min(int(0.005 * sr), a)
    if rampa > 0:
        bus[:, a - rampa : a] *= np.linspace(1, 0, rampa, dtype=np.float32)
    bus[:, a:b] = 0.0


def _ajustar_tamanho(audio: np.ndarray, n: int) -> np.ndarray:
    if audio.shape[1] >= n:
        return audio[:, :n].astype(np.float32)
    return np.pad(audio, ((0, 0), (0, n - audio.shape[1]))).astype(np.float32)


def _aplicar_fades(audio: np.ndarray, n: int) -> None:
    n = min(n, audio.shape[1] // 2)
    if n <= 0:
        return
    rampa = np.linspace(0, 1, n, dtype=np.float32)
    audio[:, :n] *= rampa
    audio[:, -n:] *= rampa[::-1]
