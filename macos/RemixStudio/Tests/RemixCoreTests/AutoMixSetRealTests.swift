import Foundation
import Testing
@testable import RemixCore

/// Um set real, com as músicas da pasta dele. Ligada por variável de ambiente, só leitura na pasta do set:
/// `REMIX_SET_REAL` é a pasta do set; `REMIX_SET_SAIDA` é onde sai o WAV do render.
@Suite("Set real (REMIX_SET_REAL)", .serialized, .enabled(if: ProcessInfo.processInfo.environment["REMIX_SET_REAL"] != nil))
struct AutoMixSetRealTests {
    @Test("renderiza o plano salvo com o motor atual", .enabled(if: ProcessInfo.processInfo.environment["REMIX_SET_SAIDA"] != nil))
    func renderizar() async throws {
        let ambiente = ProcessInfo.processInfo.environment
        let set = try await SetReal.abrir(URL(fileURLWithPath: ambiente["REMIX_SET_REAL"]!))
        let motor = MotorNativo(threads: 6, cacheDeCompassosMB: 64)
        let r = try await set.renderizar(motor)
        let saida = URL(fileURLWithPath: ambiente["REMIX_SET_SAIDA"]!).appending(path: "set.wav")
        try await motor.gravarWAV(r.render.audio, em: saida, bits: 24)
        try SetReal.gravar(r.achados, em: saida.deletingLastPathComponent().appending(path: "set.achados.json"))
        #expect(r.render.lufs.isFinite && r.avisos.isEmpty)
    }

    /// Reanalisa as faixas e remonta o set na mesma ordem, com as regras. Tudo o que grava vai para `REMIX_SET_REFAZER`, uma pasta temporária.
    @Test("reanalisa, remonta e renderiza o set sem tocar na pasta dele", .enabled(if: ProcessInfo.processInfo.environment["REMIX_SET_REFAZER"] != nil))
    func refazer() async throws {
        let ambiente = ProcessInfo.processInfo.environment
        let set = try await SetReal.abrir(URL(fileURLWithPath: ambiente["REMIX_SET_REAL"]!))
        let saida = URL(fileURLWithPath: ambiente["REMIX_SET_REFAZER"]!), fm = FileManager.default
        let raiz = saida.appending(path: "caches"), analisesDir = saida.appending(path: "analises")
        for pasta in [raiz, analisesDir] { try fm.createDirectory(at: pasta, withIntermediateDirectories: true) }
        let stems = raiz.appending(path: "stems")  // os stems do app, só para ler
        if !fm.fileExists(atPath: stems.path) { try fm.createSymbolicLink(at: stems, withDestinationURL: GerenciadorDeCaches().pastaDeStems) }
        let caches = GerenciadorDeCaches(raiz: raiz)
        let motor = MotorNativo(threads: 6, cacheDeCompassosMB: 64)
        let pipeline = Pipeline(motor: motor, repositorio: RepositorioDeProjetosEmDisco(raiz: saida.appending(path: "projetos")), caches: caches)

        let faixas = set.plano.tracks.enumerated().map { i, t in
            FaixaParaAnalisar(indice: i, nome: t.id, audio: set.pasta.appending(path: t.file), cache: analisesDir.appending(path: "\(t.id).analysis.json"))
        }
        var analises: [Int: AutoMixTrackAnalysis] = [:]
        for await evento in AnaliseDaBibliotecaDoSet.analisar(faixas, pastaDoSet: saida, pipeline: pipeline, separador: .demucsNativo, separar: false,
                                                              taxa: Double(set.plano.master.sampleRate), motor: motor) {
            switch evento {
            case .pronta(let i, let analise): analises[i] = analise
            case .falhou(_, let nome, let motivo): Issue.record("\(nome): \(motivo)")
            case .status: break
            }
        }
        let lista = set.plano.tracks.indices.compactMap { analises[$0] }
        try #require(lista.count == set.plano.tracks.count)
        #expect(lista.allSatisfy { !$0.gridDisagreesWithAudio && $0.hasInstrumentActivity })

        let opcoes = OpcoesDoSet(master: set.plano.master).planOptions(baseDir: set.pasta)
        let montado = try await AutoMixPlannerV2().planSet(analyses: lista, options: opcoes, directives: PlanDirectives(order: lista.map(\.file), origin: "dj"), strict: false)
        let porFaixa = montado.plan.analisesPorFaixa(Dictionary(uniqueKeysWithValues: lista.map { ($0.file, $0) }), baseDir: set.pasta)
        try SetReal.gravar(montado.plan, em: saida.appending(path: "plano.json"))
        try SetReal.gravar(MixAuditor.audit(plan: montado.plan, analyses: porFaixa), em: saida.appending(path: "auditoria.json"))
        let renderizador = RenderizadorDoSet(motor: motor, caches: caches, pasta: set.pasta, separador: .demucsNativo) { throw CancellationError() }
        let r = try await renderizador.renderizar(montado.plan, analyses: porFaixa)
        try await motor.gravarWAV(r.render.audio, em: saida.appending(path: "set.wav"), bits: 24)
        try SetReal.gravar(r.achados, em: saida.appending(path: "set.achados.json"))
        try SetReal.gravar(r.medicao, em: saida.appending(path: "set.medicao.json"))
        #expect(r.avisos.isEmpty)
    }

