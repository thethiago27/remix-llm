"""Tarefa 2.8: planejamento e corpus de validação.

* Regras: 6 estilos x análises x BPM alvo (90, 118, 124, 130, 174) x combinações de stems.
* `schema_para_analise` e `resumo_para_llm` com várias combinações de stems (texto exato, como o prompt leva).
* Prompts de `planejar` e `revisar` e os textos das ferramentas, capturados com uma fábrica de agente falsa
  (como os testes atuais fazem); nada de rede, de chave ou de `.env`.
* `_extrair_json_texto`, `montar_pedido`, `classe_da_nota`, `camelot`, `filtrar_secoes`, `_chave_cache`.
* Corpus de cerca de 600 casos de validação: plano base + mutações (caminho e valor) + conjunto de stems, com os
  `erros` e `avisos` do Python.

Análises usadas: a sintética (versionada) e a de teste dos pytest (`analise_demo`); as reais, só em local.
"""
from __future__ import annotations

import copy
import json
import math
import random
import tempfile
from pathlib import Path
from typing import Any

import numpy as np

from remixer import analise as A
from remixer import separacao
from remixer import web
from remixer.dominio import _ALIASES_NOTAS, BEMOIS, NOMES_NOTAS, Analise, Plano, Secao, Tonalidade, classe_da_nota
from remixer.planejamento import ESTILOS, PlanejadorAntigravity, PlanejadorPorRegras
from remixer.planejamento import antigravity as AG
from remixer.planejamento.schema import schema_para_analise
from remixer.validacao import validar_plano

from . import base, planos

GRUPO = "planejamento"
DESCRICAO = "regras, schema, resumo, prompts (agente falso), helpers e corpus de validação"

BPMS_ALVO = (90.0, 118.0, 124.0, 130.0, 174.0)
STEMS_COMBINACOES = {
    "todos": ["bass", "drums", "other", "vocals"], "so_voz": ["vocals"], "voz_e_other": ["other", "vocals"],
    "voz_e_instrumental": ["instrumental", "vocals"], "voz_e_harmonia": ["harmonia", "vocals"], "nenhum_informado": None,
}
ALVO_DE_CASOS_DE_VALIDACAO = 620
SEMENTE_DO_CORPUS = 20261128


def analise_demo() -> Analise:
    """A fixture `analise_demo` de tests/test_antigravity.py (120 BPM, Lá menor, 3 seções)."""
    secoes = (Secao("S1", "A", 0, 8, energia=0.1, vocal=0.0), Secao("S2", "B", 8, 16, energia=0.6, vocal=1.0),
              Secao("S3", "C", 24, 8, energia=1.0, vocal=1.0))
    return Analise(bpm=120.0, tonalidade=Tonalidade(9, "menor"), inicios_compasso=np.arange(33) * 2.0, secoes=secoes, duracao=64.0,
                   notas_baixo=tuple([9, 5, 0, 7] * 8), acordes=tuple([(9, "menor"), (5, "maior"), (0, "maior"), (7, "maior")] * 8))


def _stems(nome: str) -> set[str] | None:
    lista = STEMS_COMBINACOES[nome]
    return None if lista is None else set(lista)


# --------------------------------------------------------------------------------------------------
# Regras, schema e resumo
# --------------------------------------------------------------------------------------------------

def _regras(ctx: base.Contexto, analises: dict[str, Analise], *, pasta: str, versionado: bool, musica: str | None,
            combinacoes: tuple[str, ...]) -> None:
    linhas = []
    for nome_analise, analise in analises.items():
        for estilo in ESTILOS:
            for bpm in BPMS_ALVO:
                for comb in combinacoes:
                    stems = _stems(comb)
                    plano = PlanejadorPorRegras(bpm_alvo=bpm, estilo=estilo).planejar(analise, "", stems)
                    linhas.append({"analise": nome_analise, "estilo": estilo, "bpm_alvo": bpm, "stems": comb, "plano": plano,
                                   "valido": validar_plano(plano, analise, stems_disponiveis=stems).ok})
    ctx.jsonl(f"{pasta}/regras.jsonl", linhas, versionado=versionado, musica=musica,
              origem="PlanejadorPorRegras(bpm_alvo, estilo).planejar(analise, '', stems)", tolerancia="bytes")


