/// Nenhuma edição some sem aviso (R1-B1, R2-I4, Requisito 17): para cada evento, diz se o editor grava, apaga ou oferece o rascunho
/// `editor/rascunho.json`. O tipo não toca no disco; a ponte do app faz as ações.
public struct GuardaDasEdicoes: Sendable, Equatable {
    /// `editor`: a grade, o inspector, o desfazer, o restaurar e o preview do editor. `fora`: a digitação no JSON, o fim de um job, "Usar esta"
    /// e "Importar".
    public enum Origem: Sendable { case editor, fora }
    public enum Acao: Sendable, Equatable { case gravar(String), apagar, oferecer }

    /// O espelho do arquivo.
    public private(set) var rascunho: String?
    /// "Restaurar edições" e "Descartar" estão na tela.
    public private(set) var oferecendo = false

    /// Edições não salvas: as Formas Canônicas do texto e da versão atual diferem; um texto que não abre conta como não salvo. O texto em branco
    /// num projeto sem versão (o projeto sem plano) não conta, para abrir um projeto vazio não gravar rascunho.
    public static func temEdicoesNaoSalvas(texto: String, formaDoTexto: String?, formaDaVersaoAtual: String?) -> Bool {
        if formaDaVersaoAtual == nil, texto.allSatisfy(\.isWhitespace) { return false }
        guard let formaDoTexto else { return true }
        return formaDoTexto != formaDaVersaoAtual
    }

    public init(rascunhoNoDisco: String?) {
        rascunho = rascunhoNoDisco
    }

    /// Ao abrir o projeto (também depois de trocar de projeto ou de reabrir o app): rascunho com outro plano oferece; com o mesmo, apaga
    /// sem perguntar (Requisito 17.12).
    public mutating func projetoAbriu(texto: String) -> [Acao] {
        guard let rascunho else { return [] }
        if Self.mesmoPlano(rascunho, texto) {
            self.rascunho = nil
            oferecendo = false
            return [.apagar]
        }
        oferecendo = true
        return [.oferecer]
    }

    /// A tabela de `textoMudou` do design, nesta ordem: oferta aberta, nada; edições não salvas, grava; sem elas, o editor apaga e uma mudança
    /// de fora com outro plano no rascunho oferece.
    public mutating func textoMudou(_ texto: String, naoSalvas: Bool, origem: Origem) -> [Acao] {
        if oferecendo { return [] }
        if naoSalvas {
            guard rascunho != texto else { return [] }
            rascunho = texto
            return [.gravar(texto)]
        }
        switch origem {
        case .editor:
            guard rascunho != nil else { return [] }
            rascunho = nil
            return [.apagar]
        case .fora:
            guard let rascunho, !Self.mesmoPlano(rascunho, texto) else { return [] }
            oferecendo = true
            return [.oferecer]
        }
    }

    public mutating func salvou() -> [Acao] { descartar() }

    /// O rascunho que volta a ser o texto ("Restaurar edições", um passo do desfazer); só com a oferta aberta.
    public mutating func restaurar() -> String? {
        guard oferecendo, let rascunho else { return nil }
        oferecendo = false
        return rascunho
    }

    public mutating func descartar() -> [Acao] {
        rascunho = nil
        oferecendo = false
        return [.apagar]
    }

    /// O mesmo plano: textos iguais, ou os dois abrem e dão o mesmo JSON (um texto só reformatado não é outro plano).
    static func mesmoPlano(_ a: String, _ b: String) -> Bool {
        if a == b { return true }
        guard let ja = try? LeitorJSON.ler(a), let jb = try? LeitorJSON.ler(b) else { return false }
        return ja == jb
    }
}
