import Foundation
import RemixMotor
import Testing
@testable import RemixCore

// Tarefa 36.11 (Componente 12, Requisitos 36.3 e 49.3): a F-BAIXO-ROBUSTO tira a nota do baixo por compasso do segundo estimador dos detalhes da
// análise (o pYIN do stem de baixo) quando a confiança na nota da análise fica abaixo de `L-BAIXO-CONFIANCA-MIN`: se a nota da análise é um
// harmônico do segundo estimador, o baixo toca a fundamental; senão, recua para a tônica ou a quinta. O sintoma é o 2 da triagem (choque
// harmônico): em S7 de "Guess", a análise diz Sol onde o pYIN diz Dó. Buses `baixo`, MIDI e master. O contrato do MIDI é a decisão do condutor
// da R13: o `rm_exportar_midi` recebe as mesmas flags do render (ABI 6), e sem flags o MIDI sai igual. Que a flag sozinha não muda os outros
// buses é a Propriedade 28 (`IsolamentoDasFlagsTests`); aqui também se confere.

private let flag: Set<FlagDoMotor.ID> = ["F-BAIXO-ROBUSTO"]

/// A nota MIDI do baixo para uma classe, como `resolverNotaBaixo`: entre Mi1 (28) e Ré#2, sem transposição.
private func notaDoBaixo(_ classe: Int) -> Int { 28 + ((classe - 4) % 12 + 12) % 12 }

/// Uma análise de 5 compassos de 2 s em Dó maior, com as notas do baixo dadas, e um plano de uma seção de 808 que segue o baixo original.
private func analiseEPlano(_ notas: [Int]) throws -> (Analise, Plano) {
    let n = notas.count
    let analise = try Analise(json: [
        "bpm": 120.0, "tonalidade": ["tonica": 0, "modo": "maior"], "inicios_compasso": .lista((0...n).map { .real(Double($0) * 2) }),
        "secoes": [["id": "S1", "rotulo": "a", "compasso_inicio": 0, "compassos": .inteiro(Int64(n)), "energia": 0.5, "vocal": 0.5]],
        "duracao": .real(Double(n) * 2), "notas_baixo": .lista(notas.map { .inteiro(Int64($0)) }),
        "acordes": .lista(notas.map { _ in .lista([0, "maior"]) }),
    ])
    var drop = SecaoDoPlano(nome: "drop", compassos: n)
    drop.fonte = "S1"
    drop.baixo.padrao = "x..............."
    drop.baixo.timbre = .b808
    drop.baixo.seguirOriginal = true
    return (analise, Plano(bpm: 120, secoes: [drop]))
}

private func midi(_ motor: MotorNativo, _ analise: Analise, _ plano: Plano, flags: Set<FlagDoMotor.ID> = [], detalhes: DetalhesDaAnalise? = nil) async throws -> Data {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("baixo-robusto-\(UUID().uuidString)/arranjo.mid")
    defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
    try await motor.exportarMIDI(analise: analise, plano: plano, destino: url, flags: flags, detalhes: detalhes)
    return try Data(contentsOf: url)
}

