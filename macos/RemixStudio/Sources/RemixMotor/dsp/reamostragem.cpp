#include "dsp/reamostragem.hpp"

#include <algorithm>
#include <cmath>
#include <vector>

#include "comum/erros.hpp"
#include "soxr.h"

namespace remix::dsp {
namespace {

// Um canal pelo soxr HQ, em float32: processa tudo e esvazia (flush), depois ajusta para `esperado` amostras.
std::vector<float> reamostrar_canal(const float *x, std::int64_t n, double taxa_in, double taxa_out, std::int64_t esperado) {
    const soxr_io_spec_t io = soxr_io_spec(SOXR_FLOAT32_I, SOXR_FLOAT32_I);
    const soxr_quality_spec_t q = soxr_quality_spec(SOXR_HQ, 0);
    const soxr_runtime_spec_t rt = soxr_runtime_spec(1);
    soxr_error_t erro = nullptr;
    soxr_t s = soxr_create(taxa_in, taxa_out, 1, &erro, &io, &q, &rt);
    if (erro || !s) throw ErroDeEntrada(std::string("soxr_create: ") + (erro ? erro : "falhou"));
    struct Guarda {
        soxr_t s;
        ~Guarda() { soxr_delete(s); }
    } guarda{s};

    std::vector<float> saida(static_cast<std::size_t>(esperado) + 4096);
    std::size_t total = 0;
    std::size_t feito_in = 0;
    while (static_cast<std::int64_t>(feito_in) < n) {
        std::size_t consumido = 0, produzido = 0;
        if (total + 4096 > saida.size()) saida.resize(saida.size() * 2);
        erro = soxr_process(s, x + feito_in, static_cast<std::size_t>(n) - feito_in, &consumido, saida.data() + total, saida.size() - total, &produzido);
        if (erro) throw ErroDeEntrada(std::string("soxr_process: ") + erro);
        feito_in += consumido;
        total += produzido;
        if (consumido == 0 && produzido == 0) break;
    }
    while (true) {  // flush: a cauda do filtro
        std::size_t produzido = 0;
        if (total + 4096 > saida.size()) saida.resize(saida.size() * 2);
        erro = soxr_process(s, nullptr, 0, nullptr, saida.data() + total, saida.size() - total, &produzido);
        if (erro) throw ErroDeEntrada(std::string("soxr_process: ") + erro);
        if (produzido == 0) break;
        total += produzido;
    }
    saida.resize(static_cast<std::size_t>(esperado), 0.0f);  // util.fix_length: trunca ou completa com zeros
    if (total < static_cast<std::size_t>(esperado)) std::fill(saida.begin() + static_cast<long>(total), saida.end(), 0.0f);
    return saida;
}

}  // namespace

Audio reamostrar(const Audio &entrada, double taxa, const Cancelamento *cancelamento) {
    if (!(taxa > 0) || !(entrada.taxa > 0)) throw ErroDeEntrada("reamostrar: taxa inválida.");
    if (entrada.taxa == taxa) return entrada;
    const double razao = taxa / entrada.taxa;
    const std::int64_t esperado = static_cast<std::int64_t>(std::ceil(static_cast<double>(entrada.amostras) * razao));
    Audio saida(entrada.canais, esperado, taxa);
    for (int32_t c = 0; c < entrada.canais; ++c) {
        if (cancelamento) cancelamento->verificar();
        const auto canal = reamostrar_canal(entrada.canal(c), entrada.amostras, entrada.taxa, taxa, esperado);
        std::copy(canal.begin(), canal.end(), saida.canal(c));
    }
    return saida;
}

Audio para_mono(const Audio &entrada) {
    Audio saida(1, entrada.amostras, entrada.taxa);
    if (entrada.canais == 1) {
        std::copy(entrada.canal(0), entrada.canal(0) + entrada.amostras, saida.canal(0));
        return saida;
    }
    const float n = static_cast<float>(entrada.canais);
    for (std::int64_t i = 0; i < entrada.amostras; ++i) {
        float acc = 0.0f;  // identidade do add; o np.mean soma as linhas em sequência e divide por n
        for (int32_t c = 0; c < entrada.canais; ++c) acc += entrada.canal(c)[i];
        saida.canal(0)[i] = acc / n;
    }
    return saida;
}

Audio converter(const Audio &entrada, double taxa, int canais, const Cancelamento *cancelamento) {
    if (canais != 1 && canais != 2) throw ErroDeEntrada("rm_audio_converter: canais precisa ser 1 ou 2.");
    if (entrada.canais < 1) throw ErroDeEntrada("rm_audio_converter: áudio sem canais.");
    if (canais == 1) return reamostrar(para_mono(entrada), taxa, cancelamento);
    Audio base = entrada;
    if (base.canais > 2) {  // fica com os dois primeiros
        base.canais = 2;
        base.dados.resize(2);
    }
    Audio r = reamostrar(base, taxa, cancelamento);
    if (r.canais == 1) {  // mono vira estéreo com o mesmo conteúdo
        r.canais = 2;
        r.dados.push_back(r.dados[0]);
    }
    return r;
}

}  // namespace remix::dsp
