import Testing
@testable import RemixCore

// Tarefa 4.4 do editor de remix (Requisitos 9.2, 9.3, 9.4, 9.6 e 9.7): a pilha pura do desfazer guarda o texto inteiro antes e depois de cada
// passo, só aplica um passo sobre o texto que ele deixou e esvazia quando o texto mudou por fora, para nunca apagar o que foi digitado.

private func passo(_ n: Int) -> HistoricoDoEditor.Passo { .init(nome: "passo \(n)", antes: "t\(n - 1)", depois: "t\(n)") }

@Suite("HistoricoDoEditor (tarefa 4.4 do editor)")
struct EditorHistoricoTests {
    @Test("registrar, desfazer e refazer, cada um num passo só")
    func desfazerERefazer() {
        var historico = HistoricoDoEditor()
        historico.registrar(passo(1))
        historico.registrar(passo(2))
        #expect(historico.paraDesfazer.map(\.nome) == ["passo 1", "passo 2"])
        #expect(historico.desfazer(textoAtual: "t2") == "t1")
        #expect(historico.paraRefazer.map(\.nome) == ["passo 2"])
        #expect(historico.desfazer(textoAtual: "t1") == "t0")
        #expect(historico.paraDesfazer.isEmpty)
        #expect(historico.desfazer(textoAtual: "t0") == nil, "nada para desfazer")
        #expect(historico.refazer(textoAtual: "t0") == "t1")
        #expect(historico.refazer(textoAtual: "t1") == "t2")
        #expect(historico.paraRefazer.isEmpty)
        #expect(historico.paraDesfazer.map(\.nome) == ["passo 1", "passo 2"])
    }

    @Test("registrar limpa o refazer")
    func registrarLimpaORefazer() {
        var historico = HistoricoDoEditor()
        historico.registrar(passo(1))
        historico.registrar(passo(2))
        _ = historico.desfazer(textoAtual: "t2")
        historico.registrar(.init(nome: "outro", antes: "t1", depois: "t9"))
        #expect(historico.paraRefazer.isEmpty)
        #expect(historico.paraDesfazer.map(\.nome) == ["passo 1", "outro"])
    }

    @Test("texto mudado por fora esvazia a pilha e devolve nil, no desfazer e no refazer")
    func textoMudadoPorFora() {
        var historico = HistoricoDoEditor()
        historico.registrar(passo(1))
        historico.registrar(passo(2))
        #expect(historico.desfazer(textoAtual: "t2 com uma digitação no JSON") == nil)
        #expect(historico.paraDesfazer.isEmpty && historico.paraRefazer.isEmpty)

        historico.registrar(passo(1))
        _ = historico.desfazer(textoAtual: "t1")
        #expect(historico.refazer(textoAtual: "t0 mudado por um job") == nil)
        #expect(historico.paraDesfazer.isEmpty && historico.paraRefazer.isEmpty)
    }

    @Test("guarda no máximo 200 passos e descarta os mais velhos")
    func limite() {
        var historico = HistoricoDoEditor()
        for n in 1...205 { historico.registrar(passo(n)) }
        #expect(HistoricoDoEditor.limite == 200)
        #expect(historico.paraDesfazer.count == 200)
        #expect(historico.paraDesfazer.first?.nome == "passo 6")
        #expect(historico.paraDesfazer.last?.nome == "passo 205")
    }

    @Test("esvaziar tira tudo")
    func esvaziar() {
        var historico = HistoricoDoEditor()
        historico.registrar(passo(1))
        historico.registrar(passo(2))
        _ = historico.desfazer(textoAtual: "t2")
        historico.esvaziar()
        #expect(historico == HistoricoDoEditor())
    }
}
