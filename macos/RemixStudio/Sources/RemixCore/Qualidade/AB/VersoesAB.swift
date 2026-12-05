import Foundation

// Tarefa 31.2: o pedido de uma sessão A/B entre versões de plano e os trechos do mesmo papel que o preparo recorta. Desde o A/B das flags
// (34.3 a 36.16), cada lado pode levar flags do motor: a mesma versão do plano sem flags contra com a flag.

/// Uma música do pedido: o projeto e as duas versões do plano que se comparam nela.
public struct MusicaDeVersoesAB: Sendable, Equatable {
    public var projeto: Projeto.ID
    /// O nome da música na sessão ("Guess").
    public var rotulo: String
    public var linhaDeBase: Int
    public var candidata: Int

    public init(projeto: Projeto.ID, rotulo: String, linhaDeBase: Int, candidata: Int) {
        self.projeto = projeto
        self.rotulo = rotulo
        self.linhaDeBase = linhaDeBase
        self.candidata = candidata
    }
}

/// O `OpcoesDoJob.pedidoAB` do job `prepararAB`: as versões de plano de cada música e as flags de cada lado (sem flags por padrão).
public struct PedidoDeVersoesAB: Sendable, Equatable {
    public var tipo: TipoDeSessaoAB
    public var semente: UInt64
    public var musicas: [MusicaDeVersoesAB]
    /// Os rótulos dos dois lados, iguais em todas as músicas: a sessão compara uma origem contra outra (`PreparoAB.validar`).
    public var rotuloDaLinhaDeBase: String
    public var rotuloDaCandidata: String
    public var repeticoes: Int
    public var controles: Int
    /// O trecho: os últimos compassos do build e os primeiros do drop (ou do break, sem drop).
    public var compassosDoBuild: Int
    public var compassosDoDrop: Int
    /// As flags do motor de cada lado, iguais em todas as músicas. Com flags, o lado é renderizado de novo a cada preparo; sem flags, o render
    /// completo sem flags que o projeto já tem é reaproveitado (Propriedade 27).
    public var flagsDaLinhaDeBase: Set<FlagDoMotor.ID>
    public var flagsDaCandidata: Set<FlagDoMotor.ID>

    public init(tipo: TipoDeSessaoAB, semente: UInt64, musicas: [MusicaDeVersoesAB], rotuloDaLinhaDeBase: String, rotuloDaCandidata: String,
                repeticoes: Int = 3, controles: Int = 2, compassosDoBuild: Int = 2, compassosDoDrop: Int = 8,
                flagsDaLinhaDeBase: Set<FlagDoMotor.ID> = [], flagsDaCandidata: Set<FlagDoMotor.ID> = []) {
        self.tipo = tipo
        self.semente = semente
        self.musicas = musicas
        self.rotuloDaLinhaDeBase = rotuloDaLinhaDeBase
        self.rotuloDaCandidata = rotuloDaCandidata
        self.repeticoes = repeticoes
        self.controles = controles
        self.compassosDoBuild = compassosDoBuild
        self.compassosDoDrop = compassosDoDrop
        self.flagsDaLinhaDeBase = flagsDaLinhaDeBase
        self.flagsDaCandidata = flagsDaCandidata
    }
}

/// Com planos diferentes, os trechos são do mesmo papel (o último build e o começo do drop, ou o break) e têm a mesma duração (Componente 13, Preparo).
public enum TrechosDeVersoesAB {
    private enum Papel: CaseIterable {
        case drop, quebra

        func vale(_ nome: String) -> Bool {
            let n = nome.lowercased()
            switch self {
            case .drop: return n.contains("drop")
            case .quebra: return n.contains("break") || n.contains("breque")
            }
        }
    }

    private struct Ponto {
        let inicioS: Double
        let buildS: Double
        let secaoS: Double
    }

    /// O papel que os dois planos têm: o drop, senão o break. A primeira seção não conta (não há build antes dela).
    private static func ponto(_ plano: Plano, _ papel: Papel, compassosDoBuild: Int, compassosDoDrop: Int) -> Ponto? {
        let compassoS = 240 / plano.bpm
        var inicio = 0
        for (i, secao) in plano.secoes.enumerated() {
            defer { inicio += secao.compassos }
            guard i > 0, papel.vale(secao.nome) else { continue }
            let build = min(compassosDoBuild, plano.secoes[i - 1].compassos)
            return Ponto(inicioS: Double(inicio) * compassoS, buildS: Double(build) * compassoS,
                         secaoS: Double(min(compassosDoDrop, secao.compassos)) * compassoS)
        }
        return nil
    }

    public static func calcular(linhaDeBase: Plano, candidata: Plano, compassosDoBuild: Int, compassosDoDrop: Int) throws -> (linhaDeBase: TrechoAB, candidata: TrechoAB) {
        for papel in Papel.allCases {
            guard let a = ponto(linhaDeBase, papel, compassosDoBuild: compassosDoBuild, compassosDoDrop: compassosDoDrop),
                  let b = ponto(candidata, papel, compassosDoBuild: compassosDoBuild, compassosDoDrop: compassosDoDrop) else { continue }
            let build = min(a.buildS, b.buildS), secao = min(a.secaoS, b.secaoS)
            return (TrechoAB(inicioS: a.inicioS - build, fimS: a.inicioS + secao), TrechoAB(inicioS: b.inicioS - build, fimS: b.inicioS + secao))
        }
        throw ErroDePreparoAB.pedidoInvalido("Os dois planos precisam ter uma seção drop (depois da primeira) ou, sem ela, uma seção break, para o trecho da sessão.")
    }
}
