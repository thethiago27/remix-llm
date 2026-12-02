import Foundation
import Testing
@testable import RemixCore

// Tarefa 1.3 do editor de remix (Requisitos 3.1, 3.2, 3.3, 3.4, 3.5 e 3.7): as faixas por bus vêm do `lufs_por_bus` do `metricas-v2.json` do
// Render de Referência, com o quase silêncio abaixo de -45 LUFS (R1-M2), ou da estimativa pelo plano; e o Render de Referência é o último render
// com `secoes` vazio cujo `remix.wav` existe no disco, de qualquer perfil e com quaisquer flags (R1-M1).

private func documentoDoFunk() throws -> DocumentoDoPlano {
    DocumentoDoPlano(texto: try String(contentsOf: Referencias.repositorio.appendingPathComponent("exemplos/plano_funk.json"), encoding: .utf8))
}

/// Uma entrada de `secoes` do metricas-v2.json de teste: o nome, os compassos e o `lufs_por_bus`, com as chaves na ordem dada.
private struct SecaoDeMetricasDeTeste {
    let nome: String
    let compassos: Int
    let lufs: [(bus: String, valor: JSONValor)]
}

private func metricasV2(_ secoes: [SecaoDeMetricasDeTeste]) throws -> MetricasV2 {
    let lista: [JSONValor] = secoes.map { secao in
        .objeto(ObjetoJSON([
            ("nome", .texto(secao.nome)), ("compassos", .inteiro(Int64(secao.compassos))), ("inicio_s", 0.0),
            ("lufs_por_bus", .objeto(ObjetoJSON(secao.lufs.map { ($0.bus, $0.valor) }))),
        ]))
    }
    return try MetricasV2(texto: EscritorJSON.escrever(["versao": 1, "global": .objeto(ObjetoJSON()), "secoes": .lista(lista)], indentacao: 2))
}

/// As seções do plano_funk.json com o mesmo LUFS em todos os buses que soam nele.
private func secoesDoFunk(lufs: Double = -14) -> [SecaoDeMetricasDeTeste] {
    [("intro", 8), ("verso", 16), ("breque", 4), ("drop", 16), ("respiro", 8), ("breque", 4), ("drop", 16), ("outro", 8)].map { nome, compassos in
        SecaoDeMetricasDeTeste(nome: nome, compassos: compassos, lufs: ["bateria", "baixo", "harmonia", "vocal", "fx"].map { (bus: $0, valor: JSONValor.real(lufs)) })
    }
}

