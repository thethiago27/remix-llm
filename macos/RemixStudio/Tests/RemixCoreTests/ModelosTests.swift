import Foundation
import Testing
@testable import RemixCore

// Tarefa 10.1: Analise e Plano em Swift, classeDaNota e camelot contra o Python (helpers.json da 2.8).

@Suite("Modelos Analise e Plano")
struct ModelosTests {
    private func helpers() throws -> ObjetoJSON { try #require(LeitorJSON.ler(Referencias.texto("planejamento/helpers.json")).objeto) }

    @Test("classeDaNota: as 62 entradas do Python, inclusive nulo, número, booleano, lista e objeto")
    func classes() throws {
        let casos = try #require(helpers()["classe_da_nota"]?.lista)
        #expect(casos.count == 62)
        for caso in casos {
            let c = try #require(caso.objeto), entrada = try #require(c["entrada"])
            let esperado = c["classe"]?.inteiro
            #expect(classeDaNota(entrada) == esperado, "classe de \(reprPython(entrada))")
        }
        #expect(classeDaNota("Dó#") == 1 && classeDaNota("Réb") == 1 && classeDaNota("C#") == 1 && classeDaNota("Do#") == 1)
        #expect(classeDaNota(" Lá ") == 9 && classeDaNota("do") == nil && classeDaNota("H") == nil && classeDaNota("") == nil)
    }

    @Test("camelot e nome das 24 tonalidades")
    func camelot() throws {
        let casos = try #require(helpers()["camelot"]?.lista)
        #expect(casos.count == 24)
        for caso in casos {
            let c = try #require(caso.objeto)
            let modoTexto = try #require(c["modo"]?.texto)
            let modo = try #require(Modo(rawValue: modoTexto))
            let tonica = try #require(c["tonica"]?.inteiro)
            let tom = Tonalidade(tonica: tonica, modo: modo)
            #expect(tom.camelot == c["camelot"]?.texto && tom.nome == c["nome"]?.texto, "\(tom.nome)")
        }
        #expect(Tonalidade(tonica: 9, modo: .menor).camelot == "8A" && Tonalidade(tonica: 0, modo: .maior).camelot == "8B")
    }

    @Test("a análise lida do JSON do Python volta igual (tipos e ordem de chaves) pelo paraDict, e o Swift guarda o que o Python guarda")
    func analiseIdaEVolta() throws {
        var arquivos = ["analise/sintetica-completa/analise.json", "planejamento/analise_demo.json"].map { Referencias.versionada($0) }
        arquivos += Referencias.musicasLocais().map { Referencias.locais.appendingPathComponent("\($0)/analise/analise.json") }
        for url in arquivos {
            let original = try LeitorJSON.ler(String(contentsOf: url, encoding: .utf8))
            let analise = try Analise(json: original)
            #expect(analise.paraDict() == original, "\(url.lastPathComponent) de \(url.deletingLastPathComponent().deletingLastPathComponent().lastPathComponent)")
            #expect(analise.nCompassos == analise.iniciosCompasso.count - 1 && analise.nCompassos > 0)
            let contiguas = zip(analise.secoes, analise.secoes.dropFirst()).allSatisfy { $0.compassoInicio + $0.compassos == $1.compassoInicio }
            #expect(contiguas)
        }
    }

    @Test("análise malformada vira ErroDeModelo com o campo")
    func analiseInvalida() throws {
        #expect(throws: ErroDeModelo.self) { try Analise(json: .lista([])) }
        let demo = try #require(LeitorJSON.ler(Referencias.texto("planejamento/analise_demo.json")).objeto)
        for campo in ["bpm", "tonalidade", "secoes", "duracao", "inicios_compasso"] {
            var quebrada = demo
            quebrada[campo] = nil
            #expect(throws: ErroDeModelo.self, "sem \(campo)") { try Analise(json: .objeto(quebrada)) }
        }
        var modoErrado = demo
        modoErrado["tonalidade"] = ["tonica": 9, "modo": "dórico"]
        #expect(throws: ErroDeModelo.self) { try Analise(json: .objeto(modoErrado)) }
    }

    @Test("o nome do acorde segue o Python: sem harmonia vira '-', menor ganha m e '5' fica")
    func nomeDoAcorde() throws {
        let analise = try Analise(json: try LeitorJSON.ler(Referencias.texto("planejamento/analise_demo.json")))
        #expect(analise.nomeDoAcorde(0) == "Lám" && analise.nomeDoAcorde(1) == "Fá" && analise.nomeDoAcorde(999) == "-")
        var com5 = analise
        com5.acordes[2] = Acorde(tonica: 5, qualidade: .cinco)
        com5.acordes[3] = Acorde(tonica: -1, qualidade: .indefinida)
        #expect(com5.nomeDoAcorde(2) == "Fá5" && com5.nomeDoAcorde(3) == "-")
    }

    @Test("a semântica do `or` do Plano.de_dict: fonte nula, baixo nulo, graus vazios, tom por classeDaNota, bpm inteiro, chaves desconhecidas")
    func semanticaDoOr() throws {
        let texto = #"""
        {"bpm": 124, "chave_nova": 1, "tom": {"tonica": "Réb", "modo": "menor"}, "secoes": [
          {"nome": "a", "compassos": 8, "fonte": null, "vocal": "nenhum", "baixo": null, "fx": null, "chops": {}, "sintes": null, "extra": true},
          {"nome": "b", "compassos": 4, "fonte": "S2", "vocal": "loop", "baixo": {"padrao": "", "graus": []},
           "chops": {"padrao": "x...x...x...x...", "graus": [], "fonte": null},
           "sintes": [{"instrumento": "piano", "graus": null, "seguir_original": false}]}
        ]}
        """#
        let plano = try Plano(json: LeitorJSON.ler(texto))
        #expect(plano.bpm == 124 && plano.tom == Tonalidade(tonica: 1, modo: .menor) && plano.totalCompassos == 12)
        let a = plano.secoes[0], b = plano.secoes[1]
        #expect(a.fonte == "" && a.baixo == Baixo() && a.fx.isEmpty && a.chops == nil && a.sintes.isEmpty)  // `{}` é falso: `if s.get("chops")`
        #expect(b.baixo.graus == [1] && b.chops?.graus == [1] && b.chops?.fonte == "" && b.sintes[0].graus == [] && !b.sintes[0].seguirOriginal)
        #expect(b.vocal == .loop && b.loopCompassos == 2)
        // a forma normalizada pelo Python: todos os campos, na ordem do dataclass, bpm sempre float
        #expect(EscritorJSON.escrever(plano.paraDict(), indentacao: nil).hasPrefix(#"{"bpm": 124.0, "transpor_semitons": 0, "secoes": [{"nome": "a", "compassos": 8, "fonte": "", "vocal": "nenhum", "loop_compassos": 2"#))
        #expect(throws: ErroDeModelo.self) { try Plano(json: .lista([])) }
        #expect(throws: ErroDeModelo.self) { try Plano(json: LeitorJSON.ler(#"{"secoes": []}"#)) }
    }
}
