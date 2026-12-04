import Foundation
import Testing
@testable import RemixCore

// Tarefa 43.1 (Requisitos 36.1 e 49.6): as flags aprovadas juntas. Com todas as flags aprovadas ligadas, os buses fora da união dos
// `busesAlterados` delas ficam iguais, bit a bit, aos do render sem flags, e a Propriedade 27 continua passando: a base sem flags de cada caso é
// conferida contra as impressões do render de antes da Q2 (`Tests/Impressoes/render-antes-da-q2.json`), nos casos que a 33.3 gravou.
// Em 04/12/2026 (R16) nenhuma flag está aprovada: as 14 do catálogo do motor estão `experimental`, porque os A/B da Q2 e da Q3 (34.3 a 36.16)
// são do usuário. Por isso, por decisão do condutor, a suíte tem duas partes. A primeira é o caso literal, as flags aprovadas do catálogo
// (`aprovada` ou `padrao_do_v2`) ligadas juntas, e fica vazia até o primeiro A/B aprovar uma flag. A segunda é o pior caso de qualquer conjunto
// que o A/B aprovar: para cada bus do render e o MIDI, todas as flags do catálogo que não o declaram, ligadas juntas, o maior conjunto que deixa
// esse bus fora da união. Os conjuntos saem do catálogo (`MotorNativo.catalogoDeFlags`), então uma flag nova ou um estado novo entra aqui sem
// editar o teste. A F-GRADE-LOCAL (`alteraAnalise`, fora da Propriedade 28) entra nos conjuntos: aprovada sozinha, ela pode ser combinada
// (Requisito 49.4). Com todas as flags juntas, a união cobre todos os buses, e o caso "todas juntas" da Propriedade 28 não tem bus a conferir.
// shortcut: o pior caso não roda cada subconjunto do catálogo (são 2^14); quando um A/B aprovar flags, a primeira parte roda o conjunto exato.

/// Os detalhes que pedem correção às flags harmônicas (os da Propriedade 28), com a grade travada e 20 ms adiantada em todo bloco: sem bloco
/// travado, a F-GRADE-LOCAL não muda a grade.
private func detalhesDaCombinacao(_ analise: Analise) throws -> DetalhesDaAnalise {
    var d = DetalhesDeTeste.quePedemCorrecao
    d.bloco = { _ in (8.0, 20.0) }
    return try d.detalhes(para: analise)
}

/// Os casos, pelo nome com que as impressões de antes da Q2 os gravaram: os três planos de teste mais curtos da paridade (os da Propriedade 28)
/// e os dois primeiros planos sorteados da Propriedade 27, com stems reais e mudos.
private func casos(_ musica: MusicaSinteticaDeRender) throws -> [(rotulo: String, plano: Plano, stems: StemsDoRender)] {
    var lista: [(rotulo: String, plano: Plano, stems: StemsDoRender)] = try ["completo_house", "completo_funk", "regras_funk"].map {
        ($0, try Plano(json: ResumoDoRenderDePython($0).plano), musica.stems)
    }
    let mudos = try musica.stemsSilenciosos()
    var sorteio = Sorteio(estado: 0x33_03)  // a mesma sequência de `SemFlagsTests.planosSorteados`
    for k in 0..<2 {
        let plano = musica.planoSorteado(&sorteio)
        lista.append(("plano sorteado \(k) com stems reais", plano, musica.stems))
        lista.append(("plano sorteado \(k) com stems mudos", plano, mudos))
    }
    return lista
}

private func midi(_ musica: MusicaSinteticaDeRender, _ plano: Plano, flags: Set<FlagDoMotor.ID> = [], detalhes: DetalhesDaAnalise? = nil) async throws -> Data {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("combinacao-\(UUID().uuidString)/arranjo.mid")
    defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
    try await musica.motor.exportarMIDI(analise: musica.analise, plano: plano, destino: url, flags: flags, detalhes: detalhes)
    return try Data(contentsOf: url)
}

