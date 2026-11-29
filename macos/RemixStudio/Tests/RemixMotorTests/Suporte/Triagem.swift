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
                ? MetricasDaTriagem.repositorio.appendingPathComponent(".stems/analises/Guess_featuring_billie_eilish_-_Charli_XCX_5395980f4329.json")
                : MetricasDaTriagem.triagem.appendingPathComponent("analise_hot.json")
        }
        func analise() throws -> Analise { try Analise(json: LeitorJSON.ler(String(contentsOf: urlDaAnalise, encoding: .utf8))) }

        /// As seções do render curto do `m7_render_curto.py` (um build ou breque e o drop seguinte).
        var secoesDoRenderCurto: String { chave == "guess" ? "build_1,drop_1" : "breque_1,drop_2" }

        /// Os stems do Demucs do Python em `.stems/htdemucs/`, as mesmas entradas da triagem.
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
