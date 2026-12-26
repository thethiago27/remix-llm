import Foundation
import Testing
@testable import RemixCore

// Os volumes do plano valem de fato: o nível automático dos buses sai de uma referência com todos em 1, e o volume pedido multiplica depois.
@Suite("Volumes do plano", .serialized)
struct VolumesDoPlanoTests {
    private static let flags: Set<FlagDoMotor.ID> = [LimitesDoPlano.flagDosSons, "F-VOZ-POR-SECAO"]

    private func tom(_ freq: Double, segundos: Double) throws -> AudioNativo {
        let amostras = Int(segundos * 44100)
        return try AudioNativo.construir(canais: 2, amostras: amostras, taxa: 44100) { _, buf in
            for i in 0..<amostras { buf[i] = 0.3 * Float(sin(2 * .pi * freq * Double(i) / 44100)) }
        }
    }

    private func analise() throws -> Analise {
        try Analise(json: [
            "bpm": 120.0, "tonalidade": ["tonica": 0, "modo": "maior"],
            "inicios_compasso": .lista((0...4).map { .real(Double($0) * 2) }),
            "secoes": [["id": "S1", "rotulo": "a", "compasso_inicio": 0, "compassos": 4, "energia": 0.6, "vocal": 1.0]],
            "duracao": 8.0, "notas_baixo": .lista((0..<4).map { _ in 0 }), "acordes": .lista((0..<4).map { _ in [0, "maior"] }),
        ])
    }

    /// O RMS dos buses de um plano de uma seção, com um loop de cada papel, a voz, a bateria e a harmonia originais.
    private func rms(bateria: Double = 1, baixo: Double = 1, harmonico: Double = 1, volumes: JSONValor? = nil,
                     soLoops: Bool = false) async throws -> [String: Double] {
        var secao: [String: JSONValor] = [
            "nome": "drop", "compassos": 4, "fonte": "S1", "vocal": "normal",
            "bateria_original": .booleano(!soLoops), "harmonia_original": .booleano(!soLoops),
            "loops": [
                ["id": "b", "volume": .real(bateria), "papel": "bateria"], ["id": "g", "volume": .real(baixo), "papel": "baixo"],
                ["id": "h", "volume": .real(harmonico), "papel": "harmonico"],
            ],
        ]
        if let volumes { secao["volumes"] = volumes }
        let plano = try Plano(json: ["bpm": 120.0, "secoes": [.objeto(ObjetoJSON(secao.map { ($0.key, $0.value) }))]])
        let loops = [
            LoopDoCatalogoDoRender(id: "b", audio: try tom(900, segundos: 4), compassos: 2, semitons: 0, ganho: 0.5, papel: .bateria),
            LoopDoCatalogoDoRender(id: "g", audio: try tom(110, segundos: 4), compassos: 2, semitons: 0, ganho: 0.5, papel: .baixo),
            LoopDoCatalogoDoRender(id: "h", audio: try tom(660, segundos: 4), compassos: 2, semitons: 0, ganho: 0.5, papel: .harmonico),
        ]
        let stems = StemsDoRender(vocal: try tom(440, segundos: 8), bateria: try tom(1500, segundos: 8), harmonia: try tom(520, segundos: 8), loops: loops)
        let nomes = ["bateria", "baixo", "sintes", "harmonia", "vocal"]
        let r = try await MotorNativo(threads: 1, cacheDeCompassosMB: 32)
            .renderizar(analise: try analise(), plano: plano, stems: stems, opcoes: OpcoesDeRender(buses: nomes, flags: Self.flags))
        return r.buses.mapValues { bus in
            let x = bus.copiarCanal(0)[(2 * 44100)..<(6 * 44100)]
            return (x.reduce(0.0) { $0 + Double($1) * Double($1) } / Double(x.count)).squareRoot()
        }
    }

    private func perto(_ a: Double?, _ b: Double?, _ razao: Double) -> Bool {
        guard let a, let b, b > 0 else { return false }
        return abs(a / b - razao) < 0.03
    }

    @Test("o volume de cada loop muda só o bus dele, inclusive o do único loop harmônico")
    func loops() async throws {
        let base = try await rms(soLoops: true)
        let harmonico = try await rms(harmonico: 0.5, soLoops: true)
        #expect(perto(harmonico["sintes"], base["sintes"], 0.5), "\(harmonico) \(base)")
        for bus in ["bateria", "baixo", "vocal"] { #expect(perto(harmonico[bus], base[bus], 1), "\(bus)") }

        let ritmo = try await rms(bateria: 0.5, baixo: 0.7, soLoops: true)
        #expect(perto(ritmo["bateria"], base["bateria"], 0.5))
        #expect(perto(ritmo["baixo"], base["baixo"], 0.7))
        for bus in ["sintes", "vocal"] { #expect(perto(ritmo[bus], base[bus], 1), "\(bus)") }
    }

    @Test("volumes ajusta a voz, a bateria e a harmonia originais sem mexer nos outros buses")
    func originais() async throws {
        let base = try await rms()
        let r = try await rms(volumes: ["voz": 1.4, "harmonia": 0.5])
        #expect(perto(r["vocal"], base["vocal"], 1.4), "\(r) \(base)")
        #expect(perto(r["harmonia"], base["harmonia"], 0.5))
        for bus in ["sintes", "baixo", "bateria"] { #expect(perto(r[bus], base[bus], 1), "\(bus)") }

        let bateria = try await rms(volumes: ["bateria": 0.2])
        #expect((bateria["bateria"] ?? 1) < 0.95 * (base["bateria"] ?? 0))
        #expect(perto(bateria["vocal"], base["vocal"], 1))
    }

    @Test("a validação aceita as chaves conhecidas de 0,2 a 1,5 e recusa o resto")
    func validacao() {
        let validar = { (v: JSONValor) in CampoDoFormato2.volumes.validar(v, ObjetoJSON(), "s") }
        #expect(validar(["voz": 1.2, "bateria": 0.5, "harmonia": 1, "kick": 0.2, "cymbals": 1.5]).isEmpty)
        #expect(validar(["voz": 0]).count == 1)
        #expect(validar(["guitarra": 1]).count == 1)
        #expect(validar(0.5).count == 1)
    }
}
