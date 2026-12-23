import CoreML
import Foundation
import Testing
@testable import RemixCore

// Tarefa 47.8, Frente E1 (design de 09/12/2026): o separador pelo HTDemucs em CoreML, com os modelos sintéticos (o de verdade é conferido
// em ModelosReaisTests, com REMIX_MODELOS_REAIS). Os modelos sintéticos de Tests/Referencias/separacao-coreml têm a interface provisória (mix [1, 2, 4096] -> stems
// [1, 4, 2, 4096]) e nenhuma memória: drums = 0,5 mix, bass = -0,25 mix, other = 0,125 mix com os canais trocados e vocals = mix com o
// canal direito invertido; um tem a saída em Float32, o outro em Float16 (tools/conversao-coreml/modelos_sinteticos.py).

/// A média e o desvio (n − 1) do mix mono, contados aqui à parte do `SeparacaoEmBlocos.normalizacao`.
private func mediaEDesvio(_ esquerdo: [Float], _ direito: [Float]) -> (media: Float, desvio: Float) {
    let mono = zip(esquerdo, direito).map { (Double($0) + Double($1)) / 2 }
    let media = mono.reduce(0, +) / Double(mono.count)
    let variancia = mono.count > 1 ? mono.reduce(0) { $0 + ($1 - media) * ($1 - media) } / Double(mono.count - 1) : 0
    return (Float(media), variancia > 0 ? Float(variancia.squareRoot()) : 1)
}

/// Os 4 stems que os modelos sintéticos dão para um mix (esquerdo, direito), na ordem de `Stems.doDemucs`, cada um com os dois canais. O
/// modelo recebe o mix normalizado e o stem volta com o desvio e a média: numa conta linear a × x, sai a × (x − média) + média.
private func stemsEsperados(_ esquerdo: [Float], _ direito: [Float]) -> [[Float]] {
    let media = mediaEDesvio(esquerdo, direito).media
    func linear(_ a: Float, _ x: [Float]) -> [Float] { x.map { a * ($0 - media) + media } }
    return [linear(0.5, esquerdo), linear(0.5, direito), linear(-0.25, esquerdo), linear(-0.25, direito),
            linear(0.125, direito), linear(0.125, esquerdo), linear(1, esquerdo), linear(-1, direito)]
}

private func sinal(_ n: Int) -> (esquerdo: [Float], direito: [Float]) {
    ((0..<n).map { Float(0.5 * sin(2 * Double.pi * 440 * Double($0) / 44100)) },
     (0..<n).map { Float(0.3 * sin(2 * Double.pi * 660 * Double($0) / 44100) + 0.1 * cos(Double($0) / 7)) })
}

private func audio(_ esquerdo: [Float], _ direito: [Float], taxa: Double = 44100) throws -> AudioNativo {
    try AudioNativo.construir(canais: 2, amostras: esquerdo.count, taxa: taxa) { canal, buffer in
        _ = buffer.update(fromContentsOf: canal == 0 ? esquerdo : direito)
    }
}

private func maiorDiferenca(_ stems: [Float], _ esperados: [[Float]]) -> Float {
    let n = esperados[0].count
    var maior: Float = 0
    for (faixa, esperado) in esperados.enumerated() {
        for i in 0..<n { maior = max(maior, abs(stems[faixa * n + i] - esperado[i])) }
    }
    return maior
}

/// Um modelo em Swift, sem memória, para a sobreposição sem o CoreML: a conta de cada stem tem uma constante, que só sai certa se os pesos das
/// janelas somarem 1 em toda amostra.
private final class ModeloFalso: ModeloDeSeparacao, @unchecked Sendable {
    let identificador = "falso"
    let bloco: Int
    private let trava = NSLock()
    private var chamadas = 0
    var contagem: Int { trava.withLock { chamadas } }

    init(bloco: Int) { self.bloco = bloco }

    static func conta(_ esquerdo: Float, _ direito: Float) -> [Float] {
        [0.5 * esquerdo + 0.1, 0.5 * direito - 0.2, esquerdo * esquerdo, direito * esquerdo, direito, esquerdo, 0.3, -esquerdo]
    }

