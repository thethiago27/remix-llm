import Foundation
@testable import RemixCore

/// O motor simulado das ferramentas do v2 (tarefas 39.4 e 40.2 a 40.4): métricas v2 montadas a partir do plano, um master do tamanho que o motor
/// daria e, quando `reprovar` diz, uma amostra NaN no master (o portão duro V-NAO-FINITO). Conta os renders.
final class MotorSimulado: MotorDasFerramentasV2, @unchecked Sendable {
    private let trava = NSLock()
    private var feitos: [(tipo: String, secoes: [String])] = []
    private let reprovar: @Sendable (Plano) -> Bool
    private let masterEstudio: (@Sendable (Plano) -> RelatorioMasterEstudio?)?
    /// O tamanho fixo do trecho de áudio; nil dá o tamanho do pedido (16 kHz). As propriedades usam um trecho curto: o WAV e o base64 de 15 s,
    /// em centenas de sessões no build de depuração, levavam minutos.
    private let amostrasDoTrecho: Int?

    init(reprovar: @escaping @Sendable (Plano) -> Bool = { _ in false }, amostrasDoTrecho: Int? = nil,
         masterEstudio: (@Sendable (Plano) -> RelatorioMasterEstudio?)? = nil) {
        self.reprovar = reprovar
        self.amostrasDoTrecho = amostrasDoTrecho
        self.masterEstudio = masterEstudio
    }

    var renders: [(tipo: String, secoes: [String])] { trava.lock(); defer { trava.unlock() }; return feitos }

    private func anotar(_ tipo: String, _ plano: Plano) {
        trava.lock(); feitos.append((tipo, plano.secoes.map(\.nome))); trava.unlock()
    }

    func previa(_ plano: Plano, id: String, guardarAudio: Bool) async throws -> (metricas: MetricasV2, masterEstudio: RelatorioMasterEstudio?) {
        anotar("previa", plano)
        return (try Self.metricas(plano), masterEstudio?(plano))
    }

    func renderInteiro(_ plano: Plano) async throws -> (metricas: MetricasV2, master: SinalDoMaster, masterEstudio: RelatorioMasterEstudio?) {
        anotar("inteiro", plano)
        return (try Self.metricas(plano), SinalDoMaster(canais: 2, amostras: Verificador.amostrasEsperadas(plano), finito: !reprovar(plano)), masterEstudio?(plano))
    }

    func trecho(daPrevia id: String, inicioS: Double, fimS: Double) async throws -> TrechoParaLLM {
        TrechoParaLLM.wav(Array(repeating: 0, count: amostrasDoTrecho ?? Int(((fimS - inicioS) * 16000).rounded())), taxa: 16000)
    }

    /// Métricas que não reprovam nenhum portão duro: pico e true peak abaixo do teto e a voz medida onde o plano pede voz.
    static func metricas(_ plano: Plano) throws -> MetricasV2 {
        var inicio = 0.0
        let porCompasso = 240 / plano.bpm
        let secoes: [JSONValor] = plano.secoes.map { s in
            defer { inicio += Double(s.compassos) * porCompasso }
            return ["nome": .texto(s.nome), "compassos": .inteiro(Int64(s.compassos)), "inicio_s": .real(inicio),
                    "fim_s": .real(inicio + Double(s.compassos) * porCompasso),
                    "lufs_short_term": ["p10": -10.0, "p50": -9.0, "max": -8.0], "lufs_momentary_max": -7.5,
                    "lufs_por_bus": ["vocal": s.vocal == .nenhum ? .nulo : -18.0],
                    "smr_presenca_db_por_compasso": .lista(Array(repeating: 3.0, count: s.compassos)), "grave_soma_menos_808_db": 0.5]
        }
        let raiz: JSONValor = ["global": ["lufs_integrado": -9.0, "true_peak_dbtp": -1.2, "pico_amostra_dbfs": -1.3, "plr_db": 8.0, "lra_lu": .nulo],
                               "secoes": .lista(secoes)]
        return try MetricasV2(texto: EscritorJSON.escrever(raiz, indentacao: nil))
    }
}
