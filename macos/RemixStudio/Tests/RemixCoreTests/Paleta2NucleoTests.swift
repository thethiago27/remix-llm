import Foundation
import Testing
@testable import RemixCore

// Tarefa 46.8c (design de 08/12/2026, seção 5.3, D23): a paleta 2 no núcleo. A validação só aceita os valores novos com a `F-PALETA-2` entre as
// flags do job, e sem ela diz a flag na mensagem; as mensagens de sempre não mudam. O schema de `obter_schema_plano` só os lista com a flag. Quem
// engolia a validação (o lint, os reparos do verificador, as ferramentas, a revisão) recebe as flags, para um plano da paleta 2 não perder o
// lint em silêncio. A partitura derivada de um plano da paleta 2 valida e abre na aba.

private let comAPaleta: Set<FlagDoMotor.ID> = [LimitesDoPlano.flagDaPaleta2]

/// O plano base do lint com uma mudança na seção `i` (de 0).
private func mudando(_ secao: Int, _ mudar: (inout ObjetoJSON) -> Void) -> JSONValor {
    guard case .objeto(var raiz) = PlanosDeLint.base, case .lista(var secoes)? = raiz["secoes"], case .objeto(var s) = secoes[secao] else {
        return .nulo
    }
    mudar(&s)
    secoes[secao] = .objeto(s)
    raiz["secoes"] = .lista(secoes)
    return .objeto(raiz)
}

private func comSinte(_ instrumento: String, naSecao secao: Int = 3) -> JSONValor {
    mudando(secao) { $0["sintes"] = .lista([["instrumento": .texto(instrumento), "papel": "acordes", "padrao": "x...x...x...x...", "graus": [1, 6, 4, 5]]]) }
}

private func comTimbre(_ timbre: String, naSecao secao: Int = 3) -> JSONValor {
    mudando(secao) { s in
        var baixo: ObjetoJSON = if case .objeto(let b)? = s["baixo"] { b } else { ObjetoJSON() }
        baixo["padrao"] = baixo["padrao"] ?? "x.x.x.x.x.x.x.x."
        baixo["timbre"] = .texto(timbre)
        s["baixo"] = .objeto(baixo)
    }
}

private func comFx(_ fx: [String], naSecao secao: Int = 2) -> JSONValor { mudando(secao) { $0["fx"] = .textos(fx) } }

private func comKit(_ nome: String) -> JSONValor {
    guard case .objeto(var raiz) = PlanosDeLint.base else { return .nulo }
    raiz["kit"] = .texto(nome)
    return .objeto(raiz)
}

@Suite("Paleta 2 no núcleo (46.8c)")
struct Paleta2NucleoTests {
    let analise: Analise

    init() throws { analise = try PlanosDeLint.analise() }

    func erros(_ dados: JSONValor, flags: Set<FlagDoMotor.ID> = []) -> [String] {
        validarPlano(dados, analise: analise, stems: nil, flags: flags).erros
    }