/// `rm_exportar_midi` direto, com o opcoes_json cru: o status e a mensagem de erro.
private func exportarCru(_ analise: Analise, _ plano: Plano, opcoes: String?) -> (RMStatus, String) {
    let pasta = FileManager.default.temporaryDirectory.appendingPathComponent("baixo-robusto-cru-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: pasta) }
    var erro: OpaquePointer?
    let status = rm_exportar_midi(EscritorJSON.escrever(analise.paraDict(), indentacao: nil), EscritorJSON.escrever(plano.paraDict(), indentacao: nil),
                                  opcoes, pasta.appendingPathComponent("arranjo.mid").path, &erro)
    return (status, consumir(erro) ?? "")
}

/// Uma seção de drop com 808 que segue o baixo original, voz, harmonia original, chops e um sinte: o baixo muda com a flag, e os ganhos da
/// harmonia, dos chops e dos sintes saem da base, que tem o baixo.
private func planoDoBaixo(kit: Kit) -> Plano {
    var drop = SecaoDoPlano(nome: "drop", compassos: 4)
    drop.fonte = "S4"
    drop.vocal = .normal
    drop.kick = "x...x...x...x..."
    drop.baixo.padrao = "x.x.x.x.x.x.x.x."
    drop.baixo.timbre = .b808
    drop.baixo.seguirOriginal = true
    drop.harmoniaOriginal = true
    var saw = Sinte(instrumento: .supersaw)
    saw.padrao = "x...x...x...x..."
    drop.sintes = [saw]
    var chops = Chops(padrao: "x...x...x...x...")
    chops.graus = [1, 3, 5]
    drop.chops = chops
    var plano = Plano(bpm: 120, secoes: [drop])
    plano.kit = kit
    return plano
}

@Suite("F-BAIXO-ROBUSTO (tarefa 36.11)", .serialized)
struct BaixoRobustoTests {
    @Test("a F-BAIXO-ROBUSTO está no catálogo do motor: sintoma 2, buses baixo, MIDI e master, experimental e sem campo do plano; a ABI é a 6")
    func catalogo() throws {
        let doMotor = try #require(try MotorNativo.catalogoDeFlags().first { $0.id == "F-BAIXO-ROBUSTO" }, "a flag não está no catálogo")
        #expect(doMotor == FlagDoMotor(id: "F-BAIXO-ROBUSTO", sintomas: [2], busesAlterados: ["baixo", "midi", "master"]))
        #expect(CampoDoFormato2.catalogo.allSatisfy { $0.flag != doMotor.id })
        #expect(rm_versao_abi() == 7)
    }

    @Test("notas do baixo no MIDI: com confiança baixa, a quinta e a terça acima do segundo estimador viram a fundamental dele, uma nota sem relação recua para a tônica, a quinta fica, e confiança alta não muda nada")
    func notasNoMIDI() async throws {
        let motor = MotorNativo(threads: 1, cacheDeCompassosMB: 16)
        let (analise, plano) = try analiseEPlano([7, 4, 9, 0, 7])
        var d = DetalhesDeTeste()
        let segundo: [(Int, Double?)] = [(0, 0.0), (0, 0.1), (10, 0.0), (5, 0.9), (2, 0.2)]
        d.baixo = { k, _ in segundo[k] }
        let detalhes = try d.detalhes(para: analise)
        let sem = notasDaFaixa(try await midi(motor, analise, plano), "Baixo").map(\.nota)
        let com = notasDaFaixa(try await midi(motor, analise, plano, flags: flag, detalhes: detalhes), "Baixo").map(\.nota)
        #expect(sem == [7, 4, 9, 0, 7].map(notaDoBaixo), "sem a flag: \(sem)")
        // Sol e Mi são o 3º e o 5º harmônicos de Dó; Lá contra Si bemol não tem relação e recua para a tônica; Sol é a quinta e fica
        #expect(com == [0, 0, 0, 0, 7].map(notaDoBaixo), "com a flag: \(com)")
    }

    @Test("o contrato do MIDI (ABI 6): sem flags, com detalhes ou sem eles, o MIDI é o mesmo byte a byte; a flag sem os detalhes fica de fora; flag desconhecida, \"perfil\" e detalhes que não são objeto são erro de entrada")
    func contratoDoMIDI() async throws {
        let motor = MotorNativo(threads: 1, cacheDeCompassosMB: 16)
        let (analise, plano) = try analiseEPlano([7, 4, 9, 0, 7])
        var d = DetalhesDeTeste()
        d.baixo = { _, _ in (0, 0.0) }
        let detalhes = try d.detalhes(para: analise)
        let base = try await midi(motor, analise, plano)
        #expect(try await midi(motor, analise, plano, detalhes: detalhes) == base, "os detalhes sem a flag mudaram o MIDI")
        #expect(try await midi(motor, analise, plano, flags: flag) == base, "a flag sem os detalhes mudou o MIDI")
        #expect(try await midi(motor, analise, plano, flags: ["F-SWING-VOCAL"], detalhes: detalhes) == base, "uma flag que não é do MIDI mudou o MIDI")
        #expect(try await midi(motor, analise, plano, flags: flag, detalhes: detalhes) != base, "a flag com os detalhes não mudou o MIDI")
        #expect(exportarCru(analise, plano, opcoes: nil).0 == RM_OK)
        #expect(exportarCru(analise, plano, opcoes: "").0 == RM_OK)
        let desconhecida = exportarCru(analise, plano, opcoes: #"{"flags": ["F-NAO-EXISTE"]}"#)
        #expect(desconhecida.0 == RM_ERRO_ENTRADA && desconhecida.1 == "Flag desconhecida: F-NAO-EXISTE.", "\(desconhecida)")
        #expect(exportarCru(analise, plano, opcoes: #"{"perfil": "v1"}"#).0 == RM_ERRO_ENTRADA)
        let detalhesRuins = exportarCru(analise, plano, opcoes: #"{"detalhes": 3}"#)
        #expect(detalhesRuins.0 == RM_ERRO_ENTRADA && detalhesRuins.1.hasPrefix("opcoes_midi.json: 'detalhes' precisa ser o objeto"), "\(detalhesRuins)")
        #expect(exportarCru(analise, plano, opcoes: "[]").1 == "opcoes_midi.json precisa ser um objeto.")
    }

    @Test("no render: com a flag e os detalhes, o bus baixo e o master mudam, e a bateria, a harmonia, os chops, os sintes, a voz e o fx ficam iguais (os ganhos saem do baixo sem a flag); sem os detalhes, a flag fica de fora com o aviso e o render é o sem flags; os detalhes sem flag não mudam nada")
    func noRender() async throws {
        let musica = try await MusicaSinteticaDeRender.criar(threads: 2)
        var d = DetalhesDeTeste()
        d.baixo = { _, a in a < 0 ? (-1, nil) : ((a + 5) % 12, 0.0) }  // a nota da análise é a quinta do segundo estimador
        let detalhes = try d.detalhes(para: musica.analise)
        for kit in [Kit.house, .funk] {
            let plano = planoDoBaixo(kit: kit)
            let semFlag = try await musica.impressao(plano)
            let comFlag = try await musica.impressao(plano, flags: flag, detalhes: detalhes)
            #expect(comFlag.flagsEfetivas == ["F-BAIXO-ROBUSTO"] && comFlag.avisos.isEmpty, "\(kit): \(comFlag.flagsEfetivas) \(comFlag.avisos)")
            #expect(semFlag.audio["baixo"] != nil && semFlag.audio["baixo"] != comFlag.audio["baixo"], "\(kit): a flag não mudou o baixo")
            #expect(semFlag.audio["master"] != comFlag.audio["master"], "\(kit): a flag não mudou o master")
            for bus in ["bateria", "harmonia", "chops", "sintes", "vocal", "fx"] where semFlag.audio[bus] != nil {
                #expect(semFlag.audio[bus] == comFlag.audio[bus], "\(kit): a flag mudou o bus \(bus), que ela não declara")
            }
            let semDetalhes = try await musica.impressao(plano, flags: flag)
            #expect(semDetalhes.flagsEfetivas.isEmpty && semDetalhes.avisos == ["Flag F-BAIXO-ROBUSTO ignorada: a análise não tem os detalhes."],
                    "\(kit): \(semDetalhes.flagsEfetivas) \(semDetalhes.avisos)")
            #expect(semDetalhes.audio == semFlag.audio, "\(kit): a flag desligada mudou o áudio")
            let soDetalhes = try await musica.impressao(plano, detalhes: detalhes)
            #expect(soDetalhes.audio == semFlag.audio && soDetalhes.json == semFlag.json, "\(kit): os detalhes sem a flag mudaram o render")
        }
    }

    @Test("os detalhes de outra análise desligam a flag com o aviso, e uma entrada do baixo mal formada é erro de entrada")
    func detalhesErrados() async throws {
        let musica = try await MusicaSinteticaDeRender.criar(threads: 2)
        let plano = planoDoBaixo(kit: .house)
        let (outra, _) = try analiseEPlano([7, 4, 9, 0, 7])
        let deOutra = try await musica.impressao(plano, flags: flag, detalhes: try DetalhesDeTeste().detalhes(para: outra))
        #expect(deOutra.flagsEfetivas.isEmpty && deOutra.avisos == ["Flag F-BAIXO-ROBUSTO ignorada: os detalhes são de outra análise."], "\(deOutra.avisos)")
        // a entrada do compasso 33 diz que a análise tem outra nota ali: os detalhes não são desta análise
        let texto = try DetalhesDeTeste().detalhes(para: musica.analise).texto
        guard case .objeto(var raiz) = try LeitorJSON.ler(texto), case .lista(var baixo)? = raiz["baixo"], case .objeto(var entrada) = baixo[33] else {
            Issue.record("os detalhes de teste não têm o baixo")
            return
        }
        entrada["analise"] = .inteiro(Int64((musica.analise.notasBaixo[33] + 1) % 12))
        baixo[33] = .objeto(entrada)
        raiz["baixo"] = .lista(baixo)
        let malFormados = try DetalhesDaAnalise(texto: EscritorJSON.escrever(.objeto(raiz), indentacao: nil))
        await #expect(throws: ErroDoMotor.self) { _ = try await musica.impressao(plano, flags: flag, detalhes: malFormados) }
    }
}

@Suite("F-BAIXO-ROBUSTO em S7 de Guess (tarefa 36.11)", .serialized,
       .enabled(if: MetricasDaTriagem.disponivel && FileManager.default.fileExists(atPath: Referencias.local("qualidade/linha-de-base-v1-2026-11-30/guess/detalhes.json").path)))
struct BaixoRobustoGuessTests {
    @Test("nos compassos de S7 de Guess em que a análise diz Sol e o pYIN do stem de baixo diz Dó, com confiança zero, o 808 do drop_2 toca Dó com a flag e Sol sem ela")
    func s7DeGuess() async throws {
        let motor = MotorNativo(threads: 1, cacheDeCompassosMB: 16)
        let job = try #require(MetricasDaTriagem.jobs.first { $0.chave == "guess" })
        let analise = try job.analise()
        let plano = try job.plano()
        let url = try EntradasDaTriagem.conferido("guess/detalhes.json", raiz: Referencias.local("qualidade/linha-de-base-v1-2026-11-30"))
        let detalhes = try DetalhesDaAnalise(texto: String(contentsOf: url, encoding: .utf8))
        #expect(detalhes.baixo.map(\.analise) == analise.notasBaixo, "os detalhes da linha de base não são da análise da triagem")
        let sem = notasDaFaixa(try await midi(motor, analise, plano), "Baixo")
        let com = notasDaFaixa(try await midi(motor, analise, plano, flags: flag, detalhes: detalhes), "Baixo")
        // o drop_2 é a 7ª seção do plano e começa depois de 44 compassos; seus 16 compassos vêm de S7, a partir do compasso 51 da análise
        let indice = try #require(plano.secoes.firstIndex { $0.nome == "drop_2" })
        let inicio = plano.secoes[..<indice].reduce(0) { $0 + $1.compassos }
        let fonte = try #require(analise.secoes.first { $0.id == "S7" })
        func notasDoCompasso(_ notas: [(tick: Int, nota: Int)], _ k: Int) -> Set<Int> {
            Set(notas.filter { $0.tick / 1920 == inicio + k }.map(\.nota))
        }
        var sol = 0
        for k in 0..<plano.secoes[indice].compassos {
            let origem = fonte.compassoInicio + k
            let b = detalhes.baixo[origem]
            let (s, c) = (notasDoCompasso(sem, k), notasDoCompasso(com, k))
            print("BAIXO-ROBUSTO Guess drop_2 compasso \(k) (S7, \(origem)): análise \(b.analise), pYIN \(b.alternativo), confiança \(b.confianca.map { String($0) } ?? "-"); sem a flag \(s.sorted()), com \(c.sorted())")
            guard b.analise == 7, b.alternativo == 0, let confianca = b.confianca, confianca < 0.5 else { continue }
            sol += 1
            #expect(s == [notaDoBaixo(7)], "compasso \(origem): sem a flag, \(s.sorted())")
            #expect(c == [notaDoBaixo(0)], "compasso \(origem): com a flag, \(c.sorted())")
        }
        #expect(sol == 10, "compassos de S7 com Sol na análise e Dó no pYIN: \(sol)")
        // fora do drop_2 e do drop_final (as seções de 808 que seguem o original), o baixo não muda
        #expect(sem.filter { $0.tick / 1920 < 20 } .map(\.nota) == com.filter { $0.tick / 1920 < 20 }.map(\.nota), "a intro e o verso mudaram")
    }
}
