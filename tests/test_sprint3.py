"""Testes da Sprint 3: schema dinâmico, presets de regras, exportação de stems e loop de crítica."""
from __future__ import annotations

import json

import numpy as np
import pytest
import soundfile as sf

from remixer import cli
from remixer.critica import analisar_render
from remixer.dominio import Analise, Baixo, Plano, Secao, SecaoDoPlano, Sinte, Tonalidade
from remixer.planejamento import ESTILOS, PlanejadorLLM, PlanejadorPorRegras
from remixer.planejamento.schema import SCHEMA_PLANO, schema_para_analise
from remixer.render import Renderizador
from remixer.sintese import SR
from remixer.validacao import validar_plano


@pytest.fixture
def analise_completa() -> Analise:
    secoes = (
        Secao("S1", "A", 0, 8, energia=0.0, vocal=0.0),
        Secao("S2", "B", 8, 16, energia=0.6, vocal=1.0),
        Secao("S3", "C", 24, 8, energia=1.0, vocal=1.0),
        Secao("S4", "B", 32, 8, energia=0.6, vocal=1.0),
        Secao("S5", "C", 40, 8, energia=1.0, vocal=1.0),
    )
    acordes = tuple([(9, "menor"), (5, "maior"), (0, "maior"), (7, "maior")] * 12)
    notas_baixo = tuple([9, 5, 0, 7] * 12)
    return Analise(
        bpm=120.0,
        tonalidade=Tonalidade(tonica=9, modo="menor"),
        inicios_compasso=np.arange(49) * 2.0,
        secoes=secoes,
        duracao=96.0,
        notas_baixo=notas_baixo,
        acordes=acordes,
    )


def test_schema_dinamico_restringe_bpm_fontes_e_stems(analise_completa):
    schema = schema_para_analise(analise_completa, stems_disponiveis={"vocals"})
    assert schema["properties"]["bpm"]["minimum"] == round(120.0 * 0.8, 1)
    assert schema["properties"]["bpm"]["maximum"] == round(120.0 * 1.25, 1)
    props_sec = schema["properties"]["secoes"]["items"]["properties"]
    assert props_sec["fonte"]["enum"] == ["", "S1", "S2", "S3", "S4", "S5"]
    assert props_sec["bateria_original"]["enum"] == [False]
    assert props_sec["harmonia_original"]["enum"] == [False]
    # SCHEMA_PLANO global não foi mutado
    assert "minimum" not in SCHEMA_PLANO["properties"]["bpm"]


@pytest.mark.parametrize("estilo", ESTILOS)
def test_todos_presets_regras_sao_validos_no_schema_e_validacao(analise_completa, estilo):
    jsonschema = pytest.importorskip("jsonschema")
    stems = {"vocals", "drums", "bass", "other"}
    dados = PlanejadorPorRegras(bpm_alvo=124.0, estilo=estilo).planejar(analise_completa, stems_disponiveis=stems)
    jsonschema.validate(dados, schema_para_analise(analise_completa, stems_disponiveis=stems))
    res = validar_plano(dados, analise_completa, stems_disponiveis=stems)
    assert res.ok, res.erros
    plano = Plano.de_dict(dados)
    assert Plano.de_dict(plano.para_dict()) == plano


def test_preset_regras_sem_harmonia_nao_ativa_harmonia_original(analise_completa):
    for estilo in ESTILOS:
        dados = PlanejadorPorRegras(estilo=estilo).planejar(analise_completa, stems_disponiveis={"vocals"})
        assert validar_plano(dados, analise_completa, stems_disponiveis={"vocals"}).ok


def test_renderizar_com_buses_exporta_stems_e_casa_com_renderizar(analise_completa):
    t = np.arange(int(analise_completa.duracao * SR)) / SR
    vocal = np.stack([0.3 * np.sin(2 * np.pi * 440 * t)] * 2).astype(np.float32)
    r = Renderizador(analise_completa, {"vocal": vocal})
    plano = Plano.de_dict(PlanejadorPorRegras(estilo="big_room").planejar(analise_completa))
    res = r.renderizar_com_buses(plano)
    audio, marcos = r.renderizar(plano)
    assert np.array_equal(res.audio, audio)
    assert res.marcos == marcos
    assert {"vocal", "bateria", "baixo", "sintes", "fx"}.issubset(res.buses.keys())
    for bus in res.buses.values():
        assert bus.shape == res.audio.shape
        assert np.all(np.isfinite(bus))


