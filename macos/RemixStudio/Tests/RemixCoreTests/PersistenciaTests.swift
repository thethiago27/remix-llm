import Foundation
import PropertyBased
import Synchronization
import Testing
@testable import RemixCore

// Tarefas 11.7 e 11.10: modelo de projeto (Modelo 5), repositório atômico, validação de caminhos e Property 25.

private func pastaTemporariaPersistencia() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appending(path: "remix-proj-\(UUID().uuidString)", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

// MARK: - Geradores determinísticos para Property 25

private func gerarTexto(_ g: inout GeradorAleatorio, alfabeto: [Character], minimo: Int, maximo: Int) -> String {
    let tamanho = minimo + g.inteiro(maximo - minimo + 1)
    return String((0..<tamanho).map { _ in g.escolher(alfabeto) })
}

private func gerarProjetoAleatorio(semente: UInt64) -> Projeto {
    var g = GeradorAleatorio(semente: semente)
    let alfaTexto = Array("abcXYZ0123456789_- áéíóúç")
    let alfaId = Array("abcdefghijklmnopqrstuvwxyz0123456789-_")
    let extensoes = [".wav", ".mp3", ".json", ".mid", ".aiff"]

    func nomeSeguro() -> String {
        gerarTexto(&g, alfabeto: alfaId, minimo: 1, maximo: 14) + g.escolher(extensoes)
    }

    func dataUTC() -> Date {
        Date(timeIntervalSince1970: Double(1_577_836_800 + g.inteiro(315_619_200)))
    }

    let musica: MusicaDoProjeto? = g.sorte(0.75) ? MusicaDoProjeto(
        arquivo: "fonte/\(nomeSeguro())",
        original: g.escolher([nil, "/Users/teste/Musicas/faixa.mp3", "/tmp/../externo/musica.wav", ""]),
        chave: "\(gerarTexto(&g, alfabeto: alfaId, minimo: 1, maximo: 12))_1a2b3c4d"
    ) : nil

    let stems = (0..<g.inteiro(5)).map { _ in "stems/\(nomeSeguro())" }
    let samples = (0..<g.inteiro(5)).map { _ in "samples/\(nomeSeguro())" }

    let opcoes = OpcoesDoProjeto(
        planejador: g.escolher(["automatico", "regras", "gemini", "gemini-v2"]),
        modelo: g.escolher([nil, "gemini-4-hydrogen", "gemini-3.1-pro-preview", "gemini-2.5-flash"]),
        nivel: g.escolher([nil, "minimal", "low", "medium", "high"]),
        estilo: g.escolher(["house", "brazilian_bass", "piano_house", "big_room", "funk", "garage", "pop", "synth_pop"]),
        bpmAlvo: g.escolher([nil, 90, 120, 124, 128, 140]),
        pedido: gerarTexto(&g, alfabeto: alfaTexto, minimo: 0, maximo: 24),
        promptExtra: gerarTexto(&g, alfabeto: alfaTexto, minimo: 0, maximo: 20),
        secoes: g.escolher(["", "intro,drop", "1,3"]),
        revisar: g.sorte(0.5),
        exportarMidi: g.sorte(0.5),
        exportarStems: g.sorte(0.5),
        recalcularAnalise: g.sorte(0.5),
        separador: g.escolher(["htdemucs-cpp", "htdemucs", "pasta"])
    )

    let qtdVersoes = g.inteiro(5)
    let versoes: [VersaoDoPlano] = (0..<qtdVersoes).map { idx in
        let numero = idx + 1
        let origem = g.escolher(OrigemDoPlano.allCases)
        let prefixo = String(numero)
        let num = prefixo.count < 4 ? String(repeating: "0", count: 4 - prefixo.count) + prefixo : prefixo
        let skills = (0..<g.inteiro(4)).map { _ in
            SkillRegistrada(
                nome: gerarTexto(&g, alfabeto: alfaId, minimo: 1, maximo: 12),
                versao: g.escolher(["0.1.0", "1.0.0", "2.3.4"]),
                hash: gerarTexto(&g, alfabeto: alfaId, minimo: 8, maximo: 16)
            )
        }
        return VersaoDoPlano(
            numero: numero,
            arquivo: "planos/\(num)-\(origem.rawValue).json",
            origem: origem,
            planejador: g.escolher([nil, "regras", "gemini", "gemini-v2"]),
            transporte: g.escolher([nil, "interactions", "generateContent"]),
            modelo: g.escolher([nil, "gemini-4-hydrogen", "gemini-3-flash-preview"]),
            skills: skills,
            criadoEm: dataUTC()
        )
    }

    let qtdRenders = g.inteiro(4)
    let renders: [RenderDoProjeto] = (0..<qtdRenders).map { idx in
        let job = "\(gerarTexto(&g, alfabeto: alfaId, minimo: 4, maximo: 10))\(idx)"
        let arquivos = (0..<g.inteiro(5)).map { _ in nomeSeguro() }
        let flags = (0..<g.inteiro(3)).map { _ in g.escolher(["F-MASTER-ESTUDIO", "F-MASTER-DINAMICO", "F-BREQUE"]) }
        return RenderDoProjeto(
            job: job,
            pasta: "renders/\(job)",
            versaoDoPlano: max(1, min(max(1, versoes.count), idx + 1)),
            secoes: g.escolher(["", "intro,drop", "build"]),
            arquivos: arquivos,
            perfil: g.escolher(["v2", "importado"]),  // "v1" abre como "v2" desde a R9, então não volta igual
            flagsEfetivas: flags,
            rotulo: g.escolher([nil, "Linha de base", "v2 teste"]),
            criadoEm: g.sorte(0.6) ? dataUTC() : nil
        )
    }

    return Projeto(
        id: UUID(),
        nome: gerarTexto(&g, alfabeto: alfaTexto, minimo: 0, maximo: 24),
        criadoEm: dataUTC(),
        atualizadoEm: dataUTC(),
        musica: musica,
        stemsProntos: stems,
        samples: samples,
        opcoes: opcoes,
        versoesDoPlano: versoes,
        versaoAtual: versoes.last?.numero,
        renders: renders
    )
}

// MARK: - Testes unitários de persistência (11.7)

@Suite("Repositório de projetos e Modelo 5 (11.7)")
struct PersistenciaTests {
    @Test("decodifica exatamente o JSON do Modelo 5 do design.md e serializa em snake_case + ISO-8601 UTC")
    func modelo5DoDesign() async throws {
        let jsonModelo5 = #"""
        {
          "versao_formato": 1,
          "id": "6F1C2D0E-1111-4222-8333-444455556666",
          "nome": "Guess (Charli XCX)",
          "criado_em": "2026-12-02T14:03:11Z",
          "atualizado_em": "2026-12-02T15:20:40Z",
          "musica": {"arquivo": "fonte/Guess_featuring_billie_eilish_-_Charli_XCX.mp3", "original": "/Users/teste/Guess.mp3",
                     "chave": "Guess_featuring_billie_eilish_-_Charli_XCX_5cda6c05"},
          "stems_prontos": ["stems/vocals.wav", "stems/instrumental.wav"],
          "samples": [],
          "opcoes": {"planejador": "automatico", "modelo": "gemini-4-hydrogen", "nivel": "high", "estilo": "house",
                     "bpm_alvo": 124, "pedido": "remix house, 124 BPM, drop forte no refrão", "prompt_extra": "",
                     "secoes": "", "revisar": false, "exportar_midi": true, "exportar_stems": false,
                     "recalcular_analise": false, "separador": "htdemucs-cpp"},
          "versoes_do_plano": [{"numero": 1, "arquivo": "planos/0001-gemini.json", "origem": "gemini",
                                "modelo": "gemini-4-hydrogen", "criado_em": "2026-12-02T14:10:02Z"}],
          "versao_atual": 1,
          "renders": [{"job": "c1a2", "pasta": "renders/c1a2", "versao_do_plano": 1, "secoes": "",
                       "arquivos": ["remix.wav", "arranjo.mid", "plano.json", "relatorio.json"]}]
        }
        """#

        let decodificador = JSONDecoder()
        decodificador.dateDecodingStrategy = .iso8601
        let projeto = try decodificador.decode(Projeto.self, from: Data(jsonModelo5.utf8))
        #expect(projeto.versaoFormato == 1)
        #expect(projeto.nome == "Guess (Charli XCX)")
        #expect(projeto.musica?.original == "/Users/teste/Guess.mp3")
        #expect(projeto.opcoes.bpmAlvo == 124)
        #expect(projeto.opcoes.exportarMidi == true && projeto.opcoes.exportarStems == false)
        #expect(projeto.versoesDoPlano.count == 1 && projeto.versoesDoPlano[0].origem == .gemini)
        #expect(projeto.renders.count == 1 && projeto.renders[0].perfil == "v2")  // sem "perfil", o render nativo, que desde a R9 se chama v2

        let raiz = try pastaTemporariaPersistencia()
        defer { try? FileManager.default.removeItem(at: raiz) }
        let repo = RepositorioDeProjetosEmDisco(raiz: raiz)
        try await repo.salvar(projeto)

        let texto = try String(contentsOf: repo.arquivoDoProjeto(projeto.id), encoding: .utf8)
        for chave in [
            "\"versao_formato\"", "\"criado_em\"", "\"atualizado_em\"", "\"stems_prontos\"",
            "\"bpm_alvo\"", "\"prompt_extra\"", "\"exportar_midi\"", "\"exportar_stems\"",
            "\"recalcular_analise\"", "\"versoes_do_plano\"", "\"versao_atual\"",
            "\"versao_do_plano\"", "\"flags_efetivas\"", "2026-12-02T14:03:11Z"
        ] {
            #expect(texto.contains(chave), "falta \(chave) no projeto.json")
        }

        // Confere raiz padrão sem tocar em ~/Library.
        #expect(RepositorioDeProjetosEmDisco.raizPadrao.standardizedFileURL.path(percentEncoded: false)
            .hasSuffix("/Library/Application Support/RemixStudio/Projetos/"))
    }

    @Test("Um JSON copiado de outro projeto não redireciona a gravação para a pasta original")
    func identidadeDaPasta() async throws {
        let raiz = try pastaTemporariaPersistencia()
        defer { try? FileManager.default.removeItem(at: raiz) }
        let repo = RepositorioDeProjetosEmDisco(raiz: raiz)
        let a = try await repo.criar(nome: "A")
        let b = try await repo.criar(nome: "B")
        let original = try Data(contentsOf: repo.arquivoDoProjeto(b.id))
        try original.write(to: repo.arquivoDoProjeto(a.id))

        #expect(try await repo.carregar(a.id).id == a.id)
        let atualizado = try await repo.atualizar(a.id) { $0.nome = "Editado" }
        #expect(atualizado.id == a.id)
        #expect(try await repo.carregar(a.id).nome == "Editado")
        #expect(try Data(contentsOf: repo.arquivoDoProjeto(b.id)) == original)
        let substituido = try await repo.atualizar(a.id) { $0 = b }
        #expect(substituido.id == a.id)
        #expect(try Data(contentsOf: repo.arquivoDoProjeto(b.id)) == original)
    }

    @Test("criar, listar, importarMusica e apagar funcionam de ponta a ponta")
    func cicloDeVidaEImportacao() async throws {
        let raiz = try pastaTemporariaPersistencia()
        defer { try? FileManager.default.removeItem(at: raiz) }

        let repo = RepositorioDeProjetosEmDisco(raiz: raiz)
        #expect(try await repo.listar().isEmpty)

        let p1 = try await repo.criar(nome: "Projeto Um")
        let p2 = try await repo.criar(nome: "Projeto Dois")

        // Pastas estranhas e pastas UUID sem projeto.json são ignoradas na listagem.
        try FileManager.default.createDirectory(at: raiz.appending(path: "lixo"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: raiz.appending(path: UUID().uuidString), withIntermediateDirectories: true)

        let listados = try await repo.listar()
        #expect(Set(listados.map(\.id)) == [p1.id, p2.id])

        // Um projeto.json corrompido não esconde os outros.
        let ruim = UUID()
        try FileManager.default.createDirectory(at: raiz.appending(path: ruim.uuidString), withIntermediateDirectories: true)
        try Data("{ isto não é json".utf8).write(to: raiz.appending(path: "\(ruim.uuidString)/projeto.json"))
        #expect(Set(try await repo.listar().map(\.id)) == [p1.id, p2.id])
        #expect(try await repo.ilegiveis() == [ruim])

        // Importa música: copia para fonte/, calcula chaveDaMusica e atualiza projeto.json.
        let musicaExterna = raiz.appending(path: "entrada/Wait for it...mp3")
        try FileManager.default.createDirectory(at: musicaExterna.deletingLastPathComponent(), withIntermediateDirectories: true)
        let bytesAudio = Data((0..<70_000).map { UInt8($0 & 0xFF) })
        try bytesAudio.write(to: musicaExterna)
        let chaveEsperada = try chaveDaMusica(musicaExterna)

        let atualizado = try await repo.importarMusica(musicaExterna, em: p1.id)
        let musica = try #require(atualizado.musica)
        #expect(musica.arquivo == "fonte/Wait for it...mp3")
        #expect(musica.original == musicaExterna.path(percentEncoded: false))
        #expect(musica.chave == chaveEsperada)

        let copiada = try repo.resolverCaminho(musica.arquivo, em: p1.id)
        #expect(try Data(contentsOf: copiada) == bytesAudio)
        #expect(try chaveDaMusica(copiada) == chaveEsperada)

        let reaberto = try await repo.carregar(p1.id)
        #expect(reaberto == atualizado)

        // Apagar remove a pasta e carregar falha com naoEncontrado.
        try await repo.apagar(p1.id)
        await #expect(throws: ErroDePersistencia.naoEncontrado(p1.id)) {
            _ = try await repo.carregar(p1.id)
        }
        #expect(try await repo.listar().map(\.id) == [p2.id])
    }

    /// Um projeto com música, stems prontos e o separador neles, e uma música nova com o mesmo nome de arquivo da antiga.
    private func projetoComStems(_ repo: RepositorioDeProjetosEmDisco, em raiz: URL) async throws -> (id: Projeto.ID, antiga: URL, nova: URL) {
        let (antiga, nova) = (raiz.appending(path: "a/musica.wav"), raiz.appending(path: "b/musica.wav"))
        for (url, texto) in [(antiga, "a música antiga"), (nova, "a música nova")] {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(texto.utf8).write(to: url)
        }
        let id = try await repo.criar(nome: "Troca").id
        _ = try await repo.importarMusica(antiga, em: id)
        let stems = repo.pasta(de: id).appending(path: "stems")
        try FileManager.default.createDirectory(at: stems, withIntermediateDirectories: true)
        try Data("voz antiga".utf8).write(to: stems.appending(path: "vocals.wav"))
        try await repo.atualizar(id) {
            $0.stemsProntos = ["stems/vocals.wav"]
            $0.opcoes.separador = TipoDeSeparador.stemsProntos.salvo
        }
        return (id, antiga, nova)
    }

    @Test("trocar a música tira do projeto os stems da anterior, que ficam guardados; importar a mesma música de novo não mexe neles")
    func trocarMusicaComStems() async throws {
        let raiz = try pastaTemporariaPersistencia()
        defer { try? FileManager.default.removeItem(at: raiz) }
        let repo = RepositorioDeProjetosEmDisco(raiz: raiz.appending(path: "projetos"))
        let caches = GerenciadorDeCaches(raiz: raiz.appending(path: "caches"))
        let (id, antiga, nova) = try await projetoComStems(repo, em: raiz)
        let pasta = repo.pasta(de: id)

        let mesma = try await repo.importarMusica(antiga, em: id)
        #expect(mesma.stemsProntos == ["stems/vocals.wav"] && mesma.opcoes.separador == TipoDeSeparador.stemsProntos.salvo)
        #expect(caches.buscarStems(chave: try #require(mesma.musica?.chave), pastaDoProjeto: pasta)?.origem == .projeto)

        let trocada = try await repo.importarMusica(nova, em: id)
        #expect(trocada.stemsProntos.isEmpty && trocada.opcoes.separador == TipoDeSeparador.demucsNativo.salvo)
        #expect(caches.buscarStems(chave: try #require(trocada.musica?.chave), pastaDoProjeto: pasta) == nil)
        #expect(try Data(contentsOf: pasta.appending(path: "fonte/musica.wav")) == Data(contentsOf: nova))
        #expect(try Data(contentsOf: pasta.appending(path: "stems-anteriores/vocals.wav")) == Data("voz antiga".utf8))
        #expect(try FileManager.default.contentsOfDirectory(atPath: pasta.appending(path: "fonte").path) == ["musica.wav"])
        #expect(try await repo.carregar(id) == trocada)
    }

    @Test("se a troca da música falha ao gravar o projeto.json, a música e os stems de antes continuam no lugar")
    func trocaQueFalha() async throws {
        let raiz = try pastaTemporariaPersistencia()
        defer { try? FileManager.default.removeItem(at: raiz) }
        let projetos = raiz.appending(path: "projetos")
        let (id, antiga, nova) = try await projetoComStems(RepositorioDeProjetosEmDisco(raiz: projetos), em: raiz)
        let repo = RepositorioDeProjetosEmDisco(raiz: projetos) { destino in
            if destino.lastPathComponent == "projeto.json" { throw CocoaError(.fileWriteOutOfSpace) }
        }
        let antes = try await repo.carregar(id)
        await #expect(throws: ErroDePersistencia.self) { _ = try await repo.importarMusica(nova, em: id) }
        #expect(try await repo.carregar(id) == antes)
        let pasta = repo.pasta(de: id)
        #expect(try Data(contentsOf: pasta.appending(path: "fonte/musica.wav")) == Data(contentsOf: antiga))
        #expect(try Data(contentsOf: pasta.appending(path: "stems/vocals.wav")) == Data("voz antiga".utf8))
        #expect(try Set(FileManager.default.contentsOfDirectory(atPath: pasta.path)).isDisjoint(with: ["stems-anteriores"]))
    }

    @Test("salvarVersaoDoPlano grava bytes exatos de EscritorJSON, metadados completos e atualiza versaoAtual")
    func versoesDoPlano() async throws {
        let raiz = try pastaTemporariaPersistencia()
        defer { try? FileManager.default.removeItem(at: raiz) }

        let repo = RepositorioDeProjetosEmDisco(raiz: raiz)
        let projeto = try await repo.criar(nome: "Versões")

        let plano1: JSONValor = [
            "bpm": 124.0,
            "transpor_semitons": 0,
            "kit": "house",
            "tom": ["tonica": "Dó#", "modo": "menor"],
            "secoes": [
                ["nome": "intro", "compassos": 8, "fonte": "S1", "vocal": "nenhum"]
            ],
        ]
        let plano2: JSONValor = [
            "bpm": 128.0,
            "justificativa": "Drop com acentuação e ordem preservada.",
            "secoes": [],
        ]

        let skill = SkillRegistrada(nome: "tensao-e-drop", versao: "0.1.0", hash: "abcdef123456")

        // Chamada via sobrecarga curta do protocolo.
        let repoProto: any RepositorioDeProjetos = repo
        let v1 = try await repoProto.salvarVersaoDoPlano(plano1, origem: .regras, em: projeto.id)
        #expect(v1.numero == 1 && v1.arquivo == "planos/0001-regras.json" && v1.origem == .regras)

        // Chamada com metadados completos (planejador, transporte, modelo, skills).
        let v2 = try await repo.salvarVersaoDoPlano(
            plano2,
            origem: .geminiV2,
            planejador: "gemini-v2",
            transporte: "interactions",
            modelo: "gemini-4-hydrogen",
            skills: [skill],
            em: projeto.id
        )
        #expect(v2.numero == 2)
        #expect(v2.arquivo == "planos/0002-gemini-v2.json")
        #expect(v2.origem == .geminiV2)
        #expect(v2.planejador == "gemini-v2")
        #expect(v2.transporte == "interactions")
        #expect(v2.modelo == "gemini-4-hydrogen")
        #expect(v2.skills == [skill])

        // Bytes em disco são idênticos ao EscritorJSON (json.dumps(ensure_ascii=False, indent=2)).
        let url1 = try repo.resolverCaminho(v1.arquivo, em: projeto.id)
        let url2 = try repo.resolverCaminho(v2.arquivo, em: projeto.id)
        #expect(try Data(contentsOf: url1) == Data(EscritorJSON.escrever(plano1, indentacao: 2).utf8))
        #expect(try Data(contentsOf: url2) == Data(EscritorJSON.escrever(plano2, indentacao: 2).utf8))
        #expect(try String(contentsOf: url1, encoding: .utf8).contains("\"Dó#\""))
        #expect(try await repo.carregarPlano(versao: 1, em: projeto.id) == plano1)
        #expect(try await repo.carregarPlano(versao: 2, em: projeto.id) == plano2)

        let reaberto = try await repo.carregar(projeto.id)
        #expect(reaberto.versaoAtual == 2)
        #expect(reaberto.versoesDoPlano == [v1, v2])
    }

    @Test("rejeita caminhos com .. ou absolutos na leitura e na gravação, exceto musica.original")
    func validacaoEstritaDeCaminhos() async throws {
        let raiz = try pastaTemporariaPersistencia()
        defer { try? FileManager.default.removeItem(at: raiz) }

        let repo = RepositorioDeProjetosEmDisco(raiz: raiz)
        let base = try await repo.criar(nome: "Segurança")

        // musica.original pode ser absoluto e até conter `..`.
        var comOriginal = base
        comOriginal.musica = MusicaDoProjeto(
            arquivo: "fonte/faixa...ok.mp3",
            original: "/Users/alguem/../Desktop/faixa.mp3",
            chave: "faixa_12345678"
        )
        try await repo.salvar(comOriginal)
        #expect(try await repo.carregar(base.id) == comOriginal)

        let caminhosRuins = [
            "..",
            "../segredo.json",
            "fonte/../segredo.mp3",
            "a/b/..",
            "/etc/passwd",
            "/Users/teste/musica.mp3",
            "",
            ".",
            "fonte\\..\\segredo.mp3",
            "fonte/com\0nulo.mp3",
        ]

        // 1. Rejeição na gravação para todos os campos de caminho.
        for ruim in caminhosRuins {
            var pMusica = comOriginal
            pMusica.musica = MusicaDoProjeto(arquivo: ruim, original: "/ok.mp3", chave: "k")
            await #expect(throws: ErroDePersistencia.caminhoInvalido(campo: "musica.arquivo", caminho: ruim)) {
                try await repo.salvar(pMusica)
            }

            var pStems = comOriginal
            pStems.stemsProntos = [ruim]
            await #expect(throws: ErroDePersistencia.caminhoInvalido(campo: "stems_prontos[0]", caminho: ruim)) {
                try await repo.salvar(pStems)
            }

            var pSamples = comOriginal
            pSamples.samples = [ruim]
            await #expect(throws: ErroDePersistencia.caminhoInvalido(campo: "samples[0]", caminho: ruim)) {
                try await repo.salvar(pSamples)
            }

            var pPlano = comOriginal
            pPlano.versoesDoPlano = [VersaoDoPlano(numero: 1, arquivo: ruim, origem: .regras, criadoEm: base.criadoEm)]
            await #expect(throws: ErroDePersistencia.caminhoInvalido(campo: "versoes_do_plano[0].arquivo", caminho: ruim)) {
                try await repo.salvar(pPlano)
            }

            var pRenderPasta = comOriginal
            pRenderPasta.renders = [RenderDoProjeto(job: "j1", pasta: ruim, versaoDoPlano: 1)]
            await #expect(throws: ErroDePersistencia.caminhoInvalido(campo: "renders[0].pasta", caminho: ruim)) {
                try await repo.salvar(pRenderPasta)
            }

            var pRenderArq = comOriginal
            pRenderArq.renders = [RenderDoProjeto(job: "j1", pasta: "renders/j1", versaoDoPlano: 1, arquivos: [ruim])]
            await #expect(throws: ErroDePersistencia.caminhoInvalido(campo: "renders[0].arquivos[0]", caminho: ruim)) {
                try await repo.salvar(pRenderArq)
            }
        }

        // O projeto salvo anteriormente permanece intacto.
        #expect(try await repo.carregar(base.id) == comOriginal)

        // 2. Rejeição na leitura quando um projeto.json adulterado em disco contém caminho ruim.
        for (campo, jsonAdulterado, esperado) in [
            ("musica.arquivo", #""musica": {"arquivo": "../fora.mp3", "original": "/ok", "chave": "x"}"#, "../fora.mp3"),
            ("stems_prontos[0]", #""stems_prontos": ["/tmp/vocals.wav"]"#, "/tmp/vocals.wav"),
            ("samples[0]", #""samples": ["samples/../../kick.wav"]"#, "samples/../../kick.wav"),
            ("versoes_do_plano[0].arquivo", #""versoes_do_plano": [{"numero": 1, "arquivo": "/abs.json", "origem": "regras", "criado_em": "2026-12-02T14:00:00Z"}]"#, "/abs.json"),
            ("renders[0].pasta", #""renders": [{"job": "j", "pasta": "renders/../fora", "versao_do_plano": 1}]"#, "renders/../fora"),
            ("renders[0].arquivos[0]", #""renders": [{"job": "j", "pasta": "renders/j", "versao_do_plano": 1, "arquivos": ["/remix.wav"]}]"#, "/remix.wav"),
        ] {
            let id = UUID()
            let pasta = repo.pasta(de: id)
            try FileManager.default.createDirectory(at: pasta, withIntermediateDirectories: true)
            let corpo = """
            {
              "versao_formato": 1,
              "id": "\(id.uuidString)",
              "nome": "Adulterado",
              "criado_em": "2026-12-02T14:00:00Z",
              "atualizado_em": "2026-12-02T14:00:00Z",
              \(jsonAdulterado)
            }
            """
            try Data(corpo.utf8).write(to: repo.arquivoDoProjeto(id))
            await #expect(throws: ErroDePersistencia.caminhoInvalido(campo: campo, caminho: esperado)) {
                _ = try await repo.carregar(id)
            }
        }
    }

    @Test("gravação interrompida deixa versão anterior intacta, remove temporário e usa a mensagem exata do Error Scenario 10")
    func interrupcaoEMensagemDeErro() async throws {
        let raiz = try pastaTemporariaPersistencia()
        defer { try? FileManager.default.removeItem(at: raiz) }

        struct DiscoCheioSimulado: LocalizedError {
            var errorDescription: String? { "disco cheio" }
        }

        let escritas = Mutex(0)
        let repo = RepositorioDeProjetosEmDisco(raiz: raiz) { _ in
            let n = escritas.withLock { $0 += 1; return $0 }
            if n == 2 { throw DiscoCheioSimulado() }
        }

        // Escrita 1: grava v1 com sucesso.
        let v1 = try await repo.criar(nome: "Versão 1")

        // Escrita 2: falha entre o temporário e o rename.
        var v2 = v1
        v2.nome = "Versão 2 corrompida"
        do {
            try await repo.salvar(v2)
            Issue.record("esperava erro de gravação")
        } catch let erro as ErroDePersistencia {
            #expect(erro == .gravacao(arquivo: "projeto.json", motivo: "disco cheio"))
            #expect(erro.errorDescription == "Não foi possível gravar 'projeto.json': disco cheio.")
        }

        // Versão anterior intacta e nenhum arquivo temporário deixado na pasta.
        let pastaProjeto = repo.pasta(de: v1.id)
        let itens = try FileManager.default.contentsOfDirectory(atPath: pastaProjeto.path(percentEncoded: false))
        #expect(itens == ["projeto.json"])
        #expect(try await RepositorioDeProjetosEmDisco(raiz: raiz).carregar(v1.id) == v1)

        // Próxima gravação funciona normalmente.
        try await repo.salvar(v2)
        #expect(try await RepositorioDeProjetosEmDisco(raiz: raiz).carregar(v1.id) == v2)

        // Interrupção ao salvar projeto.json durante salvarVersaoDoPlano limpa o plano órfão e preserva projeto.json.
        let repoFalhaNoProjeto = RepositorioDeProjetosEmDisco(raiz: raiz) { destino in
            if destino.lastPathComponent == "projeto.json" { throw DiscoCheioSimulado() }
        }
        await #expect(throws: ErroDePersistencia.gravacao(arquivo: "projeto.json", motivo: "disco cheio")) {
            _ = try await repoFalhaNoProjeto.salvarVersaoDoPlano(["bpm": 124.0, "secoes": []], origem: .regras, em: v1.id)
        }
        #expect(try await RepositorioDeProjetosEmDisco(raiz: raiz).carregar(v1.id) == v2)
        let planosAposFalha = (try? FileManager.default.contentsOfDirectory(atPath: repo.pastaDePlanos(v1.id).path(percentEncoded: false))) ?? []
        #expect(planosAposFalha.isEmpty)

        // Erro real de sistema de arquivos (raiz é um arquivo regular, não uma pasta) também formata a mensagem exata.
        let arquivoNoLugarDaPasta = raiz.appending(path: "nao-e-pasta")
        try Data("x".utf8).write(to: arquivoNoLugarDaPasta)
        let repoBloqueado = RepositorioDeProjetosEmDisco(raiz: arquivoNoLugarDaPasta)
        do {
            _ = try await repoBloqueado.criar(nome: "Falha")
            Issue.record("esperava ErroDePersistencia.gravacao")
        } catch let erro as ErroDePersistencia {
            guard case .gravacao(let arquivo, let motivo) = erro else {
                Issue.record("erro inesperado: \(erro)")
                return
            }
            #expect(arquivo == "projeto.json")
            #expect(!motivo.isEmpty)
            #expect(erro.errorDescription == "Não foi possível gravar 'projeto.json': \(motivo).")
        }
    }
}

// MARK: - Property 25: Persistência (11.10)

@Suite("Property 25: Persistência")
struct Property25PersistenciaTests {
    @Test("para todo projeto gerado, salvar e reabrir devolve o mesmo projeto; uma gravação interrompida preserva o anterior")
    func idaEVoltaEAtomicidade() async throws {
        let raiz = try pastaTemporariaPersistencia()
        defer { try? FileManager.default.removeItem(at: raiz) }

        await propertyCheck(count: 100, input: Gen.uint64(in: 0...UInt64.max)) { semente in
            let projeto = gerarProjetoAleatorio(semente: semente)
            let repo = RepositorioDeProjetosEmDisco(raiz: raiz)
            do {
                try await repo.salvar(projeto)
                let reaberto = try await RepositorioDeProjetosEmDisco(raiz: raiz).carregar(projeto.id)
                #expect(reaberto == projeto)

                // Interrupção ao sobrescrever preserva exatamente o projeto anterior e não deixa temporários.
                struct FalhaSimulada: LocalizedError {
                    var errorDescription: String? { "interrompido" }
                }
                let repoInterrompido = RepositorioDeProjetosEmDisco(raiz: raiz) { _ in throw FalhaSimulada() }
                var alterado = projeto
                alterado.nome = "\(projeto.nome)_alterado_\(semente & 0xFFFF)"
                do {
                    try await repoInterrompido.salvar(alterado)
                    Issue.record("devia ter falhado na gravação interrompida")
                } catch let erro as ErroDePersistencia {
                    #expect(erro.errorDescription == "Não foi possível gravar 'projeto.json': interrompido.")
                }

                let depoisDaFalha = try await repo.carregar(projeto.id)
                #expect(depoisDaFalha == projeto)

                let arquivosNaPasta = try FileManager.default.contentsOfDirectory(atPath: repo.pasta(de: projeto.id).path(percentEncoded: false))
                #expect(!arquivosNaPasta.contains { $0.hasSuffix(".tmp") })

                try await repo.apagar(projeto.id)
            } catch {
                Issue.record("falha inesperada em Property 25: \(error)")
            }
        }
    }
}

@Suite("Atualização atômica do projeto (fila de jobs e telas ao mesmo tempo)")
struct AtualizacaoDoProjetoTests {
    @Test("atualizações simultâneas do mesmo projeto não se perdem: cada uma lê e grava sem outra no meio")
    func semPerda() async throws {
        let raiz = try pastaTemporariaPersistencia()
        defer { try? FileManager.default.removeItem(at: raiz) }
        let repositorio = RepositorioDeProjetosEmDisco(raiz: raiz)
        let projeto = try await repositorio.criar(nome: "concorrência")
        try await withThrowingTaskGroup(of: Void.self) { grupo in
            for i in 0..<40 {
                grupo.addTask {
                    _ = try await repositorio.atualizar(projeto.id) { $0.renders.append(RenderDoProjeto(job: "job\(i)", pasta: "renders/job\(i)", versaoDoPlano: 1)) }
                }
            }
            grupo.addTask { _ = try await repositorio.atualizar(projeto.id) { $0.nome = "renomeado" } }
            try await grupo.waitForAll()
        }
        let salvo = try await repositorio.carregar(projeto.id)
        #expect(Set(salvo.renders.map(\.job)) == Set((0..<40).map { "job\($0)" }))
        #expect(salvo.nome == "renomeado")
        await #expect(throws: ErroDePersistencia.naoEncontrado(UUID(uuidString: "00000000-0000-0000-0000-000000000000")!)) {
            _ = try await repositorio.atualizar(UUID(uuidString: "00000000-0000-0000-0000-000000000000")!) { $0.nome = "x" }
        }
    }
}
