import Foundation

public enum ErroDeEstiloMusical: Error, Equatable, LocalizedError {
    case ausente(String)
    case invalido(String, String)
    case escritaInvalida(String, padrao: String)
    case pecaDesconhecida(String, padrao: String)
    case notaInvalida(String, padrao: String)

    public var errorDescription: String? {
        switch self {
        case .ausente(let id): "O estilo '\(id)' não existe."
        case .invalido(let id, let motivo): "O estilo '\(id)' está mal formado: \(motivo)"
        case .escritaInvalida(let texto, let padrao): "Padrão '\(padrao)': '\(texto)' precisa ter 16 ou 32 passos de X, x, o, - e ponto."
        case .pecaDesconhecida(let peca, let padrao): "Padrão '\(padrao)': a peça '\(peca)' não existe."
        case .notaInvalida(let nota, let padrao): "Padrão '\(padrao)': a nota '\(nota)' não é válida."
        }
    }
}

/// Um estilo inteiro em dados (`Recursos/Estilos/<id>.json`): os padrões de cada camada e o grafo de regras de cada instrumentista.
struct EstiloMusical: Sendable, Decodable {
    /// O pedaço do espaço de padrões que os 0 a 100 da tela percorrem, para 50 ser o meio do estilo em todos eles.
    struct Faixa: Sendable, Decodable {
        let x: [Double]
        let y: [Double]

        func interno(complexidade: Double, intensidade: Double) -> (x: Double, y: Double) {
            func mapa(_ limites: [Double], _ valor: Double) -> Double {
                let a = limites.first ?? 0, b = limites.last ?? 1
                return a + (b - a) * max(0, min(100, valor)) / 100
            }
            return (mapa(x, complexidade), mapa(y, intensidade))
        }
    }

    struct Bateria: Sendable, Decodable {
        let kit: String
        let regras: [NoDoEstilo]
        let base: GrafoDePadroes<PadraoDePecas>
        let sistema: GrafoDePadroes<PadraoDePecas>
        let acentos: GrafoDePadroes<PadraoDePecas>
        let viradas: GrafoDePadroes<PadraoDePecas>
        let percussao: GrafoDePadroes<PadraoDePecas>

        func grafo(_ camada: CamadaDaGeracao) -> GrafoDePadroes<PadraoDePecas>? {
            switch camada {
            case .base: base
            case .sistema: sistema
            case .acentos: acentos
            case .viradas: viradas
            case .percussao: percussao
            default: nil
            }
        }
    }

    struct Melodico: Sendable, Decodable {
        let timbre: String
        /// Os controles de cada timbre neste estilo, de 0 a 1; o que falta vale o padrão do motor.
        let macros: [String: [String: Double]]?
        /// A nota mais grave e a mais aguda que a parte usa, em MIDI.
        let tessitura: [Int]
        /// Em volta de qual nota a parte se move.
        let centro: Int
        let regras: [NoDoEstilo]
        let padroes: GrafoDePadroes<PadraoMelodico>
    }

    let id: String
    let nome: String
    let faixa: Faixa
    let bateria: Bateria
    let baixo: Melodico
    let teclas: Melodico
    let pad: Melodico
}

extension GrafoDePadroes: Decodable where Padrao: Decodable {
    init(from decoder: any Decoder) throws { self.init(try [Padrao](from: decoder)) }
}

/// Um nó do grafo de um estilo. O grafo é uma lista na ordem em que roda: os filtros mexem nas chances antes da caminhada, e os outros
/// transformam o que ela escolheu.
enum NoDoEstilo: Sendable, Equatable {
    /// Multiplica a chance dos padrões com alguma das `marcas` nas seções dos `papeis` (vazio = em todas).
    case filtro(marcas: [String], papeis: [String], peso: Double)
    /// `antecipacao` é a chance de a nota da troca de acorde chegar uma colcheia antes; `cabeca` reforça o primeiro tempo de cada frase.
    case acentos(antecipacao: Double, cabeca: Double)
    /// As aberturas possíveis de um acorde, em graus, e quantas notas soam no máximo.
    case vozes(aberturas: [[Int]], maximo: Int)
    /// A chance de um padrão com a marca `figura` tomar o último compasso de cada frase.
    case figuras(chance: Double)
    /// O peso de cada tipo de passagem na troca de acorde.
    case transicaoDeBaixo(chance: Double, pesos: [String: Double])
    /// Junta as notas que o acorde novo tem em comum com o anterior.
    case transicaoPolifonica(chance: Double)
    /// De quantos em quantos compassos cabe uma virada, e as peças que a cabeça seguinte recebe.
    case viradas(aCada: Int, chegada: [String])
    /// A curva de `alvo` (`expressao`, `brilho` ou `pedal`) ao longo da seção, do primeiro ao último valor.
    case envelope(alvo: String, papeis: [String], valores: [Double])
}

