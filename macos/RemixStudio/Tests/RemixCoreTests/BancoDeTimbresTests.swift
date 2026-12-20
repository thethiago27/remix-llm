import Foundation
import Testing
@testable import RemixCore

@Suite("Banco de Timbres Híbrido (descoberta, prioridade e compatibilidade)")
struct BancoDeTimbresTests {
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

    @Test("PreferenciaDeTimbres persiste em AjustesDaQualidade com fallback retrocompatível")
    func preferenciaRetrocompativel() throws {
        // JSON antigo sem o campo `timbres` deve abrir como `.automatico`.
        let antigo = Data(#"{"store": false}"#.utf8)
        let lido = try JSONDecoder().decode(AjustesDaQualidade.self, from: antigo)
        #expect(lido.timbres == .automatico)

        // Default de OpcoesDoJob continua sendo `.sintese` para não quebrar testes existentes.
        #expect(OpcoesDoJob().timbres == .sintese)

        // `aplicar(em:)` copia a preferência global para o job.
        var opcoes = OpcoesDoJob()
        var ajustes = AjustesDaQualidade()
        ajustes.timbres = PreferenciaDeTimbres(modo: .bancoLivre, caminhoLogicCustomizado: "/Volumes/Ext/Logic.bundle")
        ajustes.aplicar(em: &opcoes)
        #expect(opcoes.timbres.modo == .bancoLivre)
        #expect(opcoes.timbres.caminhoLogicCustomizado == "/Volumes/Ext/Logic.bundle")
    }

    @Test("IndiceLogicPro mapeia kits eletrônicos, exclui Warbly Keys de piano e deixa rock cair no fallback")
    func indiceLogicSimulado() throws {
        let raiz = try criarPastaTemporaria("logic-sim")
        defer { try? FileManager.default.removeItem(at: raiz) }

        let kitDir = raiz.appendingPathComponent("Samples/Drums & Percussion/Electronic Drums/Lunar Bump Kit", isDirectory: true)
        try gravarWAVSimples(kitDir.appendingPathComponent("Kick 1 - Lunar Bump.wav"))
        try gravarWAVSimples(kitDir.appendingPathComponent("Clap 1 - Lunar Bump.wav"))
        try gravarWAVSimples(kitDir.appendingPathComponent("Hi-Hat 1 - Lunar Bump.wav"))
        try gravarWAVSimples(kitDir.appendingPathComponent("Hi-Hat Open - Lunar Bump.wav"))
        try gravarWAVSimples(kitDir.appendingPathComponent("Perc - Lunar Bump.wav"))

        let exsKeys = raiz.appendingPathComponent("Plug-In Settings/Sampler/Synthesizer/Keyboard", isDirectory: true)
        try FileManager.default.createDirectory(at: exsKeys, withIntermediateDirectories: true)
        try Data("fake".utf8).write(to: exsKeys.appendingPathComponent("Warbly Keys.exs"))

        let exsPad = raiz.appendingPathComponent("Plug-In Settings/Sampler/Synthesizer/Pad", isDirectory: true)
        try FileManager.default.createDirectory(at: exsPad, withIntermediateDirectories: true)
        try Data("fake".utf8).write(to: exsPad.appendingPathComponent("Floating Flugels.exs"))

        let exsSlap = raiz.appendingPathComponent("Plug-In Settings/Sampler/Synthesizer/Bass", isDirectory: true)
        try FileManager.default.createDirectory(at: exsSlap, withIntermediateDirectories: true)
        try Data("fake".utf8).write(to: exsSlap.appendingPathComponent("Snappy Bass.exs"))

        let indice = try #require(IndiceLogicPro.indexar(raiz: raiz))
        #expect(indice.kitsBateria.count == 1)

        let house = try #require(indice.kit(para: "house"))
        #expect(house.kick?.lastPathComponent == "Kick 1 - Lunar Bump.wav")
        #expect(house.hat?.lastPathComponent == "Hi-Hat 1 - Lunar Bump.wav") // não Open!
        #expect(indice.kit(para: "rock") == nil) // só há kit eletrônico

        #expect(indice.instrumentoEXS(para: "piano") == nil) // Warbly Keys excluído
        #expect(indice.instrumentoEXS(para: "pad")?.nome == "Floating Flugels")
        #expect(indice.instrumentoEXS(para: "slap")?.nome == "Snappy Bass")
        #expect(indice.instrumentoEXS(para: "808") == nil) // síntese dedicada preservada
        #expect(indice.instrumentoEXS(para: "acid") == nil)
        #expect(indice.instrumentoEXS(para: "supersaw") == nil)
    }

    @Test("ResolvedorDeTimbres respeita prioridade automatico > bancoLivre > sintese")
    func prioridadeResolucao() throws {
        let raizLogic = try criarPastaTemporaria("logic-prio")
        let raizLivre = try criarPastaTemporaria("livre-prio")
        defer {
            try? FileManager.default.removeItem(at: raizLogic)
            try? FileManager.default.removeItem(at: raizLivre)
        }

        let exsDir = raizLogic.appendingPathComponent("Plug-In Settings/Sampler/Synthesizer/Pad", isDirectory: true)
        try FileManager.default.createDirectory(at: exsDir, withIntermediateDirectories: true)
        try Data("fake".utf8).write(to: exsDir.appendingPathComponent("Warm Pad.exs"))

        let wavLivre = raizLivre.appendingPathComponent("kits/house/kick.wav")
        try gravarWAVSimples(wavLivre)

        let indice = IndiceLogicPro.indexar(raiz: raizLogic)
        let banco = BancoLivre(pastaBase: raizLivre, pastasExtrasSoundFonts: [])

        let auto = ResolvedorDeTimbres(modo: .automatico, indiceLogic: indice, bancoLivre: banco)
        let candPad = auto.candidatosDeInstrumento(para: "pad")
        #expect(candPad.first?.fonte == .logic("Warm Pad"))
        #expect(candPad.contains { if case .bancoLivre = $0.fonte { true } else { false } })

        let livre = ResolvedorDeTimbres(modo: .bancoLivre, indiceLogic: indice, bancoLivre: banco)
        #expect(livre.candidatosDeInstrumento(para: "pad").allSatisfy { if case .bancoLivre = $0.fonte { true } else { false } })
        #expect(livre.candidatosDeBateria(kit: "house", slot: "kick").first?.fonte == .bancoLivre("house"))

        let sintese = ResolvedorDeTimbres(modo: .sintese, indiceLogic: indice, bancoLivre: banco)
        #expect(sintese.candidatosDeInstrumento(para: "pad").isEmpty)
        #expect(sintese.candidatosDeBateria(kit: "house", slot: "kick").isEmpty)
    }

    @Test("SessaoDeSonsDoJob preserva samples do projeto por slot inclusive em modo sintese e sem flag")
    func precedenciaSamplesDoProjeto() throws {
        let pasta = try criarPastaTemporaria("proj-samples")
        defer { try? FileManager.default.removeItem(at: pasta) }

        let kickProjeto = try AudioNativo.construir(canais: 1, amostras: 512, taxa: 44100) { _, buf in
            for i in 0..<512 { buf[i] = 0.7 }
        }
        let vocal = try AudioNativo.construir(canais: 2, amostras: 1024, taxa: 44100) { _, buf in buf.initialize(repeating: 0) }
        let base = StemsDoRender(vocal: vocal, samples: [kickProjeto, nil, nil, nil])
        let analise = try Analise(json: [
            "bpm": 120.0,
            "tonalidade": ["tonica": 0, "modo": "maior"],
            "inicios_compasso": [0.0, 2.0, 4.0],
            "secoes": [["id": "S1", "rotulo": "a", "compasso_inicio": 0, "compassos": 2, "energia": 0.6, "vocal": 0.5]],
            "duracao": 4.0,
        ])
        let plano = Plano(bpm: 120, secoes: [SecaoDoPlano(nome: "drop", compassos: 2)])

        // Em modo sintese, o kick do projeto permanece e não há sintetizador externo.
        let sessaoSintese = SessaoDeSonsDoJob(preferencia: .sintese)
        let (aposSintese, _) = try sessaoSintese.aplicar(em: base, plano: plano, analise: analise)
        #expect(aposSintese.samples[0] === kickProjeto)
        #expect(aposSintese.samples[1] == nil)
        #expect(aposSintese.sintetizadorExterno == nil)

        // Sem flag F-SONS-DO-CATALOGO, preserva só os samples do projeto sem loops e sem sampler.
        let sessaoSemFlag = SessaoDeSonsDoJob(preferencia: .automatico, flagAtiva: false)
        let (aposSemFlag, _) = try sessaoSemFlag.aplicar(em: base, plano: plano, analise: analise)
        #expect(aposSemFlag.samples[0] === kickProjeto)
        #expect(aposSemFlag.samples[1] == nil)
        #expect(aposSemFlag.sintetizadorExterno == nil)
        #expect(aposSemFlag.loops.isEmpty)

        // Em modo bancoLivre com kit no retrato, o kick do projeto vence e os outros slots vêm do kit.
        let banco = BancoLivre(pastaBase: pasta, pastasExtrasSoundFonts: [])
        let wavSnare = pasta.appendingPathComponent("kits/house/clap.wav")
        try gravarWAVSimples(wavSnare)
        let kitRec = RecursoDeSom(
            id: "kit:banco-livre/house",
            tipo: .kit,
            fonte: .bancoLivre,
            fonteID: "banco-livre",
            raiz: pasta,
            caminhoRelativo: "kits/house",
            nome: "House Kit",
            genero: "house",
            slotsDeBateria: ["kick": "kits/house/clap.wav", "clap": "kits/house/clap.wav"]
        )
        let retrato = RetratoDoCatalogo(recursos: [kitRec])
        let sessaoLivre = SessaoDeSonsDoJob(retrato: retrato, preferencia: .bancoLivre, flagAtiva: true, bancoLivre: banco)
        let (aposLivre, _) = try sessaoLivre.aplicar(em: base, plano: plano, analise: analise)
        #expect(aposLivre.samples[0] === kickProjeto)
        #expect(aposLivre.samples[1] != nil)
        #expect(aposLivre.sintetizadorExterno != nil)
        let proc = aposLivre.sintetizadorExterno?.procedenciaAtual() ?? [:]
        #expect(proc["kick"] == .projeto("kick.wav"))
    }

    @Test("decodificarSample lê WAV real para AudioNativo 44100 Hz e rejeita arquivo corrompido")
    func decodificacaoSample() throws {
        let pasta = try criarPastaTemporaria("dec-sample")
        defer { try? FileManager.default.removeItem(at: pasta) }

        let wav = pasta.appendingPathComponent("ok.wav")
        try gravarWAVSimples(wav, amostras: 4410, taxa: 48000)
        let audio = try #require(ResolvedorDeTimbres.decodificarSample(wav))
        #expect(audio.taxa == 44100.0)
        #expect(audio.canais == 1)
        #expect(audio.amostras > 3500)

        let ruim = pasta.appendingPathComponent("ruim.wav")
        try Data("isto nao e audio".utf8).write(to: ruim)
        #expect(ResolvedorDeTimbres.decodificarSample(ruim) == nil)
    }
}