def _schema_e_resumo(ctx: base.Contexto, analises: dict[str, Analise], *, pasta: str, versionado: bool, musica: str | None) -> None:
    linhas = []
    for nome_analise, analise in analises.items():
        for comb in STEMS_COMBINACOES:
            stems = _stems(comb)
            esquema = schema_para_analise(analise, stems_disponiveis=stems)
            linhas.append({"analise": nome_analise, "stems": comb,
                           "schema_texto": json.dumps(esquema, ensure_ascii=False, indent=2),
                           "resumo_texto": json.dumps(analise.resumo_para_llm(stems_disponiveis=stems), ensure_ascii=False, indent=2)})
    ctx.jsonl(f"{pasta}/schema_e_resumo.jsonl", linhas, versionado=versionado, musica=musica,
              origem="json.dumps(schema_para_analise(...), indent=2) e json.dumps(resumo_para_llm(...), indent=2)", tolerancia="bytes")


# --------------------------------------------------------------------------------------------------
# Prompts do agente falso
# --------------------------------------------------------------------------------------------------

def _prompts(ctx: base.Contexto, analise: Analise, nome_analise: str) -> None:
    casos = []
    bom = PlanejadorPorRegras(estilo="house").planejar(analise, "", {"vocals", "other"})
    ruim = copy.deepcopy(bom)
    ruim["secoes"][0]["compassos"] = 5
    ruim["secoes"][1]["bateria_original"] = True  # sem drums: inválido
    com_aviso = copy.deepcopy(bom)
    com_aviso["bpm"] = round(analise.bpm * 1.18, 1)  # fora da faixa confortável: gera aviso, não erro

    def sessao(metodo: str, argumentos: dict, stems: set[str] | None, **construtor) -> dict:
        registro: dict[str, Any] = {"metodo": metodo, "stems": None if stems is None else sorted(stems)}

        class Resposta:
            async def text(self) -> str:
                return "Plano concluído."

        class AgenteFalso:
            def __init__(self, config: Any) -> None:
                self._ferramentas = {f.__name__: f for f in config.tools}
                registro["config"] = {
                    "ferramentas": list(self._ferramentas),
                    "docstrings": {n: f.__doc__ for n, f in self._ferramentas.items()},
                    "instrucoes_do_sistema": getattr(config.system_instructions, "identity", repr(config.system_instructions)),
                    "orcamento": {"max_model_calls": config.budget_config.max_model_calls, "max_tool_calls": config.budget_config.max_tool_calls},
                    "model": getattr(getattr(config, "model", None), "name", getattr(config, "model", None)),
                }

            async def __aenter__(self) -> "AgenteFalso":
                return self

            async def __aexit__(self, *args: Any) -> bool:
                return False

            async def chat(self, prompt: str) -> Resposta:
                registro["prompt"] = prompt
                f = self._ferramentas
                registro["ferramentas_respostas"] = {
                    "obter_schema_plano": f["obter_schema_plano"](),
                    "registrar_plano_json_malformado": f["registrar_plano"]('{"bpm": '),
                    "registrar_plano_com_erros": f["registrar_plano"](json.dumps(ruim)),
                    "registrar_plano_com_aviso": f["registrar_plano"](json.dumps(com_aviso)),
                    "registrar_plano_ok": f["registrar_plano"](json.dumps(bom)),
                }
                return Resposta()

        with base.permitir_dotenv_vazio():
            planejador = PlanejadorAntigravity(api_key="chave-de-teste", agente_factory=AgenteFalso, **construtor)
            registro["rotulo_modelo"] = planejador.rotulo_modelo
            registro["resultado_igual_ao_plano_ok"] = getattr(planejador, metodo)(analise, **argumentos) == bom
        return registro

    stems = {"vocals", "other"}
    casos.append(sessao("planejar", {"pedido": "", "stems_disponiveis": stems}, stems))
    casos.append(sessao("planejar", {"pedido": "remix funk de baile\n\nInstruções extras do usuário:\nmenos reverb", "stems_disponiveis": stems},
                        stems, modelo="gemini-4-hydrogen", thinking_level="high"))
    casos.append(sessao("planejar", {"pedido": "house", "stems_disponiveis": None}, None))
    critica = {"lufs_integrado": -11.2, "lufs_alvo": -10.0, "pico_dbfs": -1.0, "secoes": [], "problemas": ["Seção 2 (verso): exemplo."]}
    casos.append(sessao("revisar", {"pedido": "house", "plano_atual": bom, "relatorio_critica": critica, "stems_disponiveis": stems}, stems))
    ctx.json(f"planejamento/{nome_analise}/prompts.json", {"analise": nome_analise, "casos": casos, "instrucoes_do_agente": AG._INSTRUCOES_AGENTE,
                                                          "modelos": [m["id"] for m in AG.MODELOS_GEMINI], "niveis": list(AG.NIVEIS_THINKING)},
             origem="PlanejadorAntigravity.planejar/revisar com agente_factory falso", tolerancia="bytes", indentar=True)


