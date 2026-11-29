import Foundation
import RemixMotor
import Testing
@testable import RemixCore

private final class Coletor<T: Sendable>: @unchecked Sendable {
    private let trava = NSLock()
    private var itens: [T] = []
    func adicionar(_ item: T) { trava.lock(); itens.append(item); trava.unlock() }
    var todos: [T] { trava.lock(); defer { trava.unlock() }; return itens }
}

/// Dispara uma vez o `aoDisparar` (de qualquer thread) e guarda quando a ação rodou. Se disparar antes de `aoDisparar` existir, chama assim
/// que for definido, e `quando` passa a ser esse instante.
private final class Gatilho: @unchecked Sendable {
    private let trava = NSLock()
    private var acao: (@Sendable () -> Void)?
    private var disparado = false
    private var instante: ContinuousClock.Instant?
    var quando: ContinuousClock.Instant? { trava.lock(); defer { trava.unlock() }; return instante }
    var aoDisparar: (@Sendable () -> Void)? {
        get { trava.lock(); defer { trava.unlock() }; return acao }
        set {
            trava.lock(); acao = newValue; let jaDisparou = disparado; if jaDisparou { instante = .now }; trava.unlock()
            if jaDisparou { newValue?() }
        }
    }
    func disparar() {
        trava.lock()
        guard !disparado else { trava.unlock(); return }
        disparado = true; let a = acao; if a != nil { instante = .now }
        trava.unlock()
        a?()
    }
}

/// Simula `passos` passos de uma operação longa dentro do job (primitiva `job_simular`), como o motor faz nas operações reais.
private func simular(_ job: OpaquePointer, passos: Int, esperaMs: Int = 0) throws {
    let endereco = UInt64(UInt(bitPattern: job))
    var erro: OpaquePointer?
    let status = rm_diagnostico(nil, "job_simular", #"{"job": \#(endereco), "passos": \#(passos), "espera_ms": \#(esperaMs)}"#,
                                nil, nil, nil, &erro)
    try verificar(status, erro: erro)
}

@Suite("Ponte Swift do motor")
struct MotorNativoTests {
    @Test("o áudio é escrito direto na memória do motor, selado e lido de volta")
    func audioNativo() throws {
        let audio = try AudioNativo.construir(canais: 2, amostras: 1000, taxa: 44100) { canal, buffer in
            for i in buffer.indices { buffer[i] = Float(canal * 1000 + i) }
        }
        #expect(audio.canais == 2)
        #expect(audio.amostras == 1000)
        #expect(audio.taxa == 44100)
        #expect(audio.duracao == 1000.0 / 44100.0)
        #expect(audio.copiarCanal(1)[999] == 1999)
        #expect(audio.comCanal(0) { $0.reduce(0, +) } == 499500)
    }

    @Test("construir devolve erro de memória para argumentos que o motor recusa")
    func audioInvalido() {
        #expect(throws: ErroDoMotor.self) { try AudioNativo.construir(canais: 0, amostras: 10, taxa: 44100) { _, _ in } }
    }

    @Test("RMStatus vira CancellationError ou ErroDoMotor com a mensagem do motor")
    func conversaoDeStatus() {
        #expect(throws: Never.self) { try verificar(RM_OK, erro: nil) }
        #expect(throws: CancellationError.self) { try verificar(RM_CANCELADO, erro: nil) }
        #expect(throws: ErroDoMotor.interno("Erro interno do motor (status 6).")) { try verificar(RM_ERRO_INTERNO, erro: nil) }
    }

