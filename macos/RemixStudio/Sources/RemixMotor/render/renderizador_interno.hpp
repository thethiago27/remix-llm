// Declaração interna do Renderizador: renderizador.cpp tem o vocal, a bateria original, a harmonia e a orquestração;
// programacao.cpp tem a bateria programada, o baixo, os sintes e os chops. Nada daqui faz parte da ABI.
#pragma once

#include <map>
#include <memory>
#include <tuple>
#include <vector>

#include "render/renderizador.hpp"

namespace remix {

inline constexpr double GANHO_808 = 0.75;
inline constexpr double CHOPS_RELATIVO_LUFS = -1.0;  // os chops são o gancho: quase no nível da base
inline constexpr double SINTES_RELATIVO_LUFS = -2.0;  // sintetizadores logo abaixo da base

// Velocidade de um símbolo de padrão ('x' cheio, 'o' fantasma).
double velocidadeDoSimbolo(char simbolo) noexcept;

class Renderizador {
public:
    Renderizador(const Plano &plano, const EntradaDoRender &entrada, const OpcoesDoRender &opcoes, const ContextoDoRender &contexto);

    ResultadoDoRender executar();

private:
    // vocal, bateria original e harmonia: compassos da original esticados para a grade nova
    std::vector<TrechoDeVocal> trechosDeVocal(const SecaoDoPlano &secao, int inicio);
    Audio compassosPorOrigem(const std::vector<int> &origens, int inicio, int transpor, TipoDeStem stem);
    Audio compassosPorOrigemStem(const StemIdentificado &stem, TipoDeStem tipo, const std::vector<int> &origens, int inicio, int transpor);
    // F-ESTICAR-CONTINUO (tarefa 36.1): quando os compassos de origem são consecutivos, estica a região inteira numa passada só e a soma no
    // buffer, sem as emendas do compasso a compasso. Devolve falso (e não toca o buffer) quando a região não é contínua.
    bool regiaoContinua(const std::vector<int> &origens, int inicio, int transpor, TipoDeStem stem, std::int64_t a0, Audio &buffer);
    bool regiaoContinuaStem(const Audio &fonte, TipoDeStem tipo, const std::vector<int> &origens, int inicio, int transpor, std::int64_t a0,
                            Audio &buffer);
    void colocarHarmonia(const SecaoDoPlano &secao, int inicio, Audio &bus);
    void colocarBateriaOriginal(const SecaoDoPlano &secao, int inicio, Audio &bus);
    void colocarBateriaPecas(const SecaoDoPlano &secao, const flags::BateriaPecasDaSecao &pecas, int inicio, Audio &bus);
    const Audio &compassoEsticado(TipoDeStem tipo, int indice, std::int64_t alvo, int transpor);
    const Audio &compassoEsticadoStem(const StemIdentificado &stem, TipoDeStem tipo, int indice, std::int64_t alvo, int transpor);
    std::vector<TrechoDeVocal> resolverSobreposicoes(std::vector<TrechoDeVocal> trechos, std::int64_t janela);
    // `registrarCortes_` falso na segunda passada (F-ESTICAR-OPCOES/CONTINUO): o corte não entra no resultado_, que é o da passada sem a flag.
    Audio recortar(const Audio &audio, const CorteDeVocal &corte);
    Audio picotar(const Audio &trecho, std::int64_t alvo, int divisoes) const;

