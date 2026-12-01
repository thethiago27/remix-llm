import Foundation
import Testing
@testable import RemixCore

// Tarefa 33.3, Property 27 (Requisitos 36.1 e 36.2): o perfil v1 é a paridade. Para todo plano e todos os stems, o render com `perfil: "v1"`
// e qualquer lista de flags do catálogo dá o mesmo master e os mesmos buses, bit a bit, o mesmo render.json e o mesmo metricas-v2.json que o
// render sem os campos `perfil` e `flags`, e o render.json diz v1, sem flags efetivas nem avisos. Os planos de teste da paridade entram com
// os stems de `ParidadeDoRenderTests` (Propriedades 6 a 19 e 24), então o v1 passa nelas pelo mesmo render. As listas de flags vêm do
// catálogo do motor: cada flag nova entra aqui sem editar o teste. A segunda frase da propriedade (um plano formato 2 no v1, com o aviso
// dos campos ignorados) depende do formato 2, que entra na 33.5.

/// As listas de flags pedidas no v1: nenhuma, cada flag sozinha e o catálogo inteiro. Com o catálogo vazio, só a lista vazia.
private func listasDeFlags(_ catalogo: [FlagDoMotor]) -> [Set<FlagDoMotor.ID>] {
    var listas: [Set<FlagDoMotor.ID>] = [[]]
    listas += catalogo.map { [$0.id] }
    if catalogo.count > 1 { listas.append(Set(catalogo.map(\.id))) }
    return listas
}

/// O render sem `perfil` contra o v1 com cada lista de flags do catálogo.
private func conferirV1(_ musica: MusicaSinteticaDeRender, _ plano: Plano, stems: StemsDoRender? = nil, _ rotulo: String) async throws {
    let semPerfil = try await musica.impressao(plano, stems: stems, perfil: nil)
    #expect(semPerfil.perfil == "v1" && semPerfil.flagsEfetivas.isEmpty && semPerfil.avisos.isEmpty, "\(rotulo): sem perfil, o render.json precisa dizer v1")
    for flags in listasDeFlags(try MotorNativo.catalogoDeFlags()) {
        let v1 = try await musica.impressao(plano, stems: stems, perfil: PerfilDoMotor(nome: "v1", flags: flags))
        let onde = "\(rotulo), v1 com \(flags.sorted())"
        #expect(v1.audio == semPerfil.audio, "\(onde): mudou o áudio de \(v1.audio.keys.filter { v1.audio[$0] != semPerfil.audio[$0] }.sorted())")
        #expect(v1.json == semPerfil.json, "\(onde): o render.json mudou")
        #expect(v1.metricasV2 == semPerfil.metricasV2, "\(onde): o metricas-v2.json mudou")
        #expect(v1.perfil == "v1" && v1.flagsEfetivas.isEmpty && v1.avisos.isEmpty, "\(onde): \(v1.perfil), \(v1.flagsEfetivas), \(v1.avisos)")
    }
}

@Suite("O perfil v1 é a paridade (Property 27)", .serialized)
struct PerfilV1Tests {
    @Test("os planos de teste da paridade: o v1 com qualquer lista de flags do catálogo dá o mesmo render que sem perfil",
          arguments: ResumoDoRenderDePython.nomes)
    func planosDaParidade(nome: String) async throws {
        let musica = try await MusicaSinteticaDeRender.criar(threads: 4)
        try await conferirV1(musica, try Plano(json: ResumoDoRenderDePython(nome).plano), nome)
    }

    @Test("planos sorteados, com stems reais e com stems mudos: o v1 com qualquer lista de flags do catálogo dá o mesmo render que sem perfil")
    func planosSorteados() async throws {
        let musica = try await MusicaSinteticaDeRender.criar(threads: 4)
        let mudos = try musica.stemsSilenciosos()
        var sorteio = Sorteio(estado: 0x33_03)
        for k in 0..<6 {
            let plano = musica.planoSorteado(&sorteio)
            try await conferirV1(musica, plano, "plano sorteado \(k) com stems reais")
            if k < 2 { try await conferirV1(musica, plano, stems: mudos, "plano sorteado \(k) com stems mudos") }
        }
    }
}
