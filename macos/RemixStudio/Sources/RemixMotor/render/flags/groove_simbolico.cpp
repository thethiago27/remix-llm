// F-GROOVE-SIMBOLICO (tarefa 47.1): o registro da flag, a leitura de `secoes[].groove` e as funções puras da bateria e do baixo com o groove,
// que o render (programacao_render.cpp) e a exportação MIDI (midi/midi.cpp) chamam igual.
#include "render/flags/groove_simbolico.hpp"

#include <algorithm>
#include <cmath>
#include <string>
#include <tuple>

#include "comum/erros.hpp"
#include "comum/pcg64.hpp"
#include "render/grade.hpp"

namespace remix::flags {
namespace {

constexpr double ATRASO_MAXIMO_S = 0.006;  // o micro-timing do hat e do perc com humanizar 1 (o design: ±6 ms)
constexpr int MI1 = 28;
constexpr int RE_SUSTENIDO_2 = 39;
constexpr double GANHO_DO_FANTASMA = 0.6;  // o hat fantasma da variação, por cima da velocidade do 'o'

bool temOEfeito(const SecaoDoPlano &secao, Efeito e) { return std::ranges::find(secao.fx, e) != secao.fx.end(); }

double aleatorio(std::string_view nome, int compasso, std::string_view papel, int passo, int sorteio = 0) {
    Pcg64 gerador(sementeDoGroove(nome, compasso, papel, passo));
    double u = gerador.random();
    for (int i = 0; i < sorteio; ++i) u = gerador.random();
    return u;
}

double entre0e1(const nlohmann::json &valor, const std::string &caminho) {
    if (!valor.is_number() || !std::isfinite(valor.get<double>()) || valor.get<double>() < 0.0 || valor.get<double>() > 1.0) {
        throw ErroDeEntrada("Plano: " + caminho + " aceita um número de 0 a 1.");
    }
    return valor.get<double>();
}

GrooveDaSecao lerGrooveDaSecao(const nlohmann::json &groove, const std::string &caminho) {
    if (!groove.is_object()) {
        throw ErroDeEntrada("Plano: " + caminho + " precisa ser um objeto com 'variacao', 'fills', 'humanizar' e 'transicoes_baixo'.");
    }
    for (auto it = groove.begin(); it != groove.end(); ++it) {
        if (it.key() != "variacao" && it.key() != "fills" && it.key() != "humanizar" && it.key() != "transicoes_baixo") {
            throw ErroDeEntrada("Plano: " + caminho + " só aceita 'variacao', 'fills', 'humanizar' e 'transicoes_baixo' (recebi '" + it.key() + "').");
        }
    }
    GrooveDaSecao lido;
    if (const auto v = groove.find("variacao"); v != groove.end() && !v->is_null()) lido.variacao = entre0e1(*v, caminho + ".variacao");
    if (const auto v = groove.find("humanizar"); v != groove.end() && !v->is_null()) lido.humanizar = entre0e1(*v, caminho + ".humanizar");
    if (const auto v = groove.find("fills"); v != groove.end() && !v->is_null()) {
        if (*v == "nenhum") lido.fills = Fills::nenhum;
        else if (*v == "sutil") lido.fills = Fills::sutil;
        else if (*v == "frase") lido.fills = Fills::frase;
        else throw ErroDeEntrada("Plano: " + caminho + ".fills aceita nenhum, sutil ou frase.");
    }
    if (const auto v = groove.find("transicoes_baixo"); v != groove.end() && !v->is_null()) {
        if (!v->is_boolean()) throw ErroDeEntrada("Plano: " + caminho + ".transicoes_baixo precisa ser true ou false.");
        lido.transicoesDoBaixo = v->get<bool>();
    }
    return lido;
}

// Um golpe de fill: o passo, a peça, o símbolo e o ganho.
struct GolpeDeFill {
    int passo;
    PecaDoGroove peca;
    char simbolo;
    double ganho;
};

// Os fills de um tempo (passos 12 a 15) e de dois tempos (8 a 15), por kit. No house, a caixa do rolo e o clap fantasma, e o hat sincopado;
// no funk, o perc e o clap fantasma, sem nada no grave; no rock, só a caixa do kit. Os ganhos crescem para o tempo 1 seguinte.
std::vector<GolpeDeFill> fillDoKit(Kit kit, bool longo, int escolha) {
    using P = PecaDoGroove;
    std::vector<GolpeDeFill> fill;
    const auto crescendo = [&](P peca, std::initializer_list<int> passos, double de, double ate) {
        const auto n = static_cast<double>(passos.size());
        int j = 0;
        for (const int passo : passos) {
            fill.push_back({passo, peca, 'x', de + (ate - de) * (n > 1 ? j / (n - 1) : 1.0)});
            ++j;
        }
    };
    if (kit == Kit::house) {
        if (longo) {
            if (escolha == 0) crescendo(P::caixa, {8, 9, 10, 11, 12, 13, 14, 15}, 0.3, 0.9);
            else crescendo(P::caixa, {8, 10, 11, 12, 13, 14, 15}, 0.4, 0.9);
        } else if (escolha == 0) {
            crescendo(P::caixa, {12, 13, 14, 15}, 0.5, 0.9);
        } else if (escolha == 1) {
            crescendo(P::caixa, {13, 15}, 0.55, 0.85);
            fill.push_back({14, P::clap, 'o', 1.0});
        } else {
            fill.push_back({13, P::hat, 'x', 1.0});
            fill.push_back({15, P::hat, 'x', 1.0});
            crescendo(P::caixa, {14, 15}, 0.7, 0.9);
        }
    } else if (kit == Kit::funk) {
        if (longo) {
            if (escolha == 0) crescendo(P::perc, {8, 10, 11, 12, 13, 14, 15}, 0.4, 0.9);
            else {
                crescendo(P::perc, {8, 9, 10, 11, 12, 13, 14, 15}, 0.3, 0.9);
                fill.push_back({10, P::clap, 'o', 1.0});
            }
        } else if (escolha == 0) {
            crescendo(P::perc, {12, 13, 14, 15}, 0.5, 0.9);
        } else if (escolha == 1) {
            crescendo(P::perc, {12, 14, 15}, 0.6, 0.9);
            fill.push_back({13, P::clap, 'o', 1.0});
        } else {
            fill.push_back({13, P::clap, 'o', 1.0});
            crescendo(P::perc, {14, 15}, 0.7, 0.9);
        }
    } else {
        // No rock (F-PALETA-2), a virada é só da caixa do kit (a peça `clap`). O crash (`perc`) fica fora do fill: ele cai no tempo 1 seguinte,
        // pelo padrão do plano, e um crash no passo 15 soaria uma semicolcheia antes dele.
        if (longo) {
            if (escolha == 0) crescendo(P::clap, {8, 10, 12, 13, 14, 15}, 0.4, 0.9);
            else crescendo(P::clap, {8, 9, 10, 11, 12, 13, 14, 15}, 0.3, 0.9);
        } else if (escolha == 0) {
            crescendo(P::clap, {12, 13, 14, 15}, 0.5, 0.9);
        } else if (escolha == 1) {
            crescendo(P::clap, {12, 14}, 0.7, 0.9);  // o 4 e o "e" do 4, a puxada do punk
        } else {
            fill.push_back({13, P::clap, 'o', 1.0});
            crescendo(P::clap, {14, 15}, 0.7, 0.9);
        }
    }
    return fill;
}

bool naEscala(int nota, const Tonalidade &tom, const Escala &escala) {
    const int classe = ((nota - tom.tonica) % 12 + 12) % 12;
    return std::ranges::find(escala, classe) != escala.end();
}

}  // namespace

GrooveDaSecao GrooveDoPlano::daSecao(std::size_t indice) const {
    return indice < campos.size() && campos[indice] ? *campos[indice] : GrooveDaSecao{};
}

GrooveDoPlano lerGroove(const nlohmann::json &plano) {
    GrooveDoPlano lido;
    const auto secoes = plano.find("secoes");
    if (secoes == plano.end() || !secoes->is_array()) return lido;
    for (std::size_t i = 0; i < secoes->size(); ++i) {
        const auto &secao = (*secoes)[i];
        const auto groove = secao.is_object() ? secao.find("groove") : secao.end();
        if (!secao.is_object() || groove == secao.end() || groove->is_null()) {
            lido.campos.emplace_back(std::nullopt);
            continue;
        }
        lido.campos.emplace_back(lerGrooveDaSecao(*groove, "secoes[" + std::to_string(i) + "].groove"));
    }
    return lido;
}

std::uint64_t sementeDoGroove(std::string_view nome, int compasso, std::string_view papel, int passo) {
    std::uint64_t h = 14695981039346656037ULL;
    const auto byte = [&](std::uint8_t b) {
        h ^= b;
        h *= 1099511628211ULL;
    };
    const auto inteiro = [&](int v) {
        const auto u = static_cast<std::uint32_t>(v);
        for (int i = 0; i < 4; ++i) byte(static_cast<std::uint8_t>(u >> (8 * i)));
    };
    for (const char c : nome) byte(static_cast<std::uint8_t>(c));
    byte(0);
    inteiro(compasso);
    for (const char c : papel) byte(static_cast<std::uint8_t>(c));
    byte(0);
    inteiro(passo);
    return h;
}

bool ultimoCompassoOcupado(const SecaoDoPlano &secao, int compasso, bool temBreque) {
    if (compasso != secao.compassos - 1) return false;
    return temBreque || temOEfeito(secao, Efeito::virada) || temOEfeito(secao, Efeito::roloDeCaixa) ||
           temOEfeito(secao, Efeito::pausaAntesDoDrop) || temOEfeito(secao, Efeito::paradaDeFita);
}

std::vector<GolpeDeBateria> bateriaComGroove(const std::array<std::string, 4> &padroes, const SecaoDoPlano &secao, Kit kit, int compasso,
                                             const GrooveDaSecao &groove, bool ocupado) {
    // o fill do compasso: no fim de cada frase de 4 compassos (frase) ou de 8 (sutil), em seções de 8 compassos ou mais. A seção com rolo de
    // caixa não tem fill nenhum: o rolo já toca nela inteira
    const int numero = compasso + 1;
    bool longo = false, comFill = false;
    if (secao.compassos >= 8 && !ocupado && !temOEfeito(secao, Efeito::roloDeCaixa)) {
        if (groove.fills == Fills::frase && numero % 4 == 0) {
            comFill = true;
            longo = numero % 8 == 0;
        } else if (groove.fills == Fills::sutil && numero % 8 == 0) {
            comFill = true;
        }
    }
    std::vector<GolpeDeFill> fill;
    if (comFill) {
        const int escolhas = longo ? 2 : 3;
        const int escolha = std::min(escolhas - 1, static_cast<int>(aleatorio(secao.nome, compasso, "fill", 0) * escolhas));
        fill = fillDoKit(kit, longo, escolha);
    }
    const int inicioDoFill = comFill ? (longo ? 8 : 12) : PASSOS_POR_COMPASSO;
    const bool fillUsaOPerc = std::ranges::any_of(fill, [](const GolpeDeFill &g) { return g.peca == PecaDoGroove::perc; });

    std::vector<GolpeDeBateria> golpes;
    const double h = groove.humanizar;
    // o acento e o micro-timing de um golpe do hat ou do perc: o peso métrico do passo e o desvio, sorteados pelo golpe
    const auto humanizado = [&](GolpeDeBateria golpe, std::string_view papel) {
        const double u = aleatorio(secao.nome, compasso, papel, golpe.passo);
        const double v = aleatorio(secao.nome, compasso, papel, golpe.passo, 1);
        const double peso = golpe.passo % 4 == 0 ? 1.0 : (golpe.passo % 2 == 0 ? 0.88 : 0.52 + 0.16 * u);
        golpe.ganho *= 1.0 - h * (1.0 - peso);
        golpe.atrasoS = h * ATRASO_MAXIMO_S * (2.0 * v - 1.0);
        return golpe;
    };

    for (int peca = 0; peca < 4; ++peca) {
        const std::string &padrao = padroes[static_cast<std::size_t>(peca)];
        for (std::size_t i = 0; i < padrao.size(); ++i) {
            if (padrao[i] == '.') continue;
            const int passo = static_cast<int>(i);
            const GolpeDeBateria golpe{static_cast<PecaDoGroove>(peca), passo, padrao[i], 1.0, 0.0};
            const bool noFill = passo >= inicioDoFill;
            if (peca == 2) {  // hat: sai do caminho do fill
                if (!noFill) golpes.push_back(humanizado(golpe, "hat"));
            } else if (peca == 3) {  // perc: sai do caminho do fill que o usa
                if (!(noFill && fillUsaOPerc)) golpes.push_back(humanizado(golpe, "perc"));
            } else {
                golpes.push_back(golpe);  // o kick e o clap, na grade
            }
        }
    }
    // a variação: na segunda metade das seções de 8 compassos ou mais, hats fantasmas nas semicolcheias vazias, os mesmos em todo compasso da
    // metade (sorteados pela seção e pelo passo), só onde o hat já toca ao menos duas vezes no compasso
    const std::string &hat = padroes[2];
    const auto hatsNoCompasso = std::ranges::count_if(hat, [](char c) { return c != '.'; });
    if (secao.compassos >= 8 && compasso >= secao.compassos / 2 && groove.variacao > 0.0 && hatsNoCompasso >= 2) {
        for (int passo = 1; passo < PASSOS_POR_COMPASSO && passo < inicioDoFill; passo += 2) {
            if (static_cast<std::size_t>(passo) < hat.size() && hat[static_cast<std::size_t>(passo)] != '.') continue;
            if (aleatorio(secao.nome, -1, "variacao", passo) >= 0.5 * groove.variacao) continue;
            golpes.push_back(humanizado(GolpeDeBateria{PecaDoGroove::hat, passo, 'o', GANHO_DO_FANTASMA, 0.0}, "hat"));
        }
    }
    // o fill: o clap fantasma só onde o clap do padrão não toca
    const std::string &clap = padroes[1];
    for (const auto &g : fill) {
        if (g.peca == PecaDoGroove::clap && static_cast<std::size_t>(g.passo) < clap.size() && clap[static_cast<std::size_t>(g.passo)] != '.') continue;
        golpes.push_back(GolpeDeBateria{g.peca, g.passo, g.simbolo, g.ganho, 0.0});
    }
    std::ranges::stable_sort(golpes, [](const GolpeDeBateria &a, const GolpeDeBateria &b) {
        return std::tie(a.peca, a.passo) < std::tie(b.peca, b.passo);
    });
    return golpes;
}

int notaDeAproximacao(int atual, int alvo, const Tonalidade &tom, const Escala &escala) {
    const auto valida = [&](int nota) { return nota >= MI1 && nota <= RE_SUSTENIDO_2 && nota != atual; };
    for (const int d : {-1, -2, 1, 2}) {
        if (valida(alvo + d) && naEscala(alvo + d, tom, escala)) return alvo + d;
    }
    for (const int d : {-1, 1}) {
        if (valida(alvo + d)) return alvo + d;
    }
    return alvo;
}

std::vector<BatidaDoBaixo> baixoComGroove(const std::vector<std::tuple<int, int, char>> &batidas, const std::vector<int> &midis,
                                          const GrooveDaSecao &groove, const Tonalidade &tom, const Escala *escala) {
    std::vector<BatidaDoBaixo> saida;
    saida.reserve(batidas.size() + midis.size());
    const Escala &daEscala = escala ? *escala : escalaDoModo(tom.modo);
    std::size_t n = 0;
    for (int k = 0; k < static_cast<int>(midis.size()); ++k) {
        const std::size_t primeira = saida.size();
        while (n < batidas.size() && std::get<0>(batidas[n]) == k) {
            const auto &[compasso, passo, simbolo] = batidas[n];
            saida.push_back({compasso, passo, simbolo, midis[static_cast<std::size_t>(k)]});
            ++n;
        }
        const bool troca = k + 1 < static_cast<int>(midis.size()) && midis[static_cast<std::size_t>(k) + 1] != midis[static_cast<std::size_t>(k)];
        if (!groove.transicoesDoBaixo || !troca || saida.size() == primeira) continue;
        const int atual = midis[static_cast<std::size_t>(k)];
        const int aproximacao = notaDeAproximacao(atual, midis[static_cast<std::size_t>(k) + 1], tom, daEscala);
        auto &ultima = saida.back();
        if (ultima.passo >= 14 && saida.size() - 1 != primeira) {
            ultima.midi = aproximacao;
        } else if (groove.variacao >= 0.5 && ultima.passo < PASSOS_POR_COMPASSO - 1) {
            saida.push_back({k, PASSOS_POR_COMPASSO - 1, 'o', aproximacao});
        }
    }
    return saida;
}

int pisoDaConducao(const SecaoDoPlano &secao) {
    return std::ranges::any_of(secao.baixo.padrao, [](char c) { return c != '.'; }) ? FA3 : 0;
}

bool comDobra(const SecaoDoPlano &secao, const Sinte &camada, int compasso, const GrooveDaSecao &groove) {
    return camada.papel == Papel::acordes && !ehMonofonico(camada.instrumento) && secao.compassos >= 16 && compasso >= secao.compassos / 2 &&
           groove.variacao >= 0.6;
}

void dobrarNaOitava(std::vector<double> &notas) {
    if (notas.empty()) return;
    const double dobra = *std::ranges::max_element(notas) + 12.0;
    if (dobra <= MI6) notas.push_back(dobra);
}

double atrasoDoSinte(const SecaoDoPlano &secao, std::size_t indiceDaCamada, int compasso, int passo, const GrooveDaSecao &groove) {
    if (indiceDaCamada >= secao.sintes.size() || secao.sintes[indiceDaCamada].papel != Papel::arpejo) return 0.0;
    const double v = aleatorio(secao.nome, compasso, "arpejo" + std::to_string(indiceDaCamada), passo);
    return groove.humanizar * ATRASO_MAXIMO_S * (2.0 * v - 1.0);
}

void registrar_groove_simbolico(Catalogo &catalogo) {
    DefinicaoDeFlag flag;
    flag.id = std::string(F_GROOVE_SIMBOLICO);
    flag.estado = EstadoDaFlag::padraoDoV2;  // fixa desde 22/12/2026: o app sempre a liga
    flag.sintomas = {5};
    // a bateria e o baixo mudam, e os ganhos relativos da mixagem levam junto a harmonia, os chops e os sintes (medidos contra a base) e o fx
    // e a voz (contra a música), como na F-PALETA-2
    flag.buses = {"bateria", "baixo", "sintes", "harmonia", "chops", "fx", "vocal", "midi", "master"};
    flag.camposDoPlano = {"groove"};
    catalogo.push_back(std::move(flag));
}

}  // namespace remix::flags
