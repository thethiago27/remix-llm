#include "midi/midi.hpp"

#include <algorithm>
#include <cctype>
#include <cmath>
#include <filesystem>
#include <fstream>
#include <array>
#include <map>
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

Bytes montarFaixaDeNotas(const std::string &nome, int canal, int programa, const std::vector<NotaMidi> &notas,
                         const std::vector<std::pair<std::int64_t, int>> &mudancasDePrograma = {}) {
    std::vector<EventoMidi> eventos;
    if (programa >= 0) eventos.push_back({0, 0, {static_cast<std::uint8_t>(0xC0 | (canal & 0x0F)), static_cast<std::uint8_t>(programa & 0x7F)}});
    for (const auto &[tick, valor] : mudancasDePrograma) {
        eventos.push_back({tick, 0, {static_cast<std::uint8_t>(0xC0 | (canal & 0x0F)), static_cast<std::uint8_t>(valor & 0x7F)}});
    }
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

std::string capitalizar(std::string_view texto) {
    std::string s(texto);
    for (std::size_t i = 0; i < s.size(); ++i) s[i] = static_cast<char>(i == 0 ? std::toupper(static_cast<unsigned char>(s[i])) : std::tolower(static_cast<unsigned char>(s[i])));
    return s;
}

int programaDoInstrumento(std::string_view nome) {
    if (nome == "piano") return 0;
    if (nome == "orgao") return 17;
    if (nome == "supersaw") return 81;
    // paleta 2 (F-PALETA-2, tarefa 46.8), programas General MIDI contados do 0
    if (nome == "pad") return 89;   // Pad 2 (warm)
    if (nome == "stab") return 62;  // Synth Brass 1
    if (nome == "lead") return 81;  // Lead 2 (sawtooth), como o supersaw
    if (nome == "acid") return 38;  // Synth Bass 1, o do baixo
    if (nome == "sino") return 14;  // Tubular Bells
    if (nome == "guitarra") return 30;  // Distortion Guitar
    return 80;  // pluck e o padrão do Python
}

}  // namespace

