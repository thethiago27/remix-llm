"""Planejador autônomo exclusivo para modelos Gemini modernos via Google Antigravity (AGY) SDK.

Usa `google.antigravity.Agent` + `LocalAgentConfig` (com `GEMINI_API_KEY`, `GOOGLE_API_KEY`, `.env`
ou Vertex AI) equipado exclusivamente com ferramentas Python de produção musical
(`obter_schema_plano` e `registrar_plano`), permitindo planejamento, validação e revisão autônoma.
"""
from __future__ import annotations

import asyncio
import concurrent.futures
import json
import os
import re
from pathlib import Path
from typing import Any, Callable

from ..dominio import Analise
from ..validacao import validar_plano
from .llm import PROMPT_SISTEMA, PlanoInvalido
from .schema import schema_para_analise

# Catálogo curado de modelos Gemini modernos (famílias Gemini 4 e Gemini 3 Flash)
MODELOS_GEMINI: tuple[dict[str, str], ...] = (
    {
        "id": "gemini-4-carbon",
        "nome": "Gemini 4 Carbon",
        "descricao": "Fronteira — raciocínio máximo para arranjos complexos",
    },
    {
        "id": "gemini-4-neon",
        "nome": "Gemini 4 Neon",
        "descricao": "Raciocínio analítico profundo para produção",
    },
    {
        "id": "gemini-4-hydrogen",
        "nome": "Gemini 4 Hydrogen",
        "descricao": "Padrão agêntico oficial do Antigravity SDK",
    },
    {
        "id": "gemini-4-argon",
        "nome": "Gemini 4 Argon",
        "descricao": "Rápido e enxuto da família Gemini 4",
    },
    {
        "id": "gemini-3.8-flash",
        "nome": "Gemini 3.8 Flash",
        "descricao": "Alta velocidade e ótimo custo-benefício",
    },
    {
        "id": "gemini-3.7-flash",
        "nome": "Gemini 3.7 Flash",
        "descricao": "Rápido e equilibrado para iterações ágeis",
    },
    {
        "id": "gemini-3.5-flash-lite",
        "nome": "Gemini 3.5 Flash Lite",
        "descricao": "Ultraleve e econômico",
    },
)
IDS_MODELOS_GEMINI: tuple[str, ...] = tuple(m["id"] for m in MODELOS_GEMINI)
NIVEIS_THINKING: tuple[str, ...] = ("minimal", "low", "medium", "high", "xhigh")

try:
    from google.antigravity.models import DEFAULT_MODEL as MODELO_PADRAO_SDK
except Exception:  # pragma: no cover
    MODELO_PADRAO_SDK = "gemini-4-hydrogen"

_INSTRUCOES_AGENTE = (
    PROMPT_SISTEMA
    + "\n\nFluxo obrigatório de ferramentas:\n"
    "1. Monte o plano de arranjo completo em JSON válido.\n"
    "2. Chame a ferramenta `registrar_plano(plano_json=...)` passando o JSON como string.\n"
    "3. Se `registrar_plano` devolver erros de validação, corrija todos os pontos e chame `registrar_plano` novamente até receber 'OK'.\n"
    "4. Se precisar conferir algum campo ou limite exato do formato, chame `obter_schema_plano()`."
)


class ErroAntigravity(RuntimeError):
    """Erro de configuração, autenticação ou execução no Google Antigravity SDK."""


def carregar_dotenv(caminho: Path | None = None) -> None:
    """Carrega variáveis de um arquivo .env local sem sobrescrever variáveis já definidas no ambiente."""
    arquivo = caminho or (Path.cwd() / ".env")
    if not arquivo.is_file():
        return
    try:
        linhas = arquivo.read_text(encoding="utf-8").splitlines()
    except OSError:
        return
    for linha in linhas:
        limpa = linha.strip()
        if not limpa or limpa.startswith("#") or "=" not in limpa:
            continue
        if limpa.startswith("export "):
            limpa = limpa[7:].strip()
        chave, valor = limpa.split("=", 1)
        chave = chave.strip()
        valor = valor.strip().strip('"').strip("'")
        if chave and chave not in os.environ:
            os.environ[chave] = valor


def tem_chave_gemini() -> bool:
    """Indica se GEMINI_API_KEY ou GOOGLE_API_KEY está disponível no ambiente ou no .env."""
    carregar_dotenv()
    return bool(os.environ.get("GEMINI_API_KEY") or os.environ.get("GOOGLE_API_KEY"))


