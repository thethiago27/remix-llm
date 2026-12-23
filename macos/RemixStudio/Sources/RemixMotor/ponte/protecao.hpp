// Toda função da ABI roda dentro de `proteger`: exceção nenhuma atravessa a fronteira C.
#pragma once

#include <exception>
#include <new>
#include <string>

#include "comum/erros.hpp"
#include "ponte/tipos.hpp"

namespace remix {

inline void escrever_erro(RMTexto **erro, const std::string &mensagem) noexcept {
    if (!erro) return;
    try {
        *erro = new RMTexto(mensagem);
    } catch (...) {
        *erro = nullptr;
    }
}

template <typename F>
RMStatus proteger(RMTexto **erro, F &&corpo) noexcept {
    if (erro) *erro = nullptr;
    try {
        corpo();
        return RM_OK;
    } catch (const Cancelado &) {
        return RM_CANCELADO;
    } catch (const ErroDeEntrada &e) {
        escrever_erro(erro, e.what());
        return RM_ERRO_ENTRADA;
    } catch (const ErroDeAnalise &e) {
        escrever_erro(erro, e.what());
        return RM_ERRO_ANALISE;
    } catch (const ErroDeArquivo &e) {
        escrever_erro(erro, e.what());
        return RM_ERRO_ARQUIVO;
    } catch (const ErroDeMemoria &e) {
        escrever_erro(erro, e.what());
        return RM_ERRO_MEMORIA;
    } catch (const std::bad_alloc &) {
        escrever_erro(erro, "Memória insuficiente.");
        return RM_ERRO_MEMORIA;
    } catch (const std::exception &e) {
        escrever_erro(erro, e.what());
        return RM_ERRO_INTERNO;
    } catch (...) {
        escrever_erro(erro, "Erro interno desconhecido no motor.");
        return RM_ERRO_INTERNO;
    }
}

/// Um NaN na entrada derruba a análise: o `std::sort` dos percentis não aceita um valor sem ordem.
inline void exigir_finito(const Audio &audio, const char *nome) {
    if (!audio.finito()) throw ErroDeAnalise(std::string("O áudio ") + nome + " tem valores inválidos (NaN ou infinito) e não pode ser analisado.");
}

}  // namespace remix
