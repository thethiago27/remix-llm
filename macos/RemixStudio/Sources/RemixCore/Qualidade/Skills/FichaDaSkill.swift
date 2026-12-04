import Foundation

// Tarefa 40.6 (Componente 7, visualizador de skills em Ajuda ▸ Skills): o que a tela só de leitura mostra de uma skill. O corpo vai em blocos,
// um por título, com a âncora que o lint cita; cada linha de lista traz a marca de evidência lida; as referências vão por caminho; e as fontes
// citadas vêm com a situação de cada uma em FONTES.md. Conferir as marcas é trabalho do catálogo (tarefa 38.2): aqui elas só são lidas.

/// Uma entrada de FONTES.md: o identificador, a referência (a linha `**F<n>.** …` sem o prefixo) e a situação.
public struct FonteDoBundle: Sendable, Equatable, Identifiable {
    public let id: String
    public let referencia: String
    public let situacao: SituacaoDaFonte

    public init(id: String, referencia: String, situacao: SituacaoDaFonte) {
        self.id = id
        self.referencia = referencia
        self.situacao = situacao
    }
}

/// A marca no fim de uma linha de lista: `[nível · transferência · F<n>, … · calibrável: L-…]` (D28 e Modelo 10).
public struct MarcaDeEvidencia: Sendable, Equatable {
    public let nivel: String
    /// `direta` ou `a validar`; a heurística não tem.
    public let transferencia: String?
    public let fontes: [String]
    public let limiares: [String]

    public init(nivel: String, transferencia: String?, fontes: [String], limiares: [String]) {
        self.nivel = nivel
        self.transferencia = transferencia
        self.fontes = fontes
        self.limiares = limiares
    }

    /// O texto de uma linha de lista (`- …`) sem a marca, e a marca; nil numa linha sem marca.
    public static func ler(_ linha: String) -> (texto: String, marca: MarcaDeEvidencia)? {
        guard linha.hasPrefix("- "), let m = linha.firstMatch(of: /\[([^\[\]]+)\]\s*$/) else { return nil }
        var partes = m.1.split(separator: "·").map { $0.trimmingCharacters(in: .whitespaces) }
        guard !partes.isEmpty else { return nil }
        let nivel = partes.removeFirst()
        var transferencia: String?
        if let primeira = partes.first, primeira == "direta" || primeira == "a validar" { transferencia = partes.removeFirst() }
        var fontes: [String] = []
        var limiares: [String] = []
        for parte in partes {
            if parte.hasPrefix("calibrável:") {
                limiares += parte.dropFirst("calibrável:".count).split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
            } else {
                fontes += parte.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
            }
        }
        let texto = String(linha[..<m.range.lowerBound]).trimmingCharacters(in: .whitespaces)
        return (texto, MarcaDeEvidencia(nivel: nivel, transferencia: transferencia, fontes: fontes, limiares: limiares))
    }
}

public struct FichaDaSkill: Sendable, Identifiable {
    /// Uma linha, sem a marca quando ela tem uma.
    public struct Linha: Sendable, Equatable {
        public let texto: String
        public let marca: MarcaDeEvidencia?
    }

    /// Um título do corpo e as linhas até o próximo; o primeiro bloco, antes de qualquer título, tem nível 0 e título vazio.
    public struct Bloco: Sendable, Equatable {
        public let titulo: String
        public let ancora: String
        public let nivel: Int
        public let linhas: [Linha]
    }

    /// Uma referência da skill: as linhas de uma `.md` com as marcas lidas, ou o texto de um exemplo como está.
    public struct Referencia: Sendable, Equatable {
        public let caminho: String
        public let linhas: [Linha]
    }

    public let skill: Skill
    public var id: String { skill.id }
    public let blocos: [Bloco]
    /// Em ordem de caminho.
    public let referencias: [Referencia]
    /// As fontes citadas nas marcas e na seção Fontes, em ordem de número.
    public let fontes: [FonteDoBundle]

    public init(_ skill: Skill, fontes: [String: FonteDoBundle]) {
        self.skill = skill
        var blocos: [Bloco] = []
        var titulo = "", ancora = "", nivel = 0
        var linhas: [Linha] = []
        func fechar() { if nivel > 0 || !linhas.isEmpty { blocos.append(Bloco(titulo: titulo, ancora: ancora, nivel: nivel, linhas: linhas)) } }
        for linha in skill.corpo.split(separator: "\n", omittingEmptySubsequences: false).map(String.init) {
            if let m = linha.wholeMatch(of: /(#{1,6}) +(.+)/) {
                fechar()
                titulo = String(m.2).trimmingCharacters(in: .whitespaces)
                ancora = Self.ancora(titulo)
                nivel = m.1.count
                linhas = []
            } else {
                linhas.append(Self.linha(linha))
            }
        }
        fechar()
        self.blocos = blocos
        referencias = skill.referencias.keys.sorted().map { caminho in
            let texto = (skill.referencias[caminho] ?? "").split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
            return Referencia(caminho: caminho, linhas: caminho.hasSuffix(".md") ? texto.map(Self.linha) : texto.map { Linha(texto: $0, marca: nil) })
        }
        // as fontes das marcas (corpo e referências .md) e as da seção Fontes, que lista os identificadores
        var ids = Set((blocos.flatMap(\.linhas) + referencias.flatMap(\.linhas)).compactMap(\.marca).flatMap(\.fontes))
        for bloco in blocos where bloco.nivel == 2 && bloco.titulo == "Fontes" {
            ids.formUnion(bloco.linhas.flatMap { $0.texto.matches(of: /F[0-9]+/).map { String($0.0) } })
        }
        func numero(_ id: String) -> Int { Int(id.dropFirst()) ?? 0 }
        self.fontes = ids.compactMap { fontes[$0] }.sorted { numero($0.id) < numero($1.id) }
    }

    private static func linha(_ texto: String) -> Linha {
        guard let lida = MarcaDeEvidencia.ler(texto) else { return Linha(texto: texto, marca: nil) }
        return Linha(texto: lida.texto, marca: lida.marca)
    }

    /// As marcas do corpo e das referências `.md`, na ordem.
    public var marcas: [MarcaDeEvidencia] { (blocos.flatMap(\.linhas) + referencias.flatMap(\.linhas)).compactMap(\.marca) }

    public func bloco(ancora: String) -> Bloco? { blocos.first { $0.nivel > 0 && $0.ancora == ancora } }

    /// Um título em âncora, como o lint cita (`skill#âncora`): minúsculas, sem acento, espaço e hífen viram um hífen, e só letras, dígitos
    /// e `_` ficam.
    public static func ancora(_ titulo: String) -> String {
        var saida = ""
        for ch in titulo.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).lowercased() {
            if ch == " " || ch == "-" {
                if !saida.hasSuffix("-") { saida.append("-") }
            } else if ch.isASCII && (ch.isLetter || ch.isNumber || ch == "_") {
                saida.append(ch)
            }
        }
        return saida
    }
}

extension CatalogoDeSkills {
    /// A ficha de cada skill do catálogo, em ordem de nome.
    public var fichas: [FichaDaSkill] { skills.map { FichaDaSkill($0, fontes: fontes) } }
}