# --------------------------------------------------------------------------------------------------
# Helpers pequenos
# --------------------------------------------------------------------------------------------------

def _helpers(ctx: base.Contexto, analise: Analise, plano_dict: dict) -> None:
    extrair = [
        "", "   ", "{}", '{"a": 1}', "texto sem json", '```json\n{"a": 1}\n```', '```\n{"a": 2}\n```', 'antes ```json\n{"x": [1, 2]}\n``` depois',
        '```json\n{"a": 1}\n``` e ```json\n{"b": 2}\n```', '```json\n[1, 2, 3]\n```', "[1, 2, 3]", '{"a": }', '```json\n{"a": }\n```\n{"ok": true}',
        '  {"acentuação": "Dó#"}  ', '```JSON\n{"a": 1}\n```', '{"a": {"b": {"c": 1}}}', '```json {"inline": true} ```', "null", '"texto"', "NaN",
        '{"n": NaN}', '{"n": 1e400}', '```json\n{"a": 1}\n```\n```json\n{"b": 2}\n```',
    ]
    pedidos = [("", ""), ("  ", " "), ("house", ""), ("", "mais grave"), ("house", "mais grave"), (" house ", " mais grave "),
               ("remix\nem duas linhas", "extra\ncom linha"), (None, None), ("só pedido", None), (None, "só extra")]
    notas = sorted({*NOMES_NOTAS, *BEMOIS, *_ALIASES_NOTAS, "", " Dó ", " Do# ", "do", "DO", "Dó  ", "H", "C##", "Cb", "B#", "Fb", "dó", "Láb", "Sol#"})
    entradas_nota: list[Any] = [*notas, None, 3, 3.5, True, ["Dó"], {}]
    camelot = [{"tonica": t, "modo": m, "camelot": Tonalidade(t, m).camelot, "nome": Tonalidade(t, m).nome} for m in ("maior", "menor") for t in range(12)]
    plano = Plano.de_dict(plano_dict)
    nomes = [s.nome.lower() for s in plano.secoes]
    selecoes = ["", " ", ",", nomes[0], f"{nomes[0]},{nomes[-1]}", "1", "1,2", "2,1", "99", "ninguem", nomes[0].upper(), f" {nomes[0]} , 1 ",
                "1,1", f"{nomes[0]},{nomes[0]}", "0", "-1", "1.5"]
    filtros = []
    for selecao in selecoes:
        try:
            r = plano.filtrar_secoes(selecao)
            filtros.append({"selecao": selecao, "secoes": [s.nome for s in r.secoes], "compassos": r.total_compassos})
        except ValueError as erro:
            filtros.append({"selecao": selecao, "erro": str(erro)})

    resultados_nota = []
    for entrada in entradas_nota:
        resultados_nota.append({"entrada": entrada, "classe": classe_da_nota(entrada)})
    arquivos_de_chave = []
    with tempfile.TemporaryDirectory() as tmp:
        for tamanho in (0, 1, 1000, 65535, 65536, 65537, 131071, 131072, 131073, 300000):
            caminho = Path(tmp) / f"musica_{tamanho} com espaço.mp3"
            caminho.write_bytes(np.random.default_rng(tamanho).integers(0, 256, tamanho, dtype=np.uint8).tobytes())
            arquivos_de_chave.append({"tamanho": tamanho, "nome": caminho.name, "semente_do_conteudo": tamanho,
                                      "chave_cache": separacao._chave_cache(caminho), "assinatura_analise": A._assinatura_analise(caminho, None, caminho)})
    ctx.json("planejamento/helpers.json", {
        "extrair_json_texto": [{"texto": t, "resultado": AG._extrair_json_texto(t)} for t in extrair],
        "montar_pedido": [{"pedido": p, "prompt_extra": e, "resultado": web.montar_pedido(p, e)} for p, e in pedidos],
        "classe_da_nota": resultados_nota, "camelot": camelot, "filtrar_secoes": {"plano": plano_dict, "casos": filtros},
        "chave_cache_e_assinatura": {"conteudo": "numpy.random.default_rng(tamanho).integers(0, 256, tamanho, dtype=uint8).tobytes()", "arquivos": arquivos_de_chave},
    }, origem="remixer.planejamento.antigravity._extrair_json_texto, web.montar_pedido, dominio.classe_da_nota/camelot/filtrar_secoes, separacao._chave_cache",
        tolerancia="bytes", indentar=True)