    private var primeira: [Float] = []
    /// A entrada da primeira chamada, para conferir a normalização.
    var primeiraEntrada: [Float] { trava.withLock { primeira } }

    func separar(mix: [Float]) throws -> [Float] {
        trava.withLock {
            if chamadas == 0 { primeira = mix }
            chamadas += 1
        }
        var saida = [Float](repeating: 0, count: 8 * bloco)
        for i in 0..<bloco {
            for (faixa, valor) in Self.conta(mix[i], mix[bloco + i]).enumerated() { saida[faixa * bloco + i] = valor }
        }
        return saida
    }
}

private final class Contador: @unchecked Sendable {
    private let trava = NSLock()
    private var total = 0
    func somar() { trava.withLock { total += 1 } }
    var valor: Int { trava.withLock { total } }
}

private let memoriaDeSobra = MemoriaDoSistema(disponivel: 64_000_000_000, fisica: 128_000_000_000)

@Suite("O separador em CoreML (tarefa 47.8, Frente E1)")
struct SeparadorCoreMLTests {
    @Test("a geometria do bloco: igual nas duas taxas a 44,1 kHz; a 48 kHz, o bloco da entrada arredonda para cima; a sobreposição é um quarto")
    func geometria() {
        #expect(SeparacaoEmBlocos.geometriaDeBloco(taxaEntrada: 44100, taxaModelo: 44100, blocoModelo: 343_980, hopModelo: 257_985)
                == .init(blocoDeEntrada: 343_980, avancoDeEntrada: 257_985, blocoDeSaida: 343_980, avancoDeSaida: 257_985))
        #expect(SeparacaoEmBlocos.geometriaDeBloco(taxaEntrada: 48000, taxaModelo: 44100, blocoModelo: 4096, hopModelo: 3072)
                == .init(blocoDeEntrada: 4459, avancoDeEntrada: 3344, blocoDeSaida: 4096, avancoDeSaida: 3072))
        #expect(SeparacaoEmBlocos.sobreposicao(bloco: 4096) == 1024)
    }

    @Test("a memória: o modelo mais 48 bytes por amostra; recusa abaixo da livre ou de 80% da RAM, com a sugestão do htdemucs-cpp")
    func memoria() throws {
        #expect(SeparacaoEmBlocos.memoriaNecessaria(amostras: 0) == 450_000_000)
        let dezMinutos = 26_460_000
        #expect(SeparacaoEmBlocos.memoriaNecessaria(amostras: dezMinutos) == 450_000_000 + 48 * 26_460_000)
        let pouca = #expect(throws: ErroDaSeparacaoCoreML.self) {
            try SeparacaoEmBlocos.conferirMemoria(amostras: dezMinutos, memoria: MemoriaDoSistema(disponivel: 1_000_000_000, fisica: 16_000_000_000))
        }
        #expect(pouca == .memoria(necessaria: 1_720_080_000, limite: 1_000_000_000))
        #expect(pouca?.errorDescription == "A separação em CoreML precisa de 1,7 GB de memória e há 1,0 GB livres. Feche outros apps ou use a "
                + "separação nativa (htdemucs-cpp).")
        // 80% da RAM manda mesmo com muita memória livre informada
        let teto = #expect(throws: ErroDaSeparacaoCoreML.self) {
            try SeparacaoEmBlocos.conferirMemoria(amostras: dezMinutos, memoria: MemoriaDoSistema(disponivel: 8_000_000_000, fisica: 2_000_000_000))
        }
        #expect(teto == .memoria(necessaria: 1_720_080_000, limite: 1_600_000_000))
        try SeparacaoEmBlocos.conferirMemoria(amostras: dezMinutos, memoria: MemoriaDoSistema(disponivel: 1_720_080_000, fisica: 16_000_000_000))
        try SeparacaoEmBlocos.conferirMemoria(amostras: dezMinutos, memoria: MemoriaDoSistema(disponivel: nil, fisica: 16_000_000_000))

        let atual = MemoriaDoSistema.atual()
        #expect(atual.fisica == ProcessInfo.processInfo.physicalMemory)
        #expect((atual.disponivel ?? 0) > 0 && (atual.disponivel ?? 0) <= atual.fisica)
    }

    @Test("a sobreposição dos blocos dá a conta de cada amostra em qualquer tamanho, com um bloco por avanço, o progresso até 1 e o cancelamento",
          arguments: [1, 63, 64, 65, 151, 1000])
    func blocos(n: Int) async throws {
        let (esquerdo, direito) = sinal(n)
        let modelo = ModeloFalso(bloco: 64)
        var fracoes: [Double] = []
        let stems = try await SeparacaoEmBlocos.separar(try audio(esquerdo, direito), modelo: modelo, progresso: { fracoes.append($0) })
        let (media, desvio) = mediaEDesvio(esquerdo, direito)
        let esperados = (0..<8).map { faixa in
            (0..<n).map { ModeloFalso.conta((esquerdo[$0] - media) / desvio, (direito[$0] - media) / desvio)[faixa] * desvio + media }
        }
        #expect(maiorDiferenca(stems, esperados) <= 2e-6)
        let blocos = Array(stride(from: 0, to: max(n - 16, 1), by: 48)).count
        #expect(modelo.contagem == blocos)
        #expect(fracoes == (1...blocos).map { Double($0) / Double(blocos) })

        if blocos > 1 {
            let outro = ModeloFalso(bloco: 64)
            await #expect(throws: CancellationError.self) {
                _ = try await SeparacaoEmBlocos.separar(try audio(esquerdo, direito), modelo: outro, cancelado: { outro.contagem >= 1 })
            }
            #expect(outro.contagem == 1)
        }
    }

    @Test("a normalização do demucs: média e desvio (n − 1) do mix mono da música inteira; o modelo recebe o mix normalizado e os stems voltam com a escala; sem variação, o desvio é 1")
    func normalizacao() async throws {
        for (esquerdo, direito, media, desvio) in [([Float(1), 2, 3], [Float(3), 4, 5], Float(3), Float(1)),
                                                    ([0.25, 0.25], [0.25, 0.25], 0.25, 1),  // sem variação
                                                    ([0.5], [0.1], 0.3, 1)] {                // uma amostra só
            let normalizacao = SeparacaoEmBlocos.normalizacao(try audio(esquerdo, direito))
            #expect(normalizacao.media == media && normalizacao.desvio == desvio, "\(esquerdo) \(direito)")
        }

        // numa música de um bloco só, o modelo recebe o mix mono com média 0 e desvio 1, e o último trecho do bloco é zero
        let (esquerdo, direito) = sinal(50)
        let deslocado = (esquerdo.map { 3 * $0 + 0.7 }, direito.map { 3 * $0 + 0.7 })
        let modelo = ModeloFalso(bloco: 64)
        let stems = try await SeparacaoEmBlocos.separar(try audio(deslocado.0, deslocado.1), modelo: modelo)
        let entrada = modelo.primeiraEntrada
        let mono = (0..<50).map { (Double(entrada[$0]) + Double(entrada[64 + $0])) / 2 }
        let media = mono.reduce(0, +) / 50
        let desvio = (mono.reduce(0) { $0 + ($1 - media) * ($1 - media) } / 49).squareRoot()
        #expect(abs(media) < 1e-6 && abs(desvio - 1) < 1e-5)
        #expect(entrada[50..<64].allSatisfy { $0 == 0 } && entrada[(64 + 50)...].allSatisfy { $0 == 0 })
        // a constante 0,3 do stem 7 volta como 0,3 × desvio + média
        let (m, d) = mediaEDesvio(deslocado.0, deslocado.1)
        #expect(stems[6 * 50..<7 * 50].allSatisfy { abs($0 - (0.3 * d + m)) < 1e-5 })
    }

    @Test("no CoreML: a interface sai da descrição do modelo, a saída em Float32 e em Float16 é lida pelos strides, e outro modelo é recusado")
    func coreML() async throws {
        let n = 3 * 3072 + 123
        let (esquerdo, direito) = sinal(n)
        for (nome, tolerancia) in [("separacao-fp32", Float(1e-6)), ("separacao-fp16", Float(2e-3))] {
            let modelo = try ModeloDeSeparacaoCoreML(compilado: Referencias.versionada("separacao-coreml/\(nome).mlmodelc"), identificador: nome)
            #expect(modelo.bloco == 4096 && modelo.identificador == nome)
            #expect(modelo.unidades == .cpuOnly, "o HTDemucs de verdade leva 0,9 s por bloco na CPU e mais de 100 s na GPU")
            let stems = try await SeparacaoEmBlocos.separar(try audio(esquerdo, direito), modelo: modelo)
            let diferenca = maiorDiferenca(stems, stemsEsperados(esquerdo, direito))
            #expect(diferenca <= tolerancia, "\(nome): \(diferenca)")
        }
        let outro = #expect(throws: ErroDaSeparacaoCoreML.self) {
            _ = try ModeloDeSeparacaoCoreML(compilado: Referencias.versionada("grade-neural/grade-sintetica.mlmodelc"), identificador: "x")
        }
        #expect(outro == .modelo("a interface não é mix [1, 2, L] em Float32 -> stems [1, 4, 2, L] em Float32 ou Float16"))
        let falta = #expect(throws: ErroDaSeparacaoCoreML.self) {
            _ = try ModeloDeSeparacaoCoreML(compilado: Referencias.versionada("separacao-coreml/nao-existe.mlmodelc"), identificador: "x")
        }
        guard case .modelo(let motivo)? = falta else { Issue.record("sem o erro do modelo"); return }
        #expect(motivo.hasPrefix("o CoreML não abriu nao-existe.mlmodelc"))
    }

    @Test("o separador grava os 4 stems em float32 em htdemucs-coreml/<chave>, reaproveita o cache sem abrir o modelo, separa de novo quando pedido e, sem memória, recusa antes de abrir o modelo")
    func separador() async throws {
        let raiz = FileManager.default.temporaryDirectory.appendingPathComponent("separador-coreml-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: raiz, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: raiz) }
        let motor = MotorNativo(threads: 2, cacheDeCompassosMB: 64)
        let caches = GerenciadorDeCaches(raiz: raiz.appendingPathComponent("Caches", isDirectory: true))
        let n = 44100 + 77
        let (esquerdo, direito) = sinal(n)
        let musica = raiz.appendingPathComponent("musica.wav")
        try await motor.gravarWAV(try audio(esquerdo, direito), em: musica, bits: 32)
        let chave = try chaveDaMusica(musica)

        let aberturas = Contador()
        let compilado = Referencias.versionada("separacao-coreml/separacao-fp32.mlmodelc")
        func separador(deNovo: Bool = false, memoria: MemoriaDoSistema = memoriaDeSobra) -> SeparadorCoreML {
            SeparadorCoreML(motor: motor, caches: caches, separarDeNovo: deNovo, memoria: { memoria }) {
                aberturas.somar()
                return try ModeloDeSeparacaoCoreML(compilado: compilado, identificador: "sintetico")
            }
        }
        #expect(separador().identificador == "htdemucs-coreml")

        let stems = try await separador().separar(musica)
        #expect(stems.pasta == caches.pastaStemsCoreML(chave: chave))
        #expect(Set(try FileManager.default.contentsOfDirectory(atPath: stems.pasta.path)) == ["drums.wav", "bass.wav", "other.wav", "vocals.wav"])
        #expect(Set(try FileManager.default.contentsOfDirectory(atPath: stems.pasta.deletingLastPathComponent().path)) == [chave],
                "sobrou uma pasta temporária")
        #expect(aberturas.valor == 1)
        let esperados = stemsEsperados(esquerdo, direito)
        for (indice, nome) in Stems.doDemucs.enumerated() {
            let lido = try await motor.decodificar(stems.caminho(nome))
            #expect(lido.canais == 2 && lido.taxa == 44100 && lido.amostras == n)
            let diferenca = maiorDiferenca(lido.copiarCanal(0) + lido.copiarCanal(1), [esperados[2 * indice], esperados[2 * indice + 1]])
            #expect(diferenca <= 1e-6, "\(nome): \(diferenca)")
        }

        _ = try await separador().separar(musica)
        #expect(aberturas.valor == 1, "o cache não foi reaproveitado")
        _ = try await separador(deNovo: true).separar(musica)
        #expect(aberturas.valor == 2)

        // sem memória: recusa antes de abrir o modelo, e os stems de antes ficam
        let semMemoria = await #expect(throws: ErroDaSeparacaoCoreML.self) {
            _ = try await separador(deNovo: true, memoria: MemoriaDoSistema(disponivel: 100_000_000, fisica: 16_000_000_000)).separar(musica)
        }
        #expect(semMemoria == .memoria(necessaria: SeparacaoEmBlocos.memoriaNecessaria(amostras: n), limite: 100_000_000))
        #expect(aberturas.valor == 2)
        #expect(Stems.doDemucs.allSatisfy(stems.tem))
    }

    @Test("o cache de cada separador: com o CoreML escolhido, só os stems dele; com o nativo, nunca os do CoreML; os do projeto valem para os dois")
    func caches() throws {
        let raiz = FileManager.default.temporaryDirectory.appendingPathComponent("caches-coreml-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: raiz) }
        let caches = GerenciadorDeCaches(raiz: raiz.appendingPathComponent("Caches", isDirectory: true))
        let chave = "musica_0123abcd"
        func criarStems(_ pasta: URL) throws {
            try FileManager.default.createDirectory(at: pasta, withIntermediateDirectories: true)
            for nome in Stems.doDemucs { try Data([0]).write(to: pasta.appendingPathComponent("\(nome).wav")) }
        }

        #expect(caches.buscarStems(chave: chave, separador: .demucsCoreML) == nil)
        #expect(caches.buscarStems(chave: chave, separador: .demucsCoreMLPro) == nil)
        try criarStems(caches.pastaStemsNativos(chave: chave))
        #expect(caches.buscarStems(chave: chave)?.origem == .htdemucsCpp)
        #expect(caches.buscarStems(chave: chave, separador: .demucsCoreML) == nil, "o CoreML devolveu os stems do htdemucs-cpp")
        #expect(caches.buscarStems(chave: chave, separador: .demucsCoreMLPro) == nil, "o CoreML Pro devolveu os stems do htdemucs-cpp")
        try criarStems(caches.pastaStemsImportados(chave: chave))
        #expect(caches.buscarStems(chave: chave, separador: .demucsCoreML) == nil, "o CoreML devolveu os stems do htdemucs")
        #expect(caches.buscarStems(chave: chave, separador: .demucsCoreMLPro) == nil, "o CoreML Pro devolveu os stems do htdemucs")

        try criarStems(caches.pastaStemsCoreML(chave: chave))
        let coreML = try #require(caches.buscarStems(chave: chave, separador: .demucsCoreML))
        #expect(coreML.origem == .htdemucsCoreML && coreML.pasta == caches.pastaStemsCoreML(chave: chave))
        #expect(caches.buscarStems(chave: chave, separador: .demucsCoreMLPro) == nil, "o CoreML Pro devolveu os stems do CoreML 1-estágio")
        #expect(caches.buscarStems(chave: chave)?.origem == .htdemucsCpp)
        try criarStems(caches.pastaStemsRoformer(chave: chave))
        let pro = try #require(caches.buscarStems(chave: chave, separador: .demucsCoreMLPro))
        #expect(pro.origem == .htdemucsRoformer && pro.pasta == caches.pastaStemsRoformer(chave: chave))
        try FileManager.default.removeItem(at: caches.pastaStemsNativos(chave: chave))
        try FileManager.default.removeItem(at: caches.pastaStemsImportados(chave: chave))
        #expect(caches.buscarStems(chave: chave) == nil, "o nativo devolveu os stems do CoreML/RoFormer")

        let projeto = raiz.appendingPathComponent("Projeto", isDirectory: true)
        try FileManager.default.createDirectory(at: projeto.appendingPathComponent("stems"), withIntermediateDirectories: true)
        try Data([0]).write(to: projeto.appendingPathComponent("stems/vocals.wav"))
        #expect(caches.buscarStems(chave: chave, pastaDoProjeto: projeto, separador: .demucsCoreML)?.origem == .projeto)
    }

    @Test("a escolha salva no projeto: htdemucs-cpp, stems-prontos e htdemucs-coreml vão e voltam; um nome desconhecido volta ao nativo")
    func escolhaSalva() {
        for tipo in TipoDeSeparador.allCases {
            #expect(TipoDeSeparador(salvo: tipo.salvo) == tipo)
            var opcoes = OpcoesDoJob()
            opcoes.separador = tipo
            #expect(OpcoesDoJob(opcoes.paraProjeto).separador == tipo)
        }
        #expect(TipoDeSeparador.demucsCoreML.salvo == "htdemucs-coreml")
        #expect(TipoDeSeparador.demucsCoreMLPro.salvo == "htdemucs-roformer")
        #expect(TipoDeSeparador(salvo: "uvr") == .demucsNativo)
    }
}

