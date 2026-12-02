// F-MASTER-DINAMICO (tarefa 34.6, Componente 12): o master com a redução de ganho do limiter limitada a `L-MASTER-DINAMICO-REDUCAO-MAX-DB`, sem
// a segunda passada de compensação, e o alvo de LUFS do funk em `L-MASTER-DINAMICO-LUFS-FUNK`. Bus master: nenhum outro bus muda.
#pragma once

#include <optional>
#include <string_view>

#include "comum/audio.hpp"
#include "render/flags/flags.hpp"
#include "render/master.hpp"

namespace remix::flags {

inline constexpr std::string_view F_MASTER_DINAMICO = "F-MASTER-DINAMICO";

// A normalização e o limiter do master com a flag, no lugar da normalização, do limiter e da segunda passada de sempre. Se o limiter teria de
// tirar mais que o limite no maior pico, a normalização baixa a diferença: o master fica abaixo do alvo, e o limiter nunca tira mais que o
// limite. `lufs` é o LUFS integrado do mix antes da normalização (nulo em silêncio, que não se normaliza).
Audio normalizarELimitarComReducaoMaxima(const Audio &mix, std::optional<double> lufs, double lufsAlvo, CapturaDoMaster *captura);

void registrar_master_dinamico(Catalogo &catalogo);

}  // namespace remix::flags
