"""Tarefa 7 (acrescentada depois da Fase 1): fixtures de JSON do Python para o `LeitorJSON`, o `EscritorJSON` e o `reprPython` do Swift.

* `validos`: texto -> `json.dumps(json.loads(texto), ensure_ascii=False, indent=2)` e a variante compacta (indent=None), com os tipos de
  cada número preservados (inteiro, inteiro grande e real) e NaN/Infinity;
* `invalidos`: texto -> (motivo, pos, linha, coluna) do `json.JSONDecodeError`, com o Python 3.11 (as mensagens mudam no 3.13);
* `reprs`: `repr()` de textos, floats e valores; formatos `:.1f` e `:.0%`.
"""
from __future__ import annotations

import json
import random

from . import base

GRUPO = "json_python"
DESCRICAO = "json.loads/dumps, JSONDecodeError e repr do Python, para o JSON do Swift"

VALIDOS = [
    "null", "true", "false", "0", "-0", "7", "-7", "123456789012345678901234567890", "-9223372036854775808", "9223372036854775807",
    "9223372036854775808", "-9223372036854775809", "1.5", "-0.0", "0.1", "1e5", "1E5", "1e+5", "1e-5", "1.5e300", "1e400", "-1e400", "5e-324",
    "1.7976931348623157e308", "123456789.123456789", "100000.0", "1e16", "1e15", "1e22", "1e-4", "1e-5", "0.0001", "0.00001", "123456789012345680.0",
    "NaN", "Infinity", "-Infinity", "[NaN, Infinity, -Infinity, 1]", '""', '"abc"', '"a\\"b\\\\c\\/d\\b\\f\\n\\r\\t"', '"\\u00e9\\u4e2d\\ud83d\\ude00"',
    '"é中😀"', '"\\u0000\\u001f\\u007f"', "\"  \"", "[]", "{}", "[ ]", "{ }", "[1,2,3]", "[1, [2, [3, []]]]", '{"a":1}', '{"a":1,"b":[true,null]}',
    '{"b":1,"a":2}', '{"a":1,"a":2}', '{"a":1,"b":2,"a":3}', '{"":1}', '{"a":{"b":{"c":{}}}}', '  \n\t {"a" : [ 1 , 2 ] }  \r\n', "[1.0, 2, 3.5e0, 4E0]",
    '{"é":"ü","中":["😀"]}', "[0, -0, 0.0, -0.0, 1e0]", '{"n": 12345678901234567890, "f": 12345678901234567890.0}', "[1e-7, 1e-6, 123e-9]",
    "[0.30000000000000004, 0.1, 2.5, 100.0, 1.0e2]",
]

INVALIDOS = [
    "", " ", "\n", "[", "]", "{", "}", "[1,", "[1,]", "[1 2]", "[1,,2]", '{"a"', '{"a":', '{"a":1', '{"a":1,', '{"a":1,}', '{"a" 1}', '{a:1}', "{'a':1}",
    '{"a":1 "b":2}', '{"a":}', '{,}', '{"a":1}}', "[1]]", "[1] 2", "nul", "nulll", "tru", "True", "None", "falsee", "Nan", "nan", "inf", "+1", "01", "1.", ".5",
    "1e", "1e+", "--1", "-", "- 1", "0x10", "1_000", '"abc', '"abc\\', '"ab\\xcd"', '"\\u12"', '"\\u12g4"', '"a\nb"', '"a\tb"', '"\u0001"',
    "'abc'", "[1, 2", '[1, 2}', '{"a": [1, 2}', '{"a": 1]', "﻿[1]", "[\n1,\n2,\n]", '{\n  "a": 1,\n  "b": ,\n}', 'x', "[x]", '{"a": x}', '{"a": 1} x',
    "Infinit", "-Infinit", "NaN1", "[1 ]x", "[1,\n\n  2\n  3]", '{"a":1,\n"b" 2}', "é", '["é", ]', '"\\q"', '"\\', '[1] [2]', "{}{}", "[,]",
]

REPRS_TEXTO = ["", "abc", "it's", 'say "hi"', "it's \"both\"", "a\nb\tc\r", "back\\slash", "é中😀", "\u0000\u0007\u001f\u007f\u0080\u009f", " ", " ",
               "퟿", "😀", "tab\there", "'", '"', "'\"", "\\'", "​", "x́"]
FLOATS = [0.0, -0.0, 1.0, 8.0, 0.1, 0.5, 1.5, 100.0, 1e15, 1e16, 1e17, 1.2345678901234567e22, 1e-4, 1e-5, 1.5e-7, 123456789.0, 0.30000000000000004,
          5e-324, 1.7976931348623157e308, 2.0 ** 53, 2.0 ** 63, 124.0, 0.06, 0.12, 7.5, 15.0, 1 / 3, 2 / 3, 1e22, 1e21, 9007199254740993.0]
