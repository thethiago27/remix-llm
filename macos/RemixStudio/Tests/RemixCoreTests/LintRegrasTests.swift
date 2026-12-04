import Foundation
import Testing
@testable import RemixCore

// Tarefa 39.1 (Algoritmo 9, Função 12, Requisitos 41.1 a 41.4): cada uma das 13 regras do lint tem um caso que dispara e um que não dispara, sobre
// o plano base de `PlanosDeLint` (válido e sem achados). A Propriedade 30 fica em `LintTests` (39.2).

private func lint(_ plano: JSONValor, detalhes: DetalhesDaAnalise? = nil, flags: Set<FlagDoMotor.ID> = []) throws -> [AchadoDoLint] {
    lintMusical(plano, analise: try PlanosDeLint.analise(), detalhes: detalhes, stems: ["vocals", "drums", "bass", "other"], flags: flags,
                limiares: try Limiares.doBundle())
}

private func regras(_ achados: [AchadoDoLint]) -> [String] { achados.map(\.regra) }

private func comFx(_ plano: JSONValor, _ secao: Int, _ fx: [String]) -> JSONValor {
    PlanosDeLint.mudando(plano, secao: secao, "fx", .textos(fx))
}

@Suite("Lint musical: as 13 regras (39.1)")
struct LintRegrasTests {
    @Test("o plano base é válido e não tem achados; um plano inválido dá lista vazia")
    func baseEInvalido() throws {
        let analise = try PlanosDeLint.analise()
        let base = PlanosDeLint.base
        #expect(validarPlano(base, analise: analise, stems: nil).ok, "\(validarPlano(base, analise: analise, stems: nil).erros)")
        #expect(try lint(base).isEmpty)
        // inválido (compassos 12 na intro e bpm fora): o lint não opina, mesmo com o que dispararia num plano válido
        let invalido = PlanosDeLint.mudando(PlanosDeLint.mudando(base, secao: 3, "compassos", 12), "bpm", 500)
        #expect(!validarPlano(invalido, analise: analise, stems: nil).ok)
        #expect(try lint(invalido).isEmpty)
        #expect(try lint("não é plano").isEmpty)
    }

    @Test("L-FRASE-8: seção fora de múltiplos de 8 dispara; breque e virada de 4 compassos não")
    func frase8() throws {
        let doze = PlanosDeLint.mudando(PlanosDeLint.base, secao: 3, "compassos", 12)
        let achados = try lint(doze)
        #expect(regras(achados) == ["L-FRASE-8"])
        #expect(achados.first?.secoes == [3] && achados.first?.severidade == .aviso && achados.first?.limiar == "L-FRASE-COMPASSOS")
        #expect(achados.first?.skill == "forma-e-fraseado#frases-de-8-compassos")
        var breque = PlanosDeLint.mudando(PlanosDeLint.base, secao: 5, "compassos", 4)
        breque = PlanosDeLint.mudando(breque, secao: 5, "nome", "breque_1")
        #expect(!regras(try lint(breque)).contains("L-FRASE-8"))
        let virada = PlanosDeLint.mudando(PlanosDeLint.mudando(PlanosDeLint.base, secao: 4, "compassos", 4), secao: 4, "nome", "virada")
        #expect(!regras(try lint(virada)).contains("L-FRASE-8"))
    }

    @Test("L-DROP-CURTO: drop abaixo de L-DROP-MIN ou mais curto que o build anterior dispara; drop do tamanho do build não")
    func dropCurto() throws {
        let curto = PlanosDeLint.mudando(PlanosDeLint.base, secao: 3, "compassos", 8)
        #expect(!regras(try lint(curto)).contains("L-DROP-CURTO"))  // 8 = L-DROP-MIN e igual ao build_1
        let quatro = PlanosDeLint.mudando(PlanosDeLint.base, secao: 6, "compassos", 4)
        let achados = try lint(quatro).filter { $0.regra == "L-DROP-CURTO" }
        #expect(achados.map(\.secoes) == [[6]] && achados.first?.severidade == .forte && achados.first?.limiar == "L-DROP-MIN")
        let buildLongo = PlanosDeLint.mudando(PlanosDeLint.mudando(PlanosDeLint.base, secao: 5, "compassos", 16), secao: 6, "compassos", 8)
        #expect(try lint(buildLongo).filter { $0.regra == "L-DROP-CURTO" }.map(\.secoes) == [[6]])
    }

