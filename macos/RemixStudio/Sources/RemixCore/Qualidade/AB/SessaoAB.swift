import Foundation

// Modelo 12 do design (sessão A/B) e as regras de validação dele. A sessão mora em
// `~/Library/Application Support/RemixStudio/AB/<sessao>/sessao.json`, fora do git; o `ArmazemAB` lê e grava.

public enum TipoDeSessaoAB: String, Codable, Sendable { case abx, preferencia }

/// De onde vem um estímulo: as flags do render nativo (e o perfil, nas sessões de antes da R9) ou o render do Python (id do job).
public struct OrigemAB: Codable, Hashable, Sendable {
    public var perfil: String?
    public var flags: [String]?
    public var python: String?
    /// Quando a comparação é entre versões de plano com as mesmas flags (tarefa 31.2): o rótulo do plano, igual em todas as músicas da sessão.
    public var plano: String?

    public init(perfil: String? = nil, flags: [String]? = nil, python: String? = nil, plano: String? = nil) {
        self.perfil = perfil
        self.flags = flags.map { $0.sorted() }  // a ordem das flags não identifica a origem
        self.python = python
        self.plano = plano
    }

    /// "sem flags", "F-GRAVE-DUCK", "v2 + F-GRAVE-DUCK" ou "Python 5be1a1ff…", com ", plano <rótulo>" quando há, para o resumo (nunca para a
    /// tela dos ensaios). As sessões de antes da R9 dizem o perfil ("v1" ou "v2"); as novas dizem só as flags, porque o perfil v1 saiu.
    public var descricao: String {
        if let python { return "Python (\(python))" }
        var partes = perfil.map { [$0] } ?? []
        if let flags, !flags.isEmpty { partes += flags } else if perfil == nil { partes.append("sem flags") }
        return partes.joined(separator: " + ") + (plano.map { ", plano \($0)" } ?? "")
    }

    enum CodingKeys: String, CodingKey { case perfil, flags, python, plano }
}

public struct ComparacaoAB: Codable, Hashable, Sendable {
    public var linhaDeBase: OrigemAB
    public var candidata: OrigemAB

    public init(linhaDeBase: OrigemAB, candidata: OrigemAB) {
        self.linhaDeBase = linhaDeBase
        self.candidata = candidata
    }

    enum CodingKeys: String, CodingKey { case linhaDeBase = "linha_de_base", candidata }
}

public struct TrechoAB: Codable, Hashable, Sendable {
    public var inicioS: Double
    public var fimS: Double
    public var duracaoS: Double { fimS - inicioS }

    public init(inicioS: Double, fimS: Double) {
        self.inicioS = inicioS
        self.fimS = fimS
    }

    enum CodingKeys: String, CodingKey { case inicioS = "inicio_s", fimS = "fim_s" }
}

/// Um trecho de áudio já recortado e igualado (WAV gravado na pasta da sessão), com tudo o que se sabe dele.
public struct EstimuloAB: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var musica: String
    public var versaoDoPlano: Int
    public var origem: OrigemAB
    public var trecho: TrechoAB
    /// LUFS integrado do trecho antes da igualação.
    public var lufs: Double
    /// Ganho de igualação em dB, sempre menor ou igual a 0 (só atenuação).
    public var ganhoDB: Double
    /// LUFS integrado do trecho depois do ganho (medido no áudio igualado).
    public var lufsIgualado: Double
    /// Caminho do WAV igualado, relativo à pasta da sessão.
    public var arquivo: String

    public init(id: String, musica: String, versaoDoPlano: Int, origem: OrigemAB, trecho: TrechoAB, lufs: Double, ganhoDB: Double,
                lufsIgualado: Double, arquivo: String) {
        self.id = id
        self.musica = musica
        self.versaoDoPlano = versaoDoPlano
        self.origem = origem
        self.trecho = trecho
        self.lufs = lufs
        self.ganhoDB = ganhoDB
        self.lufsIgualado = lufsIgualado
        self.arquivo = arquivo
    }

    enum CodingKeys: String, CodingKey {
        case id, musica, origem, trecho, lufs, arquivo
        case versaoDoPlano = "versao_do_plano", ganhoDB = "ganho_db", lufsIgualado = "lufs_igualado"
    }
}

/// O que se julga. `geral` é a preferência geral; os demais são os sintomas, notados de −2 (X muito melhor) a +2 (Y muito melhor).
public enum Criterio: String, Codable, Sendable, CaseIterable, Hashable {
    case geral, grave, voz, tempo, afinacao, artefatos, arranjo
    public static var sintomas: [Criterio] { allCases.filter { $0 != .geral } }
}

