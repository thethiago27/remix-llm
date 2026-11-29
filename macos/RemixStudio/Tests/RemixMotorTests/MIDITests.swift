import Foundation
import Testing
@testable import RemixCore

// Tarefa 15.9, Property 9: MIDI. Os bytes iguais aos do `midi.exportar_midi` do Python para cada plano de referência (`midi/sintetica/*.mid`, tarefa 2.7)
// e, para todo plano, um SMF formato 1 bem formado: chunks com o tamanho certo, VLQ que decodifica para o valor codificado, todo Note On com um
// Note Off depois (ou no mesmo tick, com o Off antes do On) e a bateria só no canal 10.

private enum Planos {
    static let repositorio = Referencias.versionadas.deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()

    /// O plano que gerou cada `.mid` versionado: os 8 planos de teste vêm do resumo do render; os de `exemplos/` e o da GUI, do disco.
    static func plano(paraMidi nome: String) throws -> JSONValor? {
        if nome.hasPrefix("exemplos_") {
            let arquivo = String(nome.dropFirst("exemplos_".count))
            return try lerJSON(repositorio.appendingPathComponent("exemplos/\(arquivo).json"))
        }
        if nome.hasPrefix("gui_") {
            let job = String(nome.dropFirst("gui_".count))
            let url = repositorio.appendingPathComponent(".stems/gui/jobs/\(job)/plano.json")
            return FileManager.default.fileExists(atPath: url.path) ? try lerJSON(url) : nil
        }
        return try ResumoDoRenderDePython(nome).plano
    }

    static func lerJSON(_ url: URL) throws -> JSONValor { try LeitorJSON.ler(String(contentsOf: url, encoding: .utf8)) }

    static func analiseSintetica() throws -> Analise {
        try Analise(json: lerJSON(Referencias.versionada("analise/sintetica-completa/analise.json")))
    }
}

/// O SMF decodificado só no que a propriedade precisa.
private struct ArquivoMIDI {
    struct Evento { var tick: Int; var status: UInt8; var dados: [UInt8] }
    var formato = 0, divisao = 0
    var faixas: [(nome: String, eventos: [Evento])] = []
}

private struct ErroDeMIDI: Error, CustomStringConvertible { let description: String }

private func lerVLQ(_ b: [UInt8], _ i: inout Int) throws -> Int {
    var valor = 0
    var quantidade = 0
    while true {
        guard i < b.count, quantidade < 4 else { throw ErroDeMIDI(description: "VLQ truncada") }
        let byte = b[i]
        i += 1
        quantidade += 1
        valor = (valor << 7) | Int(byte & 0x7F)
        if byte & 0x80 == 0 { return valor }
    }
}

private func codificarVLQ(_ valor: Int) -> [UInt8] {
    var v = valor
    var grupos = [UInt8(v & 0x7F)]
    v >>= 7
    while v != 0 {
        grupos.append(UInt8((v & 0x7F) | 0x80))
        v >>= 7
    }
    return grupos.reversed()
}

private func decodificar(_ dados: Data) throws -> ArquivoMIDI {
    let b = [UInt8](dados)
    func u32(_ i: Int) -> Int { (Int(b[i]) << 24) | (Int(b[i + 1]) << 16) | (Int(b[i + 2]) << 8) | Int(b[i + 3]) }
    func u16(_ i: Int) -> Int { (Int(b[i]) << 8) | Int(b[i + 1]) }
    guard b.count >= 14, Array(b[0..<4]) == Array("MThd".utf8), u32(4) == 6 else { throw ErroDeMIDI(description: "cabeçalho inválido") }
    var arquivo = ArquivoMIDI()
    arquivo.formato = u16(8)
    let nFaixas = u16(10)
    arquivo.divisao = u16(12)
    var posicao = 14
    for _ in 0..<nFaixas {
        guard posicao + 8 <= b.count, Array(b[posicao..<(posicao + 4)]) == Array("MTrk".utf8) else { throw ErroDeMIDI(description: "faixa sem MTrk") }
        let tamanho = u32(posicao + 4)
        let inicio = posicao + 8, fim = inicio + tamanho
        guard fim <= b.count else { throw ErroDeMIDI(description: "o tamanho da faixa passa do arquivo") }
        var i = inicio, tick = 0, nome = ""
        var eventos: [ArquivoMIDI.Evento] = []
        var terminou = false
        while i < fim {
            let inicioDoDelta = i
            let delta = try lerVLQ(b, &i)
            guard codificarVLQ(delta) == Array(b[inicioDoDelta..<i]) else { throw ErroDeMIDI(description: "VLQ não canônica") }
            tick += delta
            let status = b[i]
            i += 1
            if status == 0xFF {
                let tipo = b[i]
                i += 1
                let tamanhoMeta = try lerVLQ(b, &i)
                let corpo = Array(b[i..<(i + tamanhoMeta)])
                i += tamanhoMeta
                if tipo == 0x03 && nome.isEmpty { nome = String(decoding: corpo, as: UTF8.self) }
                if tipo == 0x2F { terminou = true }
                eventos.append(.init(tick: tick, status: 0xFF, dados: [tipo] + corpo))
            } else {
                let n = (status & 0xF0) == 0xC0 ? 1 : 2
                eventos.append(.init(tick: tick, status: status, dados: Array(b[i..<(i + n)])))
                i += n
            }
        }
        guard i == fim, terminou else { throw ErroDeMIDI(description: "a faixa não fecha em End of Track no tamanho declarado") }
        arquivo.faixas.append((nome, eventos))
        posicao = fim
    }
    guard posicao == b.count else { throw ErroDeMIDI(description: "bytes sobrando depois da última faixa") }
    return arquivo
}

