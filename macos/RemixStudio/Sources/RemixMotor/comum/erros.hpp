// Exceções internas do motor. Nenhuma atravessa a ABI C: `ponte/protecao.hpp` converte cada uma em um RMStatus e numa mensagem.
#pragma once

#include <stdexcept>
#include <string>

namespace remix {

struct Cancelado {};  // job cancelado: não é erro, vira RM_CANCELADO

struct ErroDeEntrada : std::runtime_error {  // argumento ou JSON inválido
    using std::runtime_error::runtime_error;
};
struct ErroDeAnalise : std::runtime_error {  // equivale ao AnaliseError do Python; a mensagem é a do Python
    using std::runtime_error::runtime_error;
};
struct ErroDeArquivo : std::runtime_error {  // pesos, WAV ou MIDI
    using std::runtime_error::runtime_error;
};
struct ErroDeMemoria : std::runtime_error {  // falta de memória com a etapa na mensagem (RM_ERRO_MEMORIA)
    using std::runtime_error::runtime_error;
};
struct NaoImplementado : std::runtime_error {  // stub de uma função de fase seguinte
    explicit NaoImplementado(const std::string &funcao) : std::runtime_error("não implementado: " + funcao) {}
};

}  // namespace remix