    @Test("L-EMPILHAMENTO: build ou breque com mais de L-FX-POR-BUILD efeitos de tensão dispara; o campo breque conta; um drop cheio não")
    func empilhamento() throws {
        let tres = comFx(PlanosDeLint.base, 2, ["filtro_fechando", "riser", "sirene"])
        let achados = try lint(tres).filter { $0.regra == "L-EMPILHAMENTO" }
        #expect(achados.map(\.secoes) == [[2]] && achados.first?.limiar == "L-FX-POR-BUILD" && achados.first?.severidade == .forte)
        #expect(achados.first?.skill == "tensao-e-drop#um-recurso-dominante-por-build")
        // breque do formato 2 com dois efeitos: três recursos de tensão
        var breque = PlanosDeLint.mudando(PlanosDeLint.base, secao: 5, "fx", .textos(["rolo_de_caixa", "riser"]))
        breque = PlanosDeLint.mudando(breque, secao: 5, "breque", ["tempos": 1, "cauda": true])
        #expect(try lint(breque).filter { $0.regra == "L-EMPILHAMENTO" }.map(\.secoes) == [[5]])
        let dropCheio = comFx(PlanosDeLint.base, 3, ["impacto", "riser", "sirene", "filtro_fechando"])
        #expect(!regras(try lint(dropCheio)).contains("L-EMPILHAMENTO"))
    }

    @Test("L-BUILDS-IGUAIS: todos os builds com o mesmo conjunto de efeitos dispara; um build só, ou conjuntos diferentes, não")
    func buildsIguais() throws {
        let iguais = comFx(PlanosDeLint.base, 5, ["riser", "filtro_fechando"])
        let achados = try lint(iguais).filter { $0.regra == "L-BUILDS-IGUAIS" }
        #expect(achados.map(\.secoes) == [[2, 5]] && achados.first?.limiar == "L-BUILDS-IGUAIS-MIN")
        let umSo = PlanosDeLint.mudando(iguais, secao: 5, "nome", "verso")
        #expect(!regras(try lint(umSo)).contains("L-BUILDS-IGUAIS"))
        #expect(!regras(try lint(PlanosDeLint.base)).contains("L-BUILDS-IGUAIS"))
    }

    @Test("L-ROLO-E-BREQUE: rolo de kick em semicolcheias no último compasso com pausa_antes_do_drop dispara; sem a pausa, ou sem o rolo, não")
    func roloEBreque() throws {
        // 32 passos: o compasso 8 (ímpar a partir de 0) toca a segunda metade, com 8 semicolcheias seguidas
        let rolo = PlanosDeLint.mudando(PlanosDeLint.base, secao: 5, "kick", "x...x...x...x...x.x.x.x.xxxxxxxx")
        let achados = try lint(rolo).filter { $0.regra == "L-ROLO-E-BREQUE" }
        #expect(achados.map(\.secoes) == [[5]] && achados.first?.severidade == .aviso && achados.first?.limiar == "L-ROLO-SEMICOLCHEIAS")
        #expect(!regras(try lint(comFx(rolo, 5, ["rolo_de_caixa"]))).contains("L-ROLO-E-BREQUE"))
        // o rolo só na primeira metade (compassos pares): o último compasso não rola
        let soNoPar = PlanosDeLint.mudando(PlanosDeLint.base, secao: 5, "kick", "x.x.x.x.xxxxxxxxx...x...x...x...")
        #expect(!regras(try lint(soNoPar)).contains("L-ROLO-E-BREQUE"))
    }

    @Test("L-FONTE-REPETIDA: a mesma fonte vocal em mais seções que L-FONTE-MAX dispara; até o limite, não")
    func fonteRepetida() throws {
        var plano = PlanosDeLint.mudando(PlanosDeLint.base, secao: 5, "fonte", "S2")
        #expect(!regras(try lint(plano)).contains("L-FONTE-REPETIDA"))  // S2 em 3 seções
        plano = PlanosDeLint.mudando(plano, secao: 6, "fonte", "S2")
        let achados = try lint(plano).filter { $0.regra == "L-FONTE-REPETIDA" }
        #expect(achados.map(\.secoes) == [[2, 4, 5, 6]] && achados.first?.limiar == "L-FONTE-MAX")
        #expect(achados.first?.explicacao.contains("S2") == true)
    }

