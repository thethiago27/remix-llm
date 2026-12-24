// stretch.hpp: Time-stretching, warping sincronizado a TempoRamp e alinhamento fino de kick (< 1 ms).
#pragma once

#include <cstdint>
#include <utility>
#include <vector>

#include "automix/tempo_ramp.hpp"
#include "comum/audio.hpp"
#include "comum/cancelamento.hpp"

namespace remix::automix {

Audio ensure_stereo(const Audio &audio);
// Média dos dois canais em double.
std::vector<double> mono_mix(const Audio &audio);
Audio take_samples(const Audio &audio, int64_t start, int64_t length);
Audio fit_length(const Audio &audio, int64_t target_samples);
Audio shift_audio(const Audio &audio, int64_t shift_samples);

// Transpõe `length` amostras a partir de `start` sem mudar a duração, com o áudio vizinho como contexto dos dois lados. Usa o Rubber Band em
// tempo real, em blocos pequenos: ele arredonda o avanço de cada quadro e só corrige o erro uma vez por bloco. No modo offline, com a música
// inteira num bloco só, a saída foge da batida mais de 1 ms por segundo, com o tom ou o andamento alterado.
Audio transpose_slice(const Audio &audio, int64_t start, int64_t length, double semitones, bool high_quality,
                      const Cancelamento *cancelamento = nullptr);

std::vector<double> tempo_ramp_source_times(const BeatGrid &grid,
                                            double start_beat,
                                            const TempoRamp &ramp,
                                            const std::vector<double> &t_out);

std::vector<double> tempo_ramp_output_times(const BeatGrid &grid,
                                            double start_beat,
                                            const TempoRamp &ramp,
                                            const std::vector<double> &t_src);

Audio warp_to_tempo_ramp(const Audio &audio,
                         const BeatGrid &grid,
                         double start_beat,
                         const TempoRamp &ramp,
                         double pitch_shift_semitones = 0.0,
                         bool high_quality = true,
                         int64_t pad_before = 0,
                         int64_t pad_after = 0,
                         const Cancelamento *cancelamento = nullptr);

// Repete `loop` (com `loop_beats` batidas) e o estica para a batida k/`por_batida` cair em `tempos[k]`, em segundos crescentes a partir de
// tempos[0]. A saída vai de tempos[0] a tempos.back().
Audio warp_loop_to_beat_times(const Audio &loop,
                              double loop_beats,
                              const std::vector<double> &tempos,
                              int32_t por_batida,
                              double pitch_shift_semitones = 0.0,
                              bool high_quality = true,
                              const Cancelamento *cancelamento = nullptr);

std::pair<int64_t, double> estimate_alignment_lag(const Audio &reference,
                                                  const Audio &search,
                                                  int64_t max_lag,
                                                  double lowpass_hz = 1500.0);

std::pair<int64_t, double> refine_kick_phase(const Audio &audio_a,
                                             const Audio &audio_b,
                                             double max_shift_ms = 35.0);

}  // namespace remix::automix
