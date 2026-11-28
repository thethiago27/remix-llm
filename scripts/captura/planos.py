"""Planos de teste compartilhados pelos grupos de captura (2.5, 2.7 e 2.8).

* um plano por estilo das regras (`PlanejadorPorRegras`), a 124 BPM;
* `completo_house` e `completo_funk`, escritos à mão para exercitar todos os campos do plano: os quatro modos de
  vocal, bateria e harmonia originais, chops, as quatro vozes de sinte nos três papéis e nos três voicings, os
  três timbres de baixo (com e sem `seguir_original`), perc, padrões de 32 passos, swing, `tom`, transposição e
  todos os efeitos de seção.

Todos passam por `validar_plano` com os stems da música sintética; se algum deixar de passar, a captura falha.
"""
from __future__ import annotations

from typing import Any

from remixer.dominio import Analise
from remixer.planejamento import ESTILOS, PlanejadorPorRegras
from remixer.validacao import validar_plano

STEMS_SINTETICA = frozenset({"vocals", "drums", "bass", "other"})
KICK = "x...x...x...x..."
CLAP = "....x.......x..."
HAT = "..x...x...x...x."
HAT32 = "..x...x...x...x.x.x.x.x.x.x.x.x."  # 2 compassos: alterna a metade a cada compasso
PERC = "..x...x.o.x...x."


def _baixo(padrao: str, graus: list[int], timbre: str = "sintetizado", seguir: bool = False, volume: float = 1.0) -> dict:
    return {"padrao": padrao, "graus": graus, "timbre": timbre, "seguir_original": seguir, "volume": volume}


def _secao(nome: str, compassos: int, fonte: str = "", vocal: str = "nenhum", **resto: Any) -> dict:
    base = {"nome": nome, "compassos": compassos, "fonte": fonte, "vocal": vocal, "loop_compassos": 2,
            "bateria_original": False, "kick": "", "clap": "", "hat": "", "perc": "",
            "baixo": _baixo("", [1]), "fx": [], "harmonia_original": False}
    base.update(resto)
    return base


def _completo_house() -> dict:
    return {
        "bpm": 124.0, "transpor_semitons": 2, "kit": "house", "swing": 0.1, "justificativa": "Exercita todos os campos (house).",
        "tom": {"tonica": "Lá", "modo": "menor"},
        "secoes": [
            _secao("intro", 4, "", "nenhum", kick=KICK, hat=HAT, fx=["filtro_abrindo"],
                   sintes=[{"instrumento": "orgao", "papel": "acordes", "padrao": "x...............", "graus": [1, 6, 4, 5],
                            "oitava": 0, "voicing": "5", "seguir_original": False, "volume": 0.9}]),
            _secao("verso", 4, "S2", "normal", harmonia_original=True, kick=KICK, clap=CLAP, hat=HAT32, fx=["virada"],
                   baixo=_baixo("x...x...x...x...", [1, 5, 6, 4]),
                   sintes=[{"instrumento": "pluck", "papel": "arpejo", "padrao": "x.x.x.x.x.x.x.x.", "graus": [1, 5, 6, 4],
                            "oitava": 0, "voicing": "triade", "seguir_original": False, "volume": 0.8}]),
            _secao("build", 4, "S3", "stutter", bateria_original=True, kick=KICK, clap=CLAP, hat=HAT, perc=PERC,
                   fx=["riser", "filtro_fechando", "sirene", "rolo_de_caixa", "pausa_antes_do_drop"],
                   chops={"padrao": "x.x...x.x.x...x.", "graus": [1, 3, 5, 8], "fonte": "S3", "volume": 1.0}),
            _secao("drop", 4, "S3", "loop", loop_compassos=2, kick=KICK, clap=CLAP, hat=HAT, perc=PERC, fx=["impacto", "virada"],
                   baixo=_baixo("x..x..x...x.x...", [1, 1, 6, 4], "808", True, 1.2),
                   chops={"padrao": "x...x...x...x...", "graus": [5, 3, 1, 4], "fonte": "", "volume": 0.9},
                   sintes=[{"instrumento": "supersaw", "papel": "acordes", "padrao": "x...............", "graus": [],
                            "oitava": 0, "voicing": "7", "seguir_original": True, "volume": 1.0},
                           {"instrumento": "piano", "papel": "melodia", "padrao": "x.x.x...x.x.x...", "graus": [1, 3, 5, 6, 8],
                            "oitava": 1, "voicing": "triade", "seguir_original": False, "volume": 0.9}]),
            _secao("break", 4, "S2", "normal", harmonia_original=True, fx=["reverb_no_vocal", "filtro_abrindo"],
                   baixo=_baixo("x.......x.......", [6, 4], "slap", False, 0.9),
                   sintes=[{"instrumento": "pluck", "papel": "acordes", "padrao": "x...............", "graus": [6, 4, 1, 5],
                            "oitava": 0, "voicing": "triade", "seguir_original": False, "volume": 1.0}]),
            _secao("outro", 4, "", "nenhum", kick=KICK, hat=HAT, fx=["filtro_fechando"],
                   baixo=_baixo("x...x...x...x...", [1], "sintetizado", False, 0.8)),
        ],
    }


def _completo_funk() -> dict:
    return {
        "bpm": 120.0, "transpor_semitons": -1, "kit": "funk", "swing": 0.06, "justificativa": "Exercita todos os campos (funk).",
        "tom": {"tonica": "Dó", "modo": "maior"},
        "secoes": [
            _secao("intro", 4, "", "nenhum", kick=KICK, clap=CLAP, hat=HAT, perc=PERC, fx=["filtro_abrindo", "sirene"],
                   baixo=_baixo("x...x...x...x...", [1], "808", False, 0.9)),
            _secao("verso", 4, "S2", "normal", harmonia_original=True, bateria_original=True, kick="x..x..x...x.x...", clap=CLAP, hat=HAT,
                   perc=PERC, fx=["virada"], baixo=_baixo("x..x..x...x.x...", [1, 4, 5, 1], "808", True, 1.2)),
            _secao("breque", 4, "S3", "stutter", kick=KICK, clap=CLAP, hat=HAT,
                   fx=["filtro_fechando", "rolo_de_caixa", "sirene", "pausa_antes_do_drop"]),
            _secao("drop", 8, "S3", "normal", harmonia_original=True, kick="x..x..x...x.x...", clap=CLAP, hat=HAT32, perc=PERC,
                   fx=["impacto", "riser"], baixo=_baixo("x..x..x...x.x...", [1], "808", True, 1.5),
                   chops={"padrao": "x...x...x...x...", "graus": [1, 3, 5], "fonte": "S3", "volume": 1.0}),
            _secao("outro", 4, "", "nenhum", kick=KICK, hat=HAT, fx=["filtro_fechando"]),
        ],
    }


def planos_de_teste(analise: Analise, bpm_alvo: float = 124.0) -> dict[str, dict]:
    """Nome -> dicionário do plano, na ordem de execução. Falha se algum plano não validar."""
    planos: dict[str, dict] = {}
    for estilo in ESTILOS:
        planos[f"regras_{estilo}"] = PlanejadorPorRegras(bpm_alvo=bpm_alvo, estilo=estilo).planejar(
            analise, "", set(STEMS_SINTETICA))
    planos["completo_house"] = _completo_house()
    planos["completo_funk"] = _completo_funk()
    for nome, plano in planos.items():
        r = validar_plano(plano, analise, stems_disponiveis=set(STEMS_SINTETICA))
        if not r.ok:
            raise ValueError(f"Plano de teste '{nome}' inválido: {r.erros}")
    return planos
