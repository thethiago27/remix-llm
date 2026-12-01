import Foundation
import Testing
@testable import RemixCore

/// A linha de base de qualidade, local em `.stems/referencias/qualidade/` (tarefas 1.1 e 2.9): os `remix.wav` e `plano.json` originais (com
/// sirene) dos dois jobs de 27/11 em `jobs/`, e as saídas dos scripts da triagem de 28/11 em `triagem-2026-11-28/`. Só leitura.
enum MetricasDaTriagem {
    struct Job {
        let chave: String  // a mesma de `MusicaReal`
        let id: String
        let rotulo: String  // o sufixo dos arquivos da triagem: m2_<rotulo>.json, m7_<rotulo>.json...

        var pasta: URL { MetricasDaTriagem.pasta.appendingPathComponent("jobs/\(id)", isDirectory: true) }
        var remix: URL { pasta.appendingPathComponent("remix.wav") }
        func plano() throws -> Plano {
            try Plano(json: LeitorJSON.ler(String(contentsOf: pasta.appendingPathComponent("plano.json"), encoding: .utf8)))
        }
        /// A saída de um script da triagem para este job, como `JSONValor`.
        func saida(_ script: String) throws -> JSONValor {
            try LeitorJSON.ler(String(contentsOf: MetricasDaTriagem.triagem.appendingPathComponent("\(script)_\(rotulo).json"), encoding: .utf8))
        }

        /// A análise que a triagem usou: a do cache do Python em "Guess" e a refeita em `triagem-2026-11-28/analise_hot.json` em "Hot & Sexy".
        var urlDaAnalise: URL {
            chave == "guess"
                ? EntradasDaTriagem.raiz.appendingPathComponent("analises/Guess_featuring_billie_eilish_-_Charli_XCX_5395980f4329.json")
                : MetricasDaTriagem.triagem.appendingPathComponent("analise_hot.json")
        }
        func analise() throws -> Analise {
            if chave == "guess" { _ = try EntradasDaTriagem.conferido("analises/Guess_featuring_billie_eilish_-_Charli_XCX_5395980f4329.json") }
            return try Analise(json: LeitorJSON.ler(String(contentsOf: urlDaAnalise, encoding: .utf8)))
        }

        /// As seções do render curto do `m7_render_curto.py` (um build ou breque e o drop seguinte).
        var secoesDoRenderCurto: String { chave == "guess" ? "build_1,drop_1" : "breque_1,drop_2" }

        /// Os stems do Demucs do Python de `qualidade/entradas-2026-11-30/htdemucs/`, as mesmas entradas da triagem.
        var pastaDosStems: URL {
            get throws { try #require(MusicaReal.todas.first { $0.chave == chave }).stems() }
        }
    }

    static var repositorio: URL { Referencias.versionadas.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent() }

    static let pasta = Referencias.local("qualidade")
    static let triagem = pasta.appendingPathComponent("triagem-2026-11-28", isDirectory: true)
    static let jobs = [Job(chave: "guess", id: "5be1a1ff214444f2", rotulo: "guess"), Job(chave: "hot-sexy", id: "e1358f4eed6c4985", rotulo: "hot")]

    /// m1: as medições dos dois remix.wav, por id de job.
    static func m1() throws -> ObjetoJSON {
        try #require(LeitorJSON.ler(String(contentsOf: triagem.appendingPathComponent("m1_remixes.json"), encoding: .utf8)).objeto)
    }

    static var disponivel: Bool {
        let arquivos = jobs.flatMap { [$0.remix, $0.pasta.appendingPathComponent("plano.json")] } + [triagem.appendingPathComponent("m1_remixes.json")]
        return arquivos.allSatisfy { FileManager.default.fileExists(atPath: $0.path) }
    }
}

/// As entradas da Propriedade 35 e da triagem (Q3 da R5b): os stems do Demucs do Python de "Guess" e "Hot & Sexy", a análise do cache do Python de "Guess" e os 4 MP3
/// das músicas da linha de base, copiados para `qualidade/entradas-2026-11-30/` com o SHA-256 de cada arquivo no `manifesto.json`. Antes eles ficavam em
/// `.stems/htdemucs/`, `.stems/analises/` e `.stems/gui/sessoes/`, fora de `.stems/referencias/`, e os testes pulavam calados sem eles. Só leitura.
enum EntradasDaTriagem {
    static let raiz = Referencias.local("qualidade/entradas-2026-11-30")

    struct Alterada: Error, CustomStringConvertible {
        let arquivo: String, esperado: String, lido: String
        var description: String { "\(arquivo): SHA-256 \(lido), o manifesto das entradas diz \(esperado)" }
    }

    struct Ausente: Error, CustomStringConvertible {
        let o: String
        var description: String {
            "faltam \(o) em qualidade/entradas-2026-11-30/ (a pasta veio do copiar_entradas_da_triagem.py, que tem cópia nela e está no commit 043392b; o Python saiu na Fase 7)"
        }
    }

    private static let trava = NSLock()
    nonisolated(unsafe) private static var jaConferidos: Set<String> = []

    /// Os caminhos do manifesto, relativos a `raiz`.
    static func listadas(raiz: URL = raiz) throws -> [String] {
        try arquivos(raiz: raiz).keys.sorted()
    }

    private static func arquivos(raiz: URL) throws -> [String: [String: Any]] {
        let manifesto = try JSONSerialization.jsonObject(with: Data(contentsOf: raiz.appending(path: "manifesto.json"))) as? [String: Any]
        return manifesto?["arquivos"] as? [String: [String: Any]] ?? [:]
    }

    /// O arquivo conferido pelo SHA-256 do manifesto; a conferência da pasta de verdade roda uma vez por arquivo em cada execução.
    static func conferido(_ relativo: String, raiz: URL = raiz) throws -> URL {
        let url = raiz.appending(path: relativo)
        let memorizar = raiz == Self.raiz
        if memorizar { trava.lock(); defer { trava.unlock() }; if jaConferidos.contains(relativo) { return url } }
        let esperado = try arquivos(raiz: raiz)[relativo]?["sha256"] as? String ?? "(fora do manifesto)"
        let lido = GerenciadorDePesos.sha256(de: url) ?? "(arquivo ausente)"
        guard lido == esperado else { throw Alterada(arquivo: url.path, esperado: esperado, lido: lido) }
        if memorizar { trava.lock(); jaConferidos.insert(relativo); trava.unlock() }
        return url
    }
}