public enum LadoAB: String, Codable, Sendable { case x, y }
public enum PosicaoAB: String, Codable, Sendable { case a, b }

public struct RespostaAB: Codable, Hashable, Sendable {
    /// Preferência: o lado preferido no geral; `nil` quando o ouvinte não prefere nenhum.
    public var preferido: LadoAB?
    /// Preferência: nota por sintoma, de −2 a +2 (chave = `Criterio.rawValue`; sintoma sem nota = sem diferença).
    public var sintomas: [String: Int]
    /// ABX: a posição que o ouvinte diz que X ocupa.
    public var xE: PosicaoAB?
    public var comentario: String
    public var segundos: Int

    public init(preferido: LadoAB? = nil, sintomas: [String: Int] = [:], xE: PosicaoAB? = nil, comentario: String = "", segundos: Int = 0) {
        self.preferido = preferido
        self.sintomas = sintomas
        self.xE = xE
        self.comentario = comentario
        self.segundos = segundos
    }

    public func nota(_ criterio: Criterio) -> Int? { sintomas[criterio.rawValue] }

    enum CodingKeys: String, CodingKey { case preferido, sintomas, xE = "x_e", comentario, segundos }
}

/// Um ensaio. Na preferência, `x` e `y` são os dois lados. No ABX, `a` e `b` são as duas referências e `x` é o estímulo desconhecido, igual
/// a `a` ou a `b`. Nos ensaios de controle o mesmo estímulo ocupa todos os lugares.
public struct EnsaioAB: Codable, Hashable, Sendable {
    public var indice: Int
    public var x: String
    public var y: String?
    public var a: String?
    public var b: String?
    public var repeticao: Int
    public var controle: Bool
    public var resposta: RespostaAB?

    public init(indice: Int, x: String, y: String? = nil, a: String? = nil, b: String? = nil, repeticao: Int, controle: Bool, resposta: RespostaAB? = nil) {
        self.indice = indice
        self.x = x
        self.y = y
        self.a = a
        self.b = b
        self.repeticao = repeticao
        self.controle = controle
        self.resposta = resposta
    }

    /// Os estímulos que o ensaio usa.
    public var estimulosUsados: [String] {
        var ids = [x]
        if let y { ids.append(y) }
        if let a { ids.append(a) }
        if let b { ids.append(b) }
        return Array(Set(ids)).sorted()
    }
}

public struct SessaoAB: Codable, Sendable, Identifiable {
    public let id: UUID
    public let tipo: TipoDeSessaoAB
    public let semente: UInt64
    public let criadaEm: Date
    public var comparacao: ComparacaoAB
    public var estimulos: [EstimuloAB]
    public var ensaios: [EnsaioAB]
    public var revelada: Bool

    public init(id: UUID, tipo: TipoDeSessaoAB, semente: UInt64, criadaEm: Date, comparacao: ComparacaoAB, estimulos: [EstimuloAB],
                ensaios: [EnsaioAB], revelada: Bool = false) {
        self.id = id
        self.tipo = tipo
        self.semente = semente
        self.criadaEm = criadaEm
        self.comparacao = comparacao
        self.estimulos = estimulos
        self.ensaios = ensaios
        self.revelada = revelada
    }

    enum CodingKeys: String, CodingKey { case id, tipo, semente, criadaEm = "criada_em", comparacao, estimulos, ensaios, revelada }

    public func estimulo(_ id: String) -> EstimuloAB? { estimulos.first { $0.id == id } }

    /// O primeiro ensaio sem resposta: onde uma sessão interrompida continua.
    public var proximoEnsaio: EnsaioAB? { ensaios.first { $0.resposta == nil } }
    public var respondidos: Int { ensaios.filter { $0.resposta != nil }.count }
    public var completa: Bool { !ensaios.isEmpty && ensaios.allSatisfy { $0.resposta != nil } }

    /// `true` se o estímulo é o da candidata (e não o da linha de base).
    func ehCandidata(_ id: String) -> Bool { estimulo(id)?.origem == comparacao.candidata }

    // MARK: Validação (regras do Modelo 12)

