// Wrapper do Rubber Band v3.3.0 com o mesmo mapeamento de opções e o mesmo laço de pedalboard/TimeStretch.h (pedalboard 0.9.26).
#pragma once

#include <optional>

#include "comum/audio.hpp"

namespace remix {

enum class Transientes { crisp, mixed, smooth };
enum class Detector { compound, percussive, soft };
enum class TipoDeStem { vocal, bateria, harmonia };

// Os argumentos de pedalboard.time_stretch, com os mesmos padrões. No motor R3 (altaQualidade), transientes e detector
// não mudam a saída (medido na triagem de 28/11); a porta herda isso porque usa o mesmo Rubber Band.
struct OpcoesTimeStretch {
    bool altaQualidade = true;                     // high_quality: R3 (finer) ou R2 (faster)
    Transientes transientes = Transientes::crisp;  // transient_mode: crisp | mixed | smooth
    Detector detector = Detector::compound;        // transient_detector: compound | percussive | soft
    bool continuidadeDeFase = true;                // retain_phase_continuity
    std::optional<bool> janelaLonga;               // use_long_fft_window; vazio (None) deixa a janela padrão do motor
    bool suavizacaoNoTempo = false;                // use_time_domain_smoothing
    bool preservarFormantes = true;                // preserve_formants
    // F-ESTICAR-NA-GRADE: manda a entrada ao Rubber Band em blocos pequenos. O R3 calcula o salto de saída, um inteiro, uma vez por
    // process(), e só ali corrige o erro de arredondamento. Com o bloco máximo do pedalboard (524.288 amostras), o erro se repete em
    // centenas de quadros e a batida sai da grade até 2,4 ms por segundo. O padrão segue o pedalboard, bit a bit.
    bool semDeriva = false;
};

// Opções do Rubber Band por tipo de stem.
OpcoesTimeStretch opcoesTimeStretchPorStem(TipoDeStem tipo) noexcept;

// As flags de RubberBandStretcher::Options que pedalboard/TimeStretch.h monta para essas opções.
int opcoesDoRubberBand(const OpcoesTimeStretch &opcoes) noexcept;

// pedalboard.time_stretch(entrada, taxa, stretch_factor=fator, pitch_shift_in_semitones=semitons, ...) com fator e
// transposição constantes (modo offline). fator > 1 acelera e encurta (razão de tempo 1 / fator); semitons > 0 sobe a
// afinação. No R3, a saída tem round(amostras × (1 / fator)) amostras por canal. A taxa vai ao Rubber Band truncada, como
// o double que o pedalboard converte para size_t. Pode rodar em várias threads ao mesmo tempo: cada chamada tem o seu
// RubberBandStretcher, e o CRubberBand compila sem estado global mutável (NO_THREADING e NDEBUG, este último desligando o
// Profiler). Lança ErroDeEntrada para áudio malformado, taxa abaixo de 1 Hz, fator que não seja finito e maior que zero e
// transposição fora de [-72, 72] semitons (o limite do pedalboard).
Audio timeStretch(const Audio &entrada, double taxa, double fator, double semitons, const OpcoesTimeStretch &opcoes = {});

// Afinação com formantes dos chops: fator de esticamento 1, deslocamento de `semitons` e formantes preservados,
// com as outras opções no padrão.
Audio afinarComFormantes(const Audio &entrada, double taxa, double semitons);

}  // namespace remix
