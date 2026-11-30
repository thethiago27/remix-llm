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

/// A regra do usuário para as sessões da Fase 6: a cópia do plano sem "sirene" no `fx` de nenhuma seção (o resto, igual e na mesma ordem).
func planoSemSirene(_ plano: JSONValor) -> JSONValor {
    plano.atualizando(["secoes"]) { secoes in
        guard case .lista(let lista) = secoes else { return secoes }
        return .lista(lista.map { secao in
            secao.atualizando(["fx"]) { fx in
                guard case .lista(let efeitos) = fx else { return fx }
                return .lista(efeitos.filter { $0 != .texto("sirene") })
            }
        })
    }
}

/// O que o preparo da Fase 3 grava em `audicao/<musica>/`.
let arquivosDaAudicaoDaFase3 = ["nativo_v1.wav", "python.wav", "analise.json", "plano.json", "stems-do-python"]

/// Antes de gravar de novo os arquivos da Fase 3 em `audicao/<musica>/`: só eles saem (F6). Os da Fase 4 (`*_analise_nativa*`) e os da
/// Fase 6 (`fase6_*`, `plano_sem_sirene.json`, `python_sem_sirene.wav`) ficam.
func limparArquivosDaFase3(em pasta: URL) throws {
    let fm = FileManager.default
    for nome in arquivosDaAudicaoDaFase3 { try? fm.removeItem(at: pasta.appending(path: nome)) }
    try fm.createDirectory(at: pasta.appending(path: "stems-do-python"), withIntermediateDirectories: true)
}

