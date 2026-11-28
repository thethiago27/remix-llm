"""Testes do planejador autônomo com Google Antigravity SDK (remixer/planejamento/antigravity.py)."""
from __future__ import annotations

import json
import os

import numpy as np
import pytest

from remixer.dominio import Analise, Secao, Tonalidade
from remixer.planejamento import (
    ErroAntigravity,
    PlanejadorAntigravity,
    PlanejadorPorRegras,
    PlanoInvalido,
    carregar_dotenv,
)


@pytest.fixture
def analise_demo() -> Analise:
    secoes = (
        Secao("S1", "A", 0, 8, energia=0.1, vocal=0.0),
        Secao("S2", "B", 8, 16, energia=0.6, vocal=1.0),
        Secao("S3", "C", 24, 8, energia=1.0, vocal=1.0),
    )
    return Analise(
        bpm=120.0,
        tonalidade=Tonalidade(9, "menor"),
        inicios_compasso=np.arange(33) * 2.0,
        secoes=secoes,
        duracao=64.0,
        notas_baixo=tuple([9, 5, 0, 7] * 8),
        acordes=tuple([(9, "menor"), (5, "maior"), (0, "maior"), (7, "maior")] * 8),
    )


def test_antigravity_usa_ferramentas_corrige_erros_e_isola_politicas(analise_demo):
    from google.antigravity import types

    bom = PlanejadorPorRegras(estilo="brazilian_bass").planejar(analise_demo, stems_disponiveis={"vocals", "other"})
    ruim = json.loads(json.dumps(bom))
    ruim["secoes"][0]["compassos"] = 5
    ruim["secoes"][2]["bateria_original"] = True  # inválido sem drums

    configs_recebidas = []
    retornos_tools = []

    class RespostaFalsa:
        def __init__(self, texto: str):
            self._texto = texto

        async def text(self) -> str:
            return self._texto

    class AgenteFalso:
        def __init__(self, config):
            configs_recebidas.append(config)
            self._tools = {fn.__name__: fn for fn in config.tools}

        async def __aenter__(self):
            return self

        async def __aexit__(self, *args):
            return False

        async def chat(self, prompt: str):
            # 1. Consulta o schema dinâmico da música
            schema_txt = self._tools["obter_schema_plano"]()
            schema = json.loads(schema_txt)
            assert schema["properties"]["bpm"]["minimum"] == round(120.0 * 0.8, 1)
            assert schema["properties"]["secoes"]["items"]["properties"]["bateria_original"]["enum"] == [False]

            # 2. Tenta registrar plano com erros -> recebe diagnóstico detalhado
            r1 = self._tools["registrar_plano"](json.dumps(ruim))
            retornos_tools.append(r1)
            assert "ERROS DE VALIDAÇÃO" in r1
            assert "múltiplo de 4" in r1 and "drums.wav" in r1

            # 3. Corrige e registra plano válido -> OK
            r2 = self._tools["registrar_plano"](json.dumps(bom))
            retornos_tools.append(r2)
            assert r2.startswith("OK:")
            return RespostaFalsa("Plano concluído com sucesso.")

    planejador = PlanejadorAntigravity(api_key="chave-teste", agente_factory=AgenteFalso)
    saida = planejador.planejar(analise_demo, "brazilian bass", stems_disponiveis={"vocals", "other"})
    assert saida == bom

    cfg = configs_recebidas[0]
    # Modelo não é fixado quando o usuário não pede explicitamente (usa o padrão do SDK)
    assert cfg.model is None
    assert cfg.api_key == "chave-teste"
    assert cfg.capabilities.enable_subagents is False
    assert types.BuiltinTools.RUN_COMMAND in cfg.capabilities.disabled_tools
    assert types.BuiltinTools.CREATE_FILE in cfg.capabilities.disabled_tools
    assert cfg.budget_config.max_model_calls == 8


def test_antigravity_revisar_e_fallback_json_em_texto(analise_demo):
    from google.antigravity import ModelTarget, types

    plano_rev = PlanejadorPorRegras(estilo="piano_house").planejar(analise_demo)
    prompts_vistos = []
    configs = []

    class RespostaFalsa:
        async def text(self) -> str:
            return f"Aqui está o plano revisado:\n```json\n{json.dumps(plano_rev)}\n```"

    class AgenteFallback:
        def __init__(self, config):
            configs.append(config)

        async def __aenter__(self):
            return self

        async def __aexit__(self, *args):
            return False

        async def chat(self, prompt: str):
            prompts_vistos.append(prompt)
            return RespostaFalsa()

    planejador = PlanejadorAntigravity(
        modelo="gemini-4-carbon", thinking_level="xhigh", api_key="k", agente_factory=AgenteFallback
    )
    critica = {"lufs_integrado": -11.5, "problemas": ["Seção 2 (break): vocal exposto."]}
    res = planejador.revisar(analise_demo, "piano house", plano_rev, critica)
    assert res == plano_rev
    assert isinstance(configs[0].model, ModelTarget)
    assert configs[0].model.name == "gemini-4-carbon"
    assert configs[0].model.endpoint.options.thinking_level == types.ThinkingLevel.EXTRA_HIGH
    assert "loop de crítica" in prompts_vistos[0] and "vocal exposto" in prompts_vistos[0]


def test_antigravity_falha_limpa_sem_plano_e_sem_chave(analise_demo, monkeypatch, tmp_path):
    monkeypatch.chdir(tmp_path)
    for var in ("GEMINI_API_KEY", "GOOGLE_API_KEY"):
        monkeypatch.delenv(var, raising=False)

    with pytest.raises(ErroAntigravity, match="aistudio.google.com"):
        PlanejadorAntigravity().planejar(analise_demo, "house")

    with pytest.raises(ValueError, match="thinking_level"):
        PlanejadorAntigravity(modelo="gemini-4-neon", thinking_level="turbo")

    class AgenteMudo:
        def __init__(self, config):
            pass

        async def __aenter__(self):
            return self

        async def __aexit__(self, *args):
            return False

        async def chat(self, prompt: str):
            class _R:
                async def text(self):
                    return "não consegui gerar"

            return _R()

    with pytest.raises(PlanoInvalido):
        PlanejadorAntigravity(api_key="k", agente_factory=AgenteMudo).planejar(analise_demo, "house")


def test_carregar_dotenv_e_rotulo_modelos_modernos(monkeypatch, tmp_path):
    env_file = tmp_path / ".env"
    env_file.write_text('# comentario\nexport GEMINI_API_KEY="chave-do-env"\nJA_EXISTE="nao_usar"\n')
    monkeypatch.delenv("GEMINI_API_KEY", raising=False)
    monkeypatch.setenv("JA_EXISTE", "original")

    carregar_dotenv(env_file)
    assert os.environ["GEMINI_API_KEY"] == "chave-do-env"
    assert os.environ["JA_EXISTE"] == "original"

    p_neon = PlanejadorAntigravity(modelo="gemini-4-neon", thinking_level="high")
    assert p_neon.rotulo_modelo == "gemini-4-neon [thinking=high]"
    p_padrao = PlanejadorAntigravity()
    assert "padrão SDK" in p_padrao.rotulo_modelo
