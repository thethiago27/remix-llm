import Foundation

// Tarefa 40.6 (Componente 7, Requisitos 24.2, 31.4, 43.1, 50.5 e 53.3): Ajustes ▸ Qualidade, guardado no UserDefaults como JSON e copiado nas
// opções de cada job. O `store` e o áudio experimental nascem desligados; o áudio só chega a um job depois de o usuário confirmar o aviso de
// privacidade, e os ids das interações guardadas no servidor ficam aqui para ele apagar.

public struct AjustesDaQualidade: Codable, Sendable, Equatable {
    /// O `store` do Gemini no planejador v2. O clássico segue com `store=false`: é a linha de base do A/B e não guarda os ids para apagar.
    public var guardarNoServidor = false
    public var orcamentoV2 = OrcamentoV2.padrao
    /// Os limites dos ajudantes da montagem do set.
    public var ajudantes = LimitesDosAjudantes.padrao
    /// O usuário pediu o áudio experimental; só vale com `audioConfirmado`.
    public var audioExperimental = false
    /// O usuário confirmou o aviso de privacidade (Requisito 50.3). Fica guardado: o aviso é pedido na primeira vez que o áudio é ligado.
    public var audioConfirmado = false
    /// Os ids das interações guardadas no servidor pelos jobs com o `store`, na ordem, para apagar em Ajustes ▸ Qualidade (Requisito 53.3).
    public var interacoesGuardadas: [String] = []
    /// O planejador Claude pelo Claude Code (tarefa 45.7): o modelo, o esforço (`nil` é o padrão do modelo) e o caminho do `claude` (vazio é
    /// detectar). Nada aqui é segredo: o login fica com o `claude`, que o app só consulta, sem o e-mail.
    public var modeloClaude = ModeloDoClaudeCode.opus
    public var esforcoClaude: EsforcoDoClaudeCode?
    public var caminhoDoClaude = ""
    /// O usuário confirmou o aviso da primeira sessão do Claude: a análise e o plano vão à Anthropic pela conta do Claude Code dele.
    public var claudeConfirmado = false
    /// O "sim" ao aviso do Claude no set, que cria remixes sozinho e gasta mais cota: à parte do aviso do remix.
    public var claudeNoSetConfirmado = false
    /// O planejador GPT pelo Codex: o modelo, o esforço, o caminho do `codex` (vazio é detectar) e o "sim" a cada aviso, como no Claude.
    public var modeloCodex = ModeloDoCodex.astra
    public var esforcoCodex = EsforcoDoCodex.high
    public var caminhoDoCodex = ""
    public var codexConfirmado = false
    public var codexNoSetConfirmado = false
    /// A Chave da Letra (feature da Letra, R9.1–9.3): com ela ligada, o planejador v2 recebe a letra da música. Nasce ligada; a transcrição é
    /// local e o único dado que sai do Mac é o texto da letra que vai ao planejador na nuvem.
    public var letraParaOPlanejador = true
    /// O planejador Meta (Muse Wonder + Muse Ember): modelo principal para planejamento, modelo da revisão pós-verificador e esforços.
    public var modeloMeta = CatalogoMeta.idPadraoPrincipal
    public var esforcoMeta: EsforcoMeta? = .high
    public var modeloRevisaoMeta = CatalogoMeta.idPadraoRevisao
    public var esforcoRevisaoMeta: EsforcoMeta? = .high
    /// As fontes de loops do Catálogo de Sons (a chave salva segue `timbres`).
    public var timbres = PreferenciaDeSons.padrao

    public static let chaveNosPadroes = "qualidade.ajustes"

    /// O prazo de retenção, explicado antes de ligar o `store` (Requisitos 24.2 e 53.3).
    public static let retencao = "Com o store ligado, o Google guarda cada interação no servidor por 55 dias no plano pago e 1 dia no gratuito. "
        + "O app envia só as entradas novas de cada chamada e anota os ids aqui, para você apagar. Vale para o planejador Gemini v2; "
        + "o clássico segue sem store, como linha de base do A/B."

