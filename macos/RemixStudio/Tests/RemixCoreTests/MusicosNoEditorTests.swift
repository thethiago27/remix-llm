import Foundation
import Testing
@testable import RemixCore

private let flag = LimitesDoPlano.flagDosInstrumentos

private func analiseComAcordes() -> Analise {
    Analise(bpm: 120, tonalidade: Tonalidade(tonica: 9, modo: .menor), iniciosCompasso: (0...16).map { Double($0) * 2 },
            secoes: [Secao(id: "S1", rotulo: "a", compassoInicio: 0, compassos: 8, energia: 0.9, vocal: 0.9),
                     Secao(id: "S2", rotulo: "b", compassoInicio: 8, compassos: 8, energia: 0.4, vocal: 0.8)], duracao: 32,
            notasBaixo: (0..<16).map { [9, 5, 0, 7][$0 % 4] },
            acordes: (0..<16).map { [Acorde(tonica: 9, qualidade: .menor), Acorde(tonica: 5, qualidade: .maior), Acorde(tonica: 0, qualidade: .maior),
                                     Acorde(tonica: 7, qualidade: .maior)][$0 % 4] })
}

private func texto(_ drop: String = #""instrumentos": [{"tipo": "baixo"}]"#, raiz: String = "") -> String {
    """
    {"bpm": 124\(raiz), "secoes": [
      {"nome": "intro", "compassos": 4, "fonte": "S1", "vocal": "normal"},
      {"nome": "drop", "compassos": 8, "fonte": "S1", "vocal": "normal"\(drop.isEmpty ? "" : ", " + drop)},
      {"nome": "drop 2", "compassos": 8, "fonte": "S1", "vocal": "normal"\(drop.isEmpty ? "" : ", " + drop)}
    ]}
    """
}

private func musicos(_ texto: String, _ secao: Int) throws -> [InstrumentoDoPlano] { try Plano(json: LeitorJSON.ler(texto)).secoes[secao].instrumentos }

@Suite("Músicos: edição do plano")
struct EdicaoDosMusicosTests {
    @Test("pôr, ajustar e tirar um músico mexe só nele; tirar o último tira o campo")
    func operacoes() throws {
        var editado = try EdicaoDoPlano.aplicar([.instrumento(secao: 0, InstrumentoDoPlano(tipo: .baixo))], em: texto("")).texto
        #expect(try musicos(editado, 0) == [InstrumentoDoPlano(tipo: .baixo)] && musicos(editado, 1).isEmpty)
        let ajuste = ObjetoJSON([("timbre", "eletrico"), ("intensidade", 70)])
        editado = try EdicaoDoPlano.aplicar([.ajustarInstrumento(secao: 0, .baixo, ajuste)], em: editado).texto
        let baixo = try #require(try musicos(editado, 0).first)
        #expect(baixo.timbre == "eletrico" && baixo.intensidade == 70)
        editado = try EdicaoDoPlano.aplicar([.tirarInstrumento(secao: 0, .baixo)], em: editado).texto
        #expect(DocumentoDoPlano(texto: editado).formaCanonica == DocumentoDoPlano(texto: texto("")).formaCanonica)
        #expect(throws: ErroDeEdicao.self) { try EdicaoDoPlano.aplicar([.tirarInstrumento(secao: 0, .baixo)], em: editado) }
    }

    @Test("gerar de novo numa seção não muda as outras; no remix todo, muda todas, até as que tinham escolha própria")
    func regenerar() throws {
        func notas(_ t: String) throws -> [[NotaMusical]] {
            PreparoDaGeracao(plano: try Plano(json: LeitorJSON.ler(t)), analise: analiseComAcordes()).partes().map(\.notas)
        }
        let antes = try notas(texto())
        #expect(antes.count == 2 && antes[0] == antes[1], "dois drops iguais tocam a mesma linha")
        // uma ideia nova pode sair igual à anterior: em algumas tentativas, alguma tem de mudar
        var local = texto(), mudou = false
        for _ in 0..<6 {
            local = try EdicaoDoPlano.aplicar([.regenerar(secao: 1, [.baixo])], em: local).texto
            let agora = try notas(local)
            #expect(agora[1] == antes[1])
            mudou = mudou || agora[0] != antes[0]
        }
        #expect(mudou)
        let geral = try EdicaoDoPlano.aplicar([.regenerar(secao: nil, [.baixo])], em: local).texto
        let plano = try Plano(json: LeitorJSON.ler(geral))
        #expect(plano.memento[.baixo] == 1 && plano.secoes.allSatisfy { $0.instrumentos.allSatisfy { $0.memento == MementoDeSementes() } })
        #expect(try notas(geral)[0] == notas(geral)[1])
        #expect(throws: ErroDeEdicao.self) { try EdicaoDoPlano.aplicar([.regenerar(secao: 0, [.baixo])], em: texto()) }
        #expect(throws: ErroDeEdicao.self) { try EdicaoDoPlano.aplicar([.regenerar(secao: 1, [.viradas])], em: texto()) }
    }

