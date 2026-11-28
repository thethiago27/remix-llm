"""Testes da Sprint 4: voicing 7, voice-leading, volume por camada, preview parcial, multi-provedor e MIDI."""
from __future__ import annotations

import json
import struct

import numpy as np
import pytest
import soundfile as sf

from remixer import cli
from remixer.dominio import Analise, Baixo, Plano, Secao, SecaoDoPlano, Sinte, Tonalidade
from remixer.midi import TPQN, exportar_midi
from remixer.planejamento import (
    IDS_MODELOS_GEMINI,
    MODELOS_GEMINI,
    PlanejadorPorRegras,
    tem_chave_gemini,
    validar_modelo_gemini,
)
from remixer.render import Renderizador, _Grade, resolver_notas_camada
from remixer.sintese import SR
from remixer.validacao import validar_plano


@pytest.fixture
def analise_base() -> Analise:
    secoes = (
        Secao("S1", "A", 0, 8, energia=0.1, vocal=0.0),
        Secao("S2", "B", 8, 16, energia=0.6, vocal=1.0),
        Secao("S3", "C", 24, 8, energia=1.0, vocal=1.0),
    )
    acordes = tuple([(9, "menor"), (5, "maior"), (0, "maior"), (7, "maior")] * 8)
    notas_baixo = tuple([9, 5, 0, 7] * 8)
    return Analise(
        bpm=120.0,
        tonalidade=Tonalidade(tonica=0, modo="maior"),
        inicios_compasso=np.arange(33) * 2.0,
        secoes=secoes,
        duracao=64.0,
        notas_baixo=notas_baixo,
        acordes=acordes,
    )


def test_voicing_7_tetrades_diatonicas(analise_base):
    secao = SecaoDoPlano("drop", 4, "", "nenhum", 2, False, "", "", "", Baixo("", (1,)), ())
    # Em Dó maior: I=Cmaj7 (0,4,7,11), V=G7 (7,11,2,5), VI=Am7 (9,0,4,7), VII=Bm7b5 (11,2,5,9)
    camada = Sinte("piano", "acordes", "x...............", graus=(1, 5, 6, 7), voicing="7", seguir_original=False)
    classes = [
        sorted(int(n) % 12 for n in resolver_notas_camada(analise_base, analise_base.tonalidade, camada, secao, None, k, 0, 0))
        for k in range(4)
    ]
    assert classes == [[0, 4, 7, 11], [2, 5, 7, 11], [0, 4, 7, 9], [2, 5, 9, 11]]


def test_voice_leading_reduz_saltos_e_preserva_classes(analise_base):
    secao = SecaoDoPlano("drop", 4, "S3", "nenhum", 2, False, "", "", "", Baixo("", (1,)), ())
    fonte = analise_base.secao("S3")
    camada = Sinte("piano", "acordes", "x...............", voicing="triade", seguir_original=True)

    sem_vl = [resolver_notas_camada(analise_base, analise_base.tonalidade, camada, secao, fonte, k, 0, 0) for k in range(4)]
    com_vl = []
    anterior = None
    for k in range(4):
        notas = resolver_notas_camada(analise_base, analise_base.tonalidade, camada, secao, fonte, k, 0, 0, anterior=anterior)
        com_vl.append(notas)
        anterior = notas

    # Mesmas classes de altura em cada compasso
    assert [sorted(int(n) % 12 for n in c) for c in com_vl] == [sorted(int(n) % 12 for n in c) for c in sem_vl]
    # Movimento médio do centroide dos acordes é menor ou igual com voice-leading
    salto_sem = sum(abs(np.mean(b) - np.mean(a)) for a, b in zip(sem_vl, sem_vl[1:]))
    salto_com = sum(abs(np.mean(b) - np.mean(a)) for a, b in zip(com_vl, com_vl[1:]))
    assert salto_com < salto_sem


def test_volume_por_camada_validacao_e_efeito_no_render(analise_base):
    dados = PlanejadorPorRegras(estilo="piano_house").planejar(analise_base)
    dados["secoes"][1]["baixo"]["volume"] = 0.6
    dados["secoes"][1]["sintes"][0]["volume"] = 1.3
    dados["secoes"][1]["sintes"][0]["voicing"] = "7"
    assert validar_plano(dados, analise_base).ok
    plano = Plano.de_dict(dados)
    assert plano.secoes[1].baixo.volume == 0.6
    assert plano.secoes[1].sintes[0].volume == 1.3
    assert plano.secoes[1].sintes[0].voicing == "7"
    assert Plano.de_dict(plano.para_dict()) == plano

    # Fora da faixa ou bool são rejeitados
    dados["secoes"][1]["baixo"]["volume"] = 2.5
    dados["secoes"][1]["sintes"][0]["volume"] = True
    erros = "\n".join(validar_plano(dados, analise_base).erros)
    assert "baixo.volume" in erros and "'volume'" in erros

    # Volume altera diretamente a amplitude no bus do instrumento
    r = Renderizador(analise_base, {"vocal": np.zeros((2, SR * 8), np.float32)})
    r._tom = analise_base.tonalidade
    grade = _Grade(120.0, SR)
    bus_baixo_suave = np.zeros((2, grade.amostra(5)), np.float32)
    bus_baixo_forte = np.zeros((2, grade.amostra(5)), np.float32)
    s_suave = SecaoDoPlano("d", 4, "", "nenhum", 2, False, "", "", "", Baixo("x...x...x...x...", (1,), volume=0.3), ())
    s_forte = SecaoDoPlano("d", 4, "", "nenhum", 2, False, "", "", "", Baixo("x...x...x...x...", (1,), volume=1.4), ())
    r._programar_baixo(s_suave, 0, grade, bus_baixo_suave, 0)
    r._programar_baixo(s_forte, 0, grade, bus_baixo_forte, 0)
    assert np.max(np.abs(bus_baixo_forte)) > 3.0 * np.max(np.abs(bus_baixo_suave))


