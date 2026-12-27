// Os instrumentistas (F-INSTRUMENTOS, ABI 17): recebem as notas prontas de uma seção, as interpretam como um músico tocaria e devolvem o som.
// Tudo sai do pedido e da semente dele: o mesmo pedido dá as mesmas amostras.
#pragma once

#include <algorithm>
#include <cstdint>
#include <map>
#include <string>
#include <vector>

#include "comum/audio.hpp"
#include "comum/cancelamento.hpp"
#include "instrumentos/blocos/envelope.hpp"

namespace remix::instrumentos {

enum class Articulacao { normal = 0, ligada = 1, deslizada = 2, abafada = 3, fantasma = 4 };

struct Nota {
    double inicio = 0.0;   // segundos desde o começo da seção
    double duracao = 0.0;
    int altura = 60;       // MIDI
    double forca = 0.8;    // de 0 a 1
    Articulacao articulacao = Articulacao::normal;
    int peca = -1;         // na bateria, o índice em `pecas`
    double fim() const { return inicio + duracao; }
};

/// Os controles musicais de um timbre, de 0 a 1. Os valores vêm dos dados do estilo; o que falta vale o padrão de quem toca.
class Macros {
public:
    Macros() = default;
    explicit Macros(std::map<std::string, double, std::less<>> valores) : valores_(std::move(valores)) {}
    double operator()(std::string_view nome, double padrao) const {
        const auto it = valores_.find(nome);
        return it == valores_.end() ? padrao : std::clamp(it->second, 0.0, 1.0);
    }

private:
    std::map<std::string, double, std::less<>> valores_;
};

struct Pedido {
    std::string tipo, timbre;
    double taxa = 44100.0;
    double fim = 0.0;     // onde a música para dentro da seção, em segundos
    double cauda = 1.0;   // quanto o som pode durar depois do fim
    std::uint64_t semente = 0;
    std::vector<Nota> notas;  // em ordem de começo
    Macros macros;
    std::vector<Macros> pecas;
    CurvaDeControle expressao, brilho, pedal;
    const Cancelamento *cancelamento = nullptr;

    std::int64_t amostras() const { return static_cast<std::int64_t>((fim + cauda) * taxa); }
};

/// Toca o pedido em estéreo. Timbre ou peça que não existe é ErroDeEntrada.
Audio tocar(const Pedido &pedido);

// Um por timbre, em vozes/.
Audio tocarBaixoSintetizador(const Pedido &pedido);
Audio tocarBaixoEletrico(const Pedido &pedido);

}  // namespace remix::instrumentos
