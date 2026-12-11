import AVFoundation
import Foundation
import Testing
@testable import RemixCore

/// A página da GUI web do Python (`remixer/web_ui.html`), copiada para `.stems/referencias/gui/` com o SHA-256 no `manifesto.json` da pasta (achado B3
/// da revisão do fecho da R5): a 28.1 apaga `remixer/` e a cópia fica. Só leitura.
private enum PaginaDaGUI {
    static let pasta = Referencias.locais.appendingPathComponent("gui", isDirectory: true)
    static let arquivo = pasta.appendingPathComponent("web_ui.html")

    struct Alterada: Error, CustomStringConvertible {
        let esperado: String, lido: String
        var description: String { "\(PaginaDaGUI.arquivo.path): SHA-256 \(lido), o manifesto de gui/ diz \(esperado)" }
    }

    /// O texto da página, conferido pelo SHA-256 do manifesto. Sem a cópia, sem o manifesto ou com outro hash, lança erro e o teste reprova.
    static func conferida() throws -> String {
        let manifesto = try JSONSerialization.jsonObject(with: Data(contentsOf: pasta.appendingPathComponent("manifesto.json"))) as? [String: Any]
        let esperado = (manifesto?["arquivos"] as? [String: [String: Any]])?["web_ui.html"]?["sha256"] as? String ?? "(fora do manifesto)"
        let lido = GerenciadorDePesos.sha256(de: arquivo) ?? "(arquivo ausente)"
        guard lido == esperado else { throw Alterada(esperado: esperado, lido: lido) }
        return try String(contentsOf: arquivo, encoding: .utf8)
    }
}

@Suite("Lógica das telas do estúdio (tarefas 22.2 a 22.5)")
struct EstudioTests {
    @Test("os 6 chips da Direção têm os textos, os estilos e os BPM da GUI web, na mesma ordem")
    func chips() throws {
        #expect(ChipDeDirecao.todos.map(\.rotulo) == ["Brazilian Bass", "Piano House", "Big Room", "Funk de Baile", "UK Garage", "Deep House"])
        #expect(ChipDeDirecao.todos.map(\.estilo) == ["brazilian_bass", "piano_house", "big_room", "funk", "garage", "house"])
        #expect(ChipDeDirecao.todos.map(\.bpm) == [124, 124, 128, 120, 130, 122])
        #expect(Set(ChipDeDirecao.todos.map(\.estilo)) == Set(PlanejadorPorRegras.estilos))
        var opcoes = OpcoesDoJob()
        ChipDeDirecao.todos[3].aplicar(em: &opcoes)
        #expect(opcoes.estilo == "funk" && opcoes.bpmAlvo == 120 && opcoes.pedido.hasPrefix("Funk de baile a 120 BPM"))
    }

