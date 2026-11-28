// FFT real e complexa em float32 com o vDSP do Accelerate, no formato do NumPy (rfft/irfft/fft/ifft): bins 0..n/2, sem o empacotamento nem o
// fator 2 que o vDSP usa. `n` precisa ser potência de 2 (o que o código Python usa: 512 a 8192 nas STFT, 2^k nos filtros do CQT).
#pragma once

#include <complex>
#include <cstddef>
#include <vector>

namespace remix::dsp {

class FFTReal {
public:
    explicit FFTReal(std::size_t n);
    ~FFTReal();
    FFTReal(const FFTReal &) = delete;
    FFTReal &operator=(const FFTReal &) = delete;
    std::size_t n() const { return n_; }
    // np.fft.rfft: n reais -> n/2 + 1 complexos
    void direta(const float *x, std::complex<float> *saida) const;
    // np.fft.irfft(X, n): n/2 + 1 complexos -> n reais (já dividido por n)
    void inversa(const std::complex<float> *X, float *saida) const;

private:
    std::size_t n_;
    int log2n_;
    void *setup_;
};

class FFTComplexa {
public:
    explicit FFTComplexa(std::size_t n);
    ~FFTComplexa();
    FFTComplexa(const FFTComplexa &) = delete;
    FFTComplexa &operator=(const FFTComplexa &) = delete;
    // np.fft.fft e np.fft.ifft (esta já dividida por n); entrada e saída com n complexos, podem ser o mesmo vetor
    void direta(const std::complex<float> *x, std::complex<float> *saida) const;
    void inversa(const std::complex<float> *x, std::complex<float> *saida) const;

private:
    void executar(const std::complex<float> *x, std::complex<float> *saida, int direcao) const;
    std::size_t n_;
    int log2n_;
    void *setup_;
};

// Janelas: np.hanning(M) (simétrica) e a Hann periódica de scipy.signal.get_window("hann", M, fftbins=True), em float64.
std::vector<double> hanning_simetrica(std::size_t m);
std::vector<double> hann_periodica(std::size_t m);

}  // namespace remix::dsp