    @Test("L-KICK-808: o 808 no mesmo padrão do kick, sem grave.dono e sem F-GRAVE-DUCK, dispara; com a flag, com o dono ou com outro timbre, não")
    func kick808() throws {
        let junto = PlanosDeLint.mudando(PlanosDeLint.base, secao: 3, "baixo", ["padrao": .texto(PlanosDeLint.quatro), "timbre": "808"])
        let achados = try lint(junto).filter { $0.regra == "L-KICK-808" }
        #expect(achados.map(\.secoes) == [[3]] && achados.first?.severidade == .forte && achados.first?.limiar == "L-KICK-808-COINCIDENCIA")
        #expect(achados.first?.skill == "grave-808-e-kick#padroes-do-kick-e-do-808")
        #expect(try lint(junto, flags: ["F-GRAVE-DUCK"]).filter { $0.regra == "L-KICK-808" }.isEmpty)
        let comDono = PlanosDeLint.mudando(junto, secao: 3, "grave", ["dono": "kick"])
        #expect(try lint(comDono).filter { $0.regra == "L-KICK-808" }.isEmpty)
        let sintetizado = PlanosDeLint.mudando(PlanosDeLint.base, secao: 3, "baixo", ["padrao": .texto(PlanosDeLint.quatro), "timbre": "sintetizado"])
        #expect(try lint(sintetizado).filter { $0.regra == "L-KICK-808" }.isEmpty)
        // 16 contra 32 passos: o 808 de 16 repete nos dois compassos e cai todo nos kicks de 32
        let dezesseis = PlanosDeLint.mudando(PlanosDeLint.mudando(junto, secao: 3, "kick", "x...x...x...x...x...x...x...x.xx"), secao: 3, "baixo",
                                             ["padrao": .texto(PlanosDeLint.quatro), "timbre": "808"])
        #expect(try lint(dezesseis).filter { $0.regra == "L-KICK-808" }.map(\.secoes) == [[3]])
    }

    @Test("L-808-CONFIANCA: 808 com seguir_original acima de L-808-VOL sobre compassos de baixo com pouca confiança dispara; sem detalhes não")
    func oitoZeroOitoConfianca() throws {
        let analise = try PlanosDeLint.analise()
        let alto = PlanosDeLint.mudando(PlanosDeLint.base, secao: 3, "baixo",
                                        ["padrao": .texto(PlanosDeLint.contratempo), "timbre": "808", "seguir_original": true, "volume": 1.45])
        var fraco = DetalhesSinteticos()
        fraco.confianca = { k in (24..<32).contains(k) ? 0.2 : 1.0 }  // S3, a fonte do drop_1
        let achados = try lint(alto, detalhes: try fraco.detalhes(para: analise)).filter { $0.regra == "L-808-CONFIANCA" }
        #expect(achados.map(\.secoes) == [[3]] && achados.first?.limiar == "L-808-VOL" && achados.first?.severidade == .forte)
        #expect(try lint(alto).filter { $0.regra == "L-808-CONFIANCA" }.isEmpty)
        #expect(try lint(alto, detalhes: try DetalhesSinteticos().detalhes(para: analise)).filter { $0.regra == "L-808-CONFIANCA" }.isEmpty)
        let noLimite = PlanosDeLint.mudando(alto, secao: 3, "baixo",
                                            ["padrao": .texto(PlanosDeLint.contratempo), "timbre": "808", "seguir_original": true, "volume": 1.2])
        #expect(try lint(noLimite, detalhes: try fraco.detalhes(para: analise)).filter { $0.regra == "L-808-CONFIANCA" }.isEmpty)
    }

    @Test("L-HARMONIA-EM-TUDO: harmonia_original em build e break e em mais de L-HARM-FRAC das seções dispara; só nos drops, não")
    func harmoniaEmTudo() throws {
        var plano = PlanosDeLint.base
        for i in [2, 3, 4, 5] { plano = PlanosDeLint.mudando(plano, secao: i, "harmonia_original", true) }
        let achados = try lint(plano).filter { $0.regra == "L-HARMONIA-EM-TUDO" }
        #expect(achados.map(\.secoes) == [[2, 3, 4, 5]] && achados.first?.limiar == "L-HARM-FRAC" && achados.first?.severidade == .aviso)
        #expect(achados.first?.skill == "espaco-da-voz#harmonia_original-como-cama")
        var semBreak = PlanosDeLint.base
        for i in [2, 3, 5, 6] { semBreak = PlanosDeLint.mudando(semBreak, secao: i, "harmonia_original", true) }
        #expect(!regras(try lint(semBreak)).contains("L-HARMONIA-EM-TUDO"))
        var soDrops = PlanosDeLint.base
        for i in [3, 6] { soDrops = PlanosDeLint.mudando(soDrops, secao: i, "harmonia_original", true) }
        #expect(!regras(try lint(soDrops)).contains("L-HARMONIA-EM-TUDO"))
    }

    @Test("L-TOM-SEM-MARGEM: tom diferente da análise com margem abaixo de L-TOM-MARGEM dispara; com margem larga, sem detalhes ou com o tom da análise, não")
    func tomSemMargem() throws {
        let analise = try PlanosDeLint.analise()
        let menor = PlanosDeLint.mudando(PlanosDeLint.base, "tom", ["tonica": "Dó", "modo": "menor"])
        var estreita = DetalhesSinteticos()
        estreita.margem = 0.006
        let achados = try lint(menor, detalhes: try estreita.detalhes(para: analise)).filter { $0.regra == "L-TOM-SEM-MARGEM" }
        #expect(achados.count == 1 && achados.first?.secoes == [] && achados.first?.limiar == "L-TOM-MARGEM")
        #expect(try lint(menor, detalhes: try DetalhesSinteticos().detalhes(para: analise)).filter { $0.regra == "L-TOM-SEM-MARGEM" }.isEmpty)
        #expect(try lint(menor).filter { $0.regra == "L-TOM-SEM-MARGEM" }.isEmpty)
        let mesmo = PlanosDeLint.mudando(PlanosDeLint.base, "tom", ["tonica": "Dó", "modo": "maior"])
        #expect(try lint(mesmo, detalhes: try estreita.detalhes(para: analise)).filter { $0.regra == "L-TOM-SEM-MARGEM" }.isEmpty)
    }

