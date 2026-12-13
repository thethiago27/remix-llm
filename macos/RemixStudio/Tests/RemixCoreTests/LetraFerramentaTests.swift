import Foundation
import Testing
@testable import RemixCore

// Feature da Letra (Componente 6, tarefa 7.1): a ferramenta `ler_letra` — a declaração só com letra no job (Property 10) e as conferências de
// argumento e a resposta por seção (Property 11). Usa a bancada e a análise sintética de FerramentasLocaisTests.

private func letraDeExemplo(_ analise: Analise) -> LetraAlinhada {
    let s0 = analise.secoes[0].id
    let s1 = analise.secoes.count > 1 ? analise.secoes[1].id : s0
    let linhas = [
        LinhaDaLetra(id: "L1", texto: "vai embora agora",
                     palavras: [PalavraDaLetra(texto: "vai"), PalavraDaLetra(texto: "embora", incerta: true), PalavraDaLetra(texto: "agora")],
                     inicioS: 1.0, inicioNaGrade: [1, 0], secao: s0, confianca: 0.7, gancho: "R1", origem: .transcrita),
        LinhaDaLetra(id: "L2", texto: "vai embora agora",
                     palavras: [PalavraDaLetra(texto: "vai"), PalavraDaLetra(texto: "embora"), PalavraDaLetra(texto: "agora")],
                     inicioS: 10.0, inicioNaGrade: [5, 0], secao: s1, confianca: 0.8, gancho: "R1", origem: .transcrita),
    ]
    let ganchos = [Gancho(id: "R1", texto: "vai embora agora", vezes: 2, secoes: [s0, s1], linhas: ["L1", "L2"])]
    return LetraAlinhada(origem: .transcrita, transcritor: "falso", idioma: "pt-BR", comoEscolhido: .unico, semTempos: false,
                         alinhamentoFraco: false, numeroDePalavras: 6, confiancaMedia: 0.75, linhas: linhas, ganchos: ganchos)
}

@Suite("Letra · ferramenta ler_letra (7.1, Properties 10 e 11)")
struct LerLetraFerramentaTests {
    @Test("Property 10: ler_letra entra nas declarações só com letra no job, logo depois de inspecionar_analise")
    func declaracaoCondicional() throws {
        let analise = try PlanosDeLint.analise()
        let skills = try CatalogoDeSkills.carregarDoBundle()
        let semLetra = FerramentasV2(skills: skills).declaracoes(flags: [], analise: analise).map(\.nome)
        #expect(!semLetra.contains("ler_letra"))
        #expect(semLetra == FerramentasV2.nomesLocais)   // byte a byte como antes

        let comLetra = FerramentasV2(skills: skills, letra: letraDeExemplo(analise)).declaracoes(flags: [], analise: analise).map(\.nome)
        #expect(comLetra.contains("ler_letra"))
        let i = try #require(comLetra.firstIndex(of: "inspecionar_analise"))
        #expect(comLetra[i + 1] == "ler_letra")
    }

    @Test("ler_letra: cabeçalho, ganchos, seções com letra e seções sem letra")
    func resposta() async throws {
        let analise = try PlanosDeLint.analise()
        let ferramentas = FerramentasV2(skills: try CatalogoDeSkills.carregarDoBundle(), letra: letraDeExemplo(analise))
        var s = SessaoDeFerramentas(ferramentas: ferramentas, contexto: try BancadaDeFerramentas.contexto())
        let r = try await s.chamar("ler_letra")
        #expect(r.aceita)
        let j = try BancadaDeFerramentas.json(r.texto)
        #expect(j["origem"] == "transcrita")
        #expect(j["idioma"] == "pt-BR")
        #expect(j["palavras"] == 6)
        let gancho = try #require(j["ganchos"]?.lista?.first)
        #expect(gancho["id"] == "R1" && gancho["vezes"] == 2)
        let secoes = try #require(j["secoes"]?.lista)
        #expect(!secoes.isEmpty)
        let primeiraLinha = try #require(secoes.first?["linhas"]?.lista?.first)
        #expect(primeiraLinha["texto"] == "vai embora agora")
        #expect(primeiraLinha["palavras_incertas"] == ["embora"])
        // Seções sem letra: todas as da análise menos as que têm linha.
        let comLetra = Set([analise.secoes[0].id, analise.secoes[min(1, analise.secoes.count - 1)].id])
        let semLetra = try #require(j["secoes_sem_letra"]?.lista).compactMap(\.texto)
        #expect(Set(semLetra) == Set(analise.secoes.map(\.id)).subtracting(comLetra))
    }

    @Test("Property 11: chave desconhecida, seção inexistente e tipo errado recusam com o formato; seções válidas filtram")
    func conferenciaDeArgumentos() async throws {
        let analise = try PlanosDeLint.analise()
        let ferramentas = FerramentasV2(skills: try CatalogoDeSkills.carregarDoBundle(), letra: letraDeExemplo(analise))
        var s = SessaoDeFerramentas(ferramentas: ferramentas, contexto: try BancadaDeFerramentas.contexto())

        let chave = try await s.chamar("ler_letra", ["x": 1])
        #expect(!chave.aceita && chave.texto.contains("não aceita 'x'"))

        let inexistente = try await s.chamar("ler_letra", ["secoes": ["ZZZ"]])
        #expect(!inexistente.aceita && inexistente.texto.contains("não existe"))

        let tipoErrado = try await s.chamar("ler_letra", ["secoes": "S1"])
        #expect(!tipoErrado.aceita && tipoErrado.texto.contains("lista de ids"))

        // Filtra para uma única seção com letra.
        let so = analise.secoes[0].id
        let filtrada = try await s.chamar("ler_letra", ["secoes": .lista([.texto(so)])])
        #expect(filtrada.aceita)
        let j = try BancadaDeFerramentas.json(filtrada.texto)
        let secoes = try #require(j["secoes"]?.lista)
        #expect(secoes.count == 1)
        #expect(secoes.first?["id"] == .texto(so))
    }
}
