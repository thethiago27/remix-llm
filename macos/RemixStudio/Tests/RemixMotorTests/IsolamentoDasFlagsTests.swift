import Foundation
import Testing
@testable import RemixCore

// Tarefa 33.4, Property 28 (Requisito 36.3): cada flag só altera o que declara. Para toda flag f do catálogo sem `alteraAnalise` e todo plano
// válido, os buses fora de `f.busesAlterados` (o master também, se ele não estiver declarado) são iguais, bit a bit, entre o render sem flags
// (a linha de base do A/B, desde a R9, quando o perfil v1 saiu por decisão do usuário) e o render com só f ligada. Os casos vêm do catálogo do
// motor (`MotorNativo.catalogoDeFlags`): cada flag nova entra aqui sem editar o teste. Uma flag que o motor desliga num plano, por faltar o
// pré-requisito, precisa devolver o render sem flags inteiro, com o aviso dela. Que o render sem flags é o de antes da Q2 é a Propriedade 27.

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
    @Test("cada flag do catálogo sem alteraAnalise, sozinha, deixa iguais ao render sem flags, bit a bit, os buses que ela não declara")
    func cadaFlagSozinha() async throws {
        let flags = try MotorNativo.catalogoDeFlags().filter { !$0.alteraAnalise }
        print("ISOLAMENTO: \(flags.count) flag(s) sem alteraAnalise no catálogo: \(flags.map(\.id))")
        guard !flags.isEmpty else { return }  // catálogo vazio até a 34.1: não há render com flag para comparar
        let musica = try await MusicaSinteticaDeRender.criar(threads: 4)
        let mudos = try musica.stemsSilenciosos()
        // as flags que leem os detalhes da análise (36.11 e 36.13) recebem detalhes que pedem correção em todo compasso, para mudarem o que
        // declaram; o render sem flags é o de sempre, sem detalhes
        // a F-SAT-NEURAL (47.9) recebe os modelos sintéticos de Tests/Referencias/saturacao-neural
        let detalhes = try DetalhesDeTeste.quePedemCorrecao.detalhes(para: musica.analise)
        for (rotulo, plano, semSom) in try planos(musica) {
            let stems = semSom ? mudos : musica.stems
            let stemsComPecas = stems.comBateriaPecas()
            let semFlags = try await musica.impressao(plano, stems: stems)
            for flag in flags {
                let r = try await musica.impressao(plano, stems: stemsComPecas, flags: [flag.id], detalhes: detalhes,
                                                   pesosDeSaturacao: Referencias.pesosDeSaturacaoSinteticos)
                let onde = "\(flag.id), \(rotulo)"
                if r.flagsEfetivas.isEmpty {
                    #expect(r.avisos.contains { $0.hasPrefix("Flag \(flag.id) ignorada: ") }, "\(onde): desligada sem aviso")
                    #expect(r.audio == semFlags.audio, "\(onde): a flag desligada mudou o áudio")
                    continue
                }
                #expect(r.flagsEfetivas == [flag.id], "\(onde): \(r.flagsEfetivas)")
                for (bus, impressao) in semFlags.audio where !flag.busesAlterados.contains(bus) {
                    #expect(r.audio[bus] == impressao, "\(onde): mudou o bus \(bus), que a flag não declara (declara \(flag.busesAlterados.sorted()))")
                }
                for bus in Set(r.audio.keys).subtracting(semFlags.audio.keys) where !flag.busesAlterados.contains(bus) {
                    Issue.record("\(onde): criou o bus \(bus), que a flag não declara")
                }
            }
        }
    }

    @Test("todas as flags sem alteraAnalise juntas: o render termina com todas efetivas, cada bus do render sem flags sai com o mesmo tamanho e amostras finitas, e os buses fora da união dos que elas declaram ficam iguais, bit a bit")
    func todasJuntas() async throws {
        let flags = try MotorNativo.catalogoDeFlags().filter { !$0.alteraAnalise }
        let uniao = flags.reduce(into: Set<String>()) { $0.formUnion($1.busesAlterados) }
        print("ISOLAMENTO, todas juntas: \(flags.count) flag(s); a união dos buses que declaram: \(uniao.sorted())")
        guard !flags.isEmpty else { return }
        let musica = try await MusicaSinteticaDeRender.criar(threads: 4)
        let mudos = try musica.stemsSilenciosos()
        let detalhes = try DetalhesDeTeste.quePedemCorrecao.detalhes(para: musica.analise)
        func renderizar(_ plano: Plano, _ stems: StemsDoRender, flags ids: Set<FlagDoMotor.ID>) async throws -> ResultadoDoRender {
            try await musica.motor.renderizar(analise: musica.analise, plano: plano, stems: stems,
                                              opcoes: OpcoesDeRender(buses: todosOsBusesDoRender, metricasV2: true, flags: ids, detalhes: ids.isEmpty ? nil : detalhes,
                                                                     pesosDeSaturacao: ids.isEmpty ? nil : Referencias.pesosDeSaturacaoSinteticos))
        }
        for (rotulo, plano, semSom) in try planos(musica) {
            let stems = semSom ? mudos : musica.stems
            let semFlags = try await renderizar(plano, stems, flags: [])
            let juntas = try await renderizar(plano, stems.comBateriaPecas(), flags: Set(flags.map(\.id)))
            #expect(juntas.flagsEfetivas == flags.map(\.id), "\(rotulo): efetivas \(juntas.flagsEfetivas), avisos \(juntas.avisos)")
            #expect(juntas.master.amostras == semFlags.master.amostras, "\(rotulo): o master mudou de tamanho")
            #expect(Set(juntas.buses.keys) == Set(semFlags.buses.keys), "\(rotulo): buses \(juntas.buses.keys.sorted()) contra \(semFlags.buses.keys.sorted())")
            for (nome, bus) in semFlags.buses {
                guard let junto = juntas.buses[nome] else { continue }
                #expect(junto.canais == bus.canais && junto.amostras == bus.amostras, "\(rotulo): o bus \(nome) saiu com \(junto.canais)x\(junto.amostras)")
                var finito = true
                for canal in 0..<junto.canais { junto.comCanal(canal) { amostras in finito = finito && amostras.allSatisfy(\.isFinite) } }
                #expect(finito, "\(rotulo): o bus \(nome) tem amostra não finita")
            }
            let a = ImpressaoDoRender(semFlags), b = ImpressaoDoRender(juntas)
            for (bus, impressao) in a.audio where !uniao.contains(bus) {
                #expect(b.audio[bus] == impressao, "\(rotulo): mudou o bus \(bus), que nenhuma das flags declara")
            }
        }
    }
}