@Suite("Audição: limpeza da pasta de cada música")
struct LimpezaDaAudicaoTests {
    @Test("o preparo da Fase 3 apaga só os arquivos da Fase 3: os da Fase 4 e os sem sirene da Fase 6 ficam (numa pasta temporária)")
    func soOsArquivosDaFase3() throws {
        let fm = FileManager.default
        let raiz = fm.temporaryDirectory.appending(path: "audicao-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? fm.removeItem(at: raiz) }
        let pasta = raiz.appending(path: "guess", directoryHint: .isDirectory)
        try fm.createDirectory(at: pasta.appending(path: "stems-do-python"), withIntermediateDirectories: true)
        let daFase3 = ["nativo_v1.wav", "python.wav", "analise.json", "plano.json", "stems-do-python/vocals.wav"]
        let outros = ["nativo_v1_analise_nativa.wav", "analise_nativa.json", "plano_sem_sirene.json", "python_sem_sirene.wav",
                      "fase6_nativo_v1_completo.wav", "fase6_analise_nativa_stems_nativos.json"]
        for nome in daFase3 + outros { try Data(nome.utf8).write(to: pasta.appending(path: nome)) }
        try limparArquivosDaFase3(em: pasta)
        for nome in outros { #expect(fm.fileExists(atPath: pasta.appending(path: nome).path), "\(nome) foi apagado") }
        for nome in daFase3 { #expect(!fm.fileExists(atPath: pasta.appending(path: nome).path), "\(nome) ficou") }
        #expect(try fm.contentsOfDirectory(atPath: pasta.appending(path: "stems-do-python").path).isEmpty)
    }
}

/// O plano e o WAV do Python sem sirene de uma música (tarefa 25.8), da linha de base em `qualidade/sem-sirene-2026-11-29/` (só leitura),
/// e não do cache de audição, que "Limpar caches" apaga e que não dá para refazer depois da Fase 7 (achados E3 e F3).
enum CopiaSemSirene {
    static let raiz = Referencias.local("qualidade/sem-sirene-2026-11-29")

    struct Alterada: Error, CustomStringConvertible {
        let arquivo: String, esperado: String, lido: String
        var description: String { "\(arquivo): SHA-256 \(lido), o manifesto da linha de base diz \(esperado)" }
    }

    /// Cada arquivo conferido pelo SHA-256 do `manifesto.json` da pasta: o mesmo manifesto liga o WAV ao plano.
    static func conferida(_ musica: String, raiz: URL = raiz) throws -> (plano: URL, wav: URL) {
        let manifesto = try JSONSerialization.jsonObject(with: Data(contentsOf: raiz.appending(path: "manifesto.json"))) as? [String: Any]
        let arquivos = manifesto?["arquivos"] as? [String: [String: Any]] ?? [:]
        func conferido(_ nome: String) throws -> URL {
            let relativo = "\(musica)/\(nome)"
            let url = raiz.appending(path: relativo)
            let esperado = arquivos[relativo]?["sha256"] as? String ?? "(fora do manifesto)"
            let lido = GerenciadorDePesos.sha256(de: url) ?? "(arquivo ausente)"
            guard lido == esperado else { throw Alterada(arquivo: url.path, esperado: esperado, lido: lido) }
            return url
        }
        return (try conferido("plano_sem_sirene.json"), try conferido("python_sem_sirene.wav"))
    }
}

@Suite("Audição da Fase 6: a cópia sem sirene da linha de base", .enabled(if: Referencias.locaisDisponiveis))
struct CopiaSemSireneTests {
    @Test("o preparo da Fase 6 lê o plano e o WAV sem sirene de qualidade/sem-sirene-2026-11-29/, conferidos pelo SHA-256 do manifesto de lá; um arquivo alterado reprova")
    func daLinhaDeBase() throws {
        let raiz = CopiaSemSirene.raiz
        for musica in MusicaReal.todas {
            let copia = try CopiaSemSirene.conferida(musica.chave)
            #expect(copia.plano == raiz.appending(path: "\(musica.chave)/plano_sem_sirene.json"), "\(copia.plano.path)")
            #expect(copia.wav == raiz.appending(path: "\(musica.chave)/python_sem_sirene.wav"), "\(copia.wav.path)")
        }
        // numa pasta temporária, com links para os arquivos de lá (só leitura): o plano de Guess trocado e o hash do WAV de Hot & Sexy trocado
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory.appending(path: "sem-sirene-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? fm.removeItem(at: tmp) }
        for musica in MusicaReal.todas {
            try fm.createDirectory(at: tmp.appending(path: musica.chave), withIntermediateDirectories: true)
            try fm.createSymbolicLink(at: tmp.appending(path: "\(musica.chave)/python_sem_sirene.wav"),
                                      withDestinationURL: raiz.appending(path: "\(musica.chave)/python_sem_sirene.wav"))
        }
        try Data("{}".utf8).write(to: tmp.appending(path: "guess/plano_sem_sirene.json"))
        try fm.createSymbolicLink(at: tmp.appending(path: "hot-sexy/plano_sem_sirene.json"), withDestinationURL: raiz.appending(path: "hot-sexy/plano_sem_sirene.json"))
        var manifesto = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: raiz.appending(path: "manifesto.json"))) as? [String: Any])
        var arquivos = try #require(manifesto["arquivos"] as? [String: [String: Any]])
        arquivos["hot-sexy/python_sem_sirene.wav"]?["sha256"] = String(repeating: "0", count: 64)
        manifesto["arquivos"] = arquivos
        try JSONSerialization.data(withJSONObject: manifesto).write(to: tmp.appending(path: "manifesto.json"))
        #expect(throws: CopiaSemSirene.Alterada.self) { try CopiaSemSirene.conferida("guess", raiz: tmp) }
        #expect(throws: CopiaSemSirene.Alterada.self) { try CopiaSemSirene.conferida("hot-sexy", raiz: tmp) }
    }
}

@Suite("Audição da Fase 3 (REMIX_AUDICAO=1)", .serialized, .enabled(if: audicaoLigada))
struct AudicaoTests {
    static let pastaDeAudicao = FileManager.default.homeDirectoryForCurrentUser.appending(path: "Library/Caches/RemixStudio/audicao", directoryHint: .isDirectory)

