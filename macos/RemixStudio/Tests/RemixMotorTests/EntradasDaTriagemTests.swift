import Foundation
import Testing
@testable import RemixCore

// Achado Q3 da R5b: a Propriedade 35 (`MetricasV2TriagemTests`) e os detalhes contra a triagem (`DetalhesTests`) só rodam com as entradas da triagem, e o
// checkpoint 32 depende delas. Elas ficam em `.stems/referencias/qualidade/entradas-2026-11-30/`, com SHA-256 no manifesto, para a cópia de segurança da 27.4
// as listar e para as suítes não pularem calada por faltar uma pasta fora de `referencias/`.

@Suite("Entradas da triagem dentro de .stems/referencias (Q3)", .enabled(if: Referencias.locaisDisponiveis))
struct EntradasDaTriagemTests {
    @Test("o manifesto de qualidade/entradas-2026-11-30/ lista os stems, a análise e os 4 MP3, e cada arquivo bate com o SHA-256; um arquivo alterado reprova")
    func manifesto() throws {
        let listadas = try EntradasDaTriagem.listadas()
        #expect(listadas.filter { $0.hasPrefix("htdemucs/") }.count == 8, "stems do Demucs: \(listadas)")
        #expect(listadas.filter { $0.hasPrefix("mp3/") }.count == 4, "MP3: \(listadas)")
        #expect(listadas.filter { $0.hasPrefix("analises/") }.count == 1, "análises: \(listadas)")
        // B7 da revisão do fecho da R5: a cópia do script que gerou a pasta fica nela, porque a 28.1 apaga scripts/
        #expect(listadas.contains("copiar_entradas_da_triagem.py"), "a cópia do script que gerou a pasta: \(listadas)")
        for relativo in listadas { _ = try EntradasDaTriagem.conferido(relativo) }

        // numa pasta temporária: o manifesto com o hash trocado e um arquivo que não está nele
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory.appending(path: "entradas-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? fm.removeItem(at: tmp) }
        let analise = try #require(listadas.first { $0.hasPrefix("analises/") })
        try fm.createDirectory(at: tmp.appending(path: "analises"), withIntermediateDirectories: true)
        try fm.copyItem(at: EntradasDaTriagem.raiz.appending(path: analise), to: tmp.appending(path: analise))
        try Data("{}".utf8).write(to: tmp.appending(path: "analises/fora.json"))
        var manifesto = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: EntradasDaTriagem.raiz.appending(path: "manifesto.json"))) as? [String: Any])
        var arquivos = try #require(manifesto["arquivos"] as? [String: [String: Any]])
        arquivos = [analise: arquivos[analise] ?? [:]]
        manifesto["arquivos"] = arquivos
        try JSONSerialization.data(withJSONObject: manifesto).write(to: tmp.appending(path: "manifesto.json"))
        _ = try EntradasDaTriagem.conferido(analise, raiz: tmp)
        #expect(throws: EntradasDaTriagem.Alterada.self) { try EntradasDaTriagem.conferido("analises/fora.json", raiz: tmp) }
        arquivos[analise]?["sha256"] = String(repeating: "0", count: 64)
        manifesto["arquivos"] = arquivos
        try JSONSerialization.data(withJSONObject: manifesto).write(to: tmp.appending(path: "manifesto.json"))
        #expect(throws: EntradasDaTriagem.Alterada.self) { try EntradasDaTriagem.conferido(analise, raiz: tmp) }
    }

    @Test("os stems, o MP3, a análise e o plano que a Propriedade 35 e os detalhes leem ficam dentro de .stems/referencias/, e as suítes da triagem ficam ligadas")
    func dentroDeReferencias() throws {
        let dentro = Referencias.locais.standardizedFileURL.path + "/"
        func confere(_ url: URL?, _ o: String) {
            #expect(url?.standardizedFileURL.path.hasPrefix(dentro) == true, "\(o): \(url?.path ?? "nenhum") fica fora de \(dentro)")
        }
        for musica in MusicaReal.todas {
            confere(try musica.stems(), "stems de \(musica.chave)")
            confere(try musica.mp3DoMix(), "MP3 de \(musica.chave)")
            confere(musica.planoDoJob, "plano de \(musica.chave)")
        }
        for job in MetricasDaTriagem.jobs {
            confere(job.urlDaAnalise, "análise de \(job.chave)")
            confere(try job.pastaDosStems, "stems do job \(job.chave)")
            confere(job.pasta, "pasta do job \(job.chave)")
        }
        // o que liga as suítes: se uma entrada faltar, elas pulam; aqui isso reprova
        let triagem = MetricasDaTriagem.disponivel
        let musicas = MusicaReal.todas.allSatisfy { $0.disponivel }
        #expect(triagem, "MetricasDaTriagem.disponivel é falso: as suítes da triagem pulariam")
        #expect(musicas, "MusicaReal.disponivel é falso: as suítes da triagem pulariam")
    }
}