    @Test("o chat lê as operações, com números como o modelo os manda, e descreve cada uma")
    func chat() throws {
        let documento = DocumentoDoPlano(texto: texto())
        func ler(_ json: JSONValor) throws -> OperacaoDoPlano { try OperacaoDoPlano.ler(json) }
        #expect(try ler(["op": "instrumento_da_secao", "secao": 2, "tipo": "baixo", "intensidade": 70.0, "volume": 1.0])
                == .ajustarInstrumento(secao: 1, .baixo, ObjetoJSON([("intensidade", 70), ("volume", 1.0)])))
        #expect(try ler(["op": "tirar_instrumento", "secao": 2, "tipo": "baixo"]) == .tirarInstrumento(secao: 1, .baixo))
        #expect(try ler(["op": "regenerar_camada", "camada": "baixo"]) == .regenerar(secao: nil, [.baixo]))
        #expect(throws: ErroDeEdicao.self) { try ler(["op": "instrumento_da_secao", "secao": 1, "tipo": "tuba"]) }
        #expect(throws: ErroDeEdicao.self) { try ler(["op": "regenerar_camada", "camada": "tuba"]) }
        let frase = try ler(["op": "regenerar_camada", "camada": "baixo", "secao": 2]).descricao(em: documento) { $0 }
        #expect(frase == "Seção 2 (drop): outra ideia para baixo")
    }
}

@Suite("Músicos: planejadores")
struct MusicosNosPlanejadoresTests {
    @Test("sem loop de baixo que sirva, todo preset escala o baixista, e o plano passa na validação", arguments: EstiloDeRegras.allCases)
    func regras(estilo: EstiloDeRegras) throws {
        let analise = analiseComAcordes(), planejador = PlanejadorPorRegras(bpmAlvo: 124, estilo: estilo)
        let com = planejador.planejar(analise, stems: ["drums", "other"], flags: [flag])
        let validacao = validarPlano(com, analise: analise, stems: ["drums", "other"], flags: [flag])
        #expect(validacao.ok, "\(validacao.erros)")
        let plano = try Plano(json: com)
        let drops = plano.secoes.filter { PapelDaSecao.de($0.nome) == .drop }
        #expect(drops.contains { $0.instrumentos.map(\.tipo) == [.baixo] })
        #expect(!PreparoDaGeracao(plano: plano, analise: analise).partes().contains { $0.notas.isEmpty })
        // sem a flag, ou sem acordes medidos, o plano é o de antes
        let sem = planejador.planejar(analise, stems: ["drums", "other"])
        #expect(try !Plano(json: sem).temInstrumentos)
        var semAcordes = analise
        semAcordes.acordes = []
        #expect(try !Plano(json: planejador.planejar(semAcordes, stems: ["drums"], flags: [flag])).temInstrumentos)
    }

    @Test("o esquema só mostra os músicos com a flag, e só os que o motor toca; a partitura e as faixas contam o baixista")
    func esquemaEPartitura() throws {
        func campo(_ flags: Set<FlagDoMotor.ID>) -> JSONValor? {
            SchemaDoFormato2.para(analiseComAcordes(), stems: nil, flags: flags).campo("properties")?.campo("secoes")?.campo("items")?.campo("properties")?
                .campo("instrumentos")
        }
        #expect(campo([]) == nil)
        #expect(campo([flag])?.campo("items")?.campo("properties")?.campo("tipo")?.campo("enum") == .textos(TipoDeInstrumento.disponiveis.map(\.rawValue)))
        let plano = try Plano(json: LeitorJSON.ler(texto()))
        #expect(Partitura.orquestracao(de: plano.secoes[1])[.grave] == ["musico_baixo"])
        #expect(FaixasDosBuses.peloPlano(DocumentoDoPlano(texto: texto())).contains { $0.bus == "baixo" })
    }
}

