import Foundation
internal import RemixMotor

/// O som pronto de um músico numa seção (ABI 17, `F-INSTRUMENTOS`), para o render somar no bus dele.
public struct ParteDoRender: Sendable {
    /// O índice da seção no plano do render.
    public var secao: Int
    public var tipo: TipoDeInstrumento
    public var audio: AudioNativo
    public var volume: Double

    public init(secao: Int, tipo: TipoDeInstrumento, audio: AudioNativo, volume: Double = 1) {
        self.secao = secao
        self.tipo = tipo
        self.audio = audio
        self.volume = volume
    }
}

extension MotorNativo {
    /// `rm_tocar_instrumento`: o som de uma parte, do começo da seção até a cauda dela. Não usa o `RMMotor`, então várias tocam ao mesmo tempo.
    static func tocar(_ parte: ParteGerada, bpm: Double) async throws -> AudioNativo {
        let pulso = 60 / bpm / Double(Pulso.seminima)
        var pecas: [String] = []
        let notas = parte.notas.map { nota -> RMNotaDoInstrumento in
            var peca = -1
            if let nome = nota.peca?.nome {
                peca = pecas.firstIndex(of: nome) ?? pecas.count
                if peca == pecas.count { pecas.append(nome) }
            }
            return RMNotaDoInstrumento(inicio_s: Double(nota.inicio) * pulso, duracao_s: Double(nota.duracao) * pulso, forca: nota.forca,
                                       altura: Int32(nota.altura), articulacao: nota.articulacao.codigo, peca: Int32(peca))
        }
        func macros(_ valores: [String: Double]) -> JSONValor {
            .objeto(ObjetoJSON(valores.sorted { $0.key < $1.key }.map { ($0.key, .real($0.value)) }))
        }
        var opcoes = ObjetoJSON([
            ("tipo", .texto(parte.tipo.rawValue)), ("timbre", .texto(parte.timbre)), ("fim_s", .real(Double(parte.fimMusical) * pulso)),
            ("cauda_s", .real(parte.tipo.caudaS)), ("semente", .inteiro(Int64(parte.sementeDoToque))), ("macros", macros(parte.macros)),
        ])
        if !pecas.isEmpty { opcoes["pecas"] = .lista(pecas.map { macros(parte.macrosDasPecas[$0] ?? [:]) }) }
        for envelope in parte.envelopes {
            opcoes[envelope.alvo.rawValue] = .lista(envelope.pontos.map { .lista([.real(Double($0.pulso) * pulso), .real($0.valor)]) })
        }
        let json = EscritorJSON.escrever(.objeto(opcoes), indentacao: nil)
        return try await comJobForaDoMotor(progresso: { _ in }) { job in
            var (saida, erro): (OpaquePointer?, OpaquePointer?)
            let status = notas.withUnsafeBufferPointer { rm_tocar_instrumento(job, $0.baseAddress, Int32($0.count), json, &saida, &erro) }
            try verificar(status, erro: erro)
            guard let saida else { throw ErroDoMotor.interno("rm_tocar_instrumento não devolveu áudio.") }
            return AudioNativo(selado: saida)
        }
    }
}

private extension Articulacao {
    var codigo: Int32 {
        switch self {
        case .normal: 0
        case .ligada: 1
        case .deslizada: 2
        case .abafada: 3
        case .fantasma: 4
        }
    }
}

private extension TipoDeInstrumento {
    /// Quanto o som pode passar do fim da seção: o prato e o pad ressoam mais que o baixo.
    var caudaS: Double {
        switch self {
        case .baixo: 0.4
        case .teclas: 1.5
        case .pad: 2.5
        case .bateria: 2
        }
    }
}
