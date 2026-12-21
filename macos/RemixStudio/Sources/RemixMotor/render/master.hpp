// `Renderizador._masterizar`: passa-alta de 28 Hz, compressor, fade da cauda, normalização em LUFS, limiter e clip.
#pragma once

#include <cstdint>

#include "comum/audio.hpp"

namespace remix {

namespace flags {
struct MasterDoPlano;
struct RelatorioMasterEstudio;
}  // namespace flags

// Instrumentação das métricas v2 (tarefa 30.2): uma cópia do sinal que entra no primeiro limiter, já com o ganho de normalização, e o
// ganho da segunda passada. Só copia: a saída do master é a mesma com ou sem captura (Propriedade 27).
struct CapturaDoMaster {
    Audio preLimiter;
    double compensacaoDb = 0.0;  // 0 quando a segunda passada não acontece
};

// Com `dinamico` (F-MASTER-DINAMICO, tarefa 34.6), a normalização, o limiter e a segunda passada dão lugar aos da flag
// (render/flags/master_dinamico.cpp); o resto do master é o mesmo.
// Com `estudio` (F-MASTER-ESTUDIO), roda a cadeia completa de masterização de estúdio (render/flags/master_estudio.cpp),
// compondo com `dinamico` quando ambas estão ligadas.
Audio masterizar(Audio mix, std::int64_t fimMusical, double lufsAlvo, bool agressivo, int sr, CapturaDoMaster *captura = nullptr,
                 bool dinamico = false, bool estudio = false, const flags::MasterDoPlano *configEstudio = nullptr,
                 flags::RelatorioMasterEstudio *relatorioEstudio = nullptr, bool compEstudio = false);

// O que a normalização e o limiter do master usam, também na F-MASTER-DINAMICO.
namespace master {

// `10 ** (db / 20)` em float64; o produto com o float32 do áudio usa o valor arredondado para float.
float ganhoLinear(double db);
void multiplicar(Audio &audio, float ganho);
// O limiter do master: BrickwallLimiter de `tetoDb` (padrão -1 dBFS; o master do set passa o teto do plano), release de 80 ms, lookahead de 5 ms e true peak. `maiorPico`, quando vem, recebe o maior
// pico que o detector dele viu.
Audio limitar(const Audio &entrada, float *maiorPico = nullptr, float tetoDb = -1.0f);
// O teto desse limiter em amplitude, na conta em float do próprio limiter.
float tetoLinear();

}  // namespace master
}  // namespace remix
