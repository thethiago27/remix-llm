import Foundation
import Observation

/// O estado da tela A/B, sem SwiftUI: a tela só lê isto e chama estes métodos (nenhuma view chama o motor nem o disco direto). Fica no `RemixCore`
/// para ser testado sem interface.
@MainActor @Observable
public final class ControladorAB {
    public enum Fase: Equatable, Sendable {
        case inicio        // escolher uma sessão antiga ou montar uma nova
        case preparando    // renders, medições e igualação
        case ensaios       // respondendo
        case completa      // todos respondidos, falta revelar
        case revelada      // resumo estatístico
    }

    public private(set) var fase: Fase = .inicio
    public private(set) var sessoes: [SessaoAB] = []
    public private(set) var sessao: SessaoAB?
    public private(set) var progresso: Progresso?
    public private(set) var mensagemDeErro: String?
    public private(set) var resumo: ResumoAB?
    public private(set) var ausentes: Set<String> = []

    private let armazem: ArmazemAB
    private let motor: MotorNativo
    private var inicioDoEnsaio: Date?
    private var tarefaDePreparo: Task<Void, Never>?
    private let relogio: @Sendable () -> Date

    public init(armazem: ArmazemAB, motor: MotorNativo, relogio: @escaping @Sendable () -> Date = { Date() }) {
        self.armazem = armazem
        self.motor = motor
        self.relogio = relogio
    }

    public var pasta: URL? { sessao.map { armazem.pasta(de: $0.id) } }

    /// A visão cega do ensaio atual (o primeiro sem resposta). `nil` fora da fase de ensaios.
    public var ensaioAtual: EnsaioParaOuvinte? {
        guard fase == .ensaios, let sessao, let pasta, let proximo = sessao.proximoEnsaio else { return nil }
        return sessao.ensaioParaOuvinte(proximo.indice, pasta: pasta)
    }

    public var respondidos: Int { sessao?.respondidos ?? 0 }
    public var total: Int { sessao?.ensaios.count ?? 0 }

    // MARK: Ciclo da sessão

    public func recarregarSessoes() async {
        sessoes = await armazem.listar()
    }

    /// Começa o preparo em segundo plano; `cancelarPreparo()` o interrompe (o motor para e a pasta da sessão é apagada).
    public func iniciarPreparo(_ pedido: PedidoDeSessaoAB) {
        guard fase != .preparando else { return }
        tarefaDePreparo = Task { await preparar(pedido) }
    }

    public func cancelarPreparo() { tarefaDePreparo?.cancel() }

    /// Prepara uma sessão nova e entra nos ensaios. Em erro, volta ao início com a mensagem.
    public func preparar(_ pedido: PedidoDeSessaoAB) async {
        mensagemDeErro = nil
        fase = .preparando
        progresso = Progresso(fracao: 0, etapa: "Começando")
        let id = UUID()
        do {
            let novo = try await PreparoAB.preparar(pedido, motor: motor, pasta: armazem.pasta(de: id), id: id, criadaEm: relogio()) { [weak self] p in
                Task { @MainActor in self?.progresso = p }
            }
            try await armazem.salvar(novo)
            await entrar(novo)
        } catch is CancellationError {
            try? await armazem.apagar(id)
            fase = .inicio
        } catch {
            try? await armazem.apagar(id)  // não deixa pasta pela metade
            mensagemDeErro = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            fase = .inicio
        }
        progresso = nil
        await recarregarSessoes()
    }

    /// Abre uma sessão salva: continua no próximo ensaio sem resposta, ou no resumo se já foi revelada.
    public func abrir(_ id: UUID) async {
        mensagemDeErro = nil
        do { await entrar(try await armazem.carregar(id)) } catch {
            mensagemDeErro = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    public func voltarAoInicio() async {
        sessao = nil
        resumo = nil
        fase = .inicio
        await recarregarSessoes()
    }

    public func apagar(_ id: UUID) async {
        do { try await armazem.apagar(id) } catch { mensagemDeErro = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription }
        if sessao?.id == id { await voltarAoInicio() } else { await recarregarSessoes() }
    }

    private func entrar(_ s: SessaoAB) async {
        sessao = s
        ausentes = await armazem.estimulosAusentes(s)
        if s.revelada {
            calcularResumo()
            fase = .revelada
        } else {
            resumo = nil
            atualizarFase()
        }
    }

    private func atualizarFase() {
        guard let s = sessao else { fase = .inicio; return }
        fase = s.completa ? .completa : .ensaios
        inicioDoEnsaio = fase == .ensaios ? relogio() : nil
    }

    // MARK: Respostas

    /// Grava a resposta do ensaio atual (com o tempo gasto) e avança. A gravação em disco acontece antes de a tela avançar.
    public func responder(_ resposta: RespostaAB) async {
        guard fase == .ensaios, let s = sessao, let ensaio = s.proximoEnsaio else { return }
        var comTempo = resposta
        if let inicio = inicioDoEnsaio { comTempo.segundos = max(0, Int(relogio().timeIntervalSince(inicio).rounded())) }
        do {
            sessao = try await armazem.registrar(comTempo, noEnsaio: ensaio.indice, da: s.id)
            mensagemDeErro = nil
            atualizarFase()
        } catch {
            mensagemDeErro = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    /// Revela os rótulos e calcula o resumo. Só depois disso a origem de cada estímulo aparece.
    public func revelar() async {
        guard let s = sessao, fase == .completa || fase == .ensaios else { return }
        do {
            sessao = try await armazem.revelar(s.id)
            ausentes = await armazem.estimulosAusentes(sessao!)
            calcularResumo()
            fase = .revelada
        } catch {
            mensagemDeErro = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    private func calcularResumo() {
        guard let s = sessao, s.revelada else { return }
        resumo = resumir(s, ausentes: ausentes)
    }

    public func decidir(sintomaAlvo: Criterio, confirmadaPeloOuvinte: Bool) -> DecisaoDeCorrecao? {
        resumo.map { decidirCorrecao($0, sintomaAlvo: sintomaAlvo, confirmadaPeloOuvinte: confirmadaPeloOuvinte) }
    }
}
