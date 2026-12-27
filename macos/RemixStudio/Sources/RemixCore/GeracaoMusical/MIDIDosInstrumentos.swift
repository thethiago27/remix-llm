import Foundation

public enum ErroDoMIDI: Error, Equatable, LocalizedError {
    case arquivoInvalido
    public var errorDescription: String? { "O MIDI do arranjo veio fora do formato e ficou sem as faixas dos instrumentos." }
}

/// Acrescenta uma faixa por músico ao `arranjo.mid` do motor. Os bytes das faixas que já estavam lá não mudam: só o número de faixas do cabeçalho.
enum MIDIDosInstrumentos {
    static func acrescentar(_ partes: [ParteGerada], a arquivo: Data, compassosPorSecao: [Int], sugestao: Bool = false) throws -> Data {
        var bytes = [UInt8](arquivo)
        guard bytes.count >= 14, Array(bytes[0..<4]) == Array("MThd".utf8), bytes[9] == 1,
              Int(bytes[12]) << 8 | Int(bytes[13]) == Pulso.seminima else { throw ErroDoMIDI.arquivoInvalido }
        var inicios = [0]
        for compassos in compassosPorSecao { inicios.append(inicios.last! + compassos * Pulso.compasso) }
        var faixas = Int(bytes[10]) << 8 | Int(bytes[11])
        for tipo in TipoDeInstrumento.allCases {
            let doTipo = partes.filter { $0.tipo == tipo && !$0.notas.isEmpty && $0.secao < compassosPorSecao.count }
            guard !doTipo.isEmpty else { continue }
            bytes += faixa(tipo, doTipo, inicios, sugestao: sugestao)
            faixas += 1
        }
        bytes[10] = UInt8(faixas >> 8)
        bytes[11] = UInt8(faixas & 0xFF)
        return Data(bytes)
    }

    private static func faixa(_ tipo: TipoDeInstrumento, _ partes: [ParteGerada], _ inicios: [Int], sugestao: Bool) -> [UInt8] {
        let canal: UInt8 = switch tipo {
        case .teclas: 0
        case .baixo: 1
        case .pad: 2
        case .bateria: 9
        }
        // a ordem dentro do mesmo pulso: soltar, trocar de programa, controlar e tocar
        var eventos: [(pulso: Int, ordem: Int, bytes: [UInt8])] = []
        for parte in partes {
            let base = inicios[parte.secao]
            if tipo != .bateria { eventos.append((base, 1, [0xC0 | canal, programa(parte.timbre)])) }
            for envelope in parte.envelopes { eventos += controles(envelope, canal: canal, base: base) }
            for nota in parte.notas {
                let altura = UInt8(max(0, min(127, nota.altura)))
                eventos.append((base + nota.inicio, 3, [0x90 | canal, altura, UInt8(max(1, min(127, (nota.forca * 127).rounded())))]))
                eventos.append((base + nota.fim, 0, [0x80 | canal, altura, 0]))
            }
        }
        let ordenados = eventos.enumerated().sorted { ($0.element.pulso, $0.element.ordem, $0.offset) < ($1.element.pulso, $1.element.ordem, $1.offset) }
        let nome = Array((tipo.rotulo + (sugestao ? " (sugestão)" : "")).utf8)
        var corpo: [UInt8] = [0, 0xFF, 0x03] + variavel(nome.count) + nome
        var anterior = 0
        for (_, evento) in ordenados {
            corpo += variavel(max(0, evento.pulso - anterior)) + evento.bytes
            anterior = max(anterior, evento.pulso)
        }
        corpo += [0, 0xFF, 0x2F, 0]
        let n = UInt32(corpo.count)
        return Array("MTrk".utf8) + [UInt8(n >> 24 & 0xFF), UInt8(n >> 16 & 0xFF), UInt8(n >> 8 & 0xFF), UInt8(n & 0xFF)] + corpo
    }

    /// As curvas viram controles: expressão (11), brilho (74) e pedal (64), em passos de uma semicolcheia.
    private static func controles(_ envelope: EnvelopeDaParte, canal: UInt8, base: Int) -> [(pulso: Int, ordem: Int, bytes: [UInt8])] {
        let numero: UInt8 = switch envelope.alvo {
        case .expressao: 11
        case .brilho: 74
        case .pedal: 64
        }
        func evento(_ pulso: Int, _ valor: Double) -> (pulso: Int, ordem: Int, bytes: [UInt8]) {
            (base + pulso, 2, [0xB0 | canal, numero, UInt8(max(0, min(127, (valor * 127).rounded())))])
        }
        if envelope.alvo == .pedal { return envelope.pontos.map { evento($0.pulso, $0.valor >= 0.5 ? 1 : 0) } }
        var saida: [(pulso: Int, ordem: Int, bytes: [UInt8])] = []
        for (a, b) in zip(envelope.pontos, envelope.pontos.dropFirst()) {
            for pulso in stride(from: a.pulso, to: b.pulso, by: Pulso.passo) {
                saida.append(evento(pulso, a.valor + (b.valor - a.valor) * Double(pulso - a.pulso) / Double(max(1, b.pulso - a.pulso))))
            }
        }
        if let ultimo = envelope.pontos.last { saida.append(evento(ultimo.pulso, ultimo.valor)) }
        return saida
    }

    /// O programa General MIDI mais perto de cada timbre.
    private static func programa(_ timbre: String) -> UInt8 {
        switch timbre {
        case "sintetizador": 38
        case "eletrico": 33
        case "piano_eletrico": 4
        case "clavinete": 7
        case "corda_dedilhada": 24
        default: 89
        }
    }

    private static func variavel(_ n: Int) -> [UInt8] {
        var resto = n >> 7, saida = [UInt8(n & 0x7F)]
        while resto > 0 {
            saida.insert(UInt8(resto & 0x7F) | 0x80, at: 0)
            resto >>= 7
        }
        return saida
    }
}