# --------------------------------------------------------------------------------------------------
# Corpus de validação
# --------------------------------------------------------------------------------------------------

VALORES_RUINS: list[Any] = [None, True, False, 0, -1, 1, 3, 4, 7, 8, 16, 160, 161, 1e9, 0.5, 1.5, 2.0, 124, 124.0, 1000, "", " ", "x", "texto", "house",
                            "funk", "x...x...x...x...", "x...x...x...x....", "x" * 32, "x" * 31, "X...............", "Dó#", "Réb", "maior", "menor",
                            "normal", "loop", "stutter", "nenhum", "S1", "S2", "S3", "S9", "riser", "reverb_no_vocal", "808", "slap", "supersaw", "piano",
                            [], [1], [1, 2, 3], [0], [8, 15], [1.5], ["x"], ["riser", "riser"], ["riser", "inexistente"], {}, {"a": 1}, float("nan"),
                            float("inf"), -float("inf"), 0.19, 0.2, 1.5, 1.51, -0.01, 0.41, 2 ** 53, 2 ** 63, -(2 ** 31)]


def _caminhos(plano: dict) -> list[list[Any]]:
    """Todos os caminhos de folhas e de contêineres do plano, na ordem de inserção."""
    saida: list[list[Any]] = []

    def andar(no: Any, caminho: list[Any]) -> None:
        if caminho:
            saida.append(caminho)
        if isinstance(no, dict):
            for k, v in no.items():
                andar(v, [*caminho, k])
        elif isinstance(no, list):
            for i, v in enumerate(no):
                andar(v, [*caminho, i])

    andar(plano, [])
    return saida