FORMATOS = [0.0, 0.05, 0.15, 0.25, 0.35, 0.45, 0.5, 1.0, 1.25, 1.35, 2.5, 2.675, 8.45, 9.95, 99.95, -0.05, -1.5, 123.456, 0.125, 0.375, 1e-9, 12345.6789]
FRACOES = [0.0, 0.005, 0.125, 0.5, 0.505, 0.995, 1.0, 0.354, 0.3549, 0.355, 0.2345, 0.4, 0.07, 0.0049, 0.0051, 1.5, -0.125]


def _tipado(v):
    """Lista de 'tipos' dos números, na ordem em que aparecem, para conferir inteiro, real e inteiro grande."""
    if isinstance(v, bool) or v is None or isinstance(v, str):
        return []
    if isinstance(v, int):
        return ["inteiro" if -(2 ** 63) <= v < 2 ** 63 else "inteiro_grande"]
    if isinstance(v, float):
        return ["real"]
    if isinstance(v, list):
        return [t for x in v for t in _tipado(x)]
    return [t for x in v.values() for t in _tipado(x)]


def rodar(ctx: base.Contexto) -> None:
    validos = []
    for texto in VALIDOS:
        v = json.loads(texto)
        validos.append({"texto": texto, "indent2": json.dumps(v, ensure_ascii=False, indent=2), "compacto": json.dumps(v, ensure_ascii=False),
                        "tipos": _tipado(v)})
    # Um lote sorteado de documentos aninhados (semente fixa): a ida e volta contra o json.dumps do Python.
    rng = random.Random(20261128)

    def sorteio(prof: int):
        r = rng.random()
        if prof > 3 or r < 0.35:
            return rng.choice([None, True, False, rng.randint(-10 ** 6, 10 ** 6), rng.randint(-2 ** 70, 2 ** 70), rng.uniform(-1e6, 1e6), rng.random(), 1e-9 * rng.random(),
                               float(rng.randint(-1000, 1000)), "texto", "áé😀\n\"\\", ""])
        if r < 0.65:
            return [sorteio(prof + 1) for _ in range(rng.randint(0, 4))]
        return {rng.choice(["a", "b", "c", "é", "nome", "k1", "k2", ""]) + str(i): sorteio(prof + 1) for i in range(rng.randint(0, 4))}

    for _ in range(80):
        v = sorteio(0)
        texto = json.dumps(v, ensure_ascii=rng.random() < 0.5)
        validos.append({"texto": texto, "indent2": json.dumps(json.loads(texto), ensure_ascii=False, indent=2),
                        "compacto": json.dumps(json.loads(texto), ensure_ascii=False), "tipos": _tipado(json.loads(texto))})
    invalidos = []
    for texto in INVALIDOS:
        try:
            json.loads(texto)
        except json.JSONDecodeError as erro:
            invalidos.append({"texto": texto, "motivo": erro.msg, "pos": erro.pos, "linha": erro.lineno, "coluna": erro.colno})
        else:  # o Python aceita mais do que parece (por exemplo, substitutos soltos como "\\ud800"): esses casos não entram
            ctx.avisar(f"o Python aceitou {texto!r}; fora dos inválidos")
    reprs = {
        "textos": [{"texto": t, "repr": repr(t)} for t in REPRS_TEXTO],
        "floats": [{"bits": float.hex(x), "repr": repr(x), "json": json.dumps(x)} for x in FLOATS],
        "valores": [{"python": p, "repr": repr(json.loads(p))} for p in ['null', 'true', 'false', '8', '8.0', '"it\'s"', '[1, 2.5, "a", null, true]',
                                                                          '{"a": 1, "b": [1.0, {"c": null}], "d": "x\\ny"}', '[]', '{}', '[[], {}]']],
        "formato_1f": [{"bits": float.hex(x), "texto": f"{x:.1f}"} for x in FORMATOS],
        "formato_0pct": [{"bits": float.hex(x), "texto": f"{x:.0%}"} for x in FRACOES],
    }
    ctx.json("json/validos.json", validos, origem="json.loads + json.dumps(ensure_ascii=False, indent=2) e compacto (indent=None)", tolerancia="bytes")
    ctx.json("json/invalidos.json", invalidos, origem="json.loads(texto) -> JSONDecodeError(msg, pos, lineno, colno), Python 3.11", tolerancia="bytes")
    ctx.json("json/reprs.json", reprs, origem="repr() e formatos :.1f e :.0% do Python", tolerancia="bytes")
