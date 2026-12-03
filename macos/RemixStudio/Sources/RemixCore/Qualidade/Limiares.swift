import Foundation

// Tarefa 30.6, D28 e Requisito 45: todo número calibrável do motor, do lint e do verificador mora em `Recursos/Skills/limiares.json`, com origem e data.
// Os do tipo "motor" são os que o C++ usa hoje (`comum/calibraveis.hpp`); um teste liga cada um ao valor que o motor devolve em `limiares_do_motor`.
// Os do tipo "portao_suave" saem da distribuição medida nos renders v1 da linha de base e valem como "a validar" até a escuta da 31.5; os do tipo
// "portao_duro" são os do verificador que reprovam sempre (tarefa 33.6). Os do tipo "skill" são os números que as skills de produção citam
// (tarefas 38.4 a 38.8) e que o lint da Q4 vai usar; nenhum código os lê ainda, e todos estão "a validar".

public enum ErroDosLimiares: Error, Equatable, Sendable, LocalizedError {
    case ausente
    case invalido(String)

    public var errorDescription: String? {
        switch self {
        case .ausente: "O limiares.json não está no bundle do app."
        case .invalido(let motivo): "O limiares.json está inválido: \(motivo)."
        }
    }
}

public struct Limiares: Sendable, Equatable {
    public enum Tipo: String, Sendable, Equatable { case motor, portaoSuave = "portao_suave", portaoDuro = "portao_duro", skill }

    public struct Entrada: Sendable, Equatable {
        public let id: String
        public let valor: Double
        public let unidade: String
        public let tipo: Tipo
        /// "herdado do Python", "definição da Q1" ou "a validar".
        public let status: String
        public let origem: String
        public let data: String
        /// Só nos portões suaves: a música em que o valor foi calibrado, as que o confirmaram (o portão marca uma fração razoável dos itens delas),
        /// as que não, as que não têm itens dessa métrica e a distribuição medida em cada uma (n, mínimo, P10, P50, P90, máximo e quantos itens o limiar marca).
        public let calibradoEm: String?
        public let confirmadoEm: [String]
        public let naoConfirmadoEm: [String]
        public let semDadosEm: [String]
        public let distribuicao: ObjetoJSON?
    }

    public let versao: Int
    public let entradas: [Entrada]

    public init(json: JSONValor) throws {
        guard case .objeto(let raiz) = json, let versao = raiz["versao"]?.comoDoublePython, case .lista(let itens)? = raiz["limiares"] else {
            throw ErroDosLimiares.invalido("falta 'versao' ou 'limiares'")
        }
        self.versao = Int(versao)
        var entradas: [Entrada] = []
        for item in itens {
            guard case .objeto(let o) = item, case .texto(let id)? = o["id"] else { throw ErroDosLimiares.invalido("entrada sem 'id'") }
            guard let valor = o["valor"]?.comoDoublePython, valor.isFinite else { throw ErroDosLimiares.invalido("\(id): sem 'valor' numérico") }
            func texto(_ chave: String) throws -> String {
                guard case .texto(let t)? = o[chave], !t.isEmpty else { throw ErroDosLimiares.invalido("\(id): sem '\(chave)'") }
                return t
            }
            guard let tipo = Tipo(rawValue: try texto("tipo")) else { throw ErroDosLimiares.invalido("\(id): tipo desconhecido") }
            func nomes(_ chave: String) -> [String] {
                guard case .lista(let lista)? = o[chave] else { return [] }
                return lista.compactMap { if case .texto(let t) = $0 { t } else { nil } }
            }
            let distribuicao: ObjetoJSON?
            if case .objeto(let d)? = o["distribuicao"] { distribuicao = d } else { distribuicao = nil }
            let calibrado: String?
            if case .texto(let t)? = o["calibrado_em"] { calibrado = t } else { calibrado = nil }
            guard !entradas.contains(where: { $0.id == id }) else { throw ErroDosLimiares.invalido("\(id) aparece duas vezes") }
            entradas.append(Entrada(id: id, valor: valor, unidade: try texto("unidade"), tipo: tipo, status: try texto("status"), origem: try texto("origem"),
                                    data: try texto("data"), calibradoEm: calibrado, confirmadoEm: nomes("confirmado_em"),
                                    naoConfirmadoEm: nomes("nao_confirmado_em"), semDadosEm: nomes("sem_dados_em"), distribuicao: distribuicao))
        }
        self.entradas = entradas
    }

    /// Onde fica o `limiares.json` do bundle (`Recursos/Skills/`).
    public static var urlDoBundle: URL? { Bundle.module.url(forResource: "limiares", withExtension: "json", subdirectory: "Skills") }

    /// O `limiares.json` do bundle (`Recursos/Skills/`).
    public static func doBundle() throws -> Limiares {
        guard let url = urlDoBundle else { throw ErroDosLimiares.ausente }
        return try Limiares(json: try LeitorJSON.ler(String(contentsOf: url, encoding: .utf8)))
    }

    public func entrada(_ id: String) -> Entrada? { entradas.first { $0.id == id } }

    /// O valor de um limiar; um id que não existe é erro de programação do chamador, e a falta fica à vista em vez de virar um número padrão.
    public func valor(_ id: String) throws -> Double {
        guard let e = entrada(id) else { throw ErroDosLimiares.invalido("o limiar \(id) não existe") }
        return e.valor
    }

    public var doMotor: [Entrada] { entradas.filter { $0.tipo == .motor } }
    public var portoesSuaves: [Entrada] { entradas.filter { $0.tipo == .portaoSuave } }
    public var portoesDuros: [Entrada] { entradas.filter { $0.tipo == .portaoDuro } }
}
