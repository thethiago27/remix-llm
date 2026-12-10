import Foundation
import Testing
@testable import RemixCore

// Frente 3B + 3A no Pipeline:
// - `DivisorDeBateriaCoreML` (DrumSep em CoreML) com cache isolado `stems/drumsep/<chave_do_drums>/`, conferência de memória e cancelamento;
// - Integração no `Pipeline`: execução antecipada pós-`obterStems` (inclusive com `.stemsProntos`, sem tocar em `projeto/stems/`),
//   ativação de `F-BATERIA-PECAS` no render, degradação limpa sem pesos e falha explícita de `.demucsCoreMLPro` sem fallback silencioso.

private func sinalBateria(_ n: Int) -> AudioNativo {
    try! AudioNativo.construir(canais: 2, amostras: n, taxa: 44100) { canal, buf in
        let freq = canal == 0 ? 110.0 : 220.0
        for i in 0..<n { buf[i] = Float(0.35 * sin(2 * .pi * freq * Double(i) / 44100)) }
    }
}

private final class ContadorAtomico: @unchecked Sendable {
    private let trava = NSLock()
    private var total = 0
    func somar() { trava.withLock { total += 1 } }
    var valor: Int { trava.withLock { total } }
}

private final class RegistroDeEventos: @unchecked Sendable {
    private let trava = NSLock()
    private var linhas: [String] = []
    func anotar(_ e: EventoDoJob) {
        switch e {
        case .etapa(let t, _), .log(let t): trava.withLock { linhas.append(t) }
        case .progresso: break
        }
    }
    var logs: [String] { trava.withLock { linhas } }
}

private func rodar(_ pipeline: Pipeline, _ acao: AcaoDoJob, _ projeto: UUID, _ opcoes: OpcoesDoJob, registro: RegistroDeEventos = RegistroDeEventos()) async throws -> ResultadoDoJob {
    let (fluxo, cont) = AsyncStream<EventoDoJob>.makeStream()
    let leitor = Task { for await e in fluxo { registro.anotar(e) } }
    defer { cont.finish() }
    let resultado = try await pipeline.executar(acao, projeto: projeto, opcoes: opcoes, eventos: cont)
    cont.finish()
    await leitor.value
    return resultado
}

private let memoriaFolga = MemoriaDoSistema(disponivel: 64_000_000_000, fisica: 128_000_000_000)

@Suite("Drum Splitter CoreML e integração Frente 3 no Pipeline")
struct DivisorDeBateriaCoreMLTests {
    @Test("DivisorDeBateriaCoreML grava kick/snare/toms/cymbals atomicamente em stems/drumsep/<chave>, reaproveita cache e respeita teto de memória")
    func divisorIsolado() async throws {
        let raiz = FileManager.default.temporaryDirectory.appendingPathComponent("drumsep-unit-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: raiz, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: raiz) }

        let motor = MotorNativo(threads: 2, cacheDeCompassosMB: 64)
        let caches = GerenciadorDeCaches(raiz: raiz.appendingPathComponent("Caches", isDirectory: true))
        let drumsURL = raiz.appendingPathComponent("drums.wav")
        try await motor.gravarWAV(sinalBateria(16_384 + 37), em: drumsURL, bits: 32)
        let chaveDrums = try chaveDaMusica(drumsURL)

        let aberturas = ContadorAtomico()
        let modeloSintetico = Referencias.versionada("separacao-coreml/separacao-fp16.mlmodelc")
        func criar(deNovo: Bool = false, memoria: MemoriaDoSistema = memoriaFolga) -> DivisorDeBateriaCoreML {
            DivisorDeBateriaCoreML(motor: motor, caches: caches, separarDeNovo: deNovo, memoria: { memoria }) {
                aberturas.somar()
                return try ModeloDeSeparacaoCoreML(compilado: modeloSintetico, identificador: "drumsep-sint")
            }
        }

        let (pasta, doCache) = try await criar().dividir(drumsURL)
        #expect(!doCache)
        #expect(pasta == caches.pastaSubStemsDeBateria(chaveDoDrums: chaveDrums))
        #expect(Set(try FileManager.default.contentsOfDirectory(atPath: pasta.path)) == ["kick.wav", "snare.wav", "toms.wav", "cymbals.wav"])
        #expect(Set(try FileManager.default.contentsOfDirectory(atPath: pasta.deletingLastPathComponent().path)) == [chaveDrums])
        #expect(aberturas.valor == 1)

        // Cache hit não abre o modelo
        let (pasta2, doCache2) = try await criar().dividir(drumsURL)
        #expect(doCache2 && pasta2 == pasta && aberturas.valor == 1)

        // separarDeNovo reabre o modelo
        let (_, doCache3) = try await criar(deNovo: true).dividir(drumsURL)
        #expect(!doCache3 && aberturas.valor == 2)

        // Sem memória: recusa antes de abrir o modelo e mantém o cache intacto
        await #expect(throws: ErroDaSeparacaoCoreML.self) {
            _ = try await criar(deNovo: true, memoria: MemoriaDoSistema(disponivel: 100_000_000, fisica: 16_000_000_000)).dividir(drumsURL)
        }
        #expect(aberturas.valor == 2)
        #expect(DivisorDeBateriaCoreML.temTodasAsPecas(em: pasta))
    }

