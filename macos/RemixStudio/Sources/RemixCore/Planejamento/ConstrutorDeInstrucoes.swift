import Foundation

// Inspirado em `MAFlowSkillBridge.InstructionBuilder` / `InstructionBuilder.Plan` e `MAFlow.MAFlowPromptBuilder` + `TokenEstimator`:
// monta um plano inspecionável das instruções de sistema do agente, separando preâmbulo de orquestração, modo de recursos,
// formato de seções e diretrizes de conversa/segurança com fallback `.embutido` (`shipped`) e override opcional.

/// Paradigma de orquestração (equivalente a `OrchestrationPreamble`).
public enum ModoDeOrquestracao: String, Sendable, Equatable {
    case reactSkillUnica = "react_skill_unica"
    case reactMultiSkill = "react_multi_skill"
    case estruturado = "estruturado"
}

/// Como os dados de análise/catálogo entram no prompt (`ResourceDataMode`).
public enum ModoDeRecursos: String, Sendable, Equatable {
    case embutido
    case viaFerramentas = "via_ferramentas"
}

/// Ordenação das seções de instrução (`InstructionsFormat`).
public enum FormatoDeInstrucoes: String, Sendable, Equatable {
    case apiPrimeiro = "api_primeiro"
    case prosaPrimeiro = "prosa_primeiro"
    case sequencial
}

/// Diretrizes de conversa e segurança com fallback `.embutido` (`ConversationGuidelines` / `SafetyGuidelines`).
public struct DiretrizesDoAgente: Sendable, Equatable {
    public let conversa: String?
    public let seguranca: String?
    public let emitirDiretrizesDeConversa: Bool
    public let emitirDiretrizesDeSeguranca: Bool

    public static let embutido = DiretrizesDoAgente(
        conversa: nil,
        seguranca: nil,
        emitirDiretrizesDeConversa: false,
        emitirDiretrizesDeSeguranca: false
    )

    public static let padraoAuditoria = DiretrizesDoAgente(
        conversa: "Nunca afirme ter registrado ou alterado o plano sem receber confirmação de `registrar_plano` neste turno. Se faltar dado, consulte as ferramentas antes de concluir.",
        seguranca: "Use apenas os nomes de ferramentas declarados e argumentos nos enums fechados; não invente seções, stems ou flags inexistentes.",
        emitirDiretrizesDeConversa: true,
        emitirDiretrizesDeSeguranca: true
    )

    public init(conversa: String?, seguranca: String?, emitirDiretrizesDeConversa: Bool, emitirDiretrizesDeSeguranca: Bool) {
        self.conversa = conversa
        self.seguranca = seguranca
        self.emitirDiretrizesDeConversa = emitirDiretrizesDeConversa
        self.emitirDiretrizesDeSeguranca = emitirDiretrizesDeSeguranca
    }
}

/// Estimador determinístico de tokens (`TokenEstimator`).
public enum EstimadorDeTokens {
    /// Estimativa conservadora compatível com textos em pt-BR + JSON (~4 caracteres/token).
    public static func estimar(_ texto: String) -> Int {
        guard !texto.isEmpty else { return 0 }
        return max(1, (texto.count + 3) / 4)
    }
}

/// Plano inspecionável de montagem de prompt (`InstructionBuilder.Plan`).
public struct PlanoDeInstrucoes: Sendable, Equatable {
    public struct Secao: Sendable, Equatable {
        public let id: String
        public let conteudo: String
        public var tokensEstimados: Int { EstimadorDeTokens.estimar(conteudo) }

        public init(id: String, conteudo: String) {
            self.id = id
            self.conteudo = conteudo
        }
    }

    public let orquestracao: ModoDeOrquestracao
    public let modoDeRecursos: ModoDeRecursos
    public let formato: FormatoDeInstrucoes
    public let secoes: [Secao]

    public var textoFinal: String {
        secoes.map(\.conteudo).filter { !$0.isEmpty }.joined(separator: "\n\n")
    }

    public var tokensEstimados: Int {
        EstimadorDeTokens.estimar(textoFinal)
    }
}

/// Construtor modular de instruções de sistema (`InstructionBuilder` + `MAFlowPromptBuilder`).
public struct ConstrutorDeInstrucoes: Sendable {
    public let orquestracao: ModoDeOrquestracao
    public let modoDeRecursos: ModoDeRecursos
    public let formato: FormatoDeInstrucoes
    public let diretrizes: DiretrizesDoAgente

    public init(orquestracao: ModoDeOrquestracao = .reactMultiSkill,
                modoDeRecursos: ModoDeRecursos = .viaFerramentas,
                formato: FormatoDeInstrucoes = .sequencial,
                diretrizes: DiretrizesDoAgente = .embutido) {
        self.orquestracao = orquestracao
        self.modoDeRecursos = modoDeRecursos
        self.formato = formato
        self.diretrizes = diretrizes
    }

