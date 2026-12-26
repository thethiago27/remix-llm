import Foundation
import Testing
@testable import RemixCore

// Tarefa 4.1 do editor de remix (Requisito 7.1, P3 da R0): quanto custa o preview de uma seção, com stems e sem MIDI, na música de teste,
// pelo `Pipeline` (o mesmo caminho de `PipelineTests.swift:381`). Os números trocam a estimativa de 65 MB do design e dizem se a task 6
// pode seguir: um preview de 16 compassos acima de 10 s vai ao condutor antes da task 6.

/// Um projeto num repositório, com os caches e os pesos no mesmo lugar, sem rede. A `Bancada` de `PipelineTests.swift:51` é `private`, e os
/// testes que já existem não mudam, então esta é a cópia de `PipelineTests.swift:58-81` (R5-M4). Com `raiz` dada, ela usa a pasta como o
/// `REMIX_ESTUDIO_RAIZ` do app (`Projetos/`, `Caches/` e `Modelos/`) e não apaga nada.
struct BancadaDoEditor {
    let raiz: URL
    let repositorio: RepositorioDeProjetosEmDisco
    let caches: GerenciadorDeCaches
    let pesos: GerenciadorDePesos
    let motor: MotorNativo
    private let temporaria: Bool

    init(raiz dada: URL? = nil) throws {
        temporaria = dada == nil
        raiz = dada ?? FileManager.default.temporaryDirectory.appendingPathComponent("editor-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: raiz, withIntermediateDirectories: true)
        repositorio = RepositorioDeProjetosEmDisco(raiz: raiz.appendingPathComponent("Projetos", isDirectory: true))
        caches = GerenciadorDeCaches(raiz: raiz.appendingPathComponent("Caches", isDirectory: true))
        pesos = GerenciadorDePesos(pasta: raiz.appendingPathComponent("Modelos", isDirectory: true), sessao: RedeDesligada.sessao())
        motor = MotorNativo(threads: 4, cacheDeCompassosMB: 512)
    }

    /// O pipeline com o cofre vazio e sem Gemini: só as Regras planejam.
    func pipeline() -> Pipeline {
        Pipeline(motor: motor, repositorio: repositorio, caches: caches, cofre: CofreDeChavesEmMemoria(), pesos: pesos,
                 fabricaDoGemini: { _, _ in throw ErroGemini.semChave })
    }

    /// Um projeto com a música de teste (mix e 4 stems), como o botão "Música de teste".
    func projetoComMusicaDeTeste(_ pipeline: Pipeline) async throws -> Projeto {
        let projeto = try await repositorio.criar(nome: "Música de teste")
        try await executarNoEditor(pipeline, .musicaDeTeste, projeto.id)
        return try await repositorio.carregar(projeto.id)
    }

    func apagar() {
        if temporaria { try? FileManager.default.removeItem(at: raiz) }
    }
}

/// O job pelo pipeline, com os eventos lidos até o fim (a cópia de `executar` de `PipelineTests.swift:111`).
@discardableResult
func executarNoEditor(_ pipeline: Pipeline, _ acao: AcaoDoJob, _ projeto: UUID, _ opcoes: OpcoesDoJob = OpcoesDoJob()) async throws -> ResultadoDoJob {
    let (fluxo, continuacao) = AsyncStream<EventoDoJob>.makeStream()
    let leitor = Task { for await _ in fluxo {} }
    defer { continuacao.finish() }
    let resultado = try await pipeline.executar(acao, projeto: projeto, opcoes: opcoes, eventos: continuacao)
    continuacao.finish()
    await leitor.value
    return resultado
}

/// O tamanho dos arquivos de uma pasta, somado, em bytes.
private func tamanhoDaPasta(_ pasta: URL) -> Int {
    let itens = FileManager.default.enumerator(at: pasta, includingPropertiesForKeys: [.fileSizeKey])
    var total = 0
    while let item = itens?.nextObject() as? URL { total += (try? item.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0 }
    return total
}

@Suite("Medição do preview do editor (REMIX_MEDIR=1)", .serialized, .enabled(if: ProcessInfo.processInfo.environment["REMIX_MEDIR"] == "1"))
struct EditorMedicaoDoPreviewTests {
    /// O preview de 16 compassos acima disto vai ao condutor antes da task 6 (tasks.md, 4.1).
    static let limiteDoPreviewDe16 = Duration.seconds(10)

    @Test("o preview de cada seção (8 e 16 compassos), com stems e sem MIDI, na música de teste: o tempo do job e o tamanho da pasta")
    func medir() async throws {
        let bancada = try BancadaDoEditor()
        defer { bancada.apagar() }
        let pipeline = bancada.pipeline()
        let projeto = try await bancada.projetoComMusicaDeTeste(pipeline)

        // a análise vai para o cache antes, com o plano das Regras, para o tempo medido ser só o do preview
        var regras = OpcoesDoJob()
        regras.planejador = .regras
        regras.estilo = "house"
        regras.bpmAlvo = 124
        let plano = try #require(try await executarNoEditor(pipeline, .planejar, projeto.id, regras).plano)
        let documento = DocumentoDoPlano(texto: EscritorJSON.escrever(plano, indentacao: 2))
        print("MEDIÇÃO preview do editor: seções do plano das Regras: \(documento.secoes.map { "\($0.indice + 1) \($0.nome) (\($0.compassos))" })")

        for compassos in [8, 16] where !documento.secoes.contains(where: { $0.compassos == compassos }) {
            Issue.record("o plano das Regras não tem seção de \(compassos) compassos; tem \(documento.secoes.map(\.compassos))")
        }
        // cada seção uma vez, na ordem do plano: a primeira de 16 compassos pode ter só a bateria, e o drop tem mais buses
        for secao in documento.secoes {
            let compassos = secao.compassos
            // as opções de um preview do editor (tasks.md, 4.1; OpcoesDoEditor na task 6)
            var opcoes = regras
            opcoes.planoManual = plano
            opcoes.secoes = String(secao.indice + 1)
            opcoes.exportarStems = true
            opcoes.exportarMIDI = false
            opcoes.recalcularAnalise = false
            opcoes.revisar = false
            var resultado: ResultadoDoJob?
            let tempo = try await ContinuousClock().measure { resultado = try await executarNoEditor(pipeline, .renderizar, projeto.id, opcoes) }
            let render = try #require(resultado?.render)
            let pasta = try bancada.repositorio.resolverCaminho(render.pasta, campo: "renders.pasta", em: projeto.id)
            let bytes = tamanhoDaPasta(pasta)
            let stems = tamanhoDaPasta(pasta.appendingPathComponent("stems", isDirectory: true))
            let buses = (try? FileManager.default.contentsOfDirectory(atPath: pasta.appendingPathComponent("stems").path))?.sorted() ?? []
            let acima = compassos == 16 && tempo > Self.limiteDoPreviewDe16 ? " ACIMA DE 10 s" : ""
            print("MEDIÇÃO preview do editor: seção \(secao.indice + 1) '\(secao.nome)' de \(compassos) compassos: job \(tempo)\(acima); pasta \(bytes) bytes"
                  + " (\(String(format: "%.1f", Double(bytes) / 1_048_576)) MB), stems \(String(format: "%.1f", Double(stems) / 1_048_576)) MB em \(buses)")
            #expect(render.secoes == String(secao.indice + 1))
            #expect(!buses.isEmpty, "o preview do editor grava os stems")
            #expect(!FileManager.default.fileExists(atPath: pasta.appendingPathComponent("arranjo.mid").path), "o preview do editor não grava MIDI")
        }
    }

    @Test("a mesa do editor: abrir, a música inteira duas vezes e uma seção, que dizem se o render de fundo da escuta ao vivo cabe")
    func medirAMesa() async throws {
        let bancada = try BancadaDoEditor()
        defer { bancada.apagar() }
        let pipeline = bancada.pipeline()
        let projeto = try await bancada.projetoComMusicaDeTeste(pipeline)
        var regras = OpcoesDoJob()
        regras.planejador = .regras
        regras.estilo = "house"
        regras.bpmAlvo = 124
        let dados = try #require(try await executarNoEditor(pipeline, .planejar, projeto.id, regras).plano)
        let plano = try Plano(json: dados)
        let relogio = ContinuousClock()
        var mesa: MesaDoEditor?
        let abrir = try await relogio.measure { mesa = try await pipeline.abrirMesaDoEditor(projeto: projeto.id, opcoes: regras, comLetra: false) }
        let motor = try #require(mesa).motor
        let segundos = Double(plano.totalCompassos) * 240 / plano.bpm
        print("MEDIÇÃO mesa: abrir \(abrir); música de \(plano.totalCompassos) compassos (\(Int(segundos)) s)")
        for vez in 1...2 {
            print("MEDIÇÃO mesa: música inteira, vez \(vez): \(try await relogio.measure { _ = try await motor.escutar(plano) })")
        }
        let secao = try plano.filtrarSecoes("2")
        print("MEDIÇÃO mesa: seção de \(secao.totalCompassos) compassos: \(try await relogio.measure { _ = try await motor.escutar(secao) })")
    }
}