    @Test("Pipeline com F-BATERIA-PECAS roda DrumSep pós-obterStems (inclusive com stemsProntos sem alterar projeto/stems/), ativa a flag no render e degrada limpo sem pesos")
    func drumSplitterNoPipeline() async throws {
        let raiz = FileManager.default.temporaryDirectory.appendingPathComponent("drumsep-pipe-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: raiz, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: raiz) }

        let repositorio = RepositorioDeProjetosEmDisco(raiz: raiz.appendingPathComponent("Projetos", isDirectory: true))
        let caches = GerenciadorDeCaches(raiz: raiz.appendingPathComponent("Caches", isDirectory: true))
        let pesos = GerenciadorDePesos(pasta: raiz.appendingPathComponent("Modelos", isDirectory: true), sessao: RedeDesligada.sessao())
        let motor = MotorNativo(threads: 2, cacheDeCompassosMB: 64)

        let projeto = try await repositorio.criar(nome: "drumsep-teste")
        let (mixCompleto, stemsTeste) = try await motor.gerarMusicaDeTeste()
        let fonte = raiz.appendingPathComponent("trecho.wav")
        try await motor.gravarWAV(try mixCompleto.recorte(inicio: 48, fim: 56), em: fonte, bits: 16)
        _ = try await repositorio.importarMusica(fonte, em: projeto.id)

        let pastaStemsProjeto = repositorio.pasta(de: projeto.id).appendingPathComponent("stems", isDirectory: true)
        try FileManager.default.createDirectory(at: pastaStemsProjeto, withIntermediateDirectories: true)
        for (nome, audio) in [("vocals", stemsTeste.vocals), ("drums", stemsTeste.drums), ("bass", stemsTeste.bass), ("other", stemsTeste.other)] {
            try await motor.gravarWAV(try audio.recorte(inicio: 48, fim: 56), em: pastaStemsProjeto.appendingPathComponent("\(nome).wav"), bits: 16)
        }
        let stemsAntes = Set(try FileManager.default.contentsOfDirectory(atPath: pastaStemsProjeto.path))

        let modeloDrumSep = Referencias.versionada("separacao-coreml/separacao-fp16.mlmodelc")
        func criarPipeline(drumSep: URL?) -> Pipeline {
            Pipeline(motor: motor, repositorio: repositorio, caches: caches, cofre: CofreDeChavesEmMemoria(), pesos: pesos,
                     divisorDeBateriaCoreML: { drumSep })
        }

        // 1. Sem a flag F-BATERIA-PECAS: mesmo com DrumSep instalado, não roda e não adiciona drums_*
        var opcoesSemFlag = OpcoesDoJob()
        opcoesSemFlag.separador = .stemsProntos
        let resSemFlag = try await rodar(criarPipeline(drumSep: modeloDrumSep), .separar, projeto.id, opcoesSemFlag)
        #expect(resSemFlag.stems?.isDisjoint(with: Stems.subStemsDeBateriaDisponiveis) == true)

        // 2. Com F-BATERIA-PECAS mas sem DrumSep instalado: degrada com aviso e sem drums_*
        var opcoesComFlag = OpcoesDoJob()
        opcoesComFlag.separador = .stemsProntos
        opcoesComFlag.flags = ["F-BATERIA-PECAS"]
        let regSemPesos = RegistroDeEventos()
        let resSemPesos = try await rodar(criarPipeline(drumSep: nil), .separar, projeto.id, opcoesComFlag, registro: regSemPesos)
        #expect(resSemPesos.stems?.isDisjoint(with: Stems.subStemsDeBateriaDisponiveis) == true)
        #expect(regSemPesos.logs.contains { $0.contains("Drum Splitter não instalado") })

        // 3. Com F-BATERIA-PECAS + DrumSep instalado: popula drums_* sem tocar em projeto/stems/ e ativa F-BATERIA-PECAS no render
        let analiseRes = try await rodar(criarPipeline(drumSep: modeloDrumSep), .analisar, projeto.id, opcoesComFlag)
        let analise = try #require(analiseRes.analise)
        #expect(Stems.subStemsDeBateriaDisponiveis.isSubset(of: analiseRes.stems ?? []))
        #expect(Set(try FileManager.default.contentsOfDirectory(atPath: pastaStemsProjeto.path)) == stemsAntes,
                "DrumSep jamais deve modificar projeto/stems/")

        let fonteSecao = try #require(analise.secoes.first?.id)
        var opcoesRender = opcoesComFlag
        opcoesRender.verificar = false
        opcoesRender.exportarMIDI = false
        opcoesRender.planoManual = [
            "bpm": .real(analise.bpm),
            "kit": "house",
            "secoes": [[
                "nome": "drop_1",
                "compassos": 4,
                "fonte": .texto(fonteSecao),
                "bateria_original": false,
                "bateria_pecas": ["snare", "cymbals"],
                "kick": "x...x...x...x...",
            ]],
        ]
        let regRender = RegistroDeEventos()
        let resRender = try await rodar(criarPipeline(drumSep: modeloDrumSep), .renderizar, projeto.id, opcoesRender, registro: regRender)
        #expect(regRender.logs.contains { $0.contains("reaproveitados do cache em disco") })
        #expect(resRender.render?.flagsEfetivas.contains("F-BATERIA-PECAS") == true)
        #expect(!resRender.avisos.contains { $0.contains("F-BATERIA-PECAS ignorada") })

        // 4. Mesmo plano renderizado sem DrumSep instalado degrada sem erro com o aviso padrão do motor
        let resDegradado = try await rodar(criarPipeline(drumSep: nil), .renderizar, projeto.id, opcoesRender)
        #expect(resDegradado.render?.flagsEfetivas.contains("F-BATERIA-PECAS") == false)
        #expect(resDegradado.avisos.contains { $0.contains("F-BATERIA-PECAS ignorada") })
    }

