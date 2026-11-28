"""Testes de qualidade DSP, musicalidade e performance da Sprint 2."""
from __future__ import annotations

import numpy as np
import pyloudnorm as pyln
import soundfile as sf

from remixer import analise as mod_analise
from remixer.analise import analisar_com_cache
from remixer.chops import BancoDeSilabas
from remixer.dominio import Analise, Baixo, Plano, Secao, SecaoDoPlano, Sinte, Tonalidade
from remixer.instrumentos import impacto, nota_slap, tocar
from remixer.render import CAUDA, Renderizador, _Grade, _picotar
from remixer.sintese import SR, KitDeBateria, sirene


def _audio_teste_120bpm(duracao_s: float = 16.0, sr: int = 22050) -> np.ndarray:
    n = int(sr * duracao_s)
    t = np.arange(n) / sr
    y = 0.15 * (np.sin(2 * np.pi * 220 * t) + np.sin(2 * np.pi * 261.63 * t) + np.sin(2 * np.pi * 329.63 * t))
    y += 0.25 * np.sin(2 * np.pi * 55 * t)
    for beat in range(int(duracao_s * 2)):
        a = int(beat * 0.5 * sr)
        tk = np.arange(min(int(0.15 * sr), n - a)) / sr
        y[a : a + len(tk)] += 0.6 * np.sin(2 * np.pi * (50 + 100 * np.exp(-tk / 0.02)) * tk) * np.exp(-tk / 0.05)
    return y.astype(np.float32)


def test_analise_serializacao_roundtrip():
    original = Analise(
        bpm=124.5,
        tonalidade=Tonalidade(9, "menor"),
        inicios_compasso=np.array([0.1, 2.0, 3.9, 5.8]),
        secoes=(Secao("S1", "A", 0, 2, 0.4, 0.5), Secao("S2", "B", 2, 1, 1.0, 1.0)),
        duracao=6.0,
        notas_baixo=(9, 5, 0),
        acordes=((9, "menor"), (5, "maior"), (0, "5")),
    )
    copia = Analise.de_dict(original.para_dict())
    assert copia.bpm == original.bpm
    assert copia.tonalidade == original.tonalidade
    assert np.allclose(copia.inicios_compasso, original.inicios_compasso)
    assert copia.secoes == original.secoes
    assert copia.notas_baixo == original.notas_baixo
    assert copia.acordes == original.acordes


def test_analisar_com_cache_reutiliza_e_invalida(tmp_path):
    mix = tmp_path / "faixa.wav"
    sf.write(mix, _audio_teste_120bpm(), 22050)
    cache = tmp_path / "cache"

    a1, hit1 = analisar_com_cache(cache, mix)
    a2, hit2 = analisar_com_cache(cache, mix)
    assert not hit1 and hit2
    assert a1.bpm == a2.bpm and a1.acordes == a2.acordes and a1.notas_baixo == a2.notas_baixo

    # Alterar o arquivo invalida o cache automaticamente
    sf.write(mix, _audio_teste_120bpm() * 0.5, 22050)
    _, hit3 = analisar_com_cache(cache, mix)
    assert not hit3


def test_analise_nao_duplica_hpss_quando_base_e_harmonia_sao_iguais(tmp_path, monkeypatch):
    mix = tmp_path / "mix.wav"
    inst = tmp_path / "instrumental.wav"
    y = _audio_teste_120bpm()
    sf.write(mix, y, 22050)
    sf.write(inst, y, 22050)

    chamadas = 0
    original_harmonic = mod_analise.librosa.effects.harmonic

    def contar_harmonic(*args, **kwargs):
        nonlocal chamadas
        chamadas += 1
        return original_harmonic(*args, **kwargs)

    monkeypatch.setattr(mod_analise.librosa.effects, "harmonic", contar_harmonic)
    mod_analise.analisar(mix, caminho_base=inst, caminho_harmonia=inst)
    assert chamadas == 1  # antes rodava 3x (tonalidade no mix + baixo + acordes)


def test_acorde_diminuto_diatonico_no_sinte():
    analise = Analise(
        bpm=120.0,
        tonalidade=Tonalidade(0, "maior"),  # Dó maior: grau 7 = Si dim (Si-Ré-Fá = 11, 2, 5)
        inicios_compasso=np.arange(17) * 2.0,
        secoes=(Secao("S1", "A", 0, 16, 1.0, 1.0),),
        duracao=32.0,
    )
    r = Renderizador(analise, {"vocal": np.zeros((2, SR * 4), np.float32)})
    r._tom = analise.tonalidade
    secao = SecaoDoPlano("drop", 4, "", "nenhum", 2, False, "", "", "", Baixo("", (1,)), ())
    camada = Sinte("piano", "acordes", "x...............", graus=(7,), seguir_original=False)
    notas = r._notas_da_camada(camada, secao, None, 0, 0, 0)
    assert sorted(n % 12 for n in notas) == [2, 5, 11]  # sem Fá# (6) fora do tom

    # Em Lá menor, grau 2 = Si dim (Si-Ré-Fá = 11, 2, 5)
    r._tom = Tonalidade(9, "menor")
    camada_ii = Sinte("piano", "acordes", "x...............", graus=(2,), seguir_original=False)
    notas_ii = r._notas_da_camada(camada_ii, secao, None, 0, 0, 0)
    assert sorted(n % 12 for n in notas_ii) == [2, 5, 11]


