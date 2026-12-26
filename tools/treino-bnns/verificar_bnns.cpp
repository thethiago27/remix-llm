// Roda um .mlmodelc da F-SAT-NEURAL pelo mesmo código do motor (efeitos/saturacao_bnns.cpp): lê float32 cru de um canal, processa em
// overlap-save com o drive e grava a saída. É como exportar.py confere que o BNNS Graph aceita o modelo e que o campo receptivo cabe no
// histórico do motor, contra uma passada longa do PyTorch. Depois processa um sinal forte com outro drive e repete o primeiro: se um bit
// mudar, os estados passaram de um canal ou de uma faixa para outra.
//
// Uso: verificar_bnns <modelo.mlmodelc> <drive> <entrada.f32> <saida.f32>
// Licença MIT.
#include <chrono>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <fstream>
#include <string>
#include <vector>

#include "efeitos/saturacao_bnns.hpp"

int main(int argc, char **argv) {
    if (argc != 5) {
        std::fprintf(stderr, "uso: %s <modelo.mlmodelc> <drive> <entrada.f32> <saida.f32>\n", argv[0]);
        return 2;
    }
    std::string erro;
    const auto inicio = std::chrono::steady_clock::now();
    auto modelo = remix::efeitos::SaturacaoBNNS::abrir(argv[1], erro);
    const auto aberto = std::chrono::steady_clock::now();
    if (!modelo) {
        std::fprintf(stderr, "o modelo não abriu: %s\n", erro.c_str());
        return 1;
    }
    std::ifstream entrada(argv[3], std::ios::binary | std::ios::ate);
    if (!entrada.is_open()) {
        std::fprintf(stderr, "a entrada não abriu: %s\n", argv[3]);
        return 1;
    }
    const auto posicao = entrada.tellg();
    if (posicao < 0) {  // sem isto, o -1 de um tellg falho virava SIZE_MAX e vector explodia em std::bad_alloc
        std::fprintf(stderr, "não foi possível medir a entrada: %s\n", argv[3]);
        return 1;
    }
    const auto bytes = static_cast<std::size_t>(posicao);
    std::vector<float> canal(bytes / sizeof(float));
    entrada.seekg(0);
    entrada.read(reinterpret_cast<char *>(canal.data()), static_cast<std::streamsize>(canal.size() * sizeof(float)));
    if (entrada.gcount() != static_cast<std::streamsize>(canal.size() * sizeof(float))) {
        std::fprintf(stderr, "a entrada encurtou na leitura: %s\n", argv[3]);
        return 1;
    }
    const auto n = static_cast<std::int64_t>(canal.size());
    const float drive = std::strtof(argv[2], nullptr);
    std::vector<float> forte(canal), repetido(canal);
    for (float &x : forte) x *= 8.0f;
    const auto preparado = std::chrono::steady_clock::now();
    modelo->processar(canal.data(), n, drive);
    const auto fim = std::chrono::steady_clock::now();
    modelo->processar(forte.data(), n, 1.0f - drive);
    modelo->processar(repetido.data(), n, drive);
    if (std::memcmp(canal.data(), repetido.data(), canal.size() * sizeof(float)) != 0) {
        std::fprintf(stderr, "o estado do sinal anterior vazou para o seguinte\n");
        return 1;
    }
    const auto ms = [](auto d) { return std::chrono::duration<double, std::milli>(d).count(); };
    std::fprintf(stderr, "versao=%d bloco=%d; abrir: %.1f ms; processar %zu amostras: %.1f ms\n",
                 modelo->versao(), modelo->tamanhoDoBloco(), ms(aberto - inicio), canal.size(), ms(fim - preparado));
    std::ofstream saida(argv[4], std::ios::binary);
    saida.write(reinterpret_cast<const char *>(canal.data()), static_cast<std::streamsize>(canal.size() * sizeof(float)));
    return 0;
}
