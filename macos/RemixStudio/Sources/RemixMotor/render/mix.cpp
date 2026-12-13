#include "render/mix.hpp"

#include <algorithm>
#include <cmath>
#include <memory>

#include "comum/calibraveis.hpp"
#include "comum/numerico.hpp"
#include "dsp/filtros.hpp"
#include "efeitos/efeitos.hpp"
#include "metricas/lufs.hpp"
#include "render/flags/breque_com_cauda.hpp"
#include "render/flags/comp_estudio.hpp"
#include "render/flags/fx_sem_sub.hpp"
#include "render/flags/paleta_2.hpp"
#include "render/flags/reverb_estudio.hpp"
#include "sintese/instrumentos.hpp"
#include "sintese/sintese.hpp"

namespace remix {
namespace {

using efeitos::CadeiaOffline;

float paraFloat(double v) { return static_cast<float>(v); }

Audio processarCadeia(CadeiaOffline &cadeia, const Audio &entrada) { return cadeia.processar(entrada); }

Audio rampaLinear(std::int64_t n, double de, double ate) {
    Audio a(1, n, SR_MIX);
    const auto r = linspace(de, ate, n, true);
    for (std::int64_t i = 0; i < n; ++i) a.canal(0)[i] = static_cast<float>(r[static_cast<std::size_t>(i)]);
    return a;
}

void multiplicarTrecho(Audio &bus, std::int64_t a, const Audio &rampa) {
    for (std::int32_t c = 0; c < bus.canais; ++c) {
        float *p = bus.canal(c) + a;
        for (std::int64_t i = 0; i < rampa.amostras; ++i) p[i] *= rampa.canal(0)[i];
    }
}

// varredura de filtro de uma seção: musica[:, a:fim] = _varrer_filtro_com_cauda(...)
void varrerNaSecao(Audio &musica, std::int64_t a, std::int64_t fimFiltro, efeitos::LadderFilter &filtro, float de, float ate,
                   std::int64_t duracao, std::int64_t crossfade) {
    Audio trecho(musica.canais, fimFiltro - a, musica.taxa);
    for (std::int32_t c = 0; c < musica.canais; ++c) std::copy_n(musica.canal(c) + a, fimFiltro - a, trecho.canal(c));
    const Audio saida = efeitos::varrer_filtro_com_cauda(trecho, filtro, de, ate, duracao, 128, crossfade);
    for (std::int32_t c = 0; c < musica.canais; ++c) std::copy_n(saida.canal(c), fimFiltro - a, musica.canal(c) + a);
}

bool contem(const std::vector<Efeito> &fx, Efeito e) { return std::ranges::find(fx, e) != fx.end(); }

}  // namespace

void somar(Audio &bus, std::int64_t posicao, const Audio &som, double ganho, std::int64_t limite) {
    std::int64_t inicioSom = 0;
    std::int64_t nSom = som.amostras;
    if (limite >= 0) nSom = std::min(nSom, limite);
    if (posicao < 0) {
        inicioSom = -posicao;
        posicao = 0;
    }
    nSom -= std::min(inicioSom, nSom);
    if (posicao >= bus.amostras || nSom <= 0) return;
    const std::int64_t n = std::min(nSom, bus.amostras - posicao);
    const float g = paraFloat(ganho);
    for (std::int32_t c = 0; c < bus.canais; ++c) {
        const float *origem = som.canal(std::min<std::int32_t>(c, som.canais - 1)) + inicioSom;
        float *destino = bus.canal(c) + posicao;
        for (std::int64_t i = 0; i < n; ++i) destino[i] += origem[i] * g;
    }
}

void somarBus(Audio &bus, const Audio &outro) {
    const std::int64_t n = std::min(bus.amostras, outro.amostras);
    for (std::int32_t c = 0; c < bus.canais; ++c) {
        float *d = bus.canal(c);
        const float *o = outro.canal(c);
        for (std::int64_t i = 0; i < n; ++i) d[i] += o[i];
    }
}

void multiplicarPorEscalar(Audio &bus, float escalar) {
    for (std::int32_t c = 0; c < bus.canais; ++c) {
        float *d = bus.canal(c);
        for (std::int64_t i = 0; i < bus.amostras; ++i) d[i] *= escalar;
    }
}

void multiplicarPorEnvelope(Audio &bus, const std::vector<float> &envelope) {
    for (std::int32_t c = 0; c < bus.canais; ++c) {
        float *d = bus.canal(c);
        for (std::int64_t i = 0; i < bus.amostras; ++i) d[i] *= envelope[static_cast<std::size_t>(i)];
    }
}

bool temSom(const Audio &bus) noexcept {
    for (std::int32_t c = 0; c < bus.canais; ++c) {
        const float *p = bus.canal(c);
        for (std::int64_t i = 0; i < bus.amostras; ++i) {
            if (p[i] != 0.0f) return true;
        }
    }
    return false;
}

void silenciar(Audio &bus, std::int64_t a, std::int64_t b, int sr) {
    a = std::max<std::int64_t>(0, std::min(a, bus.amostras));
    b = std::max(a, std::min(b, bus.amostras));
    const std::int64_t rampa = std::min(static_cast<std::int64_t>(0.005 * sr), a);
    if (rampa > 0) multiplicarTrecho(bus, a - rampa, rampaLinear(rampa, 1.0, 0.0));
    for (std::int32_t c = 0; c < bus.canais; ++c) std::fill(bus.canal(c) + a, bus.canal(c) + b, 0.0f);
}

std::vector<float> sidechain(const std::vector<std::int64_t> &kicks, std::int64_t n, int sr, double profundidade,
                             double recuperacaoS) {
    std::vector<float> envelope(static_cast<std::size_t>(n), 1.0f);
    aplicarSidechain(envelope, kicks, sr, profundidade, recuperacaoS);
    return envelope;
}

void aplicarSidechain(std::vector<float> &envelope, const std::vector<std::int64_t> &kicks, int sr, double profundidade, double recuperacaoS) {
    const auto n = static_cast<std::int64_t>(envelope.size());
    const auto janela = static_cast<std::int64_t>(0.35 * sr);
    const auto ataque = static_cast<std::int64_t>(0.003 * sr);
    std::vector<double> curva(static_cast<std::size_t>(janela));
    for (std::int64_t t = 0; t < janela; ++t) {
        curva[static_cast<std::size_t>(t)] =
            1.0 - profundidade * std::exp(-static_cast<double>(std::max<std::int64_t>(t - ataque, 0)) / (recuperacaoS * sr));
    }
    for (std::int64_t t = 0; t < std::min(ataque, janela); ++t) {
        curva[static_cast<std::size_t>(t)] = 1.0 - profundidade * static_cast<double>(t) / static_cast<double>(ataque);
    }
    for (std::int64_t p : kicks) {
        if (p < 0 || p >= n) continue;
        const std::int64_t fim = std::min(p + janela, n);
        for (std::int64_t i = p; i < fim; ++i) {
            const double atual = envelope[static_cast<std::size_t>(i)];
            envelope[static_cast<std::size_t>(i)] = static_cast<float>(std::min(atual, curva[static_cast<std::size_t>(i - p)]));
        }
    }
}

double ganhoRelativo(const Audio &audio, const Audio &referencia, double relativoLufs) {
    const auto lufsAudio = lufs_integrado(audio);
    const auto lufsRef = lufs_integrado(referencia);
    if (!lufsAudio || !lufsRef) return 1.0;
    return std::clamp(std::pow(10.0, (*lufsRef + relativoLufs - *lufsAudio) / 20.0), 0.1, 8.0);
}

Audio filtroPassaAltaDeQuartaOrdem(const Audio &audio, double corteHz, int sr) {
    const auto sos = dsp::butter(4, {corteHz}, "highpass", sr);
    Audio saida(audio.canais, audio.amostras, audio.taxa);
    for (std::int32_t c = 0; c < audio.canais; ++c) {
        const std::vector<double> x(audio.canal(c), audio.canal(c) + audio.amostras);
        const auto y = dsp::sosfiltfilt(sos, x.data(), x.size());
        for (std::int64_t i = 0; i < audio.amostras; ++i) saida.canal(c)[i] = static_cast<float>(y[static_cast<std::size_t>(i)]);
    }
    return saida;
}

namespace {

// O filtro e o compressor dos chops, o seco que entra no eco e no reverb deles.
void adicionarSecoDosChops(CadeiaOffline &cadeia, bool compEstudio) {
    cadeia.adicionar(std::make_unique<efeitos::FiltroPassaAlta>(200.0f));
    if (compEstudio) {
        cadeia.adicionar(std::make_unique<efeitos::CompressorEstudio>(flags::parametrosCompChops(-18.0f, 3.0f, 3.0f, 80.0f)));
    } else {
        cadeia.adicionar(std::make_unique<efeitos::Compressor>(-18.0f, 3.0f, 3.0f, 80.0f));
    }
}

}  // namespace

Audio tratarChops(const Audio &chops, const Grade &grade, int sr, Audio *semSubNoMolhado, bool compEstudio,
                  const flags::ReverbDoPlano *reverbEstudio) {
    const double tempo = 60.0 / grade.bpm;
    CadeiaOffline cadeia;
    adicionarSecoDosChops(cadeia, compEstudio);
    auto eco = std::make_unique<efeitos::Delay>(paraFloat(0.75 * tempo), 0.3f, 0.22f);
    double ganhoDoSeco = static_cast<double>(1.0f - eco->mix());
    cadeia.adicionar(std::move(eco));
    if (reverbEstudio) {
        auto reverb = std::make_unique<efeitos::ReverbFDN>(flags::parametrosReverbChops(*reverbEstudio));
        ganhoDoSeco *= static_cast<double>(reverb->ganho_seco());
        cadeia.adicionar(std::move(reverb));
    } else {
        auto reverb = std::make_unique<efeitos::Reverb>(0.3f, 0.5f, 0.1f, 0.95f);
        ganhoDoSeco *= static_cast<double>(reverb->ganho_seco());
        cadeia.adicionar(std::move(reverb));
    }
    Audio tratados = processarCadeia(cadeia, chops);
    if (semSubNoMolhado) {
        // F-FX-SEM-SUB (tarefa 34.10): a mesma saída, sem o sub do eco e do reverb
        CadeiaOffline seco;
        adicionarSecoDosChops(seco, compEstudio);
        *semSubNoMolhado = tratados;
        flags::tirarOSubDoMolhado(*semSubNoMolhado, processarCadeia(seco, chops), ganhoDoSeco, calibraveis::FX_SEM_SUB_CROSSOVER_HZ, sr);
    }
    return tratados;
}

std::pair<Audio, Audio> pegadaDeFunk(const Audio &bateria, const Audio &baixo808, int sr) {
    return {pegadaDaBateriaDeFunk(bateria), pegadaDo808DeFunk(baixo808, sr)};
}

Audio pegadaDaBateriaDeFunk(const Audio &bateria, bool compEstudio) {
    CadeiaOffline b;
    if (compEstudio) {
        b.adicionar(std::make_unique<efeitos::CompressorEstudio>(flags::parametrosCompBateriaFunk(-16.0f, 4.0f, 6.0f, 50.0f)));
    } else {
        b.adicionar(std::make_unique<efeitos::Compressor>(-16.0f, 4.0f, 6.0f, 50.0f));
    }
    b.adicionar(std::make_unique<efeitos::Distorcao>(9.0f));
    b.adicionar(std::make_unique<efeitos::Ganho>(-6.0f));
    return processarCadeia(b, bateria);
}

Audio pegadaDo808DeFunk(const Audio &baixo808, int sr) {
    (void)sr;
    CadeiaOffline s;
    s.adicionar(std::make_unique<efeitos::Distorcao>(6.0f));
    s.adicionar(std::make_unique<efeitos::FiltroPassaBaixa>(2500.0f));
    s.adicionar(std::make_unique<efeitos::Ganho>(-4.0f));
    return processarCadeia(s, baixo808);
}

Audio tratarVocal(const Audio &vocal, const Plano &plano, const Grade &grade, int sr, Audio *cauda, bool compEstudio,
                  const flags::ReverbDoPlano *reverbEstudio) {
    CadeiaOffline pre;
    pre.adicionar(std::make_unique<efeitos::FiltroPassaAlta>(150.0f));
    if (compEstudio) {
        pre.adicionar(std::make_unique<efeitos::CompressorEstudio>(flags::parametrosCompVocal(-20.0f, 3.0f, 5.0f, 120.0f)));
    } else {
        pre.adicionar(std::make_unique<efeitos::Compressor>(-20.0f, 3.0f, 5.0f, 120.0f));
    }
    const Audio seco = processarCadeia(pre, vocal);
    const float molhado = plano.kit == Kit::funk ? 0.04f : plano.kit == Kit::rock ? 0.07f : 0.12f;  // funk e rock mais secos
    float secoDoLeve = 0.0f;
    Audio leve;
    if (reverbEstudio) {
        efeitos::ReverbFDN levePlugin(flags::parametrosReverbVocalLeve(*reverbEstudio, molhado));
        secoDoLeve = levePlugin.ganho_seco();
        leve = efeitos::processar_efeito(seco, levePlugin);
    } else {
        efeitos::Reverb levePlugin(0.4f, 0.5f, molhado, 0.95f);
        // o ganho do seco é constante desde a amostra 0 (o suavizador começa no alvo), então a parte molhada é a saída menos o seco vezes ele
        secoDoLeve = levePlugin.ganho_seco();
        leve = efeitos::processar_efeito(seco, levePlugin);
    }
    // paleta 2 (F-PALETA-2, tarefa 46.8b): o eco pontuado do último tempo de cada seção com eco_no_vocal, por cima da voz tratada; sem o efeito,
    // a voz sai como sempre
    const auto comEco = [&](Audio voz) {
        int inicio = 0;
        for (const auto &secao : plano.secoes) {
            if (contem(secao.fx, Efeito::ecoNoVocal)) {
                flags::ecoNoVocal(voz, seco, grade.amostra(inicio + secao.compassos - 0.25), grade.amostra(inicio + secao.compassos), 60.0 / grade.bpm,
                                  sr);
            }
            inicio += secao.compassos;
        }
        return voz;
    };
    const bool temReverb = std::ranges::any_of(plano.secoes, [](const SecaoDoPlano &s) { return contem(s.fx, Efeito::reverbNoVocal); });
    // a cauda (tarefa 48.1) é a saída inteira, com o eco, menos o seco vezes o ganho dele em cada amostra: exata, faça o eco o que fizer
    const auto tirarOSeco = [&](const Audio &saida, const auto &ganhoDoSeco) {
        *cauda = saida;
        for (std::int32_t c = 0; c < cauda->canais; ++c) {
            float *w = cauda->canal(c);
            const float *x = seco.canal(c);
            for (std::int64_t i = 0; i < std::min(cauda->amostras, seco.amostras); ++i) {
                w[i] = static_cast<float>(static_cast<double>(w[i]) - static_cast<double>(x[i]) * ganhoDoSeco(i));
            }
        }
    };
    if (!temReverb) {
        Audio saida = comEco(std::move(leve));
        if (cauda) tirarOSeco(saida, [&](std::int64_t) { return static_cast<double>(secoDoLeve); });
        return saida;
    }

    float secoDoDistante = 0.0f;
    Audio distante;
    if (reverbEstudio) {
        efeitos::ReverbFDN distantePlugin(flags::parametrosReverbVocalDistante(*reverbEstudio));
        secoDoDistante = distantePlugin.ganho_seco();
        distante = efeitos::processar_efeito(seco, distantePlugin);
    } else {
        efeitos::Reverb distantePlugin(0.9f, 0.4f, 0.35f, 0.7f);
        secoDoDistante = distantePlugin.ganho_seco();
        distante = efeitos::processar_efeito(seco, distantePlugin);
    }

    const std::int64_t n = vocal.amostras;
    std::vector<double> mascara(static_cast<std::size_t>(n), 0.0);
    int inicio = 0;
    for (const auto &secao : plano.secoes) {
        if (contem(secao.fx, Efeito::reverbNoVocal)) {
            const std::int64_t a = std::clamp<std::int64_t>(grade.amostra(inicio), 0, n);
            const std::int64_t b = std::clamp<std::int64_t>(grade.amostra(inicio + secao.compassos), 0, n);
            for (std::int64_t i = a; i < b; ++i) mascara[static_cast<std::size_t>(i)] = 1.0;
        }
        inicio += secao.compassos;
    }
    // np.convolve(mascara, ones(k) / k, "same") como soma acumulada: a janela de k amostras centrada, com zeros fora
    const auto k = static_cast<std::int64_t>(0.25 * sr);
    std::vector<double> soma(static_cast<std::size_t>(n) + 1, 0.0);
    for (std::int64_t i = 0; i < n; ++i) soma[static_cast<std::size_t>(i + 1)] = soma[static_cast<std::size_t>(i)] + mascara[static_cast<std::size_t>(i)];
    std::vector<float> suave(static_cast<std::size_t>(n));
    const std::int64_t deslocamento = (k - 1) / 2;
    for (std::int64_t i = 0; i < n; ++i) {
        const std::int64_t hi = std::min(i + deslocamento, n - 1);
        const std::int64_t lo = std::max(i + deslocamento - (k - 1), static_cast<std::int64_t>(0));
        const double s = hi >= lo ? soma[static_cast<std::size_t>(hi + 1)] - soma[static_cast<std::size_t>(lo)] : 0.0;
        suave[static_cast<std::size_t>(i)] = static_cast<float>(s * (1.0 / static_cast<double>(k)));
    }
    for (std::int32_t c = 0; c < leve.canais; ++c) {
        float *l = leve.canal(c);
        const float *d = distante.canal(c);
        for (std::int64_t i = 0; i < n; ++i) {
            const float m = suave[static_cast<std::size_t>(i)];
            l[i] = l[i] * (1.0f - m) + d[i] * m;
        }
    }
    Audio saida = comEco(std::move(leve));
    if (cauda) {
        tirarOSeco(saida, [&](std::int64_t i) {
            const double m = static_cast<double>(suave[static_cast<std::size_t>(i)]);
            return static_cast<double>(secoDoLeve) * (1.0 - m) + static_cast<double>(secoDoDistante) * m;
        });
    }
    return saida;
}

void aplicarEfeitosDeSecao(const Plano &plano, const Grade &grade, Audio &musica, Audio &fx, const std::vector<Audio *> &busesPausa,
                           int sr, const std::vector<Audio *> &outrasMusicas, double crossoverDaSireneEDoRiser,
                           const std::vector<std::optional<flags::BrequeDoRender>> *breques, const std::vector<Audio *> &copiasEspaciais,
                           const flags::ReverbDoPlano *reverbEstudio) {
    std::vector<Audio *> musicas = {&musica};
    musicas.insert(musicas.end(), outrasMusicas.begin(), outrasMusicas.end());
    // as cópias espaciais recebem o que a música recebe; ficam numa lista à parte porque a cauda do breque sai de `musicas.back()`
    std::vector<Audio *> comoMusica = musicas;
    comoMusica.insert(comoMusica.end(), copiasEspaciais.begin(), copiasEspaciais.end());
    int inicio = 0;
    const int ultima = static_cast<int>(plano.secoes.size()) - 1;
    const auto rampaBorda = static_cast<std::int64_t>(0.015 * sr);
    for (int idx = 0; idx <= ultima; ++idx) {
        const auto &secao = plano.secoes[static_cast<std::size_t>(idx)];
        const std::int64_t a = grade.amostra(inicio);
        const std::int64_t b = grade.amostra(inicio + secao.compassos);
        // na última seção, estende o filtro sobre a CAUDA para o grave não voltar após o outro
        const std::int64_t fimFiltro = idx == ultima ? musica.amostras : b;
        const std::int64_t crossfade = idx == ultima ? 0 : rampaBorda;
        if (contem(secao.fx, Efeito::filtroAbrindo)) {
            for (Audio *alvo : comoMusica) {
                efeitos::LadderFilter filtro(efeitos::ModoLadder::LPF24, 250.0f, 0.15f);
                varrerNaSecao(*alvo, a, fimFiltro, filtro, 250.0f, 18000.0f, b - a, crossfade);
            }
        }
        if (contem(secao.fx, Efeito::filtroFechando)) {
            for (Audio *alvo : comoMusica) {
                efeitos::LadderFilter filtro(efeitos::ModoLadder::HPF24, 30.0f, 0.12f);
                varrerNaSecao(*alvo, a, fimFiltro, filtro, 30.0f, 1100.0f, b - a, crossfade);
            }
        }
        if (contem(secao.fx, Efeito::impacto)) {
            const std::int64_t duracao = std::min(static_cast<std::int64_t>(2.5 * sr), b - a);
            somar(fx, a, sintese::impacto(duracao, sr), 0.5);
        }
        if (contem(secao.fx, Efeito::sirene)) {
            Audio sirene = sintese::sirene(b - a, 60.0 / grade.bpm, sr);
            if (crossoverDaSireneEDoRiser > 0.0) flags::tirarOSub(sirene, crossoverDaSireneEDoRiser, sr);
            somar(fx, a, sirene, 0.12);
        }
        if (contem(secao.fx, Efeito::riser)) {
            const std::int64_t n = b - a;
            Audio ruido(2, n, sr);
            const Audio esq = sintese::ruido_branco(n, static_cast<std::uint64_t>(100 + idx * 2));
            const Audio dir = sintese::ruido_branco(n, static_cast<std::uint64_t>(101 + idx * 2));
            std::copy_n(esq.canal(0), n, ruido.canal(0));
            std::copy_n(dir.canal(0), n, ruido.canal(1));
            efeitos::LadderFilter filtro(efeitos::ModoLadder::HPF12, 300.0f, 0.2f);
            Audio varrido = efeitos::varrer_filtro(ruido, filtro, 300.0f, 7000.0f);
            if (crossoverDaSireneEDoRiser > 0.0) flags::tirarOSub(varrido, crossoverDaSireneEDoRiser, sr);
            const auto rampa = linspace(0.0, 1.0, n, true);
            for (std::int32_t c = 0; c < 2; ++c) {
                float *d = fx.canal(c) + a;
                const float *v = varrido.canal(c);
                for (std::int64_t i = 0; i < n; ++i) {
                    const float r = static_cast<float>(rampa[static_cast<std::size_t>(i)]);
                    d[i] += v[i] * ((r * r) * 0.15f);
                }
            }
        }
        // paleta 2 (F-PALETA-2, tarefa 46.8b): o downlifter e o prato reverso no fx, e a parada de fita no último tempo da base inteira (a
        // música, o fx e os buses de instrumento, como a pausa_antes_do_drop: a voz segue)
        if (contem(secao.fx, Efeito::downlifter)) flags::downlifter(fx, a, b, grade.amostra(inicio + 1) - a, idx, crossoverDaSireneEDoRiser, sr);
        if (contem(secao.fx, Efeito::pratoReverso)) flags::pratoReverso(fx, a, b, grade.amostra(inicio + 1) - a, idx, crossoverDaSireneEDoRiser, sr);
        if (contem(secao.fx, Efeito::paradaDeFita)) {
            const std::int64_t ultimoTempo = grade.amostra(inicio + secao.compassos - 0.25);
            for (Audio *alvo : comoMusica) flags::paradaDeFita(*alvo, ultimoTempo, b, sr);
            flags::paradaDeFita(fx, ultimoTempo, b, sr);
            for (Audio *bus : busesPausa) flags::paradaDeFita(*bus, ultimoTempo, b, sr);
        }
        if (breques) {
            // F-BREQUE-COM-CAUDA (tarefa 34.12): o breque do campo, ou o da pausa (1 tempo, com cauda). A música e o fx calam; os buses de
            // instrumento só calam no breque da pausa, como sem a flag, porque o campo é da flag e a Propriedade 28 prende os outros buses
            const auto &breque = idx < static_cast<int>(breques->size()) ? (*breques)[static_cast<std::size_t>(idx)] : std::nullopt;
            if (breque) {
                const std::int64_t corte = grade.amostra(inicio + secao.compassos - breque->tempos * 0.25);
                const std::int64_t tempo = (grade.amostra(inicio + 1) - a) / 4;
                const Audio cauda = breque->cauda ? flags::caudaDoBreque(*musicas.back(), corte, b, tempo, sr, reverbEstudio) : Audio();
                for (Audio *alvo : comoMusica) silenciar(*alvo, corte, b, sr);
                silenciar(fx, corte, b, sr);
                if (breque->daPausa) {
                    for (Audio *bus : busesPausa) silenciar(*bus, corte, b, sr);
                }
                if (breque->cauda) somar(fx, corte, cauda);
            }
        } else if (contem(secao.fx, Efeito::pausaAntesDoDrop)) {
            // breque: a base para e a voz segue (a anacruse da próxima frase puxa o drop)
            const std::int64_t ultimoTempo = grade.amostra(inicio + secao.compassos - 0.25);
            for (Audio *alvo : comoMusica) silenciar(*alvo, ultimoTempo, b, sr);
            silenciar(fx, ultimoTempo, b, sr);
            for (Audio *bus : busesPausa) silenciar(*bus, ultimoTempo, b, sr);
        }
        inicio += secao.compassos;
    }
}

}  // namespace remix
