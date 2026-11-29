import Foundation
import Testing
@testable import RemixCore

/// As três variantes da análise da música sintética capturadas na Fase 1 (`Tests/Referencias/analise/<variante>/`).
enum VarianteDeAnalise: String, CaseIterable {
    case completa = "sintetica-completa"      // mix, vocal, bass e other
    case instrumental = "sintetica-instrumental"  // base == harmonia == instrumental.wav (o caso do UVR)
    case soMix = "sintetica-so-mix"           // só o mix

    var pasta: URL { Referencias.versionada("analise/\(rawValue)") }
    func npy(_ nome: String) throws -> ArrayNPY { try ArrayNPY(url: pasta.appendingPathComponent("etapas/\(nome).npy")) }
    func etapas() throws -> [String: Any] { try lerJSONExato(pasta.appendingPathComponent("etapas.json")) as! [String: Any] }
    func analiseDePython() throws -> [String: Any] { try lerJSONExato(pasta.appendingPathComponent("analise.json")) as! [String: Any] }
    func textoDaAnaliseDePython() throws -> String { try String(contentsOf: pasta.appendingPathComponent("analise.json"), encoding: .utf8) }

    /// As entradas do `analisar`, montadas como o `scripts/captura/analise.py` as montou.
    func entrada(_ motor: MotorNativo) async throws -> EntradaDaAnalise {
        let (mix, stems) = try await motor.gerarMusicaDeTeste()
        switch self {
        case .completa:
            return EntradaDaAnalise(mix: mix, vocal: stems.vocals, base: stems.bass, harmonia: stems.other)
        case .soMix:
            return EntradaDaAnalise(mix: mix)
        case .instrumental:
            // instrumental.wav = drums + bass + other em float32 (a soma do Python), gravado em PCM_16 e lido de volta
            let canais = stems.drums.canais
            let amostras = stems.drums.amostras
            let soma = try AudioNativo.construir(canais: canais, amostras: amostras, taxa: stems.drums.taxa) { canal, buffer in
                let d = stems.drums.copiarCanal(canal), b = stems.bass.copiarCanal(canal), o = stems.other.copiarCanal(canal)
                for i in 0..<amostras { buffer[i] = ((0 + d[i]) + b[i]) + o[i] }
            }
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("instrumental-\(UUID().uuidString).wav")
            defer { try? FileManager.default.removeItem(at: url) }
            try await motor.gravarWAV(soma, em: url, bits: 16)
            let instrumental = try await motor.decodificar(url)
            return EntradaDaAnalise(mix: mix, vocal: stems.vocals, base: instrumental, harmonia: instrumental)
        }
    }
}

/// O rastro de diagnóstico da análise (`{"escalares", "series"}`), com os números lidos sem perda.
struct RastroDaAnalise {
    let escalares: [String: Any]
    let series: [String: [Double]]

    init(json: String) throws {
        let arvore = try JSONDecoder().decode(JSONExato.self, from: Data(json.utf8)).comoAny as! [String: Any]
        escalares = arvore["escalares"] as? [String: Any] ?? [:]
        let bruto = arvore["series"] as? [String: Any] ?? [:]
        series = bruto.mapValues { ($0 as! [Any]).map(numero) }
    }
}

extension ArrayNPY {
    /// O arquivo como [Double], conferindo o total de elementos.
    func valores(esperado total: Int? = nil) -> [Double] { comoDouble() }
}
