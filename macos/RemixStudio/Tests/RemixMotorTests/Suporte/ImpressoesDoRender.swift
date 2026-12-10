import CryptoKit
import Foundation
@testable import RemixCore

// Para as Propriedades 27 e 28 (tarefas 33.3 e 33.4): comparar renders bit a bit sem guardar o áudio de dois renders longos ao mesmo tempo,
// e contra as impressões do render de antes da Q2, gravadas no commit 9c6096b (`Tests/Impressoes/render-antes-da-q2.json`).

private func sha256(_ dados: Data) -> String { SHA256.hash(data: dados).map { String(format: "%02x", $0) }.joined() }

/// O que um render deixa para a comparação: o SHA-256 dos bits do master e de cada bus, o render.json e o metricas-v2.json.
struct ImpressaoDoRender {
    /// Bus (e "master") -> SHA-256 dos canais e dos floats, byte a byte: -0.0 e 0.0 diferem, e NaN se compara pelos bits.
    let audio: [String: String]
    let json: String
    let metricasV2: String?
    let flagsEfetivas: [String]
    let avisos: [String]

    init(_ r: ResultadoDoRender) {
        func sha(_ som: AudioNativo) -> String {
            var hash = SHA256()
            hash.update(data: Data("\(som.canais)x\(som.amostras)".utf8))
            for canal in 0..<som.canais { som.comCanal(canal) { hash.update(bufferPointer: UnsafeRawBufferPointer($0)) } }
            return hash.finalize().map { String(format: "%02x", $0) }.joined()
        }
        var audio = ["master": sha(r.master)]
        for (nome, bus) in r.buses { audio[nome] = sha(bus) }
        self.audio = audio
        json = r.json
        metricasV2 = r.metricasV2?.texto
        flagsEfetivas = r.flagsEfetivas
        avisos = r.avisos
    }

    /// O SHA-256 do render.json sem as chaves que a Q2 acrescentou ("perfil", "flags_efetivas" e "avisos"), reescrito pelo EscritorJSON:
    /// a mesma forma canônica das impressões de antes da Q2.
    var shaDoRenderJSONSemAsChavesDaQ2: String? {
        guard case .objeto(var objeto)? = try? LeitorJSON.ler(json) else { return nil }
        for chave in ["perfil", "flags_efetivas", "avisos"] { objeto[chave] = nil }
        return sha256(Data(EscritorJSON.escrever(.objeto(objeto), indentacao: nil).utf8))
    }

    var shaDasMetricasV2: String { sha256(Data((metricasV2 ?? "").utf8)) }
}

/// As impressões do render de antes da Q2 (commit 9c6096b, o último antes da 33.1), nos casos da Propriedade 27.
struct ImpressaoAntesDaQ2 {
    let audio: [String: String]
    let renderJSON: String
    let metricasV2: String

    /// `<repo>/macos/RemixStudio/Tests/Impressoes/render-antes-da-q2.json`, pelo `#filePath`, como as `Referencias`.
    static let arquivo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Impressoes/render-antes-da-q2.json")

    static func caso(_ nome: String) throws -> ImpressaoAntesDaQ2 {
        let raiz = try LeitorJSON.ler(String(contentsOf: arquivo, encoding: .utf8))
        guard case .objeto(let tudo) = raiz, case .objeto(let casos)? = tudo["casos"], case .objeto(let caso)? = casos[nome],
              case .objeto(let audio)? = caso["audio"], case .texto(let renderJSON)? = caso["render_json"],
              case .texto(let metricas)? = caso["metricas_v2"] else {
            throw ErroDoMotor.interno("\(arquivo.lastPathComponent): falta o caso \"\(nome)\"")
        }
        var bits: [String: String] = [:]
        for (bus, valor) in audio.pares { if case .texto(let sha) = valor { bits[bus] = sha } }
        return ImpressaoAntesDaQ2(audio: bits, renderJSON: renderJSON, metricasV2: metricas)
    }
}

/// Os buses que as Propriedades 27 e 28 pedem: todos os do render.
let todosOsBusesDoRender = ["baixo", "bateria", "chops", "fx", "harmonia", "sintes", "vocal"]

extension MusicaSinteticaDeRender {
    /// Renderiza com todos os buses e as métricas v2, e guarda só as impressões (o áudio do render é liberado na volta). `detalhes` vai ao
    /// render para as flags que os leem (ABI 6).
    func impressao(_ plano: Plano, stems: StemsDoRender? = nil, flags: Set<FlagDoMotor.ID> = [], detalhes: DetalhesDaAnalise? = nil,
                   pesosDeSaturacao: URL? = nil) async throws -> ImpressaoDoRender {
        ImpressaoDoRender(try await motor.renderizar(analise: analise, plano: plano, stems: stems ?? self.stems,
                                                     opcoes: OpcoesDeRender(buses: todosOsBusesDoRender, metricasV2: true, flags: flags, detalhes: detalhes,
                                                                            pesosDeSaturacao: pesosDeSaturacao)))
    }
}