def _aplicar(plano: dict, mutacoes: list[dict]) -> dict:
    # Os planos das regras reaproveitam o mesmo dict em várias seções (`sem_baixo`, `chops`...), e `deepcopy` preserva esse compartilhamento:
    # uma mutação mudaria todas as seções de uma vez, e o JSON salvo não guarda isso. Ida e volta pelo JSON desfaz o compartilhamento.
    novo = json.loads(json.dumps(plano))
    for m in mutacoes:
        alvo = novo
        for passo in m["caminho"][:-1]:
            alvo = alvo[passo]
        ultimo = m["caminho"][-1]
        if m["acao"] == "apagar":
            if isinstance(alvo, dict):
                alvo.pop(ultimo, None)
            else:
                del alvo[ultimo]
        else:
            alvo[ultimo] = copy.deepcopy(m["valor"])
    return novo


def _corpus(ctx: base.Contexto, analises: dict[str, Analise], bases: dict[str, dict]) -> None:
    rng = random.Random(SEMENTE_DO_CORPUS)
    nomes_bases = ["regras_house", "regras_funk", "regras_garage", "completo_house", "completo_funk"]
    casos: list[dict] = []

    def registrar(nome_analise: str, base_nome: str, stems_nome: str, mutacoes: list[dict]) -> None:
        analise = analises[nome_analise]
        stems = _stems(stems_nome)
        dados = _aplicar(bases[nome_analise][base_nome], mutacoes)
        try:
            r = validar_plano(dados, analise, stems_disponiveis=stems)
            saida: dict[str, Any] = {"erros": list(r.erros), "avisos": list(r.avisos)}
        except Exception as erro:  # noqa: BLE001 - o Python não é total para todo JSON; o caso fica registrado
            saida = {"excecao": f"{type(erro).__name__}: {erro}"}
        casos.append({"id": len(casos), "analise": nome_analise, "base": base_nome, "stems": stems_nome, "mutacoes": mutacoes, **saida})

    # 1. cada base sem mutação, com cada combinação de stems (os erros de stems aparecem aqui)
    for nome_analise in analises:
        for base_nome in nomes_bases:
            for stems_nome in STEMS_COMBINACOES:
                registrar(nome_analise, base_nome, stems_nome, [])
    # 2. mutações simples e duplas, sorteadas com semente fixa
    while len(casos) < ALVO_DE_CASOS_DE_VALIDACAO:
        nome_analise = rng.choice(list(analises))
        base_nome = rng.choice(nomes_bases)
        plano = bases[nome_analise][base_nome]
        caminhos = _caminhos(plano)
        mutacoes = []
        for _ in range(rng.choice((1, 1, 1, 2))):
            caminho = rng.choice(caminhos)
            if rng.random() < 0.18:
                mutacoes.append({"caminho": caminho, "acao": "apagar"})
            else:
                mutacoes.append({"caminho": caminho, "acao": "trocar", "valor": rng.choice(VALORES_RUINS)})
        stems_nome = rng.choice(["todos", "todos", "voz_e_other", "so_voz", "nenhum_informado"])
        try:
            registrar(nome_analise, base_nome, stems_nome, mutacoes)
        except (KeyError, IndexError, TypeError):  # a 2ª mutação apontava para um caminho que a 1ª apagou ou trocou
            continue
    ctx.json("planejamento/validacao_bases.json", {n: {"analise": a, "planos": b} for n, (a, b) in
                                                    {nome: (nome, bases[nome]) for nome in bases}.items()},
             origem="captura/planejamento.py: planos base do corpus de validação", tolerancia="bytes")
    ctx.jsonl("planejamento/validacao_corpus.jsonl", casos,
              origem="remixer.validacao.validar_plano(plano_base + mutações, analise, stems)", tolerancia="bytes",
              extra={"semente": SEMENTE_DO_CORPUS, "valores_ruins": len(VALORES_RUINS)})
    erros = sum(1 for c in casos if c.get("erros"))
    excecoes = [c["excecao"] for c in casos if "excecao" in c]
    print(f"  corpus: {len(casos)} casos, {erros} com erros, {len(casos) - erros - len(excecoes)} sem erro, {len(excecoes)} com exceção do Python")
    ctx.json("planejamento/validacao_corpus_resumo.json", {"casos": len(casos), "com_erros": erros, "excecoes": excecoes},
             origem="captura/planejamento.py", tolerancia="informativo", indentar=True)


