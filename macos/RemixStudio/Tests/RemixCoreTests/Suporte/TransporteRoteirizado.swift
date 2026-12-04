import Foundation
@testable import RemixCore

/// O transporte simulado do v2 (tarefas 40.2 a 40.5): responde cada requisição com o turno que o roteiro der para ela (o roteiro vê a requisição
/// e o número dela, de 0) e guarda as requisições. Nada vai à rede.
final class TransporteRoteirizado: TransporteGemini, @unchecked Sendable {
    let tipo: TipoDeTransporte = .interactions
    private let trava = NSLock()
    private var recebidas: [RequisicaoAoModelo] = []
    private var chavesRecebidas: [String] = []
    private let responder: @Sendable (RequisicaoAoModelo, Int) throws -> TurnoDoModelo

    init(_ responder: @escaping @Sendable (RequisicaoAoModelo, Int) throws -> TurnoDoModelo) { self.responder = responder }

    /// Os turnos em ordem; depois deles, um turno só de texto.
    convenience init(turnos: [TurnoDoModelo]) {
        self.init { _, n in n < turnos.count ? turnos[n] : Turnos.texto("Encerrado.", numero: n + 1) }
    }

    func enviar(_ requisicao: RequisicaoAoModelo, chave: String) async throws -> TurnoDoModelo {
        try Task.checkCancellation()
        return try responder(requisicao, anotar(requisicao, chave))
    }

    private func anotar(_ requisicao: RequisicaoAoModelo, _ chave: String) -> Int {
        trava.withLock {
            recebidas.append(requisicao)
            chavesRecebidas.append(chave)
            return recebidas.count - 1
        }
    }

    var requisicoes: [RequisicaoAoModelo] { trava.lock(); defer { trava.unlock() }; return recebidas }
    var chaves: [String] { trava.lock(); defer { trava.unlock() }; return chavesRecebidas }
}

/// Turnos da Interactions API para os roteiros.
enum Turnos {
    /// Um turno com as chamadas dadas, nos passos brutos (`function_call`) e nas chamadas; o id de cada uma é "f<turno>_<k>".
    static func chamadas(_ itens: [(String, JSONValor)], texto: String = "", numero: Int) -> TurnoDoModelo {
        let chamadas = itens.enumerated().map { k, item in ChamadaDeFuncao(id: "f\(numero)_\(k + 1)", nome: item.0, argumentos: item.1) }
        var passos: [JSONValor] = [["type": "thought", "signature": .texto("sig_\(numero)")]]
        passos += chamadas.map { ["type": "function_call", "id": .texto($0.id), "name": .texto($0.nome), "arguments": $0.argumentos] }
        if !texto.isEmpty { passos.append(["type": "model_output", "content": [["type": "text", "text": .texto(texto)]]]) }
        return TurnoDoModelo(idDaInteracao: "int_\(numero)", passosBrutos: passos, chamadas: chamadas, texto: texto,
                             uso: ["total_input_tokens": .inteiro(Int64(100 * numero)), "total_output_tokens": 50])
    }

    static func texto(_ t: String, numero: Int) -> TurnoDoModelo {
        TurnoDoModelo(idDaInteracao: "int_\(numero)", passosBrutos: [["type": "model_output", "content": [["type": "text", "text": .texto(t)]]]], texto: t)
    }

    static func malformado(numero: Int) -> TurnoDoModelo {
        TurnoDoModelo(idDaInteracao: "int_\(numero)", passosBrutos: [["type": "thought", "signature": .texto("sig_\(numero)")]],
                      motivoDeFim: "MALFORMED_FUNCTION_CALL", chamadaMalformada: true)
    }
}

/// Um planejador v2 de teste: transporte roteirizado, cofre em memória, motor simulado e o bundle real de skills.
enum BancadaDoV2 {
    static func planejador(_ transporte: any TransporteGemini, motor: any MotorDasFerramentasV2 = MotorSimulado(), audio: Bool = false,
                           orcamento: OrcamentoV2 = .padrao, chave: String = "chave-de-teste-v2", guardar: Bool = false,
                           log: (@Sendable (String) -> Void)? = nil) throws -> PlanejadorGeminiV2 {
        try PlanejadorGeminiV2(modelo: "gemini-4-hydrogen", transporte: transporte, cofre: CofreDeChavesEmMemoria(chaveInicial: chave),
                               guardarNoServidor: guardar, orcamento: orcamento,
                               ferramentas: FerramentasV2(motor: motor, skills: try CatalogoDeSkills.carregarDoBundle(), audioExperimental: audio),
                               aoRegistrarLog: log)
    }

    static func planejar(_ p: PlanejadorGeminiV2, detalhes: DetalhesDaAnalise? = nil, flags: Set<FlagDoMotor.ID> = []) async throws -> ResultadoDoPlanejamentoV2 {
        try await p.planejarV2(try PlanosDeLint.analise(), detalhes: detalhes, pedido: "remix house com drop forte", stems: ["vocals", "drums", "bass", "other"],
                               flags: flags, limiares: try Limiares.doBundle())
    }

    static var base: JSONValor { BancadaDeFerramentas.textoDoPlano(PlanosDeLint.base) }
}
