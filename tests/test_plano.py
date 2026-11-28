"""Testes do planejamento e da validação. Não precisam de áudio nem de chave de API."""
import json

import numpy as np
import pytest

from remixer.dominio import Analise, Plano, Secao, Tonalidade
from remixer.planejamento import PlanejadorLLM, PlanejadorPorRegras, PlanoInvalido
from remixer.validacao import validar_plano


@pytest.fixture
def analise() -> Analise:
    secoes = (
        Secao("S1", "A", 0, 8, energia=0.0, vocal=0.0),
        Secao("S2", "B", 8, 16, energia=0.6, vocal=1.0),
        Secao("S3", "C", 24, 8, energia=1.0, vocal=1.0),
        Secao("S4", "B", 32, 8, energia=0.6, vocal=1.0),
        Secao("S5", "C", 40, 8, energia=1.0, vocal=1.0),
    )
    return Analise(
        bpm=118.0,
        tonalidade=Tonalidade(tonica=9, modo="menor"),
        inicios_compasso=np.arange(49) * 240 / 118,
        secoes=secoes,
        duracao=100.0,
    )


def test_camelot():
    assert Tonalidade(9, "menor").camelot == "8A"
    assert Tonalidade(0, "maior").camelot == "8B"
    assert Tonalidade(7, "maior").camelot == "9B"


def test_plano_das_regras_e_valido_e_usa_o_refrao(analise):
    dados = PlanejadorPorRegras(bpm_alvo=124).planejar(analise)
    assert validar_plano(dados, analise).ok
    plano = Plano.de_dict(dados)
    drops = [s for s in plano.secoes if s.nome == "drop"]
    assert drops and all(s.fonte == "S3" for s in drops)
    assert plano.bpm == 124


def test_bpm_alvo_e_limitado_para_nao_estragar_o_vocal(analise):
    dados = PlanejadorPorRegras(bpm_alvo=174).planejar(analise)
    assert dados["bpm"] <= 118 * 1.12


def test_validacao_aponta_cada_erro(analise):
    dados = PlanejadorPorRegras().planejar(analise)
    dados["bpm"] = 174
    dados["secoes"][1]["compassos"] = 7
    dados["secoes"][2]["fonte"] = "S9"
    dados["secoes"][2]["kick"] = "x...x"
    dados["secoes"][3]["fx"] = ["inventado"]
    erros = validar_plano(dados, analise).erros
    assert len(erros) == 5
    assert any("S9" in e for e in erros)


def test_funk_com_tambor_e_808(analise):
    dados = PlanejadorPorRegras().planejar(analise)
    drop = dados["secoes"][2]
    drop.update(kick="x..x..x...x..x..", perc="..x..x..x..x..x.")
    drop["baixo"] = {"padrao": "x..x..x...x..x..", "graus": [1], "timbre": "808"}
    assert validar_plano(dados, analise).ok
    secao = Plano.de_dict(dados).secoes[2]
    assert secao.perc == "..x..x..x..x..x." and secao.baixo.timbre == "808"

    drop["baixo"]["timbre"] = "tuba"
    drop["perc"] = "x..x"
    erros = validar_plano(dados, analise).erros
    assert any("timbre" in e for e in erros) and any("'perc'" in e for e in erros)


def test_kit_funk_padroes_de_dois_compassos_e_harmonia(analise):
    dados = PlanejadorPorRegras().planejar(analise)
    dados["kit"] = "funk"
    drop = dados["secoes"][2]
    drop.update(kick="x..x..x...x..x..x..x..x...x.x.x.", harmonia_original=True)
    drop["baixo"] = {"padrao": "x..x..x...x..x..", "graus": [1], "timbre": "808", "seguir_original": True}
    assert validar_plano(dados, analise).ok
    plano = Plano.de_dict(dados)
    assert plano.kit == "funk" and plano.secoes[2].harmonia_original and plano.secoes[2].baixo.seguir_original

    intro = dados["secoes"][0]  # sem fonte
    intro["harmonia_original"] = True
    intro["baixo"] = {"padrao": "x...............", "graus": [1], "seguir_original": True}
    dados["kit"] = "techno"
    erros = validar_plano(dados, analise).erros
    assert any("kit" in e for e in erros)
    assert any("harmonia" in e for e in erros)
    assert any("seguir_original" in e for e in erros)