    @Test("as listas: a paleta 2 no fim de cada enum do Swift, nas mesmas ordens das listas da validação; as listas de sempre não mudam")
    func listas() {
        #expect(Instrumento.allCases.filter(\.daPaleta2).map(\.rawValue) == LimitesDoPlano.instrumentosDaPaleta2)
        #expect(Kit.allCases.filter(\.daPaleta2).map(\.rawValue) == LimitesDoPlano.kitsDaPaleta2)
        #expect(TimbreDoBaixo.allCases.filter(\.daPaleta2).map(\.rawValue) == LimitesDoPlano.timbresDoBaixoDaPaleta2)
        #expect(Efeito.allCases.filter(\.daPaleta2).map(\.rawValue) == LimitesDoPlano.efeitosDaPaleta2)
        #expect(LimitesDoPlano.instrumentos == ["supersaw", "pluck", "piano", "orgao"] && LimitesDoPlano.timbresDoBaixo == ["sintetizado", "808", "slap"])
        #expect(LimitesDoPlano.kits == ["house", "funk"] && LimitesDoPlano.kitsDisponiveis(flags: []) == LimitesDoPlano.kits
               && LimitesDoPlano.kitsDisponiveis(flags: comAPaleta) == ["house", "funk", "rock"])
        #expect(LimitesDoPlano.efeitos.count == 9 && !LimitesDoPlano.efeitos.contains("downlifter"))
        #expect(LimitesDoPlano.instrumentos(flags: []) == LimitesDoPlano.instrumentos)
        #expect(LimitesDoPlano.instrumentos(flags: comAPaleta) == LimitesDoPlano.instrumentos + LimitesDoPlano.instrumentosDaPaleta2)
    }

    @Test("sem a flag, cada valor da paleta 2 é recusado com a mensagem que diz a flag; com ela, o plano valida",
          arguments: LimitesDoPlano.instrumentosDaPaleta2.map { ("instrumento", $0) } + LimitesDoPlano.kitsDaPaleta2.map { ("kit", $0) }
              + LimitesDoPlano.timbresDoBaixoDaPaleta2.map { ("timbre", $0) } + LimitesDoPlano.efeitosDaPaleta2.map { ("fx", $0) })
    func recusaSemAFlag(campo: String, valor: String) throws {
        let dados = campo == "instrumento" ? comSinte(valor) : campo == "kit" ? comKit(valor) : campo == "timbre" ? comTimbre(valor) : comFx(["riser", valor])
        #expect(erros(PlanosDeLint.base).isEmpty)
        let semFlag = erros(dados)
        let esperado = campo == "instrumento" ? "instrumento '\(valor)' só vale com a flag F-PALETA-2."
            : campo == "kit" ? "kit '\(valor)' só vale com a flag F-PALETA-2."
            : campo == "timbre" ? "baixo.timbre '\(valor)' só vale com a flag F-PALETA-2." : "fx '\(valor)' só vale com a flag F-PALETA-2."
        #expect(semFlag.count == 1 && semFlag[0].hasSuffix(esperado), "\(semFlag)")
        #expect(erros(dados, flags: comAPaleta).isEmpty, "\(erros(dados, flags: comAPaleta))")
        #expect(erros(dados, flags: ["F-GRAVE-DUCK"]) == semFlag, "outra flag não libera a paleta 2")
    }

    @Test("as mensagens de sempre: um valor desconhecido lista a paleta de hoje sem a flag e a de hoje mais a 2 com ela")
    func mensagensDeSempre() {
        let violino = erros(comSinte("violino"))
        #expect(violino.count == 1 && violino[0].hasSuffix("instrumento deve ser um de supersaw, pluck, piano, orgao."), "\(violino)")
        let comFlag = erros(comSinte("violino"), flags: comAPaleta)
        #expect(comFlag.count == 1 && comFlag[0].hasSuffix("instrumento deve ser um de supersaw, pluck, piano, orgao, pad, stab, lead, acid, sino, guitarra."),
                "\(comFlag)")
        #expect(erros(comKit("violino"), flags: comAPaleta).first?.hasSuffix("kit deve ser um de house, funk, rock.") == true)
        let fx = erros(comFx(["riser", "eco"]))
        #expect(fx.count == 1 && fx[0].hasSuffix("fx deve ser uma lista com itens de filtro_abrindo, filtro_fechando, riser, virada, pausa_antes_do_drop, reverb_no_vocal, sirene, rolo_de_caixa, impacto."),
                "\(fx)")
        let misturado = erros(comFx(["eco", "downlifter"]))
        #expect(misturado.count == 1 && misturado[0].contains("fx deve ser uma lista"), "um desconhecido junto da paleta 2: a mensagem de sempre (\(misturado))")
        let timbre = erros(comTimbre("tuba"))
        #expect(timbre.count == 1 && timbre[0].hasSuffix("baixo.timbre deve ser um de sintetizado, 808, slap."), "\(timbre)")
    }

    @Test("com a flag, parada_de_fita com pausa_antes_do_drop ou com breque na mesma seção é recusada; separadas, validam")
    func paradaComPausa() {
        let juntas = erros(comFx(["parada_de_fita", "pausa_antes_do_drop"]), flags: comAPaleta)
        #expect(juntas.count == 1 && juntas[0].hasSuffix("parada_de_fita e pausa_antes_do_drop na mesma seção; use um só."), "\(juntas)")
        #expect(erros(comFx(["parada_de_fita"]), flags: comAPaleta).isEmpty)
        // o breque (F-BREQUE-COM-CAUDA) também age no último tempo
        let ambas: Set<FlagDoMotor.ID> = [LimitesDoPlano.flagDaPaleta2, "F-BREQUE-COM-CAUDA"]
        let comBreque = PlanosDeLint.mudando(comFx(["parada_de_fita"]), secao: 3, "breque", ["tempos": 1])
        let breque = erros(comBreque, flags: ambas)
        #expect(breque.count == 1 && breque[0].hasSuffix("breque e parada_de_fita na mesma seção; use um só."), "\(breque)")
        let separados = PlanosDeLint.mudando(comFx(["parada_de_fita"]), secao: 2, "breque", ["tempos": 1])
        #expect(erros(separados, flags: ambas).isEmpty, "\(erros(separados, flags: ambas))")
    }

    @Test("o editor do plano valida com as flags da Saída")
    func editor() {
        let texto = EscritorJSON.escrever(comSinte("pad"), indentacao: 2)
        guard case .reprovado(let semFlag) = EditorDoPlano.verificar(texto, analise: analise, stems: nil) else {
            Issue.record("o editor aprovou o pad sem a flag")
            return
        }
        #expect(semFlag.contains { $0.hasSuffix("instrumento 'pad' só vale com a flag F-PALETA-2.") })
        guard case .aprovado = EditorDoPlano.verificar(texto, analise: analise, stems: nil, flags: comAPaleta) else {
            Issue.record("o editor recusou o pad com a flag")
            return
        }
    }

    @Test("o schema de obter_schema_plano: sem a flag, os enums de sempre; com ela, a paleta 2 no fim deles, e o resto do schema igual")
    func schema() throws {
        let secao = ["properties", "secoes", "items", "properties"]
        let instrumento = secao + ["sintes", "items", "properties", "instrumento"], timbre = secao + ["baixo", "properties", "timbre"]
        let kit = ["properties", "kit"], fx = secao + ["fx"]
        func valor(_ schema: JSONValor, _ caminho: [String]) -> JSONValor? {
            caminho.reduce(Optional(schema)) { atual, chave in if case .objeto(let o)? = atual { o[chave] } else { nil } }
        }
        let sem = SchemaDoFormato2.para(analise, stems: nil, flags: []), com = SchemaDoFormato2.para(analise, stems: nil, flags: comAPaleta)
        #expect(valor(sem, instrumento + ["enum"]) == .textos(LimitesDoPlano.instrumentos))
        #expect(valor(sem, kit + ["enum"]) == .textos(LimitesDoPlano.kits))
        #expect(valor(sem, timbre + ["enum"]) == .textos(LimitesDoPlano.timbresDoBaixo))
        #expect(valor(sem, fx + ["items", "enum"]) == .textos(LimitesDoPlano.efeitos))
        #expect(valor(com, instrumento + ["enum"]) == .textos(LimitesDoPlano.instrumentos + LimitesDoPlano.instrumentosDaPaleta2))
        #expect(valor(com, kit + ["enum"]) == .textos(LimitesDoPlano.kits + LimitesDoPlano.kitsDaPaleta2))
        #expect(valor(com, timbre + ["enum"]) == .textos(LimitesDoPlano.timbresDoBaixo + LimitesDoPlano.timbresDoBaixoDaPaleta2))
        #expect(valor(com, fx + ["items", "enum"]) == .textos(LimitesDoPlano.efeitos + LimitesDoPlano.efeitosDaPaleta2))
        for caminho in [instrumento, kit, timbre, fx] {
            if case .texto(let d)? = valor(com, caminho + ["description"]) { #expect(d.contains("F-PALETA-2")) } else { Issue.record("\(caminho): sem descrição") }
        }
        #expect(valor(sem, timbre + ["description"]).map { if case .texto(let d) = $0 { !d.contains("F-PALETA-2") } else { false } } == true)
        // fora dos quatro nós alterados pela flag, o schema com a flag é o de sem ela
        func semOsNos(_ s: JSONValor) -> JSONValor {
            [instrumento, kit, timbre, fx].reduce(s) { atual, caminho in atual.atualizando(caminho) { _ in .nulo } }
        }
        #expect(semOsNos(com) == semOsNos(sem))
        #expect(SchemaDoFormato2.para(analise, stems: nil, flags: ["F-GRAVE-DUCK"]) != sem, "a flag do grave continua mudando o schema")
    }

    @Test("o lint de um plano da paleta 2 com a flag não some: ele roda como o do mesmo plano com o supersaw")
    func lint() throws {
        let limiares = try Limiares.doBundle()
        func achados(_ dados: JSONValor, flags: Set<FlagDoMotor.ID>) -> [String] {
            lintMusical(dados, analise: analise, detalhes: nil, stems: nil, flags: flags, limiares: limiares).map(\.regra)
        }
        // o drop_1 com 12 compassos dispara a L-FRASE-8, que não depende dos sintes
        func comDoze(_ dados: JSONValor) -> JSONValor { PlanosDeLint.mudando(dados, secao: 3, "compassos", 12) }
        let base = achados(comDoze(comSinte("supersaw")), flags: comAPaleta)
        #expect(base.contains("L-FRASE-8"), "\(base)")
        #expect(achados(comDoze(comSinte("pad")), flags: comAPaleta) == base)
        #expect(achados(comDoze(comFx(["parada_de_fita"], naSecao: 4)), flags: comAPaleta).contains("L-FRASE-8"))
        #expect(achados(comDoze(comSinte("pad")), flags: []).isEmpty, "sem a flag, o plano não valida e o lint não roda")
    }

    @Test("a partitura derivada de um plano com pad, lead, reese e downlifter valida, volta igual do JSON e mostra os valores novos na aba")
    func partitura() throws {
        var dados = comSinte("pad")
        dados = { () -> JSONValor in
            guard case .objeto(var raiz) = dados, case .lista(var secoes)? = raiz["secoes"], case .objeto(var s) = secoes[3] else { return dados }
            if case .lista(var sintes)? = s["sintes"] {
                sintes.append(["instrumento": "lead", "papel": "melodia", "padrao": "x.x.x.x.x.x.x.x.", "graus": [1, 3, 5, 8]])
                s["sintes"] = .lista(sintes)
            }
            var baixo: ObjetoJSON = if case .objeto(let b)? = s["baixo"] { b } else { ObjetoJSON() }
            baixo["padrao"] = baixo["padrao"] ?? "x.x.x.x.x.x.x.x."
            baixo["timbre"] = "reese"
            s["baixo"] = .objeto(baixo)
            s["fx"] = ["downlifter"]
            secoes[3] = .objeto(s)
            raiz["secoes"] = .lista(secoes)
            return .objeto(raiz)
        }()
        #expect(erros(dados, flags: comAPaleta).isEmpty, "\(erros(dados, flags: comAPaleta))")
        let plano = try Plano(json: dados)
        let derivada = Partitura.derivar(de: plano)
        let quarta = derivada.secoes[3]
        #expect(quarta.naipes[.harmonia]?.contains("pad") == true && quarta.naipes[.melodia]?.contains("lead") == true, "\(quarta.naipes)")
        #expect(quarta.naipes[.grave] == ["reese"] && quarta.naipes[.transicao] == ["downlifter"], "\(quarta.naipes)")
        #expect(Partitura.validar(derivada.paraJSON(), analise: analise, modo: .derivada).ok)
        #expect(try Partitura(json: derivada.paraJSON(), analise: analise) == derivada)
        #expect(derivada.diferencasDeOrquestracao(com: plano).isEmpty)
        let quadro = QuadroDaPartitura(derivada)
        let linhas = Dictionary(uniqueKeysWithValues: quadro.linhas.map { ($0.naipe, $0.celulas) })
        #expect(linhas["Grave"]?[3] == "reese" && linhas["Transição"]?[3] == "downlifter", "\(linhas)")
    }
}
