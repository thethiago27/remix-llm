#include <algorithm>
#include <thread>

#include "ponte/tipos.hpp"
#include "terceiros/nlohmann/json.hpp"

RMMotor::RMMotor(std::size_t threads, std::size_t cache_compassos_mb)
    : pool(threads),
      cache_compassos_mb(cache_compassos_mb),
      cache_compassos(remix::CacheDeCompassos::bytesDeMB(cache_compassos_mb)) {}

// 2: rm_separar ganhou opcoes_json (tarefa 25.2). 3: rm_medir_audio devolve o Modelo 8, rm_render_metricas_v2 e "metricas": "v2" no
// render, e RMEntradaAnalise ganhou `bateria` para o rm_detalhar_analise (tarefas 30.3 e 30.5). 4: rm_catalogo_de_flags, "perfil" e
// "flags" no opcoes_render.json, e o render.json sempre com "perfil", "flags_efetivas" e "avisos" (tarefa 33.1). 5: o perfil v1 saiu
// (decisão do usuário, R9): "perfil" no opcoes_render.json é RM_ERRO_ENTRADA, e o render.json não traz mais "perfil". 6: rm_exportar_midi
// ganhou opcoes_json, com as mesmas "flags" do render, e o render e o MIDI aceitam "detalhes" (tarefa 36.11, decisão do condutor da R13).
// 7: RMStemsDoRender ganhou `bateria_pecas[4]` (kick, snare, toms, cymbals) para a F-BATERIA-PECAS (Frente 3).
// 8: RMStemsDoRender ganhou `sintetizar_nota` e `contexto_sintetizador` (síntese externa opcional de notas/acordes).
// 9: RMStemsDoRender substituiu loop_ritmico/loop_harmonico pela tabela `loops` (`RMLoopDoCatalogo *`) + `num_loops` (F-SONS-DO-CATALOGO).
// 10: funções AutoMix DSP nativas (`rm_automix_eq_3bandas`, `rm_automix_filtro_svf`, `rm_automix_efeito_dj`, `rm_automix_warp_rampa`, `rm_automix_alinhar_kick`, `rm_automix_waveform_rgb`).
// 11: timeline, render do set e console DJ. 12: os renders do set ganharam a tabela de loops do Catálogo para as camadas sobre as transições.
// 13: auditoria do set renderizado. 14: o motor não sintetiza mais nada (24/12/2026): RMStemsDoRender perdeu `samples`, `sintetizar_nota` e
// `contexto_sintetizador`, o plano com partes programadas é RM_ERRO_ENTRADA e o MIDI só traz a estrutura e os chops.
// 15: `RMLoopDoCatalogo` com `compassos` 0 é uma batida avulsa, citada em `secoes[].batidas` (F-SONS-DO-CATALOGO).
// 16: a escuta ao vivo do editor (`rm_escuta_*`) e os buses opcionais "escuta_*" do render.
// 17: os instrumentistas (`rm_tocar_instrumento`) e a tabela `partes` do RMStemsDoRender (F-INSTRUMENTOS).
extern "C" int rm_versao_abi(void) noexcept { return 17; }

extern "C" RMMotor *rm_motor_criar(const char *config_json) noexcept {
    try {
        std::size_t threads = std::max(1u, std::thread::hardware_concurrency());
        std::size_t cache_mb = 1024;
        if (config_json && *config_json) {
            const auto j = nlohmann::json::parse(config_json);
            if (!j.is_object()) return nullptr;
            if (j.contains("threads")) threads = static_cast<std::size_t>(std::max<long long>(1, j.at("threads").get<long long>()));
            if (j.contains("cache_compassos_mb")) cache_mb = static_cast<std::size_t>(std::max<long long>(0, j.at("cache_compassos_mb").get<long long>()));
        }
        return new RMMotor(threads, cache_mb);
    } catch (...) {
        return nullptr;
    }
}

extern "C" void rm_motor_destruir(RMMotor *motor) noexcept { delete motor; }