private final class Registro: @unchecked Sendable {
    private let trava = NSLock()
    private var itens: [String] = []
    func anotar(_ e: EventoDoJob) {
        switch e {
        case .etapa(let texto, _), .log(let texto): trava.withLock { itens.append(texto) }
        case .progresso: break
        }
    }
    var logs: [String] { trava.withLock { itens } }
}

private func executar(_ pipeline: Pipeline, _ acao: AcaoDoJob, _ projeto: UUID, _ opcoes: OpcoesDoJob, registro: Registro = Registro()) async throws
    -> ResultadoDoJob {
    let (fluxo, continuacao) = AsyncStream<EventoDoJob>.makeStream()
    let leitor = Task { for await e in fluxo { registro.anotar(e) } }
    defer { continuacao.finish() }
    let resultado = try await pipeline.executar(acao, projeto: projeto, opcoes: opcoes, eventos: continuacao)
    continuacao.finish()
    await leitor.value
    return resultado
}

@Suite("O separador em CoreML no pipeline (tarefa 47.8)")
struct SeparadorCoreMLNoPipelineTests {
    @Test("com o CoreML escolhido: sem o modelo, o erro diz para usar o nativo, sem perguntar pelos pesos do htdemucs; com ele, separa, grava em htdemucs-coreml e o próximo job usa o cache")
    func separar() async throws {
        let raiz = FileManager.default.temporaryDirectory.appendingPathComponent("pipeline-coreml-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: raiz, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: raiz) }
        let repositorio = RepositorioDeProjetosEmDisco(raiz: raiz.appendingPathComponent("Projetos", isDirectory: true))
        let caches = GerenciadorDeCaches(raiz: raiz.appendingPathComponent("Caches", isDirectory: true))
        let pesos = GerenciadorDePesos(pasta: raiz.appendingPathComponent("Modelos", isDirectory: true), sessao: RedeDesligada.sessao())
        let motor = MotorNativo(threads: 2, cacheDeCompassosMB: 64)
        func pipeline(_ modelo: URL?) -> Pipeline {
            Pipeline(motor: motor, repositorio: repositorio, caches: caches, cofre: CofreDeChavesEmMemoria(), pesos: pesos, separadorCoreML: { modelo })
        }
        // 6 s do refrão da música de teste, para a análise ter o que achar
        let (mixCompleto, _) = try await motor.gerarMusicaDeTeste()
        let trecho = raiz.appendingPathComponent("trecho.wav")
        try await motor.gravarWAV(try mixCompleto.recorte(inicio: 50, fim: 56), em: trecho, bits: 32)
        let projeto = try await repositorio.criar(nome: "trecho")
        _ = try await repositorio.importarMusica(trecho, em: projeto.id)
        let chave = try #require(try await repositorio.carregar(projeto.id).musica?.chave)
        var opcoes = OpcoesDoJob()
        opcoes.separador = .demucsCoreML

        let semModelo = await #expect(throws: ErroDoPipeline.separacaoCoreMLIndisponivel) {
            try await executar(pipeline(nil), .separar, projeto.id, opcoes)
        }
        #expect(semModelo?.errorDescription == "O HTDemucs em CoreML não está instalado. Baixe-o em Ajustes ▸ Modelos ou use a separação nativa (htdemucs-cpp).")

        let registro = Registro()
        let comModelo = pipeline(Referencias.versionada("separacao-coreml/separacao-fp16.mlmodelc"))
        let r = try await executar(comModelo, .separar, projeto.id, opcoes, registro: registro)
        #expect(r.stems.map { Set($0) } == Set(["vocals", "drums", "bass", "other"]))
        #expect(registro.logs.contains("Separando stems com o HTDemucs em CoreML..."), "\(registro.logs)")
        #expect(Stems.doDemucs.allSatisfy(Stems(pasta: caches.pastaStemsCoreML(chave: chave)).tem))
        #expect(!FileManager.default.fileExists(atPath: caches.pastaStemsNativos(chave: chave).path))

        let doCache = Registro()
        _ = try await executar(comModelo, .separar, projeto.id, opcoes, registro: doCache)
        #expect(doCache.logs.contains("Usando os stems do cache (htdemucs-coreml)..."), "\(doCache.logs)")
        #expect(!doCache.logs.contains("Separando stems com o HTDemucs em CoreML..."))

        // um stem com NaN no cache é separado de novo
        let baixo = Stems(pasta: caches.pastaStemsCoreML(chave: chave)).caminho("bass")
        let bom = try await motor.decodificar(baixo)
        let ruim = try AudioNativo.construir(canais: 2, amostras: bom.amostras, taxa: bom.taxa) { canal, b in
            let x = bom.copiarCanal(canal)
            for i in x.indices { b[i] = i >= x.count - 100 ? .nan : x[i] }
        }
        try await motor.gravarWAV(ruim, em: baixo, bits: 32)
        let refeito = Registro()
        _ = try await executar(comModelo, .separar, projeto.id, opcoes, registro: refeito)
        #expect(refeito.logs.contains("Separando stems com o HTDemucs em CoreML..."), "\(refeito.logs)")
        #expect(MotorDeBlocos.finitos(try await motor.decodificar(baixo).copiarCanal(0)))

        // Mesmo com os quatro nomes presentes, um WAV truncado não serve para o próximo job.
        let voz = baixo.deletingLastPathComponent().appending(path: "vocals.wav")
        try Data().write(to: voz)
        await #expect(throws: ErroDoPipeline.separacaoCoreMLIndisponivel) {
            try await executar(pipeline(nil), .separar, projeto.id, opcoes)
        }
        _ = try await executar(comModelo, .separar, projeto.id, opcoes)
        #expect(try await motor.decodificar(voz).amostras > 0)

        // o nativo não usa os stems do CoreML: sem os pesos do htdemucs, ele pede a confirmação do download
        await #expect(throws: ErroDoPipeline.downloadDosPesosNaoConfirmado) { try await executar(comModelo, .separar, projeto.id, OpcoesDoJob()) }

        // ao reabrir o projeto, a análise em cache sai dos stems do separador salvo nele
        _ = try await executar(comModelo, .analisar, projeto.id, opcoes)
        _ = try await repositorio.atualizar(projeto.id) { $0.opcoes.separador = TipoDeSeparador.demucsCoreML.salvo }
        let salvo = try await repositorio.carregar(projeto.id)
        #expect(comModelo.analiseEmCache(de: salvo)?.stems == Set(Stems.doDemucs))
        _ = try await repositorio.atualizar(projeto.id) { $0.opcoes.separador = TipoDeSeparador.demucsNativo.salvo }
        #expect(comModelo.analiseEmCache(de: try await repositorio.carregar(projeto.id)) == nil, "o nativo achou os stems do CoreML")
    }
}
