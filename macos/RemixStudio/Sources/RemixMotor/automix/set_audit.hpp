// set_audit.hpp: a auditoria do set já renderizado (ABI 13). Só mede; quem decide o que é defeito é o Swift (`AuditoriaDoRender`).
#pragma once

#include <vector>

#include "automix/set_render.hpp"
#include "automix/timeline.hpp"
#include "comum/audio.hpp"
#include "comum/cancelamento.hpp"
#include "terceiros/nlohmann/json.hpp"

namespace remix::automix {

// A grade contra os ataques da música: a força deles no pente da grade (a batida, a metade e um quarto dela) dividida pela do melhor andamento
// constante entre 80 e 180 BPM. Perto de 1 numa grade certa; Padam Padam a 173 BPM (a música tem 128) deu 0,14.
struct GridCheck {
    double bpm = 0.0;
    double measured_bpm = 0.0;
    double fit = 0.0;
};
GridCheck check_grid(const Audio &audio, const BeatGrid &grid);

// Mede o render contra as músicas de origem, na mesma taxa: o buraco de cada emenda, o atraso da batida nos solos e em cada deck das janelas, os
// buracos de volume nos solos, o volume das janelas por quarto (e o que as músicas ofereciam ali), o grave das janelas e o true peak.
nlohmann::json audit_render(const MixPlanData &plan, const std::vector<const Audio *> &sources, const std::vector<BeatGrid> &grids,
                            const Audio &render, const Cancelamento *cancelamento, const ProgressFn &progresso);

}  // namespace remix::automix