# --------------------------------------------------------------------------------------------------
# Planos externos (exemplos/ e GUI): validação contra cada análise e forma normalizada
# --------------------------------------------------------------------------------------------------

def _planos_externos() -> dict[str, tuple[str, dict]]:
    """`exemplos/*.json` (versionados no repositório) e os `plano.json` dos jobs da GUI (locais): nome -> (arquivo relativo, plano cru)."""
    achados: dict[str, tuple[str, dict]] = {}
    for p in sorted((base.RAIZ / "exemplos").glob("*.json")):
        achados[f"exemplos_{p.stem}"] = (f"exemplos/{p.name}", json.loads(p.read_text(encoding="utf-8")))
    for job in sorted((base.RAIZ / ".stems" / "gui" / "jobs").glob("*/plano.json")) if (base.RAIZ / ".stems" / "gui" / "jobs").is_dir() else []:
        achados[f"gui_{job.parent.name}"] = (f"gui/jobs/{job.parent.name}/plano.json", json.loads(job.read_text(encoding="utf-8")))
    return achados


def _normalizar(plano: dict) -> Any:
    try:
        return Plano.de_dict(plano).para_dict()
    except Exception as erro:  # noqa: BLE001 - o plano pode não ser decodificável; fica registrado
        return {"excecao": f"{type(erro).__name__}: {erro}"}


def _validar_externos(ctx: base.Contexto, planos: dict[str, tuple[str, dict]], analises: dict[str, tuple[Analise, dict[str, set | None]]], *,
                      pasta: str, versionado: bool, musica: str | None) -> None:
    """`validar_plano` de cada plano externo contra cada análise e cada combinação de stems, e `Plano.de_dict(...).para_dict()` de cada plano."""
    saida: dict[str, Any] = {}
    for nome, (arquivo, plano) in planos.items():
        validacoes: dict[str, Any] = {}
        for nome_analise, (analise, combinacoes) in analises.items():
            for comb, stems in combinacoes.items():
                r = validar_plano(plano, analise, stems_disponiveis=stems)
                validacoes[f"{nome_analise}|{comb}"] = {"stems": None if stems is None else sorted(stems), "erros": list(r.erros), "avisos": list(r.avisos)}
        saida[nome] = {"arquivo": arquivo, "normalizado": _normalizar(plano), "validacoes": validacoes}
    ctx.json(f"{pasta}/planos_externos.json", saida, versionado=versionado, musica=musica, indentar=True, tolerancia="bytes",
             origem="validar_plano e Plano.de_dict(...).para_dict() dos planos de exemplos/ e dos jobs da GUI, contra cada análise")


# --------------------------------------------------------------------------------------------------
# Crítica com métricas controladas
# --------------------------------------------------------------------------------------------------

CASOS_DE_CRITICA = 150
SEMENTE_DA_CRITICA = 20261129
SR_DA_CRITICA = 8000  # só a grade de tempo usa o sr; as medições são substituídas