private func pastaTemporaria() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appending(path: "editor-referencia-\(UUID().uuidString)", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

@Suite("FaixasDosBuses e RenderDeReferencia: as faixas da timeline e o render que elas mostram (tarefa 1.3 do editor)")
struct EditorFaixasTests {
    // MARK: FaixasDosBuses.doRender

    @Test("doRender lê o lufs_por_bus de cada seção na ordem de Pipeline.buses; null, valor que não é número e abaixo de -45 LUFS são silêncio")
    func doRender() throws {
        let medidas = try metricasV2([
            SecaoDeMetricasDeTeste(nome: "intro", compassos: 8, lufs: [("vocal", -14.0), ("fx", .nulo), ("harmonia", -20.0), ("bateria", -12.0), ("baixo", .nulo),
                                                            ("desconhecido", -10.0)]),
            SecaoDeMetricasDeTeste(nome: "verso", compassos: 16, lufs: [("vocal", -13.0), ("fx", -60.0), ("harmonia", -19.5), ("bateria", -11.0), ("baixo", -15.0)]),
            SecaoDeMetricasDeTeste(nome: "breque", compassos: 4, lufs: [("vocal", -16.0), ("fx", -21.0), ("harmonia", -52.2), ("bateria", -13.0), ("baixo", -45.0)]),
            SecaoDeMetricasDeTeste(nome: "drop", compassos: 16, lufs: [("vocal", -12.0), ("harmonia", -18.0), ("bateria", -10.0), ("baixo", -14)]),
            SecaoDeMetricasDeTeste(nome: "respiro", compassos: 8, lufs: [("vocal", -15.0), ("fx", "x"), ("harmonia", -22.0), ("bateria", -30.0), ("baixo", -45.0001)]),
            SecaoDeMetricasDeTeste(nome: "breque", compassos: 4, lufs: [("vocal", -16.5), ("fx", -20.5), ("harmonia", -58.0), ("bateria", -13.5), ("baixo", .nulo)]),
            SecaoDeMetricasDeTeste(nome: "drop", compassos: 16, lufs: [("vocal", -12.5), ("fx", .real(-.infinity)), ("harmonia", -18.5), ("bateria", -10.5),
                                                            ("baixo", -14.5)]),
            SecaoDeMetricasDeTeste(nome: "outro", compassos: 8, lufs: [("vocal", -58.3), ("fx", .nulo), ("harmonia", -21.0), ("bateria", -12.5), ("baixo", -16.0)]),
        ])
        let faixas = try #require(FaixasDosBuses.doRender(medidas, documento: try documentoDoFunk()))

        #expect(FaixasDosBuses.ordem == ["bateria", "baixo", "harmonia", "chops", "sintes", "vocal", "fx"])
        #expect(FaixasDosBuses.limiarDeSilencio == -45)
        #expect(faixas.map(\.bus) == ["bateria", "baixo", "harmonia", "vocal", "fx"])
        #expect(faixas.allSatisfy { $0.medida })
        let porBus = Dictionary(uniqueKeysWithValues: faixas.map { ($0.bus, $0.secoes) })
        #expect(porBus["bateria"] == [.lufs(-12), .lufs(-11), .lufs(-13), .lufs(-10), .lufs(-30), .lufs(-13.5), .lufs(-10.5), .lufs(-12.5)])
        #expect(porBus["baixo"] == [.silencio, .lufs(-15), .lufs(-45), .lufs(-14), .silencio, .silencio, .lufs(-14.5), .lufs(-16)])
        #expect(porBus["harmonia"] == [.lufs(-20), .lufs(-19.5), .silencio, .lufs(-18), .lufs(-22), .silencio, .lufs(-18.5), .lufs(-21)])
        #expect(porBus["vocal"] == [.lufs(-14), .lufs(-13), .lufs(-16), .lufs(-12), .lufs(-15), .lufs(-16.5), .lufs(-12.5), .silencio])
        #expect(porBus["fx"] == [.silencio, .silencio, .lufs(-21), .silencio, .silencio, .lufs(-20.5), .silencio, .silencio],
                "fx ausente na seção, texto e -Infinity também são silêncio")
    }

    @Test("doRender dá nil quando as seções não batem com as do documento: mesmo nome com outros compassos, outro nome, outra ordem ou outra conta")
    func secoesQueNaoBatem() throws {
        let documento = try documentoDoFunk()
        #expect(FaixasDosBuses.doRender(try metricasV2(secoesDoFunk()), documento: documento)?.count == 5, "as mesmas seções batem")

        var outrosCompassos = secoesDoFunk()
        outrosCompassos[1] = SecaoDeMetricasDeTeste(nome: "verso", compassos: 8, lufs: outrosCompassos[1].lufs)
        var outroNome = secoesDoFunk()
        outroNome[1] = SecaoDeMetricasDeTeste(nome: "versinho", compassos: 16, lufs: outroNome[1].lufs)
        var outraOrdem = secoesDoFunk()
        outraOrdem.swapAt(2, 3)
        let umaAMenos = Array(secoesDoFunk().dropLast())
        let umaAMais = secoesDoFunk() + [SecaoDeMetricasDeTeste(nome: "fim", compassos: 4, lufs: [])]
        for secoes in [outrosCompassos, outroNome, outraOrdem, umaAMenos, umaAMais, []] {
            #expect(FaixasDosBuses.doRender(try metricasV2(secoes), documento: documento) == nil, "\(secoes.map { "\($0.nome) \($0.compassos)" })")
        }

        let texto = try String(contentsOf: Referencias.repositorio.appendingPathComponent("exemplos/plano_funk.json"), encoding: .utf8)
        let semOutro = DocumentoDoPlano(texto: texto.replacingOccurrences(of: #""nome": "outro", "compassos": 8"#, with: #""nome": "outro", "compassos": "8""#))
        #expect(semOutro.secoes.count == 7 && semOutro.erro != nil)
        #expect(FaixasDosBuses.doRender(try metricasV2(secoesDoFunk()), documento: semOutro) == nil, "a seção que não entrou no documento não bate")
    }

    // MARK: FaixasDosBuses.peloPlano

    @Test("peloPlano com plano_funk.json: bateria, baixo, harmonia, vocal e fx soam; chops e sintes não aparecem; fx só nos breques; vocal mudo no outro")
    func peloPlanoDoFunk() throws {
        let faixas = FaixasDosBuses.peloPlano(try documentoDoFunk())

        #expect(faixas.map(\.bus) == ["bateria", "baixo", "harmonia", "vocal", "fx"])
        #expect(faixas.allSatisfy { !$0.medida })
        let porBus = Dictionary(uniqueKeysWithValues: faixas.map { ($0.bus, $0.secoes) })
        let (s, n) = (PresencaNaSecao.peloPlano(true), PresencaNaSecao.peloPlano(false))
        #expect(porBus["bateria"] == [s, s, s, s, s, s, s, s])
        #expect(porBus["baixo"] == [n, s, n, s, s, n, s, s])
        #expect(porBus["harmonia"] == [s, s, n, s, s, n, s, s])
        #expect(porBus["vocal"] == [s, s, s, s, s, s, s, n])
        #expect(porBus["fx"] == [n, n, s, n, n, s, n, n])
    }

    @Test("peloPlano segue o motor: x ou o nos padrões, bateria_original, virada, rolo_de_caixa, baixo, chops, sintes, harmonia, vocal e riser, sirene ou impacto")
    func peloPlanoRegras() {
        let texto = #"""
        {"bpm": 120, "secoes": [
          {"nome": "a", "compassos": 4, "kick": "x...............", "vocal": "nenhum"},
          {"nome": "b", "compassos": 4, "kick": "................", "hat": "", "bateria_original": true, "vocal": "loop"},
          {"nome": "c", "compassos": 4, "fx": ["virada", "impacto"], "baixo": {"padrao": "o..............."}},
          {"nome": "d", "compassos": 4, "fx": ["rolo_de_caixa", "filtro_abrindo", "reverb_no_vocal"], "baixo": {"padrao": "................"},
           "chops": {"padrao": "x..............."}, "vocal": "stutter"},
          {"nome": "e", "compassos": 4, "baixo": null, "chops": {"padrao": ""}, "sintes": [{"instrumento": "piano", "padrao": "x..............."}],
           "harmonia_original": true},
          {"nome": "f", "compassos": 4, "sintes": [{"instrumento": "pluck", "padrao": ""}], "harmonia_original": false, "fx": "riser"}
        ]}
        """#
        let documento = DocumentoDoPlano(texto: texto)
        #expect(documento.erro == nil && documento.secoes.count == 6)
        let faixas = FaixasDosBuses.peloPlano(documento)

        #expect(faixas.map(\.bus) == FaixasDosBuses.ordem)
        let porBus = Dictionary(uniqueKeysWithValues: faixas.map { ($0.bus, $0.secoes) })
        let (s, n) = (PresencaNaSecao.peloPlano(true), PresencaNaSecao.peloPlano(false))
        #expect(porBus["bateria"] == [s, s, s, s, n, n])
        #expect(porBus["baixo"] == [n, n, s, n, n, n])
        #expect(porBus["harmonia"] == [n, n, n, n, s, n])
        #expect(porBus["chops"] == [n, n, n, s, n, n])
        #expect(porBus["sintes"] == [n, n, n, n, s, n])
        #expect(porBus["vocal"] == [n, s, n, s, n, n])
        #expect(porBus["fx"] == [n, n, s, n, n, n])
    }

    @Test("peloPlano sem seções não tem faixa")
    func peloPlanoSemSecoes() {
        #expect(FaixasDosBuses.peloPlano(DocumentoDoPlano(texto: #"{"bpm": 120, "secoes": []}"#)).isEmpty)
        #expect(FaixasDosBuses.peloPlano(DocumentoDoPlano(texto: "{")).isEmpty)
        let soBateria = FaixasDosBuses.peloPlano(DocumentoDoPlano(texto: #"{"secoes": [{"nome": "a", "compassos": 4, "hat": "x.x."}]}"#))
        #expect(soBateria == [FaixaDeBus(bus: "bateria", secoes: [.peloPlano(true)], medida: false)])
    }

    // MARK: RenderDeReferencia

    @Test("o Render de Referência é o último com secoes vazio cujo remix.wav existe; preview, render sem o arquivo e render só listado não contam; perfil e flags não importam")
    func renderDeReferencia() throws {
        let raiz = try pastaTemporaria()
        defer { try? FileManager.default.removeItem(at: raiz) }
        func render(_ job: String, secoes: String = "", perfil: String = "v2", flags: [String] = [], comArquivo: Bool, comPasta: Bool = true) throws -> RenderDoProjeto {
            let pasta = raiz.appending(path: "renders/\(job)", directoryHint: .isDirectory)
            if comPasta { try FileManager.default.createDirectory(at: pasta, withIntermediateDirectories: true) }
            if comArquivo { try Data([0x52, 0x49, 0x46, 0x46]).write(to: pasta.appendingPathComponent("remix.wav")) }
            return RenderDoProjeto(job: job, pasta: "renders/\(job)", versaoDoPlano: 1, secoes: secoes, arquivos: ["remix.wav"], perfil: perfil, flagsEfetivas: flags)
        }
        let existe: (RenderDoProjeto) -> Bool = {
            FileManager.default.fileExists(atPath: raiz.appendingPathComponent($0.pasta).appendingPathComponent("remix.wav").path)
        }
        let doPython = try render("a1", perfil: "python", comArquivo: true)
        let comFlags = try render("a2", flags: ["F-TESTE"], comArquivo: true)
        let renders = [
            doPython,
            comFlags,
            try render("a3", secoes: "3", comArquivo: true),
            try render("a4", comArquivo: false),
            try render("a5", comArquivo: false, comPasta: false),
        ]

        #expect(RenderDeReferencia.escolher(renders, existe: existe) == comFlags)
        try FileManager.default.removeItem(at: raiz.appending(path: "renders/a2/remix.wav"))
        #expect(RenderDeReferencia.escolher(renders, existe: existe) == doPython, "o importado do Python também conta")
        try FileManager.default.removeItem(at: raiz.appending(path: "renders/a1/remix.wav"))
        #expect(RenderDeReferencia.escolher(renders, existe: existe) == nil, "só sobraram o preview e os renders sem o arquivo")
        #expect(RenderDeReferencia.escolher([], existe: existe) == nil)
    }
}
