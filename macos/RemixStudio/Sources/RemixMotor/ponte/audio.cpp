#include <cmath>

#include "ponte/tipos.hpp"

extern "C" RMAudio *rm_audio_criar(int32_t canais, int64_t amostras, double taxa) noexcept {
    try {
        if (canais < 1 || amostras < 0 || !std::isfinite(taxa) || taxa <= 0) return nullptr;  // isfinite barra NaN e +inf, que taxa > 0 aceitaria
        return new RMAudio(canais, amostras, taxa);  // zerado
    } catch (...) {
        return nullptr;  // std::bad_alloc
    }
}

extern "C" float *rm_audio_canal_mutavel(RMAudio *audio, int32_t canal) noexcept {
    if (!audio || audio->selado || canal < 0 || canal >= audio->audio.canais) return nullptr;
    return audio->audio.canal(canal);
}

extern "C" void rm_audio_selar(RMAudio *audio) noexcept {
    if (audio) audio->selado = true;
}

extern "C" int32_t rm_audio_canais(const RMAudio *audio) noexcept { return audio ? audio->audio.canais : 0; }
extern "C" int64_t rm_audio_amostras(const RMAudio *audio) noexcept { return audio ? audio->audio.amostras : 0; }
extern "C" double rm_audio_taxa(const RMAudio *audio) noexcept { return audio ? audio->audio.taxa : 0.0; }

extern "C" const float *rm_audio_canal(const RMAudio *audio, int32_t canal) noexcept {
    if (!audio || canal < 0 || canal >= audio->audio.canais) return nullptr;
    return audio->audio.canal(canal);
}

extern "C" void rm_audio_destruir(RMAudio *audio) noexcept { delete audio; }
