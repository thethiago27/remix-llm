import Foundation
import Testing
@testable import RemixCore

/// Uma biblioteca do Logic de mentira: um patch de kit que aponta para um WAV gerado aqui. Nada da Apple entra nos testes.
private struct BibliotecaDeTeste {
    let raiz: URL
    var pecas: URL { raiz.appendingPathComponent(LeitorDePatch.pastaDasPecas, isDirectory: true) }

    init() throws {
        raiz = FileManager.default.temporaryDirectory.appendingPathComponent("logic-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: raiz, withIntermediateDirectories: true)
    }

    func apagar() { try? FileManager.default.removeItem(at: raiz) }

    @discardableResult
    func patch(_ caminho: String, _ dados: Data) throws -> URL {
        let pasta = pecas.appendingPathComponent(caminho, isDirectory: true)
        try FileManager.default.createDirectory(at: pasta, withIntermediateDirectories: true)
        try dados.write(to: pasta.appendingPathComponent(LeitorDePatch.nomeDoArquivo))
        return pasta
    }

    /// WAV mono de 16 bits: `silencio` quadros zerados e depois um seno.
    func amostra(_ nome: String, silencio: Int, seno: Int, freq: Double = 441) throws {
        let url = raiz.appendingPathComponent("Samples/Teste/\(nome)")
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        var d = Data()
        func u32(_ v: Int) { withUnsafeBytes(of: UInt32(v).littleEndian) { d.append(contentsOf: $0) } }
        func u16(_ v: Int) { withUnsafeBytes(of: UInt16(v).littleEndian) { d.append(contentsOf: $0) } }
        let bytes = (silencio + seno) * 2
        d.append(contentsOf: Array("RIFF".utf8)); u32(36 + bytes); d.append(contentsOf: Array("WAVEfmt ".utf8))
        u32(16); u16(1); u16(1); u32(44100); u32(88200); u16(2); u16(16)
        d.append(contentsOf: Array("data".utf8)); u32(bytes)
        for i in 0..<(silencio + seno) {
            let v = i < silencio ? 0 : sin(2 * .pi * freq * Double(i - silencio) / 44100) * 16000
            withUnsafeBytes(of: Int16(v).littleEndian) { d.append(contentsOf: $0) }
        }
        try d.write(to: url)
    }
}

private enum Cst {
    static func bloco(_ magia: String, _ corpo: [UInt8]) -> [UInt8] {
        var c = [UInt8](repeating: 0, count: 36)
        c.replaceSubrange(0..<4, with: Array(magia.utf8))
        por(&c, 28, u32: corpo.count)
        return c + corpo
    }

    static func por(_ b: inout [UInt8], _ i: Int, u32 v: Int) {
        for k in 0..<4 { b[i + k] = UInt8((v >> (8 * k)) & 0xFF) }
    }

    static func plugin(_ nome: String, _ resto: [UInt8] = []) -> [UInt8] {
        var c = [UInt8](repeating: 0, count: 200)
        c[119] = 2
        c.replaceSubrange(120..<120 + nome.utf8.count, with: Array(nome.utf8))
        return bloco("UCuA", c + resto)
    }

    static func registro(tipo: UInt8, nome: String, tamanho: Int) -> [UInt8] {
        var r = [UInt8](repeating: 0, count: tamanho)
        r[3] = tipo
        r.replaceSubrange(16..<20, with: Array("TBOS".utf8))
        r.replaceSubrange(20..<20 + nome.utf8.count, with: Array(nome.utf8))
        return r
    }

    static func zona(_ nome: String, inicio: Int, fim: Int, cents: Int8, volume: Int8, amostra: Int) -> [UInt8] {
        var z = registro(tipo: 1, nome: nome, tamanho: 200)
        z[86] = UInt8(bitPattern: cents)
        z[88] = UInt8(bitPattern: volume)
        por(&z, 96, u32: inicio); por(&z, 100, u32: fim); por(&z, 176, u32: amostra)
        return z
    }

    static func amostra(_ arquivo: String) -> [UInt8] {
        var a = registro(tipo: 3, nome: arquivo, tamanho: 700)
        let pasta = "/Library/Application Support/com.apple.musicapps.content/Samples/Teste/"
        a.replaceSubrange(164..<164 + pasta.utf8.count, with: Array(pasta.utf8))
        a.replaceSubrange(420..<420 + arquivo.utf8.count, with: Array(arquivo.utf8))
        return a
    }

