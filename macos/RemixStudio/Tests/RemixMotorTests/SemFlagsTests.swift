import Foundation
import Testing
@testable import RemixCore

// Tarefa 33.3, Property 27 (renomeada na R9, decisão do usuário em 01/12/2026): sem flags, o render é o de antes da Q2. O perfil v1 saiu e o
// motor tem um perfil só, mas a linha de base do A/B de cada flag continua sendo o render sem flags; esta suíte é a guarda contra regressão
// dela. Nos mesmos casos da antiga suíte do v1 (os 8 planos de teste da paridade, com os stems de `ParidadeDoRenderTests`, e 6 planos sorteados,
// 2 também com stems mudos), o render sem flags precisa dar, bit a bit, o mesmo master e os mesmos buses, o mesmo render.json (fora das chaves
// da Q2) e o mesmo metricas-v2.json do commit 9c6096b, o último antes da 33.1, gravados em `Tests/Impressoes/render-antes-da-q2.json`.
// Nenhum número foi melhorado: as impressões são as do render de antes, e as Propriedades 6 a 19 e 24 seguem contra o Python.

private func conferirSemFlags(_ musica: MusicaSinteticaDeRender, _ plano: Plano, stems: StemsDoRender? = nil, _ caso: String) async throws {
    let antes = try ImpressaoAntesDaQ2.caso(caso)
    let agora = try await musica.impressao(plano, stems: stems)
    #expect(agora.flagsEfetivas.isEmpty && agora.avisos.isEmpty, "\(caso): \(agora.flagsEfetivas), \(agora.avisos)")
    #expect(agora.audio == antes.audio, "\(caso): mudou o áudio de \(Set(agora.audio.keys).union(antes.audio.keys).filter { agora.audio[$0] != antes.audio[$0] }.sorted())")
    #expect(agora.shaDoRenderJSONSemAsChavesDaQ2 == antes.renderJSON, "\(caso): o render.json mudou além das chaves da Q2")
    #expect(agora.shaDasMetricasV2 == antes.metricasV2, "\(caso): o metricas-v2.json mudou")
}

@Suite("Sem flags, o render é o de antes da Q2 (Property 27)", .serialized)
struct SemFlagsTests {
    @Test("os planos de teste da paridade: sem flags, o mesmo render bit a bit do commit 9c6096b", arguments: ResumoDoRenderDePython.nomes)
    func planosDaParidade(nome: String) async throws {
        let musica = try await MusicaSinteticaDeRender.criar(threads: 4)
        try await conferirSemFlags(musica, try Plano(json: ResumoDoRenderDePython(nome).plano), nome)
    }

    @Test("planos sorteados, com stems reais e com stems mudos: sem flags, o mesmo render bit a bit do commit 9c6096b")
    func planosSorteados() async throws {
        let musica = try await MusicaSinteticaDeRender.criar(threads: 4)
        let mudos = try musica.stemsSilenciosos()
        var sorteio = Sorteio(estado: 0x33_03)
        for k in 0..<6 {
            let plano = musica.planoSorteado(&sorteio)
            try await conferirSemFlags(musica, plano, "plano sorteado \(k) com stems reais")
            if k < 2 { try await conferirSemFlags(musica, plano, stems: mudos, "plano sorteado \(k) com stems mudos") }
        }
    }
}