def validar_modelo_gemini(modelo: str | None) -> str | None:
    """Valida que um modelo informado explicitamente pertence à família Gemini."""
    limpo = (modelo or "").strip()
    if not limpo:
        return None
    if not limpo.startswith("gemini-"):
        opcoes = ", ".join(IDS_MODELOS_GEMINI)
        raise ValueError(f"Modelo '{limpo}' não é Gemini. Use um modelo Gemini moderno: {opcoes}.")
    return limpo


class PlanejadorAntigravity:
    """Produtor autônomo com modelos Gemini modernos via Google Antigravity SDK."""

    def __init__(
        self,
        modelo: str | None = None,
        thinking_level: str | None = None,
        api_key: str | None = None,
        vertex: bool = False,
        project: str | None = None,
        location: str | None = None,
        max_model_calls: int = 8,
        max_tool_calls: int = 12,
        agente_factory: Callable[[Any], Any] | None = None,
    ):
        self._modelo = validar_modelo_gemini(modelo)
        nivel = (thinking_level or "").strip().lower() or None
        if nivel is not None and nivel not in NIVEIS_THINKING:
            raise ValueError(f"thinking_level '{nivel}' inválido; use um de {', '.join(NIVEIS_THINKING)}.")
        self._thinking_level = nivel
        self._api_key = (api_key or "").strip() or None
        self._vertex = vertex
        self._project = project
        self._location = location
        self._max_model_calls = max_model_calls
        self._max_tool_calls = max_tool_calls
        self._agente_factory = agente_factory

    @property
    def rotulo_modelo(self) -> str:
        base = self._modelo or f"padrão SDK ({MODELO_PADRAO_SDK})"
        return f"{base} [thinking={self._thinking_level}]" if self._thinking_level else base

    def planejar(
        self,
        analise: Analise,
        pedido: str = "",
        stems_disponiveis: set[str] | frozenset[str] | None = None,
    ) -> dict:
        resumo = json.dumps(analise.resumo_para_llm(stems_disponiveis=stems_disponiveis), ensure_ascii=False, indent=2)
        prompt = (
            f"Pedido do usuário: {pedido or 'remix house, 124 BPM, drop forte no refrão'}\n\n"
            f"Análise da música original:\n```json\n{resumo}\n```\n\n"
            "Chame `registrar_plano` com o JSON completo do arranjo."
        )
        return _executar_async(self._executar_sessao(analise, prompt, stems_disponiveis))

    def revisar(
        self,
        analise: Analise,
        pedido: str,
        plano_atual: dict,
        relatorio_critica: dict,
        stems_disponiveis: set[str] | frozenset[str] | None = None,
    ) -> dict:
        """Revisa um plano já renderizado usando o relatório objetivo de crítica."""
        resumo = json.dumps(analise.resumo_para_llm(stems_disponiveis=stems_disponiveis), ensure_ascii=False, indent=2)
        plano_json = json.dumps(plano_atual, ensure_ascii=False, indent=2)
        critica_json = json.dumps(relatorio_critica, ensure_ascii=False, indent=2)
        prompt = (
            f"Pedido original: {pedido}\n\n"
            f"Análise da música original:\n```json\n{resumo}\n```\n\n"
            f"Plano atual já renderizado:\n```json\n{plano_json}\n```\n\n"
            f"Relatório pós-render (loop de crítica):\n```json\n{critica_json}\n```\n\n"
            "Corrija os problemas apontados nas medições mantendo a identidade do arranjo e "
            "chame `registrar_plano` com o plano revisado."
        )
        return _executar_async(self._executar_sessao(analise, prompt, stems_disponiveis))

    async def _executar_sessao(
        self,
        analise: Analise,
        prompt: str,
        stems_disponiveis: set[str] | frozenset[str] | None,
    ) -> dict:
        carregar_dotenv()
        try:
            from google.antigravity import (
                Agent,
                CapabilitiesConfig,
                GeminiAPIEndpoint,
                LocalAgentConfig,
                ModelTarget,
                VertexEndpoint,
                types,
            )
            from google.antigravity.hooks import policy
        except ImportError as erro:
            raise ErroAntigravity(
                "Pacote 'google-antigravity' não está instalado. Instale com: pip install google-antigravity"
            ) from erro

        chave = self._api_key or os.environ.get("GEMINI_API_KEY") or os.environ.get("GOOGLE_API_KEY")
        if not self._vertex and not chave and self._agente_factory is None:
            raise ErroAntigravity(
                "Chave Gemini não encontrada. Defina GEMINI_API_KEY (ou GOOGLE_API_KEY) no ambiente ou em um "
                "arquivo .env — crie uma chave em https://aistudio.google.com/app/api-keys"
            )

        schema = schema_para_analise(analise, stems_disponiveis=stems_disponiveis)
        estado: dict[str, Any] = {"plano": None, "erros": []}

        def obter_schema_plano() -> str:
            """Retorna o JSON Schema exato aceito para o plano desta música (limites de BPM, seções e stems)."""
            return json.dumps(schema, ensure_ascii=False, indent=2)

        def registrar_plano(plano_json: str) -> str:
            """Valida e registra o plano de arranjo do remix em formato JSON.

            Args:
                plano_json: String JSON representando o objeto completo do plano de remix.
            """
            try:
                dados = json.loads(plano_json) if isinstance(plano_json, str) else plano_json
            except json.JSONDecodeError as err:
                estado["erros"] = [f"JSON inválido: {err.msg} (linha {err.lineno}, coluna {err.colno})."]
                return "ERRO: JSON malformado — " + estado["erros"][0]

            resultado = validar_plano(dados, analise, stems_disponiveis=stems_disponiveis)
            if not resultado.ok:
                estado["erros"] = resultado.erros
                return "ERROS DE VALIDAÇÃO (corrija todos e chame registrar_plano novamente):\n- " + "\n- ".join(
                    resultado.erros
                )

            estado["plano"] = dados
            estado["erros"] = []
            avisos_txt = (
                "\nAvisos (opcionais):\n- " + "\n- ".join(resultado.avisos) if resultado.avisos else ""
            )
            return f"OK: plano válido registrado com sucesso.{avisos_txt}"

        disabled = [t for t in types.BuiltinTools if t != types.BuiltinTools.FINISH]
        kwargs_cfg: dict[str, Any] = {
            "system_instructions": types.TemplatedSystemInstructions(identity=_INSTRUCOES_AGENTE),
            "capabilities": CapabilitiesConfig(enable_subagents=False, disabled_tools=disabled),
            "tools": [obter_schema_plano, registrar_plano],
            "policies": [
                policy.deny_all(),
                policy.allow("obter_schema_plano"),
                policy.allow("registrar_plano"),
                policy.allow("finish"),
            ],
            "budget_config": types.BudgetConfig(
                max_model_calls=self._max_model_calls,
                max_tool_calls=self._max_tool_calls,
            ),
        }

        if self._thinking_level is not None:
            opcoes = types.GeminiModelOptions(thinking_level=types.ThinkingLevel(self._thinking_level))
            if self._vertex:
                ep = VertexEndpoint(
                    api_key=chave, project=self._project, location=self._location, options=opcoes
                )
            else:
                ep = GeminiAPIEndpoint(api_key=chave, options=opcoes)
            kwargs_cfg["model"] = ModelTarget(name=self._modelo, endpoint=ep)
        else:
            if self._modelo:
                kwargs_cfg["model"] = self._modelo
            if chave:
                kwargs_cfg["api_key"] = chave
            if self._vertex:
                kwargs_cfg["vertex"] = True
                if self._project:
                    kwargs_cfg["project"] = self._project
                if self._location:
                    kwargs_cfg["location"] = self._location

        config = LocalAgentConfig(**kwargs_cfg)
        fabrica = self._agente_factory or Agent

        try:
            async with fabrica(config=config) as agent:
                response = await agent.chat(prompt)
                texto_final = await response.text()
        except Exception as erro:
            if isinstance(erro, (PlanoInvalido, ErroAntigravity)):
                raise
            raise ErroAntigravity(f"Erro no Google Antigravity SDK ({type(erro).__name__}): {erro}") from erro

        if estado["plano"] is not None:
            return estado["plano"]

        fallback = _extrair_json_texto(texto_final)
        if fallback is not None:
            res = validar_plano(fallback, analise, stems_disponiveis=stems_disponiveis)
            if res.ok:
                return fallback
            estado["erros"] = res.erros

        raise PlanoInvalido(
            estado["erros"]
            or ["O agente Gemini (Antigravity SDK) encerrou sem registrar um plano válido via registrar_plano."]
        )


def _extrair_json_texto(texto: str) -> dict | None:
    if not texto:
        return None
    blocos = re.findall(r"```(?:json)?\s*(\{.*?\})\s*```", texto, flags=re.DOTALL)
    for cand in (*blocos, texto.strip()):
        try:
            obj = json.loads(cand)
            if isinstance(obj, dict):
                return obj
        except json.JSONDecodeError:
            continue
    return None


def _executar_async(coro: Any) -> Any:
    try:
        asyncio.get_running_loop()
    except RuntimeError:
        return asyncio.run(coro)
    with concurrent.futures.ThreadPoolExecutor(max_workers=1) as pool:
        return pool.submit(asyncio.run, coro).result()