    /// Lista os problemas da sessão (vazia = válida): ganho ≤ 0, resíduo de loudness por ensaio ≤ 0,1 LU, cada par nas duas posições e controles com o
    /// mesmo estímulo em todos os lugares.
    public func problemas(toleranciaLU: Double = 0.1) -> [String] {
        var achados: [String] = []
        for e in estimulos where e.ganhoDB > 0 { achados.append("O estímulo \(e.id) tem ganho de igualação positivo (\(e.ganhoDB) dB).") }
        let porId = Dictionary(uniqueKeysWithValues: estimulos.map { ($0.id, $0) })
        var posicoes: [Set<String>: Set<String>] = [:]  // par não ordenado -> estímulos vistos no primeiro lugar
        for ensaio in ensaios {
            for id in ensaio.estimulosUsados where porId[id] == nil { achados.append("O ensaio \(ensaio.indice) usa o estímulo \(id), que não existe.") }
            let primeiro: String, segundo: String
            switch tipo {
            case .preferencia:
                guard let y = ensaio.y else { achados.append("O ensaio \(ensaio.indice) não tem o lado Y."); continue }
                (primeiro, segundo) = (ensaio.x, y)
            case .abx:
                guard let a = ensaio.a, let b = ensaio.b else { achados.append("O ensaio \(ensaio.indice) não tem as referências A e B."); continue }
                (primeiro, segundo) = (a, b)
                if ensaio.x != a && ensaio.x != b { achados.append("No ensaio \(ensaio.indice), X não é igual a A nem a B.") }
            }
            if ensaio.controle {
                if primeiro != segundo || ensaio.x != primeiro { achados.append("O ensaio de controle \(ensaio.indice) não usa o mesmo estímulo em todos os lugares.") }
                continue
            }
            if primeiro == segundo { achados.append("O ensaio \(ensaio.indice) compara um estímulo com ele mesmo e não é de controle.") }
            if let p = porId[primeiro], let s = porId[segundo], abs(p.lufsIgualado - s.lufsIgualado) > toleranciaLU {
                achados.append("O ensaio \(ensaio.indice) tem \(abs(p.lufsIgualado - s.lufsIgualado)) LU de diferença depois da igualação (máximo \(toleranciaLU)).")
            }
            posicoes[[primeiro, segundo], default: []].insert(primeiro)
        }
        for (par, vistos) in posicoes where vistos.count < 2 {
            achados.append("O par \(par.sorted().joined(separator: " e ")) não aparece nas duas posições.")
        }
        return achados
    }
}

// MARK: - O que o ouvinte pode ver

/// Um botão de reprodução da tela dos ensaios: só o rótulo anônimo e o arquivo. Nada de origem, música, perfil, flags, nome de arquivo
/// legível nem duração: a tela de ensaio só enxerga este tipo.
public struct BotaoDeEnsaio: Sendable, Equatable {
    public let rotulo: String   // "X" e "Y" na preferência; "A", "B" e "X" no ABX
    public let arquivo: URL
}

public struct EnsaioParaOuvinte: Sendable, Equatable {
    public let indice: Int
    public let total: Int
    public let tipo: TipoDeSessaoAB
    public let botoes: [BotaoDeEnsaio]
    /// A troca entre os botões mantém a posição (mesma duração e mesmo começo musical)?
    public let trocaSincronizada: Bool
}

extension SessaoAB {
    /// A visão cega de um ensaio: botões anônimos e os arquivos igualados. Falha se a sessão já foi revelada ou se o ensaio não existe.
    public func ensaioParaOuvinte(_ indice: Int, pasta: URL) -> EnsaioParaOuvinte? {
        guard !revelada, let ensaio = ensaios.first(where: { $0.indice == indice }) else { return nil }
        func botao(_ rotulo: String, _ id: String?) -> BotaoDeEnsaio? {
            guard let id, let e = estimulo(id) else { return nil }
            return BotaoDeEnsaio(rotulo: rotulo, arquivo: pasta.appendingPathComponent(e.arquivo))
        }
        let rotulos: [(String, String?)] = tipo == .preferencia ? [("X", ensaio.x), ("Y", ensaio.y)] : [("A", ensaio.a), ("B", ensaio.b), ("X", ensaio.x)]
        let botoes = rotulos.compactMap { botao($0.0, $0.1) }
        guard botoes.count == rotulos.count else { return nil }
        let usados = ensaio.estimulosUsados.compactMap { estimulo($0) }
        let sincronizada = usados.count < 2 || Set(usados.map { $0.trecho.inicioS }).count == 1 && Set(usados.map { $0.trecho.duracaoS }).count == 1
        return EnsaioParaOuvinte(indice: ensaio.indice, total: ensaios.count, tipo: tipo, botoes: botoes, trocaSincronizada: sincronizada)
    }
}
