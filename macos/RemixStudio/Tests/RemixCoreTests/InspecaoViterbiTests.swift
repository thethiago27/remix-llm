import Foundation
import Testing
@testable import RemixCore

// Tarefa 47.4 (design de 09/12/2026, Frente C1, decisão do usuário): `inspecionar_analise` mostra o tom de Viterbi e os acordes de meio
// compasso quando os detalhes trazem a harmonia e a F-HARMONIA-VITERBI está no job. Sem a flag, a saída é a de antes, para o agente não ver
// o que o render não toca.

private func locais() throws -> FerramentasV2 { FerramentasV2(skills: try CatalogoDeSkills.carregarDoBundle()) }

/// Os detalhes sintéticos com a harmonia de Viterbi: Lá menor com confiança 0,7 e, em cada compasso, Dó maior e depois Sol maior ("Dó" e "Sol", como os acordes da análise), menos o
/// compasso 25 (índice), sem harmonia na segunda metade.
private func detalhesComViterbi(_ analise: Analise, comHarmonia: Bool = true) throws -> DetalhesDaAnalise {
    let base = try DetalhesSinteticos().detalhes(para: analise)
    guard comHarmonia, case .objeto(var o) = try LeitorJSON.ler(base.texto) else { return base }
    let compassos = analise.iniciosCompasso.count - 1
    let acordes: [JSONValor] = (0..<(2 * compassos)).map { w in
        if w == 51 { return ["tonica": -1, "qualidade": ""] }
        return w % 2 == 0 ? ["tonica": 0, "qualidade": "maior"] : ["tonica": 7, "qualidade": "maior"]
    }
    o["harmonia_viterbi"] = ["tom": ["tonica": 9, "modo": "menor", "confianca": 0.7], "acordes_meio_compasso": .lista(acordes)]
    return try DetalhesDaAnalise(texto: EscritorJSON.escrever(.objeto(o), indentacao: nil))
}

@Suite("inspecionar_analise com a harmonia de Viterbi (tarefa 47.4)")
struct InspecaoViterbiTests {
    @Test("os detalhes leem a harmonia de Viterbi: o tom, a confiança e dois acordes por compasso; sem o campo, ou mal formado, nada")
    func leitura() throws {
        let analise = try PlanosDeLint.analise()
        let h = try #require(try detalhesComViterbi(analise).harmoniaViterbi)
        #expect(h.tom == Tonalidade(tonica: 9, modo: .menor) && h.confianca == 0.7)
        #expect(h.acordes.count == 2 * (analise.iniciosCompasso.count - 1))
        #expect(h.nome(0) == "Dó" && h.nome(1) == "Sol" && h.nome(51) == "-" && h.nome(-1) == "-" && h.nome(10_000) == "-")
        #expect(try detalhesComViterbi(analise, comHarmonia: false).harmoniaViterbi == nil)
        guard case .objeto(var o) = try LeitorJSON.ler(try detalhesComViterbi(analise).texto) else { return }
        o["harmonia_viterbi"] = ["tom": ["tonica": 12, "modo": "menor", "confianca": 0.7], "acordes_meio_compasso": []]
        #expect(try DetalhesDaAnalise(texto: EscritorJSON.escrever(.objeto(o), indentacao: nil)).harmoniaViterbi == nil)
    }

    @Test("com a flag: a harmonia ganha os dois acordes de cada compasso e o tom de Viterbi; a confiança ganha o tom de Viterbi. Sem a flag, ou sem o campo, a saída de antes")
    func comESemAFlag() async throws {
        let analise = try PlanosDeLint.analise()
        let detalhes = try detalhesComViterbi(analise)
        var com = SessaoDeFerramentas(ferramentas: try locais(), contexto: try BancadaDeFerramentas.contexto(detalhes: detalhes, flags: ["F-HARMONIA-VITERBI"]))
        let h = try BancadaDeFerramentas.json(try await com.chamar("inspecionar_analise", ["aspecto": "harmonia", "secoes": ["S3"]]).texto)
        let compassos = try #require(h["compassos"]?.lista)
        #expect(compassos.first?["compasso"] == 24 && compassos.first?["acordes_meio_compasso"] == ["Dó", "Sol"])
        #expect(compassos.dropFirst().first?["acordes_meio_compasso"] == ["Dó", "-"])
        #expect(h["tom_viterbi"] == ["tom": "Lá menor", "confianca": 0.7])
        let c = try BancadaDeFerramentas.json(try await com.chamar("inspecionar_analise", ["aspecto": "confianca"]).texto)
        #expect(c["tom"]?["viterbi"] == ["tom": "Lá menor", "confianca": 0.7])

        // sem a flag (com o campo) e com a flag sem o campo: a saída é a de sem a harmonia de Viterbi
        let semCampo = try detalhesComViterbi(analise, comHarmonia: false)
        var sem = SessaoDeFerramentas(ferramentas: try locais(), contexto: try BancadaDeFerramentas.contexto(detalhes: detalhes))
        var antes = SessaoDeFerramentas(ferramentas: try locais(), contexto: try BancadaDeFerramentas.contexto(detalhes: semCampo))
        var flagSemCampo = SessaoDeFerramentas(ferramentas: try locais(), contexto: try BancadaDeFerramentas.contexto(detalhes: semCampo, flags: ["F-HARMONIA-VITERBI"]))
        for aspecto in ["harmonia", "confianca"] {
            let argumentos: JSONValor = aspecto == "harmonia" ? ["aspecto": "harmonia", "secoes": ["S3"]] : ["aspecto": "confianca"]
            let deAntes = try await antes.chamar("inspecionar_analise", argumentos).texto
            #expect(try await sem.chamar("inspecionar_analise", argumentos).texto == deAntes, "\(aspecto) sem a flag")
            #expect(try await flagSemCampo.chamar("inspecionar_analise", argumentos).texto == deAntes, "\(aspecto) com a flag e sem o campo")
            #expect(!deAntes.contains("viterbi") && !deAntes.contains("meio_compasso"))
        }
    }
}
