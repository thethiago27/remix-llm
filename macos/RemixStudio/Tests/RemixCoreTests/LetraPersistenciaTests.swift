import Foundation
import PropertyBased
import Testing
@testable import RemixCore

// Feature da Letra — onda 1: CacheDaLetra (3.1, Property 2 e 3) e a Letra Colada / idioma no projeto (9.2).

private func pastaTemp() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appending(path: "letra-teste-\(UUID().uuidString)", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

private func transcricaoDeSemente(_ semente: UInt64, idioma: String, transcritor: String) -> TranscricaoDaVoz {
    var estado = semente &* 2_862_933_555_777_941_757 &+ 3_037_000_493
    func proximo() -> UInt64 { estado = estado &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407; return estado >> 11 }
    let vocab = ["vai", "embora", "ei", "agora", "ola", "amor", "coracao"]
    let n = 1 + Int(proximo() % 12)
    var palavras: [PalavraTranscrita] = []
    var t = 0.0
    for _ in 0..<n {
        let dur = 0.2 + Double(proximo() % 20) / 10.0
        let temConf = proximo() % 3 != 0
        palavras.append(PalavraTranscrita(texto: vocab[Int(proximo() % UInt64(vocab.count))], inicio: t, fim: t + dur,
                                          confianca: temConf ? Double(proximo() % 100) / 100.0 : nil))
        t += dur + 0.1
    }
    return TranscricaoDaVoz(transcritor: transcritor, idioma: idioma, palavras: palavras)
}

@Suite("Letra · CacheDaLetra (3.1)")
struct CacheDaLetraTests {
    @Test("Property 2: gravar e ler de volta dá a mesma Transcrição")
    func property2IdaEVolta() async throws {
        let raiz = try pastaTemp()
        defer { try? FileManager.default.removeItem(at: raiz) }
        let voz = raiz.appending(path: "vocals.wav")
        try Data("audio-falso".utf8).write(to: voz)
        let cache = CacheDaLetra(pasta: raiz)

        await propertyCheck(count: 60, input: Gen.uint64(in: 0...5_000_000)) { semente in
            let t = transcricaoDeSemente(semente, idioma: "pt-BR", transcritor: "apple-speechtranscriber-v1")
            do {
                try cache.gravarTranscricao(t, voz: voz, transcritor: t.transcritor)
                let relido = try cache.lerTranscricao(voz: voz, transcritor: t.transcritor, idioma: t.idioma)
                #expect(relido == t)
            } catch { Issue.record("erro no cache da letra: \(error)") }
        }
    }

    @Test("Property 3: trocar assinatura da voz, transcritor ou idioma troca o arquivo; manter os três (e a versão) mantém")
    func property3ChaveSensivel() throws {
        let a = try pastaTemp(); let b = try pastaTemp()
        defer { try? FileManager.default.removeItem(at: a); try? FileManager.default.removeItem(at: b) }
        let voz = a.appending(path: "vocals.wav")
        try Data("conteudo-A".utf8).write(to: voz)
        let vozB = b.appending(path: "vocals.wav")   // mesmo nome, conteúdo diferente → outra assinatura da voz
        try Data("conteudo-B-diferente".utf8).write(to: vozB)

        let base = try CacheDaLetra.assinatura(voz: voz, transcritor: "t1", idioma: "pt-BR")
        #expect(try CacheDaLetra.assinatura(voz: voz, transcritor: "t1", idioma: "pt-BR") == base)
        #expect(try CacheDaLetra.assinatura(voz: voz, transcritor: "t1", idioma: "en-US") != base)
        #expect(try CacheDaLetra.assinatura(voz: voz, transcritor: "t2", idioma: "pt-BR") != base)
        #expect(try CacheDaLetra.assinatura(voz: vozB, transcritor: "t1", idioma: "pt-BR") != base)
    }

    @Test("decisão de idioma: ida e volta e cache ausente vira nil")
    func decisaoIdaEVolta() throws {
        let raiz = try pastaTemp()
        defer { try? FileManager.default.removeItem(at: raiz) }
        let voz = raiz.appending(path: "vocals.wav")
        try Data("audio".utf8).write(to: voz)
        let cache = CacheDaLetra(pasta: raiz)
        #expect(try cache.lerDecisaoDeIdioma(voz: voz, transcritor: "t") == nil)
        let d = DecisaoDeIdioma(idioma: "pt-BR", como: .trechoDeTeste, candidatos: ["pt-BR", "en-US"])
        try cache.gravarDecisaoDeIdioma(d, voz: voz, transcritor: "t")
        #expect(try cache.lerDecisaoDeIdioma(voz: voz, transcritor: "t") == d)
    }
}

@Suite("Letra · Letra Colada e idioma no projeto (4.1, 9.2)")
struct LetraColadaEProjetoTests {
    @Test("Letra Colada: descarta vazias, seção e repetição; preserva a grafia e os tokens na ordem")
    func letraColada() {
        let texto = """
        [Refrão]
        Vai, Embora
          Agora não

        x2
        (2x)
        """
        let linhas = LetraColada.ler(texto)
        #expect(linhas.map(\.texto) == ["Vai, Embora", "Agora não"])
        #expect(linhas[0].palavras == ["vai", "embora"])
        #expect(linhas[1].palavras == ["agora", "nao"])
    }

    @Test("idioma da letra: ida e volta pelo projeto.json e projeto antigo sem a chave abre como automático")
    func idiomaIdaEVolta() throws {
        var opcoes = OpcoesDoProjeto()
        opcoes.idiomaDaLetra = "pt-BR"
        let dados = try JSONEncoder().encode(opcoes)
        #expect(try JSONDecoder().decode(OpcoesDoProjeto.self, from: dados).idiomaDaLetra == "pt-BR")
        // Projeto antigo = um JSON como o encode padrão, que omite a chave quando idiomaDaLetra é nil. Ele decodifica como automático (nil).
        let dadosPadrao = try JSONEncoder().encode(OpcoesDoProjeto())
        let textoPadrao = String(data: dadosPadrao, encoding: .utf8) ?? ""
        #expect(!textoPadrao.contains("idioma_da_letra"))
        #expect(try JSONDecoder().decode(OpcoesDoProjeto.self, from: dadosPadrao).idiomaDaLetra == nil)
    }

    @Test("letra.txt: salvar, ler e remover na pasta do projeto")
    func letraTxt() async throws {
        let raiz = try pastaTemp()
        defer { try? FileManager.default.removeItem(at: raiz) }
        let repo = RepositorioDeProjetosEmDisco(raiz: raiz)
        let id = UUID()
        #expect(repo.lerLetraColada(id) == nil)
        try await repo.salvarLetraColada("Vai, embora\nAgora", em: id)
        #expect(repo.lerLetraColada(id) == "Vai, embora\nAgora")
        try await repo.removerLetraColada(id)
        #expect(repo.lerLetraColada(id) == nil)
    }
}