private func conferirBemFormado(_ dados: Data, _ rotulo: String) throws {
    let arquivo = try decodificar(dados)
    #expect(arquivo.formato == 1 && arquivo.divisao == 480, "\(rotulo): formato 1 e 480 ticks por semínima")
    for faixa in arquivo.faixas {
        var abertas: [UInt16: Int] = [:]  // (canal, nota) -> notas abertas
        var ultimoTick = -1
        var viuOnNoTick = false
        for e in faixa.eventos {
            if e.tick != ultimoTick { ultimoTick = e.tick; viuOnNoTick = false }
            let tipo = e.status & 0xF0, canal = e.status & 0x0F
            guard tipo == 0x90 || tipo == 0x80 else { continue }
            let chave = UInt16(canal) << 8 | UInt16(e.dados[0])
            if tipo == 0x90 && e.dados[1] > 0 {
                abertas[chave, default: 0] += 1
                viuOnNoTick = true
            } else {
                #expect(!viuOnNoTick, "\(rotulo)/\(faixa.nome): Note Off depois de um Note On no mesmo tick")
                abertas[chave, default: 0] -= 1
                #expect(abertas[chave]! >= 0, "\(rotulo)/\(faixa.nome): Note Off sem Note On antes")
            }
            #expect((canal == 9) == (faixa.nome == "Bateria"), "\(rotulo)/\(faixa.nome): só a bateria usa o canal 10")
        }
        #expect(abertas.values.allSatisfy { $0 == 0 }, "\(rotulo)/\(faixa.nome): Note On sem Note Off")
    }
}

private func exportar(_ plano: Plano, _ analise: Analise, via motor: MotorNativo) async throws -> Data {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("midi-\(UUID().uuidString)/arranjo.mid")  // a pasta nem existe ainda
    defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
    try await motor.exportarMIDI(analise: analise, plano: plano, destino: url)
    return try Data(contentsOf: url)
}

@Suite("Exportação MIDI (Property 9)")
struct MIDITests {
    @Test("os bytes são os do exportar_midi do Python em cada plano de referência da música sintética")
    func bytesIguaisAoPython() async throws {
        let motor = MotorNativo(threads: 2, cacheDeCompassosMB: 16)
        let analise = try Planos.analiseSintetica()
        let pasta = Referencias.versionada("midi/sintetica")
        let arquivos = try FileManager.default.contentsOfDirectory(atPath: pasta.path).filter { $0.hasSuffix("__sintetica.mid") || !$0.contains("__") }.sorted()
        #expect(arquivos.count >= 8)
        var comparados = 0
        for arquivo in arquivos {
            let nome = arquivo.replacingOccurrences(of: "__sintetica.mid", with: "").replacingOccurrences(of: ".mid", with: "")
            guard let json = try Planos.plano(paraMidi: nome) else { continue }  // o plano da GUI só existe na máquina de quem rodou os jobs
            let obtido = try await exportar(Plano(json: json), analise, via: motor)
            let esperado = try Data(contentsOf: pasta.appendingPathComponent(arquivo))
            #expect(obtido == esperado, "\(arquivo): \(obtido.count) bytes contra \(esperado.count)")
            comparados += 1
        }
        #expect(comparados >= 8)
    }

    @Test("todo plano, com swing, transposição e andamento variados, dá um SMF formato 1 bem formado com a bateria no canal 10")
    func bemFormado() async throws {
        let motor = MotorNativo(threads: 2, cacheDeCompassosMB: 16)
        let analise = try Planos.analiseSintetica()
        for nome in ResumoDoRenderDePython.nomes {
            let base = try Plano(json: ResumoDoRenderDePython(nome).plano)
            for (swing, transpor, bpm) in [(0.0, 0, 124.0), (0.1, -3, 90.0), (0.5, 5, 174.0), (0.25, 11, 63.5)] {
                var plano = base
                plano.swing = swing
                plano.transporSemitons = transpor
                plano.bpm = bpm
                try conferirBemFormado(try await exportar(plano, analise, via: motor), "\(nome) swing \(swing) transp. \(transpor)")
            }
        }
    }

    @Test("a pasta de destino é criada, o temporário some e um destino impossível vira erro de arquivo")
    func gravacao() async throws {
        let motor = MotorNativo(threads: 1, cacheDeCompassosMB: 16)
        let analise = try Planos.analiseSintetica()
        let plano = try Plano(json: ResumoDoRenderDePython("completo_house").plano)
        let pasta = FileManager.default.temporaryDirectory.appendingPathComponent("midi-gravacao-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: pasta) }
        let destino = pasta.appendingPathComponent("a/b/arranjo.mid")
        try await motor.exportarMIDI(analise: analise, plano: plano, destino: destino)
        #expect(try Data(contentsOf: destino).prefix(4) == Data("MThd".utf8))
        #expect(!FileManager.default.fileExists(atPath: destino.path + ".tmp"))

        // o pai é um arquivo, não uma pasta
        let impossivel = destino.appendingPathComponent("filho.mid")
        await #expect(throws: ErroDoMotor.self) { try await motor.exportarMIDI(analise: analise, plano: plano, destino: impossivel) }
        #expect(!FileManager.default.fileExists(atPath: impossivel.path + ".tmp"))
    }
}