    @Test("L-SWING-VOZ-RETA: swing acima de L-SWING-MAX com voz normal dispara (sugestão); no limite, ou sem voz normal, não")
    func swingVozReta() throws {
        let achados = try lint(PlanosDeLint.mudando(PlanosDeLint.base, "swing", 0.12)).filter { $0.regra == "L-SWING-VOZ-RETA" }
        #expect(achados.map(\.secoes) == [[3, 4, 6]] && achados.first?.severidade == .sugestao && achados.first?.limiar == "L-SWING-MAX")
        #expect(try lint(PlanosDeLint.mudando(PlanosDeLint.base, "swing", 0.1)).isEmpty)
        var semNormal = PlanosDeLint.mudando(PlanosDeLint.base, "swing", 0.2)
        for i in [3, 4, 6] { semNormal = PlanosDeLint.mudando(semNormal, secao: i, "vocal", "stutter") }
        #expect(try lint(semNormal).filter { $0.regra == "L-SWING-VOZ-RETA" }.isEmpty)
    }

    @Test("L-FONTE-SEM-TRAVA: fonte com bloco de grade de contraste abaixo do limiar dispara; sem detalhes, ou com a grade travada, não")
    func fonteSemTrava() throws {
        let analise = try PlanosDeLint.analise()
        var solta = DetalhesSinteticos()
        solta.contraste = { primeiro in primeiro == 24 ? 1.3 : 6.0 }  // S3 (compassos 24 a 31)
        let achados = try lint(PlanosDeLint.base, detalhes: try solta.detalhes(para: analise)).filter { $0.regra == "L-FONTE-SEM-TRAVA" }
        #expect(achados.map(\.secoes) == [[3]] && achados.first?.limiar == "L-GRADE-LOCAL-CONTRASTE-MIN" && achados.first?.severidade == .aviso)
        #expect(try lint(PlanosDeLint.base).filter { $0.regra == "L-FONTE-SEM-TRAVA" }.isEmpty)
        #expect(try lint(PlanosDeLint.base, detalhes: try DetalhesSinteticos().detalhes(para: analise)).isEmpty)
    }

    @Test("L-ESTICAMENTO: a razão de BPM fora de L-ESTICAMENTO-MIN a -MAX nas seções de voz normal ou em loop dispara; dentro, não")
    func esticamento() throws {
        let acima = try lint(PlanosDeLint.mudando(PlanosDeLint.base, "bpm", 132)).filter { $0.regra == "L-ESTICAMENTO" }
        #expect(acima.map(\.secoes) == [[3, 4, 6]] && acima.first?.limiar == "L-ESTICAMENTO-MAX")
        let abaixo = try lint(PlanosDeLint.mudando(PlanosDeLint.base, "bpm", 104)).filter { $0.regra == "L-ESTICAMENTO" }
        #expect(abaixo.map(\.secoes) == [[3, 4, 6]] && abaixo.first?.limiar == "L-ESTICAMENTO-MIN")
        #expect(try lint(PlanosDeLint.mudando(PlanosDeLint.base, "bpm", 125)).isEmpty)
    }

    @Test("ordem: severidade, primeira seção e regra; o lint não muda o plano nem a validação")
    func ordemEPureza() throws {
        let analise = try PlanosDeLint.analise()
        var plano = PlanosDeLint.mudando(PlanosDeLint.base, "swing", 0.12)
        plano = PlanosDeLint.mudando(plano, secao: 3, "compassos", 12)
        plano = comFx(plano, 2, ["filtro_fechando", "riser", "sirene"])
        plano = PlanosDeLint.mudando(plano, secao: 6, "baixo", ["padrao": .texto(PlanosDeLint.quatro), "timbre": "808"])
        let antes = validarPlano(plano, analise: analise, stems: nil)
        let achados = try lint(plano)
        #expect(regras(achados) == ["L-EMPILHAMENTO", "L-KICK-808", "L-FRASE-8", "L-SWING-VOZ-RETA"])
        #expect(validarPlano(plano, analise: analise, stems: nil) == antes)
        #expect(try lint(plano) == achados)
        let json = lintComoJSON(achados)
        #expect(json["resumo"] == ["forte": 2, "aviso": 1, "sugestao": 1])
    }
}