def _critica_casos(ctx: base.Contexto, analises: dict[str, Analise], bases: dict[str, dict]) -> None:
    """`analisar_render` com `_medir_lufs` e `_fracao_vocal_exposto` substituídos por valores sorteados: a lógica de julgamento do Python
    (limiares, choque harmônico, dinâmica, texto) roda de verdade sobre métricas que o Swift recebe cruas, e o relatório sai como o Python o escreve."""
    from remixer import critica as C
    from remixer.render import ResultadoRender, _Grade

    rng = random.Random(SEMENTE_DA_CRITICA)
    nomes_de_secao = ["intro", "build", "drop", "drop 2", "break", "respiro", "ponte", "outro", "verso", "Drop final"]
    casos: list[dict] = []
    original_lufs, original_exposto = C._medir_lufs, C._fracao_vocal_exposto
    try:
        while len(casos) < CASOS_DE_CRITICA:
            nome_analise = rng.choice(list(analises))
            analise = analises[nome_analise]
            base_nome = rng.choice(["regras_house", "regras_funk", "regras_garage", "completo_house", "completo_funk"])
            plano_dict = json.loads(json.dumps(bases[nome_analise][base_nome]))
            ids = [x.id for x in analise.secoes]
            for sec in plano_dict["secoes"]:
                sec["nome"] = rng.choice(nomes_de_secao)
                if rng.random() < 0.2:
                    sec["vocal"] = rng.choice(["normal", "loop", "stutter", "nenhum"])
                if rng.random() < 0.25:
                    sec["fx"] = rng.sample(["reverb_no_vocal", "riser", "impacto"], rng.randint(0, 3))
                if rng.random() < 0.5:
                    sec["chops"] = {"padrao": "x...x...x...x...", "graus": [rng.randint(1, 14) for _ in range(rng.randint(1, 8))],
                                    "fonte": rng.choice([*ids, ""]), "volume": 1.0}
                if rng.random() < 0.3:
                    sec["sintes"] = [{"instrumento": "pluck", "papel": "melodia", "padrao": "x...x...x...x...",
                                      "graus": [rng.randint(1, 14) for _ in range(rng.randint(1, 6))], "oitava": 0, "voicing": "triade",
                                      "seguir_original": False, "volume": 1.0}]
            if rng.random() < 0.4:
                plano_dict["tom"] = {"tonica": rng.choice(NOMES_NOTAS), "modo": rng.choice(["maior", "menor"])}
            plano = Plano.de_dict(plano_dict)
            grade = _Grade(plano.bpm, SR_DA_CRITICA, plano.swing)
            n = grade.amostra(plano.total_compassos) + 500
            audio = np.zeros((2, n), np.float32)
            audio[0, 10] = rng.uniform(0.001, 1.3)
            buses = {"vocal": np.zeros((2, n), np.float32), "baixo": np.zeros((2, n), np.float32)}
            alvo = rng.choice([-10.0, -14.0, -9.5, -11.3])

            def sorteio_lufs(base_lufs: float | None = None) -> float | None:
                if rng.random() < 0.08:
                    return None
                return rng.uniform(-40, -3) if base_lufs is None else base_lufs + rng.uniform(-9, 9)

            fila_lufs: list[float | None] = [sorteio_lufs() if rng.random() < 0.7 else alvo + rng.uniform(-4, 4)]
            fila_exposto: list[float] = []
            for sec in plano.secoes:
                mix = sorteio_lufs()
                base_s = sorteio_lufs()
                fila_lufs.append(mix)
                if sec.vocal != "nenhum":
                    fila_lufs.append(sorteio_lufs(base_s if base_s is not None else -15.0))
                    fila_exposto.append(rng.uniform(0, 0.7) if rng.random() < 0.5 else 0.0)
                fila_lufs.append(base_s)
            C._medir_lufs = lambda medidor, audio_, sr: fila_lufs.pop(0)
            C._fracao_vocal_exposto = lambda vocal, base_, sr: fila_exposto.pop(0)
            resultado = ResultadoRender(audio=audio, marcos=[], buses=buses, fim_musical=n - 400, lufs_alvo=alvo)
            r = C.analisar_render(resultado, plano, analise, sr=SR_DA_CRITICA)
            assert not fila_lufs and not fila_exposto, "a ordem das chamadas mudou"
            casos.append({
                "analise": nome_analise, "plano": plano_dict, "lufs_alvo": alvo,
                "metricas": {
                    "lufs_integrado": r.lufs_integrado, "pico_dbfs": r.pico_dbfs,
                    "secoes": [{"nome": m.nome, "compassos": m.compassos, "inicio_s": m.inicio_s, "fim_s": m.fim_s, "lufs_mix": m.lufs_mix,
                                "lufs_vocal": m.lufs_vocal, "lufs_base": m.lufs_base, "vocal_exposto_frac": m.vocal_exposto_frac}
                               for m in r.secoes],
                },
                "critica": r.para_dict(), "resumo_texto": r.resumo_texto(),
            })
    finally:
        C._medir_lufs, C._fracao_vocal_exposto = original_lufs, original_exposto
    com_problemas = sum(1 for c in casos if c["critica"]["problemas"])
    print(f"  crítica: {len(casos)} casos, {com_problemas} com problemas")
    ctx.json("planejamento/critica_casos.json", casos, origem="remixer.critica.analisar_render com as medições de LUFS e de vocal exposto substituídas por valores sorteados",
             tolerancia="bytes", extra={"semente": SEMENTE_DA_CRITICA, "sr": SR_DA_CRITICA})


