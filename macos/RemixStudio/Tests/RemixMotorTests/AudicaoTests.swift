import Foundation
import Testing
@testable import RemixCore

// Tarefas 16.3 e 16.4: renders de audição e as sessões ABX da Fase 3. Só rodam com `REMIX_AUDICAO=1` (renderizam as duas músicas reais inteiras e
// gravam na máquina de quem ouve). Não há asserção sobre o que o ouvinte escolhe: o teste só prepara os pares e as sessões.
//
// 16.3: em `~/Library/Caches/RemixStudio/audicao/<musica>/` ficam o render nativo `v1` (`nativo_v1.wav`) e o do Python (`python.wav`) do mesmo plano,
// lado a lado, com a análise, o plano e os stems do Python (links para os arquivos de `.stems/`).
// 16.4: uma sessão ABX por música na tela A/B (`ArmazemAB.raizPadrao`), com os pares nos trechos do último build e dos 8 primeiros compassos do drop
// seguinte, calculados pelos marcos do render nativo. A sessão de cada música fica no `sessoes.json` da pasta de audição.

private let audicaoLigada = ProcessInfo.processInfo.environment["REMIX_AUDICAO"] == "1"

/// Os trechos do último build e dos 8 primeiros compassos do drop que vem depois dele, em segundos, pelos marcos do render.
func trechosDaAudicao(marcos: [MarcoDoRemix], fimMusicalS: Double) -> (build: TrechoAB, drop: TrechoAB)? {
    guard let i = marcos.lastIndex(where: { $0.nome.lowercased().hasPrefix("build") }), i + 1 < marcos.count,
          marcos[i + 1].nome.lowercased().hasPrefix("drop") else { return nil }
    func fim(_ k: Int) -> Double { k + 1 < marcos.count ? marcos[k + 1].inicioS : fimMusicalS }
    let build = TrechoAB(inicioS: marcos[i].inicioS, fimS: fim(i))
    let drop = marcos[i + 1]
    let porCompasso = (fim(i + 1) - drop.inicioS) / Double(drop.compassos)
    return (build, TrechoAB(inicioS: drop.inicioS, fimS: drop.inicioS + porCompasso * Double(min(8, drop.compassos))))
}

@Suite("Audição da Fase 3 (REMIX_AUDICAO=1)", .serialized, .enabled(if: audicaoLigada && Referencias.locaisDisponiveis))
struct AudicaoTests {
    static let pastaDeAudicao = FileManager.default.homeDirectoryForCurrentUser.appending(path: "Library/Caches/RemixStudio/audicao", directoryHint: .isDirectory)

    @Test("grava os renders nativo v1 e do Python de cada música e prepara uma sessão ABX por música")
    func prepararAudicao() async throws {
        let motor = MotorNativo(threads: ProcessInfo.processInfo.activeProcessorCount, cacheDeCompassosMB: 2048)
        let armazem = ArmazemAB()
        var resumo: [[String: String]] = []
        for musica in MusicaReal.todas {
            let (analise, planoJSON, stems) = try await musica.carregar(motor: motor)
            let plano = try Plano(json: planoJSON)
            let r = try await motor.renderizar(analise: analise, plano: plano, stems: stems)

            let pasta = Self.pastaDeAudicao.appending(path: musica.chave, directoryHint: .isDirectory)
            let fm = FileManager.default
            try? fm.removeItem(at: pasta)
            try fm.createDirectory(at: pasta.appending(path: "stems-do-python"), withIntermediateDirectories: true)
            let nativo = pasta.appending(path: "nativo_v1.wav"), python = pasta.appending(path: "python.wav")
            try await motor.gravarWAV(r.master, em: nativo, bits: 24)  // 24 bits, como a GUI grava o remix.wav
            try ligar(musica.repositorio.appending(path: ".stems/gui/jobs/\(musica.job)/remix.wav"), em: python)
            try ligar(Referencias.local("\(musica.chave)/analise/analise.json"), em: pasta.appending(path: "analise.json"))
            try ligar(musica.repositorio.appending(path: ".stems/gui/jobs/\(musica.job)/plano.json"), em: pasta.appending(path: "plano.json"))
            for nome in ["vocals", "drums", "bass", "other"] {
                try ligar(try musica.stems().appending(path: "\(nome).wav"), em: pasta.appending(path: "stems-do-python/\(nome).wav"))
            }

            // 16.4: o ABX dos pares de 16.3, nos trechos calculados pelos marcos
            let trechos = try #require(trechosDaAudicao(marcos: r.marcos, fimMusicalS: Double(r.fimMusical) / 44100), "\(musica.chave): o plano não tem um drop depois do último build")
            var pares: [ParAB] = []
            for (nome, trecho) in [("último build", trechos.build), ("8 compassos do drop", trechos.drop)] {
                pares.append(ParAB(musica: "\(musica.chave): \(nome)",
                                   linhaDeBase: ComponenteAB(origem: OrigemAB(python: musica.job), versaoDoPlano: 1, arquivo: python, trecho: trecho),
                                   candidata: ComponenteAB(origem: OrigemAB(perfil: "v1"), versaoDoPlano: 1, arquivo: nativo, trecho: trecho)))
            }
            let id = UUID()
            let semente: UInt64 = 20_261_129 + UInt64(resumo.count)
            let sessao = try await PreparoAB.preparar(PedidoDeSessaoAB(tipo: .abx, semente: semente, pares: pares), motor: motor,
                                                      pasta: armazem.pasta(de: id), id: id)
            try await armazem.salvar(sessao)
            #expect(sessao.ensaios.count == 2 * 3 + 2)
            resumo.append(["musica": musica.chave, "job": musica.job, "sessao_abx": id.uuidString, "semente": String(semente),
                           "trecho_build": "\(trechos.build.inicioS)-\(trechos.build.fimS) s", "trecho_drop": "\(trechos.drop.inicioS)-\(trechos.drop.fimS) s",
                           "nativo": nativo.path, "python": python.path])
            print("AUDIÇÃO \(musica.chave): sessão ABX \(id.uuidString), build \(trechos.build.inicioS)–\(trechos.build.fimS) s, drop \(trechos.drop.inicioS)–\(trechos.drop.fimS) s, pasta \(pasta.path)")
        }
        let dados = try JSONSerialization.data(withJSONObject: resumo, options: [.prettyPrinted, .sortedKeys])
        try dados.write(to: Self.pastaDeAudicao.appending(path: "sessoes.json"), options: .atomic)
    }