    @Test("mede um WAV do set contra as músicas dele", .enabled(if: ProcessInfo.processInfo.environment["REMIX_SET_WAV"] != nil))
    func medir() async throws {
        let ambiente = ProcessInfo.processInfo.environment
        let set = try await SetReal.abrir(URL(fileURLWithPath: ambiente["REMIX_SET_REAL"]!))
        let motor = MotorNativo(threads: 4, cacheDeCompassosMB: 64)
        let (audios, grades) = try await set.fontes(motor)
        for wav in ambiente["REMIX_SET_WAV"]!.split(separator: ":").map({ URL(fileURLWithPath: String($0)) }) {
            let render = try await motor.converter(try await motor.decodificar(wav), taxa: Double(set.plano.master.sampleRate), canais: 2)
            let medicao = try await motor.medirRenderDoSet(render, plan: set.plano, audios: audios, grids: grades)
            if let saida = ambiente["REMIX_SET_SAIDA"] {
                let base = URL(fileURLWithPath: saida).appending(path: wav.deletingLastPathComponent().lastPathComponent)
                try SetReal.gravar(medicao, em: base.appendingPathExtension("medicao.json"))
                try SetReal.gravar(AuditoriaDoRender.achados(medicao, plan: set.plano), em: base.appendingPathExtension("achados.json"))
            }
        }
    }
}

struct SetReal {
    let pasta: URL
    let plano: MixPlan
    let analises: [String: AutoMixTrackAnalysis]

    static func gravar(_ valor: some Encodable, em url: URL) throws {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try enc.encode(valor).write(to: url)
    }

    static func abrir(_ pasta: URL) async throws -> SetReal {
        let dec = JSONDecoder()
        let projeto = try dec.decode(AutoMixSetProject.self, from: Data(contentsOf: pasta.appending(path: "set.json")))
        let plano = try #require(projeto.plan)
        var analises: [String: AutoMixTrackAnalysis] = [:]
        for item in projeto.library {
            guard let rel = item.analysisRelativePath else { continue }
            analises[item.id] = try dec.decode(AutoMixTrackAnalysis.self, from: Data(contentsOf: pasta.appending(path: rel)))
        }
        return SetReal(pasta: pasta, plano: plano, analises: plano.analisesPorFaixa(analises, baseDir: pasta))
    }

    func fontes(_ motor: MotorNativo) async throws -> ([AudioNativo], [BeatGrid]) {
        var audios: [AudioNativo] = [], grades: [BeatGrid] = []
        for faixa in plano.tracks {
            audios.append(try await motor.converter(try await motor.decodificar(pasta.appending(path: faixa.file)), taxa: Double(plano.master.sampleRate), canais: 2))
            grades.append(try #require(analises[faixa.id]).grid)
        }
        return (audios, grades)
    }

    /// O caminho do app. `REMIX_SET_CATALOGO` é uma cópia do índice do Catálogo; `REMIX_SET_SEM_STEMS` renderiza como se faltassem os stems.
    func renderizar(_ motor: MotorNativo) async throws -> RenderizadorDoSet.Resultado {
        let ambiente = ProcessInfo.processInfo.environment
        let semStems = ambiente["REMIX_SET_SEM_STEMS"] != nil
        let caches = semStems ? GerenciadorDeCaches(raiz: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)) : GerenciadorDeCaches()
        let renderizador = RenderizadorDoSet(motor: motor, caches: caches, pasta: pasta, separador: .demucsNativo) {
            let indice = try IndiceDoCatalogo(url: URL(fileURLWithPath: try #require(ambiente["REMIX_SET_CATALOGO"])))
            let preferencia = PreferenciaDeTimbres()
            let retrato = try CatalogoDeSons(indice: indice).retrato(modo: preferencia.modo, fontesLigadas: preferencia.fontesLigadas)
            return SonsDoSet(retrato: retrato, indice: indice)
        }
        return try await renderizador.renderizar(plano, analyses: analises)
    }
}