std::vector<std::uint8_t> montarMidi(const Plano &plano, const Analise &analise, const Escala *escalaDasFlags, const flags::GrooveDoPlano *groove,
                                     const std::vector<Acorde> *meioCompasso) {
    const Tonalidade tom = plano.tom.value_or(analise.tonalidade);
    const double swing = plano.swing;
    const auto tickDoPasso = [&](int compasso, int passo) -> std::int64_t {
        const double atraso = passo % 2 == 1 ? swing : 0.0;
        return static_cast<std::int64_t>(compasso) * TICKS_COMPASSO +
               static_cast<std::int64_t>(std::nearbyint((static_cast<double>(passo) + atraso) * TICKS_PASSO));
    };

    std::vector<EventoMidi> meta = {{0, 0, metaTempo(plano.bpm)}, {0, 1, {0xFF, 0x58, 0x04, 0x04, 0x02, 0x18, 0x08}}};  // compasso 4/4
    std::vector<NotaMidi> bateria, baixo, chops;
    std::vector<std::pair<std::int64_t, int>> programasDoBaixo;
    int programaAtualDoBaixo = -1;
    std::map<std::string, std::vector<NotaMidi>> sintes;  // por nome, como o `sorted` do Python
    const std::array<int, 4> NOTAS_BATERIA = plano.kit == Kit::rock ? std::array<int, 4>{36, 38, 42, 49}
                                                                      : std::array<int, 4>{36, 39, 42, 64};  // rock: kick, snare, hat, crash
    constexpr int NOTA_CAIXA_ROLO = 38;

    // F-GROOVE-SIMBOLICO (tarefa 47.1): o micro-timing em ticks, no andamento do plano
    const double ticksPorSegundo = static_cast<double>(TPQN) * plano.bpm / 60.0;
    int inicio = 0;
    std::size_t indiceDaSecao = 0;
    for (const auto &secao : plano.secoes) {
        const std::int64_t tSecao = static_cast<std::int64_t>(inicio) * TICKS_COMPASSO;
        const std::int64_t tFimSecao = static_cast<std::int64_t>(inicio + secao.compassos) * TICKS_COMPASSO;
        const std::int64_t limitePausa = temEfeito(secao, Efeito::pausaAntesDoDrop) ? tFimSecao - TPQN : tFimSecao;
        meta.push_back({tSecao, 2, metaTexto(0x06, secao.nome)});
        const Secao *fonte = secao.fonte.empty() ? nullptr : analise.secao(secao.fonte);

        // Bateria (canal 10 GM = índice 9)
        const std::string *padroes[4] = {&secao.kick, &secao.clap, &secao.hat, &secao.perc};
        for (int k = 0; k < secao.compassos; ++k) {
            const bool virada = temEfeito(secao, Efeito::virada) && k == secao.compassos - 1;
            if (groove) {
                // a mesma bateria do render (render/flags/groove_simbolico.hpp), com a caixa do rolo nos fills
                std::array<std::string, 4> doCompasso;
                for (int nome = 0; nome < 4; ++nome) doCompasso[static_cast<std::size_t>(nome)] = std::string(padraoDoCompasso(*padroes[nome], k));
                if (virada) doCompasso[1] = std::string(PASSOS_POR_COMPASSO, 'x');
                const bool ocupado = flags::ultimoCompassoOcupado(secao, k, groove->temBreque(indiceDaSecao));
                for (const auto &golpe : flags::bateriaComGroove(doCompasso, secao, plano.kit, k, groove->daSecao(indiceDaSecao), ocupado)) {
                    const int peca = static_cast<int>(golpe.peca);
                    const std::int64_t t0 = std::max<std::int64_t>(
                        0, tickDoPasso(inicio + k, golpe.passo) + static_cast<std::int64_t>(std::nearbyint(golpe.atrasoS * ticksPorSegundo)));
                    if (t0 >= limitePausa) continue;
                    double ganho = velocidadeDoSimbolo(golpe.simbolo) * golpe.ganho;
                    if (peca == 1 && virada) ganho *= 0.3 + 0.7 * static_cast<double>(golpe.passo) / (PASSOS_POR_COMPASSO - 1);
                    bateria.push_back({t0, TICKS_PASSO / 2, peca < 4 ? NOTAS_BATERIA[peca] : NOTA_CAIXA_ROLO, velocidadeMidi(ganho)});
                }
            }
            for (int nome = 0; nome < 4 && !groove; ++nome) {
                std::string padrao(padraoDoCompasso(*padroes[nome], k));
                if (virada && nome == 1) padrao = std::string(PASSOS_POR_COMPASSO, 'x');
                for (std::size_t i = 0; i < padrao.size(); ++i) {
                    if (padrao[i] == '.') continue;
                    const std::int64_t t0 = tickDoPasso(inicio + k, static_cast<int>(i));
                    if (t0 >= limitePausa) continue;
                    double ganho = velocidadeDoSimbolo(padrao[i]);
                    if (nome == 1 && virada) ganho *= 0.3 + 0.7 * static_cast<double>(i) / (PASSOS_POR_COMPASSO - 1);
                    bateria.push_back({t0, TICKS_PASSO / 2, NOTAS_BATERIA[nome], velocidadeMidi(ganho)});
                }
            }
            if (temEfeito(secao, Efeito::roloDeCaixa)) {
                const double fracao = static_cast<double>(k) / secao.compassos;
                const double passo = fracao < 0.25 ? 4.0 : (fracao < 0.5 ? 2.0 : (k < secao.compassos - 1 ? 1.0 : 0.5));
                for (int j = 0; j < static_cast<int>(PASSOS_POR_COMPASSO / passo); ++j) {
                    const double deslocamento = static_cast<double>(j) * passo / PASSOS_POR_COMPASSO;
                    const double progresso = (k + deslocamento) / secao.compassos;
                    const auto t0 = static_cast<std::int64_t>(std::nearbyint(((inicio + k) + deslocamento) * TICKS_COMPASSO));
                    if (t0 < limitePausa) {
                        bateria.push_back({t0, std::max<std::int64_t>(30, static_cast<std::int64_t>(TICKS_PASSO * passo * 0.5)), NOTA_CAIXA_ROLO,
                                           velocidadeMidi(0.2 + 0.75 * progresso)});
                    }
                }
            }
        }

        // Baixo. O programa da primeira seção com baixo vai no tick 0, como no Python (um plano sem o baixo elétrico dá os bytes de sempre);
        // depois, um evento de programa no começo de cada seção que troca de timbre, na mesma faixa.
        if (!secao.baixo.padrao.empty()) {
            const int programa = secao.baixo.timbre == TimbreDoBaixo::baixoEletrico ? 34 : 38;  // Electric Bass (pick) ou Synth Bass 1
            if (programa != programaAtualDoBaixo) {
                programasDoBaixo.push_back({programasDoBaixo.empty() ? 0 : tSecao, programa});
                programaAtualDoBaixo = programa;
            }
            std::vector<int> midis;
            for (int k = 0; k < secao.compassos; ++k) {
                midis.push_back(resolverNotaBaixo(analise, tom, secao, fonte, k, plano.transporSemitons, escalaDasFlags, meioCompasso));
            }
            // as batidas com a nota de cada uma: a do compasso, ou, com a F-GROOVE-SIMBOLICO (tarefa 47.1), as aproximações do render
            std::vector<flags::BatidaDoBaixo> batidas;
            if (groove) {
                std::vector<std::tuple<int, int, char>> doPadrao;
                for (const auto &b : batidasDe(secao.baixo.padrao, secao.compassos)) doPadrao.emplace_back(b.compasso, b.passo, b.simbolo);
                batidas = flags::baixoComGroove(doPadrao, midis, groove->daSecao(indiceDaSecao), tom, escalaDasFlags);
            } else {
                for (const auto &b : batidasDe(secao.baixo.padrao, secao.compassos)) {
                    batidas.push_back({b.compasso, b.passo, b.simbolo, midis[static_cast<std::size_t>(b.compasso)]});
                }
            }
            for (std::size_t n = 0; n < batidas.size(); ++n) {
                const auto [k, i, simbolo, midi] = batidas[n];
                const std::int64_t t0 = tickDoPasso(inicio + k, i);
                if (t0 >= limitePausa) continue;
                std::int64_t t1;
                if (n + 1 < batidas.size()) {
                    const auto &prox = batidas[n + 1];
                    t1 = tickDoPasso(inicio + prox.compasso, prox.passo);
                    if (prox.compasso > k && midis[static_cast<std::size_t>(k) + 1] != midis[static_cast<std::size_t>(k)]) {
                        t1 = std::min<std::int64_t>(t1, static_cast<std::int64_t>(inicio + k + 1) * TICKS_COMPASSO);
                    }
                } else {
                    t1 = tFimSecao;
                }
                t1 = std::min({t1, limitePausa, t0 + TICKS_COMPASSO});
                const auto dur = std::max<std::int64_t>(30, static_cast<std::int64_t>(static_cast<double>(t1 - t0) * 0.95));
                baixo.push_back({t0, dur, midi, velocidadeMidi(velocidadeDoSimbolo(simbolo) * secao.baixo.volume)});
            }
        }

        // Sintes (com voice-leading e tétrades idênticos ao render; com a F-GROOVE-SIMBOLICO, tarefa 47.2, o piso, a dobra e o micro-timing
        // dos arpejos do render)
        const std::optional<flags::GrooveDaSecao> grooveDosSintes = groove ? std::optional(groove->daSecao(indiceDaSecao)) : std::nullopt;
        for (std::size_t c = 0; c < secao.sintes.size(); ++c) {
            const auto &camada = secao.sintes[c];
            auto &lista = sintes[std::string(nome(camada.instrumento))];
            const auto batidas = batidasDe(camada.padrao, secao.compassos);
            std::vector<double> acordeAnterior;
            for (std::size_t n = 0; n < batidas.size(); ++n) {
                const auto [k, i, simbolo] = batidas[n];
                const std::int64_t naGrade = tickDoPasso(inicio + k, i);
                std::int64_t t1 = n + 1 < batidas.size() ? tickDoPasso(inicio + batidas[n + 1].compasso, batidas[n + 1].passo) : tFimSecao;
                t1 = std::min(t1, limitePausa);
                // a duração é a da grade, como no render; só o começo sai dela
                const auto dur = std::max<std::int64_t>(30, static_cast<std::int64_t>(static_cast<double>(t1 - naGrade) * 0.95));
                std::int64_t t0 = naGrade;
                if (grooveDosSintes) {
                    t0 = std::max<std::int64_t>(
                        0, naGrade + static_cast<std::int64_t>(std::nearbyint(flags::atrasoDoSinte(secao, c, k, i, *grooveDosSintes) * ticksPorSegundo)));
                }
                if (naGrade >= limitePausa || t0 >= limitePausa) continue;
                auto notas = resolverNotasCamada(analise, tom, camada, secao, fonte, k, static_cast<int>(n), plano.transporSemitons, acordeAnterior,
                                                 escalaDasFlags, grooveDosSintes ? flags::pisoDaConducao(secao) : 0, meioCompasso, i);
                if (camada.papel == Papel::acordes) acordeAnterior = notas;
                if (grooveDosSintes && flags::comDobra(secao, camada, k, *grooveDosSintes)) flags::dobrarNaOitava(notas);
                const int vel = velocidadeMidi(velocidadeDoSimbolo(simbolo) * camada.volume);
                if (ehMonofonico(camada.instrumento)) {  // o lead e o acid da paleta 2 tocam só a mais aguda, como no render
                    if (!notas.empty()) lista.push_back({t0, dur, static_cast<int>(std::nearbyint(*std::ranges::max_element(notas))), vel});
                    continue;
                }
                for (double nota : notas) lista.push_back({t0, dur, static_cast<int>(std::nearbyint(nota)), vel});
            }
        }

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
        ++indiceDaSecao;
    }

    std::vector<Bytes> faixas = {montarFaixaDeEventos("Estrutura", std::move(meta))};
    if (!bateria.empty()) faixas.push_back(montarFaixaDeNotas("Bateria", 9, -1, bateria));
    if (!baixo.empty()) faixas.push_back(montarFaixaDeNotas("Baixo", 0, -1, baixo, programasDoBaixo));
    int indice = 1;
    for (const auto &[instrumento, notas] : sintes) {
        if (!notas.empty()) {
            const int canal = indice < 9 ? indice : indice + 1;  // pula o canal 9 (bateria GM)
            faixas.push_back(montarFaixaDeNotas(capitalizar(instrumento), canal % 16, programaDoInstrumento(instrumento), notas));
        }
        ++indice;
    }
    if (!chops.empty()) faixas.push_back(montarFaixaDeNotas("Vocal Chops", 5, 54, chops));

    Bytes arquivo = {'M', 'T', 'h', 'd'};
    anexarInteiro(arquivo, 6, 4);
    anexarInteiro(arquivo, 1, 2);
    anexarInteiro(arquivo, static_cast<std::uint32_t>(faixas.size()), 2);
    anexarInteiro(arquivo, TPQN, 2);
    for (const auto &f : faixas) anexar(arquivo, f);
    return arquivo;
}

void exportarMidi(const Plano &plano, const Analise &analise, const std::string &caminho, const Escala *escala, const flags::GrooveDoPlano *groove,
                  const std::vector<Acorde> *meioCompasso) {
    const auto bytes = montarMidi(plano, analise, escala, groove, meioCompasso);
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
