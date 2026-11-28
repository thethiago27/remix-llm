"""JSON Schema do plano de remix. É o input_schema da ferramenta que o LLM é obrigado a chamar."""
from __future__ import annotations

import copy

from ..dominio import BEMOIS, NOMES_NOTAS, Analise
from ..validacao import (
    EFEITOS,
    INSTRUMENTOS,
    KITS,
    MODOS_VOCAL,
    PAPEIS,
    RAZAO_BPM,
    STEMS_HARMONIA,
    TIMBRES_BAIXO,
    VOICINGS,
)

PADRAO = {
    "type": "string",
    "pattern": "^([xo.]{16}|[xo.]{32})?$",
    "description": '16 passos por compasso (ou 32 para um padrão de 2 compassos que alterna): '
    '"x" batida, "o" batida fraca, "." silêncio. "" desliga.',
}
VOLUME = {
    "type": "number",
    "minimum": 0.2,
    "maximum": 1.5,
    "description": "Multiplicador opcional de ganho da camada (padrão 1.0; ex.: 0.5 para pad suave, 1.2 para lead).",
}

SCHEMA_PLANO = {
    "type": "object",
    "additionalProperties": False,
    "required": ["bpm", "secoes", "justificativa"],
    "properties": {
        "justificativa": {
            "type": "string",
            "description": "Duas ou três frases explicando a ideia do arranjo.",
        },
        "bpm": {"type": "number", "description": "BPM do remix."},
        "tom": {
            "type": "object",
            "additionalProperties": False,
            "required": ["tonica", "modo"],
            "description": "Opcional: corrige o tom da análise quando os acordes mostram outro (ex.: análise diz Dó maior, "
            "acordes são Dóm, Solm, Láb). Vale para melodias, chops e graus.",
            "properties": {
                "tonica": {"type": "string", "enum": list(NOMES_NOTAS) + list(BEMOIS)},
                "modo": {"type": "string", "enum": ["maior", "menor"]},
            },
        },
        "swing": {
            "type": "number",
            "minimum": 0,
            "maximum": 0.4,
            "description": "Atraso das semicolcheias pares (0 reto; 0.15–0.3 dá o balanço de UK garage e afro house).",
        },
        "kit": {
            "type": "string",
            "enum": list(KITS),
            "description": "house: sons com corpo e sidechain. funk: seco, curto, saturado e alto.",
        },
        "transpor_semitons": {
            "type": "integer",
            "minimum": -3,
            "maximum": 3,
            "description": "Transposição do vocal e do baixo, em semitons. 0 mantém o tom original.",
        },
        "secoes": {
            "type": "array",
            "minItems": 1,
            "items": {
                "type": "object",
                "additionalProperties": False,
                "required": ["nome", "compassos", "vocal"],
                "properties": {
                    "nome": {"type": "string", "minLength": 1, "description": "intro, build, drop, break, outro..."},
                    "compassos": {"type": "integer", "enum": [4, 8, 12, 16, 20, 24, 28, 32]},
                    "fonte": {
                        "type": "string",
                        "description": 'Id da seção original (ex.: "S3") de onde saem o vocal e a bateria original. "" = nenhuma.',
                    },
                    "vocal": {
                        "type": "string",
                        "enum": list(MODOS_VOCAL),
                        "description": "normal toca a fonte; loop repete os primeiros compassos; stutter picota (bom em build).",
                    },
                    "loop_compassos": {"type": "integer", "enum": [1, 2, 4]},
                    "bateria_original": {
                        "type": "boolean",
                        "description": "Usa a bateria separada da música original, sincronizada com o vocal da fonte.",
                    },
                    "harmonia_original": {
                        "type": "boolean",
                        "description": "Toca o instrumental da original sem percussão (acordes, guitarras, teclados), "
                        "sincronizado com o vocal da fonte. Dá corpo e combina com a melodia do vocal.",
                    },
                    "kick": PADRAO,
                    "clap": PADRAO,
                    "hat": PADRAO,
                    "perc": {**PADRAO, "description": "Tambor (atabaque) do tamborzão. " + PADRAO["description"]},
                    "baixo": {
                        "type": "object",
                        "additionalProperties": False,
                        "properties": {
                            "padrao": PADRAO,
                            "timbre": {
                                "type": "string",
                                "enum": list(TIMBRES_BAIXO),
                                "description": "sintetizado: curto, abaixa a cada kick (house). 808: grave de funk e "
                                "trap. slap: baixo estalado de brazilian bass / slap house.",
                            },
                            "seguir_original": {
                                "type": "boolean",
                                "description": "Toca a nota do baixo da original em cada compasso da fonte (acompanha a "
                                "harmonia). Ignora 'graus'.",
                            },
                            "graus": {
                                "type": "array",
                                "items": {"type": "integer", "minimum": 1, "maximum": 7},
                                "minItems": 1,
                                "maxItems": 8,
                                "description": "Graus da escala do tom, um por compasso, repetidos em ciclo.",
                            },
                            "volume": VOLUME,
                        },
                    },
                    "chops": {
                        "type": "object",
                        "additionalProperties": False,
                        "required": ["padrao", "graus"],
                        "description": "Melodia nova feita de sílabas da voz original afinadas na escala (vocal chop).",
                        "properties": {
                            "padrao": PADRAO,
                            "graus": {
                                "type": "array",
                                "items": {"type": "integer", "minimum": 1, "maximum": 14},
                                "minItems": 1,
                                "maxItems": 32,
                                "description": "Nota de cada batida do padrão, em graus da escala (8–14 = oitava de cima), em ciclo.",
                            },
                            "fonte": {"type": "string", "description": "Seção de onde tirar as sílabas (padrão: a fonte da seção)."},
                            "volume": VOLUME,
                        },
                    },
                    "sintes": {
                        "type": "array",
                        "description": "Camadas de sintetizador (supersaw, pluck, piano, órgão).",
                        "items": {
                            "type": "object",
                            "additionalProperties": False,
                            "required": ["instrumento", "papel", "padrao"],
                            "properties": {
                                "instrumento": {"type": "string", "enum": list(INSTRUMENTOS)},
                                "papel": {
                                    "type": "string",
                                    "enum": list(PAPEIS),
                                    "description": "acordes: o acorde do compasso em cada batida. arpejo: uma nota do "
                                    "acorde por batida, subindo. melodia: o grau de 'graus' em cada batida.",
                                },
                                "padrao": PADRAO,
                                "graus": {
                                    "type": "array",
                                    "items": {"type": "integer", "minimum": 1, "maximum": 14},
                                    "maxItems": 32,
                                    "description": "melodia: nota de cada batida (graus da escala, 8–14 = oitava de cima). "
                                    "acordes/arpejo sem seguir_original: grau do acorde de cada compasso.",
                                },
                                "oitava": {"type": "integer", "minimum": -2, "maximum": 2},
                                "voicing": {
                                    "type": "string",
                                    "enum": list(VOICINGS),
                                    "description": "triade (com terça), 5 (tônica, quinta e oitava: seguro quando a terça "
                                    "é duvidosa) ou 7 (tétrade diatônica: maj7/m7/7, ótimo em deep house, piano house e garage).",
                                },
                                "seguir_original": {
                                    "type": "boolean",
                                    "description": "Acordes/arpejo seguem os acordes detectados nos compassos da fonte (padrão).",
                                },
                                "volume": VOLUME,
                            },
                        },
                    },
                    "fx": {"type": "array", "items": {"type": "string", "enum": list(EFEITOS)}},
                },
            },
        },
    },
}


def schema_para_analise(
    analise: Analise,
    stems_disponiveis: set[str] | frozenset[str] | None = None,
) -> dict:
    """Especializa SCHEMA_PLANO com limites exatos de BPM, IDs de seção e stems disponíveis da música."""
    schema = copy.deepcopy(SCHEMA_PLANO)
    bpm_min = round(analise.bpm * RAZAO_BPM[0], 1)
    bpm_max = round(analise.bpm * RAZAO_BPM[1], 1)
    schema["properties"]["bpm"]["minimum"] = bpm_min
    schema["properties"]["bpm"]["maximum"] = bpm_max

    ids_fonte = [""] + [s.id for s in analise.secoes]
    props_secao = schema["properties"]["secoes"]["items"]["properties"]
    props_secao["fonte"]["enum"] = ids_fonte
    props_secao["chops"]["properties"]["fonte"]["enum"] = ids_fonte

    if stems_disponiveis is not None:
        disponiveis = set(stems_disponiveis)
        if "drums" not in disponiveis:
            props_secao["bateria_original"]["enum"] = [False]
        if not (STEMS_HARMONIA & disponiveis):
            props_secao["harmonia_original"]["enum"] = [False]
    return schema
