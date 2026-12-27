import Foundation

/// O que o grafo precisa saber de um padrão, de bateria ou melódico.
protocol PadraoDoGrafo: Sendable {
    var nome: String { get }
    /// A complexidade e a intensidade no espaço do estilo, de 0 a 1.
    var x: Double { get }
    var y: Double { get }
    var marcas: [String] { get }
    /// Quantos compassos o padrão dura (1 ou 2).
    var compassos: Int { get }
    /// A força em cada um dos 16 passos, somada entre os compassos.
    var acentos: [Double] { get }
}

/// A escrita dos padrões nos estilos: um caractere por semicolcheia. `X` é acento, `x` toque normal, `o` toque fraco, `-` segura a nota anterior e
/// `.` é silêncio. Espaços e barras só separam os tempos para quem lê.
enum EscritaDePasso {
    static func ler(_ texto: String) -> [(passo: Int, forca: Double, passos: Int)]? {
        let limpo = texto.filter { $0 != " " && $0 != "|" }
        guard !limpo.isEmpty, limpo.count % ClaveRitmica.passos == 0, limpo.count <= 2 * ClaveRitmica.passos else { return nil }
        var toques: [(passo: Int, forca: Double, passos: Int)] = []
        var segurando = false
        for (i, c) in limpo.enumerated() {
            switch c {
            case "X", "x", "o":
                toques.append((i, c == "X" ? 1.0 : c == "x" ? 0.78 : 0.45, 1))
                segurando = true
            case "-":
                guard segurando else { return nil }
                toques[toques.count - 1].passos += 1
            case ".": segurando = false
            default: return nil
            }
        }
        return toques
    }

    static func compassos(_ texto: String) -> Int { texto.count { $0 != " " && $0 != "|" } / ClaveRitmica.passos }
}

/// Um toque de bateria dentro da seção.
struct ToqueDePeca: Sendable, Hashable {
    var inicio: Int
    var peca: UIDDePeca
    var forca: Double
    var camada: CamadaDaGeracao
}

struct PadraoDePecas: PadraoDoGrafo, Decodable {
    let nome: String
    let x: Double
    let y: Double
    let marcas: [String]
    let compassos: Int
    let acentos: [Double]
    let toques: [(passo: Int, peca: UIDDePeca, forca: Double)]
    /// Nas viradas: o passo em que ela começa e as peças do groove que continuam tocando por baixo.
    let comeca: Int
    let mantem: [UIDDePeca]

    private enum Chave: String, CodingKey { case nome, x, y, marcas, toques, comeca, mantem }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: Chave.self)
        let nomeLido = try c.decode(String.self, forKey: .nome)
        nome = nomeLido
        x = try c.decode(Double.self, forKey: .x)
        y = try c.decode(Double.self, forKey: .y)
        marcas = try c.decodeIfPresent([String].self, forKey: .marcas) ?? []
        comeca = try c.decodeIfPresent(Int.self, forKey: .comeca) ?? 0
        func peca(_ texto: String) throws -> UIDDePeca {
            guard let lida = UIDDePeca(nome: texto) else { throw ErroDeEstiloMusical.pecaDesconhecida(texto, padrao: nomeLido) }
            return lida
        }
        mantem = try (c.decodeIfPresent([String].self, forKey: .mantem) ?? []).map(peca)
        let escritos = try c.decode([String: String].self, forKey: .toques)
        var toques: [(passo: Int, peca: UIDDePeca, forca: Double)] = []
        var acentos = [Double](repeating: 0, count: ClaveRitmica.passos)
        var compassos = 1
        for (chave, texto) in escritos.sorted(by: { $0.key < $1.key }) {
            guard let lidos = EscritaDePasso.ler(texto) else { throw ErroDeEstiloMusical.escritaInvalida(texto, padrao: nomeLido) }
            compassos = max(compassos, EscritaDePasso.compassos(texto))
            let daPeca = try peca(chave)
            for toque in lidos {
                toques.append((toque.passo, daPeca, toque.forca))
                acentos[toque.passo % ClaveRitmica.passos] += toque.forca
            }
        }
        self.toques = toques.sorted { ($0.passo, $0.peca.bits) < ($1.passo, $1.peca.bits) }
        self.acentos = acentos
        self.compassos = compassos
    }
}

/// Um padrão de baixo, teclas ou pad: o ritmo numa linha e uma nota abstrata por toque (a lista recomeça quando acaba).
struct PadraoMelodico: PadraoDoGrafo, Decodable {
    let nome: String
    let x: Double
    let y: Double
    let marcas: [String]
    let compassos: Int
    let acentos: [Double]
    let toques: [(passo: Int, passos: Int, forca: Double, nota: NotaAbstrata)]

    private enum Chave: String, CodingKey { case nome, x, y, marcas, ritmo, notas }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: Chave.self)
        let nomeLido = try c.decode(String.self, forKey: .nome)
        nome = nomeLido
        x = try c.decode(Double.self, forKey: .x)
        y = try c.decode(Double.self, forKey: .y)
        marcas = try c.decodeIfPresent([String].self, forKey: .marcas) ?? []
        let ritmo = try c.decode(String.self, forKey: .ritmo)
        guard let lidos = EscritaDePasso.ler(ritmo) else { throw ErroDeEstiloMusical.escritaInvalida(ritmo, padrao: nomeLido) }
        let notas = try c.decode(String.self, forKey: .notas).split(separator: " ").map { texto in
            guard let nota = NotaAbstrata(texto: String(texto)) else { throw ErroDeEstiloMusical.notaInvalida(String(texto), padrao: nomeLido) }
            return nota
        }
        guard !notas.isEmpty else { throw ErroDeEstiloMusical.notaInvalida("", padrao: nomeLido) }
        var acentos = [Double](repeating: 0, count: ClaveRitmica.passos)
        for toque in lidos { acentos[toque.passo % ClaveRitmica.passos] += toque.forca }
        toques = lidos.enumerated().map { i, t in (t.passo, t.passos, t.forca, notas[i % notas.count]) }
        self.acentos = acentos
        compassos = EscritaDePasso.compassos(ritmo)
    }
}
