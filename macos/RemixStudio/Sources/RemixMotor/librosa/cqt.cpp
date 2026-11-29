#include "librosa/cqt.hpp"

#include <algorithm>
#include <cmath>
#include <complex>
#include <limits>
#include <numbers>

#include "comum/audio.hpp"
#include "comum/erros.hpp"
#include "dsp/fft.hpp"
#include "dsp/reamostragem.hpp"
#include "dsp/stft.hpp"
#include "librosa/conversoes.hpp"
#include "librosa/fft64.hpp"

namespace remix::librosa {
namespace {

constexpr double LARGURA_DA_JANELA_HANN = 1.50018310546875;  // librosa.filters.WINDOW_BANDWIDTHS["hann"]

struct LinhaEsparsa {
    std::vector<std::uint32_t> indices;
    std::vector<std::complex<float>> valores;
};

// Frequências e alfa por bin (wavelet_lengths com gamma = 0).
struct Banco {
    std::vector<double> freqs, alfa;
};

Banco montar_banco(double fmin, int n_bins, int bpo) {
    Banco b;
    b.freqs.resize(static_cast<std::size_t>(n_bins));
    for (int j = 0; j < n_bins; ++j) {
        const double razao = std::pow(2.0, static_cast<double>(j % bpo) / bpo);
        b.freqs[static_cast<std::size_t>(j)] = (std::pow(2.0, static_cast<double>(j / bpo)) * razao) * fmin;
    }
    b.alfa.resize(b.freqs.size());
    const auto n = b.freqs.size();
    auto bpo_local = [&](std::size_t i) {
        const auto lf = [&](std::size_t k) { return std::log2(b.freqs[k]); };
        if (i == 0) return 1.0 / (lf(1) - lf(0));
        if (i == n - 1) return 1.0 / (lf(n - 1) - lf(n - 2));
        return 2.0 / (lf(i + 1) - lf(i - 1));
    };
    if (n_bins == 1) {
        const double r = std::pow(2.0, 1.0 / bpo);
        b.alfa[0] = (r * r - 1) / (r * r + 1);
    } else {
        for (std::size_t i = 0; i < n; ++i) {
            const double p = bpo_local(i);
            b.alfa[i] = (std::pow(2.0, 2.0 / p) - 1.0) / (std::pow(2.0, 2.0 / p) + 1.0);
        }
    }
    return b;
}

std::vector<double> comprimentos(const Banco &b, double sr, std::size_t de, std::size_t ate) {
    std::vector<double> l;
    for (std::size_t i = de; i < ate; ++i) l.push_back((1.0 / b.alfa[i]) * sr / b.freqs[i]);
    return l;
}

int fatores_de_dois(int x) {
    int n = 0;
    while (x > 0 && x % 2 == 0) {
        ++n;
        x /= 2;
    }
    return n;
}

// audio.resample(y, orig_sr=fator, target_sr=1, res_type="soxr_hq", scale=True): soxr, ajuste de tamanho e divisão por sqrt(razão).
std::vector<float> decimar(const std::vector<float> &y, int fator) {
    Audio a(1, static_cast<std::int64_t>(y.size()), static_cast<double>(fator));
    std::copy(y.begin(), y.end(), a.canal(0));
    const Audio r = dsp::reamostrar(a, 1.0);
    std::vector<float> saida(r.canal(0), r.canal(0) + r.amostras);
    const double raiz = std::sqrt(1.0 / static_cast<double>(fator));
    for (auto &v : saida) v = static_cast<float>(static_cast<double>(v) / raiz);
    return saida;
}

// __vqt_filter_fft: base de filtros da oitava no domínio da frequência, esparsa (quantil `sparsity`), já com sqrt(sr / my_sr).
std::vector<LinhaEsparsa> base_da_oitava(const Banco &b, std::size_t de, std::size_t ate, double my_sr, double sr, double sparsity,
                                         std::size_t &n_fft_saida) {
    const auto lens = comprimentos(b, my_sr, de, ate);
    const double maior = *std::max_element(lens.begin(), lens.end());
    const auto n_fft = static_cast<std::size_t>(std::pow(2.0, std::ceil(std::log2(maior))));
    n_fft_saida = n_fft;
    std::vector<LinhaEsparsa> linhas(ate - de);
    const double escala_taxa = std::sqrt(sr / my_sr);
    for (std::size_t k = 0; k < linhas.size(); ++k) {
        const double ilen = lens[k];
        const double freq = b.freqs[de + k];
        const double a = std::floor(-ilen / 2.0), z = std::floor(ilen / 2.0);
        const auto m = static_cast<std::size_t>(std::ceil(z - a));
        const auto janela = dsp::hann_periodica(m);
        std::vector<std::complex<double>> sig(m);
        double soma = 0.0;
        for (std::size_t i = 0; i < m; ++i) {
            const double ang = (a + static_cast<double>(i)) * 2.0 * std::numbers::pi * freq / my_sr;
            sig[i] = std::complex<double>(std::cos(ang), std::sin(ang)) * janela[i];
            soma += std::abs(sig[i]);
        }
        std::vector<Complexo64> base(n_fft, Complexo64(0, 0));
        const std::size_t esq = (n_fft - m) / 2;
        const double fator = ilen / static_cast<double>(n_fft);
        for (std::size_t i = 0; i < m; ++i) {
            const auto normal = sig[i] / soma;
            const std::complex<float> c32(static_cast<float>(normal.real()), static_cast<float>(normal.imag()));  // complex64
            base[esq + i] = Complexo64(static_cast<double>(c32.real()) * fator, static_cast<double>(c32.imag()) * fator);
        }
        fft64(base, false);
        const std::size_t bins = n_fft / 2 + 1;
        std::vector<float> mags(bins);
        std::vector<std::complex<float>> v(bins);
        double norma = 0.0;
        for (std::size_t i = 0; i < bins; ++i) {
            v[i] = {static_cast<float>(base[i].real()), static_cast<float>(base[i].imag())};
            mags[i] = std::abs(v[i]);
            norma += mags[i];
        }
        std::vector<float> ordenado = mags;
        std::sort(ordenado.begin(), ordenado.end());
        double acumulado = 0.0;
        std::size_t j = 0;
        for (; j < bins; ++j) {  // argmin(cumsum < quantil): a primeira posição em que a soma chega ao quantil (0 se nunca chegar)
            acumulado += static_cast<double>(ordenado[j]) / norma;
            if (!(acumulado < sparsity)) break;
        }
        if (j == bins) j = 0;
        const float limite = ordenado[j];
        for (std::size_t i = 0; i < bins; ++i) {
            if (mags[i] >= limite) {
                linhas[k].indices.push_back(static_cast<std::uint32_t>(i));
                linhas[k].valores.push_back(v[i] * static_cast<float>(escala_taxa));
            }
        }
    }
    return linhas;
}

double tuning_ou_estimado(const float *y, std::size_t n, double sr, int bpo, const std::optional<double> &tuning) {
    return tuning ? *tuning : estimate_tuning(y, n, sr, bpo);
}

}  // namespace

MatrizFloat cqt_magnitude(const float *y_in, std::size_t n_in, const OpcoesCqt &op) {
    const int bpo = op.bins_per_octave;
    const int n_octaves = static_cast<int>(std::ceil(static_cast<double>(op.n_bins) / bpo));
    const int n_filtros = std::min(bpo, op.n_bins);
    const double tuning = tuning_ou_estimado(y_in, n_in, op.sr, bpo, op.tuning);
    const double fmin = op.fmin.value_or(note_to_hz("C1")) * std::pow(2.0, tuning / bpo);
    const Banco banco = montar_banco(fmin, op.n_bins, bpo);

    const double nyquist = op.sr / 2.0;
    double corte = 0.0;
    for (std::size_t i = 0; i < banco.freqs.size(); ++i) {
        const double Q = 1.0 / banco.alfa[i];
        corte = std::max(corte, banco.freqs[i] * (1.0 + 0.5 * LARGURA_DA_JANELA_HANN / Q));
    }
    if (corte > nyquist) throw ErroDeEntrada("O banco de wavelets passaria da frequência de Nyquist; reduza o número de bins.");

    const int contagem1 = std::max(0, static_cast<int>(std::ceil(std::log2(nyquist / corte)) - 1) - 1);
    const int contagem2 = std::max(0, fatores_de_dois(op.hop_length) - n_octaves + 1);
    const int contagem = std::min(contagem1, contagem2);

    std::vector<float> y(y_in, y_in + n_in);
    double sr = op.sr;
    int hop = op.hop_length;
    if (contagem > 0) {
        const int fator = 1 << contagem;
        hop /= fator;
        if (n_in < static_cast<std::size_t>(fator)) throw ErroDeEntrada("Sinal curto demais para o CQT.");
        y = decimar(y, fator);
        sr = op.sr / fator;
    }

    std::vector<MatrizFloat> oitavas;
    std::vector<float> meu_y = y;
    double meu_sr = sr;
    int meu_hop = hop;
    for (int i = 0; i < n_octaves; ++i) {
        const auto total = static_cast<std::size_t>(op.n_bins);
        const std::size_t ate = total - static_cast<std::size_t>(n_filtros) * static_cast<std::size_t>(i);
        const std::size_t de = ate >= static_cast<std::size_t>(n_filtros) ? ate - static_cast<std::size_t>(n_filtros) : 0;
        std::size_t n_fft = 0;
        const auto base = base_da_oitava(banco, de, ate, meu_sr, sr, op.sparsity, n_fft);

        // stft com janela "ones", pad "constant", e o produto esparso da base: um quadro de cada vez
        const std::size_t lateral = n_fft / 2;
        const std::size_t quadros = 1 + meu_y.size() / static_cast<std::size_t>(meu_hop);
        MatrizFloat saida(base.size(), quadros);
        dsp::FFTReal fft(n_fft);
        std::vector<float> quadro(n_fft);
        std::vector<std::complex<float>> espectro(n_fft / 2 + 1);
        for (std::size_t t = 0; t < quadros; ++t) {
            for (std::size_t k = 0; k < n_fft; ++k) {
                const long pos = static_cast<long>(t * static_cast<std::size_t>(meu_hop) + k) - static_cast<long>(lateral);
                quadro[k] = (pos >= 0 && static_cast<std::size_t>(pos) < meu_y.size()) ? meu_y[static_cast<std::size_t>(pos)] : 0.0f;
            }
            fft.direta(quadro.data(), espectro.data());
            for (std::size_t k = 0; k < base.size(); ++k) {
                std::complex<double> acc(0, 0);
                for (std::size_t q = 0; q < base[k].indices.size(); ++q) {
                    acc += std::complex<double>(base[k].valores[q]) * std::complex<double>(espectro[base[k].indices[q]]);
                }
                saida.em(k, t) = static_cast<float>(std::abs(acc));
            }
        }
        oitavas.push_back(std::move(saida));

        if (i + 1 < n_octaves && meu_hop % 2 == 0) {
            meu_hop /= 2;
            meu_sr /= 2.0;
            meu_y = decimar(meu_y, 2);
        }
    }

    // __trim_stack e a divisão por sqrt(comprimento)
    std::size_t max_col = oitavas.front().colunas;
    for (const auto &o : oitavas) max_col = std::min(max_col, o.colunas);
    MatrizFloat V(static_cast<std::size_t>(op.n_bins), max_col);
    long fim = op.n_bins;
    for (const auto &o : oitavas) {
        const long n_oit = static_cast<long>(o.linhas);
        for (long k = 0; k < std::min(fim, n_oit); ++k) {
            const long destino = fim < n_oit ? k : fim - n_oit + k;
            const long origem = fim < n_oit ? n_oit - fim + k : k;
            for (std::size_t t = 0; t < max_col; ++t) V.em(static_cast<std::size_t>(destino), t) = o.em(static_cast<std::size_t>(origem), t);
        }
        fim -= n_oit;
    }
    const auto lens = comprimentos(banco, sr, 0, banco.freqs.size());
    for (std::size_t f = 0; f < V.linhas; ++f) {
        const double raiz = std::sqrt(lens[f]);
        for (std::size_t t = 0; t < V.colunas; ++t) V.em(f, t) = static_cast<float>(static_cast<double>(V.em(f, t)) / raiz);
    }
    return V;
}

MatrizFloat chroma_cqt(const float *y, std::size_t n, const OpcoesChromaCqt &op, double *tuning_usado) {
    if (op.bins_per_octave % op.n_chroma != 0) throw ErroDeEntrada("bins_per_octave precisa ser múltiplo de n_chroma.");
    const double tuning = tuning_ou_estimado(y, n, op.sr, op.bins_per_octave, op.tuning);
    if (tuning_usado) *tuning_usado = tuning;
    OpcoesCqt oc;
    oc.sr = op.sr;
    oc.hop_length = op.hop_length;
    oc.fmin = op.fmin;
    oc.n_bins = op.n_octaves * op.bins_per_octave;
    oc.bins_per_octave = op.bins_per_octave;
    oc.tuning = tuning;
    const MatrizFloat C = cqt_magnitude(y, n, oc);

    // cq_to_chroma(C.shape[0], bins_per_octave, n_chroma, fmin)
    const int n_input = static_cast<int>(C.linhas);
    const int n_merge = op.bins_per_octave / op.n_chroma;
    const double fmin = op.fmin.value_or(note_to_hz("C1"));
    const double midi_0 = std::fmod(std::fmod(hz_to_midi(fmin), 12.0) + 12.0, 12.0);
    const int rolagem = static_cast<int>(std::nearbyint(midi_0 * (op.n_chroma / 12.0)));
    std::vector<int> chroma_de_bin(static_cast<std::size_t>(n_input));  // cada bin vai para uma linha de croma
    for (int j = 0; j < n_input; ++j) {
        const int comprimento = op.n_chroma * n_merge;
        const int dentro = (j % comprimento + (n_merge / 2)) % comprimento;  // np.roll(-(n_merge // 2)) ao longo das colunas
        const int linha = dentro / n_merge;
        chroma_de_bin[static_cast<std::size_t>(j)] = ((linha + rolagem) % op.n_chroma + op.n_chroma) % op.n_chroma;
    }
    MatrizFloat saida(static_cast<std::size_t>(op.n_chroma), C.colunas);
    for (std::size_t t = 0; t < C.colunas; ++t) {
        std::vector<double> acc(static_cast<std::size_t>(op.n_chroma), 0.0);
        for (int j = 0; j < n_input; ++j) acc[static_cast<std::size_t>(chroma_de_bin[static_cast<std::size_t>(j)])] += C.em(static_cast<std::size_t>(j), t);
        double maximo = 0.0;
        for (double v : acc) maximo = std::max(maximo, std::abs(v));
        const bool dividir = op.normalizar && maximo >= std::numeric_limits<float>::min();
        for (int c = 0; c < op.n_chroma; ++c) {
            const float bruto = static_cast<float>(acc[static_cast<std::size_t>(c)]);
            saida.em(static_cast<std::size_t>(c), t) = dividir ? static_cast<float>(static_cast<double>(bruto) / maximo) : bruto;
        }
    }
    return saida;
}

double pitch_tuning(const std::vector<float> &frequencias, double resolution, int bins_per_octave) {
    std::vector<float> residuo;
    const float A440_16 = static_cast<float>(440.0 / 16.0);
    for (float f : frequencias) {
        if (!(f > 0)) continue;
        const float octs = std::log2(f / A440_16);
        float r = std::fmod(static_cast<float>(bins_per_octave) * octs, 1.0f);
        if (r < 0) r += 1.0f;  // np.mod tem o sinal do divisor
        if (r >= 0.5f) r -= 1.0f;
        residuo.push_back(r);
    }
    if (residuo.empty()) return 0.0;
    const auto n_bins = static_cast<std::size_t>(std::ceil(1.0 / resolution)) + 1;
    std::vector<double> bordas(n_bins);
    const double passo = 1.0 / static_cast<double>(n_bins - 1);
    for (std::size_t i = 0; i < n_bins; ++i) bordas[i] = static_cast<double>(i) * passo + (-0.5);
    bordas.back() = 0.5;
    std::vector<std::size_t> contagem(n_bins - 1, 0);
    for (float r : residuo) {
        const double v = r;
        if (v < bordas.front() || v > bordas.back()) continue;
        auto it = std::upper_bound(bordas.begin(), bordas.end(), v);
        std::size_t k = static_cast<std::size_t>(it - bordas.begin());
        k = k == 0 ? 0 : k - 1;
        if (k >= contagem.size()) k = contagem.size() - 1;  // a última caixa inclui a borda direita
        ++contagem[k];
    }
    const auto melhor = std::max_element(contagem.begin(), contagem.end()) - contagem.begin();
    return bordas[static_cast<std::size_t>(melhor)];
}

ResultadoPiptrack piptrack(const float *y, std::size_t n, double sr, int n_fft) {
    const auto D = dsp::stft(y, n, static_cast<std::size_t>(n_fft), static_cast<std::size_t>(n_fft / 4));
    const std::size_t F = D.frequencias, T = D.quadros;
    MatrizFloat S(F, T);
    for (std::size_t f = 0; f < F; ++f) for (std::size_t t = 0; t < T; ++t) S.em(f, t) = std::abs(D.em(f, t));
    const double fmin = 150.0, fmax = std::min(4000.0, sr / 2);
    const auto freqs = fft_frequencies(sr, n_fft);
    ResultadoPiptrack r{MatrizFloat(F, T), MatrizFloat(F, T)};
    std::vector<float> masc(F);
    for (std::size_t t = 0; t < T; ++t) {
        float maximo = 0.0f;
        for (std::size_t f = 0; f < F; ++f) maximo = std::max(maximo, S.em(f, t));
        const float ref = 0.1f * maximo;
        for (std::size_t f = 0; f < F; ++f) masc[f] = S.em(f, t) > ref ? S.em(f, t) : 0.0f;
        for (std::size_t f = 1; f + 1 < F; ++f) {
            const bool localmax = masc[f] > masc[f - 1] && masc[f] >= masc[f + 1];
            if (!(localmax && fmin <= freqs[f] && freqs[f] < fmax)) continue;
            const float a = S.em(f + 1, t) + S.em(f - 1, t) - 2 * S.em(f, t);
            const float b = (S.em(f + 1, t) - S.em(f - 1, t)) / 2;
            const float shift = std::abs(b) >= std::abs(a) ? 0.0f : -b / a;
            const float avg = (S.em(f + 1, t) - S.em(f - 1, t)) / 2;  // np.gradient interior
            r.pitches.em(f, t) = static_cast<float>((static_cast<double>(f) + static_cast<double>(shift)) * sr / n_fft);
            r.mags.em(f, t) = S.em(f, t) + 0.5f * avg * shift;
        }
    }
    return r;
}

double estimate_tuning(const float *y, std::size_t n, double sr, int bins_per_octave) {
    const auto p = piptrack(y, n, sr, 2048);
    std::vector<float> mags_validas;
    for (std::size_t i = 0; i < p.pitches.dados.size(); ++i) if (p.pitches.dados[i] > 0) mags_validas.push_back(p.mags.dados[i]);
    float limiar = 0.0f;
    if (!mags_validas.empty()) {
        std::sort(mags_validas.begin(), mags_validas.end());
        const std::size_t m = mags_validas.size();
        limiar = m % 2 ? mags_validas[m / 2] : (mags_validas[m / 2 - 1] + mags_validas[m / 2]) / 2.0f;
    }
    std::vector<float> escolhidas;
    for (std::size_t i = 0; i < p.pitches.dados.size(); ++i) if (p.pitches.dados[i] > 0 && p.mags.dados[i] >= limiar) escolhidas.push_back(p.pitches.dados[i]);
    return pitch_tuning(escolhidas, 0.01, bins_per_octave);
}

}  // namespace remix::librosa
