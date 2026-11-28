"""Planejador determinístico com presets por estilo (house, brazilian_bass, piano_house, big_room, funk, garage).

Serve para rodar sem chave de API, para testes reproduzíveis e como referência do que o LLM deve devolver.
"""
from __future__ import annotations

import math

from ..dominio import Analise, Secao
from ..validacao import RAZAO_BPM_CONFORTAVEL, STEMS_HARMONIA

ESTILOS = ("house", "brazilian_bass", "piano_house", "big_room", "funk", "garage")

KICK_RETO = "x...x...x...x..."
CLAP_2_E_4 = "....x.......x..."
HAT_CONTRATEMPO = "..x...x...x...x."
HAT_SEMICOLCHEIAS = "x.x.x.x.x.x.x.x."
HAT_DISCO = "o.x.o.x.o.x.o.x."
BAIXO_CONTRATEMPO = "..x...x...x...x."


class PlanejadorPorRegras:
    def __init__(self, bpm_alvo: float = 124.0, estilo: str = "house"):
        if estilo not in ESTILOS:
            raise ValueError(f"Estilo '{estilo}' inválido; escolha um de {', '.join(ESTILOS)}.")
        self._bpm_alvo = bpm_alvo
        self._estilo = estilo

    def planejar(
        self,
        analise: Analise,
        pedido: str = "",
        stems_disponiveis: set[str] | frozenset[str] | None = None,
    ) -> dict:
        refrao = _escolher_refrao(analise)
        verso = _escolher_verso(analise, refrao)
        tem_baixo_original = bool(analise.notas_baixo) and any(n >= 0 for n in analise.notas_baixo)
        tem_harmonia = stems_disponiveis is not None and bool(STEMS_HARMONIA & set(stems_disponiveis))
        bpm = self._bpm_ajustado(analise.bpm)

        if self._estilo == "house":
            return self._preset_house(analise, refrao, verso, bpm, tem_baixo_original, tem_harmonia)
        if self._estilo == "brazilian_bass":
            return self._preset_brazilian_bass(analise, refrao, verso, bpm, tem_baixo_original, tem_harmonia)
        if self._estilo == "piano_house":
            return self._preset_piano_house(analise, refrao, verso, bpm, tem_baixo_original)
        if self._estilo == "big_room":
            return self._preset_big_room(analise, refrao, verso, bpm, tem_baixo_original)
        if self._estilo == "funk":
            return self._preset_funk(analise, refrao, verso, bpm, tem_baixo_original, tem_harmonia)
        return self._preset_garage(analise, refrao, verso, bpm, tem_baixo_original, tem_harmonia)

    def _baixo(self, padrao: str, graus: list[int], timbre: str = "sintetizado", seguir: bool = False) -> dict:
        dados: dict = {"padrao": padrao, "graus": graus}
        if timbre != "sintetizado":
            dados["timbre"] = timbre
        if seguir:
            dados["seguir_original"] = True
        return dados

    def _preset_house(
        self, analise: Analise, refrao: Secao, verso: Secao, bpm: float, seguir: bool, harmonia: bool
    ) -> dict:
        graus = [1, 6, 4, 5] if analise.tonalidade.modo == "menor" else [1, 5, 6, 4]
        baixo = self._baixo(BAIXO_CONTRATEMPO, graus, seguir=seguir)
        sem_baixo = {"padrao": "", "graus": [1]}

        def build() -> dict:
            return {
                "nome": "build", "compassos": 8, "fonte": refrao.id, "vocal": "stutter",
                "kick": "", "clap": CLAP_2_E_4, "hat": HAT_SEMICOLCHEIAS, "baixo": sem_baixo,
                "fx": ["filtro_fechando", "riser", "virada", "pausa_antes_do_drop"],
            }

        def drop() -> dict:
            s = {
                "nome": "drop", "compassos": 16, "fonte": refrao.id, "vocal": "normal",
                "kick": KICK_RETO, "clap": CLAP_2_E_4, "hat": HAT_CONTRATEMPO, "baixo": baixo, "fx": [],
            }
            if harmonia:
                s["harmonia_original"] = True
            return s

        return {
            "justificativa": (
                f"Template house: o refrão ({refrao.id}) vira os drops, o verso ({verso.id}) aparece "
                "no break com reverb e os builds picotam o refrão."
            ),
            "bpm": bpm,
            "transpor_semitons": 0,
            "secoes": [
                {
                    "nome": "intro", "compassos": 16, "fonte": "", "vocal": "nenhum",
                    "kick": KICK_RETO, "clap": "", "hat": HAT_CONTRATEMPO, "baixo": sem_baixo,
                    "fx": ["filtro_abrindo"],
                },
                build(),
                drop(),
                {
                    "nome": "break", "compassos": 8, "fonte": verso.id, "vocal": "normal",
                    "kick": "", "clap": "", "hat": "..o...o...o...o.",
                    "baixo": self._baixo("o...............", graus, seguir=seguir),
                    "fx": ["reverb_no_vocal"],
                },
                build(),
                drop(),
                {
                    "nome": "outro", "compassos": 8, "fonte": "", "vocal": "nenhum",
                    "kick": KICK_RETO, "clap": "", "hat": HAT_CONTRATEMPO, "baixo": sem_baixo, "fx": [],
                },
            ],
        }

    def _preset_brazilian_bass(
        self, analise: Analise, refrao: Secao, verso: Secao, bpm: float, seguir: bool, harmonia: bool
    ) -> dict:
        graus = [1, 6, 4, 5] if analise.tonalidade.modo == "menor" else [1, 5, 6, 4]
        slap = self._baixo("..x...x...x.x.x...x...x...x..x.x", graus, timbre="slap", seguir=seguir)
        sem_baixo = {"padrao": "", "graus": [1]}
        pluck = {"instrumento": "pluck", "papel": "arpejo", "padrao": HAT_SEMICOLCHEIAS, "voicing": "5", "graus": graus}
        pad = {"instrumento": "supersaw", "papel": "acordes", "padrao": "x...............", "voicing": "5", "oitava": -1, "graus": graus}
        chops = {"padrao": "x..x..x...x.x...x..x..x.x.x.....", "graus": [5, 4, 5, 7, 5, 4, 3, 1, 3, 5], "fonte": refrao.id}

        def build() -> dict:
            return {
                "nome": "build", "compassos": 8, "fonte": refrao.id, "vocal": "stutter",
                "kick": "", "clap": "", "hat": HAT_SEMICOLCHEIAS, "sintes": [pluck], "baixo": sem_baixo,
                "fx": ["filtro_fechando", "riser", "rolo_de_caixa", "pausa_antes_do_drop"],
            }

        def drop(com_vocal: bool) -> dict:
            sec: dict = {
                "nome": "drop", "compassos": 16, "fonte": refrao.id,
                "vocal": "normal" if com_vocal else "nenhum",
                "kick": KICK_RETO, "clap": CLAP_2_E_4, "hat": HAT_CONTRATEMPO,
                "sintes": [pluck, pad], "baixo": slap, "fx": ["impacto"],
            }
            if not com_vocal:
                sec["chops"] = chops
            elif harmonia:
                sec["harmonia_original"] = True
            return sec

        verso_sec: dict = {
            "nome": "verso", "compassos": 16, "fonte": verso.id, "vocal": "normal",
            "kick": KICK_RETO, "clap": CLAP_2_E_4, "hat": HAT_CONTRATEMPO, "baixo": slap, "fx": [],
        }
        if harmonia:
            verso_sec["harmonia_original"] = True

        return {
            "justificativa": f"Preset Brazilian bass: baixo slap sincopado, arpejo de pluck, supersaw grave e chops do refrão ({refrao.id}).",
            "bpm": bpm, "kit": "house", "transpor_semitons": 0,
            "secoes": [
                {"nome": "intro", "compassos": 8, "fonte": refrao.id, "vocal": "nenhum", "kick": "", "clap": "",
                 "hat": HAT_CONTRATEMPO, "sintes": [pluck], "baixo": sem_baixo, "fx": ["filtro_abrindo"]},
                verso_sec, build(), drop(com_vocal=False),
                {"nome": "break", "compassos": 8, "fonte": verso.id, "vocal": "normal", "kick": "", "clap": "",
                 "hat": "..o...o...o...o.", "sintes": [pad], "baixo": sem_baixo, "fx": ["reverb_no_vocal"]},
                build(), drop(com_vocal=True),
                {"nome": "outro", "compassos": 8, "fonte": refrao.id, "vocal": "nenhum", "kick": KICK_RETO, "clap": "",
                 "hat": HAT_CONTRATEMPO, "sintes": [pluck], "baixo": sem_baixo, "fx": ["filtro_fechando"]},
            ],
        }

    def _preset_piano_house(self, analise: Analise, refrao: Secao, verso: Secao, bpm: float, seguir: bool) -> dict:
        graus = [1, 6, 4, 5] if analise.tonalidade.modo == "menor" else [1, 5, 6, 4]
        piano = {"instrumento": "piano", "papel": "acordes", "padrao": "x..x..x...x.x...x..x..x...x..x..", "graus": graus}
        orgao = {"instrumento": "orgao", "papel": "acordes", "padrao": BAIXO_CONTRATEMPO, "oitava": 1, "graus": graus}
        baixo = self._baixo(BAIXO_CONTRATEMPO, graus, seguir=seguir)
        sem_baixo = {"padrao": "", "graus": [1]}

        def build() -> dict:
            return {
                "nome": "build", "compassos": 4, "fonte": refrao.id, "vocal": "stutter",
                "kick": "", "clap": CLAP_2_E_4, "hat": HAT_SEMICOLCHEIAS, "sintes": [piano], "baixo": sem_baixo,
                "fx": ["filtro_fechando", "riser", "virada", "pausa_antes_do_drop"],
            }

        def drop() -> dict:
            return {
                "nome": "drop", "compassos": 16, "fonte": refrao.id, "vocal": "normal",
                "kick": KICK_RETO, "clap": CLAP_2_E_4, "hat": HAT_DISCO,
                "sintes": [piano, orgao], "baixo": baixo, "fx": [],
            }

        return {
            "justificativa": f"Preset piano house: stabs de piano 3+3+2, órgão no contratempo, chimbal disco e swing leve sobre {refrao.id}.",
            "bpm": bpm, "kit": "house", "swing": 0.08, "transpor_semitons": 0,
            "secoes": [
                {"nome": "intro", "compassos": 8, "fonte": verso.id, "vocal": "nenhum", "kick": "", "clap": "",
                 "hat": HAT_CONTRATEMPO, "sintes": [piano], "baixo": sem_baixo, "fx": ["filtro_abrindo"]},
                {"nome": "verso", "compassos": 16, "fonte": verso.id, "vocal": "normal", "kick": KICK_RETO,
                 "clap": CLAP_2_E_4, "hat": HAT_DISCO, "sintes": [piano], "baixo": baixo, "fx": []},
                build(), drop(),
                {"nome": "break", "compassos": 8, "fonte": verso.id, "vocal": "normal", "kick": "", "clap": "",
                 "hat": "", "sintes": [{"instrumento": "piano", "papel": "acordes", "padrao": "x.......x.......", "graus": graus}],
                 "baixo": self._baixo("x...............", graus, seguir=seguir), "fx": ["reverb_no_vocal"]},
                build(), drop(),
                {"nome": "outro", "compassos": 8, "fonte": refrao.id, "vocal": "nenhum", "kick": KICK_RETO,
                 "clap": CLAP_2_E_4, "hat": HAT_DISCO, "sintes": [orgao], "baixo": sem_baixo, "fx": ["filtro_fechando"]},
            ],
        }

    def _preset_big_room(self, analise: Analise, refrao: Secao, verso: Secao, bpm: float, seguir: bool) -> dict:
        graus = [1, 6, 4, 5] if analise.tonalidade.modo == "menor" else [1, 5, 6, 4]
        piano = {"instrumento": "piano", "papel": "acordes", "padrao": "x.......x.......", "graus": graus}
        saw_acordes = {"instrumento": "supersaw", "papel": "acordes", "padrao": "x..x..x...x..x..", "voicing": "5", "graus": graus}
        saw_lead = {"instrumento": "supersaw", "papel": "melodia", "padrao": "x..x..x.x...x...x..x..x.x.x.x...",
                    "graus": [8, 7, 5, 7, 8, 10, 8, 7, 5, 4, 5, 3]}
        baixo = self._baixo("x..x..x...x..x..", graus, timbre="808", seguir=seguir)
        sem_baixo = {"padrao": "", "graus": [1]}

        def build() -> dict:
            return {
                "nome": "build", "compassos": 8, "fonte": refrao.id, "vocal": "stutter",
                "kick": "", "clap": "", "hat": "", "sintes": [piano], "baixo": sem_baixo,
                "fx": ["filtro_fechando", "riser", "rolo_de_caixa", "pausa_antes_do_drop"],
            }

        return {
            "justificativa": f"Preset big room: piano na intro/break, rolo de caixa no build e drops com impacto e supersaws sobre {refrao.id}.",
            "bpm": bpm, "kit": "house", "transpor_semitons": 0,
            "secoes": [
                {"nome": "intro", "compassos": 8, "fonte": refrao.id, "vocal": "nenhum", "kick": "", "clap": "", "hat": "",
                 "sintes": [piano], "baixo": sem_baixo, "fx": ["filtro_abrindo"]},
                {"nome": "verso", "compassos": 16, "fonte": verso.id, "vocal": "normal", "kick": KICK_RETO,
                 "clap": CLAP_2_E_4, "hat": HAT_CONTRATEMPO, "sintes": [piano],
                 "baixo": self._baixo("x...............", graus, timbre="808", seguir=seguir), "fx": []},
                build(),
                {"nome": "drop", "compassos": 16, "fonte": refrao.id, "vocal": "normal", "kick": KICK_RETO,
                 "clap": CLAP_2_E_4, "hat": HAT_CONTRATEMPO, "sintes": [saw_acordes], "baixo": baixo, "fx": ["impacto"]},
                {"nome": "break", "compassos": 8, "fonte": verso.id, "vocal": "normal", "kick": "", "clap": "", "hat": "",
                 "sintes": [piano], "baixo": sem_baixo, "fx": ["reverb_no_vocal"]},
                build(),
                {"nome": "drop", "compassos": 16, "fonte": refrao.id, "vocal": "nenhum", "kick": KICK_RETO,
                 "clap": CLAP_2_E_4, "hat": HAT_CONTRATEMPO, "sintes": [saw_acordes, saw_lead], "baixo": baixo, "fx": ["impacto"]},
                {"nome": "outro", "compassos": 8, "fonte": refrao.id, "vocal": "nenhum", "kick": KICK_RETO,
                 "clap": "", "hat": HAT_CONTRATEMPO, "sintes": [piano], "baixo": sem_baixo, "fx": ["filtro_fechando"]},
            ],
        }

    def _preset_funk(
        self, analise: Analise, refrao: Secao, verso: Secao, bpm: float, seguir: bool, harmonia: bool
    ) -> dict:
        graus = [1]
        kick_funk = "x..x..x...x..x..x..x..x...x.x.x."
        clap_funk = "....x.......x.......x.......x..x"
        perc_funk = "..x..x.x..x..xx...x..x.x..x.x.xx"
        baixo_808 = self._baixo(kick_funk, graus, timbre="808", seguir=seguir)
        sem_baixo = {"padrao": "", "graus": [1]}

        def breque() -> dict:
            return {
                "nome": "breque", "compassos": 4, "fonte": refrao.id, "vocal": "stutter",
                "kick": "", "clap": CLAP_2_E_4, "hat": "xxxxxxxxxxxxxxxx", "perc": "x..x..x.x..x..x.",
                "baixo": sem_baixo, "fx": ["filtro_fechando", "riser", "sirene", "virada", "pausa_antes_do_drop"],
            }

        def drop() -> dict:
            s: dict = {
                "nome": "drop", "compassos": 16, "fonte": refrao.id, "vocal": "normal",
                "kick": kick_funk, "clap": clap_funk, "hat": HAT_SEMICOLCHEIAS, "perc": perc_funk,
                "baixo": baixo_808, "fx": [],
            }
            if harmonia:
                s["harmonia_original"] = True
            return s

        verso_sec: dict = {
            "nome": "verso", "compassos": 16, "fonte": verso.id, "vocal": "normal",
            "kick": "x..x..x...x..x..", "clap": CLAP_2_E_4, "hat": "", "perc": "..x..x.x..x..x..",
            "baixo": self._baixo("x..x..x...x..x..", graus, timbre="808", seguir=seguir), "fx": [],
        }
        respiro_sec: dict = {
            "nome": "respiro", "compassos": 8, "fonte": verso.id, "vocal": "normal",
            "kick": "", "clap": "", "hat": "", "perc": "..x..x.x..x..x..",
            "baixo": self._baixo("x.......x.......", graus, timbre="808", seguir=seguir), "fx": ["reverb_no_vocal"],
        }
        intro_sec: dict = {
            "nome": "intro", "compassos": 8, "fonte": refrao.id, "vocal": "loop", "loop_compassos": min(2, refrao.compassos),
            "kick": "", "clap": "", "hat": HAT_SEMICOLCHEIAS, "perc": perc_funk, "baixo": sem_baixo, "fx": ["filtro_abrindo"],
        }
        outro_sec: dict = {
            "nome": "outro", "compassos": 8, "fonte": refrao.id, "vocal": "nenhum",
            "kick": "x..x..x...x..x..", "clap": CLAP_2_E_4, "hat": "", "perc": "..x..x.x..x..x..",
            "baixo": self._baixo("x..x..x...x..x..", graus, timbre="808", seguir=seguir), "fx": ["filtro_fechando"],
        }
        if harmonia:
            for sec in (intro_sec, verso_sec, respiro_sec, outro_sec):
                sec["harmonia_original"] = True

        return {
            "justificativa": f"Preset funk de baile: kit seco saturado, tamborzão em 2 compassos, 808 seguindo o baixo e breques com sirene sobre {refrao.id}.",
            "bpm": bpm, "kit": "funk", "transpor_semitons": 0,
            "secoes": [intro_sec, verso_sec, breque(), drop(), respiro_sec, breque(), drop(), outro_sec],
        }

    def _preset_garage(
        self, analise: Analise, refrao: Secao, verso: Secao, bpm: float, seguir: bool, harmonia: bool
    ) -> dict:
        graus = [1, 6, 4, 5] if analise.tonalidade.modo == "menor" else [1, 5, 6, 4]
        kick_2step = "x.........x.....x.......x.x....."
        clap_2step = "....x.......x.......x.......x..o"
        sub_808 = self._baixo("x.....x...x.....", graus, timbre="808", seguir=seguir)
        sem_baixo = {"padrao": "", "graus": [1]}
        chops = {"padrao": "x..x..x...x.x...x..x..x.x.x.....", "graus": [5, 4, 5, 8, 7, 5, 4, 3, 1, 3], "fonte": refrao.id}

        def build() -> dict:
            return {
                "nome": "build", "compassos": 4, "fonte": refrao.id, "vocal": "stutter",
                "kick": "", "clap": CLAP_2_E_4, "hat": "xxxxxxxxxxxxxxxx", "baixo": sem_baixo,
                "fx": ["filtro_fechando", "riser", "virada", "pausa_antes_do_drop"],
            }

        def drop(com_vocal: bool) -> dict:
            sec: dict = {
                "nome": "drop", "compassos": 16, "fonte": refrao.id,
                "vocal": "normal" if com_vocal else "nenhum",
                "kick": kick_2step, "clap": clap_2step, "hat": HAT_DISCO, "perc": "......x.......x.",
                "baixo": sub_808, "fx": [],
            }
            if not com_vocal:
                sec["chops"] = chops
            if harmonia:
                sec["harmonia_original"] = True
            return sec

        intro_sec: dict = {
            "nome": "intro", "compassos": 8, "fonte": refrao.id, "vocal": "nenhum",
            "kick": "", "clap": "", "hat": HAT_DISCO, "chops": chops, "baixo": sem_baixo, "fx": ["filtro_abrindo"],
        }
        verso_sec: dict = {
            "nome": "verso", "compassos": 16, "fonte": verso.id, "vocal": "normal",
            "kick": kick_2step, "clap": CLAP_2_E_4, "hat": HAT_DISCO, "baixo": sub_808, "fx": [],
        }
        outro_sec: dict = {
            "nome": "outro", "compassos": 8, "fonte": refrao.id, "vocal": "nenhum",
            "kick": "x.........x.....", "clap": CLAP_2_E_4, "hat": HAT_DISCO, "chops": chops, "baixo": sem_baixo,
            "fx": ["filtro_fechando"],
        }
        if harmonia:
            for sec in (intro_sec, verso_sec, outro_sec):
                sec["harmonia_original"] = True

        return {
            "justificativa": f"Preset UK garage 2-step: swing de 60%, kick sincopado, sub 808 e gancho de vocal chops de {refrao.id}.",
            "bpm": bpm, "kit": "house", "swing": 0.2, "transpor_semitons": 0,
            "secoes": [intro_sec, verso_sec, build(), drop(com_vocal=False), build(), drop(com_vocal=True), outro_sec],
        }

    def _bpm_ajustado(self, bpm_original: float) -> float:
        minimo, maximo = (bpm_original * f for f in RAZAO_BPM_CONFORTAVEL)
        limitado = min(max(self._bpm_alvo, minimo), maximo)
        arredondado = float(round(limitado))
        if arredondado < minimo:
            arredondado = float(math.ceil(minimo))
        elif arredondado > maximo:
            arredondado = float(math.floor(maximo))
        return arredondado if minimo <= arredondado <= maximo else round(limitado, 1)


def _escolher_refrao(analise: Analise) -> Secao:
    """Seção com mais energia entre as que têm vocal; desempata pela que se repete mais."""
    repeticoes = {s.rotulo: sum(x.rotulo == s.rotulo for x in analise.secoes) for s in analise.secoes}
    candidatas = [s for s in analise.secoes if s.vocal >= 0.5] or list(analise.secoes)
    return max(candidatas, key=lambda s: (s.energia, repeticoes[s.rotulo]))


def _escolher_verso(analise: Analise, refrao: Secao) -> Secao:
    candidatas = [s for s in analise.secoes if s.vocal >= 0.5 and s.rotulo != refrao.rotulo]
    return max(candidatas, key=lambda s: s.vocal) if candidatas else refrao