    // Tarefas 19.9 e 19.10: o render do Python contra o render nativo `v1` com a análise NATIVA, nas duas músicas reais e nos mesmos trechos da Fase 3
    // (último build e 8 primeiros compassos do drop seguinte, pelos marcos). O Python fica na linha de base do job; o candidato é o nativo com a análise
    // nativa de cada música. Grava `nativo_v1_analise_nativa.wav` e `analise_nativa.json` ao lado dos arquivos da Fase 3 e as sessões no `sessoes-fase4.json`.
    @Test("grava o render nativo v1 com a análise nativa e prepara uma sessão ABX por música (Fase 4)")
    func prepararAudicaoDaFase4() async throws {
        let motor = MotorNativo(threads: ProcessInfo.processInfo.activeProcessorCount, cacheDeCompassosMB: 2048)
        let armazem = ArmazemAB()
        var resumo: [[String: String]] = []
        for musica in MusicaReal.todas {
            let (_, planoJSON, stems) = try await musica.carregar(motor: motor)
            let plano = try Plano(json: planoJSON)
            let nativa = try await motor.analisar(try await musica.entradaDaAnalise(motor))
            let r = try await motor.renderizar(analise: nativa, plano: plano, stems: stems)

            let pasta = Self.pastaDeAudicao.appending(path: musica.chave, directoryHint: .isDirectory)
            let fm = FileManager.default
            try fm.createDirectory(at: pasta, withIntermediateDirectories: true)
            let nativo = pasta.appending(path: "nativo_v1_analise_nativa.wav"), python = pasta.appending(path: "python.wav")
            try await motor.gravarWAV(r.master, em: nativo, bits: 24)
            if !fm.fileExists(atPath: python.path) { try ligar(musica.repositorio.appending(path: ".stems/gui/jobs/\(musica.job)/remix.wav"), em: python) }
            try Data(EscritorJSON.escrever(nativa.paraDict(), indentacao: nil).utf8).write(to: pasta.appending(path: "analise_nativa.json"), options: .atomic)

            let trechos = try #require(trechosDaAudicao(marcos: r.marcos, fimMusicalS: Double(r.fimMusical) / 44100), "\(musica.chave): o plano não tem um drop depois do último build")
            var pares: [ParAB] = []
            for (nome, trecho) in [("último build", trechos.build), ("8 compassos do drop", trechos.drop)] {
                pares.append(ParAB(musica: "\(musica.chave): \(nome) (Fase 4)",
                                   linhaDeBase: ComponenteAB(origem: OrigemAB(python: musica.job), versaoDoPlano: 1, arquivo: python, trecho: trecho),
                                   candidata: ComponenteAB(origem: OrigemAB(perfil: "v1"), versaoDoPlano: 1, arquivo: nativo, trecho: trecho)))
            }
            let id = UUID()
            let semente: UInt64 = 20_261_201 + UInt64(resumo.count)
            let sessao = try await PreparoAB.preparar(PedidoDeSessaoAB(tipo: .abx, semente: semente, pares: pares), motor: motor,
                                                      pasta: armazem.pasta(de: id), id: id)
            try await armazem.salvar(sessao)
            #expect(sessao.ensaios.count == 2 * 3 + 2)
            resumo.append(["musica": musica.chave, "job": musica.job, "sessao_abx": id.uuidString, "semente": String(semente),
                           "trecho_build": "\(trechos.build.inicioS)-\(trechos.build.fimS) s", "trecho_drop": "\(trechos.drop.inicioS)-\(trechos.drop.fimS) s",
                           "nativo": nativo.path, "python": python.path, "analise_nativa": pasta.appending(path: "analise_nativa.json").path])
            print("AUDIÇÃO FASE 4 \(musica.chave): sessão ABX \(id.uuidString), build \(trechos.build.inicioS)–\(trechos.build.fimS) s, drop \(trechos.drop.inicioS)–\(trechos.drop.fimS) s, pasta \(pasta.path)")
        }
        let dados = try JSONSerialization.data(withJSONObject: resumo, options: [.prettyPrinted, .sortedKeys])
        try dados.write(to: Self.pastaDeAudicao.appending(path: "sessoes-fase4.json"), options: .atomic)
    }

    /// Link físico (mesmo volume, sem copiar 45 MB por arquivo); se falhar, copia.
    private func ligar(_ origem: URL, em destino: URL) throws {
        try? FileManager.default.removeItem(at: destino)
        do { try FileManager.default.linkItem(at: origem, to: destino) } catch { try FileManager.default.copyItem(at: origem, to: destino) }
    }
}
