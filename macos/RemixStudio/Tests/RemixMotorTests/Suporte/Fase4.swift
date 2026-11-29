import Dispatch
import Foundation
import RemixMotor
import Testing

/// Fixtures de `Tests/Referencias/librosa_fase4/` (tarefa 18, `scripts/captura/librosa_fase4.py`).
enum Fase4 {
    static func npy(_ nome: String) throws -> ArrayNPY { try ArrayNPY(url: Referencias.versionada("librosa_fase4/\(nome).npy")) }
    static func meta() throws -> [String: Any] {
        try lerJSONExato(Referencias.versionada("librosa_fase4/meta.json")) as! [String: Any]
    }

    /// Um RMAudio mono selado; quem chama destrói.
    static func audioMono(_ amostras: [Float], taxa: Double = 22050) -> OpaquePointer {
        let audio = rm_audio_criar(1, Int64(amostras.count), taxa)!
        if !amostras.isEmpty {
            let dst = rm_audio_canal_mutavel(audio, 0)!
            amostras.withUnsafeBufferPointer { dst.update(from: $0.baseAddress!, count: amostras.count) }
        }
        rm_audio_selar(audio)
        return audio
    }

    static func sinal() throws -> [Float] { try npy("sinal").comoFloat() }

    /// Maior |diferença| dividida pelo maior |valor| da referência no quadro (erro relativo por quadro, forma [linhas, colunas]).
    static func erroRelativoPorQuadro(_ obtido: [Double], _ ref: [Double], linhas: Int) -> Double {
        let colunas = ref.count / linhas
        var pior = 0.0
        for t in 0..<colunas {
            var d = 0.0, m = 1e-30
            for f in 0..<linhas {
                d = max(d, abs(obtido[f * colunas + t] - ref[f * colunas + t]))
                m = max(m, abs(ref[f * colunas + t]))
            }
            pior = max(pior, d / m)
        }
        return pior
    }
}

/// O resultado de `diagnosticar` atravessando a fila. @unchecked: o dicionário só é lido depois que a fila terminou.
private struct CaixaDeDiagnostico: @unchecked Sendable { let valor: [String: Any] }
private struct PonteiroDeAudio: @unchecked Sendable { let ponteiro: OpaquePointer? }

/// `diagnosticar` numa fila do GCD, fora do pool cooperativo do Swift. As primitivas pesadas (CQT, HPSS, onset de músicas inteiras) levam
/// segundos; chamadas direto num teste síncrono, elas ocupam as threads do pool e atrasam os testes que medem tempo (cancelamento).
func diagnosticarForaDoPool(_ primitiva: String, _ parametros: String = "{}", entrada: OpaquePointer? = nil) async throws -> [String: Any] {
    let audio = PonteiroDeAudio(ponteiro: entrada)
    let caixa: CaixaDeDiagnostico = try await withCheckedThrowingContinuation { continuacao in
        DispatchQueue.global(qos: .utility).async {
            continuacao.resume(with: Result { CaixaDeDiagnostico(valor: try diagnosticar(primitiva, parametros, entrada: audio.ponteiro)) })
        }
    }
    return caixa.valor
}
