import CryptoKit
import Foundation

/// Cada camada que sorteia sozinha. As cinco primeiras são os grafos da bateria, na ordem em que o documento os percorre.
public enum CamadaDaGeracao: String, Sendable, Hashable, CaseIterable {
    case base, sistema, acentos, viradas, percussao, baixo, teclas, pad, toque

    public var rotulo: String {
        switch self {
        case .base: "Bumbo"
        case .sistema: "Groove"
        case .acentos: "Acentos"
        case .viradas: "Viradas"
        case .percussao: "Percussão"
        case .baixo: "Baixo"
        case .teclas: "Teclas"
        case .pad: "Pad e cordas"
        case .toque: "Toque"
        }
    }
}

/// O que muda quando se pede para gerar de novo; o resto fica congelado.
public enum OQueRegenerar: Sendable, Hashable {
    case tudo
    /// O groove sem mexer no bumbo, nas viradas nem na percussão.
    case groove
    case camada(CamadaDaGeracao)

    var camadas: [CamadaDaGeracao] {
        switch self {
        case .tudo: CamadaDaGeracao.allCases
        case .groove: [.sistema, .acentos]
        case .camada(let camada): [camada]
        }
    }
}

/// A escolha de cada camada: um número pequeno, que começa em 0 e sobe a cada "gerar de novo". Vai no plano (`memento`), na raiz e, por cima
/// dela, em cada instrumento. A mesma escolha no mesmo contexto dá as mesmas notas, e mudar uma camada não toca nas outras.
public struct MementoDeSementes: Sendable, Hashable {
    /// O maior número aceito no plano.
    public static let maximo = 999_999
    public private(set) var escolhas: [CamadaDaGeracao: Int]

    public init(_ escolhas: [CamadaDaGeracao: Int] = [:]) { self.escolhas = escolhas.filter { $0.value != 0 } }

    public subscript(camada: CamadaDaGeracao) -> Int { escolhas[camada] ?? 0 }

    /// Este, com as escolhas de `outro` no lugar das daqui.
    public func sobrescrito(por outro: MementoDeSementes) -> MementoDeSementes {
        MementoDeSementes(escolhas.merging(outro.escolhas) { _, novo in novo })
    }

    public func regenerando(_ alvo: OQueRegenerar) -> MementoDeSementes { sobrescrito(por: regenerando(alvo.camadas)) }

    /// Só a próxima escolha de cada camada pedida. Volta a 1, e não a 0, que no plano é o mesmo que não ter escolha.
    func regenerando(_ camadas: [CamadaDaGeracao]) -> MementoDeSementes {
        MementoDeSementes(Dictionary(camadas.map { ($0, self[$0] % Self.maximo + 1) }) { a, _ in a })
    }

    func sem(_ camadas: [CamadaDaGeracao]) -> MementoDeSementes { MementoDeSementes(escolhas.filter { !camadas.contains($0.key) }) }

    /// O sorteio de uma camada. `contexto` diz onde ela toca (o estilo, a fonte, o papel e o tamanho da seção), sem o número da seção: dois drops
    /// iguais tocam o mesmo groove.
    func sorteio(_ camada: CamadaDaGeracao, contexto: String) -> Pcg64 { Pcg64(semente: semente(camada, contexto: contexto)) }

    /// A semente, em 53 bits, para caber num número do JSON sem perda.
    func semente(_ camada: CamadaDaGeracao, contexto: String) -> UInt64 {
        let resumo = SHA256.hash(data: Data("\(camada.rawValue)|\(self[camada])|\(contexto)".utf8))
        return resumo.prefix(8).reduce(UInt64(0)) { $0 << 8 | UInt64($1) } >> 11
    }
}

extension MementoDeSementes {
    /// Lê `{"viradas": 2, ...}`; chaves e valores que o validador recusaria ficam de fora.
    init(json: JSONValor?) {
        guard case .objeto(let o)? = json else { self.init(); return }
        self.init(Dictionary(o.pares.compactMap { chave, valor in
            guard let camada = CamadaDaGeracao(rawValue: chave), case .inteiro(let n) = valor, (0...Int64(Self.maximo)).contains(n) else { return nil }
            return (camada, Int(n))
        }) { _, novo in novo })
    }

    /// As escolhas diferentes de 0, na ordem das camadas; `nil` quando não há nenhuma.
    func paraDict() -> JSONValor? {
        let pares = CamadaDaGeracao.allCases.filter { self[$0] != 0 }.map { ($0.rawValue, JSONValor.inteiro(Int64(self[$0]))) }
        return pares.isEmpty ? nil : .objeto(ObjetoJSON(pares))
    }
}
