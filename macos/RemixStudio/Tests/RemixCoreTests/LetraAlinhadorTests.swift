import Foundation
import PropertyBased
import Testing
@testable import RemixCore

// Feature da Letra — ondas 3–6: grade/seções (5.3, Property 6), Letra Colada (5.4, Properties 4 e 5), Ganchos (5.5, Property 8) e
// o Alinhador completo (5.6, Property 7).

private func analisePadrao() -> Analise {
    let inicios = (0...32).map { Double($0) * 2 }   // 32 compassos de 2 s
    let secoes = [
        Secao(id: "S1", rotulo: "A", compassoInicio: 0, compassos: 8, energia: 0.4, vocal: 0.6),
        Secao(id: "S2", rotulo: "B", compassoInicio: 8, compassos: 8, energia: 0.8, vocal: 0.9),
        Secao(id: "S3", rotulo: "A", compassoInicio: 16, compassos: 8, energia: 0.5, vocal: 0.7),
        Secao(id: "S4", rotulo: "B", compassoInicio: 24, compassos: 8, energia: 0.9, vocal: 0.9),
    ]
    return Analise(bpm: 120, tonalidade: Tonalidade(tonica: 0, modo: .maior), iniciosCompasso: inicios, secoes: secoes, duracao: 64)
}

/// Transcrição monótona a partir de uma lista de palavras, começando em `inicio`.
private func transcricaoDe(_ palavras: [(String, Double?)], inicio: Double = 0) -> TranscricaoDaVoz {
    var t = inicio
    let ps = palavras.map { (texto, conf) -> PalavraTranscrita in
        let p = PalavraTranscrita(texto: texto, inicio: t, fim: t + 0.4, confianca: conf); t += 0.6; return p
    }
    return TranscricaoDaVoz(transcritor: "falso", idioma: "pt-BR", palavras: ps)
}

@Suite("Letra · Grade e seções (5.3, Property 6)")
struct GradeESecoesTests {
    @Test("seção pelo ponto médio, com bordas na primeira e na última")
    func exemplo() {
        let a = analisePadrao()
        #expect(AlinhadorDaLetra.secaoNoPontoMedio(1, a) == "S1")     // 1 s ∈ [0,16)
        #expect(AlinhadorDaLetra.secaoNoPontoMedio(20, a) == "S2")    // 20 s ∈ [16,32)
        #expect(AlinhadorDaLetra.secaoNoPontoMedio(-5, a) == "S1")    // antes de tudo → primeira
        #expect(AlinhadorDaLetra.secaoNoPontoMedio(999, a) == "S4")   // depois de tudo → última
    }

