import CoreML
import Foundation

// Tarefa 48.7 (design de 10/12/2026, seção 5.3 e Apêndice A.4): o `espacial-atmos-v1` em CoreML, treinado e exportado em tools/treino-espacial.
// O contrato do modelo: `entrada_slots` [1, 9, T, 24], `condicao` [1, T, 4] e `mascara` [1, T] entram, `saida` [1, 6, T, 5] sai, tudo Float32,
// com T flexível de 1 a 1024 batidas. Músicas mais longas passam em janelas de 1024 que se sobrepõem: cada janela vale só no miolo, longe das
// bordas mais que o campo receptivo da rede (±14 batidas), e a saída fica igual à da sequência inteira. A saída vai para a guarda física no
// `MasterAtmos`, como a do palco determinístico.

public enum ErroDoDiretorEspacial: Error, Sendable, Equatable, LocalizedError {
    case modelo(String)

    public var errorDescription: String? {
        switch self {
        case .modelo(let motivo): "O diretor espacial não rodou: \(motivo)."
        }
    }
}

/// O diretor espacial neural, do `.mlmodelc` compilado, carregado uma vez.
public final class DiretorEspacialCoreML: DiretorEspacial, @unchecked Sendable {
    /// O maior T que o modelo aceita (o `ct.RangeDim` da exportação).
    public static let batidasMaximas = 1024
    /// As batidas de cada borda de uma janela que não valem: mais que o campo receptivo de ±14 batidas dos dois blocos convolucionais.
    public static let margemDaJanela = 16

    public let identificador: String
    private let modelo: MLModel
    private let janela: Int
    private let margem: Int
    private let trava = NSLock()  // uma previsão por vez: o MLModel não promete previsões simultâneas

    /// `janela` e `margem` só mudam nos testes do janelamento.
    public init(compilado: URL, identificador: String, unidades: MLComputeUnits = .all, janela: Int = batidasMaximas,
                margem: Int = margemDaJanela) throws {
        precondition(janela > 2 * margem && janela <= Self.batidasMaximas)
        let configuracao = MLModelConfiguration()
        configuracao.computeUnits = unidades
        do {
            modelo = try MLModel(contentsOf: compilado, configuration: configuracao)
        } catch {
            throw ErroDoDiretorEspacial.modelo("não abriu \(compilado.lastPathComponent) (\(error.localizedDescription))")
        }
        self.identificador = identificador
        self.janela = janela
        self.margem = margem
    }

    /// As janelas `[inicio, fim)` que rodam e o trecho `[de, ate)` que cada uma escreve: uma só até `janela` batidas; depois, janelas de
    /// `janela` que avançam `janela − 2·margem`, cada uma valendo no miolo (a primeira desde o começo, a última até o fim).
    static func janelas(batidas t: Int, janela: Int, margem: Int) -> [(inicio: Int, fim: Int, de: Int, ate: Int)] {
        guard t > janela else { return [(0, t, 0, t)] }
        var saida: [(inicio: Int, fim: Int, de: Int, ate: Int)] = []
        var inicio = 0
        while true {
            let fim = min(inicio + janela, t)
            let ultima = fim == t
            let de = inicio == 0 ? 0 : inicio + margem
            let ate = ultima ? t : fim - margem
            saida.append((inicio, fim, de, ate))
            if ultima { return saida }
            inicio = min(inicio + janela - 2 * margem, t - janela)
        }
    }

    public func dirigir(_ entrada: EntradaEspacial) throws -> SaidaDoDiretorEspacial {
        let t = entrada.batidas
        guard t > 0 else { throw ErroDoDiretorEspacial.modelo("a música não tem batidas") }
        let n = ContratoEspacial.totalDeSlots, f = ContratoEspacial.totalDeFeatures, c = ContratoEspacial.totalDeCondicoes
        let pares = ContratoEspacial.totalDePares, k = ContratoEspacial.saidasPorPar
        var valores = [Float](repeating: 0, count: pares * t * k)
        for j in Self.janelas(batidas: t, janela: janela, margem: margem) {
            let m = j.fim - j.inicio
            let slots = try MLMultiArray(shape: [1, NSNumber(value: n), NSNumber(value: m), NSNumber(value: f)], dataType: .float32)
            let condicao = try MLMultiArray(shape: [1, NSNumber(value: m), NSNumber(value: c)], dataType: .float32)
            let mascara = try MLMultiArray(shape: [1, NSNumber(value: m)], dataType: .float32)
            let ps = slots.strides.map(\.intValue), pc = condicao.strides.map(\.intValue), pm = mascara.strides.map(\.intValue)
            slots.withUnsafeMutableBufferPointer(ofType: Float.self) { destino, _ in
                for s in 0..<n {
                    for b in 0..<m {
                        let origem = (s * t + j.inicio + b) * f
                        for q in 0..<f { destino[s * ps[1] + b * ps[2] + q * ps[3]] = entrada.slots[origem + q] }
                    }
                }
            }
            condicao.withUnsafeMutableBufferPointer(ofType: Float.self) { destino, _ in
                for b in 0..<m {
                    for q in 0..<c { destino[b * pc[1] + q * pc[2]] = entrada.condicao[(j.inicio + b) * c + q] }
                }
            }
            mascara.withUnsafeMutableBufferPointer(ofType: Float.self) { destino, _ in
                for b in 0..<m { destino[b * pm[1]] = entrada.mascara[j.inicio + b] }
            }
            let resposta: MLFeatureProvider
            do {
                let pedido = try MLDictionaryFeatureProvider(dictionary: ["entrada_slots": slots, "condicao": condicao, "mascara": mascara])
                resposta = try trava.withLock { try modelo.prediction(from: pedido) }
            } catch {
                throw ErroDoDiretorEspacial.modelo(error.localizedDescription)
            }
            guard let saida = resposta.featureValue(for: "saida")?.multiArrayValue, saida.shape.map(\.intValue) == [1, pares, m, k] else {
                throw ErroDoDiretorEspacial.modelo("a saída não tem a forma [1, \(pares), \(m), \(k)]")
            }
            let po = saida.strides.map(\.intValue)
            for p in 0..<pares {
                for b in j.de..<j.ate {
                    for q in 0..<k {
                        let v = saida[p * po[1] + (b - j.inicio) * po[2] + q * po[3]].floatValue
                        guard v.isFinite else { throw ErroDoDiretorEspacial.modelo("a saída tem um valor não finito na batida \(b)") }
                        valores[(p * t + b) * k + q] = v
                    }
                }
            }
        }
        return SaidaDoDiretorEspacial(batidas: t, valores: valores)
    }
}
