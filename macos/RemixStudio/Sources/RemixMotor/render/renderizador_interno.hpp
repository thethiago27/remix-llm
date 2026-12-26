// Declaração interna do Renderizador: renderizador.cpp tem o vocal, a bateria original, a harmonia e a orquestração;
// programacao_render.cpp tem os chops e o tratamento dos loops harmônicos. Nada daqui faz parte da ABI.
#pragma once

#include <map>
#include <memory>
#include <vector>

#include "render/renderizador.hpp"

namespace remix {

inline constexpr double CHOPS_RELATIVO_LUFS = -1.0;  // os chops são o gancho: quase no nível da base
inline constexpr double SINTES_RELATIVO_LUFS = -2.0;  // loops harmônicos e texturas (o bus "sintes") logo abaixo da base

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
    void colocarBateriaPecas(const SecaoDoPlano &secao, const flags::BateriaPecasDaSecao &pecas, int inicio, Audio &bus,
                             const std::array<double, 4> &volumes);
    const Audio &compassoEsticado(TipoDeStem tipo, int indice, std::int64_t alvo, int transpor);
    const Audio &compassoEsticadoStem(const StemIdentificado &stem, TipoDeStem tipo, int indice, std::int64_t alvo, int transpor);
    std::vector<TrechoDeVocal> resolverSobreposicoes(std::vector<TrechoDeVocal> trechos, std::int64_t janela);
    // `registrarCortes_` falso na segunda passada (F-ESTICAR-CONTINUO): o corte não entra no resultado_, que é o da passada sem a flag.
    Audio recortar(const Audio &audio, const CorteDeVocal &corte);
    Audio picotar(const Audio &trecho, std::int64_t alvo, int divisoes) const;

    // Com a F-CHOPS-LIMITE (tarefa 36.5): `limiteSemitons` limita a transposição de cada chop e `todasAsCandidatas` escolhe entre todas as
    // sílabas da seção (não só as 5 melhores), para pegar a mais próxima do alvo e afinar menos. Com `comFlags`, a escala da F-TOM-CONFIANCA
    // e a afinação da F-AFINACAO-REFERENCIA.
    void programarChops(const SecaoDoPlano &secao, int inicio, Audio &bus, double limiteSemitons = 12.0, bool todasAsCandidatas = false,
                        bool comFlags = false, bool semVolume = false);

    // O bus "sintes": os loops harmônicos e as texturas do catálogo. Com `semSubNoMolhado`, também devolve nele a mesma saída sem o sub do
    // reverb (F-FX-SEM-SUB, tarefa 34.10).
    Audio tratarLoopsHarmonicos(const Audio &bus, Audio *semSubNoMolhado = nullptr, const flags::ReverbDoPlano *reverbEstudio = nullptr) const;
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
    DetectorDePausas pausas_;
    BancoDeSilabas silabas_;
    std::optional<BancoDeSilabas> silabasComFlags_;  // F-CHOPS-PITCH-NEURAL (Frente 2): sílabas com F0 neural, isolado de `silabas_`
    std::map<ChaveDeCompasso, std::shared_ptr<const Audio>> esticados_;
    bool esticarContinuo_ = false;   // `compassosPorOrigem` estica a região contínua numa passada só (F-ESTICAR-CONTINUO)
    bool registrarCortes_ = true;    // os cortes da voz só entram no resultado_ na passada sem a flag
    // Os toms e os pratos das peças (ou a banda de cima da bateria original), acompanhados para os sub-buses espaciais (tarefa 48.1), só na
    // passada da bateria original que vai à saída. Nulo, nada muda.
    Audio *aereosOriginais_ = nullptr;
    std::unique_ptr<CacheDeCompassos> cachePropria_;
    CacheDeCompassos *cache_ = nullptr;
    ResultadoDoRender resultado_;
    std::string etapa_ = "preparar o render";
};

}  // namespace remix