    @Test("Property 6: a seção contém o ponto médio, ou é a primeira/última nos extremos")
    func property6() async {
        let a = analisePadrao()
        await propertyCheck(count: 100, input: Gen.double(in: -10...80)) { t in
            guard let id = AlinhadorDaLetra.secaoNoPontoMedio(t, a), let s = a.secao(id) else { return }
            let ini = a.iniciosCompasso[s.compassoInicio]
            let fim = a.iniciosCompasso[min(s.compassoInicio + s.compassos, a.iniciosCompasso.count - 1)]
            if t < a.iniciosCompasso[a.secoes.first!.compassoInicio] { #expect(id == "S1") }
            else if t >= a.iniciosCompasso[a.secoes.last!.compassoInicio + a.secoes.last!.compassos] { #expect(id == "S4") }
            else { #expect(t >= ini && t < fim) }
        }
    }
}

@Suite("Letra · Letra Colada (5.4, Properties 4 e 5)")
struct LetraColadaAlinhadaTests {
    @Test("a palavra colada casada herda os tempos e fica ancorada; sem par, interpola")
    func anchoragem() {
        let colada = LetraColada.ler("vai embora agora")
        let transcricao = transcricaoDe([("vai", 0.9), ("embora", 0.8), ("hoje", 0.7)])   // "agora" não casa com "hoje"
        let r = AlinhadorDaLetra.alinhar(transcricao: transcricao, analise: analisePadrao(), colada: colada,
                                         idioma: "pt-BR", como: .fixado, transcritor: "falso")
        #expect(r.origem == .colada)
        let palavras = r.linhas.filter { $0.origem == .colada }.flatMap(\.palavras)
        #expect(palavras.map(\.texto) == ["vai", "embora", "agora"])
        #expect(palavras[0].ancorada == true && palavras[1].ancorada == true)
        #expect(palavras[2].ancorada == false)   // "agora" interpolada
        #expect(r.fracaoAncorada.map { $0 >= 2.0 / 3.0 - 1e-9 } == true)
    }

    @Test("Property 4 e 5: toda palavra colada aparece uma vez na ordem, com inícios não decrescentes")
    func property4e5() async {
        let vocab = ["vai", "embora", "agora", "amor", "noite", "rua", "ola", "coracao"]
        await propertyCheck(count: 60, input: Gen.int(in: 2...6), Gen.uint64(in: 0...3_000_000)) { nLinhas, semente in
            var estado = semente &* 2_862_933_555_777_941_757 &+ 3_037_000_493
            func prox() -> UInt64 { estado = estado &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407; return estado >> 11 }

            var tokens: [String] = []
            var linhasTexto: [String] = []
            for _ in 0..<nLinhas {
                let nw = 1 + Int(prox() % 4)
                let ws = (0..<nw).map { _ in vocab[Int(prox() % UInt64(vocab.count))] }
                tokens.append(contentsOf: ws); linhasTexto.append(ws.joined(separator: " "))
            }
            let colada = LetraColada.ler(linhasTexto.joined(separator: "\n"))
            // Transcrição: alguns tokens trocados, em ordem de tempo.
            let transcritas = tokens.map { tok -> (String, Double?) in (prox() % 3 == 0 ? vocab[Int(prox() % UInt64(vocab.count))] : tok, 0.8) }
            let transcricao = transcricaoDe(transcritas)

            let r = AlinhadorDaLetra.alinhar(transcricao: transcricao, analise: analisePadrao(), colada: colada,
                                             idioma: "pt-BR", como: .fixado, transcritor: "falso")
            let palavras = r.linhas.filter { $0.origem == .colada }.flatMap(\.palavras)
            #expect(palavras.map(\.texto) == colada.flatMap(\.palavras))        // Property 4: uma vez, na ordem
            let inicios = palavras.compactMap(\.inicio)
            for k in 1..<max(inicios.count, 1) where k < inicios.count { #expect(inicios[k] >= inicios[k - 1] - 1e-9) }   // Property 5
            #expect(palavras.allSatisfy { ($0.fim ?? 0) >= ($0.inicio ?? 0) - 1e-9 })
        }
    }

    @Test("sem Transcrição, só colada: linhas sem tempos e semTempos = true")
    func soColada() {
        let colada = LetraColada.ler("vai embora\nagora nao")
        let r = AlinhadorDaLetra.alinhar(transcricao: nil, analise: analisePadrao(), colada: colada,
                                         idioma: "", como: .unico, transcritor: "falso")
        #expect(r.origem == .coladaSemTempos && r.semTempos)
        #expect(r.linhas.allSatisfy { $0.inicioS == nil && $0.secao == nil })
        #expect(r.numeroDePalavras == 4)
    }
}

@Suite("Letra · Ganchos (5.5, Property 8)")
struct GanchosTests {
    @Test("linhas repetidas viram um Gancho; linha única não")
    func exemplo() {
        let transcricao = transcricaoDe([
            ("vai", 0.9), ("vai", 0.9),                       // L? "vai vai"
            ("verso", 0.9), ("unico", 0.9), ("aqui", 0.9),    // separada por pausa
            ("vai", 0.9), ("vai", 0.9),                       // repete "vai vai"
        ])
        // Insere pausas para separar as linhas.
        var ps = transcricao.palavras
        ps[2] = PalavraTranscrita(texto: "verso", inicio: 2.0, fim: 2.4, confianca: 0.9)
        ps[3] = PalavraTranscrita(texto: "unico", inicio: 2.6, fim: 3.0, confianca: 0.9)
        ps[4] = PalavraTranscrita(texto: "aqui", inicio: 3.2, fim: 3.6, confianca: 0.9)
        ps[5] = PalavraTranscrita(texto: "vai", inicio: 5.0, fim: 5.4, confianca: 0.9)
        ps[6] = PalavraTranscrita(texto: "vai", inicio: 5.6, fim: 6.0, confianca: 0.9)
        let t = TranscricaoDaVoz(transcritor: "falso", idioma: "pt-BR", palavras: ps)
        let r = AlinhadorDaLetra.alinhar(transcricao: t, analise: analisePadrao(), colada: [], idioma: "pt-BR", como: .unico, transcritor: "falso")
        #expect(r.ganchos.count == 1)
        #expect(r.ganchos[0].vezes == 2)
    }

    @Test("Property 8: toda linha com gancho está num grupo de ≥ 2 linhas; nenhum grupo de 1 vira gancho")
    func property8() {
        let transcricao = transcricaoDe([("vai", 0.9), ("vai", 0.9)])
        let r = AlinhadorDaLetra.alinhar(transcricao: transcricao, analise: analisePadrao(), colada: [], idioma: "pt-BR", como: .unico, transcritor: "falso")
        for gancho in r.ganchos { #expect(gancho.vezes >= 2 && gancho.linhas.count >= 2) }
        // Toda linha com gancho aponta para um gancho existente.
        let idsDeGancho = Set(r.ganchos.map(\.id))
        for linha in r.linhas { if let g = linha.gancho { #expect(idsDeGancho.contains(g)) } }
    }
}

@Suite("Letra · Resumo da Letra (8.1, Property 9)")
struct ResumoDaLetraTests {
    @Test("cabeçalho, seções com letra e seções sem letra")
    func exemplo() {
        let a = analisePadrao()
        let linhas = [
            LinhaDaLetra(id: "L1", texto: "vai embora agora", palavras: [PalavraDaLetra(texto: "vai")],
                         inicioS: 1, secao: "S1", gancho: "R1", origem: .transcrita),
            LinhaDaLetra(id: "L2", texto: "fica comigo amor", palavras: [PalavraDaLetra(texto: "fica")],
                         inicioS: 20, secao: "S2", origem: .transcrita),
        ]
        let ganchos = [Gancho(id: "R1", texto: "vai embora agora", vezes: 2, secoes: ["S1", "S3"], linhas: ["L1"])]
        let letra = LetraAlinhada(origem: .transcrita, transcritor: "x", idioma: "pt-BR", comoEscolhido: .unico, semTempos: false,
                                  alinhamentoFraco: false, numeroDePalavras: 6, confiancaMedia: 0.73, linhas: linhas, ganchos: ganchos)
        let resumo = Prompts.resumoDaLetra(letra, analise: a)
        #expect(resumo.contains("origem transcrita"))
        #expect(resumo.contains("S1 (A): \"vai embora agora\""))
        #expect(resumo.contains("Sem letra: S3, S4"))
        #expect(resumo.contains("R1 ×2:"))
        #expect(resumo.count <= Prompts.limiteDoResumoDaLetra)
    }

    @Test("Property 9: o resumo nunca passa de 1.500 caracteres; cortado, termina na marca de corte")
    func property9() {
        let a = analisePadrao()
        let muitas = (0..<400).map {
            LinhaDaLetra(id: "L\($0)", texto: "linha longa número \($0) com texto de sobra para encher",
                         palavras: [PalavraDaLetra(texto: "linha")], origem: .coladaSemTempos)
        }
        let letra = LetraAlinhada(origem: .coladaSemTempos, transcritor: "", idioma: "pt-BR", comoEscolhido: .unico, semTempos: true,
                                  alinhamentoFraco: false, numeroDePalavras: 400, linhas: muitas, ganchos: [])
        let resumo = Prompts.resumoDaLetra(letra, analise: a)
        #expect(resumo.count <= Prompts.limiteDoResumoDaLetra)
        #expect(resumo.hasSuffix("… (resumo cortado)"))
    }
}

@Suite("Letra · Alinhador completo (5.6, Property 7)")
struct AlinhadorCompletoTests {
    @Test("Property 7: alinhar duas vezes as mesmas entradas dá Letras Alinhadas iguais")
    func property7() {
        let colada = LetraColada.ler("vai embora agora\nfica comigo amor")
        let transcricao = transcricaoDe([("vai", 0.9), ("embora", 0.8), ("agora", 0.7), ("fica", 0.6), ("comigo", 0.9), ("amor", 0.5)])
        let a = analisePadrao()
        let r1 = AlinhadorDaLetra.alinhar(transcricao: transcricao, analise: a, colada: colada, idioma: "pt-BR", como: .fixado, transcritor: "x")
        let r2 = AlinhadorDaLetra.alinhar(transcricao: transcricao, analise: a, colada: colada, idioma: "pt-BR", como: .fixado, transcritor: "x")
        #expect(r1 == r2)
    }

    @Test("transcrita-only: linhas, confiança média e palavras incertas")
    func transcritaOnly() {
        let transcricao = transcricaoDe([("vai", 0.9), ("embora", 0.3)])   // "embora" incerta (< 0,5)
        let r = AlinhadorDaLetra.alinhar(transcricao: transcricao, analise: analisePadrao(), colada: [], idioma: "pt-BR", como: .unico, transcritor: "x")
        #expect(r.origem == .transcrita && r.numeroDePalavras == 2)
        let incertas = r.linhas.flatMap(\.palavras).filter(\.incerta).map(\.texto)
        #expect(incertas == ["embora"])
        #expect(r.confiancaMedia.map { abs($0 - 0.6) < 1e-9 } == true)
    }
}