extension NoDoEstilo: Decodable {
    private enum Chave: String, CodingKey { case no, marcas, papeis, peso, antecipacao, cabeca, aberturas, maximo, chance, pesos, aCada = "a_cada", chegada, alvo, valores }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: Chave.self)
        let papeis = try c.decodeIfPresent([String].self, forKey: .papeis) ?? []
        if let ruim = papeis.first(where: { PapelDaSecao(rawValue: $0) == nil }) {
            throw DecodingError.dataCorruptedError(forKey: .papeis, in: c, debugDescription: "o papel '\(ruim)' não existe")
        }
        let no = try c.decode(String.self, forKey: .no)
        switch no {
        case "filtro":
            self = .filtro(marcas: try c.decode([String].self, forKey: .marcas), papeis: papeis, peso: try c.decode(Double.self, forKey: .peso))
        case "acentos":
            self = .acentos(antecipacao: try c.decodeIfPresent(Double.self, forKey: .antecipacao) ?? 0,
                            cabeca: try c.decodeIfPresent(Double.self, forKey: .cabeca) ?? 0)
        case "vozes":
            self = .vozes(aberturas: try c.decode([[Int]].self, forKey: .aberturas), maximo: try c.decodeIfPresent(Int.self, forKey: .maximo) ?? 4)
        case "figuras": self = .figuras(chance: try c.decode(Double.self, forKey: .chance))
        case "transicao_de_baixo":
            self = .transicaoDeBaixo(chance: try c.decode(Double.self, forKey: .chance), pesos: try c.decode([String: Double].self, forKey: .pesos))
        case "transicao_polifonica": self = .transicaoPolifonica(chance: try c.decode(Double.self, forKey: .chance))
        case "viradas":
            self = .viradas(aCada: max(1, try c.decode(Int.self, forKey: .aCada)), chegada: try c.decodeIfPresent([String].self, forKey: .chegada) ?? [])
        case "envelope":
            self = .envelope(alvo: try c.decode(String.self, forKey: .alvo), papeis: papeis, valores: try c.decode([Double].self, forKey: .valores))
        default: throw DecodingError.dataCorruptedError(forKey: .no, in: c, debugDescription: "o nó '\(no)' não existe")
        }
    }
}

extension [NoDoEstilo] {
    /// O peso de um padrão nesta seção: o produto dos filtros que o citam.
    func peso(marcas: [String], papel: PapelDaSecao) -> Double {
        reduce(1) { peso, no in
            guard case .filtro(let alvos, let papeis, let fator) = no, papeis.isEmpty || papeis.contains(papel.rawValue),
                  alvos.contains(where: marcas.contains) else { return peso }
            return peso * fator
        }
    }
}

/// Os estilos que vêm com o app.
public enum EstilosMusicais {
    /// Na ordem em que a tela e o schema os mostram.
    public static let ids = ["house", "tech_house", "afro_house", "funk", "trap", "pop"]

    private static let carregados: [String: EstiloMusical] = Dictionary(uniqueKeysWithValues: ids.map { id in
        do { return (id, try ler(id)) } catch { preconditionFailure(error.localizedDescription) }
    })

    static func ler(_ id: String) throws -> EstiloMusical {
        guard let url = Bundle.module.url(forResource: id, withExtension: "json", subdirectory: "Estilos") else { throw ErroDeEstiloMusical.ausente(id) }
        do {
            return try JSONDecoder().decode(EstiloMusical.self, from: Data(contentsOf: url))
        } catch let erro as ErroDeEstiloMusical {
            throw erro
        } catch {
            throw ErroDeEstiloMusical.invalido(id, String(describing: error))
        }
    }

    static func estilo(_ id: String) -> EstiloMusical? { carregados[id] }
    public static func nome(_ id: String) -> String { carregados[id]?.nome ?? id }

    /// O estilo de um plano que não diz qual: o do kit.
    public static func padrao(do kit: Kit) -> String {
        switch kit {
        case .house: "house"
        case .funk: "funk"
        case .rock: "pop"
        }
    }
}
