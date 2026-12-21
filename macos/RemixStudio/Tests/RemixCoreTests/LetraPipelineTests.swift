import Foundation
import Testing
@testable import RemixCore

// Feature da Letra (tarefa 10.2): a Etapa da Letra no Pipeline, com o TranscritorFalso roteirizado. Chama `etapaDaLetra` direto (sem render) para
// cobrir: Chave desligada pula, sem voz nem colada pula, transcritor indisponível segue sem letra, transcreve e alinha, reaproveita o cache e o
// cancelamento não grava o cache.

@Suite("Letra · Etapa no Pipeline (10.2)")
struct LetraPipelineTests {
    struct Bancada {
        let pipeline: Pipeline
        let repositorio: RepositorioDeProjetosEmDisco
        let caches: GerenciadorDeCaches
        let voz: URL
        let raiz: URL
    }

    static func bancada(_ transcritor: TranscritorFalso) throws -> Bancada {
        let raiz = FileManager.default.temporaryDirectory.appendingPathComponent("letra-pipe-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: raiz, withIntermediateDirectories: true)
        let repositorio = RepositorioDeProjetosEmDisco(raiz: raiz.appendingPathComponent("Projetos", isDirectory: true))
        let caches = GerenciadorDeCaches(raiz: raiz.appendingPathComponent("Caches", isDirectory: true))
        let voz = raiz.appendingPathComponent("vocals.wav")
        try Data(repeating: 7, count: 2048).write(to: voz)
        let pipeline = Pipeline(motor: MotorNativo(threads: 2, cacheDeCompassosMB: 128), repositorio: repositorio, caches: caches,
                                cofre: CofreDeChavesEmMemoria(), pesos: GerenciadorDePesos(),
                                fabricaDoTranscritor: { transcritor })
        return Bancada(pipeline: pipeline, repositorio: repositorio, caches: caches, voz: voz, raiz: raiz)
    }

    static func analise(vocal: Double) -> Analise {
        let inicios = (0...8).map { Double($0) * 2 }
        let secoes = [Secao(id: "S1", rotulo: "A", compassoInicio: 0, compassos: 8, energia: 0.5, vocal: vocal)]
        return Analise(bpm: 120, tonalidade: Tonalidade(tonica: 0, modo: .maior), iniciosCompasso: inicios, secoes: secoes, duracao: 16)
    }

    static func transcricao() -> TranscricaoDaVoz {
        TranscricaoDaVoz(transcritor: "falso", idioma: "pt-BR", palavras: [
            PalavraTranscrita(texto: "vai", inicio: 1, fim: 1.4, confianca: 0.9),
            PalavraTranscrita(texto: "embora", inicio: 2, fim: 2.4, confianca: 0.9),
        ])
    }

    static func chamar(_ b: Bancada, analise: Analise, idioma: String? = "pt-BR", chaveLigada: Bool = true) async throws -> LetraAlinhada? {
        var opcoes = OpcoesDoJob()
        opcoes.letraParaOPlanejador = chaveLigada
        let stream = AsyncStream<EventoDoJob>.makeStream()
        defer { stream.continuation.finish() }
        return try await b.pipeline.etapaDaLetra(analise: analise, voz: b.voz, projetoID: UUID(), idiomaDaLetra: idioma,
                                                 opcoes: opcoes, faixa: .planejamento, stream.continuation)
    }

    @Test("A abertura reúne análise, stems e letra sem transcrever e invalida tudo quando a voz muda")
    func aberturaComCache() async throws {
        let t = TranscritorFalso(disponivel: false)
        let b = try Self.bancada(t)
        defer { try? FileManager.default.removeItem(at: b.raiz) }
        let criado = try await b.repositorio.criar(nome: "Teste")
        #expect(b.pipeline.estadoEmCache(de: criado) == nil)
        let p = try await b.repositorio.importarMusica(b.voz, em: criado.id)
        let musica = try #require(p.musica)
        let mix = try b.repositorio.resolverCaminho(musica.arquivo, em: p.id)
        let pasta = b.repositorio.pastaDeStems(p.id)
        try FileManager.default.createDirectory(at: pasta, withIntermediateDirectories: true)
        let voz = pasta.appending(path: "vocals.wav")
        try FileManager.default.copyItem(at: b.voz, to: voz)
        #expect(b.pipeline.estadoEmCache(de: p) == nil)
        _ = try b.pipeline.cacheDeAnalise.gravar(Self.analise(vocal: 0.9), mix: mix, vocal: voz)
        let semLetra = try #require(b.pipeline.estadoEmCache(de: p))
        #expect(semLetra.letra == nil && semLetra.stems == ["vocals"])
        try await b.repositorio.salvarLetraColada("vai embora", em: p.id)
        let completo = try #require(b.pipeline.estadoEmCache(de: p))
        #expect(completo.analise.bpm == 120 && completo.letra != nil)
        #expect(completo.letra == b.pipeline.letraEmCache(de: p))
        #expect(completo.stems == b.pipeline.analiseEmCache(de: p)?.stems)
        try Data(repeating: 9, count: 2048).write(to: voz)
        #expect(b.pipeline.estadoEmCache(de: p) == nil)
        #expect(t.chamadasTranscrever == 0)
    }

    @Test("Chave desligada em Ajustes ▸ Qualidade pula a letra e não chama o transcritor")
    func chaveDesligada() async throws {
        let t = TranscritorFalso(porIdioma: ["pt-BR": Self.transcricao()])
        let b = try Self.bancada(t)
        #expect(try await Self.chamar(b, analise: Self.analise(vocal: 0.9), chaveLigada: false) == nil)
        #expect(t.chamadasTranscrever == 0)
    }

    @Test("sem voz e sem letra colada, pula")
    func semVoz() async throws {
        let t = TranscritorFalso(porIdioma: ["pt-BR": Self.transcricao()])
        let b = try Self.bancada(t)
        #expect(try await Self.chamar(b, analise: Self.analise(vocal: 0.0)) == nil)
        #expect(t.chamadasTranscrever == 0)
    }

    @Test("transcritor indisponível e sem colada: segue sem letra")
    func indisponivel() async throws {
        let t = TranscritorFalso(disponivel: false)
        let b = try Self.bancada(t)
        #expect(try await Self.chamar(b, analise: Self.analise(vocal: 0.9)) == nil)
        #expect(t.chamadasTranscrever == 0)
    }

    @Test("com voz: transcreve e alinha (origem transcrita)")
    func transcreveEAlinha() async throws {
        let t = TranscritorFalso(porIdioma: ["pt-BR": Self.transcricao()])
        let b = try Self.bancada(t)
        let letra = try #require(try await Self.chamar(b, analise: Self.analise(vocal: 0.9)))
        #expect(letra.origem == .transcrita && letra.idioma == "pt-BR" && letra.numeroDePalavras == 2)
        #expect(t.chamadasTranscrever == 1)
    }

    @Test("idioma automático: a Escolha do Idioma usa o trecho e transcreve, sem abortar")
    func automaticoDecideSemAbortar() async throws {
        let t = TranscritorFalso(porIdioma: ["pt-BR": Self.transcricao()])
        let b = try Self.bancada(t)
        let letra = try await Self.chamar(b, analise: Self.analise(vocal: 0.9), idioma: nil)
        #expect(t.chamadasTrecho >= 1)   // o caminho do trecho rodou (não é o atalho do idioma fixado)
        if let letra { #expect(letra.idioma == "pt-BR" && letra.origem == .transcrita) }
    }

    @Test("reaproveita o cache: a segunda chamada não transcreve de novo")
    func reaproveitaCache() async throws {
        let t = TranscritorFalso(porIdioma: ["pt-BR": Self.transcricao()])
        let b = try Self.bancada(t)
        _ = try await Self.chamar(b, analise: Self.analise(vocal: 0.9))
        _ = try await Self.chamar(b, analise: Self.analise(vocal: 0.9))
        #expect(t.chamadasTranscrever == 1, "a Transcrição veio do cache na segunda vez")
    }

    @Test("erro não-cancelamento na transcrição: segue sem letra, sem lançar")
    func erroSegueSemLetra() async throws {
        struct ErroFalso: Error {}
        let t = TranscritorFalso(erroAoTranscrever: ErroFalso())
        let b = try Self.bancada(t)
        #expect(try await Self.chamar(b, analise: Self.analise(vocal: 0.9)) == nil)
    }

    @Test("cancelamento sobe e não grava o cache, mesmo com a transcrição pronta")
    func cancelamentoNaoGravaCache() async throws {
        // o transcritor devolve uma transcrição normal: o único jeito de o teste passar é o `checkCancellation` antes de `gravarTranscricao`
        let t = TranscritorFalso(porIdioma: ["pt-BR": Self.transcricao()])
        let b = try Self.bancada(t)
        let tarefa = Task { try await Self.chamar(b, analise: Self.analise(vocal: 0.9)) }
        tarefa.cancel()
        await #expect(throws: CancellationError.self) { _ = try await tarefa.value }
        let cache = CacheDaLetra(caches: b.caches)
        #expect(try cache.lerTranscricao(voz: b.voz, transcritor: t.identificador, idioma: "pt-BR") == nil)
    }
}
