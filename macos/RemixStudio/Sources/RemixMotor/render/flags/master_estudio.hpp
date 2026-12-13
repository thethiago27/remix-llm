// F-MASTER-ESTUDIO: cadeia de masterização de estúdio inspirada no CAutoMaster (Logic Pro Mastering Assistant).
// Pipeline determinístico em C++20:
//   1. Passa-alta subsônico (28 Hz, remove DC/rumble)
//   2. Match EQ espectral adaptativo em 3 passadas contra curva alvo do estilo (limitado a ±2,5 dB/banda)
//   3. Stereo Spread Mid/Side com mono-maker < 120 Hz e guarda de correlação de fase
//   4. Compressor Multibanda de 3 bandas Linkwitz-Riley de 4ª ordem (Sub/Grave < 180 Hz, Médios 180–2800 Hz, Agudos > 2800 Hz)
//   5. Saturação harmônica suave oversampled 4× com compensação de nível RMS
//   6. Fade da cauda + calibração iterativa ao alvo LUFS + Limiter Dual-Stage (estágio 1 transientes rápidos + estágio 2 Brickwall True Peak -1 dBTP)
// Declara apenas o bus `master`: sem a flag ligada, o master tradicional sai bit a bit igual (Propriedades 27 e 28).
#pragma once

#include <array>
#include <cstdint>
#include <string>
#include <string_view>

#include "comum/audio.hpp"
#include "render/flags/flags.hpp"
#include "render/master.hpp"
#include "terceiros/nlohmann/json.hpp"

namespace remix::flags {

inline constexpr std::string_view F_MASTER_ESTUDIO = "F-MASTER-ESTUDIO";

enum class PerfilDeMaster { house, rave, brazilianBass, pianoHouse, funk, garage, transparente };
std::string_view nome(PerfilDeMaster perfil);

struct MasterDoPlano {
    PerfilDeMaster perfil = PerfilDeMaster::house;
    double largura = 0.50;
    double cola = 0.45;
};

MasterDoPlano padraoDeMaster(PerfilDeMaster perfil);

// Lê `plano.master` (raiz). Chaves ausentes/nulas herdam o padrão do perfil (e `perfil` ausente/nulo usa `funk` se `agressivo`, senão `house`).
// Valores inválidos lançam ErroDeEntrada com caminho `"Plano: master..."`.
MasterDoPlano lerMaster(const nlohmann::json &plano, bool agressivo);

// Métricas diagnósticas da cadeia de masterização de estúdio (expostas via `rm_diagnostico("master_estudio")` e `render.json["master_estudio"]`).
struct RelatorioMasterEstudio {
    std::string perfil = "house";
    double largura = 0.50;
    double cola = 0.45;
    double lufsEntrada = 0.0;
    double lufsSaida = 0.0;
    double correlacaoAntes = 1.0;
    double correlacaoDepois = 1.0;
    double fatorSpread = 1.0;
    std::array<double, 6> ganhosMatchEqDb{};  // 6 bandas: sub, grave, medio-grave, medio, presenca, ar
    double releaseEstagio2Ms = 80.0;
    double reducaoPicoDb = 0.0;
};

// Serializa as 9 chaves diagnósticas de `render.json["master_estudio"]`.
nlohmann::json paraJSON(const RelatorioMasterEstudio &relatorio);

// Executa a cadeia completa de masterização de estúdio sobre `mix`.
// Quando `respeitarReducaoMaxima` (F-MASTER-DINAMICO também ligada) é verdadeiro, limita a redução do limiter final
// a `calibraveis::MASTER_DINAMICO_REDUCAO_MAX_DB`, compondo sem conflito com `F-MASTER-DINAMICO`.
Audio masterizarEstudio(Audio mix, std::int64_t fimMusical, double lufsAlvo, const MasterDoPlano &config, int sr,
                        CapturaDoMaster *captura = nullptr, bool respeitarReducaoMaxima = false,
                        RelatorioMasterEstudio *relatorio = nullptr, bool compEstudio = false);

Audio masterizarEstudio(Audio mix, std::int64_t fimMusical, double lufsAlvo, bool agressivo, int sr,
                        CapturaDoMaster *captura = nullptr, bool respeitarReducaoMaxima = false,
                        RelatorioMasterEstudio *relatorio = nullptr, bool compEstudio = false);

// Funções puras de cada estágio (testáveis isoladamente):
double correlacaoDeFase(const Audio &audio, std::int64_t fim);
double correlacaoDeFaseSegura(const Audio &audio, std::int64_t fim, int sr);

Audio aplicarSpreadMidSideSeguro(const Audio &entrada, std::int64_t fim, double largura, int sr, double *fatorAplicado = nullptr,
                                 double *correlacaoAntes = nullptr, double *correlacaoDepois = nullptr);
Audio aplicarSpreadMidSideSeguro(const Audio &entrada, std::int64_t fim, int sr, double *fatorAplicado = nullptr,
                                 double *correlacaoAntes = nullptr, double *correlacaoDepois = nullptr);

Audio aplicarMatchEqAdaptativo(const Audio &entrada, std::int64_t fim, PerfilDeMaster perfil, int sr,
                               std::array<double, 6> *ganhosAplicadosDb = nullptr);
Audio aplicarMatchEqAdaptativo(const Audio &entrada, std::int64_t fim, bool agressivo, int sr,
                               std::array<double, 6> *ganhosAplicadosDb = nullptr);

Audio aplicarCompressorMultibanda(const Audio &entrada, double cola, int sr, bool compEstudio = false);
Audio aplicarCompressorMultibanda(const Audio &entrada, bool agressivo, int sr, bool compEstudio = false);

Audio aplicarCaraterAnalogoComCompensacao(const Audio &entrada, double cola, bool transparente, int sr);
Audio aplicarCaraterAnalogoComCompensacao(const Audio &entrada, bool agressivo, int sr);

void registrar_master_estudio(Catalogo &catalogo);

}  // namespace remix::flags