def test_filtrar_secoes_preview_parcial(analise_base):
    plano = Plano.de_dict(PlanejadorPorRegras(estilo="house").planejar(analise_base))
    por_nome = plano.filtrar_secoes("build,drop")
    assert [s.nome for s in por_nome.secoes] == ["build", "drop", "build", "drop"]
    por_indice = plano.filtrar_secoes("2,3")
    assert [s.nome for s in por_indice.secoes] == ["build", "drop"]
    with pytest.raises(ValueError, match="Disponíveis"):
        plano.filtrar_secoes("inexistente")


def test_catalogo_somente_gemini_modernos_e_validacao(monkeypatch, tmp_path):
    assert {"gemini-4-carbon", "gemini-4-neon", "gemini-4-hydrogen", "gemini-4-argon", "gemini-3.8-flash"}.issubset(
        set(IDS_MODELOS_GEMINI)
    )
    assert all(m["id"].startswith("gemini-") for m in MODELOS_GEMINI)
    assert validar_modelo_gemini("gemini-4-carbon") == "gemini-4-carbon"
    assert validar_modelo_gemini("gemini-4-neon") == "gemini-4-neon"
    assert validar_modelo_gemini("") is None
    with pytest.raises(ValueError, match="não é Gemini"):
        validar_modelo_gemini("claude-sonnet-5-5")
    with pytest.raises(ValueError, match="não é Gemini"):
        validar_modelo_gemini("gpt-4.1")

    monkeypatch.chdir(tmp_path)
    for var in ("GEMINI_API_KEY", "GOOGLE_API_KEY"):
        monkeypatch.delenv(var, raising=False)
    assert not tem_chave_gemini()
    monkeypatch.setenv("GEMINI_API_KEY", "gem-x")
    assert tem_chave_gemini()


def test_exportar_midi_valido_multitrack_com_marcadores(analise_base, tmp_path):
    dados = PlanejadorPorRegras(estilo="brazilian_bass").planejar(analise_base)
    dados["swing"] = 0.15
    # Inclui chops + 2 sintes + baixo slap + rolo_de_caixa + pausa_antes_do_drop
    plano = Plano.de_dict(dados)
    arquivo_midi = tmp_path / "arranjo.mid"
    exportar_midi(plano, analise_base, arquivo_midi)

    raw = arquivo_midi.read_bytes()
    assert raw[:4] == b"MThd"
    tamanho_hdr, formato, n_tracks, divisao = struct.unpack(">IHHH", raw[4:14])
    assert tamanho_hdr == 6
    assert formato == 1
    assert divisao == TPQN
    # Estrutura + Bateria + Baixo + Pluck + Supersaw + Vocal Chops = 6 faixas
    assert n_tracks == 6

    # Percorre todos os chunks MTrk garantindo integridade binária e End-of-Track
    pos = 14
    tracks = []
    for _ in range(n_tracks):
        assert raw[pos : pos + 4] == b"MTrk"
        tam = struct.unpack(">I", raw[pos + 4 : pos + 8])[0]
        corpo = raw[pos + 8 : pos + 8 + tam]
        assert corpo.endswith(b"\xff\x2f\x00")
        tracks.append(corpo)
        pos += 8 + tam
    assert pos == len(raw)

    # Track 0 tem tempo e marcadores de seção ("intro", "drop")
    assert b"\xff\x51\x03" in tracks[0]
    assert b"drop" in tracks[0]
    # Track 1 tem eventos de bateria no canal 9 (0x99 = Note On canal 10 GM)
    assert 0x99 in tracks[1]


def test_cli_secoes_e_exportar_midi(tmp_path, capsys):
    sr = 22050
    n = sr * 16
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

    saida_wav = tmp_path / "preview.wav"
    saida_mid = tmp_path / "preview.mid"
    plano_salvo = tmp_path / "plano_cheio.json"
    codigo = cli.main([
        str(musica),
        "--stems", str(pasta_stems),
        "--cache", str(tmp_path / "cache"),
        "--planejador", "regras",
        "--estilo", "big_room",
        "--secoes", "3,4",
        "--salvar-plano", str(plano_salvo),
        "--exportar-midi", str(saida_mid),
        "--saida", str(saida_wav),
    ])
    assert codigo == 0
    stdout = capsys.readouterr().out
    assert "preview parcial: 2/8 seções" in stdout
    assert saida_mid.is_file() and saida_mid.read_bytes()[:4] == b"MThd"
    # Plano salvo mantém o arranjo completo (8 seções), enquanto o WAV só renderizou 2 seções (build + drop)
    assert len(json.loads(plano_salvo.read_text())["secoes"]) == 8
    audio, sr_out = sf.read(saida_wav)
    assert 40.0 < len(audio) / sr_out < 55.0  # 24 compassos a ~124 BPM ≈ 46.5 s + 2.5 s cauda
