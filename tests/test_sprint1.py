"""Testes de regressão das correções da Sprint 1."""
from __future__ import annotations

import json
from pathlib import Path

import numpy as np
import pytest
import soundfile as sf

from remixer import cli
from remixer.analise import (
    AnaliseError,
    _agregar_por_compasso,
    _grade_de_semicolcheias,
    _letra_rotulo,
    analisar,
)
from remixer.dominio import Analise, Baixo, Plano, Secao, SecaoDoPlano, Tonalidade, classe_da_nota
from remixer.instrumentos import tocar
from remixer.planejamento import PlanejadorLLM, PlanejadorPorRegras, PlanoInvalido
from remixer.planejamento.schema import SCHEMA_PLANO
from remixer.render import (
    Renderizador,
    _aplicar_fades,
    _DetectorDePausas,
    _resolver_sobreposicoes,
    _silenciar,
    _Trecho,
)
from remixer.separacao import Stems, _chave_cache
from remixer.sintese import SR, nota_808, nota_de_baixo, ruido_branco
from remixer.validacao import RAZAO_BPM_CONFORTAVEL, validar_plano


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


def test_classe_da_nota_aceita_variacoes_e_rejeita_invalido():
    assert classe_da_nota("Dó#") == 1
    assert classe_da_nota("Do#") == 1
    assert classe_da_nota("C#") == 1
    assert classe_da_nota("Db") == 1
    assert classe_da_nota(" Réb ") == 1
    assert classe_da_nota("Láb") == 8
    assert classe_da_nota("Ab") == 8
    assert classe_da_nota("Xis") is None
    assert classe_da_nota(None) is None


def test_validacao_nao_quebra_com_planos_malformados(analise):
    dados = PlanejadorPorRegras().planejar(analise)
    dados["swing"] = False
    dados["transpor_semitons"] = True
    dados["secoes"][0].pop("nome")
    dados["secoes"][1]["baixo"] = "x...x..."
    dados["secoes"][1]["fx"] = 123
    dados["secoes"][2]["vocal"] = "loop"
    dados["secoes"][2]["loop_compassos"] = True
    dados["secoes"][2]["baixo"]["graus"] = [True]
    dados["secoes"][2]["sintes"] = [
        {"instrumento": "piano", "papel": "melodia", "padrao": "x...............", "graus": [True], "oitava": True}
    ]
    resultado = validar_plano(dados, analise)
    assert not resultado.ok
    texto = "\n".join(resultado.erros)
    assert "swing" in texto
    assert "transpor_semitons" in texto
    assert "'nome'" in texto
    assert "'baixo'" in texto
    assert "fx" in texto
    assert "loop_compassos" in texto
    assert "baixo.graus" in texto
    assert "oitava" in texto


def test_validacao_chops_vazio_nao_mascara_vocal_exposto(analise):
    dados = {
        "justificativa": "teste",
        "bpm": 120,
        "secoes": [
            {
                "nome": "solo",
                "compassos": 4,
                "fonte": "S3",
                "vocal": "normal",
                "chops": {"padrao": "", "graus": [1], "fonte": "S1"},
            }
        ],
    }
    resultado = validar_plano(dados, analise)
    assert resultado.ok
    assert any("artefatos" in a for a in resultado.avisos)


def test_validacao_stems_e_llm_corrige_com_stems_uvr(analise):
    assert "stems_disponiveis" in analise.resumo_para_llm(stems_disponiveis={"vocals", "instrumental"})

    bom = PlanejadorPorRegras().planejar(analise)
    ruim = json.loads(json.dumps(bom))
    ruim["secoes"][2]["bateria_original"] = True

    res = validar_plano(ruim, analise, stems_disponiveis={"vocals", "instrumental"})
    assert not res.ok
    assert any("drums.wav" in e for e in res.erros)

    prompts_vistos: list[str] = []
    erros_recebidos: list[str] = []

    class AgenteFalso:
        def __init__(self, config):
            self._tools = {fn.__name__: fn for fn in config.tools}

        async def __aenter__(self):
            return self

        async def __aexit__(self, *args):
            return False

        async def chat(self, prompt: str):
            prompts_vistos.append(prompt)
            erros_recebidos.append(self._tools["registrar_plano"](json.dumps(ruim)))
            assert self._tools["registrar_plano"](json.dumps(bom)).startswith("OK:")

            class _R:
                async def text(self):
                    return "ok"

            return _R()

    resultado = PlanejadorLLM(modelo="gemini-4-neon", api_key="k", agente_factory=AgenteFalso).planejar(
        analise, "house", stems_disponiveis={"vocals", "instrumental"}
    )
    assert resultado == bom
    assert "stems_disponiveis" in prompts_vistos[0]
    assert "drums.wav" in erros_recebidos[0]


