// Etapas "batidas" e "grade" do Algoritmo 7 (remixer/analise.py: _batidas, _bpm_pelo_compasso, _grade_de_compassos e auxiliares).
#pragma once

#include <optional>
#include <vector>

#include "analise/rastro.hpp"

namespace remix::analise {

inline constexpr int SR_ANALISE = 22050;
inline constexpr double VARIACAO_MAXIMA_ANDAMENTO = 0.01;  // desvio mediano de 1% no BPM local = andamento oscilando

struct Batidas {
    std::vector<double> batidas;  // segundos
    std::optional<double> bpm_compasso;
};

// _batidas: beat_track e o BPM pelo compasso (autocorrelação dos ataques entre 1,3 e 3,2 s); roda o tracker de novo se discordarem.
Batidas batidas(const std::vector<float> &y, Rastro *rastro = nullptr);

struct Grade {
    std::vector<double> inicios;  // segundos; compassos + 1 valores
    double bpm = 0.0;
};

// _grade_de_compassos. Lança ErroDeAnalise com as mensagens do Python.
Grade grade_de_compassos(const std::vector<float> &y, const std::vector<double> &batidas, double duracao,
                         std::optional<double> bpm_compasso, Rastro *rastro = nullptr);

}  // namespace remix::analise