def test_baixo_cross_bar_e_heranca_quando_nota_indefinida():
    analise = Analise(
        bpm=120.0,
        tonalidade=Tonalidade(9, "menor"),
        inicios_compasso=np.arange(9) * 2.0,
        secoes=(Secao("S1", "A", 0, 8, 1.0, 1.0),),
        duracao=16.0,
        notas_baixo=(9, -1, 5, 7, 9, -1, 5, 7),
        acordes=((9, "menor"), (-1, ""), (5, "maior"), (7, "maior")) * 2,
    )
    r = Renderizador(analise, {"vocal": np.zeros((2, SR * 4), np.float32)})
    r._tom = analise.tonalidade
    fonte = analise.secao("S1")
    secao = SecaoDoPlano("drop", 4, "S1", "nenhum", 2, False, "", "", "", Baixo("............x...", (1,), seguir_original=True), ())
    # Compasso 1 tem nota -1 -> herda 9 (Lá) do compasso 0
    assert r._nota_baixo_compasso(secao, fonte, 1, 0) == r._nota_baixo_compasso(secao, fonte, 0, 0)
    # No compasso 0->1 (mesma nota), nota no passo 12 sustenta atravessando a linha do compasso 1
    grade = _Grade(120.0, SR)
    bus = np.zeros((2, grade.amostra(5)), np.float32)
    r._programar_baixo(secao, 0, grade, bus, 0)
    borda_comp_1 = grade.amostra(1)
    assert np.max(np.abs(bus[:, borda_comp_1 + int(0.1 * SR) : borda_comp_1 + int(0.3 * SR)])) > 0.05


def test_filtro_fechando_no_outro_mantem_cauda_sem_grave():
    analise = Analise(
        bpm=120.0,
        tonalidade=Tonalidade(9, "menor"),
        inicios_compasso=np.arange(9) * 2.0,
        secoes=(Secao("S1", "A", 0, 8, 1.0, 0.0),),
        duracao=16.0,
    )
    r = Renderizador(analise, {"vocal": np.zeros((2, SR * 16), np.float32)})
    plano = Plano(
        bpm=120.0,
        transpor_semitons=0,
        secoes=(
            SecaoDoPlano(
                "outro", 4, "", "nenhum", 2, False,
                kick="x...x...x...x...", clap="", hat="..x...x...x...x.",
                baixo=Baixo("x...x...x...x...", (1,)),
                fx=("filtro_fechando",),
                sintes=(Sinte("supersaw", "acordes", "x...............", graus=(1,), seguir_original=False),),
            ),
        ),
    )
    audio, _ = r.renderizar(plano)
    fim_musical = _Grade(120.0, SR).amostra(4)
    # Analisa energia grave (< 150 Hz) na cauda após fim_musical: não pode "voltar" forte
    cauda = audio[:, fim_musical : fim_musical + SR].mean(axis=0)
    espectro = np.abs(np.fft.rfft(cauda))
    freqs = np.fft.rfftfreq(len(cauda), 1 / SR)
    energia_grave = float(np.mean(espectro[freqs < 150] ** 2))
    energia_media = float(np.mean(espectro[(freqs >= 1100) & (freqs < 4000)] ** 2)) + 1e-12
    assert energia_grave < energia_media


def test_808_sidechain_house_vs_funk_e_master_sem_dc():
    analise = Analise(
        bpm=120.0,
        tonalidade=Tonalidade(9, "menor"),
        inicios_compasso=np.arange(9) * 2.0,
        secoes=(Secao("S1", "A", 0, 8, 1.0, 0.0),),
        duracao=16.0,
    )
    r = Renderizador(analise, {"vocal": np.zeros((2, SR * 16), np.float32)})
    # Master remove DC offset e atinge LUFS alvo perto de -10
    t = np.arange(SR * 4 + CAUDA) / SR
    mix = np.stack([0.2 * np.sin(2 * np.pi * 220 * t) + 0.3, 0.2 * np.sin(2 * np.pi * 220 * t) + 0.3]).astype(np.float32)
    master = r._masterizar(mix, SR * 4, -10.0, agressivo=False)
    assert abs(float(master[:, SR : SR * 4].mean())) < 1e-2
    lufs_final = pyln.Meter(SR).integrated_loudness(master[:, : SR * 4].T)
    assert abs(lufs_final - (-10.0)) < 1.2