def test_llm_trata_json_invalido_e_resposta_vazia(analise):
    bom = PlanejadorPorRegras().planejar(analise)

    class AgenteRecupera:
        def __init__(self, config):
            self._tools = {fn.__name__: fn for fn in config.tools}

        async def __aenter__(self):
            return self

        async def __aexit__(self, *args):
            return False

        async def chat(self, prompt: str):
            assert "JSON malformado" in self._tools["registrar_plano"]("{invalido")
            assert self._tools["registrar_plano"](json.dumps(bom)).startswith("OK:")

            class _R:
                async def text(self):
                    return "ok"

            return _R()

    resultado = PlanejadorLLM(api_key="k", agente_factory=AgenteRecupera).planejar(analise, "house")
    assert resultado == bom

    class AgenteSemTool:
        def __init__(self, config):
            pass

        async def __aenter__(self):
            return self

        async def __aexit__(self, *args):
            return False

        async def chat(self, prompt: str):
            class _R:
                async def text(self):
                    return ""

            return _R()

    with pytest.raises(PlanoInvalido):
        PlanejadorLLM(api_key="k", agente_factory=AgenteSemTool).planejar(analise, "house")


def test_todos_exemplos_validam_contra_schema():
    jsonschema = pytest.importorskip("jsonschema")
    pasta = Path(__file__).resolve().parent.parent / "exemplos"
    arquivos = sorted(pasta.glob("*.json"))
    assert arquivos
    for arquivo in arquivos:
        jsonschema.validate(json.loads(arquivo.read_text()), SCHEMA_PLANO)


def test_agregar_por_compasso_nao_descarta_bordas():
    matriz = np.arange(12 * 100, dtype=float).reshape(12, 100)
    # Começa em frame 0 e termina além de n_frames (102 > 100)
    frames = np.array([0, 25, 50, 75, 102])
    agregado = _agregar_por_compasso(matriz, frames)
    assert agregado.shape == (12, 4)
    assert np.allclose(agregado[:, 0], matriz[:, 0:25].mean(axis=1))
    assert np.allclose(agregado[:, 3], matriz[:, 75:100].mean(axis=1))


def test_analise_silencio_e_curto_lanca_analise_error(tmp_path):
    silencio = tmp_path / "silencio.wav"
    sf.write(silencio, np.zeros(22050 * 4, np.float32), 22050)
    with pytest.raises(AnaliseError):
        analisar(silencio)

    curto = tmp_path / "curto.wav"
    sf.write(curto, np.sin(np.linspace(0, 100, 11025)).astype(np.float32), 22050)
    with pytest.raises(AnaliseError):
        analisar(curto)


def test_analise_comecando_em_zero_alinha_todos_compassos(tmp_path):
    # Faixa de 120 BPM começando exatamente em t = 0.0 (sem anacruse), 8 compassos = 16 s
    sr = 22050
    duracao = 16.0
    n = int(sr * duracao)
    y = np.zeros(n, np.float32)
    t = np.arange(n) / sr
    # Acorde Lá menor + kick forte em cada batida a partir de t = 0.0
    y += 0.15 * (np.sin(2 * np.pi * 220 * t) + np.sin(2 * np.pi * 261.63 * t) + np.sin(2 * np.pi * 329.63 * t))
    y += 0.25 * np.sin(2 * np.pi * 55 * t)
    for beat in range(32):
        a = int(beat * 0.5 * sr)
        tk = np.arange(min(int(0.15 * sr), n - a)) / sr
        y[a : a + len(tk)] += 0.6 * np.sin(2 * np.pi * (50 + 100 * np.exp(-tk / 0.02)) * tk) * np.exp(-tk / 0.05)

    caminho = tmp_path / "zero_start.wav"
    sf.write(caminho, y, sr)
    res = analisar(caminho)
    assert res.inicios_compasso[0] >= 0.0
    assert len(res.notas_baixo) == res.n_compassos
    assert len(res.acordes) == res.n_compassos
    assert sum(s.compassos for s in res.secoes) == res.n_compassos


def test_grade_semicolcheias_sem_ataques_e_rotulos_longos():
    sr = 22050
    y = np.zeros(sr * 10, np.float32)
    periodo, semis = _grade_de_semicolcheias(y, sr, 0.5, 10.0)
    assert periodo == 0.5
    assert semis[0] >= 0.0
    assert not np.any(np.isnan(semis))
    assert (_letra_rotulo(0), _letra_rotulo(25), _letra_rotulo(26), _letra_rotulo(27)) == ("A", "Z", "AA", "AB")


def test_resolver_sobreposicoes_nao_quebra_quando_frase_cobre_stutter_inteiro():
    sr = 44100
    compasso = sr
    voz = np.ones((2, sr * 4), np.float32) * 0.5
    pausas = _DetectorDePausas(voz, sr)
    normal = _Trecho(posicao=0, audio=np.ones((2, int(2.2 * sr)), np.float32) * 0.5,
                     inicio_som=0, fim_som=int(2.1 * sr), picotado=False)
    stutter_1 = _Trecho(posicao=sr, audio=np.ones((2, sr), np.float32) * 0.5,
                        inicio_som=sr, fim_som=2 * sr, picotado=True)
    stutter_2 = _Trecho(posicao=2 * sr, audio=np.ones((2, sr), np.float32) * 0.5,
                        inicio_som=2 * sr, fim_som=3 * sr, picotado=True)

    resolvidos = _resolver_sobreposicoes([normal, stutter_1, stutter_2], pausas, compasso, sr)
    assert np.allclose(resolvidos[1].audio, 0.0)
    assert np.allclose(resolvidos[2].audio[:, : int(0.1 * sr)], 0.0)
    assert resolvidos[2].audio[:, int(0.5 * sr)].max() > 0.4


