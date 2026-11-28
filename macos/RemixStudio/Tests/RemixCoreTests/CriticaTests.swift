import Foundation
import PropertyBased
import Testing
@testable import RemixCore

// Tarefas 10.12 e 10.13 — Property 24: julgamento da crítica, formatação de `paraDict()` e `resumoTexto()`, paridade contra os 150 casos
// sintéticos e contra os renders capturados do Python (versionados e locais).

private func problemaPrevistoEmCriticaPy(_ problema: String) -> Bool {
    let padroes = [
        #"^Seção \d+ \(.+\): vocal está muito abaixo da base \([+-]\d+\.\d LU\); alivie camadas nessa seção\.$"#,
        #"^Seção \d+ \(.+\): vocal está muito acima da base \([+-]\d+\.\d LU\); adicione base ou harmonia\.$"#,
        #"^Seção \d+ \(.+\): vocal fica exposto sem base em \d+% do trecho; adicione harmonia_original, sintes ou reverb_no_vocal\.$"#,
        #"^Seção \d+ \(.+\): \d+/\d+ notas de melodia/chops caem meio tom acima de notas dos acordes da fonte; ajuste o campo 'tom' ou use a pentatônica\.$"#,
        #"^Dinâmica fraca: o drop \(-?\d+\.\d LUFS\) não está mais forte que o break \(-?\d+\.\d LUFS\)\.$"#,
        #"^Loudness integrado \(-?\d+\.\d LUFS\) ficou distante do alvo \(-?\d+\.\d LUFS\)\.$"#,
    ]
    return padroes.contains { padrao in
        guard let regex = try? NSRegularExpression(pattern: padrao) else { return false }
        let faixa = NSRange(problema.startIndex..<problema.endIndex, in: problema)
        return regex.firstMatch(in: problema, range: faixa) != nil
    }
}

