import Foundation
import RemixMotor
@testable import RemixCore

// Render pelo C cru (`rm_renderizar`), com o plano e o opcoes_render.json escritos à mão: o `MotorNativo` só manda o que o Swift sabe montar.
// Usado pelas tarefas 33.1 (FlagsDoMotorTests) e 33.5 (Formato2MotorTests).

/// O resultado de um render pelo C cru: o status, o render.json lido e a mensagem de erro.
struct RenderCru {
    let status: RMStatus
    let json: [String: Any]
    let erro: String
}

/// Renderiza o plano JSON dado (texto), com as opções dadas, nos stems da música sintética.
func renderizarCru(_ musica: MusicaSinteticaDeRender, planoJSON: String, opcoes: String) throws -> RenderCru {
    let analiseJSON = EscritorJSON.escrever(musica.analise.paraDict(), indentacao: nil)
    let motorC = rm_motor_criar(#"{"threads": 2, "cache_compassos_mb": 64}"#)
    defer { rm_motor_destruir(motorC) }
    var render: OpaquePointer?, erro: OpaquePointer?
    let status = withExtendedLifetime(musica.stems) {
        var stems = RMStemsDoRender(vocal: musica.stems.vocal.handle, bateria: musica.stems.bateria?.handle, harmonia: musica.stems.harmonia?.handle,
                                    samples: (nil, nil, nil, nil), bateria_pecas: (nil, nil, nil, nil))
        return rm_renderizar(motorC, nil, analiseJSON, planoJSON, &stems, opcoes, &render, &erro)
    }
    defer { rm_render_destruir(render) }
    let texto = render.map { String(cString: rm_render_json($0)) } ?? "{}"
    let json = try JSONDecoder().decode(JSONExato.self, from: Data(texto.utf8)).comoAny as? [String: Any] ?? [:]
    return RenderCru(status: status, json: json, erro: consumir(erro))
}

/// Renderiza o plano como o Swift o escreve (`paraDict`).
func renderizarCru(_ musica: MusicaSinteticaDeRender, _ plano: Plano, opcoes: String) throws -> RenderCru {
    try renderizarCru(musica, planoJSON: EscritorJSON.escrever(plano.paraDict(), indentacao: nil), opcoes: opcoes)
}
