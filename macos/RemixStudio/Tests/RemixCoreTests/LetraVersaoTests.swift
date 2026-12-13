import Foundation
import Testing
@testable import RemixCore

// Feature da Letra (tarefa 10.1, R10.8): o resumo da Letra na Versão do Plano vai e volta no JSON, e uma versão sem letra não grava a chave `letra`
// (as versões de antes da feature abrem byte a byte iguais).

@Suite("Letra · Versão do Plano (10.1)")
struct LetraVersaoTests {
    private let resumo = ResumoDaLetraNaVersao(origem: .transcrita, idioma: "pt-BR", transcritor: "falso", numeroDePalavras: 6, sha256: "abc123")

    @Test("com letra: ida e volta e a chave snake_case numero_de_palavras")
    func comLetra() throws {
        let v = VersaoDoPlano(numero: 1, arquivo: "planos/0001-gemini-v2.json", origem: .gemini, letra: resumo,
                              criadoEm: Date(timeIntervalSince1970: 0))
        let dados = try JSONEncoder().encode(v)
        let texto = String(decoding: dados, as: UTF8.self)
        #expect(texto.contains("numero_de_palavras"))
        let volta = try JSONDecoder().decode(VersaoDoPlano.self, from: dados)
        #expect(volta.letra == resumo)
    }

    @Test("sem letra: a chave letra não aparece no JSON")
    func semLetra() throws {
        let v = VersaoDoPlano(numero: 2, arquivo: "planos/0002-gemini-v2.json", origem: .gemini, criadoEm: Date(timeIntervalSince1970: 0))
        let texto = String(decoding: try JSONEncoder().encode(v), as: UTF8.self)
        #expect(!texto.contains("\"letra\""))
        #expect(try JSONDecoder().decode(VersaoDoPlano.self, from: Data(texto.utf8)).letra == nil)
    }

    @Test("resumoParaVersao: SHA-256 do texto das linhas")
    func resumoDaLetraAlinhada() {
        let letra = LetraAlinhada(origem: .transcrita, transcritor: "falso", idioma: "pt-BR", comoEscolhido: .unico, semTempos: false,
                                  alinhamentoFraco: false, numeroDePalavras: 2,
                                  linhas: [LinhaDaLetra(id: "L1", texto: "vai embora", palavras: [], origem: .transcrita)], ganchos: [])
        let r = letra.resumoParaVersao
        #expect(r.origem == .transcrita && r.idioma == "pt-BR" && r.transcritor == "falso" && r.numeroDePalavras == 2)
        #expect(r.sha256.count == 64)   // SHA-256 em hex
    }
}
