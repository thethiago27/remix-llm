import Foundation
import Testing
@testable import RemixCore

// Tarefa 39.3 (Componente 11, Requisitos 39.1, 39.2, 39.4, 53.4 e 53.5): as ferramentas locais do v2 sobre a análise sintética e o bundle real
// de skills: o formato de cada saída, as recusas com o formato esperado (sem lançar erro) e o orçamento de skills.

struct SessaoDeFerramentas {
    let ferramentas: FerramentasV2
    let contexto: ContextoDaSessaoV2
    var estado = EstadoDaSessaoV2()
    var consumo: ConsumoDoOrcamento
    private var numero = 0

    init(ferramentas: FerramentasV2, contexto: ContextoDaSessaoV2, orcamento: OrcamentoV2 = .padrao) {
        self.ferramentas = ferramentas
        self.contexto = contexto
        consumo = ConsumoDoOrcamento(limites: orcamento)
    }

    mutating func chamar(_ nome: String, _ argumentos: JSONValor = [:]) async throws -> ResultadoDeFerramenta {
        numero += 1
        return try await ferramentas.executar(ChamadaDeFuncao(id: "c\(numero)", nome: nome, argumentos: argumentos), contexto: contexto,
                                              estado: &estado, orcamento: &consumo)
    }
}

enum BancadaDeFerramentas {
    static func contexto(detalhes: DetalhesDaAnalise? = nil, flags: Set<FlagDoMotor.ID> = []) throws -> ContextoDaSessaoV2 {
        ContextoDaSessaoV2(analise: try PlanosDeLint.analise(), detalhes: detalhes, stems: ["vocals", "drums", "bass", "other"], flags: flags,
                           limiares: try Limiares.doBundle())
    }

    static func json(_ texto: String) throws -> JSONValor { try LeitorJSON.ler(texto) }

    static func textoDoPlano(_ plano: JSONValor) -> JSONValor { .texto(EscritorJSON.escrever(plano, indentacao: nil)) }
}

private func locais() throws -> FerramentasV2 { FerramentasV2(skills: try CatalogoDeSkills.carregarDoBundle()) }

@Suite("Ferramentas locais do v2 (39.3)")
struct FerramentasLocaisTests {
    @Test("declarações: as 5 ferramentas locais, com o enum das skills, dos aspectos e das seções da análise")
    func declaracoes() throws {
        let analise = try PlanosDeLint.analise()
        let catalogo = try CatalogoDeSkills.carregarDoBundle()
        let d = try locais().declaracoes(flags: [], analise: analise)
        #expect(d.map(\.nome) == FerramentasV2.nomesLocais)
        #expect(d.allSatisfy { !$0.descricao.isEmpty })
        let carregar = try #require(d.first { $0.nome == "carregar_skill" }?.parametros)
        #expect(carregar["properties"]?["nome"]?["enum"] == .textos(catalogo.skills.map(\.id)))
        let inspecionar = try #require(d.first { $0.nome == "inspecionar_analise" }?.parametros)
        #expect(inspecionar["properties"]?["aspecto"]?["enum"] == .textos(["secoes", "frases_vocais", "harmonia", "confianca", "esticamento"]))
        #expect(inspecionar["properties"]?["secoes"]?["items"]?["enum"] == .textos(analise.secoes.map(\.id)))
        #expect(d.first { $0.nome == "obter_schema_plano" }?.parametros == nil)
    }

