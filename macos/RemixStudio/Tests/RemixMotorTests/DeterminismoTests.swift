import Foundation
import Testing
@testable import RemixCore

// Tarefa 15.6, Property 13: determinismo do render. O mesmo plano com os mesmos stems dá o mesmo master e os mesmos buses, bit a bit, em dois renders
// seguidos (o segundo com o cache de compassos quente) e com 1 thread ou com N.

private let todosOsBuses = ["baixo", "bateria", "chops", "fx", "harmonia", "sintes", "vocal"]

private func bits(_ r: ResultadoDoRender) -> [String: [[Float]]] {
    var tudo: [String: [[Float]]] = ["master": (0..<2).map { r.master.copiarCanal($0) }]
    for (nome, bus) in r.buses { tudo[nome] = (0..<bus.canais).map { bus.copiarCanal($0) } }
    return tudo
}

private func conferirIguais(_ a: [String: [[Float]]], _ b: [String: [[Float]]], _ rotulo: String) {
    #expect(Set(a.keys) == Set(b.keys), "\(rotulo): buses diferentes")
    for (nome, canaisA) in a {
        guard let canaisB = b[nome] else { continue }
        // `==` de [Float] diz que -0.0 e 0.0 são iguais e que NaN nunca é igual: compara os padrões de bits
        let iguais = canaisA.count == canaisB.count && zip(canaisA, canaisB).allSatisfy { x, y in
            x.count == y.count && zip(x, y).allSatisfy { $0.bitPattern == $1.bitPattern }
        }
        #expect(iguais, "\(rotulo): o bus \(nome) mudou")
    }
}

@Suite("Determinismo do render (Property 13)")
struct DeterminismoTests {
    @Test("dois renders seguidos (o segundo com o cache quente) e com 1 ou 4 threads dão os mesmos bits")
    func mesmosBits() async throws {
        let umaThread = try await MusicaSinteticaDeRender.criar(threads: 1, cacheMB: 1024)
        let plano = try Plano(json: ResumoDoRenderDePython("completo_house").plano)
        let opcoes = OpcoesDeRender(buses: todosOsBuses)
        let primeiro = bits(try await umaThread.motor.renderizar(analise: umaThread.analise, plano: plano, stems: umaThread.stems, opcoes: opcoes))
        let quente = bits(try await umaThread.motor.renderizar(analise: umaThread.analise, plano: plano, stems: umaThread.stems, opcoes: opcoes))
        conferirIguais(primeiro, quente, "cache quente")

        let quatro = try await MusicaSinteticaDeRender.criar(threads: 4, cacheMB: 1024)
        let paralelo = bits(try await quatro.motor.renderizar(analise: quatro.analise, plano: plano, stems: quatro.stems, opcoes: opcoes))
        conferirIguais(primeiro, paralelo, "1 thread contra 4")

        // sem cache nenhum (orçamento de 0 MB): o resultado não depende de o compasso vir do cache
        let semCache = try await MusicaSinteticaDeRender.criar(threads: 3, cacheMB: 0)
        let frio = bits(try await semCache.motor.renderizar(analise: semCache.analise, plano: plano, stems: semCache.stems, opcoes: opcoes))
        conferirIguais(primeiro, frio, "sem cache")
    }

    @Test("planos sorteados também dão os mesmos bits com 1 e com 4 threads")
    func planosSorteados() async throws {
        let a = try await MusicaSinteticaDeRender.criar(threads: 1)
        let b = try await MusicaSinteticaDeRender.criar(threads: 4)
        var sorteio = Sorteio(estado: 13)
        for k in 0..<3 {
            let plano = a.planoSorteado(&sorteio)
            let opcoes = OpcoesDeRender(buses: todosOsBuses)
            let x = bits(try await a.motor.renderizar(analise: a.analise, plano: plano, stems: a.stems, opcoes: opcoes))
            let y = bits(try await b.motor.renderizar(analise: b.analise, plano: plano, stems: b.stems, opcoes: opcoes))
            conferirIguais(x, y, "plano sorteado \(k)")
        }
    }
}
