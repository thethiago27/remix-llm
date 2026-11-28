// Wrapper do Rubber Band v3.3.0 reproduzindo pedalboard/TimeStretch.h (pedalboard 0.9.26).
#pragma once

#include <optional>

#include "comum/audio.hpp"

namespace remix {

enum class Transientes { crisp, mixed, smooth };
enum class Detector { compound, percussive, soft };
enum class TipoDeStem { vocal, bateria, harmonia };

// Mesmo mapeamento de pedalboard/TimeStretch.h. No motor R3 (altaQualidade), transientes e detector
// não mudam a saída (medido na triagem de 28/11); a porta herda isso porque usa o mesmo Rubber Band.
struct OpcoesTimeStretch {
    bool altaQualidade = true;                     // R3 (finer) ou R2 (faster)
    Transientes transientes = Transientes::crisp;  // crisp | mixed | smooth
    Detector detector = Detector::compound;        // compound | percussive | soft
    bool continuidadeDeFase = true;
    std::optional<bool> janelaLonga;
    bool suavizacaoNoTempo = false;
    bool preservarFormantes = true;
};

// Opções do Rubber Band por tipo de stem, equivalentes a remixer/render.py:_opcoes_time_stretch.
OpcoesTimeStretch opcoesTimeStretchPorStem(TipoDeStem tipo) noexcept;

// Equivalente a pedalboard.time_stretch(entrada, taxa, stretch_factor=fator, pitch_shift_in_semitones=semitons, ...).
// fator > 1 acelera e encurta o áudio (timeRatio = 1.0 / fator); semitons > 0 sobe a afinação.
Audio timeStretch(const Audio &entrada, double taxa, double fator, double semitons,
                  const OpcoesTimeStretch &opcoes = {});

// Helper de afinação preservando formantes (remixer/chops.py: stretch_factor=1.0, preserve_formants=True).
Audio afinarComFormantes(const Audio &entrada, double taxa, double semitons);

}  // namespace remix
