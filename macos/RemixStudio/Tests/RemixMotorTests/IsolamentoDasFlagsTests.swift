import Foundation
import Testing
@testable import RemixCore

// Tarefa 33.4, Property 28 (Requisito 36.3): cada flag só altera o que declara. Para toda flag f do catálogo sem `alteraAnalise` e todo plano
// válido, os buses fora de `f.busesAlterados` (o master também, se ele não estiver declarado) são iguais, bit a bit, entre o render v1 e o v2
// com só f ligada; e o v2 com todas as flags desligadas devolve o render v1. Os casos vêm do catálogo do motor (`MotorNativo.catalogoDeFlags`):
// cada flag nova entra aqui sem editar o teste. Uma flag que o motor desliga num plano, por faltar o pré-requisito, precisa devolver o v1
// inteiro, com o aviso dela.

/// Os planos da propriedade: os dois de teste mais curtos, um das regras no kit funk e planos sorteados com stems reais e mudos.
private func planos(_ musica: MusicaSinteticaDeRender) throws -> [(rotulo: String, plano: Plano, mudos: Bool)] {
    var lista: [(rotulo: String, plano: Plano, mudos: Bool)] = try ["completo_house", "completo_funk", "regras_funk"].map {
        ($0, try Plano(json: ResumoDoRenderDePython($0).plano), false)
    }
    var sorteio = Sorteio(estado: 0x33_04)
    for k in 0..<4 { lista.append(("plano sorteado \(k)", musica.planoSorteado(&sorteio), k == 3)) }
    return lista
}

@Suite("Cada flag só altera o que declara (Property 28)", .serialized)
struct IsolamentoDasFlagsTests {
    @Test("o v2 com todas as flags desligadas devolve o render v1: o mesmo áudio, bit a bit, o mesmo render.json fora do perfil e as mesmas métricas v2")
    func v2SemFlags() async throws {
        let musica = try await MusicaSinteticaDeRender.criar(threads: 4)
        let mudos = try musica.stemsSilenciosos()
        for (rotulo, plano, semSom) in try planos(musica) {
            let stems = semSom ? mudos : musica.stems
            let v1 = try await musica.impressao(plano, stems: stems, perfil: .v1)
            let v2 = try await musica.impressao(plano, stems: stems, perfil: PerfilDoMotor(nome: "v2"))
            #expect(v2.perfil == "v2" && v2.flagsEfetivas.isEmpty && v2.avisos.isEmpty, "\(rotulo): \(v2.perfil), \(v2.flagsEfetivas), \(v2.avisos)")
            #expect(v2.audio == v1.audio, "\(rotulo): o v2 sem flags mudou \(v2.audio.keys.filter { v2.audio[$0] != v1.audio[$0] }.sorted())")
            #expect(v2.jsonSemPerfil != nil && v2.jsonSemPerfil == v1.jsonSemPerfil, "\(rotulo): o render.json mudou além do perfil")
            #expect(v2.metricasV2 == v1.metricasV2, "\(rotulo): o metricas-v2.json mudou")
        }
    }

    @Test("cada flag do catálogo sem alteraAnalise, sozinha no v2, deixa iguais, bit a bit, os buses que ela não declara")
    func cadaFlagSozinha() async throws {
        let flags = try MotorNativo.catalogoDeFlags().filter { !$0.alteraAnalise }
        print("ISOLAMENTO: \(flags.count) flag(s) sem alteraAnalise no catálogo: \(flags.map(\.id))")
        guard !flags.isEmpty else { return }  // catálogo vazio até a 34.1: não há render v2 com flag para comparar
        let musica = try await MusicaSinteticaDeRender.criar(threads: 4)
        let mudos = try musica.stemsSilenciosos()
        for (rotulo, plano, semSom) in try planos(musica) {
            let stems = semSom ? mudos : musica.stems
            let v1 = try await musica.impressao(plano, stems: stems, perfil: .v1)
            for flag in flags {
                let r = try await musica.impressao(plano, stems: stems, perfil: PerfilDoMotor(nome: "v2", flags: [flag.id]))
                let onde = "\(flag.id), \(rotulo)"
                if r.flagsEfetivas.isEmpty {
                    #expect(r.avisos.contains { $0.hasPrefix("Flag \(flag.id) ignorada: ") }, "\(onde): desligada sem aviso")
                    #expect(r.audio == v1.audio, "\(onde): a flag desligada mudou o áudio")
                    continue
                }
                #expect(r.flagsEfetivas == [flag.id], "\(onde): \(r.flagsEfetivas)")
                for (bus, impressao) in v1.audio where !flag.busesAlterados.contains(bus) {
                    #expect(r.audio[bus] == impressao, "\(onde): mudou o bus \(bus), que a flag não declara (declara \(flag.busesAlterados.sorted()))")
                }
                for bus in Set(r.audio.keys).subtracting(v1.audio.keys) where !flag.busesAlterados.contains(bus) {
                    Issue.record("\(onde): criou o bus \(bus), que a flag não declara")
                }
            }
        }
    }
}