    @Test("obter_schema_plano: o schema do formato 2, com grave e breque só com as flags que os honram")
    func schema() async throws {
        var semFlags = SessaoDeFerramentas(ferramentas: try locais(), contexto: try BancadaDeFerramentas.contexto())
        let r = try await semFlags.chamar("obter_schema_plano")
        #expect(r.aceita)
        let schema = try BancadaDeFerramentas.json(r.texto)
        #expect(schema["properties"]?["formato"]?["enum"] == [2])
        #expect(schema["properties"]?["secoes"]?["items"]?["properties"]?["grave"] == nil)
        #expect(schema["properties"]?["secoes"]?["items"]?["properties"]?["breque"] == nil)
        #expect(schema["properties"]?["bpm"]?["maximum"] != nil)
        var comFlags = SessaoDeFerramentas(ferramentas: try locais(), contexto: try BancadaDeFerramentas.contexto(flags: ["F-GRAVE-DUCK", "F-BREQUE-COM-CAUDA"]))
        let comCampos = try BancadaDeFerramentas.json(try await comFlags.chamar("obter_schema_plano").texto)
        #expect(comCampos["properties"]?["secoes"]?["items"]?["properties"]?["grave"]?["properties"]?["dono"]?["enum"]
                == .textos(["kick", "808", "baixo", "compartilhado"]))
        #expect(comCampos["properties"]?["secoes"]?["items"]?["properties"]?["breque"]?["properties"]?["tempos"]?["enum"] == [1, 2, 4])
        let recusa = try await semFlags.chamar("obter_schema_plano", ["x": 1])
        #expect(!recusa.aceita && recusa.texto.contains("não aceita 'x'"))
    }

    @Test("carregar_skill: corpo e referência byte a byte, aviso de já carregada, a lista do que existe e o orçamento de skills")
    func carregarSkill() async throws {
        let catalogo = try CatalogoDeSkills.carregarDoBundle()
        var s = SessaoDeFerramentas(ferramentas: try locais(), contexto: try BancadaDeFerramentas.contexto())
        let r = try await s.chamar("carregar_skill", ["nome": "tensao-e-drop"])
        let json = try BancadaDeFerramentas.json(r.texto)
        let skill = try #require(catalogo.skills.first { $0.id == "tensao-e-drop" })
        #expect(r.aceita && json["nome"] == "tensao-e-drop" && json["versao"] == .texto(skill.versao))
        #expect(json["conteudo"] == .texto(try catalogo.corpo("tensao-e-drop")))
        #expect(s.consumo.skills == 1)
        let deNovo = try await s.chamar("carregar_skill", ["nome": "tensao-e-drop"])
        #expect(!deNovo.aceita && deNovo.texto.contains("já foi carregada") && s.consumo.skills == 1 && s.consumo.execucoesDeFerramenta == 2)
        let ref = try await s.chamar("carregar_skill", ["nome": "tensao-e-drop", "referencia": "references/evidencias.md"])
        #expect(try BancadaDeFerramentas.json(ref.texto)["conteudo"] == .texto(try catalogo.corpo("tensao-e-drop", referencia: "references/evidencias.md")))
        #expect(s.consumo.skills == 2)
        let desconhecida = try await s.chamar("carregar_skill", ["nome": "xyz"])
        #expect(!desconhecida.aceita && desconhecida.texto.contains("Skills disponíveis") && desconhecida.texto.contains("tensao-e-drop"))
        let semReferencia = try await s.chamar("carregar_skill", ["nome": "tensao-e-drop", "referencia": "references/nada.md"])
        #expect(!semReferencia.aceita && semReferencia.texto.contains("Referências:"))
        let fluxo = try await s.chamar("carregar_skill", ["nome": "fluxo-do-produtor"])
        #expect(!fluxo.aceita && fluxo.texto.contains("instrução de sistema"))
        let semNome = try await s.chamar("carregar_skill", [:])
        #expect(!semNome.aceita && semNome.texto.contains("Formato"))
        #expect(s.consumo.skills == 2 && s.estado.skillsUsadas.map(\.nome) == ["tensao-e-drop"])
        #expect(s.estado.skillsUsadas.first?.hash == skill.sha256)
        // com o orçamento de uma skill só, a segunda é recusada com o motivo e conta como execução
        var curto = OrcamentoV2.padrao
        curto.skills = 1
        var t = SessaoDeFerramentas(ferramentas: try locais(), contexto: try BancadaDeFerramentas.contexto(), orcamento: curto)
        _ = try await t.chamar("carregar_skill", ["nome": "tensao-e-drop"])
        let segunda = try await t.chamar("carregar_skill", ["nome": "forma-e-fraseado"])
        #expect(!segunda.aceita && segunda.texto.contains("orçamento de skills esgotado") && t.consumo.skills == 1 && t.consumo.execucoesDeFerramenta == 2)
    }

    @Test("inspecionar_analise: os 5 aspectos em JSON, com e sem detalhes, e as recusas de aspecto, seção e bpm_alvo")
    func inspecionar() async throws {
        let analise = try PlanosDeLint.analise()
        var s = SessaoDeFerramentas(ferramentas: try locais(), contexto: try BancadaDeFerramentas.contexto())
        let secoes = try BancadaDeFerramentas.json(try await s.chamar("inspecionar_analise", ["aspecto": "secoes"]).texto)
        #expect(secoes["secoes"]?.lista?.count == analise.secoes.count)
        let s2 = try BancadaDeFerramentas.json(try await s.chamar("inspecionar_analise", ["aspecto": "secoes", "secoes": ["S2", "S6"]]).texto)
        #expect(s2["secoes"]?.lista?.count == 2)
        #expect(s2["secoes"]?.lista?.first?["frases_de_4_compassos"] == [[8, 11], [12, 15], [16, 19], [20, 23]])
        #expect(s2["secoes"]?.lista?.first?["multiplo_de_8"] == true && s2["secoes"]?.lista?.last?["multiplo_de_8"] == false)
        let ruim = try await s.chamar("inspecionar_analise", ["aspecto": "outro"])
        #expect(!ruim.aceita && ruim.texto.contains("secoes, frases_vocais, harmonia, confianca, esticamento"))
        let secaoRuim = try await s.chamar("inspecionar_analise", ["aspecto": "harmonia", "secoes": ["S9"]])
        #expect(!secaoRuim.aceita && secaoRuim.texto.contains("S1, S2, S3, S4, S5, S6"))
        let semBPM = try await s.chamar("inspecionar_analise", ["aspecto": "esticamento"])
        #expect(!semBPM.aceita && semBPM.texto.contains("bpm_alvo"))
        let bpmFora = try await s.chamar("inspecionar_analise", ["aspecto": "secoes", "bpm_alvo": 120])
        #expect(!bpmFora.aceita && bpmFora.texto.contains("bpm_alvo"))
        let estica = try BancadaDeFerramentas.json(try await s.chamar("inspecionar_analise", ["aspecto": "esticamento", "bpm_alvo": 140]).texto)
        let s3 = try #require(estica["secoes"]?.lista?.first { $0["id"] == "S3" })
        #expect(s3["na_faixa"] == false && (s3["razao"].flatMap(\.comoDoublePython) ?? 0) > 1.18)
        #expect(estica["faixa_confortavel"] == [0.9, 1.12])
        let harmonia = try BancadaDeFerramentas.json(try await s.chamar("inspecionar_analise", ["aspecto": "harmonia", "secoes": ["S3"]]).texto)
        #expect(harmonia["compassos"]?.lista?.count == 8)
        #expect(harmonia["compassos"]?.lista?.first?["acorde"] == .texto(analise.nomeDoAcorde(24)))
        let confianca = try BancadaDeFerramentas.json(try await s.chamar("inspecionar_analise", ["aspecto": "confianca"]).texto)
        #expect(confianca["detalhes"] == "indisponíveis" && confianca["tom"]?["analise"] == .texto(analise.tonalidade.nome))
        // com detalhes: a margem do tom, os blocos sem trava e a confiança do baixo
        var d = DetalhesSinteticos()
        d.margem = 0.006
        d.contraste = { $0 == 24 ? 1.3 : 6.0 }
        d.confianca = { $0 == 25 ? 0.2 : 1.0 }
        d.frasesVocais = [["secao": "S3", "frases": [["inicio": [24, 0.5], "fim": [27, 2.0]]], "pausas": [["inicio": [27, 2.0], "fim": [27, 3.0]]]]]
        var comDetalhes = SessaoDeFerramentas(ferramentas: try locais(), contexto: try BancadaDeFerramentas.contexto(detalhes: try d.detalhes(para: analise)))
        let c = try BancadaDeFerramentas.json(try await comDetalhes.chamar("inspecionar_analise", ["aspecto": "confianca"]).texto)
        #expect(c["tom"]?["margem"] == 0.006 && c["grade"]?["blocos_sem_trava"] == [[24, 31]])
        let h = try BancadaDeFerramentas.json(try await comDetalhes.chamar("inspecionar_analise", ["aspecto": "harmonia", "secoes": ["S3"]]).texto)
        #expect(h["compassos"]?.lista?.dropFirst().first?["confianca_do_baixo"] == 0.2)
        let f = try BancadaDeFerramentas.json(try await comDetalhes.chamar("inspecionar_analise", ["aspecto": "frases_vocais", "secoes": ["S3"]]).texto)
        #expect(f["secoes"]?.lista?.first?["frases"]?.lista?.count == 1 && f["secoes"]?.lista?.first?["pausas"]?.lista?.count == 1)
        for linha in s.estado.linhas + comDetalhes.estado.linhas {
            let texto = EscritorJSON.escrever(linha, indentacao: nil)
            #expect(!texto.contains("/Users") && !texto.contains(".wav"))
        }
    }

    @Test("lint_musical: os achados do Modelo 11 em JSON, os erros de validação de um plano inválido e o JSON malformado")
    func lint() async throws {
        var s = SessaoDeFerramentas(ferramentas: try locais(), contexto: try BancadaDeFerramentas.contexto())
        let limpo = try BancadaDeFerramentas.json(try await s.chamar("lint_musical", ["plano_json": BancadaDeFerramentas.textoDoPlano(PlanosDeLint.base)]).texto)
        #expect(limpo["resumo"] == ["forte": 0, "aviso": 0, "sugestao": 0] && limpo["achados"] == [])
        let doze = PlanosDeLint.mudando(PlanosDeLint.base, secao: 3, "compassos", 12)
        let comAchado = try BancadaDeFerramentas.json(try await s.chamar("lint_musical", ["plano": doze]).texto)
        #expect(comAchado["achados"]?.lista?.first?["regra"] == "L-FRASE-8" && comAchado["achados"]?.lista?.first?["skill"] == "forma-e-fraseado#frases-de-8-compassos")
        let invalido = try BancadaDeFerramentas.json(try await s.chamar("lint_musical", ["plano_json": BancadaDeFerramentas.textoDoPlano(PlanosDeLint.mudando(PlanosDeLint.base, "bpm", 500))]).texto)
        #expect(invalido["achados"] == [] && (invalido["erros_de_validacao"]?.lista?.isEmpty == false))
        let malformado = try await s.chamar("lint_musical", ["plano_json": "{\"bpm\": "])
        #expect(!malformado.aceita && malformado.texto.contains("JSON malformado"))
        #expect(s.estado.registros.isEmpty)
    }

    @Test("registrar_plano: só ele registra; inválido devolve os erros e não registra; válido devolve os avisos e o resumo do lint")
    func registrar() async throws {
        var s = SessaoDeFerramentas(ferramentas: try locais(), contexto: try BancadaDeFerramentas.contexto())
        let invalido = try await s.chamar("registrar_plano", ["plano_json": BancadaDeFerramentas.textoDoPlano(PlanosDeLint.mudando(PlanosDeLint.base, "bpm", 500))])
        #expect(!invalido.aceita && invalido.texto.hasPrefix("ERROS DE VALIDAÇÃO") && s.estado.registros.isEmpty && !s.estado.ultimosErros.isEmpty)
        let doze = PlanosDeLint.mudando(PlanosDeLint.base, secao: 3, "compassos", 12)
        let r = try BancadaDeFerramentas.json(try await s.chamar("registrar_plano", ["plano_json": BancadaDeFerramentas.textoDoPlano(doze)]).texto)
        #expect(r["registrado"] == true && r["registro"] == 1 && r["lint"]?["resumo"]?["aviso"] == 1)
        #expect(s.estado.registros.map(\.plano) == [doze] && s.estado.ultimosErros.isEmpty)
        #expect(!s.estado.semProgresso)
        _ = try await s.chamar("registrar_plano", ["plano_json": BancadaDeFerramentas.textoDoPlano(doze)])
        #expect(s.estado.registros.count == 2 && s.estado.semProgresso)
        _ = try await s.chamar("registrar_plano", ["plano_json": BancadaDeFerramentas.textoDoPlano(PlanosDeLint.base)])
        #expect(s.estado.registros.count == 3 && !s.estado.semProgresso && s.estado.melhorPlano()?.plano == PlanosDeLint.base)
        // só as linhas de registrar_plano mudam o plano registrado
        var anterior: JSONValor = .nulo
        for linha in s.estado.linhas {
            if linha["nome"] != "registrar_plano" { #expect(linha["plano_registrado"] == anterior) }
            anterior = linha["plano_registrado"] ?? .nulo
        }
    }

    @Test("recusas: ferramenta desconhecida, argumentos que não são objeto e orçamento de execuções; cada chamada deixa uma linha no registro")
    func recusasEOrcamento() async throws {
        var curto = OrcamentoV2.padrao
        curto.execucoesDeFerramenta = 3
        var s = SessaoDeFerramentas(ferramentas: try locais(), contexto: try BancadaDeFerramentas.contexto(), orcamento: curto)
        let desconhecida = try await s.chamar("apagar_tudo")
        #expect(!desconhecida.aceita && desconhecida.texto.contains("ferramenta desconhecida") && desconhecida.texto.contains("registrar_plano"))
        let lista = try await s.chamar("lint_musical", ["a", "b"])
        #expect(!lista.aceita && lista.texto.contains("objeto JSON"))
        _ = try await s.chamar("obter_schema_plano")
        let esgotado = try await s.chamar("obter_schema_plano")
        #expect(!esgotado.aceita && esgotado.texto.contains("orçamento de execuções"))
        #expect(s.consumo.execucoesDeFerramenta == 3 && s.consumo.dentroDosLimites)
        #expect(s.estado.linhas.count == 4)
        #expect(s.estado.linhas.map { $0["nome"] } == ["apagar_tudo", "lint_musical", "obter_schema_plano", "obter_schema_plano"])
        #expect(s.estado.linhas.allSatisfy { $0["consumo"]?["execucoes_de_ferramenta"]?["limite"] == 3 && $0["tempo_ms"]?.inteiro != nil })
    }
}