def test_critica_detecta_vocal_exposto_e_choque_harmonico(analise_completa):
    t = np.arange(int(analise_completa.duracao * SR)) / SR
    vocal = np.stack([0.4 * np.sin(2 * np.pi * 440 * t)] * 2).astype(np.float32)

    # Seção 1: vocal totalmente exposto sem base nem reverb_no_vocal
    # Seção 2: melodia com grau 4 (Ré) e 6 (Fá) chocando meio tom acima em acordes de Mi maior (Mi-Sol#-Si)
    analise_choque = Analise(
        bpm=120.0,
        tonalidade=Tonalidade(0, "maior"),  # Dó maior: grau 4=Fá (b9 de Mi), grau 1=Dó (b9 de Si)
        inicios_compasso=analise_completa.inicios_compasso,
        secoes=analise_completa.secoes,
        duracao=analise_completa.duracao,
        notas_baixo=tuple([4] * 48),
        acordes=tuple([(4, "maior")] * 48),  # Mi maior: {4, 8, 11}; Dó(0) e Fá(5) estão 1 semitom acima de Si(11) e Mi(4)!
    )
    plano = Plano(
        bpm=120.0,
        transpor_semitons=0,
        secoes=(
            SecaoDoPlano("solo", 4, "S3", "normal", 2, False, "", "", "", Baixo("", (1,)), ()),
            SecaoDoPlano(
                "drop", 4, "S3", "nenhum", 2, False, "x...x...x...x...", "....x.......x...", "..x...x...x...x.",
                Baixo("x...x...x...x...", (1,)), (),
                sintes=(Sinte("pluck", "melodia", "x.x.x.x.x.x.x.x.", graus=(1, 4, 1, 4)),),
            ),
        ),
    )
    res = Renderizador(analise_choque, {"vocal": vocal}).renderizar_com_buses(plano)
    relatorio = analisar_render(res, plano, analise_choque, SR)
    texto = relatorio.resumo_texto()
    assert "Relatório pós-render:" in texto
    assert not relatorio.ok
    assert any("exposto" in p for p in relatorio.problemas)
    assert any("meio tom acima" in p for p in relatorio.problemas)
    assert isinstance(relatorio.para_dict()["secoes"], list)


def test_llm_revisar_envia_critica_e_aplica_schema_dinamico(analise_completa):
    plano_inicial = PlanejadorPorRegras(estilo="house").planejar(analise_completa)
    plano_revisado = json.loads(json.dumps(plano_inicial))
    plano_revisado["justificativa"] = "Plano revisado com base na crítica."
    prompts_vistos: list[str] = []
    schemas_vistos: list[dict] = []

    class AgenteFalso:
        def __init__(self, config):
            self._tools = {fn.__name__: fn for fn in config.tools}

        async def __aenter__(self):
            return self

        async def __aexit__(self, *args):
            return False

        async def chat(self, prompt: str):
            prompts_vistos.append(prompt)
            schemas_vistos.append(json.loads(self._tools["obter_schema_plano"]()))
            assert self._tools["registrar_plano"](json.dumps(plano_revisado)).startswith("OK:")

            class _R:
                async def text(self):
                    return "revisado"

            return _R()

    llm = PlanejadorLLM(modelo="gemini-4-carbon", api_key="k", agente_factory=AgenteFalso)
    critica = {"lufs_integrado": -10.2, "problemas": ["Seção 4 (break): vocal exposto."]}
    saida = llm.revisar(analise_completa, "house", plano_inicial, critica, stems_disponiveis={"vocals", "other"})
    assert saida == plano_revisado
    assert "loop de crítica" in prompts_vistos[0] and "vocal exposto" in prompts_vistos[0]
    assert schemas_vistos[0]["properties"]["bpm"]["minimum"] == round(120.0 * 0.8, 1)
    assert schemas_vistos[0]["properties"]["secoes"]["items"]["properties"]["bateria_original"]["enum"] == [False]


def test_cli_exportar_stems_relatorio_e_estilo(tmp_path, capsys):
    sr = 22050
    dur = 16.0
    n = int(sr * dur)
    t = np.arange(n) / sr
    mix = 0.15 * (np.sin(2 * np.pi * 220 * t) + np.sin(2 * np.pi * 261.63 * t) + np.sin(2 * np.pi * 329.63 * t))
    mix += 0.25 * np.sin(2 * np.pi * 55 * t)
    for beat in range(32):
        a = int(beat * 0.5 * sr)
        tk = np.arange(min(int(0.15 * sr), n - a)) / sr
        mix[a : a + len(tk)] += 0.6 * np.sin(2 * np.pi * (50 + 100 * np.exp(-tk / 0.02)) * tk) * np.exp(-tk / 0.05)

    musica = tmp_path / "m.wav"
    pasta_stems = tmp_path / "stems"
    pasta_stems.mkdir()
    sf.write(musica, mix.astype(np.float32), sr)
    sf.write(pasta_stems / "vocals.wav", (0.25 * np.sin(2 * np.pi * 440 * t)).astype(np.float32), sr)
    sf.write(pasta_stems / "other.wav", (0.15 * np.sin(2 * np.pi * 220 * t)).astype(np.float32), sr)

    saida_wav = tmp_path / "out" / "remix.wav"
    pasta_export = tmp_path / "out" / "stems_remix"
    codigo = cli.main([
        str(musica),
        "--stems", str(pasta_stems),
        "--cache", str(tmp_path / "cache"),
        "--planejador", "regras",
        "--estilo", "piano_house",
        "--relatorio",
        "--exportar-stems", str(pasta_export),
        "--saida", str(saida_wav),
    ])
    assert codigo == 0
    stdout = capsys.readouterr().out
    assert "Relatório pós-render:" in stdout
    assert saida_wav.is_file()
    assert (pasta_export / "vocal.wav").is_file()
    assert (pasta_export / "bateria.wav").is_file()
    assert (pasta_export / "sintes.wav").is_file()
