import Foundation

/// O que o chat propõe para o plano: nada muda até o usuário aplicar.
public struct PropostaDoEditor: Codable, Sendable, Equatable {
    public enum Situacao: String, Codable, Sendable { case pendente, aplicada, descartada, vencida }

    /// A impressão digital do plano que o modelo editou: com outro plano na tela, a proposta venceu.
    public let base: String
    /// O texto do plano proposto.
    public let plano: String
    /// O que muda, uma frase por edição, na ordem.
    public let mudancas: [String]
    public let avisos: [String]
    /// As seções novas ou mudadas (a posição no plano proposto), para "Ouvir a proposta".
    public let secoesTocadas: [Int]
    public var situacao: Situacao

    public init(base: String, plano: String, mudancas: [String], avisos: [String], secoesTocadas: [Int], situacao: Situacao = .pendente) {
        self.base = base
        self.plano = plano
        self.mudancas = mudancas
        self.avisos = avisos
        self.secoesTocadas = secoesTocadas
        self.situacao = situacao
    }

    /// A impressão digital de um plano: o conteúdo, sem o espaço em branco. Um texto que não abre vale por ele mesmo.
    public static func impressao(_ texto: String) -> String {
        FerramentasV2.resumoDoPlano((try? LeitorJSON.ler(texto)) ?? .texto(texto))
    }

    public func vale(para texto: String) -> Bool { base == Self.impressao(texto) }

    /// As seções de `novo` que não estão, iguais, em `antigo`. Mudar só um campo do plano (o BPM, por exemplo) toca todas.
    static func secoesTocadas(de antigo: DocumentoDoPlano, para novo: DocumentoDoPlano) -> [Int] {
        func semSecoes(_ documento: DocumentoDoPlano) -> ObjetoJSON? {
            guard case .objeto(var plano)? = documento.json else { return nil }
            plano["secoes"] = nil
            return plano
        }
        guard semSecoes(antigo) == semSecoes(novo) else { return novo.secoes.map(\.indice) }
        let iguais = antigo.secoes.map(\.objeto)
        return novo.secoes.filter { !iguais.contains($0.objeto) }.map(\.indice)
    }
}

/// Uma mensagem da conversa do editor. A do assistente pode trazer uma proposta e uma lista de loops para ouvir.
public struct MensagemDaConversa: Codable, Sendable, Equatable, Identifiable {
    public enum Autor: String, Codable, Sendable { case usuario, assistente }

    public let id: UUID
    public let autor: Autor
    public let texto: String
    public let criadaEm: Date
    public var proposta: PropostaDoEditor?
    /// Os IDs que o `mostrar_loops` escolheu.
    public let loops: [String]
    /// O provedor e o modelo que responderam.
    public let modelo: String?
    /// A resposta não veio: `texto` diz por quê.
    public let falhou: Bool

    public init(id: UUID = UUID(), autor: Autor, texto: String, criadaEm: Date = Date(), proposta: PropostaDoEditor? = nil, loops: [String] = [],
                modelo: String? = nil, falhou: Bool = false) {
        self.id = id
        self.autor = autor
        self.texto = texto
        self.criadaEm = criadaEm
        self.proposta = proposta
        self.loops = loops
        self.modelo = modelo
        self.falhou = falhou
    }
}

/// A conversa de um projeto, em `editor/conversa.json`. Não tem áudio, chave nem caminho de arquivo.
public struct ConversaDoEditor: Codable, Sendable, Equatable {
    /// Relativo à pasta do projeto.
    public static let arquivo = "editor/conversa.json"
    static let maximoDeMensagens = 200

    public private(set) var mensagens: [MensagemDaConversa] = []

    public init() {}

    public mutating func anexar(_ mensagem: MensagemDaConversa) {
        mensagens.append(mensagem)
        if mensagens.count > Self.maximoDeMensagens { mensagens.removeFirst(mensagens.count - Self.maximoDeMensagens) }
    }

    public mutating func marcar(_ id: MensagemDaConversa.ID, _ situacao: PropostaDoEditor.Situacao) {
        guard let posicao = mensagens.firstIndex(where: { $0.id == id }) else { return }
        mensagens[posicao].proposta?.situacao = situacao
    }

    /// As últimas mensagens em texto, para o modelo saber do que se fala: cada pedido é uma sessão nova, em qualquer provedor.
    func resumo(ultimas: Int = 12, caracteresPorMensagem: Int = 700) -> String {
        mensagens.suffix(ultimas).filter { !$0.falhou }.map { mensagem in
            let quem = mensagem.autor == .usuario ? "Usuário" : "Você"
            var linha = "\(quem): \(FerramentasV2.cortar(mensagem.texto, caracteresPorMensagem))"
            if let proposta = mensagem.proposta {
                linha += "\n  [proposta \(proposta.situacao.rawValue): \(FerramentasV2.cortar(proposta.mudancas.joined(separator: "; "), caracteresPorMensagem))]"
            }
            if !mensagem.loops.isEmpty { linha += "\n  [loops mostrados: \(mensagem.loops.joined(separator: ", "))]" }
            return linha
        }.joined(separator: "\n")
    }

    /// A conversa do projeto; ausente ou ilegível dá uma vazia.
    public static func ler(pastaDoProjeto: URL) -> ConversaDoEditor {
        guard let dados = try? Data(contentsOf: pastaDoProjeto.appendingPathComponent(arquivo)) else { return ConversaDoEditor() }
        let leitor = JSONDecoder()
        leitor.dateDecodingStrategy = .iso8601
        return (try? leitor.decode(Self.self, from: dados)) ?? ConversaDoEditor()
    }

    public func gravar(pastaDoProjeto: URL) throws {
        let destino = pastaDoProjeto.appendingPathComponent(Self.arquivo)
        try FileManager.default.createDirectory(at: destino.deletingLastPathComponent(), withIntermediateDirectories: true)
        let escritor = JSONEncoder()
        escritor.dateEncodingStrategy = .iso8601
        escritor.outputFormatting = [.prettyPrinted, .sortedKeys]
        try escritor.encode(self).write(to: destino, options: .atomic)
    }

    public static func apagar(pastaDoProjeto: URL) {
        try? FileManager.default.removeItem(at: pastaDoProjeto.appendingPathComponent(arquivo))
    }
}