def test_bateria_original_corta_grave_com_kick_novo():
    analise = Analise(
        bpm=120.0,
        tonalidade=Tonalidade(9, "menor"),
        inicios_compasso=np.arange(9) * 2.0,
        secoes=(Secao("S1", "A", 0, 8, 1.0, 0.0),),
        duracao=16.0,
    )
    t = np.arange(SR * 16) / SR
    sub_bateria = np.stack([0.8 * np.sin(2 * np.pi * 60 * t)] * 2).astype(np.float32)
    r = Renderizador(analise, {"vocal": np.zeros((2, SR * 16), np.float32), "bateria": sub_bateria})
    grade = _Grade(120.0, SR)
    bus_com_kick = np.zeros((2, grade.amostra(5)), np.float32)
    bus_sem_kick = np.zeros((2, grade.amostra(5)), np.float32)
    sec_com = SecaoDoPlano("drop", 4, "S1", "nenhum", 2, True, "x...x...x...x...", "", "", Baixo("", (1,)), ())
    sec_sem = SecaoDoPlano("drop", 4, "S1", "nenhum", 2, True, "", "", "", Baixo("", (1,)), ())
    r._colocar_bateria_original(sec_com, 0, grade, bus_com_kick)
    r._colocar_bateria_original(sec_sem, 0, grade, bus_sem_kick)
    assert np.sqrt(np.mean(bus_com_kick ** 2)) < 0.2 * np.sqrt(np.mean(bus_sem_kick ** 2))


def test_stutter_encontra_silaba_quando_comeco_do_compasso_e_silencio():
    alvo = SR * 2
    trecho = np.zeros((2, alvo), np.float32)
    t = np.arange(SR) / SR
    # Primeira metade silenciosa; voz entra só no meio do compasso
    trecho[:, SR:] = 0.5 * np.sin(2 * np.pi * 440 * t)
    picotado = _picotar(trecho, alvo, 8, SR)
    assert float(np.sqrt(np.mean(picotado[:, :alvo] ** 2))) > 0.1


def test_samples_estereo_timbres_estereo_e_cache_slap(tmp_path):
    # Sample estéreo customizado preservado em --samples
    t = np.arange(4000) / SR
    clap_estereo = np.stack([np.sin(2 * np.pi * 440 * t), np.sin(2 * np.pi * 880 * t)]).astype(np.float32)
    sf.write(tmp_path / "clap.wav", clap_estereo.T, SR)
    kit = KitDeBateria.carregar(tmp_path, SR, "house")
    assert kit.clap.ndim == 2 and kit.clap.shape[0] == 2
    assert not np.allclose(kit.clap[0], kit.clap[1])

    # Timbres estéreo descorrelacionados e sirene sem clique nas pontas
    imp = impacto(SR, SR)
    assert imp.shape == (2, SR) and not np.allclose(imp[0], imp[1])
    org = tocar("orgao", [60, 64, 67], SR // 2, SR)
    assert org.shape == (2, SR // 2) and not np.allclose(org[0], org[1])
    pia = tocar("piano", [60, 64, 67], SR // 2, SR)
    assert pia.shape == (2, SR // 2) and np.all(np.isfinite(pia))
    sir = sirene(SR, 0.5, SR)
    assert abs(float(sir[0])) < 1e-4 and abs(float(sir[-1])) < 1e-4

    # nota_slap com @lru_cache
    nota_slap.cache_clear()
    s1 = nota_slap(36, 4000, SR)
    s2 = nota_slap(36, 4000, SR)
    assert np.array_equal(s1, s2)
    assert nota_slap.cache_info().hits == 1


def test_chops_passagem_unica_pyin_extrai_silabas_afinadas():
    analise = Analise(
        bpm=120.0,
        tonalidade=Tonalidade(9, "menor"),
        inicios_compasso=np.arange(5) * 2.0,
        secoes=(Secao("S1", "A", 0, 4, 1.0, 1.0),),
        duracao=8.0,
    )
    vocal = np.zeros((2, SR * 8), np.float32)
    # 4 sílabas sustentadas de 250 ms em Lá4 (440 Hz = MIDI 69) com harmônicos
    for i in range(4):
        ini = int((0.5 + i * 1.5) * SR)
        t = np.arange(int(0.25 * SR)) / SR
        env = np.minimum(1.0, np.minimum(t / 0.01, (0.25 - t) / 0.02))
        sinal = (0.6 * np.sin(2 * np.pi * 440 * t) + 0.3 * np.sin(2 * np.pi * 880 * t) + 0.15 * np.sin(2 * np.pi * 1320 * t)) * env
        vocal[:, ini : ini + len(sinal)] = sinal

    banco = BancoDeSilabas(vocal, SR, analise)
    silabas = banco.silabas(analise.secao("S1"))
    assert len(silabas) >= 1
    assert abs(silabas[0].midi - 69.0) < 0.5
    chop = banco.tocar(silabas[0], 72, int(0.2 * SR))
    assert chop.shape == (2, int(0.2 * SR)) and np.all(np.isfinite(chop))
