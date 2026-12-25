#include "midi/midi.hpp"

#include <algorithm>
#include <cmath>
#include <filesystem>
#include <fstream>
#include <tuple>

#include "comum/erros.hpp"
#include "render/grade.hpp"
#include "render/programacao.hpp"

namespace remix {
namespace {

constexpr int TICKS_COMPASSO = TPQN * 4;
constexpr int TICKS_PASSO = TPQN / 4;

struct NotaMidi {
    std::int64_t inicio;
    std::int64_t duracao;
    int nota;
    int velocidade;
};

struct EventoMidi {
    std::int64_t tick;
    int prioridade;
    std::vector<std::uint8_t> bytes;
};

using Bytes = std::vector<std::uint8_t>;

void anexar(Bytes &destino, const Bytes &origem) { destino.insert(destino.end(), origem.begin(), origem.end()); }

void anexarInteiro(Bytes &destino, std::uint32_t valor, int bytes) {
    for (int i = bytes - 1; i >= 0; --i) destino.push_back(static_cast<std::uint8_t>((valor >> (8 * i)) & 0xFF));
}

Bytes vlq(std::int64_t valor) {
    valor = std::max<std::int64_t>(0, valor);
    std::vector<std::uint8_t> grupos = {static_cast<std::uint8_t>(valor & 0x7F)};
    valor >>= 7;
    while (valor != 0) {
        grupos.push_back(static_cast<std::uint8_t>((valor & 0x7F) | 0x80));
        valor >>= 7;
    }
    return Bytes(grupos.rbegin(), grupos.rend());
}

Bytes metaTexto(std::uint8_t tipo, const std::string &texto) {
    Bytes b = {0xFF, tipo};
    anexar(b, vlq(static_cast<std::int64_t>(texto.size())));
    b.insert(b.end(), texto.begin(), texto.end());
    return b;
}

Bytes metaTempo(double bpm) {
    const auto us = std::max<std::int64_t>(1, static_cast<std::int64_t>(std::nearbyint(60000000.0 / bpm)));
    Bytes b = {0xFF, 0x51, 0x03};
    anexarInteiro(b, static_cast<std::uint32_t>(us), 3);
    return b;
}

int velocidadeMidi(double ganho) {
    return std::max(1, std::min(127, static_cast<int>(std::nearbyint(ganho * 100.0))));
}

double velocidadeDoSimbolo(char simbolo) { return simbolo == 'x' ? 1.0 : 0.45; }

Bytes montarFaixaDeEventos(const std::string &nome, std::vector<EventoMidi> eventos) {
    eventos.insert(eventos.begin(), EventoMidi{0, -1, metaTexto(0x03, nome)});
    std::ranges::stable_sort(eventos, [](const EventoMidi &a, const EventoMidi &b) { return std::tie(a.tick, a.prioridade) < std::tie(b.tick, b.prioridade); });
    Bytes corpo;
    std::int64_t ultimo = 0;
    for (const auto &e : eventos) {
        anexar(corpo, vlq(e.tick - ultimo));
        anexar(corpo, e.bytes);
        ultimo = e.tick;
    }
    anexar(corpo, {0x00, 0xFF, 0x2F, 0x00});  // End of Track
    Bytes faixa = {'M', 'T', 'r', 'k'};
    anexarInteiro(faixa, static_cast<std::uint32_t>(corpo.size()), 4);
    anexar(faixa, corpo);
    return faixa;
}

Bytes montarFaixaDeNotas(const std::string &nome, int canal, int programa, const std::vector<NotaMidi> &notas) {
    std::vector<EventoMidi> eventos;
    if (programa >= 0) eventos.push_back({0, 0, {static_cast<std::uint8_t>(0xC0 | (canal & 0x0F)), static_cast<std::uint8_t>(programa & 0x7F)}});
    // Note Off (prioridade 1) vem antes de Note On (prioridade 2) no mesmo tick para evitar sobreposição
    for (const auto &n : notas) {
        const auto nota = static_cast<std::uint8_t>(std::max(0, std::min(127, n.nota)));
        const auto vel = static_cast<std::uint8_t>(std::max(1, std::min(127, n.velocidade)));
        eventos.push_back({n.inicio, 2, {static_cast<std::uint8_t>(0x90 | (canal & 0x0F)), nota, vel}});
        eventos.push_back({n.inicio + std::max<std::int64_t>(1, n.duracao), 1, {static_cast<std::uint8_t>(0x80 | (canal & 0x0F)), nota, 0}});
    }
    return montarFaixaDeEventos(nome, std::move(eventos));
}

bool temEfeito(const SecaoDoPlano &secao, Efeito e) { return std::ranges::find(secao.fx, e) != secao.fx.end(); }

struct Batida {
    int compasso;
    int passo;
    char simbolo;
};

std::vector<Batida> batidasDe(const std::string &padrao, int compassos) {
    std::vector<Batida> batidas;
    for (int k = 0; k < compassos; ++k) {
        const auto p = padraoDoCompasso(padrao, k);
        for (std::size_t i = 0; i < p.size(); ++i) {
            if (p[i] != '.') batidas.push_back({k, static_cast<int>(i), p[i]});
        }
    }
    return batidas;
}

}  // namespace

std::vector<std::uint8_t> montarMidi(const Plano &plano, const Analise &analise, const Escala *escalaDasFlags) {
    const Tonalidade tom = plano.tom.value_or(analise.tonalidade);
    const double swing = plano.swing;
    const auto tickDoPasso = [&](int compasso, int passo) -> std::int64_t {
        const double atraso = passo % 2 == 1 ? swing : 0.0;
        return static_cast<std::int64_t>(compasso) * TICKS_COMPASSO +
               static_cast<std::int64_t>(std::nearbyint((static_cast<double>(passo) + atraso) * TICKS_PASSO));
    };

    std::vector<EventoMidi> meta = {{0, 0, metaTempo(plano.bpm)}, {0, 1, {0xFF, 0x58, 0x04, 0x04, 0x02, 0x18, 0x08}}};  // compasso 4/4
    std::vector<NotaMidi> chops;
    int inicio = 0;
    for (const auto &secao : plano.secoes) {
        const std::int64_t tSecao = static_cast<std::int64_t>(inicio) * TICKS_COMPASSO;
        const std::int64_t tFimSecao = static_cast<std::int64_t>(inicio + secao.compassos) * TICKS_COMPASSO;
        const std::int64_t limitePausa = temEfeito(secao, Efeito::pausaAntesDoDrop) ? tFimSecao - TPQN : tFimSecao;
        meta.push_back({tSecao, 2, metaTexto(0x06, secao.nome)});

        // Vocal chops (melodia alvo em MIDI)
        if (secao.chops && !secao.chops->padrao.empty()) {
            const Escala &escala = escalaDasFlags ? *escalaDasFlags : escalaDoModo(tom.modo);
            int base = 60 + (tom.tonica % 12);
            if (base > 66) base -= 12;
            const auto batidas = batidasDe(secao.chops->padrao, secao.compassos);
            for (std::size_t n = 0; n < batidas.size(); ++n) {
                const auto [k, i, simbolo] = batidas[n];
                const std::int64_t t0 = tickDoPasso(inicio + k, i);
                if (t0 >= limitePausa) continue;
                std::int64_t t1 = n + 1 < batidas.size() ? tickDoPasso(inicio + batidas[n + 1].compasso, batidas[n + 1].passo) : tFimSecao;
                t1 = std::min({t1, limitePausa, t0 + 2 * TICKS_PASSO});
                const int grau = secao.chops->graus[n % secao.chops->graus.size()];
                const int nota = base + escala[static_cast<std::size_t>(((grau - 1) % 7 + 7) % 7)] + 12 * ((grau - 1) / 7) + plano.transporSemitons;
                const auto dur = std::max<std::int64_t>(30, static_cast<std::int64_t>(static_cast<double>(t1 - t0) * 0.92));
                chops.push_back({t0, dur, nota, velocidadeMidi(velocidadeDoSimbolo(simbolo) * secao.chops->volume)});
            }
        }
        inicio += secao.compassos;
    }

    std::vector<Bytes> faixas = {montarFaixaDeEventos("Estrutura", std::move(meta))};
    if (!chops.empty()) faixas.push_back(montarFaixaDeNotas("Vocal Chops", 5, 54, chops));

    Bytes arquivo = {'M', 'T', 'h', 'd'};
    anexarInteiro(arquivo, 6, 4);
    anexarInteiro(arquivo, 1, 2);
    anexarInteiro(arquivo, static_cast<std::uint32_t>(faixas.size()), 2);
    anexarInteiro(arquivo, TPQN, 2);
    for (const auto &f : faixas) anexar(arquivo, f);
    return arquivo;
}

void exportarMidi(const Plano &plano, const Analise &analise, const std::string &caminho, const Escala *escala) {
    const auto bytes = montarMidi(plano, analise, escala);
    namespace fs = std::filesystem;
    const fs::path destino(caminho);
    std::error_code ec;
    if (destino.has_parent_path()) fs::create_directories(destino.parent_path(), ec);
    const fs::path temporario = destino.string() + ".tmp";
    {
        std::ofstream saida(temporario, std::ios::binary | std::ios::trunc);
        saida.write(reinterpret_cast<const char *>(bytes.data()), static_cast<std::streamsize>(bytes.size()));
        saida.flush();
        if (!saida) {
            fs::remove(temporario, ec);
            throw ErroDeArquivo("Não foi possível gravar o MIDI em " + caminho + ".");
        }
    }
    fs::rename(temporario, destino, ec);
    if (ec) {
        fs::remove(temporario, ec);
        throw ErroDeArquivo("Não foi possível gravar o MIDI em " + caminho + ".");
    }
}

}  // namespace remix