    /// O aviso da primeira sessão do Claude (design do planejador Claude Code, seção 5.7).
    public static let avisoDoClaude = "Com o planejador Claude, o app abre o seu Claude Code (o `claude` instalado aqui) numa sessão isolada, só com as "
        + "ferramentas do app, e manda à Anthropic, pela sua conta do claude.ai, a análise da música, o pedido, o plano e, com a letra ligada em "
        + "Ajustes ▸ Qualidade, a letra da música. A sessão gasta a cota da sua "
        + "assinatura. O app não guarda o seu login nem lê o seu e-mail, e o Claude Code não carrega os seus hooks, comandos, skills nem servidores MCP."

    /// O aviso da primeira sessão do Codex.
    public static let avisoDoCodex = "Com o planejador GPT, o app abre o seu Codex (o `codex` instalado aqui) numa sessão isolada, sem terminal e sem "
        + "gravar arquivos, e manda à OpenAI, pela sua conta do ChatGPT, a análise da música, o pedido, o plano e, com a letra ligada em Ajustes ▸ "
        + "Qualidade, a letra da música. A sessão gasta a cota da sua assinatura. O app não guarda o seu login nem lê o seu e-mail. O Codex não carrega "
        + "os seus hooks, plugins, skills nem servidores MCP; só o seu `AGENTS.md` global vai junto, e o app manda o modelo ignorá-lo."

    /// O aviso de privacidade da Chave da Letra (feature da Letra, R9.6/9.7). A transcrição é local; só o texto sai.
    public static let avisoDaLetra = "Com a letra ligada, o planejador recebe a letra da música para guiar o arranjo. A transcrição roda no seu Mac "
        + "(nenhum áudio vai à rede): o único dado que sai é o texto da letra. O planejador Gemini v2 recebe a letra no pedido e pela ferramenta "
        + "`ler_letra`, com o store do Google valendo como nas outras entradas; o planejador Claude a recebe pela sua conta do Claude Code, na Anthropic, "
        + "e o GPT, pela sua conta do Codex, na OpenAI. "
        + "A letra não entra no plano nem no remix: ela só muda as escolhas do planejador. Desligue para o planejador seguir sem ela."

    /// O que o áudio experimental diz com o Claude escolhido.
    public static let audioNaoSeAplicaAoClaude = "Não se aplica ao Claude: o Claude não recebe áudio, só o Gemini v2 (ouvir_previa)."

    /// O que o áudio experimental diz com o Codex escolhido.
    public static let audioNaoSeAplicaAoCodex = "Não se aplica ao Codex: o app não manda áudio por ele, só pelo Gemini v2 (ouvir_previa)."

    /// O que o áudio experimental diz com o Meta escolhido.
    public static let audioNaoSeAplicaAoMeta = "Não se aplica ao Meta: o áudio inline em ferramentas é suportado apenas pelo Gemini v2 (ouvir_previa)."

    /// O aviso de privacidade do áudio experimental (Requisito 43.1).
    public static let avisoDoAudio = "Com o áudio ligado, o planejador Gemini v2 pode mandar ao Google trechos mono de até 15 s das prévias da música "
        + "que você está remixando, até o número de trechos do orçamento por sessão. O que o modelo disser do trecho só aparece no Diagnóstico: "
        + "nenhum portão, reparo ou aprovação depende disso."

    public init() {}

