"""As fixtures de paridade das features espaciais (tarefa 48.5): Tests/Referencias/espacial-atmos/ e as entradas delas no manifesto.

O orçamento das fixtures não cabe áudio, então os sinais são receitas (`casos.json`): senos e um ruído de LCG de 64 bits, que o Swift refaz
igual. Para cada caso este script grava as fronteiras, as entradas da rede, a condição e o dB de energia que contrato_espacial.py calcula
(torch.fft, float64), e o palco determinístico e a guarda de fallback.py sobre elas; o teste `ParidadeDasFeaturesEspaciaisTests` refaz os
sinais, roda o extrator, o `DiretorEspacialFallback` e a `GuardaFisicaEspacial` do app e compara (as features a menos de 1e-4).

Os casos cobrem os cantos do Apêndice A: silêncio presente, bus ausente, mono (L == R), um lado só, polaridade invertida, batida curta
(um quadro), batida depois do fim do áudio, bus mais curto com DC, um estalo no meio da batida (o fluxo) e as fronteiras pela grade do motor
num BPM quebrado.

Em coreml/ fica o mesmo `CrossStemSpatialTransformer` com largura 16 (poucos KB, sem treino, semente fixa), compilado por exportar.py com o
T flexível, e um par entrada/saída do PyTorch: a paridade CoreML × PyTorch do `DiretorEspacialCoreML` (48.7) sem o modelo publicado.

    tools/treino-bnns/.venv/bin/python -I tools/treino-espacial/gerar_fixtures.py --referencias <worktree>/macos/RemixStudio/Tests/Referencias

Licença MIT.
"""

import argparse
import hashlib
import json
import math
import re
import sys
from pathlib import Path

import numpy as np
import torch

AQUI = Path(__file__).resolve().parent
sys.path.insert(0, str(AQUI))

from contrato_espacial import TAXA, extrair, fronteiras, objetos_da_saida, voz_ativa  # noqa: E402
from fallback import dirigir_fallback, guardar  # noqa: E402

RECEITA = ("Cada canal é Float32(Σ componentes em float64), amostra i de 0 a n−1. seno [f, a]: a·sin(2π·f·i/44100). dc [a]: a. ruido [s, a]: "
           "a·(2·((x_{i+1} >> 11)·2^−53) − 1), com x_0 = s e x_{k+1} = x_k·6364136223846793005 + 1442695040888963407 mod 2^64. janela [de, ate]: "
           "o componente só vale em de ≤ i < ate. Um canal vazio é silêncio; um bus com um canal só é mono (L == R).")

CASOS = {
    "cantos": {
        "fronteiras": [0, 4096, 5596, 9000, 13000, 20000],
        "secoes": [[2, "intro", [0.3, 0.4, 0.5]], [3, "drop", [0.9, 0.8, 0.7]]],
        "kit_denso": True,
        "buses": {
            "bateria_chao": {"n": 15000, "canais": [[{"seno": [220, 0.4]}, {"ruido": [11, 0.3]}],
                                                    [{"seno": [330, 0.4]}, {"ruido": [12, 0.3]}]]},
            "vocal_seco": {"n": 15000, "canais": [[{"seno": [440, 0.5]}, {"ruido": [13, 0.05]}]]},
            "bateria_aereos": {"n": 15000, "canais": [[{"ruido": [14, 0.6]}], []]},
            "harmonia_espacial": {"n": 15000, "canais": [[{"seno": [1000, 0.4]}], [{"seno": [1000, -0.4]}]]},
            "sintes_espacial": {"n": 15000, "canais": [[], []]},
            "chops_espacial": {"n": 15000, "canais": [[{"ruido": [15, 0.8], "janela": [2500, 3000]}],
                                                      [{"ruido": [16, 0.8], "janela": [2500, 3000]}]]},
            "fx": {"n": 9000, "canais": [[{"dc": [0.2]}, {"ruido": [17, 0.1]}], [{"dc": [0.2]}, {"ruido": [18, 0.1]}]]},
        },
    },
    "grade": {
        "grade": {"bpm": 127.3, "compassos": 1},
        "secoes": [[4, "build", [0.72, 0.55, 0.65]]],
        "kit_denso": False,
        "buses": {
            "harmonia_espacial": {"n": 85000, "canais": [[{"seno": [523.25, 0.3]}, {"seno": [659.25, 0.2]}],
                                                         [{"seno": [523.25, 0.25]}, {"seno": [784.0, 0.2]}]]},
            "vocal_seco": {"n": 85000, "canais": [[{"seno": [220, 0.3]}, {"ruido": [21, 0.02]}]]},
            "fx": {"n": 85000, "canais": [[{"ruido": [22, 0.2], "janela": [0, 30000]}], [{"ruido": [23, 0.2], "janela": [0, 30000]}]]},
        },
    },
}


def ruido(semente, n):
    saida = np.empty(n)
    x = semente % (1 << 64)
    for i in range(n):
        x = (x * 6364136223846793005 + 1442695040888963407) % (1 << 64)
        saida[i] = (x >> 11) * 2.0 ** -53 * 2 - 1
    return saida