def test_padrao_de_dois_compassos_alterna():
    from remixer.render import _padrao_do_compasso

    padrao = "x" * 16 + "." * 16
    assert _padrao_do_compasso(padrao, 0) == "x" * 16
    assert _padrao_do_compasso(padrao, 1) == "." * 16
    assert _padrao_do_compasso(padrao, 2) == "x" * 16
    assert _padrao_do_compasso("x...", 5) == "x..."


def test_chops_e_swing(analise):
    dados = PlanejadorPorRegras().planejar(analise)
    dados["swing"] = 0.2
    dados["secoes"][0]["chops"] = {"padrao": "x..x..x...x.x...", "graus": [5, 4, 8, 10], "fonte": "S3"}
    assert validar_plano(dados, analise).ok
    plano = Plano.de_dict(dados)
    assert plano.swing == 0.2 and plano.secoes[0].chops.graus == (5, 4, 8, 10)
    assert Plano.de_dict(plano.para_dict()) == plano

    dados["swing"] = 0.9
    dados["secoes"][0]["chops"] = {"padrao": "x..x", "graus": [15], "fonte": "S9"}
    erros = validar_plano(dados, analise).erros
    assert any("swing" in e for e in erros)
    assert any("chops.padrao" in e for e in erros)
    assert any("chops.graus" in e for e in erros)
    assert any("sílabas" in e for e in erros)


def test_swing_atrasa_so_as_semicolcheias_pares():
    from remixer.render import _Grade

    reta, balancada = _Grade(120, 44100), _Grade(120, 44100, swing=0.2)
    semicolcheia = 44100 * 60 / 120 / 4
    assert balancada.passo(0, 0) == reta.passo(0, 0)
    assert balancada.passo(0, 2) == reta.passo(0, 2)
    assert abs(balancada.passo(0, 1) - reta.passo(0, 1) - 0.2 * semicolcheia) <= 1


def test_fundamental_nao_confunde_harmonico_com_oitava():
    from remixer.chops import fundamental

    sr, t = 22050, np.arange(int(0.3 * 22050)) / 22050
    # voz em 415 Hz com 2º harmônico mais forte que a fundamental + vazamento grave em 208 Hz
    voz = 0.5 * np.sin(2 * np.pi * 415 * t) + 1.0 * np.sin(2 * np.pi * 830 * t) + 0.4 * np.sin(2 * np.pi * 1245 * t)
    vazamento = 0.2 * np.sin(2 * np.pi * 207.5 * t)
    assert abs(fundamental(voz + vazamento, sr, 207.5) - 415) < 1  # detector caiu na oitava de baixo
    assert abs(fundamental(voz, sr, 830) - 415) < 1  # detector pegou o 2º harmônico


def test_sintes_validacao(analise):
    dados = PlanejadorPorRegras().planejar(analise)
    drop = dados["secoes"][2]
    drop["sintes"] = [
        {"instrumento": "supersaw", "papel": "acordes", "padrao": "x..x..x...x..x..", "voicing": "5"},
        {"instrumento": "pluck", "papel": "melodia", "padrao": "x.x.x.x.x.x.x.x.", "graus": [1, 3, 5, 8]},
    ]
    drop["baixo"] = {"padrao": "..x...x...x...x.", "graus": [1], "timbre": "slap", "seguir_original": True}
    drop["fx"] = ["impacto"]
    dados["secoes"][1]["fx"] = ["rolo_de_caixa"]
    assert validar_plano(dados, analise).ok
    plano = Plano.de_dict(dados)
    assert plano.secoes[2].sintes[0].voicing == "5" and plano.secoes[2].baixo.timbre == "slap"
    assert Plano.de_dict(plano.para_dict()) == plano

    intro = dados["secoes"][0]  # sem fonte: acordes precisam de graus
    intro["sintes"] = [{"instrumento": "theremin", "papel": "acordes", "padrao": "x..............."},
                       {"instrumento": "piano", "papel": "melodia", "padrao": "x..............."},
                       {"instrumento": "piano", "papel": "acordes", "padrao": "x...............", "voicing": "sus4"}]
    erros = " ".join(validar_plano(dados, analise).erros)
    assert "instrumento" in erros and "melodia precisa" in erros and "voicing" in erros and "graus" in erros


