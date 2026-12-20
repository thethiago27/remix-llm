import Foundation
import PropertyBased
import Testing
@testable import RemixCore

@Suite("Catálogo · Ranqueador de Sons (6.2–6.4)")
struct CatalogoRanqueadorTests {
    private static func retratoFixture() -> RetratoDoCatalogo {
        let base = URL(fileURLWithPath: "/tmp")
        return RetratoDoCatalogo(recursos: [
            RecursoDeSom(id: "loop:apple/a", tipo: .loop, fonte: .appleLoops, raiz: base, caminhoRelativo: "a.caf", nome: "Shaker House",
                         genero: "House", beatCount: 8, compassos: 2, bpmOriginal: 124, timeSignature: "4/4",
                         papelPadrao: .percussao, papeisPermitidos: [.percussao, .bateria]),
            RecursoDeSom(id: "loop:apple/b", tipo: .loop, fonte: .appleLoops, raiz: base, caminhoRelativo: "b.caf", nome: "Shaker Lento",
                         genero: "House", beatCount: 8, compassos: 2, bpmOriginal: 70, timeSignature: "4/4",
                         papelPadrao: .percussao, papeisPermitidos: [.percussao]),
            RecursoDeSom(id: "loop:apple/c", tipo: .loop, fonte: .appleLoops, raiz: base, caminhoRelativo: "c.caf", nome: "Piano Chords",
                         genero: "House", beatCount: 8, compassos: 2, bpmOriginal: 120, timeSignature: "4/4",
                         papelPadrao: .harmonico, papeisPermitidos: [.harmonico, .textura]),
            RecursoDeSom(id: "loop:apple/d", tipo: .loop, fonte: .appleLoops, raiz: base, caminhoRelativo: "d.caf", nome: "Pad Indisponivel",
                         genero: "House", beatCount: 8, compassos: 2, bpmOriginal: 122, timeSignature: "4/4",
                         papelPadrao: .harmonico, papeisPermitidos: [.harmonico]),
            RecursoDeSom(id: "inst:logic/piano", tipo: .inst, fonte: .logic, raiz: base, caminhoRelativo: "piano.exs", nome: "Steinway Grand Piano", categoria: "Keyboards"),
            RecursoDeSom(id: "gm:gm-macos/piano", tipo: .gm, fonte: .bancoLivre, fonteID: "gm-macos", raiz: base, caminhoRelativo: "gs/piano", nome: "GM Grand Piano", categoria: "Keyboards", descritores: ["piano"]),
        ])
    }

    @Test("Property 11: filtros e faixa de esticamento [0.8, 1.25]")
    func property11() async {
        let retrato = Self.retratoFixture()
        await propertyCheck(count: 80, input: Gen.double(in: 80...160)) { bpmAlvo in
            let res = RanqueadorDeSons.buscar(ConsultaDeSons(tipo: .loop, papel: .percussao, bpmAlvo: bpmAlvo, limite: 8), no: retrato)
            for item in res {
                #expect(item.recurso.tipo == .loop)
                #expect(item.recurso.papeisPermitidos.contains(.percussao))
                let est = try! #require(item.esticamento)
                #expect(est >= 0.8 && est <= 1.25)
            }
        }
    }

    @Test("Property 12 & 13: ordenação estável, indisponível por último, Logic antes de Banco Livre e determinismo")
    func properties12e13() {
        let retrato = Self.retratoFixture()
        let sec = Secao(id: "S1", rotulo: "A", compassoInicio: 0, compassos: 4, energia: 0.8, vocal: 0.9)
        let consulta = ConsultaDeSons(
            tipo: .loop, papel: .harmonico, secoes: [sec], bpmAlvo: 122,
            acordesPorSecao: ["S1": [Acorde(tonica: 0, qualidade: .maior)]], limite: 8
        )
        let provedor: (RecursoDeSom) -> [[Double]]? = { r in
            if r.id == "loop:apple/c" {
                var c = [Double](repeating: 0, count: 12); c[0] = 1.0
                return [c]
            }
            return nil // d é indisponível
        }
        let r1 = RanqueadorDeSons.buscar(consulta, no: retrato, provedorDePerfil: provedor)
        let r2 = RanqueadorDeSons.buscar(consulta, no: retrato, provedorDePerfil: provedor)
        #expect(r1 == r2)
        #expect(r1.map(\.recurso.id) == ["loop:apple/c", "loop:apple/d"])
        #expect(!r1[0].compatibilidadeIndisponivel && r1[1].compatibilidadeIndisponivel)

        // Timbres: Logic antes de Banco Livre
        let timbres = RanqueadorDeSons.candidatosDeTimbre(instrumento: "piano", no: retrato)
        #expect(timbres.first?.fonte == .logic)
        #expect(timbres.last?.fonte == .bancoLivre)
    }
}