    static func patch(arquivo: String = "kick.wav", inicio: Int = 1000, fim: Int = 5410, cents: Int8 = 0, volume: Int8 = -6, extra: [UInt8] = []) -> Data {
        let sampler = zona("Classic Zone", inicio: 0, fim: 10, cents: 0, volume: 0, amostra: 0)
            + zona("OneShot Zone", inicio: inicio, fim: fim, cents: cents, volume: volume, amostra: 1)
            + amostra("outra.wav") + amostra(arquivo)
        return Data(bloco("OCuA", [1, 2, 3]) + bloco("OCuA", [4]) + plugin("Q-Sampler", sampler) + extra + bloco("UCuA", [0]))
    }
}

@Suite("Batidas avulsas dos patches do Logic", .serialized)
struct BatidasDoLogicTests {
    private func analise() throws -> Analise {
        try Analise(json: [
            "bpm": 120.0, "tonalidade": ["tonica": 0, "modo": "maior"],
            "inicios_compasso": .lista((0...8).map { .real(Double($0) * 2) }),
            "secoes": [["id": "S1", "rotulo": "a", "compasso_inicio": 0, "compassos": 8, "energia": 0.7, "vocal": 0.6]],
            "duracao": 16.0, "notas_baixo": .lista((0..<8).map { _ in .inteiro(0) }), "acordes": .lista((0..<8).map { _ in .lista([0, "maior"]) }),
        ])
    }

    private func retrato(_ b: BibliotecaDeTeste) throws -> RetratoDoCatalogo {
        let config = FontesDeSons.ConfiguracaoDeFontes(raizesAppleLoops: [], raizesDePatches: [b.pecas], fontesLigadas: [.patchesDoLogic])
        let brutos = try FontesDeSons.descobrirArquivos(config: config).flatMap { try FontesDeSons.lerRecursos(de: $0) }
        return RetratoDoCatalogo(recursos: brutos.map { $0.comID("batida:logic/" + $0.caminhoRelativo) })
    }

    // MARK: Leitor

    @Test("lê a zona OneShot: amostra, trecho, afinação e volume")
    func leZona() throws {
        let p = try LeitorDePatch(dados: Cst.patch(cents: -35, volume: -7))
        #expect(p.amostraRelativa == "Samples/Teste/kick.wav")
        #expect(p.trecho == 1000..<5410)
        #expect(p.semitons == -0.35)
        #expect(p.volumeDB == -7)
    }

    @Test("recusa arquivo cortado, magia errada, efeito e outro instrumento")
    func recusas() {
        let bom = Cst.patch()
        for corte in [0, 3, 40, 300, bom.count - 1] {
            #expect(throws: LeitorDePatch.Erro.formatoInvalido) { try LeitorDePatch(dados: bom.prefix(corte)) }
        }
        #expect(throws: LeitorDePatch.Erro.formatoInvalido) { try LeitorDePatch(dados: Data("nada disso aqui, só texto comprido".utf8 + [0, 0, 0, 0])) }
        #expect(throws: LeitorDePatch.Erro.naoSuportado) { try LeitorDePatch(dados: Cst.patch(extra: Cst.plugin("Compressor"))) }
        #expect(throws: LeitorDePatch.Erro.naoSuportado) { try LeitorDePatch(dados: Data(Cst.bloco("OCuA", []) + Cst.plugin("Alchemy"))) }
        #expect(throws: LeitorDePatch.Erro.naoSuportado) { try LeitorDePatch(dados: Cst.patch(inicio: 10, fim: 10)) }
        // o nome do arquivo não sai da pasta de amostras
        #expect(throws: LeitorDePatch.Erro.naoSuportado) { try LeitorDePatch(dados: Cst.patch(arquivo: "../../x.wav")) }
    }

    @Test("decodifica só o trecho, e a afinação muda a duração como num sampler")
    func decodifica() throws {
        let b = try BibliotecaDeTeste(); defer { b.apagar() }
        try b.amostra("kick.wav", silencio: 1000, seno: 8000)
        let reto = try #require(LeitorDePatch.decodificar(patch: b.patch("01 Kicks/A - T.patch", Cst.patch())))
        #expect(reto.canais == 2)
        #expect(abs(reto.amostras - 4410) <= 2)
        let x = reto.copiarCanal(0)
        #expect(abs((x.prefix(200).max() ?? 0) - 0.488) < 0.02, "o trecho começa depois do silêncio")
        #expect(abs(x.last ?? 1) < 0.01, "o corte termina em zero")
        let agudo = try #require(LeitorDePatch.decodificar(patch: b.patch("01 Kicks/B - T.patch", Cst.patch(cents: 100))))
        #expect(abs(Double(agudo.amostras) - 4410 / pow(2, 1.0 / 12)) < 40)
    }

