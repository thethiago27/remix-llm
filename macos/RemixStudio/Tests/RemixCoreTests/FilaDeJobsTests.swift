import Foundation
import Testing
@testable import RemixCore

/// Uma porta que o teste abre: o executor falso espera nela, sem relógio.
private actor Porta {
    private var aberta = false
    private var esperando: [CheckedContinuation<Void, Never>] = []
    func esperar() async {
        if aberta { return }
        await withCheckedContinuation { esperando.append($0) }
    }
    func abrir() {
        aberta = true
        esperando.forEach { $0.resume() }
        esperando = []
    }
}

private final class Registro: @unchecked Sendable {
    private let trava = NSLock()
    private var itens: [String] = []
    func anotar(_ item: String) { trava.lock(); itens.append(item); trava.unlock() }
    var todos: [String] { trava.lock(); defer { trava.unlock() }; return itens }
}

private struct FalhaDeTeste: Error, LocalizedError {
    var errorDescription: String? { "Envie primeiro o arquivo de áudio da música (ou gere a música de teste)." }
}

@MainActor
@Suite("Fila de jobs (Componente 6)")
struct FilaDeJobsTests {
    @Test("um job do motor por vez: o segundo fica na fila enquanto o primeiro termina, e os dois concluem em ordem")
    func umPorVez() async {
        let porta = Porta()
        let registro = Registro()
        let fila = FilaDeJobs { job, _ in
            registro.anotar("início \(job.acao.rawValue)")
            if job.acao == .analisar { await porta.esperar() }
            registro.anotar("fim \(job.acao.rawValue)")
            return ResultadoDoJob()
        }
        let projeto = UUID()
        let primeiro = fila.enfileirar(.analisar, projeto: projeto, opcoes: OpcoesDoJob())
        let segundo = fila.enfileirar(.planejar, projeto: projeto, opcoes: OpcoesDoJob())
        #expect(fila.job(segundo)?.estado == .naFila)
        await Task.yield()
        #expect(fila.job(segundo)?.estado == .naFila, "o segundo começou antes de o primeiro terminar")
        await porta.abrir()
        #expect(await fila.aguardar(primeiro).estado == .concluido)
        #expect(await fila.aguardar(segundo).estado == .concluido)
        #expect(registro.todos == ["início analisar", "fim analisar", "início planejar", "fim planejar"])
        #expect(fila.job(primeiro)?.progresso == 1.0)
    }

    @Test("um projeto está ocupado desde a entrada na fila, seja qual for o job que roda, e fica livre no fim ou no cancelamento")
    func projetoOcupado() async {
        let porta = Porta()
        let fila = FilaDeJobs { _, _ in
            await porta.esperar()
            return ResultadoDoJob()
        }
        let (a, b, c) = (UUID(), UUID(), UUID())
        let primeiro = fila.enfileirar(.completo, projeto: a, opcoes: OpcoesDoJob())
        let segundo = fila.enfileirar(.completo, projeto: b, opcoes: OpcoesDoJob())
        let terceiro = fila.enfileirar(.completo, projeto: c, opcoes: OpcoesDoJob())
        #expect(fila.job(segundo)?.estado == .naFila)
        #expect(fila.ocupa(a) && fila.ocupa(b) && fila.ocupa(c) && !fila.ocupa(UUID()))
        fila.cancelar(terceiro)
        #expect(!fila.ocupa(c))
        await porta.abrir()
        _ = await fila.aguardar(primeiro)
        _ = await fila.aguardar(segundo)
        #expect(!fila.ocupa(a) && !fila.ocupa(b))
    }

    @Test("cancelar um job na fila tira-o da fila sem executar; cancelar o que roda cancela a Task e vira cancelado")
    func cancelamento() async {
        let registro = Registro()
        let fila = FilaDeJobs { job, _ in
            registro.anotar(job.acao.rawValue)
            if job.acao == .completo {
                // espera o cancelamento, como o motor faz no próximo ponto de verificação
                while !Task.isCancelled { await Task.yield() }
                throw CancellationError()
            }
            return ResultadoDoJob()
        }
        let projeto = UUID()
        let rodando = fila.enfileirar(.completo, projeto: projeto, opcoes: OpcoesDoJob())
        let naFila = fila.enfileirar(.renderizar, projeto: projeto, opcoes: OpcoesDoJob())
        let depois = fila.enfileirar(.planejar, projeto: projeto, opcoes: OpcoesDoJob())
        fila.cancelar(naFila)
        #expect(fila.job(naFila)?.estado == .cancelado)
        fila.cancelar(rodando)
        #expect(await fila.aguardar(rodando).estado == .cancelado)
        #expect(await fila.aguardar(depois).estado == .concluido)
        #expect(registro.todos == ["completo", "planejar"], "o job cancelado na fila chegou a executar")
        #expect(fila.job(rodando)?.logs.last == "Cancelado.")
    }

