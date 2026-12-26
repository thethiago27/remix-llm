import Foundation

/// O mudo e o solo do mixer do editor, por bus do render. Só valem na escuta: nada disto vai para o plano.
public struct MixagemDaEscuta: Sendable, Equatable {
    public private(set) var mudos: Set<String> = []
    public private(set) var solos: Set<String> = []

    public init() {}

    public var neutra: Bool { mudos.isEmpty && solos.isEmpty }

    /// Com algum solo, só os buses em solo tocam; o mudo vale por cima dele.
    public func toca(_ bus: String) -> Bool { !mudos.contains(bus) && (solos.isEmpty || solos.contains(bus)) }

    public mutating func alternarMudo(_ bus: String) { mudos.formSymmetricDifference([bus]) }
    public mutating func alternarSolo(_ bus: String) { solos.formSymmetricDifference([bus]) }
}

extension CanalDoMixer {
    /// O bus do render em que o canal toca.
    public var bus: String { self == .voz ? "vocal" : rawValue }

    /// O volume do canal muda na hora na escuta. A bateria original divide o bus com os loops de bateria: só muda na próxima prévia.
    public var mudaNaHora: Bool { self != .bateria }
}

/// As contas da escuta do editor: quanto cada bus gravado sobe ou desce para soar como o plano editado, sem renderizar de novo.
public enum GanhosDaEscuta {
    /// Para cada trecho que toca (as seções `secoes` do plano `tocado`, na ordem), o ganho dos buses que mudaram de volume em `editado`. Uma
    /// seção que saiu do lugar ou mudou de nome não tem com quem comparar e fica como foi gravada.
    public static func porTrecho(tocado: DocumentoDoPlano, secoes: [Int], editado: DocumentoDoPlano) -> [[String: Double]] {
        secoes.map { indice in
            guard let antes = tocado.secoes.first(where: { $0.indice == indice }),
                  let depois = editado.secoes.first(where: { $0.indice == indice }), antes.nome == depois.nome else { return [:] }
            var ganhos: [String: Double] = [:]
            for canal in CanalDoMixer.allCases where canal.mudaNaHora {
                let (gravado, pedido) = (canal.volume(em: antes.objeto), canal.volume(em: depois.objeto))
                if gravado > 0, abs(pedido - gravado) > 0.001 { ganhos[canal.bus] = pedido / gravado }
            }
            return ganhos
        }
    }

    /// O ganho que põe a soma dos buses, que não passa pela masterização, no nível do master: trocar um pelo outro não pode dar um salto.
    /// O teto é alto porque, na prévia de uma seção calma, a masterização sobe o som mais de 20 dB; o limitador da escuta segura os picos.
    public static func nivelamento(rmsDoMaster master: Double, rmsDosBuses buses: Double) -> Double {
        guard master.isFinite, buses.isFinite, master > 1e-6, buses > 1e-6 else { return 1 }
        return min(32, max(0.125, master / buses))
    }
}

/// Onde o áudio que toca está no arranjo: uma prévia começa em 0 s e só tem algumas seções, e a cabeça de leitura anda pela timeline inteira.
public struct MapaDaEscuta: Sendable, Equatable {
    public let secoes: [Int]
    private let inicios: [Int]
    private let relogio: RelogioDoArranjo

    /// `secoes` são as do plano (o `indice`), na ordem em que tocam, uma por marco.
    public init(secoes: [Int], marcos: [MarcoDoRemix], bpm: Double) {
        self.secoes = secoes
        var total = 0
        inicios = marcos.map { marco in
            defer { total += marco.compassos }
            return total
        }
        relogio = RelogioDoArranjo(bpmDoRender: bpm, marcos: marcos, compassosDoRender: total)
    }

    /// Um render da música inteira. Sem marcos que casem com o plano dele (um render importado), valem os compassos do plano.
    public init(render plano: DocumentoDoPlano, marcos: [MarcoDoRemix], bpm: Double) {
        let doPlano = plano.secoes.map {
            MarcoDoRemix(nome: $0.nome, inicioS: Double($0.inicio) * 240 / bpm, compassos: $0.compassos, fonte: "", vocal: "")
        }
        self.init(secoes: plano.secoes.map(\.indice), marcos: marcos.map(\.compassos) == doPlano.map(\.compassos) ? marcos : doPlano, bpm: bpm)
    }

    /// O trecho que toca em `segundos` (a posição em `secoes`).
    public func trecho(em segundos: Double) -> Int? {
        let compasso = relogio.compasso(emSegundos: max(0, segundos)) + 1e-6
        return inicios.lastIndex { Double($0) <= compasso }.flatMap { secoes.indices.contains($0) ? $0 : nil }
    }

    /// O compasso do arranjo em `segundos`, com fração; `nil` quando a seção não existe mais no plano da tela.
    public func compasso(em segundos: Double, no arranjo: [DocumentoDoPlano.Secao]) -> Double? {
        guard let trecho = trecho(em: segundos), let secao = arranjo.first(where: { $0.indice == secoes[trecho] }) else { return nil }
        let dentro = relogio.compasso(emSegundos: max(0, segundos)) - Double(inicios[trecho])
        return Double(secao.inicio) + min(max(0, dentro), Double(secao.compassos))
    }

    /// O instante do áudio em que toca um compasso do arranjo; `nil` fora das seções dele.
    public func segundos(doCompasso compasso: Double, no arranjo: [DocumentoDoPlano.Secao]) -> Double? {
        for (trecho, indice) in secoes.enumerated() {
            guard let secao = arranjo.first(where: { $0.indice == indice }) else { continue }
            let dentro = compasso - Double(secao.inicio)
            if dentro >= 0, dentro < Double(secao.compassos) { return relogio.segundos(doCompasso: Double(inicios[trecho]) + dentro) }
        }
        return nil
    }

    /// Quanto falta, em segundos, para o próximo compasso que começa depois de `folga`: o loop da biblioteca entra nele.
    public func esperaDoProximoCompasso(em segundos: Double, folga: Double) -> Double {
        let proximo = (relogio.compasso(emSegundos: segundos + folga) - 1e-6).rounded(.up)
        return max(folga, relogio.segundos(doCompasso: proximo) - segundos)
    }

    /// O começo de cada seção, em segundos, para os atalhos de seção anterior e seguinte.
    public var iniciosEmSegundos: [Double] { inicios.map { relogio.segundos(doCompasso: Double($0)) } }
}
