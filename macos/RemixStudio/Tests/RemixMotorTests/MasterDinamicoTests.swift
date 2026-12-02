import Foundation
import Testing
@testable import RemixCore

// Tarefa 34.6 (Componente 12, Requisitos 36.3 e 49.3): a F-MASTER-DINAMICO limita a redução de ganho do limiter do master a
// `L-MASTER-DINAMICO-REDUCAO-MAX-DB`, tira a segunda passada de compensação e põe o alvo de LUFS do funk em `L-MASTER-DINAMICO-LUFS-FUNK`. Os
// sintomas são o 5, o 6 e o 3 da triagem: o master espreme tudo (até 7,5 dB de redução no limiter, PLR de 8,1 dB). A redução é medida como nas
// métricas v2 (`limiter_reducao_db`, janelas de 10 ms entre a entrada do limiter e o master). Que a flag só muda o master é a Propriedade 28.

/// Um plano esparso: kick e 808 só no primeiro tempo e um chimbal baixo. O LUFS integrado fica baixo e os picos altos, então a normalização
/// para o alvo encosta os picos no limiter: o caso do master espremido.
private func planoEsparso(_ kit: Kit) -> Plano {
    var secao = SecaoDoPlano(nome: "esparsa", compassos: 4)
    secao.kick = "x..............."
    secao.hat = "..o...o...o...o."
    secao.baixo.padrao = "x..............."
    secao.baixo.timbre = .b808
    var plano = Plano(bpm: 124, secoes: [secao])
    plano.kit = kit
    return plano
}

private func renderizar(_ musica: MusicaSinteticaDeRender, _ plano: Plano, flags: Set<FlagDoMotor.ID> = []) async throws -> ResultadoDoRender {
    try await musica.motor.renderizar(analise: musica.analise, plano: plano, stems: musica.stems,
                                      opcoes: OpcoesDeRender(buses: todosOsBusesDoRender, metricasV2: true, flags: flags))
}

/// Do metricas-v2.json: a redução de ganho do limiter (P95, em dB) de cada seção, a compensação da segunda passada e o LUFS integrado do master.
private func medidas(_ r: ResultadoDoRender) throws -> (reducao: [Double], compensacao: Double, lufs: Double) {
    let json = try LeitorJSON.ler(try #require(r.metricasV2?.texto, "o render não trouxe as métricas v2"))
    let secoes = try #require(json.objeto?["secoes"]?.lista)
    let reducao = try secoes.map { try #require($0.objeto?["limiter_reducao_db"]?.objeto?["p95"]?.comoDoublePython, "seção sem limiter_reducao_db") }
    return (reducao, try #require(json.objeto?["global"]?.objeto?["limiter_compensacao_db"]?.comoDoublePython),
            try #require(json.objeto?["global"]?.objeto?["lufs_integrado"]?.comoDoublePython))
}

@Suite("F-MASTER-DINAMICO (tarefa 34.6)", .serialized)
struct MasterDinamicoTests {
    @Test("a F-MASTER-DINAMICO está no catálogo do motor: sintomas 5, 6 e 3, só o bus master, experimental e sem campo do plano")
    func catalogo() throws {
        let flag = try #require(try MotorNativo.catalogoDeFlags().first { $0.id == "F-MASTER-DINAMICO" }, "a flag não está no catálogo")
        #expect(flag == FlagDoMotor(id: "F-MASTER-DINAMICO", sintomas: [5, 6, 3], busesAlterados: ["master"]))
        #expect(CampoDoFormato2.catalogo.allSatisfy { $0.flag != flag.id })
    }

    @Test("redução de ganho medida antes e depois: com a flag, o limiter tira no máximo o limite, sem a segunda passada, no alvo calibrável do funk; os buses não mudam")
    func reducaoDeGanho() async throws {
        let limiares = try Limiares.doBundle()
        let limite = try limiares.valor("L-MASTER-DINAMICO-REDUCAO-MAX-DB")
        let alvoDoFunk = try limiares.valor("L-MASTER-DINAMICO-LUFS-FUNK")
        let musica = try await MusicaSinteticaDeRender.criar(threads: 2)
        for kit in [Kit.funk, .house] {
            let semFlag = try await renderizar(musica, planoEsparso(kit))
            let comFlag = try await renderizar(musica, planoEsparso(kit), flags: ["F-MASTER-DINAMICO"])
            let antes = try medidas(semFlag), depois = try medidas(comFlag)
            print("F-MASTER-DINAMICO \(kit): redução do limiter (P95) \(antes.reducao) dB sem a flag e \(depois.reducao) dB com ela; compensação \(antes.compensacao) e \(depois.compensacao) dB; LUFS \(antes.lufs) e \(depois.lufs); alvo \(semFlag.lufsAlvo) e \(comFlag.lufsAlvo)")
            #expect(depois.reducao.allSatisfy { $0 <= limite + 0.01 }, "\(kit): com a flag o limiter tirou \(depois.reducao) dB")
            #expect(depois.compensacao == 0, "\(kit): a segunda passada ainda compensou \(depois.compensacao) dB")
            #expect(comFlag.lufsAlvo == (kit == .funk ? alvoDoFunk : -10), "\(kit): alvo \(comFlag.lufsAlvo)")
            #expect(depois.lufs <= comFlag.lufsAlvo + 0.1, "\(kit): o master passou do alvo: \(depois.lufs) LUFS")
            let a = ImpressaoDoRender(semFlag), b = ImpressaoDoRender(comFlag)
            #expect(a.audio.filter { $0.key != "master" } == b.audio.filter { $0.key != "master" }, "\(kit): a flag mudou um bus")
            if kit == .funk {
                // o funk esparso espreme o master: sem a flag, o limiter passa do limite e a segunda passada compensa
                #expect((antes.reducao.max() ?? 0) > limite + 1 && antes.compensacao > 0, "o plano esparso devia espremer o funk sem a flag: \(antes)")
                #expect(a.audio["master"] != b.audio["master"], "a flag não mudou o master")
            }
        }
    }
}