def rodar(ctx: base.Contexto) -> None:
    pasta = ctx.musica_sintetica()
    arquivo = ctx.versionado / "analise/sintetica-completa/analise.json"
    sintetica = Analise.de_dict(json.loads(arquivo.read_text(encoding="utf-8"))) if arquivo.is_file() else A.analisar(
        pasta / "musica_teste.wav", pasta / "stems" / "vocals.wav", pasta / "stems" / "bass.wav", pasta / "stems" / "other.wav")
    analises = {"sintetica": sintetica, "demo": analise_demo()}
    ctx.json("planejamento/analise_demo.json", analises["demo"].para_dict(), origem="tests/test_antigravity.py::analise_demo", tolerancia="exato")
    bases = {n: planos.planos_de_teste(a) for n, a in analises.items()}
    _regras(ctx, analises, pasta="planejamento", versionado=True, musica=None, combinacoes=("todos", "voz_e_other"))
    _schema_e_resumo(ctx, analises, pasta="planejamento", versionado=True, musica=None)
    _prompts(ctx, sintetica, "sintetica")
    _helpers(ctx, sintetica, bases["sintetica"]["completo_house"])
    _corpus(ctx, analises, {"sintetica": bases["sintetica"], "demo": bases["demo"]})
    externos = _planos_externos()
    so_exemplos = {n: v for n, v in externos.items() if n.startswith("exemplos_")}
    _critica_casos(ctx, analises, bases)
    _validar_externos(ctx, so_exemplos, {n: (a, {c: _stems(c) for c in STEMS_COMBINACOES}) for n, a in analises.items()},
                      pasta="planejamento", versionado=True, musica=None)
    # Músicas reais (local): as mesmas regras, schema e resumo sobre a análise real.
    for musica in ctx.musicas_reais():
        arq = ctx.local / musica.chave / "analise" / "analise.json"
        if not arq.is_file():
            continue
        real = {musica.chave: Analise.de_dict(json.loads(arq.read_text(encoding="utf-8")))}
        _regras(ctx, real, pasta="planejamento", versionado=False, musica=musica.chave, combinacoes=("todos", "voz_e_other"))
        _schema_e_resumo(ctx, real, pasta="planejamento", versionado=False, musica=musica.chave)
        stems_reais = None if musica.pasta_stems is None else set(separacao.Stems(musica.pasta_stems).disponiveis())
        combinacoes_reais = {"nenhum_informado": None, **({"stems_reais": stems_reais} if stems_reais is not None else {})}
        _validar_externos(ctx, externos, {musica.chave: (real[musica.chave], combinacoes_reais)}, pasta="planejamento", versionado=False,
                          musica=musica.chave)
        chave_real = separacao._chave_cache(musica.mp3)
        ctx.json("planejamento/chave_cache.json", {"mp3": musica.mp3.name, "chave_cache": chave_real,
                                                   "pasta_htdemucs_existente": musica.pasta_stems.name if musica.pasta_stems else None,
                                                   "bate_com_a_pasta": bool(musica.pasta_stems) and musica.pasta_stems.name == chave_real},
                 versionado=False, musica=musica.chave, origem="separacao._chave_cache(mp3)", tolerancia="exato", indentar=True)
