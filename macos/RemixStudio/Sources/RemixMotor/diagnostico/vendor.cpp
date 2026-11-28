// Provas dos spikes da Fase 2 (R3 e R10): cada biblioteca vendorizada compila, liga e roda.
#include <algorithm>
#include <cmath>
#include <vector>

#include "diagnostico/registro.hpp"

#pragma clang diagnostic ignored "-Wdeprecated-enum-enum-conversion"
#pragma clang diagnostic ignored "-Wenum-enum-conversion"
#include <Eigen/Dense>
#include "model.hpp"
#include "RubberBandStretcher.h"
#include "soxr.h"

namespace remix::diagnostico {

void registrar_vendor(Registro &r) {
    // Rubber Band R3 (finer): versão do motor (3) e razão de amostras de saída por entrada ao esticar um tom de 440 Hz por 1,25.
    r["vendor_rubberband"] = [](Contexto &c) {
        using RB = RubberBand::RubberBandStretcher;
        const std::size_t sr = 44100, n = 44100;
        RB st(sr, 1, RB::OptionEngineFiner | RB::OptionProcessOffline, 1.25, 1.0);
        std::vector<float> x(n);
        for (std::size_t i = 0; i < n; ++i) x[i] = 0.5f * std::sin(2.0 * M_PI * 440.0 * static_cast<double>(i) / sr);
        st.setExpectedInputDuration(n);
        const float *entrada[1] = {x.data()};
        st.study(entrada, n, true);
        st.process(entrada, n, true);
        std::size_t total = 0;
        std::vector<float> saida(4096);
        float *ponteiro[1] = {saida.data()};
        while (true) {
            const int disponivel = st.available();
            if (disponivel <= 0) break;
            total += st.retrieve(ponteiro, std::min<std::size_t>(static_cast<std::size_t>(disponivel), saida.size()));
        }
        c.saida = {{"motor", st.getEngineVersion()}, {"razao", static_cast<double>(total) / static_cast<double>(n)}};
    };
    // libsoxr HQ (a receita do `soxr_hq` do librosa): 44.100 -> 22.050 Hz em float32.
    r["vendor_soxr"] = [](Contexto &c) {
        const std::size_t n = 44100;
        std::vector<float> x(n), y(n / 2 + 64);
        for (std::size_t i = 0; i < n; ++i) x[i] = 0.5f * std::sin(2.0 * M_PI * 440.0 * static_cast<double>(i) / 44100.0);
        const soxr_io_spec_t io = soxr_io_spec(SOXR_FLOAT32_I, SOXR_FLOAT32_I);
        const soxr_quality_spec_t q = soxr_quality_spec(SOXR_HQ, 0);
        std::size_t feito_in = 0, feito_out = 0;
        const soxr_error_t erro = soxr_oneshot(44100.0, 22050.0, 1, x.data(), n, &feito_in, y.data(), y.size(), &feito_out, &io, &q, nullptr);
        float pico = 0.0f;
        for (std::size_t i = 0; i < feito_out; ++i) pico = std::max(pico, std::fabs(y[i]));
        c.saida = {{"erro", erro ? std::string(erro) : std::string()}, {"amostras", feito_out}, {"pico", static_cast<double>(pico)}};
    };
    // demucs.cpp + Eigen com o BLAS do Accelerate (EIGEN_USE_BLAS): produto de matrizes e um símbolo do demucs.cpp.
    r["vendor_demucs"] = [](Contexto &c) {
        Eigen::MatrixXf a = Eigen::MatrixXf::Ones(8, 8), b = Eigen::MatrixXf::Ones(8, 8);
        const Eigen::MatrixXf p = a * b;
        c.saida = {{"soma", static_cast<double>(p.sum())}, {"bytes_do_modelo", sizeof(demucscpp::demucs_model)}};
    };
}

}  // namespace remix::diagnostico
