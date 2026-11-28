import Foundation
import PropertyBased
import Testing
@testable import RemixCore

// Tarefas 11.8 e 11.9: chaveDaMusica (Função 8, Property 20), busca de stems e gerenciamento de caches.

private func pastaTemporariaCache() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appending(path: "remix-cache-\(UUID().uuidString)", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

/// Reproduz `numpy.random.default_rng(semente).integers(0, 256, tamanho, dtype=np.uint8).tobytes()` usando `Pcg64`.
private func bytesDoNumPy(semente: UInt64, tamanho: Int) -> Data {
    var gerador = Pcg64(semente: semente)
    var saida = Data(capacity: tamanho)
    var restante = tamanho
    while restante > 0 {
        var palavra = gerador.proximoUInt64().littleEndian
        let usar = min(8, restante)
        withUnsafeBytes(of: &palavra) { buf in
            saida.append(contentsOf: buf.prefix(usar))
        }
        restante -= usar
    }
    return saida
}

private func criarStems(_ nomes: [String], em pasta: URL) throws {
    try FileManager.default.createDirectory(at: pasta, withIntermediateDirectories: true)
    for nome in nomes {
        try Data("RIFF".utf8).write(to: pasta.appending(path: "\(nome).wav"))
    }
}

@Suite("Chave de cache e gerenciador de caches (11.8 / 11.9)")
struct ChaveDeCacheTests {
    @Test("paridade exata com helpers.json (0, 1, 1000, 65535, 65536, 65537, 131071, 131072, 131073 e 300000 bytes)")
    func paridadeComHelpersJSON() throws {
        let pasta = try pastaTemporariaCache()
        defer { try? FileManager.default.removeItem(at: pasta) }

        let helpers = try #require(LeitorJSON.ler(Referencias.texto("planejamento/helpers.json")).objeto)
        let secao = try #require(helpers["chave_cache_e_assinatura"]?.objeto)
        let arquivos = try #require(secao["arquivos"]?.lista)
        #expect(arquivos.count == 10)

        for entrada in arquivos {
            let obj = try #require(entrada.objeto)
            let tamanho = try #require(obj["tamanho"]?.inteiro)
            let semente = try #require(obj["semente_do_conteudo"]?.inteiro)
            let nome = try #require(obj["nome"]?.texto)
            let esperado = try #require(obj["chave_cache"]?.texto)

            let arquivo = pasta.appending(path: nome)
            try bytesDoNumPy(semente: UInt64(semente), tamanho: Int(tamanho)).write(to: arquivo)

            let obtido = try chaveDaMusica(arquivo)
            #expect(obtido == esperado, "tamanho \(tamanho): obtido \(obtido), esperado \(esperado)")
        }
    }

    @Test("casos de borda do Path.stem do Python e erros de arquivo inválido")
    func casosDeBordaDoStemEErros() throws {
        let pasta = try pastaTemporariaCache()
        defer { try? FileManager.default.removeItem(at: pasta) }

        let paresStem: [(String, String)] = [
            ("musica.mp3", "musica"),
            ("musica.tar.gz", "musica.tar"),
            ("sem_extensao", "sem_extensao"),
            (".oculto", ".oculto"),
            (".oculto.mp3", ".oculto"),
            ("ponto_final.", "ponto_final."),
            ("a..b.mp3", "a..b"),
            ("...", "..."),
            ("..a", "."),
            ("..a.mp3", "..a"),
            ("musica_0 com espaço.mp3", "musica_0 com espaço"),
            ("a...mp3", "a.."),
        ]
        for (nome, esperado) in paresStem {
            #expect(stemEstiloPython(nome) == esperado, "stem de '\(nome)'")
        }

        // Arquivo inexistente e pasta devem falhar.
        #expect(throws: (any Error).self) { try chaveDaMusica(pasta.appending(path: "nao-existe.mp3")) }
        #expect(throws: (any Error).self) { try chaveDaMusica(pasta) }
    }

    @Test("prioridade de busca de stems: projeto > htdemucs-cpp > htdemucs, e forcarSeparacaoNativa ignora todos")
    func prioridadeDeBuscaDeStems() throws {
        let pasta = try pastaTemporariaCache()
        defer { try? FileManager.default.removeItem(at: pasta) }

        let cacheRoot = pasta.appending(path: "cache", directoryHint: .isDirectory)
        let projetoRoot = pasta.appending(path: "projeto", directoryHint: .isDirectory)
        let caches = GerenciadorDeCaches(raiz: cacheRoot)
        let chave = "Guess_5cda6c05"

        // Sem nada -> nil.
        #expect(caches.buscarStems(chave: chave, pastaDoProjeto: projetoRoot) == nil)

        // Só htdemucs importado incompleto (faltando other) -> nil.
        try criarStems(["vocals", "drums", "bass"], em: caches.pastaStemsImportados(chave: chave))
        #expect(caches.buscarStems(chave: chave, pastaDoProjeto: projetoRoot) == nil)

        // Completa htdemucs importado -> encontra .htdemucs.
        try criarStems(["other"], em: caches.pastaStemsImportados(chave: chave))
        let deImportado = try #require(caches.buscarStems(chave: chave, pastaDoProjeto: projetoRoot))
        #expect(deImportado.origem == .htdemucs)
        #expect(deImportado.pasta == caches.pastaStemsImportados(chave: chave))
        #expect(deImportado.disponiveis == Set(["vocals", "drums", "bass", "other"]))

        // htdemucs-cpp incompleto -> continua usando .htdemucs.
        try criarStems(["vocals", "drums"], em: caches.pastaStemsNativos(chave: chave))
        #expect(caches.buscarStems(chave: chave, pastaDoProjeto: projetoRoot)?.origem == .htdemucs)

        // Completa htdemucs-cpp -> prefere .htdemucsCpp sobre .htdemucs.
        try criarStems(["bass", "other"], em: caches.pastaStemsNativos(chave: chave))
        let deNativo = try #require(caches.buscarStems(chave: chave, pastaDoProjeto: projetoRoot))
        #expect(deNativo.origem == .htdemucsCpp)
        #expect(deNativo.pasta == caches.pastaStemsNativos(chave: chave))

        // Pasta stems/ do projeto sem vocals.wav -> continua no cache nativo.
        try criarStems(["instrumental"], em: projetoRoot.appending(path: "stems", directoryHint: .isDirectory))
        #expect(caches.buscarStems(chave: chave, pastaDoProjeto: projetoRoot)?.origem == .htdemucsCpp)

        // Projeto com vocals.wav (mesmo só vocals + instrumental, caso UVR) -> vence tudo.
        try criarStems(["vocals"], em: projetoRoot.appending(path: "stems", directoryHint: .isDirectory))
        let deProjeto = try #require(caches.buscarStems(chave: chave, pastaDoProjeto: projetoRoot))
        #expect(deProjeto.origem == .projeto)
        #expect(deProjeto.disponiveis == Set(["vocals", "instrumental"]))

        // "Separar de novo" força separação nativa (retorna nil mesmo com tudo pronto).
        #expect(caches.buscarStems(chave: chave, pastaDoProjeto: projetoRoot, forcarSeparacaoNativa: true) == nil)

        // Chaves maliciosas com travessia não escapam do cache.
        #expect(caches.buscarStems(chave: "../htdemucs/\(chave)") == nil)
        #expect(caches.buscarStems(chave: "..") == nil)
        #expect(caches.buscarStems(chave: "") == nil)
    }

    @Test("tamanhoTotal, tamanhoPorCategoria e limpeza seletiva/total dos caches")
    func tamanhoELimpezaDeCaches() throws {
        let pasta = try pastaTemporariaCache()
        defer { try? FileManager.default.removeItem(at: pasta) }

        let caches = GerenciadorDeCaches(raiz: pasta)
        #expect(caches.tamanhoTotal() == 0)
        #expect(caches.tamanhoPorCategoria() == [.stems: 0, .analises: 0, .detalhes: 0])

        // Confere raiz padrão sem tocar em ~/Library.
        #expect(GerenciadorDeCaches.raizPadrao.standardizedFileURL.path(percentEncoded: false)
            .hasSuffix("/Library/Caches/RemixStudio/"))

        let arqStemCpp = caches.pastaStemsNativos(chave: "m_12345678").appending(path: "vocals.wav")
        let arqStemPy = caches.pastaStemsImportados(chave: "m_12345678").appending(path: "drums.wav")
        let arqAnalise = caches.pastaDeAnalises.appending(path: "m_abc.json")
        let arqDetalhes = caches.pastaDeDetalhes.appending(path: "m_abc.json")

        for url in [arqStemCpp, arqStemPy, arqAnalise, arqDetalhes] {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        }
        try Data(repeating: 1, count: 1200).write(to: arqStemCpp)
        try Data(repeating: 2, count: 800).write(to: arqStemPy)
        try Data(repeating: 3, count: 350).write(to: arqAnalise)
        try Data(repeating: 4, count: 150).write(to: arqDetalhes)

        let porCat = caches.tamanhoPorCategoria()
        #expect(porCat[.stems] == 2000)
        #expect(porCat[.analises] == 350)
        #expect(porCat[.detalhes] == 150)
        #expect(caches.tamanhoTotal() == 2500)

        // limparStems apaga só stems.
        try caches.limparStems()
        #expect(caches.tamanhoPorCategoria()[.stems] == 0)
        #expect(caches.tamanhoPorCategoria()[.analises] == 350)
        #expect(caches.tamanhoPorCategoria()[.detalhes] == 150)
        #expect(caches.tamanhoTotal() == 500)

        // Recria stems e testa limparAnalises (apaga analises e detalhes, mantém stems).
        try FileManager.default.createDirectory(at: arqStemCpp.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 9, count: 600).write(to: arqStemCpp)
        try caches.limparAnalises()
        #expect(caches.tamanhoPorCategoria() == [.stems: 600, .analises: 0, .detalhes: 0])
        #expect(caches.tamanhoTotal() == 600)

        // limparTudo zera tudo.
        try FileManager.default.createDirectory(at: caches.pastaDeAnalises, withIntermediateDirectories: true)
        try Data(repeating: 5, count: 100).write(to: arqAnalise)
        try caches.limparTudo()
        #expect(caches.tamanhoTotal() == 0)
        #expect(caches.tamanhoPorCategoria() == [.stems: 0, .analises: 0, .detalhes: 0])
    }
}

