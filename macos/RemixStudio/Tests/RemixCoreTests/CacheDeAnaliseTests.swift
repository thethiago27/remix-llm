import CryptoKit
import Foundation
import Testing
@testable import RemixCore

// Tarefa 19.8: assinatura e cache em disco da análise nativa (`~/Library/Caches/RemixStudio/analises/<stem>_<assinatura>.json`).

private func pasta() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appending(path: "remix-analise-\(UUID().uuidString)", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

private func arquivo(_ nome: String, em pasta: URL, bytes: Int, semente: UInt8 = 1) throws -> URL {
    let url = pasta.appending(path: nome)
    try Data((0..<bytes).map { UInt8(truncatingIfNeeded: $0 &* 31 &+ Int(semente)) }).write(to: url)
    return url
}

private func modificar(_ url: URL, posicao: Int) throws {
    var dados = try Data(contentsOf: url)
    dados[posicao] ^= 0xFF
    try dados.write(to: url)
}

private let analiseDeExemplo = Analise(
    bpm: 118.02257974030807, tonalidade: Tonalidade(tonica: 0, modo: .maior), iniciosCompasso: [1.0261309034645982, 3.05964008897881, 5.0931492744930225],
    secoes: [Secao(id: "S1", rotulo: "A", compassoInicio: 0, compassos: 2, energia: 0.5, vocal: 0)], duracao: 6.5,
    notasBaixo: [9, -1], acordes: [Acorde(tonica: 9, qualidade: .menor), Acorde(tonica: -1, qualidade: .indefinida)])

@Suite("Cache da análise nativa")
struct CacheDeAnaliseTests {
    @Test("a assinatura é o SHA-256 de nativo-v1, nome, tamanho e 64 KiB iniciais e finais, como o _assinatura_analise do Python")
    func formaDaAssinatura() throws {
        let dir = try pasta()
        defer { try? FileManager.default.removeItem(at: dir) }
        let mix = try arquivo("musica.mp3", em: dir, bytes: 200_000)
        let vocal = try arquivo("vocals.wav", em: dir, bytes: 1_000, semente: 7)

        var hasher = SHA256()
        hasher.update(data: Data("nativo-v1".utf8))
        let dadosMix = try Data(contentsOf: mix)
        hasher.update(data: Data("musica.mp3:200000:".utf8))
        hasher.update(data: dadosMix.prefix(65_536))
        hasher.update(data: dadosMix.suffix(65_536))
        hasher.update(data: Data("vocals.wav:1000:".utf8))
        hasher.update(data: try Data(contentsOf: vocal))  // menor que 64 KiB: sem os bytes finais
        hasher.update(data: Data("<none>".utf8))
        hasher.update(data: Data("<none>".utf8))
        let esperada = hasher.finalize().map { String(format: "%02x", $0) }.joined().prefix(12)
        #expect(try CacheDeAnalise.assinaturaDaAnalise(mix: mix, vocal: vocal) == String(esperada))
    }

    @Test("mudar um byte dos 64 KiB iniciais ou finais, o tamanho, o nome ou outro stem muda a assinatura; o miolo não")
    func sensibilidade() throws {
        let dir = try pasta()
        defer { try? FileManager.default.removeItem(at: dir) }
        let mix = try arquivo("a.mp3", em: dir, bytes: 300_000)
        let base = try CacheDeAnalise.assinaturaDaAnalise(mix: mix)

        try modificar(mix, posicao: 150_000)  // fora dos 64 KiB das pontas
        #expect(try CacheDeAnalise.assinaturaDaAnalise(mix: mix) == base)
        try modificar(mix, posicao: 150_000)

        try modificar(mix, posicao: 10)
        let inicio = try CacheDeAnalise.assinaturaDaAnalise(mix: mix)
        #expect(inicio != base)
        try modificar(mix, posicao: 10)
        try modificar(mix, posicao: 299_990)
        #expect(try CacheDeAnalise.assinaturaDaAnalise(mix: mix) != base)
        try modificar(mix, posicao: 299_990)
        #expect(try CacheDeAnalise.assinaturaDaAnalise(mix: mix) == base)

        let maior = try arquivo("a.mp3", em: try pasta(), bytes: 300_001)
        #expect(try CacheDeAnalise.assinaturaDaAnalise(mix: maior) != base)
        let outroNome = try arquivo("b.mp3", em: dir, bytes: 300_000)
        #expect(try CacheDeAnalise.assinaturaDaAnalise(mix: outroNome) != base)
        let vocal = try arquivo("vocals.wav", em: dir, bytes: 100)
        #expect(try CacheDeAnalise.assinaturaDaAnalise(mix: mix, vocal: vocal) != base)
    }

    @Test("grava num temporário e renomeia; lê de volta a mesma análise; não sobra temporário")
    func gravarELer() throws {
        let dir = try pasta()
        defer { try? FileManager.default.removeItem(at: dir) }
        let mix = try arquivo("Minha Musica.mp3", em: dir, bytes: 70_000)
        let cache = CacheDeAnalise(pasta: dir.appending(path: "analises", directoryHint: .isDirectory))
        #expect(try cache.ler(mix: mix) == nil)
        let destino = try cache.gravar(analiseDeExemplo, mix: mix)
        #expect(destino.lastPathComponent.hasPrefix("Minha Musica_") && destino.pathExtension == "json")
        #expect(try cache.ler(mix: mix) == analiseDeExemplo)
        let arquivos = try FileManager.default.contentsOfDirectory(atPath: cache.pasta.path)
        #expect(arquivos == [destino.lastPathComponent], "sobrou algo na pasta: \(arquivos)")
        // o texto é o json.dumps do Python (separadores ", " e ": ")
        #expect(try String(contentsOf: destino, encoding: .utf8).hasPrefix(#"{"bpm": 118.02257974030807, "tonalidade": {"tonica": 0, "modo": "maior"}"#))
    }

    @Test("um cache corrompido ou de outro formato vira ausência (a análise se refaz)")
    func corrompido() throws {
        let dir = try pasta()
        defer { try? FileManager.default.removeItem(at: dir) }
        let mix = try arquivo("m.mp3", em: dir, bytes: 1_000)
        let cache = CacheDeAnalise(pasta: dir)
        let destino = try cache.gravar(analiseDeExemplo, mix: mix)
        try Data("{ não é json".utf8).write(to: destino)
        #expect(try cache.ler(mix: mix) == nil)
        try Data(#"{"bpm": "x"}"#.utf8).write(to: destino)
        #expect(try cache.ler(mix: mix) == nil)
    }

    @Test("uma análise do Python na mesma pasta nunca é reaproveitada: a assinatura do Python tem outro prefixo")
    func pythonNaoEReaproveitado() throws {
        let dir = try pasta()
        defer { try? FileManager.default.removeItem(at: dir) }
        let mix = try arquivo("m.mp3", em: dir, bytes: 1_000)
        // a assinatura que o Python calcularia (prefixo "v2") para os mesmos arquivos
        var hasher = SHA256()
        hasher.update(data: Data("v2".utf8))
        hasher.update(data: Data("m.mp3:1000:".utf8))
        hasher.update(data: try Data(contentsOf: mix))
        for _ in 0..<3 { hasher.update(data: Data("<none>".utf8)) }
        let assinaturaDoPython = String(hasher.finalize().map { String(format: "%02x", $0) }.joined().prefix(12))
        let cache = CacheDeAnalise(pasta: dir.appending(path: "analises", directoryHint: .isDirectory))
        try FileManager.default.createDirectory(at: cache.pasta, withIntermediateDirectories: true)
        try Data(EscritorJSON.escrever(analiseDeExemplo.paraDict(), indentacao: nil).utf8).write(to: cache.pasta.appending(path: "m_\(assinaturaDoPython).json"))
        #expect(try CacheDeAnalise.assinaturaDaAnalise(mix: mix) != assinaturaDoPython)
        #expect(try cache.ler(mix: mix) == nil)
    }
}
