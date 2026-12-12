// Espelho C++20 do domínio (Modelo 6 de design.md): Analise, Plano e suas entidades.
// Lido do mesmo JSON que o Swift e o Python (`Analise.de_dict` / `Plano.de_dict`), sem lógica de texto para LLM.
#pragma once

#include <array>
#include <optional>
#include <string>
#include <string_view>
#include <vector>

#include "terceiros/nlohmann/json.hpp"

namespace remix {

inline constexpr std::array<std::string_view, 12> NOMES_NOTAS = {
    "Dó", "Dó#", "Ré", "Ré#", "Mi", "Fá", "Fá#", "Sol", "Sol#", "Lá", "Lá#", "Si",
};

// 'Dó#' -> 1, 'Láb' -> 8, 'C#' -> 1; std::nullopt se não for uma nota.
// Ignora espaços nas pontas; maiúsculas e minúsculas contam (como `dominio.classe_da_nota`).
std::optional<int> classeDaNota(std::string_view nome);

enum class Modo { maior, menor };

struct Tonalidade {
    int tonica = 0;  // classe de altura 0..11 (0 = Dó)
    Modo modo = Modo::maior;

    bool operator==(const Tonalidade &) const = default;
};

struct Secao {
    std::string id;
    std::string rotulo;
    int compassoInicio = 0;
    int compassos = 0;
    double energia = 0.0;
    double vocal = 0.0;

    bool operator==(const Secao &) const = default;
};

enum class QualidadeDoAcorde { maior, menor, cinco, indefinida };
using Qualidade = QualidadeDoAcorde;

struct Acorde {
    int tonica = -1;  // -1 = compasso sem harmonia
    QualidadeDoAcorde qualidade = QualidadeDoAcorde::indefinida;

    bool operator==(const Acorde &) const = default;
};

struct Analise {
    double bpm = 0.0;
    Tonalidade tonalidade;
    std::vector<double> iniciosCompasso;  // segundos; nCompassos + 1 valores
    std::vector<Secao> secoes;
    double duracao = 0.0;
    std::vector<int> notasBaixo;  // classe de altura por compasso; -1 = indefinida
    std::vector<Acorde> acordes;

    const Secao *secao(std::string_view id) const;
    int nCompassos() const { return static_cast<int>(iniciosCompasso.size()) - 1; }

    bool operator==(const Analise &) const = default;
};

enum class Kit { house, funk, rock };
enum class ModoVocal { normal, loop, stutter, nenhum };
enum class Efeito {
    filtroAbrindo,
    filtroFechando,
    riser,
    virada,
    pausaAntesDoDrop,
    reverbNoVocal,
    sirene,
    roloDeCaixa,
    impacto,
    // paleta 2 (F-PALETA-2, tarefa 46.8b), no fim
    downlifter,
    pratoReverso,
    paradaDeFita,
    ecoNoVocal,
    gateRitmico,
};
// Os valores da paleta 2 (F-PALETA-2, tarefa 46.8 e extensões) ficam no fim dos enums, nunca no meio: o cache de notas usa o índice do instrumento. O
// plano os lê sempre; quem os recusa sem a flag é flags::conferirPaleta2, depois de resolver as flags (render/flags/paleta_2.hpp).
enum class TimbreDoBaixo { sintetizado, b808, slap, reese, baixoEletrico };
enum class Instrumento { supersaw, pluck, piano, orgao, pad, stab, lead, acid, sino, guitarra };
inline bool daPaleta2(Instrumento i) noexcept { return static_cast<int>(i) >= static_cast<int>(Instrumento::pad); }
inline bool daPaleta2(TimbreDoBaixo t) noexcept { return static_cast<int>(t) >= static_cast<int>(TimbreDoBaixo::reese); }
inline bool daPaleta2(Kit k) noexcept { return k == Kit::rock; }
inline bool daPaleta2(Efeito e) noexcept { return static_cast<int>(e) >= static_cast<int>(Efeito::downlifter); }
// O lead e o acid tocam uma nota por vez: de um acorde, a mais aguda (no render e no MIDI).
inline bool ehMonofonico(Instrumento i) noexcept { return i == Instrumento::lead || i == Instrumento::acid; }
enum class Papel { acordes, arpejo, melodia };
enum class Voicing { triade, cinco, setima };

struct Baixo {
    std::string padrao;
    std::vector<int> graus = {1};
    TimbreDoBaixo timbre = TimbreDoBaixo::sintetizado;
    bool seguirOriginal = false;
    double volume = 1.0;

    bool operator==(const Baixo &) const = default;
};

struct Chops {
    std::string padrao;
    std::vector<int> graus = {1};
    std::string fonte;
    double volume = 1.0;

    bool operator==(const Chops &) const = default;
};

struct Sinte {
    Instrumento instrumento = Instrumento::supersaw;
    Papel papel = Papel::acordes;
    std::string padrao;
    std::vector<int> graus;
    int oitava = 0;
    Voicing voicing = Voicing::triade;
    bool seguirOriginal = true;
    double volume = 1.0;

    bool operator==(const Sinte &) const = default;
};

struct SecaoDoPlano {
    std::string nome;
    int compassos = 0;
    std::string fonte;
    ModoVocal vocal = ModoVocal::nenhum;
    int loopCompassos = 2;
    bool bateriaOriginal = false;
    std::string kick;
    std::string clap;
    std::string hat;
    std::string perc;
    Baixo baixo;
    std::vector<Efeito> fx;
    bool harmoniaOriginal = false;
    std::optional<Chops> chops;
    std::vector<Sinte> sintes;

    bool operator==(const SecaoDoPlano &) const = default;
};

struct Plano {
    double bpm = 0.0;
    int transporSemitons = 0;
    std::vector<SecaoDoPlano> secoes;
    std::string justificativa;
    Kit kit = Kit::house;
    std::optional<Tonalidade> tom;
    double swing = 0.0;

    int totalCompassos() const;

    bool operator==(const Plano &) const = default;
};

std::string_view nome(Modo);
std::string_view nome(QualidadeDoAcorde);
std::string_view nome(Kit);
std::string_view nome(ModoVocal);
std::string_view nome(Efeito);
std::string_view nome(TimbreDoBaixo);
std::string_view nome(Instrumento);
std::string_view nome(Papel);
std::string_view nome(Voicing);

Analise lerAnalise(const nlohmann::json &dados);
Analise lerAnaliseJSON(std::string_view texto);
nlohmann::json paraJSON(const Analise &analise);

Plano lerPlano(const nlohmann::json &dados);
Plano lerPlanoJSON(std::string_view texto);
nlohmann::json paraJSON(const Plano &plano);

}  // namespace remix