    @Test("Pipeline com .demucsCoreMLPro falha explicitamente se faltar HTDemucs ou RoFormer (zero fallback silencioso) e isola cache em htdemucs-roformer/<chave>")
    func coreMLProNoPipeline() async throws {
        let raiz = FileManager.default.temporaryDirectory.appendingPathComponent("roformer-pipe-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: raiz, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: raiz) }

        let repositorio = RepositorioDeProjetosEmDisco(raiz: raiz.appendingPathComponent("Projetos", isDirectory: true))
        let caches = GerenciadorDeCaches(raiz: raiz.appendingPathComponent("Caches", isDirectory: true))
        let pesos = GerenciadorDePesos(pasta: raiz.appendingPathComponent("Modelos", isDirectory: true), sessao: RedeDesligada.sessao())
        let motor = MotorNativo(threads: 2, cacheDeCompassosMB: 64)

        let (mixCompleto, _) = try await motor.gerarMusicaDeTeste()
        let trecho = raiz.appendingPathComponent("trecho.wav")
        try await motor.gravarWAV(try mixCompleto.recorte(inicio: 50, fim: 54), em: trecho, bits: 32)
        let projeto = try await repositorio.criar(nome: "pro")
        _ = try await repositorio.importarMusica(trecho, em: projeto.id)
        let chave = try #require(try await repositorio.carregar(projeto.id).musica?.chave)

        let compHT = Referencias.versionada("separacao-coreml/separacao-fp16.mlmodelc")
        let compRF = Referencias.versionada("roformer/roformer-fp16.mlmodelc")
        func criarPipeline(ht: URL?, rf: URL?) -> Pipeline {
            Pipeline(motor: motor, repositorio: repositorio, caches: caches, cofre: CofreDeChavesEmMemoria(), pesos: pesos,
                     separadorCoreML: { ht }, refinadorVocalCoreML: { rf })
        }

        var opcoes = OpcoesDoJob()
        opcoes.separador = .demucsCoreMLPro

        // Falta HTDemucs -> erro explícito, zero cache gravado
        await #expect(throws: ErroDoPipeline.separacaoCoreMLIndisponivel) {
            try await rodar(criarPipeline(ht: nil, rf: compRF), .separar, projeto.id, opcoes)
        }
        // Tem HTDemucs, falta RoFormer -> erro explícito, zero cache gravado em htdemucs-roformer/
        await #expect(throws: ErroDoPipeline.refinoVocalCoreMLIndisponivel) {
            try await rodar(criarPipeline(ht: compHT, rf: nil), .separar, projeto.id, opcoes)
        }
        #expect(!FileManager.default.fileExists(atPath: caches.pastaStemsRoformer(chave: chave).path))

        // Com os dois modelos: separa em htdemucs-roformer/<chave>, sem poluir htdemucs-coreml/ nem htdemucs-cpp/
        let reg1 = RegistroDeEventos()
        let r1 = try await rodar(criarPipeline(ht: compHT, rf: compRF), .separar, projeto.id, opcoes, registro: reg1)
        #expect(r1.stems == Set(Stems.doDemucs))
        #expect(Stems.doDemucs.allSatisfy(Stems(pasta: caches.pastaStemsRoformer(chave: chave)).tem))
        #expect(!FileManager.default.fileExists(atPath: caches.pastaStemsCoreML(chave: chave).path))
        #expect(!FileManager.default.fileExists(atPath: caches.pastaStemsNativos(chave: chave).path))

        // Próximo job usa o cache htdemucs-roformer
        let reg2 = RegistroDeEventos()
        _ = try await rodar(criarPipeline(ht: compHT, rf: compRF), .separar, projeto.id, opcoes, registro: reg2)
        #expect(reg2.logs.contains("Usando os stems do cache (htdemucs-roformer)..."))
        #expect(caches.buscarStems(chave: chave, separador: .demucsCoreML) == nil)
        #expect(caches.buscarStems(chave: chave, separador: .demucsNativo) == nil)
    }
}