    @Test("o motor responde ao diagnóstico e devolve o erro de entrada com mensagem")
    func diagnosticoPeloActor() async throws {
        let motor = MotorNativo(threads: 2, cacheDeCompassosMB: 16)
        let r = try await motor.diagnosticar("np_soma", parametros: #"{"tipo": "f64", "valores": [1, 2, 3.5]}"#)
        #expect(r.json == #"{"valor":6.5}"#)
        do {
            _ = try await motor.diagnosticar("nao_existe")
            Issue.record("devia lançar")
        } catch let erro as ErroDoMotor {
            guard case .entrada(let mensagem) = erro else { Issue.record("era \(erro)"); return }
            #expect(mensagem.contains("desconhecida"))
        }
    }

    @Test("o progresso do motor chega ao Swift, em ordem, terminando em 1")
    func progresso() async throws {
        let motor = MotorNativo(threads: 2, cacheDeCompassosMB: 16)
        let recebidos = Coletor<Progresso>()
        try await motor.noMotor(progresso: { recebidos.adicionar($0) }) { job in try simular(job, passos: 5, esperaMs: 60) }
        let fracoes = recebidos.todos.map(\.fracao)
        #expect(fracoes == [0.2, 0.4, 0.6, 0.8, 1.0])
        #expect(recebidos.todos.last?.etapa == "passo 5")
    }

    @Test("o fluxo de progresso limita a frequência e deixa passar a primeira e a última")
    func fluxoDeProgresso() async {
        let fluxo = FluxoDeProgresso()
        for i in 0...10_000 { fluxo.publicar(Progresso(fracao: Double(i) / 10_000, etapa: "x")) }
        fluxo.encerrar()
        var recebidos: [Progresso] = []
        for await p in fluxo.eventos { recebidos.append(p) }
        #expect(recebidos.count <= 3)  // só a mais nova fica no buffer
        #expect(recebidos.last?.fracao == 1.0)
    }

    @Test("cancelar a Task durante a chamada interrompe o motor e vira CancellationError")
    func cancelamentoDuranteAChamada() async throws {
        let motor = MotorNativo(threads: 2, cacheDeCompassosMB: 16)
        let recebidos = Coletor<Progresso>()
        let fimDaChamada = Coletor<ContinuousClock.Instant>()
        let cancelamento = Gatilho()
        let tarefa = Task {
            try await motor.noMotor(progresso: { p in
                recebidos.adicionar(p)
                if p.fracao >= 0.02 { cancelamento.disparar() }  // passo 10 de 500: o cancel sai de dentro da chamada
            }) { job in
                defer { fimDaChamada.adicionar(.now) }  // na thread do motor, no instante em que a chamada C volta
                try simular(job, passos: 500, esperaMs: 10)  // levaria 5 s
            }
        }
        cancelamento.aoDisparar = { tarefa.cancel() }
        // O tempo conta do `tarefa.cancel()` até a chamada C voltar, os dois na thread em que acontecem. Na suíte inteira o pool cooperativo
        // fica ocupado pelos testes pesados, e a continuação do teste depois de `tarefa.value` só roda quando uma thread vaga: medido num pool
        // lotado de propósito, o motor parou 12 ms depois do cancel e o teste só retomou 6 s depois (fase5p2-relatorio.md). Medir no teste
        // media a fila do pool, não o motor. A espera abaixo reproduz esse observador atrasado em qualquer rodada.
        try await Task.sleep(for: .milliseconds(2500))
        await #expect(throws: CancellationError.self) { try await tarefa.value }
        let pedido = try #require(cancelamento.quando)
        let parou = try #require(fimDaChamada.todos.first)
        #expect(parou - pedido < .seconds(2))
        #expect((recebidos.todos.map(\.fracao).max() ?? 0) < 1.0, "o job simulado chegou ao fim: o cancelamento não interrompeu o motor")
    }

    @Test("cancelar antes de começar nem chega a chamar o motor")
    func cancelamentoAntes() async {
        let motor = MotorNativo(threads: 2, cacheDeCompassosMB: 16)
        let chamou = Coletor<Bool>()
        let tarefa = Task {
            await Task.yield()
            return try await motor.noMotor(progresso: { _ in }) { _ in chamou.adicionar(true) }
        }
        tarefa.cancel()
        await #expect(throws: CancellationError.self) { try await tarefa.value }
        #expect(chamou.todos.isEmpty)
    }

    @Test("um job do motor por vez: duas chamadas simultâneas não se sobrepõem")
    func umJobPorVez() async throws {
        let motor = MotorNativo(threads: 2, cacheDeCompassosMB: 16)
        let intervalos = Coletor<ClosedRange<ContinuousClock.Instant>>()
        try await withThrowingTaskGroup(of: Void.self) { grupo in
            for _ in 0..<3 {
                grupo.addTask {
                    try await motor.noMotor(progresso: { _ in }) { job in
                        let inicio = ContinuousClock.now
                        try simular(job, passos: 4, esperaMs: 25)
                        intervalos.adicionar(inicio...ContinuousClock.now)
                    }
                }
            }
            try await grupo.waitForAll()
        }
        let ordenados = intervalos.todos.sorted { $0.lowerBound < $1.lowerBound }
        #expect(ordenados.count == 3)
        for (a, b) in zip(ordenados, ordenados.dropFirst()) { #expect(a.upperBound <= b.lowerBound, "dois jobs se sobrepuseram") }
    }
}