    @Test("grava os renders nativo v1 e do Python de cada música e prepara uma sessão ABX por música")
    func prepararAudicao() async throws {
        try Referencias.exigirLocais()
        let motor = MotorNativo(threads: ProcessInfo.processInfo.activeProcessorCount, cacheDeCompassosMB: 2048)
        let armazem = ArmazemAB()
        var resumo: [[String: String]] = []
        for musica in MusicaReal.todas {
            let (analise, planoJSON, stems) = try await musica.carregar(motor: motor)
            let plano = try Plano(json: planoJSON)
            let r = try await motor.renderizar(analise: analise, plano: plano, stems: stems)

            let pasta = Self.pastaDeAudicao.appending(path: musica.chave, directoryHint: .isDirectory)
            try limparArquivosDaFase3(em: pasta)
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
        try Referencias.exigirLocais()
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

    // Tarefa 25.8: as sessões ABX da Fase 6, com a regra do usuário: nenhuma seção com "sirene". Os dois lados de cada sessão renderizam a
    // mesma cópia do plano do job sem "sirene" (`plano_sem_sirene.json`, gravada pelo `scripts/fase6_render_python_sem_sirene.py`, que também
    // gravou o lado Python renderizado de novo com a `.venv`). Os dois arquivos vêm da linha de base (`CopiaSemSirene`), não do cache. Por música:
    // 1. "stems": mesmo plano e mesma análise (a do Python), render nativo v1 com os stems do Python contra render nativo v1 com os stems
    //    nativos (htdemucs-cpp, da tarefa 25.6, em `audicao/fase6/caches`);
    // 2. "completo": o Python (cópia sem sirene) contra o v1 inteiramente nativo (separação, análise e render).
    // Trechos: o último build e os 8 primeiros compassos do drop seguinte, pelos marcos, como nas Fases 3 e 4. Resumo em `sessoes-fase6.json`.
    @Test("prepara as duas sessões ABX da Fase 6 por música (stems do Python contra nativos; Python contra v1 todo nativo), sem sirene")
    func prepararAudicaoDaFase6() async throws {
        try PesosLocais.exigir()
        try Referencias.exigirLocais()
        let motor = MotorNativo(threads: ProcessInfo.processInfo.activeProcessorCount, cacheDeCompassosMB: 2048)
        let armazem = ArmazemAB()
        let pesos = GerenciadorDePesos(pasta: PastaDaFase6.raiz.appending(path: "Modelos"))
        _ = try await pesos.usarArquivoLocal(PesosLocais.url)
        var resumo: [[String: String]] = []
        for musica in MusicaReal.todas {
            let pasta = Self.pastaDeAudicao.appending(path: musica.chave, directoryHint: .isDirectory)
            let (analiseDoPython, planoDoJob, stemsDoPython) = try await musica.carregar(motor: motor)
            let semSirene = try CopiaSemSirene.conferida(musica.chave)
            let copia = planoSemSirene(planoDoJob)
            let gravadaPeloPython = try LeitorJSON.ler(String(contentsOf: semSirene.plano, encoding: .utf8))
            // F2: com cópias diferentes, nenhuma sessão é salva no armazém A/B
            try #require(copia == gravadaPeloPython, "\(musica.chave): a cópia sem sirene do Python difere da do Swift")
            let plano = try Plano(json: copia)
            #expect(plano.secoes.allSatisfy { !$0.fx.contains(.sirene) })
            let pythonSemSirene = semSirene.wav

            // os stems nativos (os da 25.6 se já existem; senão, separa agora)
            let mp3 = try #require(try musica.mp3DoMix())
            let nativos = try await SeparadorNativo(motor: motor, caches: PastaDaFase6.caches, pesos: pesos).separar(mp3)
            func estereo(_ nome: String) async throws -> AudioNativo {
                try await motor.converter(try await motor.decodificar(nativos.caminho(nome)), taxa: 44100, canais: 2)
            }
            let stemsNativos = StemsDoRender(vocal: try await estereo("vocals"), bateria: try await estereo("drums"), harmonia: try await estereo("other"))

            // 1. stems: mesma análise (a do Python), stems do Python contra stems nativos
            let comStemsDoPython = try await motor.renderizar(analise: analiseDoPython, plano: plano, stems: stemsDoPython)
            let comStemsNativos = try await motor.renderizar(analise: analiseDoPython, plano: plano, stems: stemsNativos)
            let arquivoStemsPython = pasta.appending(path: "fase6_nativo_stems_python.wav"), arquivoStemsNativos = pasta.appending(path: "fase6_nativo_stems_nativos.wav")
            try await motor.gravarWAV(comStemsDoPython.master, em: arquivoStemsPython, bits: 24)
            try await motor.gravarWAV(comStemsNativos.master, em: arquivoStemsNativos, bits: 24)

            // 2. completo: análise nativa com os stems nativos, render nativo, contra o Python sem sirene
            let entrada = EntradaDaAnalise(mix: try await motor.decodificar(mp3), vocal: try await motor.decodificar(nativos.caminho("vocals")),
                                           base: try await motor.decodificar(nativos.caminho("bass")), harmonia: try await motor.decodificar(nativos.caminho("other")))
            let analiseNativa = try await motor.analisar(entrada)
            let validacao = validarPlano(copia, analise: analiseNativa, stems: nativos.disponiveis())
            #expect(validacao.ok, "\(musica.chave): a cópia sem sirene não passa com a análise toda nativa: \(validacao.erros)")
            let todoNativo = try await motor.renderizar(analise: analiseNativa, plano: plano, stems: stemsNativos)
            let arquivoTodoNativo = pasta.appending(path: "fase6_nativo_v1_completo.wav")
            try await motor.gravarWAV(todoNativo.master, em: arquivoTodoNativo, bits: 24)
            try Data(EscritorJSON.escrever(analiseNativa.paraDict(), indentacao: nil).utf8)
                .write(to: pasta.appending(path: "fase6_analise_nativa_stems_nativos.json"), options: .atomic)

            let sessoes: [(nome: String, base: (OrigemAB, URL), candidata: (OrigemAB, URL), marcos: ResultadoDoRender)] = [
                ("stems", (OrigemAB(perfil: "v1", flags: ["stems-python"]), arquivoStemsPython),
                 (OrigemAB(perfil: "v1", flags: ["stems-htdemucs-cpp"]), arquivoStemsNativos), comStemsNativos),
                ("completo", (OrigemAB(python: "\(musica.job)-sem-sirene"), pythonSemSirene),
                 (OrigemAB(perfil: "v1", flags: ["analise-nativa", "separacao-nativa"]), arquivoTodoNativo), todoNativo),
            ]
            for sessao in sessoes {
                let r = sessao.marcos
                let trechos = try #require(trechosDaAudicao(marcos: r.marcos, fimMusicalS: Double(r.fimMusical) / 44100),
                                           "\(musica.chave): o plano não tem um drop depois do último build")
                var pares: [ParAB] = []
                for (nome, trecho) in [("último build", trechos.build), ("8 compassos do drop", trechos.drop)] {
                    pares.append(ParAB(musica: "\(musica.chave): \(nome) (Fase 6, \(sessao.nome), sem sirene)",
                                       linhaDeBase: ComponenteAB(origem: sessao.base.0, versaoDoPlano: 1, arquivo: sessao.base.1, trecho: trecho),
                                       candidata: ComponenteAB(origem: sessao.candidata.0, versaoDoPlano: 1, arquivo: sessao.candidata.1, trecho: trecho)))
                }
                let id = UUID()
                let semente: UInt64 = 20_261_206 + UInt64(resumo.count)
                let preparada = try await PreparoAB.preparar(PedidoDeSessaoAB(tipo: .abx, semente: semente, pares: pares), motor: motor,
                                                             pasta: armazem.pasta(de: id), id: id)
                try await armazem.salvar(preparada)
                #expect(preparada.ensaios.count == 2 * 3 + 2)
                resumo.append(["musica": musica.chave, "job": musica.job, "comparacao": sessao.nome, "sessao_abx": id.uuidString, "semente": String(semente),
                               "trecho_build": "\(trechos.build.inicioS)-\(trechos.build.fimS) s", "trecho_drop": "\(trechos.drop.inicioS)-\(trechos.drop.fimS) s",
                               "linha_de_base": sessao.base.1.path, "candidata": sessao.candidata.1.path, "plano": semSirene.plano.path])
                print("AUDIÇÃO FASE 6 \(musica.chave) \(sessao.nome): sessão ABX \(id.uuidString), semente \(semente), build \(trechos.build.inicioS)–\(trechos.build.fimS) s, drop \(trechos.drop.inicioS)–\(trechos.drop.fimS) s")
            }
        }
        let dados = try JSONSerialization.data(withJSONObject: resumo, options: [.prettyPrinted, .sortedKeys])
        try dados.write(to: Self.pastaDeAudicao.appending(path: "sessoes-fase6.json"), options: .atomic)
    }

    /// Link físico (mesmo volume, sem copiar 45 MB por arquivo); se falhar, copia.
    private func ligar(_ origem: URL, em destino: URL) throws {
        try? FileManager.default.removeItem(at: destino)
        do { try FileManager.default.linkItem(at: origem, to: destino) } catch { try FileManager.default.copyItem(at: origem, to: destino) }
    }
}