def canal(componentes, n):
    i = np.arange(n)
    soma = np.zeros(n)
    for c in componentes:
        if "seno" in c:
            f, a = c["seno"]
            v = a * np.sin(2 * math.pi * f * i / TAXA)
        elif "dc" in c:
            v = np.full(n, float(c["dc"][0]))
        else:
            s, a = c["ruido"]
            v = a * ruido(s, n)
        if "janela" in c:
            de, ate = c["janela"]
            v = np.where((i >= de) & (i < ate), v, 0.0)
        soma += v
    return soma.astype(np.float32)


def bus(receita):
    canais = [canal(c, receita["n"]) for c in receita["canais"]]
    return np.stack(canais)


def sha256(caminho):
    return hashlib.sha256(caminho.read_bytes()).hexdigest()


def entrada_do_manifesto(caminho, relativo, origem, tolerancia, npy=None):
    entrada = {"sha256": sha256(caminho), "bytes": caminho.stat().st_size, "origem": origem, "grupo": "espacial_atmos",
               "tolerancia": tolerancia, "versionado": True}
    if npy is not None:
        entrada["dtype"] = npy.dtype.str
        entrada["forma"] = list(npy.shape)
    return relativo, entrada


def atualizar_manifesto(manifesto, entradas):
    """Troca só as entradas `espacial-atmos/` do texto do manifesto, no fim de `arquivos`, sem reescrever o resto (os floats antigos não
    voltariam com os mesmos dígitos pelo json do Python)."""
    texto = manifesto.read_text(encoding="utf-8")
    # tira as entradas antigas deste grupo
    texto = re.sub(r',\n    "espacial-atmos/[^"]*": \{\n(?:      .*\n|        .*\n)*?    \}(?=\n|,)', "", texto)
    fim = texto.rstrip().rfind("\n  }\n}")
    assert fim > 0 and texto.rstrip().endswith("}\n  }\n}"), "manifesto com outro formato"
    novos = []
    for relativo, entrada in entradas:
        corpo = json.dumps(entrada, indent=2, ensure_ascii=False).replace("\n", "\n    ")
        novos.append(f'    {json.dumps(relativo, ensure_ascii=False)}: {corpo}')
    base = texto.rstrip()[:fim]
    novo = base + ",\n" + ",\n".join(novos) + "\n  }\n}\n"
    json.loads(novo)
    manifesto.write_text(novo, encoding="utf-8")