@Suite("Chave de cache contra músicas reais locais", .enabled(if: Referencias.locaisDisponiveis, "sem .stems/referencias nesta máquina"))
struct ChaveDeCacheRealTests {
    @Test("chaveDaMusica bate exatamente com .stems/referencias/*/planejamento/chave_cache.json")
    func musicasReaisLocais() throws {
        let sessoes = Referencias.repositorio.appendingPathComponent(".stems/gui/sessoes", isDirectory: true)
        let pastaSessoes = try FileManager.default.contentsOfDirectory(atPath: sessoes.path(percentEncoded: false)).sorted()
        var comparados = 0

        for musica in try FileManager.default.contentsOfDirectory(atPath: Referencias.locais.path(percentEncoded: false)).sorted() {
            let arquivoRef = Referencias.locais.appendingPathComponent("\(musica)/planejamento/chave_cache.json")
            guard FileManager.default.fileExists(atPath: arquivoRef.path(percentEncoded: false)) else { continue }
            let ref = try #require(LeitorJSON.ler(String(contentsOf: arquivoRef, encoding: .utf8)).objeto)
            let nomeMp3 = try #require(ref["mp3"]?.texto)
            let chaveEsperada = try #require(ref["chave_cache"]?.texto)

            guard let mp3 = pastaSessoes
                .map({ sessoes.appendingPathComponent($0).appendingPathComponent(nomeMp3) })
                .first(where: { FileManager.default.fileExists(atPath: $0.path(percentEncoded: false)) })
            else { continue }

            let obtida = try chaveDaMusica(mp3)
            #expect(obtida == chaveEsperada, "\(musica): obtida \(obtida), esperada \(chaveEsperada)")
            comparados += 1
        }
        #expect(comparados >= 2)
    }
}

