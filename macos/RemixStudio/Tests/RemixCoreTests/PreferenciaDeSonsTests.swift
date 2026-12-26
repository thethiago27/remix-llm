import Foundation
import Testing
@testable import RemixCore

@Suite("Preferência e decodificação dos loops")
struct PreferenciaDeSonsTests {
    private func criarPastaTemporaria(_ prefixo: String) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(prefixo)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func gravarWAVSimples(_ url: URL, amostras: Int = 2048, taxa: Int = 44100) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        var dados = Data(capacity: 44 + amostras * 2)
        func u32(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { dados.append(contentsOf: $0) } }
        func u16(_ v: UInt16) { withUnsafeBytes(of: v.littleEndian) { dados.append(contentsOf: $0) } }
        let bytes = UInt32(amostras * 2)
        dados.append(contentsOf: Array("RIFF".utf8)); u32(36 + bytes); dados.append(contentsOf: Array("WAVE".utf8))
        dados.append(contentsOf: Array("fmt ".utf8)); u32(16); u16(1); u16(1); u32(UInt32(taxa)); u32(UInt32(taxa * 2))
        u16(2); u16(16)
        dados.append(contentsOf: Array("data".utf8)); u32(bytes)
        for i in 0..<amostras {
            let env = Float(max(0, 1.0 - Double(i) / Double(amostras)))
            let sample = Int16((sin(2.0 * .pi * 110.0 * Double(i) / Double(taxa)) * 0.6 * Double(env) * 32767.0).rounded())
            withUnsafeBytes(of: sample.littleEndian) { dados.append(contentsOf: $0) }
        }
        try dados.write(to: url)
    }

    @Test("PreferenciaDeSons persiste em AjustesDaQualidade e chega ao job; o JSON antigo sem o campo abre no padrão")
    func preferenciaRetrocompativel() throws {
        let lido = try JSONDecoder().decode(AjustesDaQualidade.self, from: Data(#"{"store": false}"#.utf8))
        #expect(lido.timbres == .padrao && OpcoesDoJob().timbres == .padrao)

        var opcoes = OpcoesDoJob()
        var ajustes = AjustesDaQualidade()
        ajustes.timbres = PreferenciaDeSons(caminhoLogicCustomizado: "/Volumes/Ext/Logic.bundle")
        ajustes.aplicar(em: &opcoes)
        #expect(opcoes.timbres.caminhoLogicCustomizado == "/Volumes/Ext/Logic.bundle")
        #expect(try JSONDecoder().decode(PreferenciaDeSons.self, from: JSONEncoder().encode(ajustes.timbres)) == ajustes.timbres)
    }

    @Test("um ajuste salvo com o modo e as fontes de instrumentos, que saíram, abre com a fonte de loops que tinha e a de batidas, nova")
    func fontesQueSairam() throws {
        let salvo = Data(#"{"modo": "sintese", "fontes_ligadas": ["logic", "bancoLivre", "appleLoops"], "pastas_do_usuario": ["/loops"]}"#.utf8)
        let lido = try JSONDecoder().decode(PreferenciaDeSons.self, from: salvo)
        #expect(lido.fontesLigadas == [.appleLoops, .patchesDoLogic] && lido.pastasDoUsuario == ["/loops"])
    }

    @Test("DecodificadorDeLoops lê WAV real para AudioNativo 44100 Hz e rejeita arquivo corrompido")
    func decodificacaoSample() throws {
        let pasta = try criarPastaTemporaria("dec-sample")
        defer { try? FileManager.default.removeItem(at: pasta) }

        let wav = pasta.appendingPathComponent("ok.wav")
        try gravarWAVSimples(wav, amostras: 4410, taxa: 48000)
        let audio = try #require(DecodificadorDeLoops.decodificar(wav))
        #expect(audio.taxa == 44100.0)
        #expect(audio.canais == 1)
        #expect(audio.amostras > 3500)

        let ruim = pasta.appendingPathComponent("ruim.wav")
        try Data("isto nao e audio".utf8).write(to: ruim)
        #expect(DecodificadorDeLoops.decodificar(ruim) == nil)
    }
}
