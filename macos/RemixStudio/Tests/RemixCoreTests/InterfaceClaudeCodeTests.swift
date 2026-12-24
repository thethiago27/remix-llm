import Foundation
import Testing
@testable import RemixCore

// Tarefa 45.7: as regras das telas do Claude que não dependem do SwiftUI. Ajustes ▸ Qualidade ▸ Claude Code (modelo, esforço e caminho, gravados e
// copiados no job), o aviso da primeira sessão (só quando o Claude vai planejar), o estado do `claude` (caminho, versão e login, nunca o e-mail), o
// aviso de cobrança por uso e o provedor no resumo da sessão que o Diagnóstico mostra. A tela em si não é conferida por clique.

@Suite("Interface do Claude Code e Ajustes ▸ Qualidade ▸ Claude Code (45.7)")
struct InterfaceClaudeCodeTests {
    @Test("os ajustes do Claude nascem em Opus, sem esforço, sem caminho e sem o aviso confirmado; o JSON gravado volta igual e o de antes abre com os padrões")
    func padroes() throws {
        let padrao = AjustesDaQualidade()
        #expect(padrao.modeloClaude == .opus && padrao.esforcoClaude == nil && padrao.caminhoDoClaude.isEmpty && !padrao.claudeConfirmado)
        var mudado = padrao
        mudado.modeloClaude = .sonnet
        mudado.esforcoClaude = .xhigh
        mudado.caminhoDoClaude = "/opt/homebrew/bin/claude"
        mudado.confirmarClaude()
        let volta = try JSONDecoder().decode(AjustesDaQualidade.self, from: JSONEncoder().encode(mudado))
        #expect(volta == mudado)
        // um ajuste gravado antes da 45.7 (sem as chaves do Claude) abre com os padrões, e um valor desconhecido também
        let antigo = try JSONDecoder().decode(AjustesDaQualidade.self, from: Data(#"{"store": true, "orcamento_v2": null}"#.utf8))
        #expect(antigo.guardarNoServidor && antigo.modeloClaude == .opus && antigo.esforcoClaude == nil)
        let estranho = try JSONDecoder().decode(AjustesDaQualidade.self, from: Data(#"{"modelo_claude": "gpt", "esforco_claude": "enorme"}"#.utf8))
        #expect(estranho.modeloClaude == .opus && estranho.esforcoClaude == nil)
        // o e-mail nunca é um campo
        let json = try String(decoding: JSONEncoder().encode(mudado), as: UTF8.self)
        #expect(!json.contains("email") && !json.contains("token"))
    }

    @Test("o modelo do Claude: os apelidos, as versões do catálogo e qualquer ID claude-…; o que não é modelo não entra no argv")
    func modelos() throws {
        #expect(ModeloDoClaudeCode.apelidos.map(\.rawValue) == ["opus", "sonnet", "haiku", "fable"])
        for m in ModeloDoClaudeCode.apelidos + ModeloDoClaudeCode.versoes {
            #expect(ModeloDoClaudeCode(rawValue: m.rawValue) == m && m.estaNoCatalogo && m.rotulo != m.rawValue, "\(m.rawValue)")
        }
        #expect(ModeloDoClaudeCode.opus.rotulo == "Opus (mais recente)")
        #expect(ModeloDoClaudeCode(rawValue: "claude-opus-5-5")?.rotulo == "Opus 5.5")
        // um modelo lançado depois do app entra pelo ID, e a tela mostra o ID
        let novo = try #require(ModeloDoClaudeCode(rawValue: "claude-opus-9-1"))
        #expect(!novo.estaNoCatalogo && novo.rotulo == "claude-opus-9-1")
        for ruim in ["", "gpt-5", "Opus", "claude-", "claude--x", "claude-opus-", "claude-opus 5", "claude-Opus-5", "--model", "claude-opus\n", "claude-ópus"] {
            #expect(ModeloDoClaudeCode(rawValue: ruim) == nil, "\(ruim)")
        }
        // o ajuste grava o ID como texto, no formato de sempre, e ele chega ao --model do job
        var ajustes = AjustesDaQualidade()
        ajustes.modeloClaude = novo
        let dados = try JSONEncoder().encode(ajustes)
        #expect(String(decoding: dados, as: UTF8.self).contains(#""modelo_claude":"claude-opus-9-1""#))
        #expect(try JSONDecoder().decode(AjustesDaQualidade.self, from: dados) == ajustes)
        var opcoes = OpcoesDoJob()
        ajustes.aplicar(em: &opcoes)
        let raiz = URL(fileURLWithPath: "/tmp/s")
        let argv = ArgumentosDoClaudeCode.argv(modelo: opcoes.modeloClaude, esforco: nil, maxTurnos: 1, sistema: raiz, mcp: raiz)
        #expect(argv[4...5] == ["--model", "claude-opus-9-1"])
    }

    @Test("o job recebe o modelo, o esforço e o caminho do Claude; o caminho vazio ou em branco vira nulo")
    func aplicar() {
        var ajustes = AjustesDaQualidade()
        var opcoes = OpcoesDoJob()
        ajustes.aplicar(em: &opcoes)
        #expect(opcoes.modeloClaude == .opus && opcoes.esforcoClaude == nil && opcoes.caminhoDoClaude == nil)
        ajustes.modeloClaude = .fable
        ajustes.esforcoClaude = .max
        ajustes.caminhoDoClaude = "  /Users/x/.local/bin/claude \n"
        ajustes.aplicar(em: &opcoes)
        #expect(opcoes.modeloClaude == .fable && opcoes.esforcoClaude == .max && opcoes.caminhoDoClaude == "/Users/x/.local/bin/claude")
        ajustes.caminhoDoClaude = "   "
        ajustes.aplicar(em: &opcoes)
        #expect(opcoes.caminhoDoClaude == nil)
    }

    @Test("o aviso da primeira sessão aparece só quando o Claude vai planejar (completo ou só planejar, sem plano manual) e some depois do sim")
    func avisoDaPrimeiraSessao() {
        var ajustes = AjustesDaQualidade()
        var claude = OpcoesDoJob()
        claude.planejador = .claudeCode
        for acao in AcaoDoJob.allCases {
            #expect(ajustes.precisaDoAvisoDoClaude(acao, claude, versaoAtual: 1) == (acao == .completo || acao == .planejar), "ação \(acao)")
        }
        // "Renderizar" só planeja quando não há plano nenhum: nem no projeto, nem no pedido
        #expect(ajustes.precisaDoAvisoDoClaude(.renderizar, claude, versaoAtual: nil))
        var comVersao = claude
        comVersao.versaoDoPlano = 2
        #expect(!ajustes.precisaDoAvisoDoClaude(.renderizar, comVersao, versaoAtual: nil))
        var manual = claude
        manual.planoManual = ["justificativa": "à mão"]
        #expect(!ajustes.precisaDoAvisoDoClaude(.renderizar, manual, versaoAtual: nil))
        manual = claude
        manual.planoManual = ["justificativa": "à mão"]
        #expect(!ajustes.precisaDoAvisoDoClaude(.completo, manual, versaoAtual: nil), "com plano manual o Claude não é chamado")
        for outro in [TipoDePlanejador.gemini, .geminiV2, .regras, .automatico] {
            var o = OpcoesDoJob()
            o.planejador = outro
            #expect(!ajustes.precisaDoAvisoDoClaude(.completo, o, versaoAtual: nil), "planejador \(outro)")
        }
        ajustes.confirmarClaude()
        #expect(!ajustes.precisaDoAvisoDoClaude(.completo, claude, versaoAtual: nil) && ajustes.claudeConfirmado)
        #expect(AjustesDaQualidade.avisoDoClaude.contains("Anthropic") && AjustesDaQualidade.avisoDoClaude.contains("cota"))
        #expect(AjustesDaQualidade.audioNaoSeAplicaAoClaude.contains("Não se aplica ao Claude"))
    }

    // MARK: o estado do claude

    private static func login(_ json: String) throws -> LoginDoClaudeCode { try LoginDoClaudeCode.ler(json) }

    @Test("a linha do login diz a assinatura e o plano, ou que não há login, ou o método que não é o da assinatura (com o aviso de cobrança por uso); sem o e-mail")
    func linhaDoLogin() throws {
        let assinatura = SituacaoDoClaudeCode.lido(
            caminho: "/usr/local/bin/claude", versao: "2.1.337",
            login: try Self.login(#"{"loggedIn": true, "authMethod": "claude.ai", "email": "pessoa@exemplo.com", "orgName": "Org X", "subscriptionType": "max", "planTier": "max_5x"}"#))
        #expect(assinatura.pronto && assinatura.avisoDeCobranca == nil && assinatura.versao == "2.1.337" && assinatura.caminho == "/usr/local/bin/claude")
        #expect(assinatura.linhaDoLogin == "Conectado na conta do claude.ai (assinatura max, plano max_5x)")
        let semDetalhe = SituacaoDoClaudeCode.lido(caminho: "/c", versao: "2", login: try Self.login(#"{"loggedIn": true, "authMethod": "claude.ai"}"#))
        #expect(semDetalhe.pronto && semDetalhe.linhaDoLogin == "Conectado na conta do claude.ai")
        let chave = SituacaoDoClaudeCode.lido(caminho: "/c", versao: "2", login: try Self.login(#"{"loggedIn": true, "authMethod": "api_key", "email": "pessoa@exemplo.com"}"#))
        #expect(!chave.pronto && chave.linhaDoLogin.contains("api_key") && chave.avisoDeCobranca?.contains("cobrada por uso") == true)
        let sem = SituacaoDoClaudeCode.lido(caminho: "/c", versao: "2", login: try Self.login(#"{"loggedIn": false}"#))
        #expect(!sem.pronto && sem.linhaDoLogin.contains("claude auth login") && sem.avisoDeCobranca == nil)
        for s in [assinatura, chave, sem] {
            let texto = [s.linhaDoLogin, s.avisoDeCobranca ?? "", String(describing: s)].joined()
            #expect(!texto.contains("pessoa@exemplo.com") && !texto.contains("Org X"))
        }
        let ausente = SituacaoDoClaudeCode.naoEncontrado(procurados: ["/a/claude", "/b/claude"])
        #expect(!ausente.pronto && ausente.caminho == nil && ausente.versao == nil && ausente.procurados == ["/a/claude", "/b/claude"])
        let muda = SituacaoDoClaudeCode.semResposta(caminho: "/c", motivo: "saiu com o código 1")
        #expect(!muda.pronto && muda.caminho == "/c" && muda.linhaDoLogin.contains("saiu com o código 1"))
    }

    private static func claudeFalso(_ corpo: String) throws -> (URL, URL) {
        let pasta = FileManager.default.temporaryDirectory.appendingPathComponent("situacao-claude-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: pasta, withIntermediateDirectories: true)
        let url = pasta.appendingPathComponent("claude")
        try ("#!/bin/sh\n" + corpo).write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        return (url, pasta)
    }

    @Test("verificar acha o claude pelo caminho dos Ajustes, lê a versão e o login e devolve o motivo quando ele não responde ou não existe")
    func verificar() async throws {
        let (bom, pasta1) = try Self.claudeFalso("""
        case "$1" in
          --version) echo "2.1.337 (Claude Code)" ;;
          auth) echo '{"loggedIn": true, "authMethod": "claude.ai", "email": "pessoa@exemplo.com", "subscriptionType": "pro", "planTier": "pro"}' ;;
        esac
        """)
        let (quebrado, pasta2) = try Self.claudeFalso("echo 'sem versão'; exit 2\n")
        defer { for p in [pasta1, pasta2] { try? FileManager.default.removeItem(at: p) } }
        let ambiente = ["PATH": "/usr/bin:/bin"]
        let lido = await SituacaoDoClaudeCode.verificar(caminho: bom.path, ambiente: ambiente)
        #expect(lido.pronto && lido.versao == "2.1.337" && lido.caminho == bom.path)
        #expect(lido.linhaDoLogin == "Conectado na conta do claude.ai (assinatura pro, plano pro)")
        #expect(!String(describing: lido).contains("pessoa@exemplo.com"))
        let mudo = await SituacaoDoClaudeCode.verificar(caminho: quebrado.path, ambiente: ambiente)
        guard case .semResposta(let caminho, let motivo) = mudo else { Issue.record("esperava semResposta, veio \(mudo)"); return }
        #expect(caminho == quebrado.path && motivo.contains("2"))
    }

    // MARK: o Diagnóstico

    private func sessao(provedor: String? = nil) -> ResultadoDoPlanejamentoV2 {
        var consumo = ConsumoDoOrcamento(limites: .padrao)
        consumo.contarModelo()
        let plano: JSONValor = ["justificativa": "teste", "secoes": []]
        let registros = [EstadoDaSessaoV2.Registro(numero: 1, plano: plano, lint: [], verificacao: nil)]
        if let provedor {
            return ResultadoDoPlanejamentoV2(plano: plano, registro: 1, lint: [], verificacao: nil, skills: [], consumo: consumo, motivoDaParada: .verificado,
                                             jsonl: "", idsDasInteracoes: [], vereditosDeAudio: [], audioDesligado: PlanejadorClaudeCode.semAudio,
                                             registros: registros, provedor: provedor)
        }
        return ResultadoDoPlanejamentoV2(plano: plano, registro: 1, lint: [], verificacao: nil, skills: [], consumo: consumo, motivoDaParada: .verificado,
                                         jsonl: "", idsDasInteracoes: [], vereditosDeAudio: [], audioDesligado: nil, registros: registros)
    }

    @Test("o resumo da sessão traz o provedor: o Claude grava a chave e se lê de volta; o Gemini não grava, e o formato dele não muda")
    func provedorNoResumo() throws {
        let gemini = ResumoDaSessaoV2(sessao(), papel: .planejamento)
        let claude = ResumoDaSessaoV2(sessao(provedor: "claude-code"), papel: .revisao)
        #expect(gemini.provedor == "gemini" && gemini.nomeDoPlanejador == "Gemini v2")
        #expect(claude.provedor == "claude-code" && claude.nomeDoPlanejador == "Claude")
        let linhaDoGemini = EscritorJSON.escrever(gemini.paraDict(), indentacao: nil)
        let linhaDoClaude = EscritorJSON.escrever(claude.paraDict(), indentacao: nil)
        #expect(!linhaDoGemini.contains("provedor"), "o resumo do Gemini segue byte a byte como antes")
        #expect(try LeitorJSON.ler(linhaDoClaude)["provedor"] == "claude-code" && LeitorJSON.ler(linhaDoGemini)["provedor"] == nil)
        #expect(ResumoDaSessaoV2.ler(jsonl: linhaDoGemini + "\n" + linhaDoClaude + "\n") == [gemini, claude])
        #expect(claude.audioDesligado == PlanejadorClaudeCode.semAudio)
    }
}