    @Test("um erro do pipeline vira o estado erro com a mensagem, no log, e a fila segue")
    func erro() async {
        let fila = FilaDeJobs { job, _ in
            if job.acao == .completo { throw FalhaDeTeste() }
            return ResultadoDoJob()
        }
        let projeto = UUID()
        let falho = fila.enfileirar(.completo, projeto: projeto, opcoes: OpcoesDoJob())
        let seguinte = fila.enfileirar(.analisar, projeto: projeto, opcoes: OpcoesDoJob())
        let job = await fila.aguardar(falho)
        #expect(job.estado == .erro)
        #expect(job.erro == "Envie primeiro o arquivo de áudio da música (ou gere a música de teste).")
        #expect(job.logs.last == "Falha: Envie primeiro o arquivo de áudio da música (ou gere a música de teste).")
        #expect(await fila.aguardar(seguinte).estado == .concluido)
    }

    @Test("etapas, progresso fino e logs chegam ao job: a etapa entra no log e o progresso vai para a faixa dela")
    func eventos() async {
        let fila = FilaDeJobs { _, eventos in
            eventos.yield(.etapa("Analisando BPM, tom, seções, baixo e acordes...", faixa: .analise))
            eventos.yield(.progresso(FaixaDeProgresso.analise.fracaoGlobal(0.5)))
            eventos.yield(.log("Análise reaproveitada do cache em disco."))
            return ResultadoDoJob()
        }
        let id = fila.enfileirar(.analisar, projeto: UUID(), opcoes: OpcoesDoJob())
        let job = await fila.aguardar(id)
        #expect(job.logs == ["Analisando BPM, tom, seções, baixo e acordes...", "Análise reaproveitada do cache em disco."])
        #expect(job.etapa == "Analisando BPM, tom, seções, baixo e acordes...")
        #expect(job.estado == .concluido && job.progresso == 1.0)
    }

    @Test("as faixas de progresso das etapas e o progresso fino do motor fica dentro da faixa da etapa")
    func faixas() {
        let esperado: [(FaixaDeProgresso, Double, Double)] = [
            (.separacao, 0.05, 0.35), (.analise, 0.35, 0.55), (.planejamento, 0.55, 0.72), (.render, 0.72, 0.84),
            (.critica, 0.84, 0.88), (.revisao, 0.88, 0.95), (.gravacao, 0.95, 1.0),
        ]
        #expect(FaixaDeProgresso.allCases.count == esperado.count)
        for (faixa, inicio, fim) in esperado {
            #expect(faixa.inicio == inicio && faixa.fim == fim, "\(faixa)")
            #expect(faixa.fracaoGlobal(0) == inicio)
            #expect(faixa.fracaoGlobal(1) == fim)
            #expect(faixa.fracaoGlobal(2) == fim && faixa.fracaoGlobal(-1) == inicio)
        }
        #expect(abs(FaixaDeProgresso.render.fracaoGlobal(0.5) - 0.78) < 1e-12)
    }

    @Test("as opções do job começam com os padrões da GUI: automático, house a 124, exportar MIDI ligado")
    func padroes() {
        let opcoes = OpcoesDoJob()
        #expect(opcoes.planejador == .automatico)
        #expect(opcoes.estilo == "house" && opcoes.bpmAlvo == 124)
        #expect(opcoes.pedido == "remix house, 124 BPM, drop forte no refrão")
        #expect(opcoes.exportarMIDI && !opcoes.exportarStems && !opcoes.revisar && !opcoes.recalcularAnalise)
        #expect(opcoes.secoes.isEmpty && opcoes.promptExtra.isEmpty && opcoes.planoManual == nil)
        #expect(Set(AcaoDoJob.allCases.map(\.rawValue)) == ["completo", "analisar", "planejar", "renderizar", "separar", "musicaDeTeste", "prepararAB"])
        #expect(Set(EstadoDoJob.allCases.map(\.rawValue)) == ["naFila", "executando", "concluido", "erro", "cancelado"])
    }
}