    // partes programadas (programacao.cpp)
    std::vector<std::int64_t> programarBateria(const SecaoDoPlano &secao, int inicio, Audio &bus, int indiceDaSecao = 0);
    // F-GROOVE-SIMBOLICO (tarefa 47.1): a bateria com os fills, a variação, os acentos e o micro-timing (render/flags/groove_simbolico.hpp)
    std::vector<std::int64_t> programarBateriaComGroove(const SecaoDoPlano &secao, int inicio, Audio &bus, int indiceDaSecao);
    void roloDeCaixa(int compasso, int total, int inicio, Audio &bus);
    // Com `comFlags`, as notas das flags harmônicas: as do baixo da F-BAIXO-ROBUSTO (tarefa 36.11, `analiseDoBaixoComFlags_`), a escala dos
    // graus da F-TOM-CONFIANCA (tarefa 36.13, `opcoes_.escalaComFlags`) e a afinação da F-AFINACAO-REFERENCIA (tarefa 36.15, `opcoes_.desvioDaAfinacao`).
    // Com a F-GROOVE-SIMBOLICO (tarefa 47.1, `opcoes_.groove`), as notas de aproximação da seção `indiceDaSecao`.
    void programarBaixo(const SecaoDoPlano &secao, int inicio, Audio &bus, bool seco, bool comFlags = false, int indiceDaSecao = 0);
    void programarSinte(const Sinte &camada, const SecaoDoPlano &secao, int inicio, Audio &bus, bool comFlags = false, int indiceDaSecao = 0);
    // Com a F-CHOPS-LIMITE (tarefa 36.5): `limiteSemitons` limita a transposição de cada chop e `todasAsCandidatas` escolhe entre todas as
    // sílabas da seção (não só as 5 melhores), para pegar a mais próxima do alvo e afinar menos. Com `comFlags`, a escala da F-TOM-CONFIANCA
    // e a afinação da F-AFINACAO-REFERENCIA.
    void programarChops(const SecaoDoPlano &secao, int inicio, Audio &bus, double limiteSemitons = 12.0, bool todasAsCandidatas = false,
                        bool comFlags = false);

    // Com `semSubNoMolhado`, também devolve nele os sintes sem o sub do eco e do reverb (F-FX-SEM-SUB, tarefa 34.10).
    Audio tratarSintes(const std::vector<std::pair<Instrumento, Audio>> &camadas, const std::vector<std::int64_t> &kicks,
                       Audio *semSubNoMolhado = nullptr, const flags::ReverbDoPlano *reverbEstudio = nullptr);
    std::optional<Audio> sintetizarExterno(std::string_view instrumento, const std::vector<double> &notas,
                                           std::int64_t duracao, double desvio, bool acento, int canaisEsperados) const;
    void verificarCancelamento() const;
    void informar(double fracao, const std::string &etapa) const;
    void conferirMemoria(std::int64_t n, std::size_t camadas) const;

    const Plano &plano_;
    const Analise &analise_;
    EntradaDoRender entrada_;
    OpcoesDoRender opcoes_;
    ContextoDoRender contexto_;
    Grade grade_;
    Tonalidade tom_;
    sintese::KitDeBateria kit_;
    DetectorDePausas pausas_;
    BancoDeSilabas silabas_;
    std::optional<BancoDeSilabas> silabasComFlags_;  // F-CHOPS-PITCH-NEURAL (Frente 2): sílabas com F0 neural, isolado de `silabas_`
    std::vector<Audio> caixasDeRolo_;
    std::map<std::tuple<int, std::vector<double>, std::int64_t>, Audio> notasCache_;
    std::map<std::tuple<int, int, std::int64_t, bool, bool, std::int64_t>, Audio> notasBaixoCache_;
    std::map<ChaveDeCompasso, std::shared_ptr<const Audio>> esticados_;
    // F-ESTICAR-OPCOES (tarefa 36.3): a segunda passada do esticamento, com o motor R2, num mapa próprio (o cache compartilhado é do R3).
    std::map<ChaveDeCompasso, std::shared_ptr<const Audio>> esticadosComFlags_;
    bool esticarComFlags_ = false;   // `compassoEsticado` lê o mapa com a flag em vez do sem (F-ESTICAR-OPCOES)
    bool esticarContinuo_ = false;   // `compassosPorOrigem` estica a região contínua numa passada só (F-ESTICAR-CONTINUO)
    bool registrarCortes_ = true;    // os cortes da voz só entram no resultado_ na passada sem a flag
    // Os aéreos acompanhados dos sub-buses espaciais (tarefa 48.1): com eles, o hat e o perc programados também somam em
    // `aereosProgramados_`, e os toms e os pratos das peças (ou a banda de cima da bateria original) em `aereosOriginais_`, só na passada da
    // bateria original que vai à saída. Nulos, nada muda.
    Audio *aereosProgramados_ = nullptr;
    Audio *aereosOriginais_ = nullptr;
    // F-BAIXO-ROBUSTO (tarefa 36.11): a análise com as notas do baixo corrigidas, que a segunda programação do baixo lê
    std::optional<Analise> analiseDoBaixoComFlags_;
    std::unique_ptr<CacheDeCompassos> cachePropria_;
    CacheDeCompassos *cache_ = nullptr;
    ResultadoDoRender resultado_;
    std::string etapa_ = "preparar o render";
};

}  // namespace remix