    // MARK: Catálogo e busca

    @Test("a fonte indexa só os patches prontos, com peça, kit e volume")
    func indexa() throws {
        let b = try BibliotecaDeTeste(); defer { b.apagar() }
        try b.amostra("kick.wav", silencio: 0, seno: 8000)
        try b.patch("01 Kicks/Kick 1 - Teste.patch", Cst.patch())
        try b.patch("09 FX/Hit - Teste.patch", Cst.patch())
        try b.patch("02 Snares/Sem amostra - Teste.patch", Cst.patch(arquivo: "falta.wav"))
        try b.patch("02 Snares/Com efeito - Teste.patch", Cst.patch(extra: Cst.plugin("Compressor")))
        let r = try retrato(b)
        #expect(Set(r.recursos.map(\.nome)) == ["Kick 1 - Teste", "Hit - Teste"])
        let kick = try #require(r.recursos.first { $0.nome == "Kick 1 - Teste" })
        #expect(kick.tipo == .batida)
        #expect(kick.subcategoria == "Kick" && kick.pacote == "Teste" && kick.papelPadrao == .bateria)
        #expect(kick.ganhoCalibracaoDB == -6)
    }

    @Test("a busca separa loops de batidas")
    func buscaPorTipo() throws {
        let b = try BibliotecaDeTeste(); defer { b.apagar() }
        try b.amostra("kick.wav", silencio: 0, seno: 8000)
        try b.patch("01 Kicks/Kick 1 - Teste.patch", Cst.patch())
        let r = try retrato(b)
        #expect(RanqueadorDeSons.buscar(ConsultaDeSons(bpmAlvo: 120), no: r).isEmpty)
        let achados = RanqueadorDeSons.buscar(ConsultaDeSons(tipo: .batida, papel: .bateria, tags: ["Kick"], bpmAlvo: 120), no: r)
        #expect(achados.count == 1)
        let json = FerramentasV2.resultadoDeSomJSON(try #require(achados.first), detalhado: true, secoes: [])
        for campo in ["pacote", "categoria", "subcategoria", "genero", "descritores", "fonte", "papeis_permitidos"] {
            #expect(json.objeto?[campo] != nil, "\(campo)")
        }
        #expect(json.objeto?["pacote"] == "Teste" && json.objeto?["subcategoria"] == "Kick")
        let texto = EscritorJSON.escrever(json)
        #expect(!texto.contains(b.raiz.path) && !texto.contains("bpm_original"))
    }

    @Test("uma preferência gravada antes das batidas ganha a fonte nova; desligada depois, continua desligada")
    func preferencia() throws {
        let antiga = try JSONDecoder().decode(PreferenciaDeSons.self, from: Data(#"{"fontes_ligadas":["appleLoops"]}"#.utf8))
        #expect(antiga.fontesLigadas.contains(.patchesDoLogic))
        #expect(!antiga.fontesLigadas.contains(.pastaDoUsuario))
        var nova = antiga
        nova.fontesLigadas.remove(.patchesDoLogic)
        let relida = try JSONDecoder().decode(PreferenciaDeSons.self, from: JSONEncoder().encode(nova))
        #expect(relida.fontesLigadas == nova.fontesLigadas)
    }

    private static let temBiblioteca = FontesDeSons.raizesDePatches(customizada: nil).contains { FileManager.default.fileExists(atPath: $0.path) }

    @Test("na biblioteca instalada, todo patch de kit é lido ou recusado sem erro de formato, e as batidas decodificam", .enabled(if: temBiblioteca))
    func bibliotecaReal() throws {
        let config = FontesDeSons.ConfiguracaoDeFontes(fontesLigadas: [.patchesDoLogic])
        let brutos = try FontesDeSons.descobrirArquivos(config: config).flatMap { try FontesDeSons.lerRecursos(de: $0) }
        print("BATIDAS \(brutos.count): \(Dictionary(grouping: brutos, by: \.subcategoria).mapValues(\.count))")
        #expect(!brutos.isEmpty)
        for i in stride(from: 0, to: brutos.count, by: max(1, brutos.count / 40)) {
            let url = brutos[i].raiz.appendingPathComponent(brutos[i].caminhoRelativo)
            let audio = try #require(LeitorDePatch.decodificar(patch: url), "\(brutos[i].nome)")
            #expect((audio.copiarCanal(0).map(abs).max() ?? 0) > 0.001, "\(brutos[i].nome)")
        }
    }

    // MARK: Validação

    private func erros(_ batidas: JSONValor, compassos: Int64 = 8) -> [String] {
        let secao = ObjetoJSON([("compassos", .inteiro(compassos))])
        return CampoDoFormato2.batidas.validar(batidas, secao, "seção 1")
    }

    @Test("o limite de uso deixa impacto e virada e barra a bateria programada")
    func limites() {
        #expect(erros([["id": "a", "compasso": 1], ["id": "b", "compasso": 8, "tempo": 4.5, "volume": 0.8]]).isEmpty)
        #expect(erros(.lista((1...3).map { ["id": "a", "compasso": .inteiro($0)] })).contains { $0.contains("no máximo 2 compasso(s)") })
        #expect(erros([["id": "a", "compasso": 1], ["id": "a", "compasso": 2]], compassos: 2).contains { $0.contains("no máximo 1 compasso(s)") })
        #expect(erros(.lista((0..<9).map { ["id": "a", "compasso": 1, "tempo": .real(1 + Double($0) * 0.25)] })).contains { $0.contains("no máximo 8") })
        #expect(erros([["id": "a", "compasso": 9]]).contains { $0.contains(".compasso") })
        #expect(erros([["id": "a", "compasso": 1, "tempo": 5]]).contains { $0.contains(".tempo") })
        #expect(erros([["id": "a", "compasso": 1], ["id": "a", "compasso": 1, "tempo": 1.0]]).contains { $0.contains("já toca") })
        #expect(erros([["id": "a", "compasso": 1, "papel": "bateria"]]).contains { $0.contains("só aceita") })
    }

    // MARK: Render

    @Test("a sessão do job resolve a batida e o motor a toca uma vez, no compasso e tempo, com o volume do patch")
    func ponta() async throws {
        let b = try BibliotecaDeTeste(); defer { b.apagar() }
        try b.amostra("kick.wav", silencio: 1000, seno: 8000)
        try b.patch("01 Kicks/Kick 1 - Teste.patch", Cst.patch())
        let r = try retrato(b)
        let id = try #require(r.recursos.first?.id)
        let plano = try Plano(json: ["bpm": 120.0, "kit": "house", "secoes": [
            ["nome": "drop", "fonte": "S1", "compassos": 4, "vocal": "nenhum", "batidas": [["id": .texto(id), "compasso": 2, "tempo": 3, "volume": 0.5]]],
        ]])
        #expect(try Plano(json: plano.paraDict()).secoes[0].batidas == plano.secoes[0].batidas)
        let analise = try analise()
        let vocal = try AudioNativo.construir(canais: 2, amostras: 16 * 44100, taxa: 44100) { _, buf in buf.initialize(repeating: 0) }
        let sessao = SessaoDeSonsDoJob(retrato: r, flagAtiva: true)
        let (stems, trava) = try sessao.aplicar(em: StemsDoRender(vocal: vocal), plano: plano, analise: analise)
        #expect(stems.loops.map(\.compassos) == [0])
        #expect(trava.item(id: id)?.tipo == .batida && trava.item(id: id)?.sha256.isEmpty == false)

        let render = try await MotorNativo(threads: 1, cacheDeCompassosMB: 32).renderizar(
            analise: analise, plano: plano, stems: stems, opcoes: OpcoesDeRender(buses: ["bateria"], flags: [LimitesDoPlano.flagDosSons]))
        let x = try #require(render.buses["bateria"]).copiarCanal(0)
        // compasso 2, tempo 3 a 120 BPM: 2 s + 1 s
        let inicio = 3 * 44100
        func pico(_ faixa: Range<Int>) -> Float { x[faixa].map(abs).max() ?? 0 }
        #expect(pico(0..<inicio - 50) < 1e-4)
        #expect(pico(inicio..<inicio + 4410) > 0.02)
        #expect(pico(inicio + 4410 + 4410..<x.count) < 1e-3, "toca uma vez só")
    }
}
