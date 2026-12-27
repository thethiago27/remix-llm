// O preparo dos sons do Catálogo (F-SONS-DO-CATALOGO), o mesmo no render e na escuta ao vivo do editor.
#pragma once

#include <optional>

#include "comum/audio.hpp"
#include "render/flags/reverb_estudio.hpp"
#include "render/grade.hpp"
#include "render/renderizador.hpp"

namespace remix {

// O loop no andamento e no tom do plano, do tamanho exato dos compassos dele; nullopt quando o esticamento sairia da faixa (0,4 a 2,5).
std::optional<Audio> esticarLoopDoCatalogo(const LoopDoCatalogo &loop, const Grade &grade, bool semDeriva);

// O corte do grave de cada papel.
double corteDoLoopHz(flags::PapelDoLoop papel);
double corteDaBatidaHz(flags::PapelDoLoop papel);

// O tratamento do bus `sintes` (passa-alta, reverb e ganho). `semSubNoMolhado` recebe a versão da F-FX-SEM-SUB.
Audio tratarBusDosLoopsHarmonicos(const Audio &bus, Audio *semSubNoMolhado, const flags::ReverbDoPlano *reverbEstudio);

struct PreparoDaEscuta {
    double bpm = 120.0;
    bool semDeriva = false;    // F-ESTICAR-NA-GRADE
    bool funk = false;         // a pegada da bateria de funk
    bool compEstudio = false;  // F-COMP-ESTUDIO
    bool fxSemSub = false;     // F-FX-SEM-SUB
    bool parte = false;        // F-INSTRUMENTOS: a seção inteira de um músico, que o render põe no bus sem esticar nem filtrar
    std::optional<flags::ReverbDoPlano> reverbEstudio;  // F-REVERB-ESTUDIO
};

// Uma volta do som (ou a batida inteira, com `compassos` 0) pronta para a escuta ao vivo: esticada, sem o grave do papel, com o ganho da tabela e com
// o tratamento do bus dela. O reverb e o compressor já estão em regime, como no meio de uma seção, para a volta emendar com ela mesma. Vazio quando
// o esticamento sairia da faixa.
Audio prepararSomDaEscuta(const LoopDoCatalogo &som, const PreparoDaEscuta &preparo);

}  // namespace remix
