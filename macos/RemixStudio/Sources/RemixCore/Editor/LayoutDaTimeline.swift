/// A timeline do arranjo em pontos (Requisitos 2.2, 2.3, 2.4, 2.6 e 2.8): um bloco por seção, a régua com uma marca por compasso e o zoom.
public struct LayoutDaTimeline: Sendable, Equatable {
    public struct Bloco: Sendable, Equatable {
        public let indice: Int
        public let x, largura: Double
        /// A seção tem `filtro_abrindo` ou `filtro_fechando`, varreduras que os stems do Remix e da Prévia não têm (Requisito 2.8); a escuta ao vivo tem.
        public let temFiltro: Bool
    }

    /// Uma marca da régua no começo de um compasso (a partir de 0); só as do passo dos rótulos têm o número, que começa em 1.
    public struct Marca: Sendable, Equatable {
        public let compasso: Int
        public let x: Double
        public let rotulo: String?
    }

    /// Pontos por compasso (Requisito 2.6).
    public static let zoom: ClosedRange<Double> = 4...80
    /// O espaço mínimo entre dois rótulos da régua, em pontos (Requisito 2.2).
    static let espacoEntreRotulos = 30.0
    static let passosDosRotulos = [1, 2, 4, 8, 16]

    public let pontosPorCompasso, largura: Double
    public let blocos: [Bloco]
    public let marcas: [Marca]
    private let compassos: Int

    public init(secoes: [DocumentoDoPlano.Secao], pontosPorCompasso: Double) {
        let zoom = Self.limitado(pontosPorCompasso)
        let compassos = secoes.map { $0.inicio + $0.compassos }.max() ?? 0
        let passo = Self.passoDosRotulos(pontosPorCompasso: zoom)
        self.pontosPorCompasso = zoom
        self.compassos = compassos
        largura = Double(compassos) * zoom
        blocos = secoes.map { secao in
            Bloco(indice: secao.indice, x: Double(secao.inicio) * zoom, largura: Double(secao.compassos) * zoom, temFiltro: Self.temFiltro(secao.objeto))
        }
        marcas = (0..<compassos).map { compasso in
            Marca(compasso: compasso, x: Double(compasso) * zoom, rotulo: compasso % passo == 0 ? String(compasso + 1) : nil)
        }
    }

    /// O zoom que põe o arranjo inteiro na largura visível, dentro de `zoom`; sem compassos, o máximo.
    public static func ajustar(larguraVisivel: Double, compassos: Int) -> Double {
        guard compassos > 0 else { return zoom.upperBound }
        return limitado(larguraVisivel / Double(compassos))
    }

    /// O menor passo de 1, 2, 4, 8 ou 16 compassos com 30 pontos ou mais entre rótulos. Abaixo de 1,875 ponto por compasso nenhum chega lá, e
    /// vale o maior, 16; dentro de `zoom`, isso não acontece.
    public static func passoDosRotulos(pontosPorCompasso: Double) -> Int {
        passosDosRotulos.first { Double($0) * pontosPorCompasso >= espacoEntreRotulos } ?? passosDosRotulos[passosDosRotulos.count - 1]
    }

    /// O compasso, com fração, no ponto `x`; fora do arranjo, o começo ou o fim dele.
    public func compasso(emX x: Double) -> Double {
        Double.minimum(Double.maximum(x / pontosPorCompasso, 0), Double(compassos))
    }

    /// O ponto do compasso, com fração; fora do arranjo, o começo ou o fim dele.
    public func x(doCompasso compasso: Double) -> Double {
        Double.minimum(Double.maximum(compasso, 0), Double(compassos)) * pontosPorCompasso
    }

    /// `Double.maximum` e `Double.minimum` devolvem o outro número quando um é NaN, então um zoom NaN vira o mínimo.
    private static func limitado(_ pontos: Double) -> Double {
        Double.minimum(Double.maximum(pontos, zoom.lowerBound), zoom.upperBound)
    }

    private static func temFiltro(_ secao: ObjetoJSON) -> Bool {
        guard case .lista(let efeitos)? = secao["fx"] else { return false }
        return efeitos.contains(.texto("filtro_abrindo")) || efeitos.contains(.texto("filtro_fechando"))
    }
}