    /// Um campo que falta fica no padrão, para um ajuste gravado por uma versão anterior abrir.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        guardarNoServidor = try c.decodeIfPresent(Bool.self, forKey: .guardarNoServidor) ?? false
        orcamentoV2 = try c.decodeIfPresent(OrcamentoV2.self, forKey: .orcamentoV2) ?? .padrao
        ajudantes = try c.decodeIfPresent(LimitesDosAjudantes.self, forKey: .ajudantes) ?? .padrao
        audioExperimental = try c.decodeIfPresent(Bool.self, forKey: .audioExperimental) ?? false
        audioConfirmado = try c.decodeIfPresent(Bool.self, forKey: .audioConfirmado) ?? false
        interacoesGuardadas = try c.decodeIfPresent([String].self, forKey: .interacoesGuardadas) ?? []
        modeloClaude = (try c.decodeIfPresent(String.self, forKey: .modeloClaude)).flatMap(ModeloDoClaudeCode.init(rawValue:)) ?? .opus
        esforcoClaude = (try c.decodeIfPresent(String.self, forKey: .esforcoClaude)).flatMap(EsforcoDoClaudeCode.init(rawValue:))
        caminhoDoClaude = try c.decodeIfPresent(String.self, forKey: .caminhoDoClaude) ?? ""
        claudeConfirmado = try c.decodeIfPresent(Bool.self, forKey: .claudeConfirmado) ?? false
        claudeNoSetConfirmado = try c.decodeIfPresent(Bool.self, forKey: .claudeNoSetConfirmado) ?? false
        modeloCodex = (try c.decodeIfPresent(String.self, forKey: .modeloCodex)).flatMap(ModeloDoCodex.init(rawValue:)) ?? .astra
        esforcoCodex = (try c.decodeIfPresent(String.self, forKey: .esforcoCodex)).flatMap(EsforcoDoCodex.init(rawValue:)) ?? .high
        caminhoDoCodex = try c.decodeIfPresent(String.self, forKey: .caminhoDoCodex) ?? ""
        codexConfirmado = try c.decodeIfPresent(Bool.self, forKey: .codexConfirmado) ?? false
        codexNoSetConfirmado = try c.decodeIfPresent(Bool.self, forKey: .codexNoSetConfirmado) ?? false
        letraParaOPlanejador = try c.decodeIfPresent(Bool.self, forKey: .letraParaOPlanejador) ?? true
        modeloMeta = try c.decodeIfPresent(String.self, forKey: .modeloMeta) ?? CatalogoMeta.idPadraoPrincipal
        esforcoMeta = (try c.decodeIfPresent(String.self, forKey: .esforcoMeta)).flatMap(EsforcoMeta.init(rawValue:)) ?? .high
        modeloRevisaoMeta = try c.decodeIfPresent(String.self, forKey: .modeloRevisaoMeta) ?? CatalogoMeta.idPadraoRevisao
        esforcoRevisaoMeta = (try c.decodeIfPresent(String.self, forKey: .esforcoRevisaoMeta)).flatMap(EsforcoMeta.init(rawValue:)) ?? .high
        timbres = try c.decodeIfPresent(PreferenciaDeSons.self, forKey: .timbres) ?? .padrao
    }

    /// O áudio só vai a um job depois da confirmação.
    public var audioLigado: Bool { audioExperimental && audioConfirmado }

    /// Copia os ajustes nas opções de um job: o `store`, o orçamento dentro dos tetos e o áudio confirmado.
    public func aplicar(em opcoes: inout OpcoesDoJob) {
        opcoes.guardarNoServidor = guardarNoServidor
        opcoes.orcamentoV2 = orcamentoV2.limitado
        opcoes.audioExperimental = audioLigado
        opcoes.modeloClaude = modeloClaude
        opcoes.esforcoClaude = esforcoClaude
        let caminho = caminhoDoClaude.trimmingCharacters(in: .whitespacesAndNewlines)
        opcoes.caminhoDoClaude = caminho.isEmpty ? nil : caminho
        opcoes.modeloCodex = modeloCodex
        opcoes.esforcoCodex = esforcoCodex
        let codex = caminhoDoCodex.trimmingCharacters(in: .whitespacesAndNewlines)
        opcoes.caminhoDoCodex = codex.isEmpty ? nil : codex
        opcoes.letraParaOPlanejador = letraParaOPlanejador
        opcoes.modeloMeta = modeloMeta
        opcoes.esforcoMeta = esforcoMeta
        opcoes.modeloRevisaoMeta = modeloRevisaoMeta
        opcoes.esforcoRevisaoMeta = esforcoRevisaoMeta
        opcoes.timbres = timbres
    }

    /// Um job com o Claude escolhido e sem o aviso confirmado precisa mostrá-lo antes: só o planejamento chama o Claude. `versaoAtual`: a do
    /// projeto, porque "Renderizar" sem nenhum plano também planeja.
    public func precisaDoAvisoDoClaude(_ acao: AcaoDoJob, _ opcoes: OpcoesDoJob, versaoAtual: Int?) -> Bool {
        opcoes.planejador == .claudeCode && !claudeConfirmado && opcoes.planeja(acao, versaoAtual: versaoAtual)
    }

    /// O "sim" ao aviso da primeira sessão do Claude.
    public mutating func confirmarClaude() { claudeConfirmado = true }

    /// O "sim" ao aviso do set, que inclui o do remix.
    public mutating func confirmarClaudeNoSet() {
        claudeConfirmado = true
        claudeNoSetConfirmado = true
    }

    /// O mesmo para o Codex.
    public func precisaDoAvisoDoCodex(_ acao: AcaoDoJob, _ opcoes: OpcoesDoJob, versaoAtual: Int?) -> Bool {
        opcoes.planejador == .codex && !codexConfirmado && opcoes.planeja(acao, versaoAtual: versaoAtual)
    }

    public mutating func confirmarCodex() { codexConfirmado = true }

    public mutating func confirmarCodexNoSet() {
        codexConfirmado = true
        codexNoSetConfirmado = true
    }

    /// O usuário mexeu na chave do áudio. Devolve verdadeiro quando é preciso mostrar o aviso antes (ligar sem confirmação): o áudio fica
    /// desligado até `confirmarAudio()`.
    public mutating func pedirAudio(_ ligar: Bool) -> Bool {
        guard ligar else {
            audioExperimental = false
            return false
        }
        guard audioConfirmado else { return true }
        audioExperimental = true
        return false
    }

    /// O "sim" ao aviso de privacidade: liga o áudio e guarda a confirmação.
    public mutating func confirmarAudio() {
        audioConfirmado = true
        audioExperimental = true
    }

    /// Anota os ids das interações guardadas por um job (a sessão e a revisão do v2), na ordem e sem repetir.
    public mutating func guardarInteracoes(de resultado: ResultadoDoJob) {
        for id in (resultado.sessaoV2?.idsDasInteracoes ?? []) + (resultado.revisaoV2?.idsDasInteracoes ?? [])
        where !id.isEmpty && !interacoesGuardadas.contains(id) {
            interacoesGuardadas.append(id)
        }
    }

    public mutating func esquecer(interacao id: String) { interacoesGuardadas.removeAll { $0 == id } }

    /// O que fazer com um id depois do pedido de exclusão (`DELETE /v1beta/interactions/{id}`): ele sai da lista quando a interação foi apagada
    /// e quando o servidor já não a tem (404, o prazo de retenção passou); com outro erro, fica, e a mensagem diz o erro.
    public static func resultadoDaExclusao(_ id: String, erro: (any Error)?) -> (sai: Bool, mensagem: String) {
        guard let erro else { return (true, "Interação \(id) apagada no servidor.") }
        if case .http(404, _)? = erro as? ErroGemini {
            return (true, "A interação \(id) já não estava no servidor (o prazo de retenção pode ter passado); saiu da lista.")
        }
        return (false, "A interação \(id) não foi apagada: \(Pipeline.descrever(erro))")
    }

    /// Os ajustes gravados; sem gravação, ou com um JSON ilegível, os padrões (tudo desligado).
    public static func ler(_ padroes: UserDefaults = .standard) -> AjustesDaQualidade {
        guard let dados = padroes.data(forKey: chaveNosPadroes), let lidos = try? JSONDecoder().decode(AjustesDaQualidade.self, from: dados) else {
            return AjustesDaQualidade()
        }
        return lidos
    }

    public func gravar(_ padroes: UserDefaults = .standard) {
        guard let dados = try? JSONEncoder().encode(self) else { return }
        padroes.set(dados, forKey: Self.chaveNosPadroes)
    }

    enum CodingKeys: String, CodingKey {
        case guardarNoServidor = "store"
        case orcamentoV2 = "orcamento_v2"
        case ajudantes
        case audioExperimental = "audio_experimental"
        case audioConfirmado = "audio_confirmado"
        case interacoesGuardadas = "interacoes_guardadas"
        case modeloClaude = "modelo_claude"
        case esforcoClaude = "esforco_claude"
        case caminhoDoClaude = "caminho_do_claude"
        case claudeConfirmado = "claude_confirmado"
        case claudeNoSetConfirmado = "claude_no_set_confirmado"
        case modeloCodex = "modelo_codex"
        case esforcoCodex = "esforco_codex"
        case caminhoDoCodex = "caminho_do_codex"
        case codexConfirmado = "codex_confirmado"
        case codexNoSetConfirmado = "codex_no_set_confirmado"
        case letraParaOPlanejador = "letra_para_o_planejador"
        case modeloMeta = "modelo_meta"
        case esforcoMeta = "esforco_meta"
        case modeloRevisaoMeta = "modelo_revisao_meta"
        case esforcoRevisaoMeta = "esforco_revisao_meta"
        case timbres = "timbres"
    }
}
