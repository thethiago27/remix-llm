import Foundation
import Testing
@testable import RemixCore

// Tarefa 40.1 (Componente 11, Requisitos 38.2 e 40.6): a instrução de sistema do v2. A descrição do formato do PROMPT_SISTEMA sem as receitas de
// estilo, as regras das ferramentas e do orçamento, e o corpo do fluxo-do-produtor e o resumo do catálogo em bytes estáveis.

/// As linhas de "Como o plano funciona" do PROMPT_SISTEMA que a v2 reescreve para tirar o que é receita de estilo: o 808 "costuma seguir o kick"
/// (o L-KICK-808 aponta isso), o swing de gênero e o voicing 7 por gênero. A v2 tem uma linha com o mesmo começo, sem o pedaço de gênero.
private let linhasRevistas: [(comeco: String, tirado: String)] = [
    ("- O baixo tem três timbres:", "costuma seguir o kick"),
    ("- \"swing\" (0 a 0.4)", "UK garage"),
    ("- \"sintes\" são camadas", "deep house"),
]

@Suite("Instrução de sistema do v2 (40.1)")
struct PromptSistemaV2Tests {
    @Test("os mesmos bytes para o mesmo bundle e orçamento; o corpo do fluxo-do-produtor e o resumo do catálogo entram como estão")
    func bytesEstaveis() throws {
        let catalogo = try CatalogoDeSkills.carregarDoBundle()
        let a = Prompts.sistemaV2(orcamento: .padrao, audio: false, catalogo: catalogo)
        let b = Prompts.sistemaV2(orcamento: .padrao, audio: false, catalogo: try CatalogoDeSkills.carregarDoBundle())
        #expect(Data(a.utf8) == Data(b.utf8))
        #expect(a.contains(try catalogo.corpo(CatalogoDeSkills.nomeDoFluxo).trimmingCharacters(in: .newlines)))
        #expect(a.hasSuffix(catalogo.resumoParaInstrucao()))
        for marcador in ["{skills}", "{previas}", "{verificacoes}", "{chamadas_de_modelo}", "{execucoes_de_ferramenta}", "{compassos_por_previa}", "{audio}"] {
            #expect(!a.contains(marcador), "\(marcador) ficou sem trocar")
        }
        print("PROMPT V2: \(OrcamentoDeSkills.estimarTokens(a)) tokens estimados (\(a.unicodeScalars.count) caracteres)")
    }

    @Test("o orçamento entra com os números dele; o áudio experimental acrescenta só a linha de ouvir_previa")
    func orcamentoEAudio() throws {
        let catalogo = try CatalogoDeSkills.carregarDoBundle()
        let padrao = Prompts.sistemaV2(orcamento: .padrao, audio: false, catalogo: catalogo)
        #expect(padrao.contains("no máximo 8 carregamentos") && padrao.contains("até 32 compassos") && padrao.contains("no máximo 4 prévias"))
        #expect(padrao.contains("no máximo 2 verificações") && padrao.contains("16 respostas suas e 40 chamadas de ferramenta"))
        #expect(!padrao.contains("ouvir_previa"))
        var outro = OrcamentoV2.padrao
        outro.previas = 2
        outro.compassosPorPrevia = 64  // o teto do design é 32
        let comOutro = Prompts.sistemaV2(orcamento: outro, audio: false, catalogo: catalogo)
        #expect(comOutro.contains("no máximo 2 prévias") && comOutro.contains("até 32 compassos") && comOutro != padrao)
        let comAudio = Prompts.sistemaV2(orcamento: .padrao, audio: true, catalogo: catalogo)
        #expect(comAudio.contains("ouvir_previa(id_previa, compasso_inicial, compassos), experimental: um trecho mono de até 15 s"))
        #expect(comAudio.contains("no máximo 3 trechos") && comAudio.replacingOccurrences(of: comAudio.linhaQueComeca("- ouvir_previa") + "\n", with: "") == padrao)
    }

    @Test("a descrição do formato do PROMPT_SISTEMA está lá, sem as receitas de estilo e sem o fluxo de ferramentas do clássico")
    func formatoSemReceitas() throws {
        let v2 = Prompts.texto("PROMPT_SISTEMA_V2")
        let classico = Prompts.sistema
        guard let inicio = classico.range(of: "Como o plano funciona:"), let fim = classico.range(of: "Boas práticas:") else {
            Issue.record("PROMPT_SISTEMA sem as seções")
            return
        }
        var dentroDaReceita = false
        for linha in classico[inicio.upperBound..<fim.lowerBound].split(separator: "\n").map(String.init) where !linha.isEmpty {
            if linha.hasPrefix("- Receitas de estilo") { dentroDaReceita = true; continue }
            if dentroDaReceita, linha.hasPrefix("  *") { continue }
            dentroDaReceita = false
            if linha.hasPrefix("- Funk brasileiro") { continue }
            if let revista = linhasRevistas.first(where: { linha.hasPrefix($0.comeco) }) {
                let nova = v2.linhaQueComeca(revista.comeco)
                #expect(!nova.isEmpty && !nova.contains(revista.tirado), "\(revista.comeco)")
            } else {
                #expect(v2.contains(linha), "falta no v2: \(linha)")
            }
        }
        for receita in ["na linha do Alok", "na linha do Calvin Harris", "na linha do David Guetta", "Funk brasileiro (kit", "Receitas de estilo",
                        "Arranjos clássicos de pista", "Fluxo obrigatório de ferramentas"] {
            #expect(!v2.contains(receita), "\(receita)")
        }
        for ferramenta in ["obter_schema_plano", "carregar_skill", "inspecionar_analise", "lint_musical", "previa_secoes", "registrar_plano", "verificar_plano"] {
            #expect(v2.contains("\(ferramenta)("), "\(ferramenta)")
        }
    }

    @Test("os pedidos de planejar e revisar do v2 levam o pedido, o resumo da análise, as flags e, na revisão, o plano e o relatório do verificador")
    func pedidos() throws {
        let analise = try PlanosDeLint.analise()
        let resumo = EscritorJSON.escrever(resumoParaLLM(analise, stems: ["vocals"]))
        let planejar = Prompts.planejarV2(analise: analise, pedido: "funk 130", stems: ["vocals"], flags: ["F-GRAVE-DUCK"])
        #expect(planejar.contains("Pedido do usuário: funk 130") && planejar.contains(resumo) && planejar.contains("Flags do motor neste job: F-GRAVE-DUCK."))
        #expect(Prompts.planejarV2(analise: analise, pedido: "", stems: nil, flags: []).contains(Prompts.pedidoPadrao))
        let relatorio: JSONValor = ["aprovado": false, "portoes": []]
        let revisar = Prompts.revisarV2(analise: analise, pedido: "funk", planoAtual: PlanosDeLint.base, relatorio: relatorio, stems: nil, flags: [])
        #expect(revisar.contains(EscritorJSON.escrever(PlanosDeLint.base)) && revisar.contains(EscritorJSON.escrever(relatorio)) && revisar.contains("nenhuma"))
    }
}

private extension String {
    /// A linha inteira que começa com `comeco` (vazia se não há).
    func linhaQueComeca(_ comeco: String) -> String {
        split(separator: "\n", omittingEmptySubsequences: false).first { $0.hasPrefix(comeco) }.map(String.init) ?? ""
    }
}