/// Em cada caso, a base sem flags é a de antes da Q2, e cada conjunto, ligado junto, fica com todas as flags efetivas, deixa os buses fora da
/// união do que elas declaram iguais aos da base, bit a bit, não cria bus fora dela e, quando nenhuma declara "midi", deixa o MIDI igual byte a
/// byte. Um conjunto cuja união cobre todos os buses do render só passa pelo MIDI. Um conjunto que não muda nenhum bus em nenhum caso é erro:
/// os casos não o exercitariam, e a igualdade valeria à toa.
private func conferir(_ conjuntos: [[FlagDoMotor]]) async throws {
    let musica = try await MusicaSinteticaDeRender.criar(threads: 4)
    let detalhes = try detalhesDaCombinacao(musica.analise)
    let busesDoAudio = Set(todosOsBusesDoRender + ["master"])
    var exercitado = conjuntos.map { conjunto in busesDoAudio.isSubset(of: conjunto.reduce(into: Set<String>()) { $0.formUnion($1.busesAlterados) }) }
    for (rotulo, plano, stems) in try casos(musica) {
        let semFlags = try await musica.impressao(plano, stems: stems)
        let antes = try ImpressaoAntesDaQ2.caso(rotulo)
        #expect(semFlags.flagsEfetivas.isEmpty && semFlags.avisos.isEmpty, "\(rotulo): \(semFlags.flagsEfetivas), \(semFlags.avisos)")
        #expect(semFlags.audio == antes.audio, "\(rotulo): a base sem flags não é o render de antes da Q2 (Propriedade 27)")
        var midiSemFlags: Data?
        for (indice, conjunto) in conjuntos.enumerated() {
            let ids = conjunto.map(\.id)
            let uniao = conjunto.reduce(into: Set<String>()) { $0.formUnion($1.busesAlterados) }
            let onde = "\(rotulo), \(ids)"
            if !busesDoAudio.isSubset(of: uniao) {
                let r = try await musica.impressao(plano, stems: stems, flags: Set(ids), detalhes: detalhes)
                if r.audio != semFlags.audio { exercitado[indice] = true }
                #expect(r.flagsEfetivas == ids, "\(onde): efetivas \(r.flagsEfetivas), avisos \(r.avisos)")
                for (bus, impressao) in semFlags.audio where !uniao.contains(bus) {
                    #expect(r.audio[bus] == impressao, "\(onde): mudou o bus \(bus), que nenhuma flag do conjunto declara (a união: \(uniao.sorted()))")
                }
                for bus in Set(r.audio.keys).subtracting(semFlags.audio.keys) where !uniao.contains(bus) {
                    Issue.record("\(onde): criou o bus \(bus), que nenhuma flag do conjunto declara")
                }
            }
            if !uniao.contains("midi") {
                if midiSemFlags == nil { midiSemFlags = try await midi(musica, plano) }
                let comFlags = try await midi(musica, plano, flags: Set(ids), detalhes: detalhes)
                #expect(comFlags == midiSemFlags, "\(onde): o MIDI mudou, e nenhuma flag do conjunto declara \"midi\"")
            }
        }
    }
    for (indice, conjunto) in conjuntos.enumerated() where !exercitado[indice] {
        Issue.record("\(conjunto.map(\.id)): o conjunto não mudou nenhum bus em nenhum caso, então os casos não o exercitam")
    }
}

@Suite("As flags aprovadas juntas (tarefa 43.1)", .serialized)
struct CombinacaoDeFlagsTests {
    @Test("as flags aprovadas do catálogo (aprovada ou padrão do v2), ligadas juntas, deixam iguais ao render sem flags, bit a bit, os buses fora da união dos que elas declaram, e o MIDI quando nenhuma o declara; a base sem flags é o render de antes da Q2")
    func aprovadasJuntas() async throws {
        let aprovadas = try MotorNativo.catalogoDeFlags().filter { $0.estado != .experimental }
        print("COMBINAÇÃO, aprovadas: \(aprovadas.count) flag(s): \(aprovadas.map(\.id))")
        guard !aprovadas.isEmpty else { return }  // até o primeiro A/B aprovar uma flag (34.3 a 36.16), o conjunto é vazio
        try await conferir([aprovadas])
    }

    @Test("o pior caso de qualquer conjunto aprovado: para cada bus do render e o MIDI, todas as flags do catálogo que não o declaram, ligadas juntas, deixam iguais ao render sem flags, bit a bit, os buses fora da união dos que elas declaram; a base sem flags é o render de antes da Q2")
    func piorCaso() async throws {
        let catalogo = try MotorNativo.catalogoDeFlags()
        let todos = todosOsBusesDoRender + ["midi"]
        var conjuntos: [[FlagDoMotor]] = []
        for bus in todos {
            let conjunto = catalogo.filter { !$0.busesAlterados.contains(bus) }
            if !conjunto.isEmpty && !conjuntos.contains(where: { $0.map(\.id) == conjunto.map(\.id) }) { conjuntos.append(conjunto) }
        }
        for conjunto in conjuntos {
            let uniao = conjunto.reduce(into: Set<String>()) { $0.formUnion($1.busesAlterados) }
            print("COMBINAÇÃO, pior caso: \(conjunto.count) flag(s) \(conjunto.map(\.id)); fora da união: \(Set(todos).subtracting(uniao).sorted())")
        }
        guard !conjuntos.isEmpty else { return }  // catálogo vazio: não há render com flag para comparar
        try await conferir(conjuntos)
    }
}
