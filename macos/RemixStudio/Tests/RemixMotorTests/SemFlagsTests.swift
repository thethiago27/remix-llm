import Foundation
import Testing
@testable import RemixCore

// Tarefa 33.3, Property 27 (renomeada na R9, decisão do usuário em 01/12/2026): sem flags, o render é o de antes da Q2. O perfil v1 saiu e o
// motor tem um perfil só, mas a linha de base do A/B de cada flag continua sendo o render sem flags; esta suíte é a guarda contra regressão
// dela. Nos mesmos casos da antiga suíte do v1 (os 8 planos de teste da paridade, com os stems de `ParidadeDoRenderTests`, e 6 planos sorteados,
// 2 também com stems mudos), o render sem flags precisa dar, bit a bit, o mesmo master e os mesmos buses, o mesmo render.json (fora das chaves
// da Q2) e o mesmo metricas-v2.json do commit 9c6096b, o último antes da 33.1, gravados em `Tests/Impressoes/render-antes-da-q2.json`.
// Nenhum número foi melhorado: as impressões são as do render de antes, e as Propriedades 6 a 19 e 24 seguem contra o Python. A segunda frase
// da propriedade (tarefa 33.5): o plano formato 2, com campos que nenhuma flag ligada honra, dá o mesmo render do plano sem eles. Desde a 34.1,
// o caso usa também o campo de verdade, `grave`, sem a F-GRAVE-DUCK, e o aviso lista exatamente as seções que o trazem; o aviso num catálogo
// sintético, com várias flags, segue em `Formato2MotorTests`.

private func conferirSemFlags(_ musica: MusicaSinteticaDeRender, _ plano: Plano, stems: StemsDoRender? = nil, _ caso: String,
                              avisos: [String] = []) async throws {
    let antes = try ImpressaoAntesDaQ2.caso(caso)
    let agora = try await musica.impressao(plano, stems: stems)
    #expect(agora.flagsEfetivas.isEmpty && agora.avisos == avisos, "\(caso): \(agora.flagsEfetivas), \(agora.avisos)")
    #expect(agora.audio == antes.audio, "\(caso): mudou o áudio de \(Set(agora.audio.keys).union(antes.audio.keys).filter { agora.audio[$0] != antes.audio[$0] }.sorted())")
    #expect(agora.shaDoRenderJSONSemAsChavesDaQ2 == antes.renderJSON, "\(caso): o render.json mudou além das chaves da Q2")
    #expect(agora.shaDasMetricasV2 == antes.metricasV2, "\(caso): o metricas-v2.json mudou")
}

/// Um campo sintético do formato 2 que nenhuma flag do catálogo do motor declara (tarefa 33.5): o leitor do Swift o guarda e o escritor o
/// grava, com "formato": 2, mas o motor o ignora, como a qualquer chave que não conhece.
private let campoSemFlag = CampoDoFormato2(nome: "teste_v2_sem_flag", flag: "F-TESTE-SEM-FLAG") { _, _, _ in [] }

/// O plano formato 2 do mesmo plano: "formato": 2, o campo sintético e o `grave` da F-GRAVE-DUCK (tarefa 34.1) em todas as seções.
private func formato2(_ json: JSONValor) throws -> Plano {
    guard case .objeto(var plano) = json, case .lista(let secoes)? = plano["secoes"] else { throw ErroDeModelo("plano sem seções") }
    plano["secoes"] = .lista(secoes.map { secao in
        guard case .objeto(var objeto) = secao else { return secao }
        objeto["teste_v2_sem_flag"] = .objeto(ObjetoJSON([("dono", .texto("808")), ("ducking", .real(0.5))]))
        objeto["grave"] = .objeto(ObjetoJSON([("dono", .texto("kick")), ("ducking", .inteiro(1))]))
        return .objeto(objeto)
    })
    plano["formato"] = .inteiro(2)
    let lido = try Plano(json: .objeto(plano), camposDoFormato2: [campoSemFlag] + CampoDoFormato2.catalogo)
    #expect(lido.paraDict().objeto?["formato"] == .inteiro(2), "o escritor não marcou o formato 2")
    return lido
}

/// O plano formato 2 do mesmo plano com o `breque` da F-BREQUE-COM-CAUDA (tarefas 34.12 e 34.2) no equivalente da pausa, `{"tempos": 1,
/// "cauda": false}`, em cada seção sem `pausa_antes_do_drop` (com ela, o breque é erro). Devolve o plano e as seções que o trazem.
private func formato2ComBreque(_ json: JSONValor) throws -> (plano: Plano, secoes: [Int]) {
    guard case .objeto(var plano) = json, case .lista(let secoes)? = plano["secoes"] else { throw ErroDeModelo("plano sem seções") }
    var comBreque: [Int] = []
    plano["secoes"] = .lista(secoes.enumerated().map { i, secao in
        guard case .objeto(var objeto) = secao else { return secao }
        if case .lista(let fx)? = objeto["fx"], fx.contains(.texto("pausa_antes_do_drop")) { return secao }
        objeto["breque"] = .objeto(ObjetoJSON([("tempos", .inteiro(1)), ("cauda", .booleano(false))]))
        comBreque.append(i)
        return .objeto(objeto)
    })
    plano["formato"] = .inteiro(2)
    let lido = try Plano(json: .objeto(plano))
    #expect(lido.paraDict().objeto?["formato"] == .inteiro(2), "o escritor não marcou o formato 2")
    return (lido, comBreque)
}

@Suite("Sem flags, o render é o de antes da Q2 (Property 27)", .serialized)
struct SemFlagsTests {
    @Test("Property 29 (tarefa 34.2): o plano formato 2 de cada plano de teste da paridade, com o breque no equivalente da pausa nas seções sem ela, dá sem flags o mesmo render bit a bit do commit 9c6096b, e o aviso lista cada breque ignorado")
    func planosFormato2ComBreque() async throws {
        let musica = try await MusicaSinteticaDeRender.criar(threads: 4)
        for nome in ResumoDoRenderDePython.nomes {
            let (plano, secoes) = try formato2ComBreque(ResumoDoRenderDePython(nome).plano)
            #expect(!secoes.isEmpty, "\(nome): nenhuma seção recebeu o breque")
            let caminhos = secoes.map { "secoes[\($0)].breque" }.joined(separator: ", ")
            try await conferirSemFlags(musica, plano, nome, avisos: ["Campos do formato 2 ignorados sem a flag F-BREQUE-COM-CAUDA: \(caminhos)."])
        }
    }

    @Test("o plano formato 2 de cada plano de teste da paridade, com o grave e um campo que nenhuma flag honra, dá sem flags o mesmo render bit a bit do commit 9c6096b, e o aviso lista cada grave ignorado")
    func planosFormato2() async throws {
        let musica = try await MusicaSinteticaDeRender.criar(threads: 4)
        for nome in ResumoDoRenderDePython.nomes {
            let plano = try formato2(ResumoDoRenderDePython(nome).plano)
            let caminhos = plano.secoes.indices.map { "secoes[\($0)].grave" }.joined(separator: ", ")
            try await conferirSemFlags(musica, plano, nome, avisos: ["Campos do formato 2 ignorados sem a flag F-GRAVE-DUCK: \(caminhos)."])
        }
    }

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
