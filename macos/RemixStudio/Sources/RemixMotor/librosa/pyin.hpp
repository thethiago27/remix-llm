// pYIN (probabilistic YIN) do librosa 0.11.0: CMNDF, interpolação parabólica, limiares beta,
// distribuição Boltzmann, matriz de transição HMM local + troca sonoro/surdo e decodificação Viterbi em log-probabilidade.
#pragma once

#include <cstddef>
#include <limits>
#include <optional>
#include <vector>

namespace remix::librosa {

struct OpcoesPyin {
    double fmin = 65.40639132514966;   // C2
    double fmax = 2093.004522404789;   // C7
    double sr = 22050.0;
    int frame_length = 2048;
    int hop_length = 0;                // 0 -> frame_length / 4
    int n_thresholds = 100;
    double beta_a = 2.0;
    double beta_b = 18.0;
    double boltzmann_parameter = 2.0;
    double resolution = 0.1;
    double max_transition_rate = 35.92;
    double switch_prob = 0.01;
    double no_trough_prob = 0.01;
    std::optional<double> fill_na = std::numeric_limits<double>::quiet_NaN();  // nullopt => mantém estimativa nos surdos
    bool center = true;
};

struct ResultadoPyin {
    std::vector<double> f0;
    std::vector<bool> voiced_flag;
    std::vector<double> voiced_probs;
};

// CDF da distribuição Beta (função beta incompleta regularizada I_x(a, b)), igual a scipy.stats.beta.cdf.
double beta_cdf(double x, double a, double b);

// PMF da distribuição Boltzmann truncada, igual a scipy.stats.boltzmann.pmf(k, lambda_, N).
double boltzmann_pmf(int k, double lambda_, int N);

// librosa.pyin(y, ...)
ResultadoPyin pyin(const float *y, std::size_t n, const OpcoesPyin &op);

}  // namespace remix::librosa
