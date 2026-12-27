import Foundation
internal import RemixMotor

/// Um pedaço de um áudio pronto, posto num ponto da linha do tempo. Tudo em amostras, a 44.100 Hz.
public struct TrechoDaEscuta: Sendable {
    public var audio: AudioNativo
    public var inicioNaFonte = 0
    public var posicao: Int
    public var duracao: Int
    public var ganho: Float = 1
    public var fadeEntrada = 0
    public var fadeSaida = 0

    var fim: Int { posicao + duracao }
}

/// A escuta ao vivo do editor sobre o mixer do motor (ABI 16, `escuta/escuta`): toca uma lista de trechos e passa para outra sem parar, com uma fusão
/// de 20 ms. `renderizar` é o único método da thread de áudio.
public final class EscutaAoVivoNativa: @unchecked Sendable {
    // `@unchecked`: o que muda aqui só muda na thread principal; o ponteiro é seguro entre as threads, no C++
    private let ponteiro: OpaquePointer
    @MainActor private var serie: Int64 = 0
    /// O motor guarda só ponteiros: os áudios de cada partitura vivem aqui até a thread de áudio largar a dela.
    @MainActor private var emUso: [Int64: [AudioNativo]] = [:]

    public init() throws {
        var erro: OpaquePointer?
        guard let p = rm_escuta_criar(&erro) else { throw ErroDoMotor.interno(consumirTexto(erro)) }
        ponteiro = p
    }

    deinit { rm_escuta_destruir(ponteiro) }

    /// Troca o que toca. O ponto da partitura anterior vai para `ponto * escala + deslocamento` nesta; `ciclo` repete o trecho.
    @MainActor
    public func publicar(_ trechos: [TrechoDaEscuta], fim: Int, ciclo: Range<Int>? = nil, escala: Double = 1, deslocamento: Int = 0) throws {
        serie += 1
        emUso[serie] = trechos.map(\.audio)
        var erro: OpaquePointer?
        let status = Self.comPartitura(trechos, serie: serie, fim: fim, ciclo: ciclo, escala: escala, deslocamento: deslocamento) {
            rm_escuta_publicar(ponteiro, $0, &erro)
        }
        if status != RM_OK { emUso[serie] = nil }
        try verificar(status, erro: erro)
        recolher()
    }

    /// Solta os áudios das partituras que já não tocam.
    @MainActor
    public func recolher() {
        rm_escuta_recolher(ponteiro)
        emUso = emUso.filter { rm_escuta_em_uso(ponteiro, $0.key) != 0 }
    }

    @MainActor var partiturasEmUso: Int { emUso.count }
    public func tocar(_ sim: Bool) { rm_escuta_tocar(ponteiro, sim ? 1 : 0) }
    public func buscar(_ posicao: Int) { rm_escuta_buscar(ponteiro, Int64(posicao)) }
    public var posicao: Int { Int(rm_escuta_posicao(ponteiro)) }
    public var tocando: Bool { rm_escuta_tocando(ponteiro) != 0 }

    public func renderizar(esquerda: UnsafeMutablePointer<Float>, direita: UnsafeMutablePointer<Float>, quadros: Int) {
        rm_escuta_renderizar(ponteiro, esquerda, direita, Int32(quadros))
    }

    /// A soma dos trechos num áudio só, fora da thread de áudio: para medir o nível.
    static func misturar(_ trechos: [TrechoDaEscuta], de posicao: Int = 0, quadros: Int) throws -> AudioNativo {
        var (saida, erro): (OpaquePointer?, OpaquePointer?)
        let status = comPartitura(trechos, serie: 0, fim: 0, ciclo: nil, escala: 1, deslocamento: 0) {
            rm_escuta_misturar($0, Int64(posicao), Int64(quadros), &saida, &erro)
        }
        try verificar(status, erro: erro)
        guard let saida else { throw ErroDoMotor.interno("rm_escuta_misturar não devolveu áudio.") }
        return AudioNativo(selado: saida)
    }

    private static func comPartitura<R>(_ trechos: [TrechoDaEscuta], serie: Int64, fim: Int, ciclo: Range<Int>?, escala: Double, deslocamento: Int,
                                        _ corpo: (UnsafePointer<RMPartitura>) -> R) -> R {
        let doMotor = trechos.map {
            RMTrechoDaEscuta(audio: $0.audio.handle, inicio_na_fonte: Int64($0.inicioNaFonte), posicao: Int64($0.posicao), duracao: Int64($0.duracao),
                             ganho: $0.ganho, fade_entrada: Int32($0.fadeEntrada), fade_saida: Int32($0.fadeSaida))
        }
        return withExtendedLifetime(trechos) {
            doMotor.withUnsafeBufferPointer { buffer in
                var partitura = RMPartitura(trechos: buffer.baseAddress, num_trechos: Int32(buffer.count), serie: serie, fim: Int64(fim),
                                            ciclo_inicio: Int64(ciclo?.lowerBound ?? 0), ciclo_fim: Int64(ciclo?.upperBound ?? 0), escala: escala,
                                            deslocamento: Int64(deslocamento))
                return corpo(&partitura)
            }
        }
    }
}

/// O que muda o som de um loop na escuta além do próprio loop: vem do plano e das flags do render.
struct PreparoDosSons: Sendable, Hashable {
    var bpm: Double
    var funk: Bool
    var flags: Set<FlagDoMotor.ID>
    /// O campo `reverb` do plano, que a `F-REVERB-ESTUDIO` lê.
    var reverb: JSONValor?
    /// O som é a seção inteira de um músico, e não um loop.
    var parte = false

    var opcoesJSON: String {
        var o = ObjetoJSON([("bpm", .real(bpm)), ("funk", .booleano(funk)), ("na_grade", .booleano(flags.contains("F-ESTICAR-NA-GRADE"))),
                            ("comp_estudio", .booleano(flags.contains("F-COMP-ESTUDIO"))), ("fx_sem_sub", .booleano(flags.contains("F-FX-SEM-SUB"))),
                            ("reverb_estudio", .booleano(flags.contains("F-REVERB-ESTUDIO")))])
        if let reverb { o["reverb"] = reverb }
        if parte { o["parte"] = true }
        return EscritorJSON.escrever(.objeto(o), indentacao: nil)
    }
}

extension MotorNativo {
    /// Uma volta do loop, ou a batida inteira, como o render a põe no bus. Não usa a fila do motor: um render de fundo não a atrasa. `nil` quando o
    /// loop esticaria demais.
    static func prepararSom(_ som: LoopDoCatalogoDoRender, _ preparo: PreparoDosSons) async throws -> AudioNativo? {
        let opcoes = preparo.opcoesJSON
        return try await naFilaDeArquivos { _ in
            var (saida, erro): (OpaquePointer?, OpaquePointer?)
            let status = som.id.withCString { id in
                som.papel.rawValue.withCString { papel in
                    var entrada = RMLoopDoCatalogo(id_utf8: id, audio: som.audio.handle, compassos: Int32(som.compassos), semitons: som.semitons,
                                                   ganho: som.ganho, papel_utf8: papel)
                    return withExtendedLifetime(som) { rm_escuta_preparar_som(&entrada, opcoes, &saida, &erro) }
                }
            }
            try verificar(status, erro: erro)
            return saida.map { AudioNativo(selado: $0) }
        }
    }
}
