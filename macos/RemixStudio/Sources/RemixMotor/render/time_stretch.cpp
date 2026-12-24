#include "render/time_stretch.hpp"

#include <algorithm>
#include <cmath>
#include <cstddef>
#include <cstdint>
#include <exception>
#include <memory>
#include <stdexcept>
#include <string>
#include <vector>

#include <pthread.h>

#include "RubberBandStretcher.h"
#include "comum/erros.hpp"

namespace remix {
namespace {

using RB = RubberBand::RubberBandStretcher;

// Constantes de pedalboard/TimeStretch.h.
constexpr double MAX_SEMITONS = 72.0;         // MAX_SEMITONES_TO_PITCH_SHIFT
constexpr std::size_t BLOCO_DO_STUDY = 2048;  // STUDY_BLOCK_SAMPLE_SIZE
constexpr std::size_t BLOCO_SEM_DERIVA = 2048;  // OpcoesTimeStretch::semDeriva: uns 8 quadros do R3 entre duas correções do salto

// O pedalboard cala o std::cerr durante a chamada (SuppressOutput liga o failbit do stream global). Mexer no std::cerr não é
// seguro com vários esticamentos em paralelo; o equivalente por instância é um Logger que descarta as mensagens.
struct LoggerMudo final : RB::Logger {
    void log(const char *) override {}
    void log(const char *, double) override {}
    void log(const char *, double, double) override {}
};

std::shared_ptr<RB::Logger> loggerMudo() {
    static const std::shared_ptr<RB::Logger> logger = std::make_shared<LoggerMudo>();
    return logger;
}

void validar(const Audio &entrada, double taxa, double fator, double semitons) {
    if (entrada.canais < 1 || entrada.amostras < 0 || entrada.dados.size() != static_cast<std::size_t>(entrada.canais)) {
        throw ErroDeEntrada("time_stretch: áudio de entrada inválido.");
    }
    for (const auto &canal : entrada.dados) {
        if (canal.size() < static_cast<std::size_t>(entrada.amostras)) {
            throw ErroDeEntrada("time_stretch: um canal da entrada tem menos amostras que o áudio.");
        }
    }
    if (!std::isfinite(taxa) || taxa < 1.0) {
        throw ErroDeEntrada("time_stretch: taxa de amostragem inválida (" + std::to_string(taxa) + " Hz).");
    }
    if (!std::isfinite(fator) || !(fator > 0.0)) {
        throw ErroDeEntrada("time_stretch: o fator de esticamento precisa ser finito e maior que 0, mas veio " +
                            std::to_string(fator) + ".");
    }
    if (!std::isfinite(semitons) || semitons < -MAX_SEMITONS || semitons > MAX_SEMITONS) {
        throw ErroDeEntrada("time_stretch: a transposição precisa ficar entre -72 e +72 semitons, mas veio " +
                            std::to_string(semitons) + ".");
    }
}

}  // namespace

OpcoesTimeStretch opcoesTimeStretchPorStem(TipoDeStem tipo) noexcept {
    OpcoesTimeStretch opcoes;
    switch (tipo) {
        case TipoDeStem::vocal:  // {"preserve_formants": True, "transient_mode": "smooth", "transient_detector": "soft"}
            opcoes.preservarFormantes = true;
            opcoes.transientes = Transientes::smooth;
            opcoes.detector = Detector::soft;
            break;
        case TipoDeStem::bateria:  // {"preserve_formants": False, "transient_mode": "crisp", "transient_detector": "percussive"}
            opcoes.preservarFormantes = false;
            opcoes.transientes = Transientes::crisp;
            opcoes.detector = Detector::percussive;
            break;
        case TipoDeStem::harmonia:  // {"preserve_formants": False, "transient_mode": "mixed", "use_long_fft_window": True}
            opcoes.preservarFormantes = false;
            opcoes.transientes = Transientes::mixed;
            opcoes.janelaLonga = true;
            break;
    }
    return opcoes;
}

int opcoesDoRubberBand(const OpcoesTimeStretch &o) noexcept {
    RB::Options opcoes = RB::OptionProcessOffline | RB::OptionThreadingNever | RB::OptionChannelsTogether |
                         RB::OptionPitchHighQuality;
    opcoes |= o.altaQualidade ? RB::OptionEngineFiner : RB::OptionEngineFaster;
    switch (o.transientes) {
        case Transientes::crisp: opcoes |= RB::OptionTransientsCrisp; break;
        case Transientes::mixed: opcoes |= RB::OptionTransientsMixed; break;
        case Transientes::smooth: opcoes |= RB::OptionTransientsSmooth; break;
    }
    switch (o.detector) {
        case Detector::compound: opcoes |= RB::OptionDetectorCompound; break;
        case Detector::percussive: opcoes |= RB::OptionDetectorPercussive; break;
        case Detector::soft: opcoes |= RB::OptionDetectorSoft; break;
    }
    if (!o.continuidadeDeFase) opcoes |= RB::OptionPhaseIndependent;
    if (o.janelaLonga) opcoes |= *o.janelaLonga ? RB::OptionWindowLong : RB::OptionWindowShort;  // None: nenhuma flag
    if (o.suavizacaoNoTempo) opcoes |= RB::OptionSmoothingOn;
    if (o.preservarFormantes) opcoes |= RB::OptionFormantPreserved;
    return opcoes;
}

namespace {

// O R2Stretcher::study faz alloca dentro de um laço por quadro; numa thread de 512 KB (as do Swift Testing e do GCD) a pilha
// estoura. O R3 não usa alloca; só o R2 roda numa thread com pilha própria.
constexpr std::size_t PILHA_DO_R2 = 64u << 20;

template <typename F>
void rodarComPilhaGrande(F &&corpo) {
    struct Tarefa {
        F *corpo;
        std::exception_ptr erro;
    } tarefa{&corpo, nullptr};
    pthread_attr_t atributos;
    pthread_attr_init(&atributos);
    pthread_attr_setstacksize(&atributos, PILHA_DO_R2);
    pthread_t thread;
    const auto iniciar = [](void *p) -> void * {
        auto *t = static_cast<Tarefa *>(p);
        try {
            (*t->corpo)();
        } catch (...) {
            t->erro = std::current_exception();
        }
        return nullptr;
    };
    const int status = pthread_create(&thread, &atributos, iniciar, &tarefa);
    pthread_attr_destroy(&atributos);
    if (status != 0) throw std::runtime_error("time_stretch: não foi possível criar a thread do R2.");
    pthread_join(thread, nullptr);
    if (tarefa.erro) std::rethrow_exception(tarefa.erro);
}

Audio esticar(const Audio &entrada, double taxa, double fator, double semitons, const OpcoesTimeStretch &opcoes);

}  // namespace

Audio timeStretch(const Audio &entrada, double taxa, double fator, double semitons, const OpcoesTimeStretch &opcoes) {
    if (opcoes.altaQualidade) return esticar(entrada, taxa, fator, semitons, opcoes);
    Audio saida;
    rodarComPilhaGrande([&] { saida = esticar(entrada, taxa, fator, semitons, opcoes); });
    return saida;
}

namespace {

Audio esticar(const Audio &entrada, double taxa, double fator, double semitons, const OpcoesTimeStretch &opcoes) {
    validar(entrada, taxa, fator, semitons);
    const auto canais = static_cast<std::size_t>(entrada.canais);
    const auto n = static_cast<std::size_t>(entrada.amostras);

    Audio saida;
    saida.canais = entrada.canais;
    saida.taxa = taxa;
    saida.dados.resize(canais);
    if (n == 0) return saida;  // no pedalboard o laço de process nem começa: (canais, 0)

    RB esticador(static_cast<std::size_t>(taxa), canais, loggerMudo(), opcoesDoRubberBand(opcoes), 1.0 / fator,
                 std::pow(2.0, semitons / 12.0));

    std::vector<const float *> entradas(canais);
    const auto apontarEntrada = [&](std::size_t inicio) {
        for (std::size_t c = 0; c < canais; ++c) entradas[c] = entrada.canal(static_cast<std::int32_t>(c)) + inicio;
    };

    // Modo offline: o study() vê a entrada inteira, em blocos de 2.048 amostras, antes do primeiro process().
    const std::size_t maximo = opcoes.semDeriva ? BLOCO_SEM_DERIVA : esticador.getProcessSizeLimit();
    esticador.setExpectedInputDuration(n);
    esticador.setMaxProcessSize(maximo);
    for (std::size_t i = 0; i < n; i += BLOCO_DO_STUDY) {
        const std::size_t bloco = std::min(n - i, BLOCO_DO_STUDY);
        apontarEntrada(i);
        esticador.study(entradas.data(), bloco, i + bloco >= n);
    }

    // O pedalboard reserva n / fator amostras (truncado) e cresce a saída a cada retrieve.
    const auto esperadas = static_cast<std::size_t>(static_cast<double>(n) / fator);
    for (auto &canal : saida.dados) canal.reserve(esperadas + 1);
    std::vector<float *> saidas(canais);

    // O laço do pedalboard, chamada por chamada. No R2 sem threads, available() processa os blocos pendentes, então até as
    // chamadas de available() seguem as dele: a condição do laço, o teste, o tamanho da saída e o pedido do retrieve.
    for (std::size_t i = 0; esticador.available() > 0 || i < n;) {
        if (i < n) {
            const std::size_t bloco = std::min(maximo, n - i);
            apontarEntrada(i);
            esticador.process(entradas.data(), bloco, i + bloco >= n);
            i += bloco;
        }
        if (esticador.available() > 0) {
            const std::size_t inicio = saida.dados[0].size();
            const auto novas = static_cast<std::size_t>(esticador.available());
            for (std::size_t c = 0; c < canais; ++c) {
                saida.dados[c].resize(inicio + novas);
                saidas[c] = saida.dados[c].data() + inicio;
            }
            const auto pedidas = static_cast<std::size_t>(std::max(esticador.available(), 0));
            if (esticador.retrieve(saidas.data(), std::min(pedidas, novas)) == 0) {  // o pedalboard ficaria em laço infinito
                throw std::runtime_error("time_stretch: o Rubber Band anunciou amostras e não entregou nenhuma.");
            }
        }
    }
    if (esticador.available() > 0) {
        throw std::runtime_error("time_stretch: sobraram amostras depois do fim do esticamento.");
    }

    saida.amostras = static_cast<std::int64_t>(saida.dados[0].size());
    return saida;
}

}  // namespace

Audio afinarComFormantes(const Audio &entrada, double taxa, double semitons) {
    OpcoesTimeStretch opcoes;
    opcoes.preservarFormantes = true;
    return timeStretch(entrada, taxa, 1.0, semitons, opcoes);
}

}  // namespace remix