def test_tom_do_plano_corrige_a_escala(analise):
    dados = PlanejadorPorRegras().planejar(analise)
    dados["tom"] = {"tonica": "Réb", "modo": "maior"}
    assert validar_plano(dados, analise).ok
    plano = Plano.de_dict(dados)
    assert plano.tom == Tonalidade(1, "maior")
    assert Plano.de_dict(plano.para_dict()) == plano
    dados["tom"] = {"tonica": "Xis", "modo": "lídio"}
    assert any("tom" in e for e in validar_plano(dados, analise).erros)


def test_notas_dos_sintes_seguem_os_acordes(analise):
    from dataclasses import replace

    from remixer.dominio import Baixo, SecaoDoPlano, Sinte
    from remixer.render import Renderizador

    com_acordes = replace(analise, acordes=tuple([(9, "menor"), (5, "maior"), (0, "5"), (7, "maior")] * 12))
    r = Renderizador(com_acordes, {"vocal": np.zeros((2, 44100), np.float32)})
    r._tom = com_acordes.tonalidade  # Lá menor
    secao = SecaoDoPlano("drop", 8, "S2", "nenhum", 2, False, "", "", "", Baixo("", (1,)), ())
    fonte = com_acordes.secao("S2")  # começa no compasso 8: Lám, Fá, Dó5, Sol...
    acordes = Sinte("supersaw", "acordes", "x" + "." * 15)
    notas = [r._notas_da_camada(acordes, secao, fonte, k, 0, 0) for k in range(4)]
    assert [sorted({n % 12 for n in acorde}) for acorde in notas] == [[0, 4, 9], [0, 5, 9], [0, 7], [2, 7, 11]]
    assert r._notas_da_camada(replace(acordes, voicing="5"), secao, fonte, 0, 0, 0)[1] % 12 == 4  # Lá5: Lá, Mi, Lá
    arpejo = Sinte("pluck", "arpejo", "x" * 16)
    assert [r._notas_da_camada(arpejo, secao, fonte, 0, n, 0)[0] % 12 for n in range(4)] == [9, 0, 4, 9]
    melodia = Sinte("piano", "melodia", "x" * 16, graus=(1, 3, 5, 8))
    tons = [r._notas_da_camada(melodia, secao, fonte, 0, n, 0)[0] for n in range(4)]
    assert [t % 12 for t in tons] == [9, 0, 4, 9] and tons[3] - tons[0] == 12


def test_plano_editado_volta_igual_ao_converter(analise):
    dados = PlanejadorPorRegras().planejar(analise)
    plano = Plano.de_dict(dados)
    assert Plano.de_dict(plano.para_dict()) == plano


def _fabrica_agente_falso(planos):
    """Imita google.antigravity.Agent: chama registrar_plano com cada plano da lista até receber OK."""
    log_respostas: list[str] = []

    class _Agente:
        def __init__(self, config):
            self._tools = {fn.__name__: fn for fn in config.tools}

        async def __aenter__(self):
            return self

        async def __aexit__(self, *args):
            return False

        async def chat(self, prompt: str):
            for plano in planos:
                resp = self._tools["registrar_plano"](json.dumps(plano))
                log_respostas.append(resp)
                if resp.startswith("OK:"):
                    break

            class _Resp:
                async def text(self):
                    return "concluído"

            return _Resp()

    return _Agente, log_respostas


def test_llm_recebe_os_erros_e_corrige(analise):
    bom = PlanejadorPorRegras().planejar(analise)
    ruim = json.loads(json.dumps(bom))
    ruim["secoes"][0]["compassos"] = 5
    fabrica, log = _fabrica_agente_falso([ruim, bom])

    resultado = PlanejadorLLM(modelo="gemini-4-neon", api_key="k", agente_factory=fabrica).planejar(analise, "house")

    assert resultado == bom
    assert "múltiplo de 4" in log[0]
    assert log[1].startswith("OK:")


def test_llm_desiste_depois_das_tentativas(analise):
    ruim = PlanejadorPorRegras().planejar(analise)
    ruim["bpm"] = 300
    fabrica, _ = _fabrica_agente_falso([ruim] * 3)
    with pytest.raises(PlanoInvalido):
        PlanejadorLLM(modelo="gemini-4-carbon", api_key="k", agente_factory=fabrica).planejar(analise, "house")


def test_schema_aceita_o_plano_das_regras(analise):
    jsonschema = pytest.importorskip("jsonschema")
    from remixer.planejamento.schema import SCHEMA_PLANO

    jsonschema.validate(PlanejadorPorRegras().planejar(analise), SCHEMA_PLANO)
