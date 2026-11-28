// Porta dos filtros do SciPy 1.17.1 e das rotinas de NumPy/ndimage que o código Python usa: butter (saída sos), sosfilt, sosfiltfilt
// (padtype="odd"), sosfilt_zi, lfilter, filtro de mediana com mode="reflect", find_peaks e np.convolve ("full", "same" e "valid").
#pragma once

#include <array>
#include <cstddef>
#include <string>
#include <vector>

namespace remix::dsp {

using Secao = std::array<double, 6>;  // b0 b1 b2 a0 a1 a2
using Sos = std::vector<Secao>;

// scipy.signal.butter(N, Wn, btype, fs=fs, output="sos"). `Wn` tem 1 elemento (lowpass, highpass) ou 2 (bandpass), em Hz. Não há bandstop.
Sos butter(int ordem, const std::vector<double> &wn, const std::string &btype, double fs);

// scipy.signal.sosfilt(sos, x): forma direta II transposta, estado inicial zero ou `zi` (n_secoes x 2, atualizado no lugar).
std::vector<double> sosfilt(const Sos &sos, const double *x, std::size_t n, std::vector<std::array<double, 2>> *zi = nullptr);
// scipy.signal.sosfilt_zi(sos)
std::vector<std::array<double, 2>> sosfilt_zi(const Sos &sos);
// scipy.signal.sosfiltfilt(sos, x) com padtype="odd" e padlen padrão. Lança ErroDeEntrada se x for curto demais.
std::vector<double> sosfiltfilt(const Sos &sos, const double *x, std::size_t n);

// scipy.signal.lfilter(b, a, x, zi=zi): coeficientes de qualquer ordem (normalizados por a[0]); `zi` tem max(len(a), len(b)) - 1 elementos.
std::vector<double> lfilter(std::vector<double> b, std::vector<double> a, const double *x, std::size_t n, std::vector<double> *zi = nullptr);

// scipy.ndimage.median_filter(x, size=tamanho, mode="reflect") em 1D (ao longo de `n` elementos com passo `passo`).
// O elemento de saída é o de posto tamanho/2 da janela [i - tamanho/2, i + (tamanho-1)/2], com a borda refletida.
template <typename T>
void mediana_reflect(const T *entrada, T *saida, std::size_t n, std::size_t passo, std::size_t tamanho);

// scipy.signal.find_peaks(x) sem restrições: os pontos médios dos máximos locais (platôs incluídos).
std::vector<std::size_t> find_peaks(const double *x, std::size_t n);

// np.convolve(a, v, mode) em float64. modo: "full", "same" ou "valid".
std::vector<double> convolve(const std::vector<double> &a, const std::vector<double> &v, const std::string &modo);

}  // namespace remix::dsp
