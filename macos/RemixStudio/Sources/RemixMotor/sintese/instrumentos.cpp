#include "sintese/instrumentos.hpp"

#include <algorithm>
#include <cmath>
#include <cstdlib>
#include <utility>

#include "comum/erros.hpp"
#include "comum/numerico.hpp"
#include "comum/pcg64.hpp"
#include "dsp/filtros.hpp"

// Cada expressão segue a ordem de avaliação do Python e do NumPy (esquerda para a direita, `2 * np.pi` antes do resto) e o
// projeto compila com -ffp-contract=off, então os produtos e somas arredondam como os do NumPy.

namespace remix::sintese {
namespace {

constexpr double PI = 3.141592653589793238462643383279502884;
using Vetor = std::vector<double>;
using Estereo = std::array<Vetor, 2>;

std::size_t tamanho(std::int64_t n) { return static_cast<std::size_t>(std::max<std::int64_t>(n, 0)); }

Vetor tempo(std::int64_t n, double sr) {  // np.arange(n) / sr (o mesmo que np.arange(n, dtype=np.float64) / sr)
    Vetor t(tamanho(n));
    for (std::size_t i = 0; i < t.size(); ++i) t[i] = static_cast<double>(i) / sr;
    return t;
}

Vetor normais(std::uint64_t semente, std::size_t n) {  // np.random.default_rng(semente).standard_normal(n)
    Pcg64 rng(semente);
    Vetor v(n);
    for (auto &x : v) x = rng.standard_normal();
    return v;
}

Vetor soma_acumulada(const Vetor &a) {  // np.cumsum: soma sequencial
    Vetor r(a.size());
    double acumulado = 0.0;
    for (std::size_t i = 0; i < a.size(); ++i) {
        acumulado += a[i];
        r[i] = acumulado;
    }
    return r;
}

double pico_absoluto(const Vetor &x) {  // np.abs(x).max()
    double pico = 0.0;
    for (double v : x) pico = std::max(pico, std::fabs(v));
    return pico;
}

void rampa_final(Vetor &x, std::int64_t r) {  // x[-r:] *= np.linspace(1, 0, r)
    const auto rampa = linspace(1.0, 0.0, r);
    const std::size_t inicio = x.size() - static_cast<std::size_t>(r);
    for (std::size_t i = 0; i < rampa.size(); ++i) x[inicio + i] *= rampa[i];
}

double hz(double midi) { return 440.0 * std::pow(2.0, (midi - 69) / 12); }

// _envelope: ataque linear, decaimento exponencial até a sustentação e soltura linear nas últimas amostras.
Vetor envelope(std::int64_t n, double sr, double ataque, double decaimento, double sustentacao, double soltura) {
    Vetor env(tamanho(n));
    const double divisor_ataque = std::max(ataque, 1e-6), divisor_decaimento = std::max(decaimento, 1e-6);
    for (std::size_t i = 0; i < env.size(); ++i) {
        const double t = static_cast<double>(i) / sr;
        // np.where calcula os dois ramos e escolhe um por amostra; calcular só o escolhido dá o mesmo valor
        env[i] = t < ataque ? t / divisor_ataque : sustentacao + (1 - sustentacao) * std::exp(-(t - ataque) / divisor_decaimento);
    }
    const std::int64_t r = std::min<std::int64_t>(truncar(soltura * sr), n / 2);
    if (r) rampa_final(env, r);
    return env;
}

// _serra: dente de serra com PolyBLEP nas duas pontas do ciclo.
Vetor serra(double freq, std::int64_t n, double sr, double fase) {
    const double passo = freq / sr;
    const double limite = 1 - passo;
    Vetor onda(tamanho(n));
    for (std::size_t i = 0; i < onda.size(); ++i) {
        // (fase + passo * np.arange(1, n + 1)) % 1.0: com operandos positivos, o np.remainder é o fmod (exato)
        const double t = std::fmod(fase + passo * static_cast<double>(i + 1), 1.0);
        double o = 2 * t - 1;
        if (t < passo) {  // onda[inicio] -= x + x - x * x - 1
            const double x = t / passo;
            o -= x + x - x * x - 1;
        }
        if (t > limite) {  // onda[fim] -= x * x + x + x + 1, depois da correção do início, como no Python
            const double x = (t - 1) / passo;
            o -= x * x + x + x + 1;
        }
        onda[i] = o;
    }
    return onda;
}

// _supersaw: 7 serras desafinadas, abertas no estéreo, com a fase inicial de cada uma tirada do PCG64.
Estereo supersaw(double midi, std::int64_t n, double sr, int indice) {
    Pcg64 rng(static_cast<std::uint64_t>(1000 + truncar(midi * 10) + indice));
    constexpr int desafinacoes[] = {-24, -14, -6, 0, 6, 14, 24};  // cents
    constexpr int vozes = 7;
    Vetor esquerda(tamanho(n), 0.0), direita(tamanho(n), 0.0);
    for (int v = 0; v < vozes; ++v) {
        const double freq = hz(midi) * std::pow(2.0, static_cast<double>(desafinacoes[v]) / 1200);
        const auto onda = serra(freq, n, sr, rng.random());  // um random() por voz, na ordem das vozes
        const double lado = static_cast<double>(v - 3) / 3;  // -1 (esquerda) … +1 (direita)
        const double ganho_esquerda = 1 - 0.6 * std::max(lado, 0.0), ganho_direita = 1 + 0.6 * std::min(lado, 0.0);
        for (std::size_t i = 0; i < onda.size(); ++i) {
            esquerda[i] += onda[i] * ganho_esquerda;
            direita[i] += onda[i] * ganho_direita;
        }
    }
    const double raiz = std::sqrt(static_cast<double>(vozes));  // np.sqrt(len(desafinacoes))
    const auto sos = dsp::butter(2, {7000.0}, "lowpass", sr);
    const auto env = envelope(n, sr, 0.008, 0.25, 0.75, 0.06);
    Estereo saida;
    Vetor *canais[2] = {&esquerda, &direita};
    for (std::size_t c = 0; c < 2; ++c) {
        Vetor &canal = *canais[c];
        for (auto &x : canal) x = x / raiz;
        saida[c] = dsp::sosfilt(sos, canal.data(), canal.size());  // sosfilt(..., axis=1): cada canal com estado zero
        for (std::size_t i = 0; i < env.size(); ++i) saida[c][i] = saida[c][i] * env[i];
    }
    return saida;
}

// _pluck: série de harmônicos em que o agudo apaga antes, um lado desafinado para cada canal.
Estereo pluck(double midi, std::int64_t n, double sr, int /*indice*/) {
    const auto t = tempo(n, sr);
    const double f0 = hz(midi);
    Estereo som{Vetor(t.size(), 0.0), Vetor(t.size(), 0.0)};
    constexpr std::pair<std::size_t, int> lados[] = {{0, -7}, {1, 7}};
    for (const auto &[lado, cents] : lados) {
        const double f = f0 * std::pow(2.0, static_cast<double>(cents) / 1200);
        const std::int64_t n_harm = truncar(std::min(9000.0, sr * 0.45) / f);
        if (n_harm < 1) continue;
        const double omega = 2 * PI * f;  // 2 * np.pi * f, depois * k e só então * t
        Vetor &saida = som[lado];
        for (std::size_t i = 0; i < t.size(); ++i) {
            // np.sum(..., axis=0) de uma matriz (harmônicos, amostras) em ordem C: soma sequencial em k a partir do 0
            double acumulado = 0.0;
            for (std::int64_t h = 1; h <= n_harm; ++h) {
                const double k = static_cast<double>(h);
                acumulado += std::sin(omega * k * t[i]) / k * std::exp(-t[i] * (4.0 + 9.0 * k));
            }
            saida[i] = acumulado;
        }
    }
    const auto env = envelope(n, sr, 0.002, 0.3, 0.0, 0.03);
    for (auto &canal : som)
        for (std::size_t i = 0; i < canal.size(); ++i) canal[i] = canal[i] * env[i] * 1.3;
    return som;
}

// _piano: parciais levemente inarmônicas, três cordas por nota e o martelo de ruído filtrado.
Estereo piano(double midi, std::int64_t n, double sr, int indice) {
    const auto t = tempo(n, sr);
    const double f0 = hz(midi);
    constexpr double inarmonicidade = 0.0004;
    Vetor som(t.size(), 0.0);
    const double limite_hz = std::min(10000.0, sr * 0.45);
    for (double cents : {-1.5, 0.0, 1.5}) {  // três cordas por nota
        const double f = f0 * std::pow(2.0, cents / 1200);
        const std::int64_t n_harm = std::min<std::int64_t>(24, truncar(limite_hz / f));
        if (n_harm < 1) continue;
        // As colunas (harmônicos, 1) do NumPy: 2 * np.pi * fk, k ** 1.2 e 0.9 + 0.45 * k
        Vetor omega(static_cast<std::size_t>(n_harm)), divisor(omega.size()), taxa(omega.size());
        for (std::size_t h = 0; h < omega.size(); ++h) {
            const double k = static_cast<double>(h + 1);
            const double fk = k * f * std::sqrt(1.0 + inarmonicidade * k * k);
            omega[h] = 2 * PI * fk;
            divisor[h] = std::pow(k, 1.2);
            taxa[h] = 0.9 + 0.45 * k;
        }
        for (std::size_t i = 0; i < t.size(); ++i) {
            double acumulado = 0.0;  // np.sum(..., axis=0): sequencial em k
            for (std::size_t h = 0; h < omega.size(); ++h) acumulado += std::sin(omega[h] * t[i]) / divisor[h] * std::exp(-t[i] * taxa[h]);
            som[i] += acumulado;
        }
    }
    // seed_martelo = 7 + abs(int(round(midi * 10))) + indice * 31: round do Python arredonda o meio para o par
    const std::int64_t semente = 7 + std::llabs(truncar(arredondar_par(midi * 10))) + static_cast<std::int64_t>(indice) * 31;
    auto martelo = normais(static_cast<std::uint64_t>(semente), t.size());
    martelo = dsp::sosfilt(dsp::butter(2, {1500.0, 5000.0}, "bandpass", sr), martelo.data(), martelo.size());
    const auto env = envelope(n, sr, 0.002, 10.0, 1.0, 0.08);
    for (std::size_t i = 0; i < som.size(); ++i) {
        const double golpe = martelo[i] * std::exp(-t[i] / 0.004) * 0.3;
        som[i] = (som[i] / 3 + golpe) * env[i];
    }
    const double lado = std::clamp((midi - 60) / 24, -1.0, 1.0);  // graves à esquerda, agudos à direita, como num piano
    const double ganho_esquerda = 1 - 0.3 * std::max(lado, 0.0), ganho_direita = 1 + 0.3 * std::min(lado, 0.0);
    Estereo saida{Vetor(som.size()), Vetor(som.size())};
    for (std::size_t i = 0; i < som.size(); ++i) {
        saida[0][i] = som[i] * ganho_esquerda * 0.9;
        saida[1][i] = som[i] * ganho_direita * 0.9;
    }
    return saida;
}

// _orgao: órgão de house dos anos 90, com a percussão nos harmônicos 2 e 3 e saturação suave.
Estereo orgao(double midi, std::int64_t n, double sr, int /*indice*/) {
    const auto t = tempo(n, sr);
    const double f0 = hz(midi);
    constexpr std::pair<int, double> harmonicos[] = {{1, 1.0}, {2, 0.8}, {3, 0.55}, {4, 0.35}, {6, 0.2}, {8, 0.12}};
    const auto env = envelope(n, sr, 0.003, 0.15, 0.6, 0.04);
    Estereo canais;
    std::size_t c = 0;
    for (double cents : {-4.0, 4.0}) {  // leve abertura estéreo (chorus/rotary)
        const double f = f0 * std::pow(2.0, cents / 1200);
        Vetor som(t.size(), 0.0);
        for (const auto &[k, amp] : harmonicos) {
            if (f * k >= sr * 0.45) continue;
            const bool percute = k == 2 || k == 3;  // o "clique" do órgão de house
            const double omega = 2 * PI * f * k;
            for (std::size_t i = 0; i < som.size(); ++i) {
                // percussao = 1 + (1.5 * np.exp(-t / 0.06) if k in (2, 3) else 0); amp * 1 == amp, exato
                const double percussao = percute ? 1 + 1.5 * std::exp(-t[i] / 0.06) : 1.0;
                som[i] += amp * percussao * std::sin(omega * t[i]);
            }
        }
        Vetor &canal = canais[c++];
        canal.resize(som.size());
        for (std::size_t i = 0; i < som.size(); ++i) canal[i] = std::tanh(0.6 * som[i]) * env[i] * 0.8;  // np.stack(canais) * 0.8
    }
    return canais;
}

using Gerador = Estereo (*)(double midi, std::int64_t n, double sr, int indice);

Gerador gerador_de(const std::string &instrumento) {
    if (instrumento == "supersaw") return supersaw;
    if (instrumento == "pluck") return pluck;
    if (instrumento == "piano") return piano;
    if (instrumento == "orgao") return orgao;
    throw ErroDeEntrada("tocar: instrumento '" + instrumento + "' desconhecido (use supersaw, pluck, piano ou orgao).");
}

}  // namespace

Audio tocar(const std::string &instrumento, const std::vector<double> &notas, std::int64_t n, double sr) {
    if (notas.empty() || n <= 0) return Audio(2, std::max<std::int64_t>(n, 0), sr);
    const Gerador gerador = gerador_de(instrumento);
    // sum(gerador(nota, n, sr, i) for i, nota in enumerate(notas)): começa no 0 e soma as notas na ordem
    Estereo saida{Vetor(tamanho(n), 0.0), Vetor(tamanho(n), 0.0)};
    for (std::size_t i = 0; i < notas.size(); ++i) {
        const auto som = gerador(notas[i], n, sr, static_cast<int>(i));
        for (std::size_t c = 0; c < 2; ++c)
            for (std::size_t k = 0; k < saida[c].size(); ++k) saida[c][k] += som[c][k];
    }
    const double divisor = std::max(1.0, std::sqrt(static_cast<double>(notas.size())));
    Audio a(2, n, sr);
    for (std::size_t c = 0; c < 2; ++c) {
        float *destino = a.canal(static_cast<std::int32_t>(c));
        for (std::size_t k = 0; k < saida[c].size(); ++k) destino[k] = static_cast<float>(saida[c][k] / divisor);
    }
    return a;
}

Audio nota_slap(int midi, std::int64_t n, double sr, double desvioSemitons) {
    if (n <= 0) return Audio(1, 0, sr);
    const auto t = tempo(n, sr);
    const double f0 = hz(static_cast<double>(midi) + desvioSemitons);
    Vetor frequencia(t.size());  // puxada de meio tom para cima no ataque
    for (std::size_t i = 0; i < t.size(); ++i) frequencia[i] = f0 * std::pow(2.0, -0.5 * std::exp(-t[i] / 0.02) / 12);
    const auto acumulada = soma_acumulada(frequencia);
    const auto env = envelope(n, sr, 0.002, 0.18, 0.35, 0.02);
    Vetor som(t.size());
    for (std::size_t i = 0; i < t.size(); ++i) {
        const double fase = 2 * PI * acumulada[i] / sr;
        const double indice = 4.5 * std::exp(-t[i] / 0.035) + 0.7;  // índice de FM que cai rápido: o "estalo"
        som[i] = std::tanh(1.8 * std::sin(fase + indice * std::sin(fase))) * env[i];
    }
    const auto filtrado = dsp::sosfilt(dsp::butter(2, {3200.0}, "lowpass", sr), som.data(), som.size());
    Audio a(1, n, sr);
    // .astype(np.float32) * 0.9: no NumPy 2 o 0,9 vira float32 e o produto é em float32
    for (std::size_t i = 0; i < filtrado.size(); ++i) a.canal(0)[i] = static_cast<float>(filtrado[i]) * 0.9f;
    return a;
}

Audio caixa_de_rolo(double sr, double pitch_semitons) {
    const std::int64_t n = truncar(0.12 * sr);
    const auto t = tempo(n, sr);
    const double fator = std::pow(2.0, pitch_semitons / 12);
    const double baixa = std::min(1800 * fator, sr * 0.42), alta = std::min(9000 * fator, sr * 0.46);
    auto ruido = normais(21, t.size());
    ruido = dsp::sosfilt(dsp::butter(2, {baixa, alta}, "bandpass", sr), ruido.data(), ruido.size());
    for (std::size_t i = 0; i < t.size(); ++i) ruido[i] = ruido[i] * std::exp(-t[i] / 0.035);
    const double pico_ruido = pico_absoluto(ruido);
    const double omega = 2 * PI * (210 * fator);
    Vetor som(t.size());
    for (std::size_t i = 0; i < t.size(); ++i) {
        const double corpo = std::sin(omega * t[i]) * std::exp(-t[i] / 0.03) * 0.6;
        som[i] = std::tanh(2.0 * (ruido[i] / (pico_ruido + 1e-9) + corpo));
    }
    const std::int64_t r = std::min<std::int64_t>(truncar(0.006 * sr), static_cast<std::int64_t>(som.size()) / 2);
    if (r > 0) rampa_final(som, r);
    const double pico = pico_absoluto(som);
    Audio a(1, n, sr);
    for (std::size_t i = 0; i < som.size(); ++i) a.canal(0)[i] = static_cast<float>(som[i] / (pico + 1e-9));
    return a;
}

Audio impacto(std::int64_t n, double sr) {
    if (n <= 0) return Audio(2, 0, sr);
    const auto t = tempo(n, sr);
    Vetor frequencia(t.size());  // de 90 Hz para 35 Hz
    for (std::size_t i = 0; i < t.size(); ++i) frequencia[i] = 35 + 55 * std::exp(-t[i] / 0.15);
    const auto acumulada = soma_acumulada(frequencia);
    Vetor sub(t.size());
    for (std::size_t i = 0; i < t.size(); ++i) sub[i] = std::tanh(1.5 * std::sin(2 * PI * acumulada[i] / sr) * std::exp(-t[i] / 0.7));
    const auto sos = dsp::butter(2, {3500.0}, "highpass", sr);
    const auto ruido_esquerda = normais(22, t.size()), ruido_direita = normais(23, t.size());
    const auto prato_esquerda = dsp::sosfilt(sos, ruido_esquerda.data(), ruido_esquerda.size());
    const auto prato_direita = dsp::sosfilt(sos, ruido_direita.data(), ruido_direita.size());
    Audio a(2, n, sr);
    for (std::size_t i = 0; i < t.size(); ++i) {
        const double decaimento = std::exp(-t[i] / 0.9) * 0.25;
        a.canal(0)[i] = static_cast<float>(sub[i] + prato_esquerda[i] * decaimento);
        a.canal(1)[i] = static_cast<float>(sub[i] + prato_direita[i] * decaimento);
    }
    return a;
}

}  // namespace remix::sintese
