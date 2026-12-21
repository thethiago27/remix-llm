import CryptoKit
import Foundation

// Inspirado em `MAFlowSkillBridge.ReadBackDetector` + `MAFlow.CoEmitMutationGuard` + `MAFlow.LoadedContentLog` + `CallLogCheckingSurface`:
// classifica chamadas em leitura vs. mutação, rastreia o conteúdo efetivamente carregado na sessão, detecta leituras repetidas
// sem avanço e identifica turnos que só leram sem executar mutação.

/// Classificador e detector de leituras improdutivas (`ReadBackDetector`).
public struct DetectorDeLeituraSemAvanco: Sendable, Equatable {
    public static let ferramentasMutantes: Set<String> = ["registrar_plano", "editar_secao", "registrar_partitura", "verificar_plano"]
    public static let ferramentasDeLeitura: Set<String> = [
        "obter_schema_plano", "carregar_skill", "buscar_conhecimento", "inspecionar_analise", "ler_letra", "sugerir_variacoes", "lint_musical", "previa_secoes", "ouvir_previa",
    ]

    public let limiteLeiturasConsecutivas: Int
    public private(set) var leiturasConsecutivas: Int = 0
    public private(set) var leiturasDesdeUltimaMutacao: Set<String> = []
    public private(set) var totalMutacoes: Int = 0
    public private(set) var totalLeituras: Int = 0

    public init(limiteLeiturasConsecutivas: Int = 5) {
        self.limiteLeiturasConsecutivas = max(1, limiteLeiturasConsecutivas)
    }

    public static func ehMutacao(_ nomeDaFerramenta: String) -> Bool {
        ferramentasMutantes.contains(nomeDaFerramenta)
    }

    public static func ehLeitura(_ nomeDaFerramenta: String) -> Bool {
        ferramentasDeLeitura.contains(nomeDaFerramenta)
    }

    public static func apenasLeituras(_ nomes: [String]) -> Bool {
        !nomes.isEmpty && nomes.allSatisfy { !ehMutacao($0) }
    }

    public static func assinatura(nome: String, argumentos: JSONValor) -> String {
        let bruto = nome + "|" + EscritorJSON.escrever(argumentos, indentacao: nil)
        let hash = SHA256.hash(data: Data(bruto.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
        return "\(nome)#\(hash)"
    }

    /// Verifica se esta chamada de leitura é repetição idêntica desde a última mutação.
    public func ehLeituraDuplicada(nome: String, argumentos: JSONValor) -> Bool {
        guard Self.ehLeitura(nome) else { return false }
        return leiturasDesdeUltimaMutacao.contains(Self.assinatura(nome: nome, argumentos: argumentos))
    }

    /// Registra uma chamada executada (aceita). Mutação zera contadores de leitura consecutiva.
    public mutating func registrar(nome: String, argumentos: JSONValor, aceita: Bool) {
        guard aceita else { return }
        if Self.ehMutacao(nome) {
            totalMutacoes += 1
            leiturasConsecutivas = 0
            leiturasDesdeUltimaMutacao.removeAll()
        } else if Self.ehLeitura(nome) {
            totalLeituras += 1
            leiturasConsecutivas += 1
            leiturasDesdeUltimaMutacao.insert(Self.assinatura(nome: nome, argumentos: argumentos))
        }
    }

    /// Verdadeiro quando o agente atingiu o limite de leituras consecutivas sem avançar o plano.
    public var atingiuLimiteDeLeituraSemAvanco: Bool {
        leiturasConsecutivas >= limiteLeiturasConsecutivas
    }
}

/// Guarda de co-emissão de mutações em um turno (`CoEmitMutationGuard`).
public struct GuardaDeMutacaoCoEmitida: Sendable, Equatable {
    public struct AnaliseDeTurno: Sendable, Equatable {
        public let houveMutacao: Bool
        public let apenasLeituras: Bool
        public let misturouMutacaoELeitura: Bool
    }

    public static func analisar(chamadas: [String]) -> AnaliseDeTurno {
        let temMut = chamadas.contains(where: DetectorDeLeituraSemAvanco.ehMutacao)
        let temLeit = chamadas.contains(where: DetectorDeLeituraSemAvanco.ehLeitura)
        return AnaliseDeTurno(
            houveMutacao: temMut,
            apenasLeituras: !chamadas.isEmpty && !temMut,
            misturouMutacaoELeitura: temMut && temLeit
        )
    }
}

/// Registro auditável de conteúdo carregado na sessão (`LoadedContentLog` + `LoadedContentAnnotator`).
public struct RegistroDeConteudoCarregado: Sendable, Equatable {
    public enum Tipo: String, Sendable, Equatable {
        case skill
        case referencia
        case conhecimento
        case analise
        case previa
        case letra
    }

    public struct Entrada: Sendable, Equatable {
        public let tipo: Tipo
        public let nome: String
        public let detalhe: String?

        public init(tipo: Tipo, nome: String, detalhe: String? = nil) {
            self.tipo = tipo
            self.nome = nome
            self.detalhe = detalhe
        }
    }

    public private(set) var entradas: [Entrada] = []

    public init() {}

    public mutating func anotar(_ entrada: Entrada) {
        if !entradas.contains(entrada) {
            entradas.append(entrada)
        }
    }

    public func resumoParaPrompt() -> String? {
        guard !entradas.isEmpty else { return nil }
        let itens = entradas.map { e in
            if let d = e.detalhe, !d.isEmpty { return "\(e.tipo.rawValue):\(e.nome)(\(d))" }
            return "\(e.tipo.rawValue):\(e.nome)"
        }
        return "Conteúdo já carregado nesta sessão: \(itens.joined(separator: ", "))."
    }
}