@Suite("Property 20: Chave de cache")
struct Property20ChaveDeCacheTests {
    @Test("mesmo conteúdo e nome geram a mesma chave; alterar qualquer byte nos 64 KiB iniciais/finais ou o tamanho muda a chave; alterar estritamente o miolo mantém a chave")
    func invariantesDaChaveDeCache() async throws {
        let raiz = try pastaTemporariaCache()
        defer { try? FileManager.default.removeItem(at: raiz) }

        let dirA = raiz.appending(path: "a", directoryHint: .isDirectory)
        let dirB = raiz.appending(path: "b", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dirA, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: dirB, withIntermediateDirectories: true)

        let tamanhosDeBorda = [1, 2, 100, 65_535, 65_536, 65_537, 131_071, 131_072, 131_073, 140_000, 200_000]

        await propertyCheck(
            count: 60,
            input: Gen.int(in: 0..<tamanhosDeBorda.count),
            Gen.uint64(in: 0...1_000_000),
            Gen.int(in: 0...65_535),
            Gen.int(in: 0...65_535),
            Gen.int(in: 1...255)
        ) { indiceTamanho, semente, posInicioRaw, posFimRaw, delta in
            let tamanho = tamanhosDeBorda[indiceTamanho]
            let nome = "faixa_\(semente % 97).mp3"
            let dados = bytesDoNumPy(semente: semente, tamanho: tamanho)

            let arqA = dirA.appending(path: nome)
            let arqB = dirB.appending(path: nome)
            do {
                try dados.write(to: arqA)
                try dados.write(to: arqB)
                let chaveA = try chaveDaMusica(arqA)
                let chaveB = try chaveDaMusica(arqB)
                #expect(chaveA == chaveB, "mesmo conteúdo e nome devem produzir a mesma chave")

                // 1. Alterar um byte dentro dos 64 KiB iniciais muda a chave.
                let limiteInicio = min(tamanho, 65_536)
                let posInicio = posInicioRaw % limiteInicio
                var alteradoInicio = dados
                alteradoInicio[posInicio] = alteradoInicio[posInicio] ^ UInt8(delta)
                try alteradoInicio.write(to: arqB)
                let chaveInicio = try chaveDaMusica(arqB)
                #expect(chaveInicio != chaveA, "alterar byte \(posInicio) dos 64 KiB iniciais (tamanho \(tamanho))")

                // 2. Alterar um byte dentro dos 64 KiB finais muda a chave.
                let inicioFim = max(0, tamanho - 65_536)
                let janelaFim = tamanho - inicioFim
                let posFim = inicioFim + (posFimRaw % janelaFim)
                var alteradoFim = dados
                alteradoFim[posFim] = alteradoFim[posFim] ^ UInt8(delta)
                try alteradoFim.write(to: arqB)
                let chaveFim = try chaveDaMusica(arqB)
                #expect(chaveFim != chaveA, "alterar byte \(posFim) dos 64 KiB finais (tamanho \(tamanho))")

                // 3. Alterar o tamanho muda a chave.
                var aumentado = dados
                aumentado.append(0)
                try aumentado.write(to: arqB)
                let chaveMaior = try chaveDaMusica(arqB)
                #expect(chaveMaior != chaveA, "alterar tamanho de \(tamanho) para \(tamanho + 1)")

                // 4. Alterar um byte estritamente no miolo (>64 KiB do início e do fim) mantém a chave.
                if tamanho > 131_072 {
                    let larguraMiolo = tamanho - 131_072
                    let posMiolo = 65_536 + (posInicioRaw % larguraMiolo)
                    var alteradoMiolo = dados
                    alteradoMiolo[posMiolo] = alteradoMiolo[posMiolo] ^ UInt8(delta)
                    try alteradoMiolo.write(to: arqB)
                    let chaveMiolo = try chaveDaMusica(arqB)
                    #expect(chaveMiolo == chaveA, "alterar miolo em \(posMiolo) (tamanho \(tamanho)) não deve mudar a chave")
                }

                // Limpa para não acumular arquivos na pasta temporária.
                try? FileManager.default.removeItem(at: arqA)
                try? FileManager.default.removeItem(at: arqB)
            } catch {
                Issue.record("erro inesperado em Property 20: \(error)")
            }
        }
    }
}
