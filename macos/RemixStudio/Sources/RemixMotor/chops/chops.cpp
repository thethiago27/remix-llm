#include "chops/chops.hpp"

#include <algorithm>
#include <array>
#include <cmath>
#include <complex>
#include <cstddef>
#include <cstdint>
#include <cstring>
#include <vector>

#include "comum/erros.hpp"
#include "comum/numerico.hpp"
#include "dsp/fft.hpp"
#include "dsp/filtros.hpp"
#include "dsp/reamostragem.hpp"
#include "librosa/conversoes.hpp"
#include "librosa/onset.hpp"
#include "librosa/pyin.hpp"
#include "render/time_stretch.hpp"

namespace remix {
namespace {

constexpr std::array<int, 7> ESCALA_MAIOR = {0, 2, 4, 5, 7, 9, 11};
constexpr std::array<int, 7> ESCALA_MENOR = {0, 2, 3, 5, 7, 8, 10};

Audio copiarAudio(const Audio &origem) {
    Audio copia(origem.canais, origem.amostras, origem.taxa);
    if (origem.amostras > 0) {
        for (int32_t c = 0; c < origem.canais; ++c) {
            std::memcpy(copia.canal(c), origem.canal(c),
                        static_cast<std::size_t>(origem.amostras) * sizeof(float));
        }
    }
    return copia;
}

}  // namespace

DetalheFundamental fundamentalDetalhado(const float *trecho, std::size_t n, double sr, double f0) {
    DetalheFundamental det;
    det.fundamentalHz = f0;
    if (n == 0 || !(sr > 0.0) || !(f0 > 0.0)) return det;

    constexpr std::size_t N_FFT = 16384;
    const auto janela = dsp::hanning_simetrica(n);
    std::vector<float> buf(N_FFT, 0.0f);
    const std::size_t copiar = std::min(n, N_FFT);
    for (std::size_t i = 0; i < copiar; ++i) {
        buf[i] = static_cast<float>(static_cast<double>(trecho[i]) * janela[i]);
    }

    dsp::FFTReal fft(N_FFT);
    std::vector<std::complex<float>> spec(N_FFT / 2 + 1);
    fft.direta(buf.data(), spec.data());

    std::vector<double> espectro(spec.size());
    for (std::size_t k = 0; k < spec.size(); ++k) {
        espectro[k] = std::hypot(static_cast<double>(spec[k].real()), static_cast<double>(spec[k].imag()));
    }
    const auto freqs = librosa::fft_frequencies(sr, static_cast<int>(N_FFT));
    const double nyquist = sr * 0.48;

    auto amplitude = [&](double f) -> double {
        const double tol = std::min(f * 0.03, 25.0);
        const double lo = f - tol;
        const double hi = f + tol;
        double mx = 0.0;
        for (std::size_t k = 0; k < freqs.size(); ++k) {
            if (freqs[k] > lo && freqs[k] < hi) {
                if (espectro[k] > mx) mx = espectro[k];
            }
        }
        return mx;
    };

    const std::array<double, 3> candidatos = {f0 / 2.0, f0, f0 * 2.0};
    for (double cand : candidatos) {
        CandidatoFundamental item;
        item.candidatoHz = cand;
        if (!(60.0 < cand && cand < 1500.0)) {
            item.descartado = true;
            det.candidatos.push_back(item);
            continue;
        }
        std::vector<double> imp_f, par_f;
        for (int k : {1, 3, 5, 7}) {
            if (cand * k < nyquist) imp_f.push_back(cand * k);
        }
        for (int k : {2, 4, 6, 8}) {
            if (cand * k < nyquist) par_f.push_back(cand * k);
        }
        if (imp_f.empty() || par_f.empty()) {
            item.descartado = true;
            det.candidatos.push_back(item);
            continue;
        }
        double soma_imp = 0.0, soma_par = 0.0;
        for (double f : imp_f) soma_imp += amplitude(f);
        for (double f : par_f) soma_par += amplitude(f);
        item.impares = soma_imp / static_cast<double>(imp_f.size());
        item.pares = soma_par / static_cast<double>(par_f.size());
        item.aceito = (item.impares > 0.25 * item.pares);
        det.candidatos.push_back(item);
        if (item.aceito) {
            det.fundamentalHz = cand;
            return det;
        }
    }
    return det;
}

double fundamental(const float *trecho, std::size_t n, double sr, double f0) {
    return fundamentalDetalhado(trecho, n, sr, f0).fundamentalHz;
}

const Silaba &escolherSilabaPorZona(const std::vector<Silaba> &silabas, int alvoMidi, int transpor) {
    if (silabas.empty()) throw ErroDeEntrada("escolherSilabaPorZona: lista de sílabas vazia.");
    const double objetivo = static_cast<double>(alvoMidi + transpor);
    std::size_t melhor = 0;
    double menorDist = std::abs(objetivo - silabas[0].midi);
    for (std::size_t i = 1; i < silabas.size(); ++i) {
        const double dist = std::abs(objetivo - silabas[i].midi);
        if (dist < menorDist) {
            menorDist = dist;
            melhor = i;
        }
    }
    return silabas[melhor];
}

double ajusteDeAfinacao(const Silaba &silaba, int alvoMidi, int transpor, double limiteSemitons) {
    return std::clamp(static_cast<double>(alvoMidi + transpor) - silaba.midi, -limiteSemitons, limiteSemitons);
}

std::int64_t duracaoMaximaDoChop(const Grade &grade, int compasso, int passo, std::int64_t proxima) {
    const std::int64_t a = grade.passo(compasso, passo);
    const std::int64_t colcheia = grade.passo(compasso, passo + 2) - a;
    return std::min(proxima - a, colcheia);
}

BancoDeSilabas::BancoDeSilabas(const Audio &vocal, double sr, const Analise &analise, const F0VocalNeural *f0Neural)
    : tonalidade(analise.tonalidade), vocal_(vocal), sr_(sr), analise_(analise), f0Neural_(f0Neural) {
    if (vocal_.canais <= 0) throw ErroDeEntrada("BancoDeSilabas: stem vocal sem canais.");
    if (!(sr_ > 0.0)) throw ErroDeEntrada("BancoDeSilabas: taxa de amostragem inválida.");
}

const std::vector<Silaba> &BancoDeSilabas::candidatas(const Secao &fonte) {
    auto it = porFonte_.find(fonte.id);
    if (it == porFonte_.end()) {
        it = porFonte_.emplace(fonte.id, extrair(fonte)).first;
    }
    return it->second;
}

std::vector<Silaba> BancoDeSilabas::silabas(const Secao &fonte, int quantas) {
    const auto &todas = candidatas(fonte);
    if (quantas <= 0) return {};
    const std::size_t limite = std::min(todas.size(), static_cast<std::size_t>(quantas));
    return std::vector<Silaba>(todas.begin(), todas.begin() + static_cast<std::ptrdiff_t>(limite));
}

int BancoDeSilabas::notaBase(const std::vector<Silaba> &silabas) const {
    if (silabas.empty()) throw ErroDeEntrada("notaBase: lista de sílabas vazia.");
    std::vector<double> midis;
    midis.reserve(silabas.size());
    for (const auto &s : silabas) midis.push_back(s.midi);
    const double med = mediana(midis);
    const int tonica = tonalidade.tonica;
    return tonica + 12 * static_cast<int>(arredondar_par((med - 6.0 - static_cast<double>(tonica)) / 12.0));
}

int BancoDeSilabas::alvo(int base, int grau, const std::array<int, 7> *escalaDasFlags) const {
    const auto &escala = escalaDasFlags ? *escalaDasFlags : ((tonalidade.modo == Modo::maior) ? ESCALA_MAIOR : ESCALA_MENOR);
    const int idx = grau - 1;
    int q = idx / 7;
    int r = idx % 7;
    if (r < 0) {
        r += 7;
        --q;
    }
    return base + escala[static_cast<std::size_t>(r)] + 12 * q;
}

Audio BancoDeSilabas::tocar(const Silaba &silaba, int alvoMidi, std::int64_t duracao, int transpor, double limiteSemitons,
                            double desvioSemitons) {
    if (duracao <= 0) return Audio(2, 0, sr_);

    const double ajuste = ajusteDeAfinacao(silaba, alvoMidi, transpor, limiteSemitons) + desvioSemitons;
    const ChaveCache chave{
        silaba.inicio,
        silaba.fim,
        silaba.midi,
        silaba.instabilidade,
        silaba.nivelDb,
        static_cast<int>(arredondar_par(ajuste * 100.0)),
        duracao,
    };

    if (const auto it = cache_.find(chave); it != cache_.end()) {
        return copiarAudio(it->second);
    }

    const std::int64_t inicio = std::clamp<std::int64_t>(silaba.inicio, 0, vocal_.amostras);
    const std::int64_t compSilaba = std::max<std::int64_t>(0, silaba.fim - silaba.inicio);
    const std::int64_t fim = std::clamp<std::int64_t>(inicio + std::min(compSilaba, duracao), inicio, vocal_.amostras);
    const std::int64_t nTrecho = fim - inicio;

    if (nTrecho < 16) {
        Audio silencio(2, duracao, sr_);
        cache_.emplace(chave, copiarAudio(silencio));
        return silencio;
    }

    // Passa-alta de 4ª ordem em 0.75 * midi_to_hz(silaba.midi) (limitado a 0.45 * sr)
    const double corte = std::min(0.75 * librosa::midi_to_hz(silaba.midi), sr_ * 0.45);
    const auto sos = dsp::butter(4, {corte}, "highpass", sr_);

    Audio filtrado(2, nTrecho, sr_);
    std::vector<double> buf(static_cast<std::size_t>(nTrecho));
    for (int32_t c = 0; c < 2; ++c) {
        const float *src = vocal_.canal(c < vocal_.canais ? c : 0) + inicio;
        for (std::int64_t i = 0; i < nTrecho; ++i) buf[static_cast<std::size_t>(i)] = static_cast<double>(src[i]);
        const auto filt = dsp::sosfiltfilt(sos, buf.data(), buf.size());
        float *dst = filtrado.canal(c);
        for (std::int64_t i = 0; i < nTrecho; ++i) dst[i] = static_cast<float>(filt[static_cast<std::size_t>(i)]);
    }

    // Afinação com Rubber Band preservando formantes (stretch_factor=1.0)
    const Audio afinado = afinarComFormantes(filtrado, sr_, ajuste);

    Audio saida(2, duracao, sr_);
    const std::int64_t n = std::min<std::int64_t>(afinado.amostras, duracao);
    for (int32_t c = 0; c < 2; ++c) {
        if (n > 0) {
            std::memcpy(saida.canal(c), afinado.canal(c), static_cast<std::size_t>(n) * sizeof(float));
        }
    }

    const std::int64_t ataque = std::min<std::int64_t>(static_cast<std::int64_t>(0.004 * sr_), n / 2);
    const std::int64_t soltura = std::min<std::int64_t>(static_cast<std::int64_t>(0.03 * sr_), n / 3);
    if (ataque > 0) {
        const auto rampa = linspace(0.0, 1.0, ataque, true);
        for (int32_t c = 0; c < 2; ++c) {
            float *ch = saida.canal(c);
            for (std::int64_t i = 0; i < ataque; ++i) ch[i] *= static_cast<float>(rampa[static_cast<std::size_t>(i)]);
        }
    }
    if (soltura > 0) {
        const auto rampa = linspace(1.0, 0.0, soltura, true);
        for (int32_t c = 0; c < 2; ++c) {
            float *ch = saida.canal(c);
            for (std::int64_t i = 0; i < soltura; ++i) {
                ch[n - soltura + i] *= static_cast<float>(rampa[static_cast<std::size_t>(i)]);
            }
        }
    }

    cache_.emplace(chave, copiarAudio(saida));
    return saida;
}

std::vector<Silaba> BancoDeSilabas::extrair(const Secao &fonte) const {
    const auto &inicios = analise_.iniciosCompasso;
    if (fonte.compassoInicio < 0 || fonte.compassos <= 0 ||
        static_cast<std::size_t>(fonte.compassoInicio + fonte.compassos) >= inicios.size()) {
        return {};
    }

    const std::int64_t a = std::clamp<std::int64_t>(
        static_cast<std::int64_t>(inicios[static_cast<std::size_t>(fonte.compassoInicio)] * sr_), 0, vocal_.amostras);
    const std::int64_t b = std::clamp<std::int64_t>(
        static_cast<std::int64_t>(inicios[static_cast<std::size_t>(fonte.compassoInicio + fonte.compassos)] * sr_),
        a, vocal_.amostras);
    if (b - a < static_cast<std::int64_t>(0.08 * sr_)) return {};

    // Fatia o trecho da seção e converte para mono a 22.050 Hz (média dos canais antes de reamostrar, igual a chops.py)
    Audio fatia(vocal_.canais, b - a, sr_);
    for (int32_t c = 0; c < vocal_.canais; ++c) {
        std::memcpy(fatia.canal(c), vocal_.canal(c) + a, static_cast<std::size_t>(b - a) * sizeof(float));
    }
    const Audio monoAudio = dsp::converter(fatia, static_cast<double>(CHOPS_SR_ANALISE), 1);
    const std::size_t nMono = static_cast<std::size_t>(monoAudio.amostras);
    if (nMono == 0) return {};
    const float *mono = monoAudio.canal(0);

    float picoAbs = 0.0f;
    for (std::size_t i = 0; i < nMono; ++i) {
        const float v = std::abs(mono[i]);
        if (v > picoAbs) picoAbs = v;
    }
    if (picoAbs < 1e-6f) return {};

    // Envelope, picos e ataques (hop=256)
    librosa::OpcoesOnsetStrength opOnset;
    opOnset.sr = static_cast<double>(CHOPS_SR_ANALISE);
    opOnset.hop_length = 256;
    const auto envelope = librosa::onset_strength(mono, nMono, opOnset);

    librosa::OpcoesOnsetDetect opDet;
    opDet.sr = static_cast<double>(CHOPS_SR_ANALISE);
    opDet.hop_length = 256;
    const auto picos = librosa::onset_detect(envelope, opDet);
    if (picos.empty()) return {};

    const auto backtracked = librosa::onset_backtrack(picos, envelope);
    const auto ataques = librosa::frames_to_samples(backtracked, 256);

    std::vector<float> absMono(nMono);
    for (std::size_t i = 0; i < nMono; ++i) absMono[i] = std::abs(mono[i]);
    const double referencia = static_cast<double>(percentil(std::move(absMono), 99.0)) + 1e-9;

    // pYIN em passagem única na seção inteira (fmin=70, fmax=900, frame_length=1024, hop_length=128)
    constexpr int HOP_PYIN = 128;
    librosa::OpcoesPyin opPyin;
    opPyin.fmin = 70.0;
    opPyin.fmax = 900.0;
    opPyin.sr = static_cast<double>(CHOPS_SR_ANALISE);
    opPyin.frame_length = 1024;
    opPyin.hop_length = HOP_PYIN;
    const auto resPyin = f0Neural_ ? librosa::ResultadoPyin{} : librosa::pyin(mono, nMono, opPyin);

    const bool usarNeural = f0Neural_ != nullptr;
    const std::int64_t durMin = static_cast<std::int64_t>((usarNeural ? 0.065 : 0.08) * CHOPS_SR_ANALISE);
    const std::int64_t durMax = static_cast<std::int64_t>(0.3 * CHOPS_SR_ANALISE);
    const double escala = sr_ / static_cast<double>(CHOPS_SR_ANALISE);
    const double tSecao = inicios[static_cast<std::size_t>(fonte.compassoInicio)];
    const double fpsNeural = usarNeural ? (f0Neural_->taxaHz / static_cast<double>(f0Neural_->hopAmostras)) : 0.0;
    const std::int64_t nQuadrosNeural =
        usarNeural ? static_cast<std::int64_t>(std::min(f0Neural_->f0Hz.size(), f0Neural_->confianca.size())) : 0;

    std::vector<Silaba> candidatas;
    for (std::size_t idx = 0; idx < ataques.size(); ++idx) {
        const std::int64_t inicio = ataques[idx];
        const std::int64_t proximo = (idx + 1 < ataques.size()) ? ataques[idx + 1] : static_cast<std::int64_t>(nMono);
        const std::int64_t duracao = std::min(proximo - inicio, durMax);
        if (duracao < durMin) continue;

        std::vector<double> f0Validas;
        double confMediana = 0.0;
        if (usarNeural) {
            const double tIni = tSecao + static_cast<double>(inicio) / static_cast<double>(CHOPS_SR_ANALISE);
            const double tFim = tSecao + static_cast<double>(inicio + duracao) / static_cast<double>(CHOPS_SR_ANALISE);
            const std::int64_t qIni = std::clamp<std::int64_t>(static_cast<std::int64_t>(std::floor(tIni * fpsNeural)), 0, nQuadrosNeural);
            const std::int64_t qFim = std::clamp<std::int64_t>(
                std::max<std::int64_t>(qIni + 1, static_cast<std::int64_t>(std::ceil(tFim * fpsNeural))), qIni, nQuadrosNeural);
            if (qFim <= qIni) continue;
            std::vector<double> confValidas;
            for (std::int64_t q = qIni; q < qFim; ++q) {
                const std::size_t uq = static_cast<std::size_t>(q);
                const double f0 = f0Neural_->f0Hz[uq];
                const double conf = f0Neural_->confianca[uq];
                if (conf >= 0.65 && std::isfinite(f0) && f0 >= 65.0 && f0 <= 1200.0) {
                    f0Validas.push_back(f0);
                    confValidas.push_back(conf);
                }
            }
            const double fracaoValida = static_cast<double>(f0Validas.size()) / static_cast<double>(qFim - qIni);
            if (fracaoValida < 0.55) continue;
            confMediana = mediana(confValidas);
        } else {
            const std::int64_t fIni = librosa::samples_to_frames(inicio, HOP_PYIN);
            const std::int64_t fFim = std::max(fIni + 1, librosa::samples_to_frames(inicio + duracao, HOP_PYIN));
            const std::int64_t nQuadros = static_cast<std::int64_t>(resPyin.f0.size());
            const std::int64_t qIni = std::clamp<std::int64_t>(fIni, 0, nQuadros);
            const std::int64_t qFim = std::clamp<std::int64_t>(fFim, qIni, nQuadros);
            if (qFim <= qIni) continue;

            for (std::int64_t q = qIni; q < qFim; ++q) {
                const std::size_t uq = static_cast<std::size_t>(q);
                if (resPyin.voiced_flag[uq] && std::isfinite(resPyin.f0[uq])) {
                    f0Validas.push_back(resPyin.f0[uq]);
                }
            }
            const double fracaoValida = static_cast<double>(f0Validas.size()) / static_cast<double>(qFim - qIni);
            if (fracaoValida < 0.6) continue;
        }

        std::vector<double> notas(f0Validas.size());
        for (std::size_t i = 0; i < f0Validas.size(); ++i) notas[i] = librosa::hz_to_midi(f0Validas[i]);

        const double mediaNotas = media(notas.data(), static_cast<std::int64_t>(notas.size()));
        std::vector<double> desv2(notas.size());
        for (std::size_t i = 0; i < notas.size(); ++i) {
            const double d = notas[i] - mediaNotas;
            desv2[i] = d * d;
        }
        const double instabilidade = std::sqrt(media(desv2.data(), static_cast<std::int64_t>(desv2.size())));
        if (instabilidade > 0.6) continue;

        const double medido = mediana(f0Validas);
        const float *trecho = mono + inicio;
        if (!usarNeural || confMediana < 0.85) {
            const double fund = fundamental(trecho, static_cast<std::size_t>(duracao),
                                            static_cast<double>(CHOPS_SR_ANALISE), medido);
            const double corr = 12.0 * std::log2(fund / medido);
            for (double &v : notas) v += corr;
        }

        std::vector<float> sq(static_cast<std::size_t>(duracao));
        for (std::int64_t i = 0; i < duracao; ++i) sq[static_cast<std::size_t>(i)] = trecho[i] * trecho[i];
        const float rmsF32 = std::sqrt(media(sq.data(), duracao));
        const double nivel = 20.0 * std::log10(static_cast<double>(rmsF32) / referencia + 1e-9);

        Silaba s;
        s.inicio = a + static_cast<std::int64_t>(static_cast<double>(inicio) * escala);
        s.fim = a + static_cast<std::int64_t>(static_cast<double>(inicio + duracao) * escala);
        s.midi = mediana(notas);
        s.instabilidade = instabilidade;
        s.nivelDb = nivel;
        candidatas.push_back(s);
    }

    std::stable_sort(candidatas.begin(), candidatas.end(), [](const Silaba &x, const Silaba &y) {
        return (x.nivelDb - 8.0 * x.instabilidade) > (y.nivelDb - 8.0 * y.instabilidade);
    });
    return candidatas;
}

}  // namespace remix
