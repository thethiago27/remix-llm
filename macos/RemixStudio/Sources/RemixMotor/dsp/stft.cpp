#include "dsp/stft.hpp"

#include <algorithm>
#include <cmath>
#include <limits>

#include "comum/erros.hpp"
#include "dsp/fft.hpp"

namespace remix::dsp {

MatrizEspectral stft(const float *y, std::size_t n, std::size_t n_fft, std::size_t hop) {
    if (n_fft < 2 || hop < 1) throw ErroDeEntrada("stft: n_fft e hop inválidos.");
    const std::size_t lateral = n_fft / 2;  // center=True com pad_mode="constant": zeros dos dois lados
    const std::size_t total = n + 2 * lateral;
    if (total < n_fft) throw ErroDeEntrada("stft: sinal curto demais para n_fft.");
    const std::size_t quadros = 1 + (total - n_fft) / hop;
    const auto janela = hann_periodica(n_fft);
    FFTReal fft(n_fft);
    MatrizEspectral S;
    S.frequencias = n_fft / 2 + 1;
    S.quadros = quadros;
    S.dados.assign(S.frequencias * quadros, {});
    std::vector<float> quadro(n_fft);
    std::vector<std::complex<float>> espectro(S.frequencias);
    for (std::size_t t = 0; t < quadros; ++t) {
        for (std::size_t i = 0; i < n_fft; ++i) {
            const long posicao = static_cast<long>(t * hop + i) - static_cast<long>(lateral);
            const float amostra = (posicao >= 0 && static_cast<std::size_t>(posicao) < n) ? y[posicao] : 0.0f;
            quadro[i] = static_cast<float>(janela[i] * static_cast<double>(amostra));  // fft_window (float64) * y_frames
        }
        fft.direta(quadro.data(), espectro.data());
        for (std::size_t f = 0; f < S.frequencias; ++f) S.em(f, t) = espectro[f];
    }
    return S;
}

std::vector<float> istft(const MatrizEspectral &S, std::size_t n_fft, std::size_t hop, std::size_t comprimento) {
    if (S.frequencias != n_fft / 2 + 1) throw ErroDeEntrada("istft: o número de frequências não bate com n_fft.");
    const auto janela = hann_periodica(n_fft);
    FFTReal fft(n_fft);
    const std::size_t esperado = n_fft + hop * (S.quadros - 1);
    std::vector<float> y(esperado, 0.0f), soma_quadrada(esperado, 0.0f);
    std::vector<std::complex<float>> espectro(S.frequencias);
    std::vector<float> quadro(n_fft);
    for (std::size_t t = 0; t < S.quadros; ++t) {
        for (std::size_t f = 0; f < S.frequencias; ++f) espectro[f] = S.em(f, t);
        espectro[0] = {espectro[0].real(), 0.0f};  // irfft ignora a parte imaginária do DC e do Nyquist
        espectro[S.frequencias - 1] = {espectro[S.frequencias - 1].real(), 0.0f};
        fft.inversa(espectro.data(), quadro.data());
        for (std::size_t i = 0; i < n_fft; ++i) {
            y[t * hop + i] += static_cast<float>(janela[i] * static_cast<double>(quadro[i]));
            soma_quadrada[t * hop + i] += static_cast<float>(janela[i] * janela[i]);  // window_sumsquare
        }
    }
    const float minimo = std::numeric_limits<float>::min();  // util.tiny
    for (std::size_t i = 0; i < esperado; ++i)
        if (soma_quadrada[i] > minimo) y[i] /= soma_quadrada[i];
    std::vector<float> saida(comprimento, 0.0f);  // center=True: tira n_fft/2 do começo; fix_length(comprimento)
    const std::size_t inicio = n_fft / 2;
    for (std::size_t i = 0; i < comprimento && inicio + i < esperado; ++i) saida[i] = y[inicio + i];
    return saida;
}

}  // namespace remix::dsp
