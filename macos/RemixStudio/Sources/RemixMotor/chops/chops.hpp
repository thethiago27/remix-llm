// Banco de sílabas vocais (`remixer/chops.py`): extração com onset + pYIN em passagem única,
// correção de oitava (`fundamental`), passa-alta de 4ª ordem, afinação com Rubber Band e formantes,
// escolha por zona de tecla e toque com envelope de ataque/soltura.
#pragma once

#include <array>
#include <cstddef>
#include <cstdint>
#include <map>
#include <string>
#include <vector>

#include "comum/audio.hpp"
#include "ponte/dominio.hpp"
#include "render/grade.hpp"

namespace remix {

inline constexpr int CHOPS_SR_ANALISE = 22050;

struct F0VocalNeural {
    std::string modelo;
    double taxaHz = 16000.0;
    int hopAmostras = 256;
    std::vector<double> f0Hz;
    std::vector<double> confianca;
};

struct Silaba {
    std::int64_t inicio = 0;  // amostras no stem do vocal
    std::int64_t fim = 0;
    double midi = 0.0;           // nota medida (mediana do pYIN corrigida por `fundamental`)
    double instabilidade = 0.0;  // desvio-padrão da afinação, em semitons
    double nivelDb = 0.0;

    bool operator==(const Silaba &) const = default;
};

struct CandidatoFundamental {
    double candidatoHz = 0.0;
    double impares = 0.0;
    double pares = 0.0;
    bool aceito = false;
    bool descartado = false;
};

struct DetalheFundamental {
    std::vector<CandidatoFundamental> candidatos;
    double fundamentalHz = 0.0;
};

// Corrige erros de oitava do pYIN comparando harmônicos ímpares vs pares de f0/2, f0 e 2*f0.
double fundamental(const float *trecho, std::size_t n, double sr, double f0);
DetalheFundamental fundamentalDetalhado(const float *trecho, std::size_t n, double sr, double f0);

// Zona de tecla: escolhe a sílaba que minimiza |alvoMidi + transpor - s.midi| (empate: primeira).
const Silaba &escolherSilabaPorZona(const std::vector<Silaba> &silabas, int alvoMidi, int transpor = 0);

// Ajuste de afinação em semitons, limitado a [-limiteSemitons, limiteSemitons] (12 por padrão, o teto do pedalboard; a F-CHOPS-LIMITE usa menos).
double ajusteDeAfinacao(const Silaba &silaba, int alvoMidi, int transpor = 0, double limiteSemitons = 12.0);

// Duração máxima de um chop na grade: min(proxima - a, colcheia), igual a render._programar_chops.
std::int64_t duracaoMaximaDoChop(const Grade &grade, int compasso, int passo, std::int64_t proxima);

class BancoDeSilabas {
public:
    // Mantém referência não-proprietária a `vocal`, `analise` e `f0Neural` (opcional, para F-CHOPS-PITCH-NEURAL).
    BancoDeSilabas(const Audio &vocal, double sr, const Analise &analise, const F0VocalNeural *f0Neural = nullptr);

    Tonalidade tonalidade;  // inicializada de analise.tonalidade; o render troca por plano.tom quando houver

    // Até `quantas` melhores sílabas da seção-fonte (com cache por fonte.id).
    std::vector<Silaba> silabas(const Secao &fonte, int quantas = 5);

    // Todas as candidatas ordenadas da seção-fonte (com cache por fonte.id).
    const std::vector<Silaba> &candidatas(const Secao &fonte);

    // Tônica na oitava em que o meio da escala fica próximo da mediana das sílabas.
    int notaBase(const std::vector<Silaba> &silabas) const;

    // Nota MIDI alvo para o grau (1..14; 8..14 = oitava acima) a partir de `base`. `escala` troca a do modo pela da F-TOM-CONFIANCA (36.13).
    int alvo(int base, int grau, const std::array<int, 7> *escala = nullptr) const;

    // Recorta, aplica passa-alta de 4ª ordem, afina com Rubber Band preservando formantes e aplica envelope.
    // Saída: estéreo (2 canais) com exatamente `max(0, duracao)` amostras, com cache. `limiteSemitons` limita a transposição (F-CHOPS-LIMITE);
    // `desvioSemitons` sobe o alvo uma fração de semitom (a afinação de referência da F-AFINACAO-REFERENCIA, tarefa 36.15).
    Audio tocar(const Silaba &silaba, int alvoMidi, std::int64_t duracao, int transpor = 0, double limiteSemitons = 12.0, double desvioSemitons = 0.0);

private:
    struct ChaveCache {
        std::int64_t inicio = 0;
        std::int64_t fim = 0;
        double midi = 0.0;
        double instabilidade = 0.0;
        double nivelDb = 0.0;
        int ajusteCentesimos = 0;
        std::int64_t duracao = 0;

        auto operator<=>(const ChaveCache &) const = default;
    };

    std::vector<Silaba> extrair(const Secao &fonte) const;

    const Audio &vocal_;
    double sr_;
    const Analise &analise_;
    const F0VocalNeural *f0Neural_ = nullptr;
    std::map<std::string, std::vector<Silaba>> porFonte_;
    std::map<ChaveCache, Audio> cache_;
};

}  // namespace remix
