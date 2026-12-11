// Primitivas do módulo comum/ (porta do NumPy) e do pool/progresso, para os testes de fidelidade.
#include <algorithm>
#include <atomic>
#include <chrono>
#include <cstdint>
#include <thread>
#include <stdexcept>
#include <vector>

#include "comum/numerico.hpp"
#include "comum/pcg64.hpp"
#include "comum/pool.hpp"
#include "comum/progresso.hpp"
#include "diagnostico/registro.hpp"

namespace remix::diagnostico {
namespace {

using nlohmann::json;

bool e_f32(const json &p) { return p.value("tipo", "f64") == "f32"; }

template <typename T>
std::vector<T> valores(const json &p) {
    std::vector<T> v;
    for (const auto &x : p.at("valores")) v.push_back(static_cast<T>(x.get<double>()));
    return v;
}

}  // namespace

void registrar_comum(Registro &r) {
    r["np_soma"] = [](Contexto &c) {  // np.sum de um vetor contíguo
        if (e_f32(c.parametros)) {
            const auto v = valores<float>(c.parametros);
            c.saida["valor"] = static_cast<double>(soma(v.data(), static_cast<std::int64_t>(v.size())));
        } else {
            const auto v = valores<double>(c.parametros);
            c.saida["valor"] = soma(v.data(), static_cast<std::int64_t>(v.size()));
        }
    };
    r["np_media"] = [](Contexto &c) {
        if (e_f32(c.parametros)) {
            const auto v = valores<float>(c.parametros);
            c.saida["valor"] = static_cast<double>(media(v.data(), static_cast<std::int64_t>(v.size())));
        } else {
            const auto v = valores<double>(c.parametros);
            c.saida["valor"] = media(v.data(), static_cast<std::int64_t>(v.size()));
        }
    };
    r["np_mediana"] = [](Contexto &c) {
        if (e_f32(c.parametros)) c.saida["valor"] = static_cast<double>(mediana(valores<float>(c.parametros)));
        else c.saida["valor"] = mediana(valores<double>(c.parametros));
    };
    r["np_percentil"] = [](Contexto &c) {  // {"tipo", "valores", "q"}: q em [0, 100]
        const double q = c.parametros.at("q").get<double>();
        if (e_f32(c.parametros)) c.saida["valor"] = static_cast<double>(percentil(valores<float>(c.parametros), q));
        else c.saida["valor"] = percentil(valores<double>(c.parametros), q);
    };
    r["np_linspace"] = [](Contexto &c) {  // {"inicio", "fim", "n", "endpoint"}
        c.saida["valores"] = linspace(c.parametros.at("inicio").get<double>(), c.parametros.at("fim").get<double>(),
                                      c.parametros.at("n").get<std::int64_t>(), c.parametros.value("endpoint", true));
    };
    r["np_arredondar"] = [](Contexto &c) {  // round() do Python e np.round: meio-para-par
        json saida = json::array();
        for (const auto &x : c.parametros.at("valores")) saida.push_back(arredondar_par(x.get<double>()));
        c.saida["valores"] = saida;
    };
    r["np_truncar"] = [](Contexto &c) {  // int() do Python
        json saida = json::array();
        for (const auto &x : c.parametros.at("valores")) saida.push_back(truncar(x.get<double>()));
        c.saida["valores"] = saida;
    };
    // Pool: tarefa i escreve i*i + 1 na posição i; a soma na ordem dos índices não depende do número de threads.
    // {"threads", "tarefas", "falhas": [índices que lançam], "chamadas"?: quantas threads chamam executar ao mesmo tempo (padrão 1),
    //  "aninhar"?: cada tarefa chama executar no mesmo pool com 8 tarefas e lança se a soma delas sair errada}
    //   -> {"soma", "somas": uma por chamada, "excecao": mensagem da tarefa de menor índice que falhou, "threads"}
    r["pool_executar"] = [](Contexto &c) {
        PoolDeThreads pool(static_cast<std::size_t>(c.parametros.at("threads").get<int>()));
        const auto n = c.parametros.at("tarefas").get<std::size_t>();
        const auto chamadas = static_cast<std::size_t>(std::max(c.parametros.value("chamadas", 1), 1));
        std::vector<bool> falha(n, false);
        for (const auto &i : c.parametros.value("falhas", json::array())) falha.at(i.get<std::size_t>()) = true;
        const bool aninhar = c.parametros.value("aninhar", false);
        std::vector<std::int64_t> somasPorChamada(chamadas, 0);
        std::vector<std::string> excecoesPorChamada(chamadas);
        auto rodar = [&](std::size_t qual) {
            std::vector<std::int64_t> destino(n, 0);  // um destino por chamada: threads distintas nunca escrevem no mesmo vetor
            std::string excecao;
            try {
                pool.executar(n, [&](std::size_t i) {
                    if (falha[i]) throw std::runtime_error("falha na tarefa " + std::to_string(i));
                    if (aninhar) {
                        std::vector<std::int64_t> interno(8, 0);
                        pool.executar(interno.size(), [&](std::size_t j) { interno[j] = static_cast<std::int64_t>(j * j + 1); });
                        std::int64_t somaInterna = 0;
                        for (const auto v : interno) somaInterna += v;
                        if (somaInterna != 148) throw std::runtime_error("lote aninhado errado na tarefa " + std::to_string(i));  // Σ j²+1, j < 8
                    }
                    destino[i] = static_cast<std::int64_t>(i * i + 1);
                });
            } catch (const std::exception &e) {
                excecao = e.what();
            }
            std::int64_t total = 0;
            for (const auto v : destino) total += v;  // ordem fixa
            somasPorChamada[qual] = total;
            excecoesPorChamada[qual] = excecao;
        };
        if (chamadas <= 1) {
            rodar(0);
        } else {
            std::vector<std::jthread> threads;
            for (std::size_t q = 0; q < chamadas; ++q) threads.emplace_back([&, q] { rodar(q); });
            threads.clear();  // junta todas antes de ler os resultados
        }
        c.saida["soma"] = somasPorChamada.at(0);
        c.saida["somas"] = somasPorChamada;
        for (const auto &e : excecoesPorChamada) {
            if (!e.empty()) {
                c.saida["excecao"] = e;
                break;  // a da primeira chamada que falhou
            }
        }
        c.saida["threads"] = pool.threads();
    };
    // PCG64 do NumPy: {"semente", "n", "metodo": "standard_normal"|"random", "formato": "json"|"bytes"}. Em "bytes", devolve os doubles
    // brutos (little-endian) em base64, para n grande (o teste calcula o SHA-256).
    r["pcg64_valores"] = [](Contexto &c) {
        Pcg64 rng(c.parametros.at("semente").get<std::uint64_t>());
        const auto n = c.parametros.at("n").get<std::size_t>();
        const bool normal = c.parametros.value("metodo", "standard_normal") == "standard_normal";
        std::vector<double> v(n);
        for (auto &x : v) x = normal ? rng.standard_normal() : rng.random();
        if (c.parametros.value("formato", "json") == "bytes") {
            static const char *alfabeto = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
            const auto *b = reinterpret_cast<const unsigned char *>(v.data());
            const std::size_t total = v.size() * sizeof(double);
            std::string saida;
            saida.reserve((total + 2) / 3 * 4);
            for (std::size_t i = 0; i < total; i += 3) {
                const unsigned a = b[i], m = i + 1 < total ? b[i + 1] : 0, z = i + 2 < total ? b[i + 2] : 0;
                saida.push_back(alfabeto[a >> 2]);
                saida.push_back(alfabeto[((a & 3) << 4) | (m >> 4)]);
                saida.push_back(i + 1 < total ? alfabeto[((m & 15) << 2) | (z >> 6)] : '=');
                saida.push_back(i + 2 < total ? alfabeto[z & 63] : '=');
            }
            c.saida["base64"] = saida;
        } else {
            c.saida["valores"] = v;
        }
        c.saida["n"] = n;
    };
    // Estado do PCG64 depois de semeado (como np.random.PCG64(semente).state): inteiros de 128 bits em decimal.
    r["pcg64_estado"] = [](Contexto &c) {
        Pcg64 rng(c.parametros.at("semente").get<std::uint64_t>());
        c.saida = {{"state", Pcg64::decimal(rng.estado())}, {"inc", Pcg64::decimal(rng.incremento())}};
        const auto estado = SeedSequence(c.parametros.at("semente").get<std::uint64_t>()).gerar_estado64(4);
        c.saida["sementes_uint64"] = json::array();
        for (const auto v : estado) c.saida["sementes_uint64"].push_back(std::to_string(v));
    };
    // Simula uma operação longa de um job: {"job": endereço do RMJob, "passos", "espera_ms"}. Em cada passo verifica o cancelamento
    // (RM_CANCELADO se pedido) e informa o progresso. Só os testes da ponte Swift usam, porque as operações reais ainda não existem.
    r["job_simular"] = [](Contexto &c) {
        auto *job = reinterpret_cast<RMJob *>(static_cast<std::uintptr_t>(c.parametros.at("job").get<std::uint64_t>()));
        const int passos = c.parametros.at("passos").get<int>();
        const auto espera = std::chrono::milliseconds(c.parametros.value("espera_ms", 0));
        for (int i = 0; i < passos; ++i) {
            job->cancelamento.verificar();
            job->progresso.informar(static_cast<double>(i + 1) / passos, "passo " + std::to_string(i + 1));
            if (espera.count() > 0) std::this_thread::sleep_for(espera);
        }
        c.saida["passos"] = passos;
    };
    // Progresso com limite de frequência: {"chamadas", "intervalo_ms"} -> quantas chegaram ao callback e se a primeira e a final passaram
    r["progresso_limite"] = [](Contexto &c) {
        int entregues = 0;
        double primeira = -1, ultima = -1;
        Progresso p([&](double f, const std::string &) {
            if (entregues++ == 0) primeira = f;
            ultima = f;
        }, std::chrono::milliseconds(c.parametros.value("intervalo_ms", 50)));
        const int n = c.parametros.at("chamadas").get<int>();
        for (int i = 0; i <= n; ++i) p.informar(static_cast<double>(i) / n, "teste");
        c.saida = {{"entregues", entregues}, {"primeira", primeira}, {"ultima", ultima}};
    };
}

}  // namespace remix::diagnostico