    // Com `.stems/referencias/` (as referências locais) e sem a cópia da página, reprova; num clone sem `.stems/referencias/`, não roda, como as
    // outras suítes de referências locais.
    @Test("os 6 chips são os botões da GUI web, lidos da cópia de remixer/web_ui.html em .stems/referencias/gui/ conferida pelo SHA-256; sem a cópia, reprova",
          .enabled(if: Referencias.locaisDisponiveis))
    func chipsDaGUI() throws {
        let html = try PaginaDaGUI.conferida()
        let padrao = try Regex(#"<button class="chip" type="button" data-estilo="([^"]+)" data-bpm="(\d+)" data-prompt="([^"]+)">([^<]+)</button>"#)
        let daGUI = html.matches(of: padrao).map { m in
            ChipDeDirecao(rotulo: String(m.output[4].substring ?? ""), estilo: String(m.output[1].substring ?? ""),
                          bpm: Double(String(m.output[2].substring ?? "")) ?? 0, pedido: String(m.output[3].substring ?? ""))
        }
        #expect(daGUI.count == 6)
        #expect(daGUI == ChipDeDirecao.todos)
    }

    @Test("o editor do plano: JSON malformado diz motivo, linha e coluna; reprovado lista os erros; aprovado devolve o plano e os avisos")
    func editorDoPlano() throws {
        let analise = try AnalisesDeReferencia.carregar("sintetica")
        let stems: Set<String> = ["vocals", "drums", "bass", "other"]
        guard case .jsonInvalido(let mensagem, let linha, let coluna) = EditorDoPlano.verificar("{\n  \"bpm\": 124,\n  \"secoes\": [}\n", analise: analise, stems: stems) else {
            Issue.record("devia ser JSON inválido"); return
        }
        #expect(linha == 3 && coluna == 14)
        #expect(mensagem == "JSON do plano inválido: Expecting value (linha 3, coluna 14)")

        guard case .reprovado(let erros) = EditorDoPlano.verificar(#"{"bpm": 124, "secoes": []}"#, analise: analise, stems: stems) else {
            Issue.record("devia ser reprovado"); return
        }
        #expect(erros == validarPlano(["bpm": 124, "secoes": []], analise: analise, stems: stems).erros && !erros.isEmpty)

        guard case .objeto(let fixture) = try LeitorJSON.ler(try Referencias.texto("render/sintetica/regras_house.json")), let plano = fixture["plano"] else {
            Issue.record("fixture"); return
        }
        let compacto = EscritorJSON.escrever(plano, indentacao: nil)
        guard case .aprovado(let lido, let avisos) = EditorDoPlano.verificar(compacto, analise: analise, stems: stems) else {
            Issue.record("devia ser aprovado"); return
        }
        #expect(lido == plano)
        #expect(avisos == validarPlano(plano, analise: analise, stems: stems).avisos)
        #expect(try EditorDoPlano.formatar(compacto) == EscritorJSON.escrever(plano, indentacao: 2))
    }

    @Test("stems prontos: sem vocals.wav dá a mensagem do Python; com ele, os stems presentes")
    func stemsProntos() throws {
        let pasta = FileManager.default.temporaryDirectory.appendingPathComponent("prontos-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: pasta, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: pasta) }
        try Data("x".utf8).write(to: pasta.appendingPathComponent("drums.wav"))
        #expect(throws: ErroDeStemsProntos(pasta: pasta)) { try StemsProntos.verificar(pasta) }
        #expect(ErroDeStemsProntos(pasta: pasta).localizedDescription == "Falta \(pasta.path)/vocals.wav (drums.wav é opcional)")
        try Data("x".utf8).write(to: pasta.appendingPathComponent("vocals.wav"))
        try Data("x".utf8).write(to: pasta.appendingPathComponent("leiame.txt"))
        #expect(try StemsProntos.verificar(pasta) == ["vocals", "drums"])
    }

    @Test("a forma de onda é o pico absoluto de cada coluna, somando os canais pelo maior")
    func formaDeOnda() throws {
        let audio = try AudioNativo.construir(canais: 2, amostras: 1000, taxa: 44100) { canal, b in
            for i in b.indices { b[i] = canal == 0 ? (i < 500 ? 0.25 : -0.5) : (i == 999 ? 0.75 : 0) }
        }
        #expect(FormaDeOnda.picos(audio, colunas: 4) == [0.25, 0.25, 0.5, 0.75])
        #expect(FormaDeOnda.picos(audio, colunas: 0).isEmpty)
        #expect(FormaDeOnda.picos(audio, colunas: 2000).count == 1000, "mais colunas do que amostras")
    }

    @Test("as opções do job vão para o projeto.json e voltam iguais; um projeto antigo abre com os padrões da GUI")
    func opcoesNoProjeto() {
        var opcoes = OpcoesDoJob()
        opcoes.planejador = .gemini
        opcoes.modelo = "gemini-3.8-flash"
        opcoes.nivel = .low
        opcoes.estilo = "garage"
        opcoes.bpmAlvo = 130
        opcoes.pedido = "UK garage"
        opcoes.promptExtra = "mais swing"
        opcoes.secoes = "2,3"
        opcoes.revisar = true
        opcoes.exportarMIDI = false
        opcoes.exportarStems = true
        opcoes.exportarAtmos = true
        opcoes.recalcularAnalise = true
        opcoes.separador = .stemsProntos
        #expect(OpcoesDoJob(opcoes.paraProjeto) == opcoes)
        var padrao = OpcoesDoJob(OpcoesDoProjeto())
        padrao.modelo = nil
        padrao.nivel = nil
        #expect(padrao == OpcoesDoJob())
        // o Atmos (48.8): gravado só quando ligado, para os projeto.json antigos continuarem iguais; sem a chave, desligado
        let codificador = JSONEncoder()
        codificador.outputFormatting = .sortedKeys
        let desligado = String(decoding: try! codificador.encode(OpcoesDoJob().paraProjeto), as: UTF8.self)
        #expect(!desligado.contains("exportar_atmos"))
        #expect(String(decoding: try! codificador.encode(opcoes.paraProjeto), as: UTF8.self).contains("\"exportar_atmos\":true"))
        let antigo = try! JSONDecoder().decode(OpcoesDoProjeto.self, from: Data(desligado.utf8))
        #expect(antigo.exportarAtmos == nil && !OpcoesDoJob(antigo).exportarAtmos)
    }

    @Test("o relatorio.json e o render.json gravados voltam como a crítica e os marcos que as telas mostram")
    func relatorioEMarcosGravados() throws {
        guard case .objeto(let fixture) = try LeitorJSON.ler(try Referencias.texto("render/sintetica/regras_house.json")),
              let critica = fixture["critica"], let marcos = fixture["marcos"] else { Issue.record("fixture"); return }
        let relatorio = try RelatorioCritica(json: critica)
        #expect(relatorio.paraDict() == critica)
        #expect(relatorio.resumoTexto() == fixture["critica_resumo_texto"]?.texto)
        let lidos = MarcoDoRemix.lista(renderJSON: .objeto(ObjetoJSON([("marcos", marcos)])))
        #expect(lidos.map(\.nome) == ["intro", "build", "drop", "break", "build", "drop", "outro"])
        #expect(lidos.first?.vocal == "nenhum" && lidos.first?.inicioS == 0)
        #expect(throws: ErroDeModelo.self) { try RelatorioCritica(json: ["lufs_alvo": -10]) }
    }

    @MainActor
    @Test("o player troca entre o remix e o original mantendo a posição")
    func player() async throws {
        let pasta = FileManager.default.temporaryDirectory.appendingPathComponent("player-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: pasta, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: pasta) }
        let motor = MotorNativo(threads: 1, cacheDeCompassosMB: 16)
        let curto = try AudioNativo.construir(canais: 2, amostras: 44100 * 2, taxa: 44100) { _, b in for i in b.indices { b[i] = Float(i % 100) / 400 } }
        let longo = try AudioNativo.construir(canais: 2, amostras: 44100 * 3, taxa: 44100) { _, b in for i in b.indices { b[i] = Float(i % 70) / 400 } }
        try await motor.gravarWAV(curto, em: pasta.appendingPathComponent("remix.wav"), bits: 16)
        try await motor.gravarWAV(longo, em: pasta.appendingPathComponent("original.wav"), bits: 16)

        let player = PlayerDoEstudio()
        try player.carregar(remix: pasta.appendingPathComponent("remix.wav"), original: pasta.appendingPathComponent("original.wav"))
        #expect(player.faixa == .remix && abs(player.duracao - 2) < 0.01)
        player.posicao = 1.25
        player.alternar(para: .original)
        #expect(player.faixa == .original && abs(player.posicao - 1.25) < 0.01 && abs(player.duracao - 3) < 0.01)
        player.posicao = 2.75
        player.alternar(para: .remix)
        #expect(abs(player.posicao - 2) < 0.01, "a posição passou do fim do remix")
    }
}
