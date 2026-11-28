#include "dsp/fft.hpp"

#include <Accelerate/Accelerate.h>

#include <cmath>

#include "comum/erros.hpp"
#include "comum/numerico.hpp"

namespace remix::dsp {
namespace {

int log2_exato(std::size_t n) {
    if (n < 2 || (n & (n - 1)) != 0) throw ErroDeEntrada("FFT: o tamanho precisa ser uma potência de 2 maior que 1.");
    int l = 0;
    while ((std::size_t{1} << l) < n) ++l;
    return l;
}

constexpr double PI = 3.141592653589793238462643383279502884;

}  // namespace

FFTReal::FFTReal(std::size_t n) : n_(n), log2n_(log2_exato(n)), setup_(vDSP_create_fftsetup(static_cast<vDSP_Length>(log2n_), kFFTRadix2)) {
    if (!setup_) throw std::bad_alloc();
}
FFTReal::~FFTReal() { vDSP_destroy_fftsetup(static_cast<FFTSetup>(setup_)); }

void FFTReal::direta(const float *x, std::complex<float> *saida) const {
    const std::size_t m = n_ / 2;
    std::vector<float> re(m), im(m);
    DSPSplitComplex split{re.data(), im.data()};
    vDSP_ctoz(reinterpret_cast<const DSPComplex *>(x), 2, &split, 1, static_cast<vDSP_Length>(m));
    vDSP_fft_zrip(static_cast<FFTSetup>(setup_), &split, 1, static_cast<vDSP_Length>(log2n_), kFFTDirection_Forward);
    // saída empacotada e multiplicada por 2: DC em re[0], Nyquist em im[0]
    saida[0] = {re[0] * 0.5f, 0.0f};
    saida[m] = {im[0] * 0.5f, 0.0f};
    for (std::size_t k = 1; k < m; ++k) saida[k] = {re[k] * 0.5f, im[k] * 0.5f};
}

void FFTReal::inversa(const std::complex<float> *X, float *saida) const {
    const std::size_t m = n_ / 2;
    std::vector<float> re(m), im(m);
    re[0] = X[0].real();
    im[0] = X[m].real();
    for (std::size_t k = 1; k < m; ++k) {
        re[k] = X[k].real();
        im[k] = X[k].imag();
    }
    DSPSplitComplex split{re.data(), im.data()};
    vDSP_fft_zrip(static_cast<FFTSetup>(setup_), &split, 1, static_cast<vDSP_Length>(log2n_), kFFTDirection_Inverse);
    vDSP_ztoc(&split, 1, reinterpret_cast<DSPComplex *>(saida), 2, static_cast<vDSP_Length>(m));
    const float escala = 1.0f / static_cast<float>(n_);  // o inverso do vDSP devolve n * x (com o 1/2 do empacotamento já tratado acima)
    for (std::size_t i = 0; i < n_; ++i) saida[i] *= escala;
}

FFTComplexa::FFTComplexa(std::size_t n) : n_(n), log2n_(log2_exato(n)), setup_(vDSP_create_fftsetup(static_cast<vDSP_Length>(log2n_), kFFTRadix2)) {
    if (!setup_) throw std::bad_alloc();
}
FFTComplexa::~FFTComplexa() { vDSP_destroy_fftsetup(static_cast<FFTSetup>(setup_)); }

void FFTComplexa::executar(const std::complex<float> *x, std::complex<float> *saida, int direcao) const {
    std::vector<float> re(n_), im(n_);
    for (std::size_t i = 0; i < n_; ++i) {
        re[i] = x[i].real();
        im[i] = x[i].imag();
    }
    DSPSplitComplex split{re.data(), im.data()};
    vDSP_fft_zip(static_cast<FFTSetup>(setup_), &split, 1, static_cast<vDSP_Length>(log2n_), direcao);
    const float escala = direcao == kFFTDirection_Inverse ? 1.0f / static_cast<float>(n_) : 1.0f;
    for (std::size_t i = 0; i < n_; ++i) saida[i] = {re[i] * escala, im[i] * escala};
}
void FFTComplexa::direta(const std::complex<float> *x, std::complex<float> *saida) const { executar(x, saida, kFFTDirection_Forward); }
void FFTComplexa::inversa(const std::complex<float> *x, std::complex<float> *saida) const { executar(x, saida, kFFTDirection_Inverse); }

std::vector<double> hanning_simetrica(std::size_t m) {  // np.hanning: 0.5 + 0.5 * cos(pi * n / (M - 1)), n = arange(1 - M, M, 2)
    if (m == 0) return {};
    if (m == 1) return {1.0};
    std::vector<double> w(m);
    const double denominador = static_cast<double>(m - 1);
    for (std::size_t i = 0; i < m; ++i) {
        const double n = static_cast<double>(static_cast<long>(1 - static_cast<long>(m) + 2 * static_cast<long>(i)));
        w[i] = 0.5 + 0.5 * std::cos(PI * n / denominador);
    }
    return w;
}

std::vector<double> hann_periodica(std::size_t m) {  // general_cosine(M, [0.5, 0.5], sym=False)
    if (m == 0) return {};
    if (m == 1) return {1.0};
    const auto fac = linspace(-PI, PI, static_cast<std::int64_t>(m) + 1);
    std::vector<double> w(m);
    for (std::size_t i = 0; i < m; ++i) {
        double acc = 0.0;  // w = zeros; w += a[k] * cos(k * fac), k = 0..1
        acc += 0.5 * std::cos(0.0 * fac[i]);
        acc += 0.5 * std::cos(1.0 * fac[i]);
        w[i] = acc;
    }
    return w;
}

}  // namespace remix::dsp
