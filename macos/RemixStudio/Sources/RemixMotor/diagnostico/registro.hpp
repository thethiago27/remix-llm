// Tabela de primitivas do `rm_diagnostico`. Cada módulo do motor registra as suas em diagnostico/<modulo>.cpp, por uma função
// `registrar_<modulo>` chamada em registro.cpp (registro explícito: inicializadores estáticos de bibliotecas estáticas podem
// ser descartados pelo linker).
#pragma once

#include <functional>
#include <map>
#include <memory>
#include <string>

#include "comum/audio.hpp"
#include "ponte/tipos.hpp"
#include "terceiros/nlohmann/json.hpp"

namespace remix::diagnostico {

struct Contexto {
    RMMotor *motor;                    // pode ser nulo
    const nlohmann::json &parametros;  // objeto JSON (vazio se não houve parâmetros)
    const Audio *entrada;              // pode ser nulo
    nlohmann::json saida = nlohmann::json::object();
    std::unique_ptr<Audio> audio_saida;
};

using Primitiva = std::function<void(Contexto &)>;
using Registro = std::map<std::string, Primitiva>;  // ordem alfabética, estável

const Registro &registro();

void registrar_comum(Registro &);
void registrar_calibraveis(Registro &);
void registrar_vendor(Registro &);
void registrar_dsp(Registro &);
void registrar_lufs(Registro &);
void registrar_sintese(Registro &);
void registrar_fft(Registro &);
void registrar_dominio(Registro &);
void registrar_efeitos(Registro &);
void registrar_render(Registro &);
void registrar_instrumentos(Registro &);
void registrar_librosa(Registro &);
void registrar_chops(Registro &);
void registrar_analise(Registro &);
void registrar_separacao(Registro &);

}  // namespace remix::diagnostico