def test_render_silencioso_sem_nan_e_deterministico_com_riser(analise):
    vocal = np.zeros((2, int(analise.duracao * SR)), np.float32)
    r = Renderizador(analise, {"vocal": vocal})

    plano_silencio = Plano(
        bpm=120.0,
        transpor_semitons=0,
        secoes=(SecaoDoPlano("vazio", 4, "", "nenhum", 2, False, "", "", "", Baixo("", (1,)), ()),),
    )
    audio_vazio, _ = r.renderizar(plano_silencio)
    assert np.all(np.isfinite(audio_vazio))

    plano_riser = Plano(
        bpm=120.0,
        transpor_semitons=0,
        secoes=(SecaoDoPlano("build", 4, "", "nenhum", 2, False, "", "", "", Baixo("", (1,)), ("riser",)),),
    )
    a1, _ = r.renderizar(plano_riser)
    a2, _ = r.renderizar(plano_riser)
    assert np.all(np.isfinite(a1))
    assert np.array_equal(a1, a2)


def test_chops_em_secao_silenciosa_retorna_vazio(analise):
    from remixer.chops import BancoDeSilabas

    banco = BancoDeSilabas(np.zeros((2, int(analise.duracao * SR)), np.float32), SR, analise)
    assert banco.silabas(analise.secao("S1")) == []


def test_guardas_sintese_instrumentos_e_helpers():
    assert nota_808(36, 0).shape == (0,)
    assert nota_808(36, 2).shape == (2,)
    assert nota_de_baixo(36, 0).shape == (0,)
    assert nota_de_baixo(36, 2).shape == (2,)
    assert tocar("piano", [], 100).shape == (2, 100)
    assert np.array_equal(ruido_branco(64, seed=42), ruido_branco(64, seed=42))

    buf = np.ones((2, 10), np.float32)
    _silenciar(buf, 2, 8, SR)
    _aplicar_fades(buf, 50)
    assert np.all(np.isfinite(buf))


def test_bpm_ajustado_fica_dentro_da_faixa_confortavel():
    analise_115 = Analise(
        bpm=115.0,
        tonalidade=Tonalidade(0, "maior"),
        inicios_compasso=np.arange(17) * 240 / 115,
        secoes=(Secao("S1", "A", 0, 16, 1.0, 1.0),),
        duracao=34.0,
    )
    dados = PlanejadorPorRegras(bpm_alvo=140).planejar(analise_115)
    assert 115 * RAZAO_BPM_CONFORTAVEL[0] <= dados["bpm"] <= 115 * RAZAO_BPM_CONFORTAVEL[1]


def test_separacao_cache_sem_colisao_e_multicanal(tmp_path):
    p1 = tmp_path / "a" / "musica.wav"
    p2 = tmp_path / "b" / "musica.wav"
    p1.parent.mkdir()
    p2.parent.mkdir()
    sf.write(p1, np.zeros(1000, np.float32), 22050)
    sf.write(p2, np.ones(1000, np.float32) * 0.5, 22050)
    assert _chave_cache(p1) != _chave_cache(p2)

    pasta_stems = tmp_path / "stems"
    pasta_stems.mkdir()
    sf.write(pasta_stems / "vocals.wav", np.zeros((1000, 6), np.float32), 44100)
    sf.write(pasta_stems / "instrumental.wav", np.zeros(1000, np.float32), 44100)
    stems = Stems(pasta_stems)
    assert stems.disponiveis() == {"vocals", "instrumental"}
    assert stems.carregar("vocals", 44100).shape[0] == 2
    assert stems.carregar("instrumental", 44100).shape[0] == 2


def test_cli_retorna_erro_amigavel_em_entradas_invalidas(tmp_path, capsys):
    assert cli.main([str(tmp_path / "nao_existe.wav")]) == 1
    assert "não encontrado" in capsys.readouterr().err

    musica = tmp_path / "m.wav"
    sf.write(musica, np.zeros(44100, np.float32), 44100)
    plano_quebrado = tmp_path / "quebrado.json"
    plano_quebrado.write_text("{invalido")
    stems = tmp_path / "stems"
    stems.mkdir()
    sf.write(stems / "vocals.wav", np.zeros(44100, np.float32), 44100)

    # Áudio silencioso gera erro amigável na análise antes mesmo de ler o plano
    assert cli.main([str(musica), "--stems", str(stems), "--plano", str(plano_quebrado)]) == 1
    assert "Falha na análise" in capsys.readouterr().err
