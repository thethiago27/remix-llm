import CryptoKit
import Foundation
@testable import RemixCore

// Para as Propriedades 27 e 28 (tarefas 33.3 e 33.4): comparar renders bit a bit sem guardar o áudio de dois renders longos ao mesmo tempo.

/// O que um render deixa para a comparação: o SHA-256 dos bits do master e de cada bus, o render.json e o metricas-v2.json.
struct ImpressaoDoRender {
    /// Bus (e "master") -> SHA-256 dos canais e dos floats, byte a byte: -0.0 e 0.0 diferem, e NaN se compara pelos bits.
    let audio: [String: String]
    let json: String
    let metricasV2: String?
    let perfil: String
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
        perfil = r.perfil
        flagsEfetivas = r.flagsEfetivas
        avisos = r.avisos
    }

    /// O render.json sem a chave "perfil": o que precisa ser igual entre o v1 e o v2 que não ligou nenhuma flag.
    var jsonSemPerfil: JSONValor? {
        guard case .objeto(var objeto)? = try? LeitorJSON.ler(json) else { return nil }
        objeto["perfil"] = nil
        return .objeto(objeto)
    }
}

/// Os buses que as Propriedades 27 e 28 pedem: todos os do render.
let todosOsBusesDoRender = ["baixo", "bateria", "chops", "fx", "harmonia", "sintes", "vocal"]

extension MusicaSinteticaDeRender {
    /// Renderiza com todos os buses e as métricas v2, e guarda só as impressões (o áudio do render é liberado na volta).
    func impressao(_ plano: Plano, stems: StemsDoRender? = nil, perfil: PerfilDoMotor?) async throws -> ImpressaoDoRender {
        ImpressaoDoRender(try await motor.renderizar(analise: analise, plano: plano, stems: stems ?? self.stems,
                                                     opcoes: OpcoesDeRender(buses: todosOsBusesDoRender, metricasV2: true, perfil: perfil)))
    }
}
