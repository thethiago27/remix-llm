import Foundation

/// Os ajudantes de uma montagem: as vagas, o gasto comum e os resultados. Cada ajudante reserva o teto do papel dele ao nascer e devolve o que
/// não usou no fim, então a soma nunca passa do limite.
public actor EquipeDeAjudantes {
    enum Resultado: Sendable {
        case remix(RemixDoSet, motivo: String)
        case proposta(PropostaDeTransicoes, resumo: String)
        case critica([AchadoDoCritico], resumo: String, remontagem: Int)
        case falha(String)
        case cancelado
    }

    /// O que a sessão de um ajudante recebe da equipe.
    struct Contato: Sendable {
        let provedor: ProvedorDJ
        let orcamento: OrcamentoV2
        let aoChamarModelo: @Sendable () -> Void
        let aoInformar: @Sendable (String) -> Void
    }

    struct Entrega: Sendable {
        let retrato: RetratoDoAjudante
        let resultado: Resultado
    }

    private struct Membro {
        var retrato: RetratoDoAjudante
        let teto: Int
        let contador: Protegido<Int>
        let pares: Set<ParDeFaixas>
        var tarefa: Task<Void, Never>?
        var resultado: Resultado?
        var entregue = false
    }

    nonisolated let direcao: String
    private let provedor: ProvedorDJ
    private let limites: LimitesDosAjudantes
    private let orcamentoDoRemix: OrcamentoV2
    private let aoMudar: @Sendable (EstadoDosAjudantes) -> Void
    private var membros: [Membro] = []
    private var encerrada = false

    /// `orcamentoDoRemix`: o de Ajustes ▸ Qualidade, que vale por Remixador.
    public init(provedor: ProvedorDJ, limites: LimitesDosAjudantes = .padrao, orcamentoDoRemix: OrcamentoV2 = .padrao, direcao: String,
                aoMudar: @escaping @Sendable (EstadoDosAjudantes) -> Void = { _ in }) {
        self.provedor = provedor
        self.limites = limites.limitado
        self.orcamentoDoRemix = orcamentoDoRemix.limitado
        self.direcao = direcao.trimmingCharacters(in: .whitespacesAndNewlines)
        self.aoMudar = aoMudar
    }

    func orcamento(de papel: PapelDoAjudante) -> OrcamentoV2 {
        var o = orcamentoDoRemix
        switch papel {
        case .remixador: o.chamadasDeModelo = max(1, o.chamadasDeModelo)
        case .transicoes: o.chamadasDeModelo = 12
        case .critico: o.chamadasDeModelo = 8
        }
        o.execucoesDeFerramenta = max(40, o.execucoesDeFerramenta)
        return o
    }

    // MARK: Estado

    var retratos: [RetratoDoAjudante] {
        membros.map { m in
            var r = m.retrato
            r.chamadas = m.contador.mudar { $0 }
            return r
        }
    }

    var estado: EstadoDosAjudantes {
        let r = retratos
        return EstadoDosAjudantes(ajudantes: r, chamadas: r.reduce(0) { $0 + $1.chamadas }, limite: limites.chamadas)
    }

    var rodando: Int { membros.count { $0.resultado == nil } }
    var temResultadoNovo: Bool { membros.contains { $0.resultado != nil && !$0.entregue } }
    var vazia: Bool { membros.isEmpty }

    /// O gasto dos que terminaram mais o teto dos que ainda rodam.
    private var comprometido: Int { membros.reduce(0) { $0 + ($1.resultado == nil ? $1.teto : $1.contador.mudar { $0 }) } }

    /// Por que não dá para criar um ajudante deste papel agora; `nil` se dá.
    func impedimento(_ papel: PapelDoAjudante) -> String? {
        if encerrada { return "a sessão do set já terminou" }
        if rodando >= limites.simultaneos { return "já há \(rodando) ajudantes rodando, o máximo: espere um com wait_helpers" }
        return semSaldo(papel)
    }

    func semSaldo(_ papel: PapelDoAjudante) -> String? {
        let (teto, resta) = (orcamento(de: papel).chamadasDeModelo, limites.chamadas - comprometido)
        return teto <= resta ? nil : "o limite de chamadas dos ajudantes não comporta mais um \(papel.rawValue): restam \(max(0, resta)) e ele reserva \(teto)"
    }

    // MARK: Trabalho

    /// Cria o ajudante e volta sem esperar por ele.
    func criar(_ papel: PapelDoAjudante, tarefa: String, pares: Set<ParDeFaixas> = [],
               _ corpo: @escaping @Sendable (Contato) async throws -> Resultado) throws -> String {
        if let motivo = impedimento(papel) { throw AutoMixDomainError.invalidValue(motivo) }
        if membros.contains(where: { $0.resultado == nil && !$0.pares.isDisjoint(with: pares) }) {
            throw AutoMixDomainError.invalidValue("outro ajudante já está trabalhando numa dessas passagens")
        }
        let (id, orcamento, contador) = ("h\(membros.count + 1)", orcamento(de: papel), Protegido(0))
        membros.append(Membro(retrato: RetratoDoAjudante(id: id, papel: papel, tarefa: tarefa, estado: .rodando, etapa: "começando", chamadas: 0),
                              teto: orcamento.chamadasDeModelo, contador: contador, pares: pares))
        let contato = Contato(provedor: provedor, orcamento: orcamento, aoChamarModelo: { [weak self] in
            contador.mudar { $0 += 1 }
            Task { await self?.publicar() }
        }, aoInformar: { [weak self] texto in Task { await self?.informar(id, texto) } })
        membros[membros.count - 1].tarefa = Task {
            let resultado: Resultado
            do { resultado = try await corpo(contato) } catch {
                resultado = Task.isCancelled || error is CancellationError ? .cancelado : .falha(Pipeline.descrever(error))
            }
            self.terminar(id, resultado)
        }
        publicar()
        return id
    }

    private func informar(_ id: String, _ texto: String) {
        guard let i = membros.firstIndex(where: { $0.retrato.id == id }), membros[i].resultado == nil, membros[i].retrato.etapa != texto else { return }
        membros[i].retrato.etapa = texto
        publicar()
    }

    private func terminar(_ id: String, _ resultado: Resultado) {
        guard let i = membros.firstIndex(where: { $0.retrato.id == id }) else { return }
        membros[i].resultado = resultado
        membros[i].tarefa = nil
        switch resultado {
        case .falha(let motivo): (membros[i].retrato.estado, membros[i].retrato.etapa) = (.falhou, motivo)
        case .cancelado: (membros[i].retrato.estado, membros[i].retrato.etapa) = (.cancelado, "")
        default: (membros[i].retrato.estado, membros[i].retrato.etapa) = (.pronto, "")
        }
        publicar()
    }

    private func publicar() { aoMudar(estado) }

    /// Os resultados que o principal ainda não leu.
    func recolher() -> [Entrega] {
        membros.indices.compactMap { i in
            guard let r = membros[i].resultado, !membros[i].entregue else { return nil }
            membros[i].entregue = true
            var retrato = membros[i].retrato
            retrato.chamadas = membros[i].contador.mudar { $0 }
            return Entrega(retrato: retrato, resultado: r)
        }
    }

    func proposta(_ id: String) throws -> PropostaDeTransicoes {
        guard let m = membros.first(where: { $0.retrato.id == id }) else { throw AutoMixDomainError.invalidValue("não há ajudante \(id)") }
        guard m.retrato.estado != .aplicado else { throw AutoMixDomainError.invalidValue("a proposta de \(id) já foi aplicada") }
        guard case .proposta(let p, _)? = m.resultado else { throw AutoMixDomainError.invalidValue("\(id) não tem uma proposta pronta") }
        return p
    }

    func marcarAplicada(_ id: String) {
        guard let i = membros.firstIndex(where: { $0.retrato.id == id }) else { return }
        membros[i].retrato.estado = .aplicado
        publicar()
    }

    /// Cancela um ajudante e espera o fim dele. Falso se ele não estava rodando.
    @discardableResult
    public func cancelar(_ id: String) async -> Bool {
        guard let tarefa = membros.first(where: { $0.retrato.id == id })?.tarefa else { return false }
        tarefa.cancel()
        await tarefa.value
        return true
    }

    /// O fim da sessão do set: ninguém mais nasce, os que rodam são cancelados e o fim deles é esperado. Devolve as propostas que ficaram de fora.
    func encerrar() async -> [RetratoDoAjudante] {
        guard !encerrada else { return [] }
        encerrada = true
        let tarefas = membros.compactMap(\.tarefa)
        for t in tarefas { t.cancel() }
        for t in tarefas { await t.value }
        return membros.compactMap { m in
            if case .proposta(let p, _)? = m.resultado, m.retrato.estado != .aplicado, !p.passagens.isEmpty { m.retrato } else { nil }
        }
    }
}