@Suite("Crítica pós-render (Property 24)")
struct CriticaTests {
    @Test("paridade exata contra os 150 casos de planejamento/critica_casos.json")
    func paridadeCasosControlados() throws {
        let analises = ["sintetica": try AnalisesDeReferencia.carregar("sintetica"), "demo": try AnalisesDeReferencia.carregar("demo")]
        let casos = try #require(LeitorJSON.ler(Referencias.texto("planejamento/critica_casos.json")).lista)
        #expect(casos.count == 150)
        var comProblemas = 0
        for (idx, item) in casos.enumerated() {
            let caso = try #require(item.objeto)
            let nomeAnalise = try #require(caso["analise"]?.texto)
            let analise = try #require(analises[nomeAnalise])
            let plano = try Plano(json: try #require(caso["plano"]))
            let metricas = try MetricasDoRender(renderJSON: item)
            let relatorio = julgarCritica(metricas, plano: plano, analise: analise)

            let criticaEsperada = try #require(caso["critica"])
            let resumoEsperado = try #require(caso["resumo_texto"]?.texto)
            #expect(relatorio.paraDict() == criticaEsperada, "caso \(idx): paraDict")
            #expect(EscritorJSON.escrever(relatorio.paraDict()) == EscritorJSON.escrever(criticaEsperada), "caso \(idx): JSON")
            #expect(relatorio.resumoTexto() == resumoEsperado, "caso \(idx): resumoTexto")
            let problemasEsperados = try #require(criticaEsperada["problemas"]?.lista)
            #expect(relatorio.ok == problemasEsperados.isEmpty, "caso \(idx): ok")
            if !relatorio.ok { comProblemas += 1 }
        }
        #expect(comProblemas > 0 && comProblemas < 150)
    }

    @Test("paridade exata contra os 8 arquivos de render/sintetica/*.json")
    func paridadeRendersSinteticos() throws {
        let analise = try AnalisesDeReferencia.carregar("sintetica")
        let pasta = Referencias.versionada("render/sintetica")
        let arquivos = try FileManager.default.contentsOfDirectory(at: pasta, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "json" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        #expect(arquivos.count == 8)

        for url in arquivos {
            let dados = try LeitorJSON.ler(String(contentsOf: url, encoding: .utf8))
            let obj = try #require(dados.objeto)
            let plano = try Plano(json: try #require(obj["plano"]))
            let metricas = try MetricasDoRender(renderJSON: dados)
            let relatorio = julgarCritica(metricas, plano: plano, analise: analise)

            let criticaEsperada = try #require(obj["critica"])
            let resumoEsperado = try #require(obj["critica_resumo_texto"]?.texto)
            let okEsperado = obj["critica_ok"] == .booleano(true)
            #expect(relatorio.paraDict() == criticaEsperada, "\(url.lastPathComponent): paraDict")
            #expect(EscritorJSON.escrever(relatorio.paraDict()) == EscritorJSON.escrever(criticaEsperada), "\(url.lastPathComponent): JSON")
            #expect(relatorio.resumoTexto() == resumoEsperado, "\(url.lastPathComponent): resumoTexto")
            #expect(relatorio.ok == okEsperado, "\(url.lastPathComponent): ok")
        }
    }

    @Test("paridade exata contra os renders locais das músicas reais", .enabled(if: Referencias.locaisDisponiveis))
    func paridadeRendersLocais() throws {
        var conferidos = 0
        for musica in Referencias.musicasLocais() {
            let pastaRender = Referencias.locais.appendingPathComponent("\(musica)/render")
            guard FileManager.default.fileExists(atPath: pastaRender.path) else { continue }
            let analise = try Analise(json: LeitorJSON.ler(String(contentsOf: Referencias.locais.appendingPathComponent("\(musica)/analise/analise.json"), encoding: .utf8)))
            let arquivos = try FileManager.default.contentsOfDirectory(at: pastaRender, includingPropertiesForKeys: nil)
                .filter { $0.pathExtension == "json" }
                .sorted { $0.lastPathComponent < $1.lastPathComponent }
            for url in arquivos {
                let dados = try LeitorJSON.ler(String(contentsOf: url, encoding: .utf8))
                guard let obj = dados.objeto, obj["metricas"] != nil, let criticaEsperada = obj["critica"],
                      let resumoEsperado = obj["critica_resumo_texto"]?.texto else { continue }
                let plano = try Plano(json: try #require(obj["plano"]))
                let metricas = try MetricasDoRender(renderJSON: dados)
                let relatorio = julgarCritica(metricas, plano: plano, analise: analise)

                #expect(relatorio.paraDict() == criticaEsperada, "\(musica)/\(url.lastPathComponent): paraDict")
                #expect(EscritorJSON.escrever(relatorio.paraDict()) == EscritorJSON.escrever(criticaEsperada), "\(musica)/\(url.lastPathComponent): JSON")
                #expect(relatorio.resumoTexto() == resumoEsperado, "\(musica)/\(url.lastPathComponent): resumoTexto")
                #expect(relatorio.ok == (obj["critica_ok"] == .booleano(true)), "\(musica)/\(url.lastPathComponent): ok")
                conferidos += 1
            }
        }
        #expect(conferidos >= 2, "pelo menos os dois renders locais (guess e hot-sexy)")
    }

    @Test("limiares exatos, NaN/inf e formatação %+.1f no resumo e nos problemas")
    func limiaresENaNInf() throws {
        let analise = try AnalisesDeReferencia.carregar("demo")
        func secao(_ nome: String, vocal: ModoVocal = .normal, fx: [Efeito] = []) -> SecaoDoPlano {
            var s = SecaoDoPlano(nome: nome, compassos: 8)
            s.fonte = "S2"
            s.vocal = vocal
            s.fx = fx
            return s
        }

        // Fronteiras exatas sem erro: diff == -5.5, diff == 6.5, exposto == 0.35, drop > break + 0.5, |lufs - alvo| == 2.5
        let planoLimites = Plano(bpm: 120, secoes: [secao("drop"), secao("break")])
        let metricasLimites = MetricasDoRender(lufsIntegrado: -12.5, lufsAlvo: -10.0, picoDBFS: -1.0, secoes: [
            MetricasDeSecao(inicioS: 0, fimS: 16, lufsMix: -10.0, lufsVocal: -15.5, lufsBase: -10.0, vocalExpostoFrac: 0.35),
            MetricasDeSecao(inicioS: 16, fimS: 32, lufsMix: -10.51, lufsVocal: -6.5, lufsBase: -13.0, vocalExpostoFrac: 0.35),
        ])
        let semErros = julgarCritica(metricasLimites, plano: planoLimites, analise: analise)
        #expect(semErros.ok && semErros.problemas.isEmpty)
        #expect(semErros.resumoTexto().contains("voz/base  -5.5 LU"))
        #expect(semErros.resumoTexto().contains("voz/base  +6.5 LU"))

        // Logo além de cada limiar (e NaN/±inf sanitizados para nil)
        let planoComErros = Plano(bpm: 120, secoes: [secao("drop"), secao("break"), secao("intro", vocal: .nenhum)])
        let metricasComErros = MetricasDoRender(lufsIntegrado: -12.51, lufsAlvo: -10.0, picoDBFS: -0.5, secoes: [
            MetricasDeSecao(inicioS: 0, fimS: 16, lufsMix: -10.0, lufsVocal: -15.51, lufsBase: -10.0, vocalExpostoFrac: 0.36),
            MetricasDeSecao(inicioS: 16, fimS: 32, lufsMix: -10.5, lufsVocal: -6.49, lufsBase: -13.0, vocalExpostoFrac: 0.8),
            MetricasDeSecao(inicioS: 32, fimS: 48, lufsMix: .nan, lufsVocal: -.infinity, lufsBase: .infinity, vocalExpostoFrac: 0.9),
        ])
        let comErros = julgarCritica(metricasComErros, plano: planoComErros, analise: analise)
        #expect(!comErros.ok)
        #expect(comErros.secoes[2].lufsMix == nil && comErros.secoes[2].lufsVocal == nil && comErros.secoes[2].lufsBase == nil && comErros.secoes[2].vocalExpostoFrac == 0)
        #expect(comErros.problemas.contains { $0.contains("vocal está muito abaixo da base (-5.5 LU)") })
        #expect(comErros.problemas.contains { $0.contains("vocal está muito acima da base (+6.5 LU)") })
        #expect(comErros.problemas.contains { $0.contains("vocal fica exposto sem base em 36%") })
        #expect(comErros.problemas.contains { $0.contains("Dinâmica fraca:") })
        #expect(comErros.problemas.contains { $0.contains("Loudness integrado (-12.5 LUFS)") })

        // lufsIntegrado não finito vira nil e aparece como "-inf" no resumoTexto e null no paraDict
        let silencioso = julgarCritica(MetricasDoRender(lufsIntegrado: -.infinity, lufsAlvo: -10.0, picoDBFS: -180.0, secoes: []), plano: Plano(bpm: 120, secoes: []), analise: analise)
        #expect(silencioso.lufsIntegrado == nil && silencioso.ok)
        #expect(silencioso.paraDict()["lufs_integrado"] == .nulo)
        #expect(silencioso.resumoTexto().hasPrefix("Relatório pós-render: -inf LUFS"))

        // Limiar de choque harmônico (>= 40% das notas a 1 semitom acima de uma nota do acorde da fonte):
        // Em `demo`, S2 começa em compasso 8 (acordes Lám, Fá, Dó, Sol). Com `tom` Fá# menor ou Dó# menor, graus podem bater meio tom acima.
        var secChoque = secao("drop")
        secChoque.vocal = .loop
        secChoque.loopCompassos = 1  // só compasso 8 = Lám (notas A=9, C=0, E=4) -> notas b9 são Bb=10, C#=1, F=5
        var sinteChoque = Sinte(instrumento: .pluck)
        sinteChoque.papel = .melodia
        sinteChoque.padrao = "x...x...x...x..."
        // Em Dó maior (0, 2, 4, 5, 7, 9, 11): grau 4 = F (5, b9 de E=4!), graus 1=C, 3=E, 6=A estão no acorde Lám.
        sinteChoque.graus = [4, 4, 1, 3, 6]  // 2/5 = 40% -> choque!
        secChoque.sintes = [sinteChoque]
        var planoChoque = Plano(bpm: 120, secoes: [secChoque])
        planoChoque.tom = Tonalidade(tonica: 0, modo: .maior)
        let m1 = MetricasDoRender(lufsIntegrado: -10.0, lufsAlvo: -10.0, picoDBFS: -1.0, secoes: [
            MetricasDeSecao(inicioS: 0, fimS: 16, lufsMix: -10.0, lufsVocal: -10.0, lufsBase: -10.0, vocalExpostoFrac: 0),
        ])
        let rChoque = julgarCritica(m1, plano: planoChoque, analise: analise)
        #expect(rChoque.problemas == ["Seção 1 (drop): 2/5 notas de melodia/chops caem meio tom acima de notas dos acordes da fonte; ajuste o campo 'tom' ou use a pentatônica."])
        planoChoque.secoes[0].sintes[0].graus = [4, 1, 3]  // 1/3 = 33.3% < 40% -> sem choque
        #expect(julgarCritica(m1, plano: planoChoque, analise: analise).ok)
    }

    @Test("propriedade (Property 24): só problemas previstos em critica.py, vocalExpostoFrac em [0,1], lufsMix nulo/não-nulo, ok == problemas.isEmpty e ida e volta de paraDict()")
    func propriedadeCritica() async throws {
        let analise = try AnalisesDeReferencia.carregar("sintetica")
        let nomes = ["intro", "verso", "build", "drop", "drop 2", "break", "respiro", "ponte", "outro"]
        let ids = analise.secoes.map(\.id)

        await propertyCheck(count: 250, input: Gen.uint64(in: 0...UInt64.max)) { semente in
            var g = GeradorAleatorio(semente: semente)
            let nSecoes = 1 + g.inteiro(8)
            var secoesPlano: [SecaoDoPlano] = []
            var metricasSecoes: [MetricasDeSecao] = []
            var tempo = 0.0

            for _ in 0..<nSecoes {
                var s = SecaoDoPlano(nome: g.escolher(nomes), compassos: g.escolher([4, 8, 16]))
                s.fonte = g.sorte(0.8) ? g.escolher(ids) : ""
                s.vocal = g.escolher(ModoVocal.allCases)
                s.loopCompassos = g.escolher([1, 2, 4])
                if g.sorte(0.3) { s.fx = [.reverbNoVocal] }
                if g.sorte(0.4) {
                    var c = Chops(padrao: "x...x...x...x...")
                    c.graus = (0..<(1 + g.inteiro(8))).map { _ in 1 + g.inteiro(14) }
                    c.fonte = s.fonte
                    s.chops = c
                }
                if g.sorte(0.35) {
                    var sinte = Sinte(instrumento: .pluck)
                    sinte.papel = g.escolher(Papel.allCases)
                    sinte.padrao = "x...x...x...x..."
                    sinte.graus = (0..<(1 + g.inteiro(6))).map { _ in 1 + g.inteiro(14) }
                    s.sintes = [sinte]
                }
                secoesPlano.append(s)

                let duracao = g.sorte(0.1) ? 0.2 : Double(s.compassos) * 2.0
                let silenciosoOuCurto = duracao < 0.45 || g.sorte(0.15)
                let lufsMix: Double? = silenciosoOuCurto ? nil : -35.0 + Double(g.inteiro(320)) / 10.0
                let lufsBase: Double? = g.sorte(0.15) ? nil : -35.0 + Double(g.inteiro(320)) / 10.0
                let lufsVocal: Double? = (s.vocal == .nenhum || g.sorte(0.15)) ? nil : -35.0 + Double(g.inteiro(320)) / 10.0
                let exposto = s.vocal == .nenhum ? 0.0 : Double(g.inteiro(101)) / 100.0
                metricasSecoes.append(MetricasDeSecao(inicioS: tempo, fimS: tempo + duracao, lufsMix: lufsMix, lufsVocal: lufsVocal, lufsBase: lufsBase, vocalExpostoFrac: exposto))
                tempo += duracao
            }

            var plano = Plano(bpm: 120, secoes: secoesPlano)
            if g.sorte(0.4) { plano.tom = Tonalidade(tonica: g.inteiro(12), modo: g.escolher(Modo.allCases)) }
            let lufsGlobal: Double? = g.sorte(0.15) ? nil : -25.0 + Double(g.inteiro(220)) / 10.0
            let lufsAlvo = g.escolher([-14.0, -11.3, -10.0, -9.5])
            let metricas = MetricasDoRender(lufsIntegrado: lufsGlobal, lufsAlvo: lufsAlvo, picoDBFS: -3.0 + Double(g.inteiro(30)) / 10.0, secoes: metricasSecoes)

            let relatorio = julgarCritica(metricas, plano: plano, analise: analise)
            #expect(relatorio.ok == relatorio.problemas.isEmpty)
            for problema in relatorio.problemas {
                #expect(problemaPrevistoEmCriticaPy(problema), "problema inesperado: \(problema)")
            }
            for (entrada, saida) in zip(metricasSecoes, relatorio.secoes) {
                #expect(saida.vocalExpostoFrac >= 0 && saida.vocalExpostoFrac <= 1)
                #expect((saida.lufsMix == nil) == (entrada.lufsMix == nil))
            }

            // Ida e volta JSON de paraDict()
            let dict = relatorio.paraDict()
            let serializado = EscritorJSON.escrever(dict)
            let relido = try LeitorJSON.ler(serializado)
            #expect(relido == dict)
            #expect(relatorio.resumoTexto().split(separator: "\n", omittingEmptySubsequences: false).count
                    == 1 + relatorio.secoes.count + (relatorio.ok ? 1 : 1 + relatorio.problemas.count))
        }
    }
}