    /// Monta o plano de instruções. Com `diretrizes == .embutido`, `skillPreCarregada == nil`, `contextoRAG == nil` e `deltaDeContexto == nil`,
    /// `textoFinal` é **byte a byte idêntico** a `Prompts.sistemaV2(orcamento:audio:catalogo:comBuscaRAG:)`.
    public func planejar(orcamento: OrcamentoV2, audio: Bool, catalogo: CatalogoDeSkills, comBuscaRAG: Bool = false,
                         comLetra: Bool = false, comSons: Bool = false,
                         skillPreCarregada: String? = nil, contextoRAG: String? = nil, deltaDeContexto: String? = nil) -> PlanoDeInstrucoes {
        let o = orcamento.limitado
        let linhaDoAudio = audio
            ? "\n- ouvir_previa(id_previa, compasso_inicial, compassos), experimental: um trecho mono de até \(TextoDoLint.numero(o.segundosPorTrecho)) s de uma "
                + "prévia feita com com_audio: true; no máximo \(o.trechosDeAudio) trechos. O que você disser do trecho vai para o registro e não decide nada."
            : ""
        let linhaDoRAG = comBuscaRAG
            ? "\n- buscar_conhecimento(consulta, tipo?, limite?): busca híbrida local (vetorial + BM25, offline) nas skills, evidências, exemplos, limiares e flags do motor; devolve trechos citados sem gastar o orçamento de carregar_skill."
            : ""
        let regras = Prompts.preencher(Prompts.modeloDoSistemaV2, [
            "skills": "\(o.skills)", "compassos_por_previa": "\(o.compassosPorPrevia)", "previas": "\(o.previas)", "verificacoes": "\(o.verificacoes)",
            "chamadas_de_modelo": "\(o.chamadasDeModelo)", "execucoes_de_ferramenta": "\(o.execucoesDeFerramenta)", "audio": linhaDoAudio, "rag": linhaDoRAG,
            "letra": Prompts.linhaDeLerLetra(comLetra), "sons": Prompts.linhaDeBuscarSons(comSons, buscasDeSons: o.buscasDeSons),
        ])
        let fluxo = ((try? catalogo.corpo(CatalogoDeSkills.nomeDoFluxo)) ?? "").trimmingCharacters(in: .newlines)
        let resumo = catalogo.resumoParaInstrucao()

        var secoes: [PlanoDeInstrucoes.Secao] = []
        switch formato {
        case .sequencial, .apiPrimeiro:
            if !regras.isEmpty { secoes.append(.init(id: "regras_e_ferramentas", conteudo: regras)) }
            if !fluxo.isEmpty { secoes.append(.init(id: "fluxo_do_produtor", conteudo: fluxo)) }
            if !resumo.isEmpty { secoes.append(.init(id: "catalogo_de_skills", conteudo: resumo)) }
        case .prosaPrimeiro:
            if !fluxo.isEmpty { secoes.append(.init(id: "fluxo_do_produtor", conteudo: fluxo)) }
            if !regras.isEmpty { secoes.append(.init(id: "regras_e_ferramentas", conteudo: regras)) }
            if !resumo.isEmpty { secoes.append(.init(id: "catalogo_de_skills", conteudo: resumo)) }
        }

        if let skillId = skillPreCarregada, let corpo = try? catalogo.corpo(skillId) {
            let limpo = corpo.trimmingCharacters(in: .newlines)
            if !limpo.isEmpty {
                secoes.append(.init(id: "skill_pre_carregada:\(skillId)", conteudo: "## Skill pré-carregada (\(skillId))\n\n\(limpo)"))
            }
        }
        if let rag = contextoRAG, !rag.isEmpty {
            secoes.append(.init(id: "contexto_rag", conteudo: rag))
        }
        if diretrizes.emitirDiretrizesDeConversa, let conv = diretrizes.conversa, !conv.isEmpty {
            secoes.append(.init(id: "diretrizes_conversa", conteudo: "## Diretrizes de resposta\n\(conv)"))
        }
        if diretrizes.emitirDiretrizesDeSeguranca, let seg = diretrizes.seguranca, !seg.isEmpty {
            secoes.append(.init(id: "diretrizes_seguranca", conteudo: "## Restrições de execução\n\(seg)"))
        }
        if let delta = deltaDeContexto, !delta.isEmpty {
            secoes.append(.init(id: "delta_de_contexto", conteudo: delta))
        }

        return PlanoDeInstrucoes(orquestracao: orquestracao, modoDeRecursos: modoDeRecursos, formato: formato, secoes: secoes)
    }
}
