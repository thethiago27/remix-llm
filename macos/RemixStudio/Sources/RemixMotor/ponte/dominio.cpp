#include "ponte/dominio.hpp"

#include <charconv>
#include <cmath>
#include <cstdint>
#include <limits>
#include <string>
#include <string_view>
#include <unordered_map>

#include "comum/erros.hpp"

namespace remix {
namespace {

using nlohmann::json;

bool ehEspacoAscii(unsigned char c) {
    return c == ' ' || c == '\t' || c == '\n' || c == '\r' || c == '\f' || c == '\v';
}

std::string_view aparar(std::string_view s) {
    std::size_t ini = 0;
    std::size_t fim = s.size();
    while (ini < fim) {
        if (ehEspacoAscii(static_cast<unsigned char>(s[ini]))) {
            ++ini;
        } else if (ini + 1 < fim && static_cast<unsigned char>(s[ini]) == 0xC2 &&
                   static_cast<unsigned char>(s[ini + 1]) == 0xA0) {
            ini += 2;
        } else {
            break;
        }
    }
    while (fim > ini) {
        if (ehEspacoAscii(static_cast<unsigned char>(s[fim - 1]))) {
            --fim;
        } else if (fim >= ini + 2 && static_cast<unsigned char>(s[fim - 2]) == 0xC2 &&
                   static_cast<unsigned char>(s[fim - 1]) == 0xA0) {
            fim -= 2;
        } else {
            break;
        }
    }
    return s.substr(ini, fim - ini);
}

const json *buscar(const json &obj, std::string_view chave) {
    const auto it = obj.find(chave);
    return it == obj.end() ? nullptr : &(*it);
}

// A leitura de um valor JSON como verdade: nulo, falso, zero, texto, lista e objeto vazios são falsos.
bool ehVerdadeiro(const json &v) {
    if (v.is_null()) return false;
    if (v.is_boolean()) return v.get<bool>();
    if (v.is_number_unsigned()) return v.get<std::uint64_t>() != 0;
    if (v.is_number_integer()) return v.get<std::int64_t>() != 0;
    if (v.is_number_float()) return v.get<double>() != 0.0;
    if (v.is_string()) return !v.get_ref<const std::string &>().empty();
    if (v.is_array() || v.is_object()) return !v.empty();
    return false;
}

std::string reprFloat(double x) {
    if (std::isnan(x)) return "nan";
    if (std::isinf(x)) return x < 0 ? "-inf" : "inf";
    if (x == 0.0) return std::signbit(x) ? "-0.0" : "0.0";

    char buf[64];
    const auto res = std::to_chars(buf, buf + sizeof(buf), std::abs(x));
    std::string texto(buf, res.ptr);

    int expoente = 0;
    const auto posE = texto.find_first_of("eE");
    std::string mantissa = texto;
    if (posE != std::string::npos) {
        expoente = std::stoi(texto.substr(posE + 1));
        mantissa = texto.substr(0, posE);
    }
    const auto posPonto = mantissa.find('.');
    std::string inteira = posPonto == std::string::npos ? mantissa : mantissa.substr(0, posPonto);
    std::string fracao = posPonto == std::string::npos ? std::string() : mantissa.substr(posPonto + 1);
    std::string digitos = inteira + fracao;
    int decpt = static_cast<int>(inteira.size()) + expoente;

    while (digitos.size() > 1 && digitos.front() == '0') {
        digitos.erase(digitos.begin());
        --decpt;
    }
    while (digitos.size() > 1 && digitos.back() == '0') {
        digitos.pop_back();
    }

    const std::string sinal = x < 0 ? "-" : "";
    if (decpt <= -4 || decpt > 16) {
        const int expFinal = decpt - 1;
        const std::string m = digitos.size() == 1 ? digitos : digitos.substr(0, 1) + "." + digitos.substr(1);
        const std::string absExp = std::to_string(std::abs(expFinal));
        return sinal + m + "e" + (expFinal < 0 ? "-" : "+") + (absExp.size() < 2 ? "0" : "") + absExp;
    }
    if (decpt <= 0) {
        return sinal + "0." + std::string(static_cast<std::size_t>(-decpt), '0') + digitos;
    }
    if (decpt >= static_cast<int>(digitos.size())) {
        return sinal + digitos + std::string(static_cast<std::size_t>(decpt) - digitos.size(), '0') + ".0";
    }
    return sinal + digitos.substr(0, static_cast<std::size_t>(decpt)) + "." +
           digitos.substr(static_cast<std::size_t>(decpt));
}

std::string reprTexto(std::string_view s) {
    const bool temSimples = s.find('\'') != std::string_view::npos;
    const bool temDupla = s.find('"') != std::string_view::npos;
    const char aspa = (temSimples && !temDupla) ? '"' : '\'';
    std::string saida;
    saida.reserve(s.size() + 2);
    saida.push_back(aspa);
    for (unsigned char c : s) {
        if (c == static_cast<unsigned char>(aspa) || c == '\\') {
            saida.push_back('\\');
            saida.push_back(static_cast<char>(c));
        } else if (c == '\n') {
            saida += "\\n";
        } else if (c == '\r') {
            saida += "\\r";
        } else if (c == '\t') {
            saida += "\\t";
        } else if (c < 0x20 || c == 0x7F) {
            static constexpr char hex[] = "0123456789abcdef";
            saida += "\\x";
            saida.push_back(hex[c >> 4]);
            saida.push_back(hex[c & 0x0F]);
        } else {
            saida.push_back(static_cast<char>(c));
        }
    }
    saida.push_back(aspa);
    return saida;
}

std::string reprDoValor(const json &v) {
    if (v.is_null()) return "None";
    if (v.is_boolean()) return v.get<bool>() ? "True" : "False";
    if (v.is_number_unsigned()) return std::to_string(v.get<std::uint64_t>());
    if (v.is_number_integer()) return std::to_string(v.get<std::int64_t>());
    if (v.is_number_float()) return reprFloat(v.get<double>());
    if (v.is_string()) return reprTexto(v.get_ref<const std::string &>());
    if (v.is_array()) {
        std::string saida = "[";
        for (std::size_t i = 0; i < v.size(); ++i) {
            if (i > 0) saida += ", ";
            saida += reprDoValor(v[i]);
        }
        saida += "]";
        return saida;
    }
    if (v.is_object()) {
        std::string saida = "{";
        bool primeiro = true;
        for (const auto &[k, val] : v.items()) {
            if (!primeiro) saida += ", ";
            primeiro = false;
            saida += reprTexto(k) + ": " + reprDoValor(val);
        }
        saida += "}";
        return saida;
    }
    return v.dump();
}

std::string textoDoValor(const json &v) {
    if (v.is_string()) return v.get<std::string>();
    return reprDoValor(v);
}

// Conversões de `Analise.init(json:)` (não aceitam bool como número/inteiro).
double lerNumeroAnalise(const json *v, const std::string &campo) {
    if (v && v->is_number()) return v->get<double>();
    throw ErroDeEntrada("Análise: '" + campo + "' precisa ser um número.");
}

int lerInteiroAnalise(const json *v, const std::string &campo) {
    if (v) {
        if (v->is_number_unsigned()) {
            const auto u = v->get<std::uint64_t>();
            if (u <= static_cast<std::uint64_t>(std::numeric_limits<int>::max())) return static_cast<int>(u);
        } else if (v->is_number_integer()) {
            const auto i = v->get<std::int64_t>();
            if (i >= std::numeric_limits<int>::min() && i <= std::numeric_limits<int>::max()) return static_cast<int>(i);
        } else if (v->is_number_float()) {
            const double x = v->get<double>();
            if (std::isfinite(x) && std::abs(x) < 1e15 &&
                x >= static_cast<double>(std::numeric_limits<int>::min()) &&
                x <= static_cast<double>(std::numeric_limits<int>::max())) {
                return static_cast<int>(x);
            }
        }
    }
    throw ErroDeEntrada("Análise: '" + campo + "' precisa ser um inteiro.");
}

std::string lerTextoAnalise(const json *v, const std::string &campo) {
    if (v && v->is_string()) return v->get<std::string>();
    throw ErroDeEntrada("Análise: '" + campo + "' precisa ser um texto.");
}

// Conversões de `Plano.init(json:)` (com a semântica de `int()`, `float()` e `x or padrao`).
int lerInteiroPlano(const json *v, std::optional<int> padrao, const std::string &campo) {
    if (!v) {
        if (padrao) return *padrao;
        throw ErroDeEntrada(campo + " precisa ser um inteiro.");
    }
    if (v->is_boolean()) return v->get<bool>() ? 1 : 0;
    if (v->is_number_unsigned()) {
        const auto u = v->get<std::uint64_t>();
        if (u <= static_cast<std::uint64_t>(std::numeric_limits<int>::max())) return static_cast<int>(u);
        throw ErroDeEntrada(campo + " precisa ser um inteiro.");
    }
    if (v->is_number_integer()) {
        const auto i = v->get<std::int64_t>();
        if (i >= std::numeric_limits<int>::min() && i <= std::numeric_limits<int>::max()) return static_cast<int>(i);
        throw ErroDeEntrada(campo + " precisa ser um inteiro.");
    }
    if (v->is_number_float()) {
        const double x = v->get<double>();
        if (std::isfinite(x) && std::abs(x) < 1e15 &&
            x >= static_cast<double>(std::numeric_limits<int>::min()) &&
            x <= static_cast<double>(std::numeric_limits<int>::max())) {
            return static_cast<int>(x);  // trunca em direção ao zero: int(2.9) == 2
        }
    }
    throw ErroDeEntrada(campo + " precisa ser um inteiro.");
}

double lerNumeroPlano(const json *v, double padrao, const std::string &campo) {
    if (!v) return padrao;
    if (v->is_boolean()) return v->get<bool>() ? 1.0 : 0.0;
    if (v->is_number()) return v->get<double>();
    throw ErroDeEntrada(campo + " precisa ser um número.");
}

std::string lerTextoPlano(const json *v) {
    if (!v || v->is_null()) return "";
    return textoDoValor(*v);
}

std::string lerTextoOuVazioPlano(const json *v) {
    if (!v || !ehVerdadeiro(*v)) return "";
    return textoDoValor(*v);
}

std::vector<int> lerListaDeInteirosPlano(const json *v, const std::string &campo) {
    if (!v || !ehVerdadeiro(*v)) return {};
    if (!v->is_array()) throw ErroDeEntrada(campo + " precisa ser uma lista.");
    std::vector<int> saida;
    saida.reserve(v->size());
    for (const auto &item : *v) {
        saida.push_back(lerInteiroPlano(&item, std::nullopt, campo));
    }
    return saida;
}

std::optional<Modo> lerModo(std::string_view s) {
    if (s == "maior") return Modo::maior;
    if (s == "menor") return Modo::menor;
    return std::nullopt;
}

std::optional<QualidadeDoAcorde> lerQualidade(std::string_view s) {
    if (s == "maior") return QualidadeDoAcorde::maior;
    if (s == "menor") return QualidadeDoAcorde::menor;
    if (s == "5") return QualidadeDoAcorde::cinco;
    if (s.empty()) return QualidadeDoAcorde::indefinida;
    return std::nullopt;
}

std::optional<Kit> lerKit(std::string_view s) {
    if (s == "house") return Kit::house;
    if (s == "funk") return Kit::funk;
    if (s == "rock") return Kit::rock;
    return std::nullopt;
}

std::optional<ModoVocal> lerModoVocal(std::string_view s) {
    if (s == "normal") return ModoVocal::normal;
    if (s == "loop") return ModoVocal::loop;
    if (s == "stutter") return ModoVocal::stutter;
    if (s == "nenhum") return ModoVocal::nenhum;
    return std::nullopt;
}

std::optional<Efeito> lerEfeito(std::string_view s) {
    if (s == "filtro_abrindo") return Efeito::filtroAbrindo;
    if (s == "filtro_fechando") return Efeito::filtroFechando;
    if (s == "riser") return Efeito::riser;
    if (s == "virada") return Efeito::virada;
    if (s == "pausa_antes_do_drop") return Efeito::pausaAntesDoDrop;
    if (s == "reverb_no_vocal") return Efeito::reverbNoVocal;
    if (s == "sirene") return Efeito::sirene;
    if (s == "rolo_de_caixa") return Efeito::roloDeCaixa;
    if (s == "impacto") return Efeito::impacto;
    // paleta 2 (F-PALETA-2)
    if (s == "downlifter") return Efeito::downlifter;
    if (s == "prato_reverso") return Efeito::pratoReverso;
    if (s == "parada_de_fita") return Efeito::paradaDeFita;
    if (s == "eco_no_vocal") return Efeito::ecoNoVocal;
    if (s == "gate_ritmico") return Efeito::gateRitmico;
    return std::nullopt;
}

std::optional<TimbreDoBaixo> lerTimbreDoBaixo(std::string_view s) {
    if (s == "sintetizado") return TimbreDoBaixo::sintetizado;
    if (s == "808") return TimbreDoBaixo::b808;
    if (s == "slap") return TimbreDoBaixo::slap;
    if (s == "reese") return TimbreDoBaixo::reese;  // paleta 2 (F-PALETA-2)
    if (s == "baixo_eletrico") return TimbreDoBaixo::baixoEletrico;
    return std::nullopt;
}

std::optional<Instrumento> lerInstrumento(std::string_view s) {
    if (s == "supersaw") return Instrumento::supersaw;
    if (s == "pluck") return Instrumento::pluck;
    if (s == "piano") return Instrumento::piano;
    if (s == "orgao") return Instrumento::orgao;
    // paleta 2 (F-PALETA-2)
    if (s == "pad") return Instrumento::pad;
    if (s == "stab") return Instrumento::stab;
    if (s == "lead") return Instrumento::lead;
    if (s == "acid") return Instrumento::acid;
    if (s == "sino") return Instrumento::sino;
    if (s == "guitarra") return Instrumento::guitarra;
    return std::nullopt;
}

std::optional<Papel> lerPapel(std::string_view s) {
    if (s == "acordes") return Papel::acordes;
    if (s == "arpejo") return Papel::arpejo;
    if (s == "melodia") return Papel::melodia;
    return std::nullopt;
}

std::optional<Voicing> lerVoicing(std::string_view s) {
    if (s == "triade") return Voicing::triade;
    if (s == "5") return Voicing::cinco;
    if (s == "7") return Voicing::setima;
    return std::nullopt;
}

SecaoDoPlano lerSecaoDoPlano(const json &item, const std::string &rotulo) {
    if (!item.is_object()) throw ErroDeEntrada(rotulo + " precisa ser um objeto.");
    const auto *nomeVal = buscar(item, "nome");
    if (!nomeVal || !nomeVal->is_string()) throw ErroDeEntrada(rotulo + ": 'nome' precisa ser um texto.");

    SecaoDoPlano secao;
    secao.nome = nomeVal->get<std::string>();
    secao.compassos = lerInteiroPlano(buscar(item, "compassos"), std::nullopt, rotulo + ": 'compassos'");
    secao.fonte = lerTextoOuVazioPlano(buscar(item, "fonte"));

    if (const auto *v = buscar(item, "vocal")) {
        if (!v->is_string()) throw ErroDeEntrada(rotulo + ": vocal " + textoDoValor(*v) + " desconhecido.");
        const auto modo = lerModoVocal(v->get_ref<const std::string &>());
        if (!modo) throw ErroDeEntrada(rotulo + ": vocal " + textoDoValor(*v) + " desconhecido.");
        secao.vocal = *modo;
    }

    if (secao.vocal == ModoVocal::loop) {
        secao.loopCompassos = lerInteiroPlano(buscar(item, "loop_compassos"), 2, rotulo + ": 'loop_compassos'");
    } else {
        try {
            secao.loopCompassos = lerInteiroPlano(buscar(item, "loop_compassos"), 2, rotulo + ": 'loop_compassos'");
        } catch (const ErroDeEntrada &) {
            secao.loopCompassos = 2;
        }
    }

    if (const auto *b = buscar(item, "bateria_original")) secao.bateriaOriginal = ehVerdadeiro(*b);
    secao.kick = lerTextoPlano(buscar(item, "kick"));
    secao.clap = lerTextoPlano(buscar(item, "clap"));
    secao.hat = lerTextoPlano(buscar(item, "hat"));
    secao.perc = lerTextoPlano(buscar(item, "perc"));
    if (const auto *h = buscar(item, "harmonia_original")) secao.harmoniaOriginal = ehVerdadeiro(*h);

    if (const auto *b = buscar(item, "baixo"); b && ehVerdadeiro(*b)) {
        if (!b->is_object()) throw ErroDeEntrada(rotulo + ": 'baixo' precisa ser um objeto.");
        secao.baixo.padrao = lerTextoPlano(buscar(*b, "padrao"));
        auto graus = lerListaDeInteirosPlano(buscar(*b, "graus"), rotulo + ": baixo.graus");
        secao.baixo.graus = graus.empty() ? std::vector<int>{1} : std::move(graus);
        if (const auto *t = buscar(*b, "timbre")) {
            if (!t->is_string()) throw ErroDeEntrada(rotulo + ": baixo.timbre " + textoDoValor(*t) + " desconhecido.");
            const auto timbre = lerTimbreDoBaixo(t->get_ref<const std::string &>());
            if (!timbre) throw ErroDeEntrada(rotulo + ": baixo.timbre " + textoDoValor(*t) + " desconhecido.");
            secao.baixo.timbre = *timbre;
        }
        if (const auto *seg = buscar(*b, "seguir_original")) secao.baixo.seguirOriginal = ehVerdadeiro(*seg);
        secao.baixo.volume = lerNumeroPlano(buscar(*b, "volume"), 1.0, rotulo + ": baixo.volume");
    }

    if (const auto *fx = buscar(item, "fx"); fx && fx->is_array()) {
        secao.fx.reserve(fx->size());
        for (const auto &e : *fx) {
            if (!e.is_string()) throw ErroDeEntrada(rotulo + ": efeito " + textoDoValor(e) + " desconhecido.");
            const auto efeito = lerEfeito(e.get_ref<const std::string &>());
            if (!efeito) throw ErroDeEntrada(rotulo + ": efeito " + textoDoValor(e) + " desconhecido.");
            secao.fx.push_back(*efeito);
        }
    }

    if (const auto *c = buscar(item, "chops"); c && ehVerdadeiro(*c)) {
        if (!c->is_object()) throw ErroDeEntrada(rotulo + ": 'chops' precisa ser um objeto.");
        Chops chops;
        chops.padrao = lerTextoPlano(buscar(*c, "padrao"));
        auto graus = lerListaDeInteirosPlano(buscar(*c, "graus"), rotulo + ": chops.graus");
        chops.graus = graus.empty() ? std::vector<int>{1} : std::move(graus);
        chops.fonte = lerTextoOuVazioPlano(buscar(*c, "fonte"));
        chops.volume = lerNumeroPlano(buscar(*c, "volume"), 1.0, rotulo + ": chops.volume");
        secao.chops = std::move(chops);
    }

    if (const auto *camadas = buscar(item, "sintes"); camadas && camadas->is_array()) {
        secao.sintes.reserve(camadas->size());
        for (std::size_t j = 0; j < camadas->size(); ++j) {
            const auto &o = (*camadas)[j];
            if (!o.is_object()) {
                throw ErroDeEntrada(rotulo + ": sintes[" + std::to_string(j) + "] precisa ter um instrumento válido.");
            }
            const auto *instVal = buscar(o, "instrumento");
            std::optional<Instrumento> instrumento;
            if (instVal && instVal->is_string()) instrumento = lerInstrumento(instVal->get_ref<const std::string &>());
            if (!instrumento) {
                throw ErroDeEntrada(rotulo + ": sintes[" + std::to_string(j) + "] precisa ter um instrumento válido.");
            }

            Sinte sinte;
            sinte.instrumento = *instrumento;
            if (const auto *p = buscar(o, "papel")) {
                if (!p->is_string()) throw ErroDeEntrada(rotulo + ": papel " + textoDoValor(*p) + " desconhecido.");
                const auto papel = lerPapel(p->get_ref<const std::string &>());
                if (!papel) throw ErroDeEntrada(rotulo + ": papel " + textoDoValor(*p) + " desconhecido.");
                sinte.papel = *papel;
            }
            sinte.padrao = lerTextoPlano(buscar(o, "padrao"));
            sinte.graus = lerListaDeInteirosPlano(buscar(o, "graus"), rotulo + ": sintes[" + std::to_string(j) + "].graus");
            sinte.oitava = lerInteiroPlano(buscar(o, "oitava"), 0, rotulo + ": sintes[" + std::to_string(j) + "].oitava");
            if (const auto *vo = buscar(o, "voicing")) {
                if (!vo->is_string()) throw ErroDeEntrada(rotulo + ": voicing " + textoDoValor(*vo) + " desconhecido.");
                const auto voicing = lerVoicing(vo->get_ref<const std::string &>());
                if (!voicing) throw ErroDeEntrada(rotulo + ": voicing " + textoDoValor(*vo) + " desconhecido.");
                sinte.voicing = *voicing;
            }
            if (const auto *seg = buscar(o, "seguir_original")) {
                sinte.seguirOriginal = ehVerdadeiro(*seg);
            } else {
                sinte.seguirOriginal = true;
            }
            sinte.volume = lerNumeroPlano(buscar(o, "volume"), 1.0, rotulo + ": sintes[" + std::to_string(j) + "].volume");
            secao.sintes.push_back(std::move(sinte));
        }
    }

    return secao;
}

}  // namespace

std::optional<int> classeDaNota(std::string_view nome) {
    static const std::unordered_map<std::string_view, int> tabela = {
        {"Dó", 0},   {"Dó#", 1},  {"Ré", 2},   {"Ré#", 3},  {"Mi", 4},   {"Fá", 5},
        {"Fá#", 6},  {"Sol", 7},  {"Sol#", 8}, {"Lá", 9},   {"Lá#", 10}, {"Si", 11},
        {"Réb", 1},  {"Mib", 3},  {"Solb", 6}, {"Láb", 8},  {"Sib", 10},
        {"Do", 0},   {"Do#", 1},  {"Reb", 1},  {"Re", 2},   {"Re#", 3},  {"Fa", 5},
        {"Fa#", 6},  {"Lab", 8},  {"La", 9},   {"La#", 10},
        {"C", 0},    {"C#", 1},   {"Db", 1},   {"D", 2},    {"D#", 3},   {"Eb", 3},
        {"E", 4},    {"F", 5},    {"F#", 6},   {"Gb", 6},   {"G", 7},    {"G#", 8},
        {"Ab", 8},   {"A", 9},    {"A#", 10},  {"Bb", 10},  {"B", 11},
    };
    const auto limpo = aparar(nome);
    const auto it = tabela.find(limpo);
    if (it == tabela.end()) return std::nullopt;
    return it->second;
}

const Secao *Analise::secao(std::string_view id) const {
    for (const auto &s : secoes) {
        if (s.id == id) return &s;
    }
    return nullptr;
}

int Plano::totalCompassos() const {
    int total = 0;
    for (const auto &s : secoes) total += s.compassos;
    return total;
}

std::string_view nome(Modo m) {
    switch (m) {
        case Modo::maior: return "maior";
        case Modo::menor: return "menor";
    }
}

std::string_view nome(QualidadeDoAcorde q) {
    switch (q) {
        case QualidadeDoAcorde::maior: return "maior";
        case QualidadeDoAcorde::menor: return "menor";
        case QualidadeDoAcorde::cinco: return "5";
        case QualidadeDoAcorde::indefinida: return "";
    }
}

std::string_view nome(Kit k) {
    switch (k) {
        case Kit::house: return "house";
        case Kit::funk: return "funk";
        case Kit::rock: return "rock";
    }
}

std::string_view nome(ModoVocal v) {
    switch (v) {
        case ModoVocal::normal: return "normal";
        case ModoVocal::loop: return "loop";
        case ModoVocal::stutter: return "stutter";
        case ModoVocal::nenhum: return "nenhum";
    }
}

std::string_view nome(Efeito e) {
    switch (e) {
        case Efeito::filtroAbrindo: return "filtro_abrindo";
        case Efeito::filtroFechando: return "filtro_fechando";
        case Efeito::riser: return "riser";
        case Efeito::virada: return "virada";
        case Efeito::pausaAntesDoDrop: return "pausa_antes_do_drop";
        case Efeito::reverbNoVocal: return "reverb_no_vocal";
        case Efeito::sirene: return "sirene";
        case Efeito::roloDeCaixa: return "rolo_de_caixa";
        case Efeito::impacto: return "impacto";
        case Efeito::downlifter: return "downlifter";
        case Efeito::pratoReverso: return "prato_reverso";
        case Efeito::paradaDeFita: return "parada_de_fita";
        case Efeito::ecoNoVocal: return "eco_no_vocal";
        case Efeito::gateRitmico: return "gate_ritmico";
    }
}

std::string_view nome(TimbreDoBaixo t) {
    switch (t) {
        case TimbreDoBaixo::sintetizado: return "sintetizado";
        case TimbreDoBaixo::b808: return "808";
        case TimbreDoBaixo::slap: return "slap";
        case TimbreDoBaixo::reese: return "reese";
        case TimbreDoBaixo::baixoEletrico: return "baixo_eletrico";
    }
}

std::string_view nome(Instrumento i) {
    switch (i) {
        case Instrumento::supersaw: return "supersaw";
        case Instrumento::pluck: return "pluck";
        case Instrumento::piano: return "piano";
        case Instrumento::orgao: return "orgao";
        case Instrumento::pad: return "pad";
        case Instrumento::stab: return "stab";
        case Instrumento::lead: return "lead";
        case Instrumento::acid: return "acid";
        case Instrumento::sino: return "sino";
        case Instrumento::guitarra: return "guitarra";
    }
}

std::string_view nome(Papel p) {
    switch (p) {
        case Papel::acordes: return "acordes";
        case Papel::arpejo: return "arpejo";
        case Papel::melodia: return "melodia";
    }
}

std::string_view nome(Voicing v) {
    switch (v) {
        case Voicing::triade: return "triade";
        case Voicing::cinco: return "5";
        case Voicing::setima: return "7";
    }
}

Analise lerAnalise(const json &dados) {
    if (!dados.is_object()) throw ErroDeEntrada("A análise precisa ser um objeto JSON.");

    const auto *tonVal = buscar(dados, "tonalidade");
    if (!tonVal || !tonVal->is_object()) throw ErroDeEntrada("Análise: falta 'tonalidade'.");
    const std::string nomeDoModo = lerTextoAnalise(buscar(*tonVal, "modo"), "tonalidade.modo");
    const auto modo = lerModo(nomeDoModo);
    if (!modo) throw ErroDeEntrada("Análise: modo '" + nomeDoModo + "' desconhecido (use maior ou menor).");
    const int tonica = lerInteiroAnalise(buscar(*tonVal, "tonica"), "tonalidade.tonica");
    if (tonica < 0 || tonica > 11) throw ErroDeEntrada("Análise: tonalidade.tonica precisa estar entre 0 e 11.");

    const auto *iniciosVal = buscar(dados, "inicios_compasso");
    if (!iniciosVal || !iniciosVal->is_array()) throw ErroDeEntrada("Análise: 'inicios_compasso' precisa ser uma lista.");

    const auto *secoesVal = buscar(dados, "secoes");
    if (!secoesVal || !secoesVal->is_array()) throw ErroDeEntrada("Análise: 'secoes' precisa ser uma lista.");

    Analise analise;
    analise.bpm = lerNumeroAnalise(buscar(dados, "bpm"), "bpm");
    analise.tonalidade = Tonalidade{tonica, *modo};
    analise.duracao = lerNumeroAnalise(buscar(dados, "duracao"), "duracao");

    analise.iniciosCompasso.reserve(iniciosVal->size());
    for (std::size_t i = 0; i < iniciosVal->size(); ++i) {
        analise.iniciosCompasso.push_back(lerNumeroAnalise(&(*iniciosVal)[i], "inicios_compasso[" + std::to_string(i) + "]"));
    }

    analise.secoes.reserve(secoesVal->size());
    for (std::size_t i = 0; i < secoesVal->size(); ++i) {
        const auto &s = (*secoesVal)[i];
        const std::string pfx = "secoes[" + std::to_string(i) + "]";
        if (!s.is_object()) throw ErroDeEntrada("Análise: " + pfx + " precisa ser um objeto.");
        analise.secoes.push_back(Secao{
            lerTextoAnalise(buscar(s, "id"), pfx + ".id"),
            lerTextoAnalise(buscar(s, "rotulo"), pfx + ".rotulo"),
            lerInteiroAnalise(buscar(s, "compasso_inicio"), pfx + ".compasso_inicio"),
            lerInteiroAnalise(buscar(s, "compassos"), pfx + ".compassos"),
            lerNumeroAnalise(buscar(s, "energia"), pfx + ".energia"),
            lerNumeroAnalise(buscar(s, "vocal"), pfx + ".vocal"),
        });
    }

    if (const auto *baixoVal = buscar(dados, "notas_baixo")) {
        if (!baixoVal->is_array()) throw ErroDeEntrada("Análise: 'notas_baixo' precisa ser uma lista.");
        analise.notasBaixo.reserve(baixoVal->size());
        for (std::size_t i = 0; i < baixoVal->size(); ++i) {
            analise.notasBaixo.push_back(lerInteiroAnalise(&(*baixoVal)[i], "notas_baixo[" + std::to_string(i) + "]"));
        }
    }

    if (const auto *acordesVal = buscar(dados, "acordes")) {
        if (!acordesVal->is_array()) throw ErroDeEntrada("Análise: 'acordes' precisa ser uma lista.");
        analise.acordes.reserve(acordesVal->size());
        for (std::size_t i = 0; i < acordesVal->size(); ++i) {
            const auto &par = (*acordesVal)[i];
            if (!par.is_array() || par.size() != 2 || !par[1].is_string()) {
                throw ErroDeEntrada("Análise: acordes[" + std::to_string(i) + "] precisa ser [tônica, qualidade].");
            }
            const auto &qStr = par[1].get_ref<const std::string &>();
            const auto qualidade = lerQualidade(qStr);
            if (!qualidade) throw ErroDeEntrada("Análise: qualidade de acorde '" + qStr + "' desconhecida.");
            const int t = lerInteiroAnalise(&par[0], "acordes[" + std::to_string(i) + "][0]");
            analise.acordes.push_back(Acorde{t, *qualidade});
        }
    }

    return analise;
}

Analise lerAnaliseJSON(std::string_view texto) {
    try {
        return lerAnalise(json::parse(texto.begin(), texto.end()));
    } catch (const json::exception &e) {
        throw ErroDeEntrada(std::string("Análise: JSON inválido: ") + e.what());
    }
}

json paraJSON(const Analise &analise) {
    json secoes = json::array();
    for (const auto &s : analise.secoes) {
        secoes.push_back(json{
            {"id", s.id},
            {"rotulo", s.rotulo},
            {"compasso_inicio", s.compassoInicio},
            {"compassos", s.compassos},
            {"energia", s.energia},
            {"vocal", s.vocal},
        });
    }
    json acordes = json::array();
    for (const auto &a : analise.acordes) {
        acordes.push_back(json::array({a.tonica, std::string(nome(a.qualidade))}));
    }
    json inicios = json::array();
    for (const double x : analise.iniciosCompasso) inicios.push_back(x);
    json notasBaixo = json::array();
    for (const int n : analise.notasBaixo) notasBaixo.push_back(n);

    return json{
        {"bpm", analise.bpm},
        {"tonalidade", json{{"tonica", analise.tonalidade.tonica}, {"modo", std::string(nome(analise.tonalidade.modo))}}},
        {"inicios_compasso", std::move(inicios)},
        {"secoes", std::move(secoes)},
        {"duracao", analise.duracao},
        {"notas_baixo", std::move(notasBaixo)},
        {"acordes", std::move(acordes)},
    };
}

Plano lerPlano(const json &dados) {
    if (!dados.is_object()) throw ErroDeEntrada("O plano precisa ser um objeto JSON.");
    // formato 2 (tarefa 33.5, padrão desde a R9): sem "formato", o plano já é do formato 2; com ele, só o inteiro 2. Os campos de seção do
    // formato 2 não entram aqui: cada flag lê os dela do JSON, e o render avisa os que ficaram sem a flag (flags::avisosDosCamposDoFormato2)
    if (const auto *formato = buscar(dados, "formato"); formato && !(formato->is_number_integer() && formato->get<long long>() == 2)) {
        throw ErroDeEntrada("Plano: 'formato' só aceita o inteiro 2.");
    }

    const auto *bpmVal = buscar(dados, "bpm");
    if (!bpmVal || !bpmVal->is_number()) throw ErroDeEntrada("Plano: 'bpm' precisa ser um número.");

    const auto *secoesVal = buscar(dados, "secoes");
    if (!secoesVal || !secoesVal->is_array()) throw ErroDeEntrada("Plano: 'secoes' precisa ser uma lista.");

    Plano plano;
    plano.bpm = bpmVal->get<double>();
    plano.secoes.reserve(secoesVal->size());
    for (std::size_t i = 0; i < secoesVal->size(); ++i) {
        plano.secoes.push_back(lerSecaoDoPlano((*secoesVal)[i], "Plano: secoes[" + std::to_string(i) + "]"));
    }

    plano.transporSemitons = lerInteiroPlano(buscar(dados, "transpor_semitons"), 0, "Plano: 'transpor_semitons'");
    plano.justificativa = lerTextoPlano(buscar(dados, "justificativa"));

    if (const auto *k = buscar(dados, "kit")) {
        if (!k->is_string()) throw ErroDeEntrada("Plano: kit " + textoDoValor(*k) + " desconhecido.");
        const auto kit = lerKit(k->get_ref<const std::string &>());
        if (!kit) throw ErroDeEntrada("Plano: kit " + textoDoValor(*k) + " desconhecido.");
        plano.kit = *kit;
    }

    if (const auto *t = buscar(dados, "tom"); t && ehVerdadeiro(*t)) {
        if (!t->is_object()) {
            throw ErroDeEntrada("Plano: 'tom' precisa ser {\"tonica\": nota, \"modo\": \"maior\" | \"menor\"}.");
        }
        const auto *tonicaVal = buscar(*t, "tonica");
        const auto *modoVal = buscar(*t, "modo");
        std::optional<int> tonica;
        std::optional<Modo> modo;
        if (tonicaVal && tonicaVal->is_string()) tonica = classeDaNota(tonicaVal->get_ref<const std::string &>());
        if (modoVal && modoVal->is_string()) modo = lerModo(modoVal->get_ref<const std::string &>());
        if (!tonica || !modo) {
            throw ErroDeEntrada("Plano: 'tom' precisa ser {\"tonica\": nota, \"modo\": \"maior\" | \"menor\"}.");
        }
        plano.tom = Tonalidade{*tonica, *modo};
    }

    plano.swing = lerNumeroPlano(buscar(dados, "swing"), 0.0, "Plano: 'swing'");
    return plano;
}

Plano lerPlanoJSON(std::string_view texto) {
    try {
        return lerPlano(json::parse(texto.begin(), texto.end()));
    } catch (const json::exception &e) {
        throw ErroDeEntrada(std::string("Plano: JSON inválido: ") + e.what());
    }
}

json paraJSON(const Plano &plano) {
    json secoes = json::array();
    for (const auto &s : plano.secoes) {
        json grausBaixo = json::array();
        for (const int g : s.baixo.graus) grausBaixo.push_back(g);

        json baixo{
            {"padrao", s.baixo.padrao},
            {"graus", std::move(grausBaixo)},
            {"timbre", std::string(nome(s.baixo.timbre))},
            {"seguir_original", s.baixo.seguirOriginal},
            {"volume", s.baixo.volume},
        };

        json fx = json::array();
        for (const auto e : s.fx) fx.push_back(std::string(nome(e)));

        json chops = nullptr;
        if (s.chops) {
            json grausChops = json::array();
            for (const int g : s.chops->graus) grausChops.push_back(g);
            chops = json{
                {"padrao", s.chops->padrao},
                {"graus", std::move(grausChops)},
                {"fonte", s.chops->fonte},
                {"volume", s.chops->volume},
            };
        }

        json sintes = json::array();
        for (const auto &c : s.sintes) {
            json grausSinte = json::array();
            for (const int g : c.graus) grausSinte.push_back(g);
            sintes.push_back(json{
                {"instrumento", std::string(nome(c.instrumento))},
                {"papel", std::string(nome(c.papel))},
                {"padrao", c.padrao},
                {"graus", std::move(grausSinte)},
                {"oitava", c.oitava},
                {"voicing", std::string(nome(c.voicing))},
                {"seguir_original", c.seguirOriginal},
                {"volume", c.volume},
            });
        }

        secoes.push_back(json{
            {"nome", s.nome},
            {"compassos", s.compassos},
            {"fonte", s.fonte},
            {"vocal", std::string(nome(s.vocal))},
            {"loop_compassos", s.loopCompassos},
            {"bateria_original", s.bateriaOriginal},
            {"kick", s.kick},
            {"clap", s.clap},
            {"hat", s.hat},
            {"baixo", std::move(baixo)},
            {"fx", std::move(fx)},
            {"perc", s.perc},
            {"harmonia_original", s.harmoniaOriginal},
            {"chops", std::move(chops)},
            {"sintes", std::move(sintes)},
        });
    }

    json tom = nullptr;
    if (plano.tom) {
        tom = json{
            {"tonica", std::string(NOMES_NOTAS[static_cast<std::size_t>(plano.tom->tonica)])},
            {"modo", std::string(nome(plano.tom->modo))},
        };
    }

    return json{
        {"bpm", plano.bpm},
        {"transpor_semitons", plano.transporSemitons},
        {"secoes", std::move(secoes)},
        {"justificativa", plano.justificativa},
        {"kit", std::string(nome(plano.kit))},
        {"tom", std::move(tom)},
        {"swing", plano.swing},
    };
}

}  // namespace remix
