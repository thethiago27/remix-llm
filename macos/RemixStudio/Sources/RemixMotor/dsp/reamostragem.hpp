// Reamostragem e conversão de canais como o `librosa.load(sr=..., mono=...)` e o `Stems.carregar` do Python:
//  - reamostragem: libsoxr HQ (a receita `soxr_hq` do librosa), float32, canal a canal, saída ajustada para ceil(N * razão) amostras
//    (`librosa.resample(..., fix=True)`: trunca ou completa com zeros);
//  - mono: a média dos canais em float32 (`librosa.to_mono` = np.mean(y, axis=0)), ANTES de reamostrar;
//  - estéreo: reamostra cada canal; mono vira dois canais iguais; com mais de 2 canais, ficam os dois primeiros.
#pragma once

#include "comum/audio.hpp"
#include "comum/cancelamento.hpp"

namespace remix::dsp {

// Reamostra todos os canais para `taxa`. Mesma taxa devolve cópia.
Audio reamostrar(const Audio &entrada, double taxa, const Cancelamento *cancelamento = nullptr);

// librosa.to_mono: média dos canais em float32 (soma sequencial por canal e divisão por n, como o np.mean).
Audio para_mono(const Audio &entrada);

// canais = 1 (mono) ou 2 (estéreo). Lança ErroDeEntrada para outro valor ou taxa inválida.
Audio converter(const Audio &entrada, double taxa, int canais, const Cancelamento *cancelamento = nullptr);

}  // namespace remix::dsp
