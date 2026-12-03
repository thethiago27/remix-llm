/// A pilha do desfazer do editor (E8, Requisito 9), ligada ao `UndoManager` da janela pela view. Cada passo guarda o texto do plano inteiro antes
/// e depois. Um passo só se aplica sobre o texto que ele deixou: se o texto mudou por fora (a digitação no JSON ou um job), a pilha se esvazia
/// e nada é aplicado, para nunca apagar o que foi digitado (Requisito 9.4).
public struct HistoricoDoEditor: Sendable, Equatable {
    public struct Passo: Sendable, Equatable {
        /// O nome no menu Editar ("passo 5 do kick").
        public let nome, antes, depois: String
        public init(nome: String, antes: String, depois: String) {
            self.nome = nome
            self.antes = antes
            self.depois = depois
        }
    }

    public static let limite = 200
    public private(set) var paraDesfazer: [Passo] = []
    public private(set) var paraRefazer: [Passo] = []

    public init() {}

    /// Um passo novo limpa o refazer; acima do limite, saem os mais velhos (Requisito 9.7).
    public mutating func registrar(_ passo: Passo) {
        paraDesfazer.append(passo)
        if paraDesfazer.count > Self.limite { paraDesfazer.removeFirst(paraDesfazer.count - Self.limite) }
        paraRefazer.removeAll()
    }

    /// O texto de antes do passo do topo, ou `nil`: pilha vazia, ou o texto atual não é o que o passo deixou (então a pilha se esvazia).
    public mutating func desfazer(textoAtual: String) -> String? {
        guard let topo = paraDesfazer.last else { return nil }
        guard topo.depois == textoAtual else {
            esvaziar()
            return nil
        }
        paraDesfazer.removeLast()
        paraRefazer.append(topo)
        return topo.antes
    }

    /// O texto de depois do passo do topo do refazer, com a mesma regra do texto mudado por fora.
    public mutating func refazer(textoAtual: String) -> String? {
        guard let topo = paraRefazer.last else { return nil }
        guard topo.antes == textoAtual else {
            esvaziar()
            return nil
        }
        paraRefazer.removeLast()
        paraDesfazer.append(topo)
        return topo.depois
    }

    public mutating func esvaziar() {
        paraDesfazer.removeAll()
        paraRefazer.removeAll()
    }
}
