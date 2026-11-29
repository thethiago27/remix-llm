// Features, energia, vocal e seções (remixer/analise.py: _features_por_compasso, _rms_db_por_compasso, _presenca_vocal,
// _segmentar e _montar_secoes).
#pragma once

#include <vector>

#include "analise/numerico.hpp"
#include "analise/rastro.hpp"
#include "ponte/dominio.hpp"

namespace remix::analise {

inline constexpr int FRASE = 4;  // compassos por frase; seções sempre começam numa frase

// Croma e MFCC médios por compasso, normalizados (z-score por linha): forma (25, compassos).
Matriz features_por_compasso(const std::vector<float> &y, const std::vector<double> &inicios, Rastro *rastro = nullptr);

// RMS em dB de cada compasso; -180 num compasso vazio.
std::vector<double> rms_db_por_compasso(const std::vector<float> &y, const std::vector<double> &inicios);

// 1 onde o compasso tem voz (acima de max(-45, p95 - 20) dB), 0 nos outros.
std::vector<double> presenca_vocal(const std::vector<float> &vocal, const std::vector<double> &inicios);

struct Frases {
    std::vector<int> inicios;  // compasso em que cada frase começa
    Matriz matriz;             // uma coluna de features por frase
};

struct Segmentacao {
    std::vector<int> limites;
    double limiar = 0.0;
    Frases frases;
};

Segmentacao segmentar(const Matriz &features, const std::vector<double> &energia_db, const std::vector<double> &vocal, Rastro *rastro = nullptr);

std::vector<Secao> montar_secoes(const Segmentacao &segm, const std::vector<double> &energia_db, const std::vector<double> &vocal);

// 0 -> A, 25 -> Z, 26 -> AA, 27 -> AB...
std::string letra_do_rotulo(int indice);

}  // namespace remix::analise