@Suite("Músicos: escuta ao vivo", .serialized)
struct MusicosNaEscutaTests {
    @Test("mudar o músico não pede nada ao motor de render, e o som de antes segue até o novo chegar")
    func montagem() throws {
        let voz = try AudioNativo.construir(canais: 2, amostras: 1_800_000, taxa: 44_100) { _, b in for i in b.indices { b[i] = 0.1 } }
        let som = SomDaEscuta(audio: voz, compassos: 0, bus: "baixo", rms: 0.1)
        let antes = DocumentoDoPlano(texto: texto()), camadas = CamadasDaEscuta(documento: antes, bpm: 124, audios: ["vocal": voz], master: voz)
        #expect(camadas.tocam(antes))
        for edicao in [OperacaoDoPlano.ajustarInstrumento(secao: 1, .baixo, ObjetoJSON([("intensidade", 10)])), .regenerar(secao: nil, [.baixo])] {
            let depois = DocumentoDoPlano(texto: try EdicaoDoPlano.aplicar([edicao], em: antes.texto).texto)
            #expect(!camadas.tocam(depois))
            let m = MontagemDaEscuta.somar(depois, completas: camadas, sons: [.ultimo(.baixo, secao: 1, compassos: 8): som]) { $0 == "baixo" }
            #expect(m.pendentes.isEmpty)
            #expect(m.trechos.map(\.posicao) == [GradeDaEscuta.amostra(4, 124)])
        }
    }

    @Test("a batida avulsa também soa ao vivo, no compasso e no tempo dela")
    func batida() throws {
        let toque = try AudioNativo.construir(canais: 2, amostras: 4_410, taxa: 44_100) { _, b in for i in b.indices { b[i] = 0.5 } }
        let voz = try AudioNativo.construir(canais: 2, amostras: 1_800_000, taxa: 44_100) { _, b in for i in b.indices { b[i] = 0.1 } }
        let d = DocumentoDoPlano(texto: texto(#""batidas": [{"id": "x", "compasso": 2, "tempo": 3}]"#))
        let m = MontagemDaEscuta.somar(d, completas: CamadasDaEscuta(documento: d, bpm: 124, audios: ["vocal": voz], master: voz),
                                       sons: [ChaveDoSom(id: "x", papel: nil): SomDaEscuta(audio: toque, compassos: 0, bus: "bateria", rms: 0.5)]) { $0 == "bateria" }
        // a grade arredonda em até uma amostra
        #expect(m.trechos.count == 2 && zip(m.trechos, [5.5, 13.5]).allSatisfy { abs($0.posicao - GradeDaEscuta.amostra($1, 124)) <= 1 })
    }

    @Test("a mesa: o baixo ao vivo é o do render, amostra a amostra, e o master bate com a soma")
    func mesa() async throws {
        let bancada = try BancadaDoEditor()
        defer { bancada.apagar() }
        let pipeline = bancada.pipeline()
        let projeto = try await bancada.projetoComMusicaDeTeste(pipeline)
        var opcoes = OpcoesDoJob()
        opcoes.planejador = .regras
        opcoes.bpmAlvo = 124
        opcoes.flags = [flag]
        let planejado = try #require(try await executarNoEditor(pipeline, .planejar, projeto.id, opcoes).plano)
        var plano = try Plano(json: planejado)
        let i = try #require(plano.secoes.firstIndex { PapelDaSecao.de($0.nome) == .drop })
        var baixo = InstrumentoDoPlano(tipo: .baixo)
        baixo.timbre = "eletrico"
        plano.secoes[i].instrumentos = [baixo]
        let mesa = try await pipeline.abrirMesaDoEditor(projeto: projeto.id, opcoes: opcoes, comLetra: false)
        let texto = EscritorJSON.escrever(plano.paraDict(), indentacao: 2), d = DocumentoDoPlano(texto: texto)
        let (c, sons) = try await mesa.camadasDaEscuta(texto)
        let master = try #require(c.master)
        var montada = c
        montada.nivelamento = 1
        let aoVivo = try EscutaAoVivoNativa.misturar(MontagemDaEscuta.somar(d, completas: montada, sons: sons) { $0 == "baixo" }.trechos, quadros: master.amostras)
        let doRender = try #require(try await mesa.motor.escutar(plano, buses: ["baixo"]).buses["baixo"])
        #expect(NivelDaEscuta.rms(doRender) > 0.005)
        let maior = zip(aoVivo.copiarCanal(0), doRender.copiarCanal(0)).reduce(Float(0)) { max($0, abs($1.0 - $1.1)) }
        #expect(maior < 0.003, "\(maior)")
        let soma = try EscutaAoVivoNativa.misturar(MontagemDaEscuta.somar(d, completas: c, sons: sons) { _ in true }.trechos, quadros: master.amostras)
        #expect(abs(20 * log10(NivelDaEscuta.rms(soma) / NivelDaEscuta.rms(master))) < 0.3)
    }
}
