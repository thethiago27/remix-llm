import Foundation
import PropertyBased
import Testing
@testable import RemixCore

// Tarefa 10.4 — Property 3: decodificação dos planos existentes. Os planos de `exemplos/` e os `plano.json` dos jobs da GUI, validados contra a
// análise correspondente com o mesmo resultado do Python e, quando aprovados, decodificados com a forma normalizada de `Plano.de_dict(...).para_dict()`.

private struct PlanoExterno {
    let nome: String
    let cru: JSONValor
    let normalizadoPeloPython: JSONValor
    let validacoes: ObjetoJSON
}

private func resolverCaminho(_ caminho: String) -> URL {
    let base = caminho.hasPrefix("gui/") ? Referencias.repositorio.appendingPathComponent(".stems") : Referencias.repositorio
    return base.appendingPathComponent(caminho)
}

private func carregar(_ arquivo: URL) throws -> [PlanoExterno] {
    let tudo = try #require(LeitorJSON.ler(String(contentsOf: arquivo, encoding: .utf8)).objeto)
    return try tudo.pares.map { nome, valor in
        let o = try #require(valor.objeto)
        let caminho = try #require(o["arquivo"]?.texto)
        let cru = try LeitorJSON.ler(String(contentsOf: resolverCaminho(caminho), encoding: .utf8))
        return PlanoExterno(nome: nome, cru: cru, normalizadoPeloPython: try #require(o["normalizado"]), validacoes: try #require(o["validacoes"]?.objeto))
    }
}

/// Confere um plano contra todas as validações gravadas e, se alguma aprovou, a decodificação normalizada.
private func conferir(_ plano: PlanoExterno, analises: [String: Analise], stemsReais: String? = nil) throws -> (aprovados: Int, total: Int) {
    var aprovados = 0
    for (chave, valor) in plano.validacoes.pares {
        let o = try #require(valor.objeto)
        let nomeDaAnalise = String(chave.split(separator: "|")[0])
        let stems: Set<String>? = o["stems"]?.lista.map { Set($0.compactMap(\.texto)) }
        let obtido = validarPlano(plano.cru, analise: try #require(analises[nomeDaAnalise]), stems: stems)
        let erros = try #require(o["erros"]?.lista).compactMap(\.texto), avisos = try #require(o["avisos"]?.lista).compactMap(\.texto)
        #expect(obtido.erros == erros && obtido.avisos == avisos, "\(plano.nome) contra \(chave): \(obtido.erros) / \(obtido.avisos) contra \(erros) / \(avisos)")
        if erros.isEmpty { aprovados += 1 }
    }
    if aprovados > 0 {
        let decodificado = try Plano(json: plano.cru)  // não pode lançar
        #expect(decodificado.paraDict() == plano.normalizadoPeloPython, "\(plano.nome): forma normalizada")
        #expect(EscritorJSON.escrever(decodificado.paraDict()) == EscritorJSON.escrever(plano.normalizadoPeloPython))
        // o plano normalizado também decodifica e se normaliza para si mesmo
        #expect(try Plano(json: decodificado.paraDict()).paraDict() == decodificado.paraDict())
    }
    return (aprovados, plano.validacoes.count)
}

@Suite("Planos existentes (Property 3)")
struct PlanosExistentesTests {
    @Test("os 7 planos de exemplos/ contra a análise sintética e a de teste, com todas as combinações de stems")
    func exemplos() throws {
        let planos = try carregar(Referencias.versionada("planejamento/planos_externos.json"))
        #expect(planos.count == 7)
        let analises = ["sintetica": try AnalisesDeReferencia.carregar("sintetica"), "demo": try AnalisesDeReferencia.carregar("demo")]
        var comAprovacao = 0
        for plano in planos {
            let (aprovados, total) = try conferir(plano, analises: analises)
            #expect(total == 12)
            if aprovados > 0 { comAprovacao += 1 }
        }
        #expect(comAprovacao >= 5, "pelo menos cinco dos sete planos de exemplos/ são aprovados em alguma combinação")
    }

    @Test("as músicas reais e os 2 planos da GUI (referências locais)", .enabled(if: Referencias.locaisDisponiveis))
    func reaisELocais() throws {
        var guiVistos = Set<String>()
        for musica in Referencias.musicasLocais() {
            let arquivo = Referencias.locais.appendingPathComponent("\(musica)/planejamento/planos_externos.json")
            guard FileManager.default.fileExists(atPath: arquivo.path) else { continue }
            let analise = try Analise(json: LeitorJSON.ler(String(contentsOf: Referencias.locais.appendingPathComponent("\(musica)/analise/analise.json"), encoding: .utf8)))
            for plano in try carregar(arquivo) {
                _ = try conferir(plano, analises: [musica: analise])
                if plano.nome.hasPrefix("gui_") { guiVistos.insert(plano.nome) }
            }
        }
        #expect(guiVistos.count == 2, "os dois jobs de 27/11: \(guiVistos)")
    }

    @Test("os planos de teste da captura (bases do corpus e saídas das regras) decodificam e se normalizam como o Python")
    func basesDoCorpus() throws {
        let bases = try #require(LeitorJSON.ler(Referencias.texto("planejamento/validacao_bases.json")).objeto)
        var vistos = 0
        for (nome, bloco) in bases.pares {
            let analise = try AnalisesDeReferencia.carregar(nome)
            for (base, plano) in try #require(bloco["planos"]?.objeto).pares where validarPlano(plano, analise: analise, stems: ["vocals", "drums", "bass", "other"]).ok {
                let decodificado = try Plano(json: plano)
                #expect(try Plano(json: decodificado.paraDict()).paraDict() == decodificado.paraDict(), "\(nome)/\(base)")
                vistos += 1
            }
        }
        #expect(vistos >= 14)
    }

    @Test("propriedade: um plano válido sobrevive à ida e volta Plano → JSON → Plano")
    func idaEVoltaDoPlano() async throws {
        let bases = try #require(LeitorJSON.ler(Referencias.texto("planejamento/validacao_bases.json")).objeto)
        let analise = try AnalisesDeReferencia.carregar("sintetica")
        let base = try #require(bases["sintetica"]?["planos"]?["completo_funk"])
        await propertyCheck(count: 200, input: Gen.uint64(in: 0...UInt64.max)) { semente in
            var g = GeradorAleatorio(semente: semente)
            let mutado = GeradoresDePlano.mutar(base, &g, vezes: 1 + g.inteiro(2))
            guard validarPlano(mutado, analise: analise, stems: nil).ok else { return }
            let plano = try Plano(json: mutado)
            #expect(try Plano(json: plano.paraDict()) == plano)
        }
    }
}