def fixture_coreml(pasta, entradas, refazer):
    """O modelo estreito compilado e o par entrada/saída do PyTorch, em `pasta`/coreml. O compilador do CoreML não é determinístico byte a
    byte (o coremldata.bin muda de um processo para outro), então o .mlmodelc existente fica, a menos de `refazer`; os dois casos são
    conferidos contra o PyTorch."""
    import coremltools as ct
    from exportar import TOLERANCIA, entradas_de_conferencia, para_mlmodelc
    from modelo import CrossStemSpatialTransformer

    torch.manual_seed(4807)
    modelo = CrossStemSpatialTransformer(largura=16).eval()
    destino = pasta / "coreml" / "espacial-sintetico.mlmodelc"
    if refazer or not destino.exists():
        para_mlmodelc(modelo, destino, descricao="espacial-sintetico (fixture)")
    entrada, condicao, mascara = entradas_de_conferencia(37, 0, 4807)
    with torch.no_grad():
        saida = modelo(torch.from_numpy(entrada), torch.from_numpy(condicao), torch.from_numpy(mascara)).numpy()
    compilado = ct.models.CompiledMLModel(str(destino), compute_units=ct.ComputeUnit.CPU_ONLY)
    diferenca = float(np.abs(compilado.predict({"entrada_slots": entrada, "condicao": condicao, "mascara": mascara})["saida"] - saida).max())
    print(f"coreml: o espacial-sintetico.mlmodelc reproduz o PyTorch a {diferenca:.3g}")
    if diferenca > TOLERANCIA:
        sys.exit(f"o espacial-sintetico.mlmodelc não reproduz o modelo de semente 4807 (diferença {diferenca:.3g}); rode com --refazer-coreml")
    origem = ("CrossStemSpatialTransformer(largura=16), torch.manual_seed(4807), sem treino, por exportar.para_mlmodelc: "
              "tools/treino-espacial/gerar_fixtures.py (tarefa 48.5)")
    for arquivo in sorted(f for f in destino.rglob("*") if f.is_file()):
        relativo = f"espacial-atmos/coreml/{arquivo.relative_to(pasta / 'coreml').as_posix()}"
        entradas.append(entrada_do_manifesto(arquivo, relativo, origem, {
            "tipo": "informativo", "comparacao": "o modelo compilado inteiro; o teste confere a saída dele contra saida.npy",
            "meta": "os bytes iguais"}))
    for nome, matriz, tolerancia in (
            ("entrada_slots.npy", entrada, None), ("condicao.npy", condicao, None), ("mascara.npy", mascara, None),
            ("saida.npy", saida.astype(np.float32), {"tipo": "absoluto", "comparacao": "a saída do CoreML contra a do PyTorch", "meta": 1e-4})):
        caminho = pasta / "coreml" / nome
        np.save(caminho, matriz.astype("<f4"), allow_pickle=False)
        entradas.append(entrada_do_manifesto(caminho, f"espacial-atmos/coreml/{nome}", origem,
                                             tolerancia or {"tipo": "informativo", "comparacao": "a entrada", "meta": "a entrada"},
                                             npy=matriz.astype("<f4")))


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--referencias", type=Path, required=True, help="a pasta Tests/Referencias do app")
    p.add_argument("--refazer-coreml", action="store_true", help="recompila o espacial-sintetico.mlmodelc (os bytes mudam)")
    args = p.parse_args()
    pasta = args.referencias / "espacial-atmos"
    pasta.mkdir(parents=True, exist_ok=True)
    entradas = []
    origem = "contrato_espacial.py (torch.fft, float64) sobre as receitas de casos.json: tools/treino-espacial/gerar_fixtures.py (tarefa 48.5)"
    casos = {"receita": RECEITA, "casos": CASOS}
    caminho = pasta / "casos.json"
    caminho.write_text(json.dumps(casos, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")
    entradas.append(entrada_do_manifesto(caminho, "espacial-atmos/casos.json", "as receitas dos sinais e as seções dos casos: "
                                         "tools/treino-espacial/gerar_fixtures.py (tarefa 48.5)",
                                         {"tipo": "informativo", "comparacao": "as receitas", "meta": "as receitas"}))
    for nome, caso in CASOS.items():
        if "grade" in caso:
            a = fronteiras(caso["grade"]["bpm"], caso["grade"]["compassos"])
        else:
            a = caso["fronteiras"]
        buses = {b: bus(r) for b, r in caso["buses"].items()}
        secoes = [(s[0], s[1], tuple(s[2])) for s in caso["secoes"]]
        entrada, condicao, _, energia = extrair(buses, a, secoes, caso["kit_denso"])
        palco = dirigir_fallback(entrada, condicao)
        guardados = guardar(objetos_da_saida(palco), entrada, condicao, voz_ativa(energia))
        # uma trajetória que provoca a guarda: fora do palco, dentro do cone da voz e com saltos maiores que o passo máximo
        sorteio = np.random.default_rng(4805)
        provocacao = np.stack([sorteio.uniform(-1.3, 1.3, (12, len(a) - 1)), sorteio.uniform(0.4, 1.3, (12, len(a) - 1)),
                               sorteio.uniform(-0.2, 0.45, (12, len(a) - 1)), sorteio.uniform(-0.1, 0.9, (12, len(a) - 1))], axis=-1)
        provocacao[0, :, :3] = [[0.1, 0.9, 0.1], [-0.9, 0.95, 0.05], [0.9, 0.95, 0.05], [0.0, 0.8, 0.2], [0.24, 0.72, 0.0]][:len(a) - 1]
        provocada = guardar(provocacao, entrada, condicao, voz_ativa(energia))
        sub = pasta / nome
        sub.mkdir(exist_ok=True)
        for arquivo, matriz, tolerancia in (
                ("fronteiras.npy", np.asarray(a, dtype="<i8"), {"tipo": "exato", "comparacao": "igualdade exata", "meta": 0}),
                ("entrada_slots.npy", entrada.astype("<f4"), {"tipo": "absoluto", "comparacao": "as 24 features de cada slot e batida", "meta": 1e-4}),
                ("condicao.npy", condicao.astype("<f4"), {"tipo": "exato", "comparacao": "igualdade exata", "meta": 0}),
                ("energia_db.npy", energia.astype("<f8"), {"tipo": "absoluto", "comparacao": "o dB de energia de cada slot e batida", "meta": 1e-6}),
                ("fallback_saida.npy", palco.astype("<f4"),
                 {"tipo": "absoluto", "comparacao": "o DiretorEspacialFallback sobre as entradas do Python, [6, T, 5]", "meta": 1e-6}),
                ("objetos_guardados.npy", guardados.astype("<f8"),
                 {"tipo": "absoluto", "comparacao": "a GuardaFisicaEspacial sobre o fallback, [12, T, 4] (x, y, z, size)", "meta": 1e-6}),
                ("provocacao.npy", provocacao.astype("<f8"), {"tipo": "informativo", "comparacao": "a entrada da guarda", "meta": "a entrada"}),
                ("provocacao_guardada.npy", provocada.astype("<f8"),
                 {"tipo": "absoluto", "comparacao": "a GuardaFisicaEspacial sobre provocacao.npy, [12, T, 4]", "meta": 1e-12})):
            destino = sub / arquivo
            np.save(destino, matriz, allow_pickle=False)
            entradas.append(entrada_do_manifesto(destino, f"espacial-atmos/{nome}/{arquivo}", origem, tolerancia, npy=matriz))
        print(f"{nome}: T = {len(a) - 1}, fronteiras {a}")
    fixture_coreml(pasta, entradas, args.refazer_coreml)
    atualizar_manifesto(args.referencias / "manifesto.json", entradas)
    print(f"{len(entradas)} arquivos em {pasta}, manifesto atualizado")


if __name__ == "__main__":
    main()
