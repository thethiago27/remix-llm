import Foundation
import Testing
@testable import RemixCore

/// Um áudio estéreo com `valor(i)` nos dois canais.
private func audio(_ amostras: Int, _ valor: (Int) -> Float) throws -> AudioNativo {
    try AudioNativo.construir(canais: 2, amostras: amostras, taxa: 44_100) { _, b in for i in 0..<amostras { b[i] = valor(i) } }
}

private func documento(_ secoes: String, bpm: Int = 120, extra: String = "") -> DocumentoDoPlano {
    DocumentoDoPlano(texto: "{\"bpm\": \(bpm)\(extra), \"secoes\": [\(secoes)]}")
}

/// Três seções de 4 compassos (2 s cada compasso, a 120 BPM), com a voz valendo 0,1, 0,2 e 0,3 em cada uma.
private let intro = #"{"nome": "intro", "compassos": 4, "fonte": "a"}"#
private let drop = #"{"nome": "drop", "compassos": 4, "fonte": "b"}"#
private let fim = #"{"nome": "fim", "compassos": 4, "fonte": "c"}"#
private let secaoEmAmostras = 4 * 88_200

private func camadas(_ d: DocumentoDoPlano, indices: [Int]? = nil, valores: [Float] = [0.1, 0.2, 0.3], comMaster: Bool = true) throws -> CamadasDaEscuta {
    let voz = try audio(valores.count * secaoEmAmostras + 1000) { valores[min(valores.count - 1, $0 / secaoEmAmostras)] }
    return CamadasDaEscuta(documento: d, indices: indices, bpm: 120, audios: ["vocal": voz], master: comMaster ? voz : nil)
}

private func valor(_ m: MontagemDaEscuta, noCompasso compasso: Double) throws -> Float {
    try EscutaAoVivoNativa.misturar(m.trechos, de: GradeDaEscuta.amostra(compasso, 120), quadros: 1).copiarCanal(0)[0]
}

@Suite("Escuta ao vivo: a montagem do plano da tela")
struct MontagemDaEscutaTests {
    @Test("o plano do render toca o master; um mudo ou uma edição passa para as camadas")
    func assentada() throws {
        let d = documento("\(intro), \(drop), \(fim)")
        let c = try camadas(d)
        let igual = try #require(MontagemDaEscuta.montar(d, completas: c, sons: [:]))
        #expect(igual.assentada && igual.trechos.count == 1 && igual.trechos[0].audio === c.master)
        // o nome da seção não muda o som
        #expect(MontagemDaEscuta.montar(documento("\(intro), \(drop.replacingOccurrences(of: "drop", with: "refrão")), \(fim)"), completas: c, sons: [:])?.assentada == true)
        var mudo = MixagemDaEscuta()
        mudo.alternarMudo("vocal")
        let calada = try #require(MontagemDaEscuta.montar(d, completas: c, sons: [:], mixagem: mudo))
        #expect(!calada.assentada && calada.trechos.isEmpty && calada.fim == 3 * secaoEmAmostras)
    }

    @Test("mudar a ordem, duplicar e apagar seções só recorta as camadas, sem pedir nada ao motor")
    func ordem() throws {
        let c = try camadas(documento("\(intro), \(drop), \(fim)"))
        let trocada = try #require(MontagemDaEscuta.montar(documento("\(drop), \(intro), \(drop), \(fim)"), completas: c, sons: [:]))
        #expect(trocada.pendentes.isEmpty && !trocada.assentada)
        #expect(try [2, 6, 10, 14].map { try valor(trocada, noCompasso: $0) } == [0.2, 0.1, 0.2, 0.3])
        // da intro ao fim, a ordem volta a ser a do render: um trecho só, com a cauda, sem emenda no meio
        #expect(trocada.trechos.count == 2 && trocada.trechos.last?.fadeSaida == 0 && trocada.fim == 4 * secaoEmAmostras + 1000)
        let menor = try #require(MontagemDaEscuta.montar(documento("\(intro), \(fim)"), completas: c, sons: [:]))
        #expect(menor.pendentes.isEmpty && menor.fim == 2 * secaoEmAmostras + 1000)
        #expect(try valor(menor, noCompasso: 6) == 0.3)
    }

    @Test("o volume da seção muda na hora e emenda sem corte; o que era mudo no render pede o motor")
    func volumes() throws {
        let c = try camadas(documento("\(intro), \(drop), \(fim)"))
        func comVoz(_ v: String) -> String { #"{"nome": "drop", "compassos": 4, "fonte": "b", "volumes": {"voz": \#(v)}}"# }
        let m = try #require(MontagemDaEscuta.montar(documento("\(intro), \(comVoz("0.5")), \(fim)"), completas: c, sons: [:]))
        #expect(m.pendentes.isEmpty)
        #expect(try [2, 6, 10].map { try valor(m, noCompasso: $0) } == [0.1, 0.1, 0.3])
        let mudaNoRender = try camadas(documento("\(intro), \(comVoz("0")), \(fim)"))
        #expect(MontagemDaEscuta.montar(documento("\(intro), \(drop), \(fim)"), completas: mudaNoRender, sons: [:])?.pendentes == [1])
        #expect(MontagemDaEscuta.montar(documento("\(comVoz("0")), \(intro), \(fim)"), completas: mudaNoRender, sons: [:])?.pendentes.isEmpty == true)
    }

    @Test("a voz, a fonte e os efeitos pedem o motor: a seção toca como era até a camada dela chegar")
    func pendentes() throws {
        let c = try camadas(documento("\(intro), \(drop), \(fim)"))
        let editado = documento("\(intro), \(drop.replacingOccurrences(of: "\"b\"", with: "\"z\"")), \(fim)")
        let antes = try #require(MontagemDaEscuta.montar(editado, completas: c, sons: [:]))
        #expect(antes.pendentes == [1])
        #expect(try valor(antes, noCompasso: 6) == 0.2)
        let avulsa = try camadas(editado, indices: [1], valores: [0.7], comMaster: false)
        let depois = try #require(MontagemDaEscuta.montar(editado, completas: c, avulsas: [avulsa], sons: [:]))
        #expect(depois.pendentes.isEmpty)
        #expect(try [2, 6, 10].map { try valor(depois, noCompasso: $0) } == [0.1, 0.7, 0.3])
        // um campo do plano inteiro deixa todas para o motor; outro BPM, outra grade: o que tocava continua
        #expect(MontagemDaEscuta.montar(documento("\(intro), \(drop), \(fim)", extra: ", \"swing\": 0.1"), completas: c, sons: [:])?.pendentes == [0, 1, 2])
        #expect(MontagemDaEscuta.montar(documento("\(intro), \(drop), \(fim)", bpm: 124), completas: c, sons: [:]) == nil)
        #expect(MontagemDaEscuta.montar(DocumentoDoPlano(texto: "{"), completas: c, sons: [:]) == nil)
    }

    @Test("a seção esticada repete o que já existe até o render chegar")
    func esticada() throws {
        let c = try camadas(documento("\(intro), \(drop), \(fim)"))
        let m = try #require(MontagemDaEscuta.montar(documento("\(intro), \(drop.replacingOccurrences(of: "4", with: "8")), \(fim)"), completas: c, sons: [:]))
        #expect(m.pendentes == [1])
        #expect(try [2, 6, 10, 14].map { try valor(m, noCompasso: $0) } == [0.1, 0.2, 0.2, 0.3])
        let longa = try camadas(documento("\(intro), \(drop.replacingOccurrences(of: "4", with: "8")), \(fim)"), valores: [0.1, 0.2, 0.25, 0.3])
        let curta = try #require(MontagemDaEscuta.montar(documento("\(intro), \(drop), \(fim)"), completas: longa, sons: [:]))
        #expect(try [2, 6, 10].map { try valor(curta, noCompasso: $0) } == [0.1, 0.2, 0.3], "a encurtada não emenda no que vinha depois do corte")
    }

    @Test("os loops entram no compasso pedido, repetem até o fim do intervalo, com o volume deles, e param no breque")
    func loops() throws {
        let c = try camadas(documento("\(intro), \(drop), \(fim)"), valores: [0, 0, 0])
        let som = SomDaEscuta(audio: try audio(88_200) { _ in 0.5 }, compassos: 1, bus: "bateria", rms: 0.5)
        let sons = [ChaveDoSom(id: "x", papel: nil): som]
        func com(_ campos: String) -> DocumentoDoPlano { documento("\(intro), {\"nome\": \"drop\", \"compassos\": 4, \"fonte\": \"b\", \(campos)}, \(fim)") }
        let m = try #require(MontagemDaEscuta.montar(com(#""loops": [{"id": "x", "volume": 0.5, "entra": 2, "sai": 3}]"#), completas: c, sons: sons))
        #expect(m.pendentes.isEmpty)
        #expect(try [4.5, 5.5, 6.5, 7.5].map { try valor(m, noCompasso: $0) } == [0, 0.25, 0.25, 0])
        let pausa = try #require(MontagemDaEscuta.montar(com(#""loops": [{"id": "x"}], "fx": ["pausa_antes_do_drop"]"#), completas: c, sons: sons))
        #expect(try [7.7, 7.8].map { try valor(pausa, noCompasso: $0) } == [0.5, 0])
        // um som que ainda não foi preparado só não toca
        #expect(MontagemDaEscuta.montar(com(#""loops": [{"id": "y"}]"#), completas: c, sons: sons) != nil)
    }

    @Test("quem ouvia uma seção continua nela quando ela muda de lugar, e no mesmo compasso com outro BPM")
    func acompanhar() throws {
        let (a, b) = (documento("\(intro), \(drop), \(fim)"), documento("\(drop), \(intro), \(fim)"))
        let c = try camadas(a)
        let antes = try #require(MontagemDaEscuta.montar(a, completas: c, sons: [:])), depois = try #require(MontagemDaEscuta.montar(b, completas: c, sons: [:]))
        let noDrop = secaoEmAmostras + 5000
        #expect(depois.acompanhar(noDrop, de: antes) == (1, -secaoEmAmostras))
        #expect(depois.acompanhar(2 * secaoEmAmostras + 1, de: antes) == (1, 0))
        let semDrop = try #require(MontagemDaEscuta.montar(documento("\(intro), \(fim)"), completas: c, sons: [:]))
        #expect(semDrop.acompanhar(noDrop, de: antes) == (1, 0), "a seção saiu: fica onde estava")
        let rapido = documento("\(intro), \(drop), \(fim)", bpm: 150)
        let outro = CamadasDaEscuta(documento: rapido, bpm: 150, audios: [:], master: try audio(10) { _ in 0 })
        let novo = try #require(MontagemDaEscuta.montar(rapido, completas: outro, sons: [:]))
        let (escala, deslocamento) = novo.acompanhar(noDrop, de: antes)
        #expect(Int((Double(noDrop) * escala).rounded()) + deslocamento == secaoEmAmostras * 4 / 5 + 4000)
        #expect(antes.intervalo(daSecao: 1) == secaoEmAmostras..<(2 * secaoEmAmostras))
    }
}

@Suite("Escuta ao vivo: o mixer")
@MainActor
struct EscutaAoVivoNativaTests {
    private func tocar(_ e: EscutaAoVivoNativa, _ quadros: Int, bloco: Int = 512) -> [Float] {
        var saida: [Float] = []
        var (x, y) = ([Float](repeating: 0, count: bloco), [Float](repeating: 0, count: bloco))
        while saida.count < quadros {
            let n = min(bloco, quadros - saida.count)
            x.withUnsafeMutableBufferPointer { a in y.withUnsafeMutableBufferPointer { b in e.renderizar(esquerda: a.baseAddress!, direita: b.baseAddress!, quadros: n) } }
            saida += x.prefix(n)
        }
        return saida
    }

    private func maiorSalto(_ x: [Float]) -> Float { zip(x, x.dropFirst()).map { abs($1 - $0) }.max() ?? 0 }

    @Test("troca de partitura tocando: sem estalo, sem parar e com a posição levada junto; o áudio velho é solto")
    func troca() throws {
        let e = try EscutaAoVivoNativa()
        let (um, dois) = (try audio(100_000) { _ in 0.8 }, try audio(100_000) { _ in -0.4 })
        try e.publicar([TrechoDaEscuta(audio: um, posicao: 0, duracao: 100_000)], fim: 100_000)
        #expect(tocar(e, 1000).allSatisfy { $0 == 0 }, "parada, não soa")
        e.tocar(true)
        let comeco = tocar(e, 3000)
        #expect(comeco[2999] == 0.8 && e.posicao == 3000 && maiorSalto(comeco) < 0.01)
        try e.publicar([TrechoDaEscuta(audio: dois, posicao: 0, duracao: 100_000)], fim: 100_000, deslocamento: 50_000)
        #expect(e.posicao == 53_000 && e.partiturasEmUso == 2)
        let troca = tocar(e, 3000)
        #expect(troca[2999] == -0.4 && e.posicao == 56_000 && maiorSalto([0.8] + troca) < 0.01)
        e.recolher()
        #expect(e.partiturasEmUso == 1)
        e.tocar(false)
        let pausa = tocar(e, 2000)
        #expect(pausa.last == 0 && maiorSalto(pausa) < 0.01 && e.posicao == 56_220)
        #expect(tocar(e, 500).allSatisfy { $0 == 0 } && e.posicao == 56_220)
    }

    @Test("muitas edições antes de a thread de áudio chegar: vale a última, e os deslocamentos se somam")
    func pendentes() throws {
        let e = try EscutaAoVivoNativa()
        let som = try audio(1000) { _ in 0.1 }
        func publicar(_ d: Int, escala: Double = 1) throws {
            try e.publicar([TrechoDaEscuta(audio: som, posicao: 0, duracao: 1000)], fim: 1000, escala: escala, deslocamento: d)
        }
        try publicar(0)
        e.buscar(400)
        try publicar(100)
        try publicar(0, escala: 0.5)
        #expect(e.posicao == 250)
        _ = tocar(e, 10)
        for _ in 0..<50 { try publicar(1) }
        #expect(e.posicao == 300 && e.partiturasEmUso <= 2)
        _ = tocar(e, 10)
        #expect(e.posicao == 300)
        #expect(throws: (any Error).self) { try e.publicar([TrechoDaEscuta(audio: som, inicioNaFonte: 1, posicao: 0, duracao: 1000)], fim: 1000) }
        #expect(e.posicao == 300, "uma partitura recusada não muda nada")
    }

    @Test("editar sem parar enquanto a thread de áudio toca: nenhum buraco, nenhum estalo, e os áudios velhos são soltos")
    func edicoesEnquantoToca() async throws {
        let e = try EscutaAoVivoNativa()
        let n = 44_100
        let base = try audio(n + 44_100) { _ in 0.5 }
        // cada partitura tem também um áudio só dela, que precisa viver enquanto ela toca
        func deBase(_ ganho: Float) throws { try e.publicar([TrechoDaEscuta(audio: try audio(100) { _ in 0 }, posicao: 0, duracao: 100),
                                                             TrechoDaEscuta(audio: base, posicao: 0, duracao: n + 44_100, ganho: ganho)],
                                                            fim: n + 44_100, ciclo: 0..<n) }
        try deBase(1)
        e.buscar(1000)
        e.tocar(true)
        let audioDaPlaca = Task.detached { () -> (menor: Float, maior: Float, salto: Float) in
            var (x, y) = ([Float](repeating: 0, count: 256), [Float](repeating: 0, count: 256))
            var (menor, maior, salto, anterior) = (Float.infinity, -Float.infinity, Float(0), Float?.none)
            var bloco = 0
            while !Task.isCancelled {
                bloco += 1
                x.withUnsafeMutableBufferPointer { a in y.withUnsafeMutableBufferPointer { b in e.renderizar(esquerda: a.baseAddress!, direita: b.baseAddress!, quadros: 256) } }
                if bloco > 10 {  // depois da entrada do play
                    for v in x {
                        (menor, maior) = (min(menor, v), max(maior, v))
                        if let anterior { salto = max(salto, abs(v - anterior)) }
                        anterior = v
                    }
                }
                if bloco % 8 == 0 { usleep(200) }
            }
            return (menor, maior, salto)
        }
        for k in 0..<400 {
            try deBase(k % 2 == 0 ? 0.8 : 1)
            try await Task.sleep(for: .microseconds(300))
        }
        audioDaPlaca.cancel()
        let medida = await audioDaPlaca.value
        _ = tocar(e, 4096)
        #expect(medida.menor > 0.39 && medida.maior < 0.51 && medida.salto < 0.002, "\(medida)")
        e.recolher()
        #expect(e.partiturasEmUso == 1)
        #expect(e.tocando && e.posicao < n, "a repetição se perdeu numa edição")
    }

    @Test("uma edição bem no fim da seção repetida: a volta sai um pouco depois, mas no ponto certo")
    func edicaoNoFimDoCiclo() throws {
        let e = try EscutaAoVivoNativa()
        let som = [TrechoDaEscuta(audio: try audio(20_000) { Float($0) / 20_000 }, posicao: 0, duracao: 20_000)]
        func publicar() throws { try e.publicar(som, fim: 20_000, ciclo: 5000..<9000) }
        try publicar()
        e.buscar(5000)
        e.tocar(true)
        _ = tocar(e, 3900)
        try publicar()
        let depois = tocar(e, 2000, bloco: 100)
        #expect(e.posicao == 5000 + 5900 - 4000)
        #expect(abs(depois[1999] - Float(6899) / 20_000) < 1e-6 && maiorSalto(depois) < 0.005, "a volta tem a rampa do ciclo")
        e.recolher()
        #expect(e.partiturasEmUso == 1)
        // quem busca um ponto depois da seção continua dali
        e.buscar(12_000)
        _ = tocar(e, 2000)
        #expect(e.posicao == 14_000)
    }

    @Test("o ciclo repete na amostra certa; sem ele, a escuta para no fim da música")
    func cicloEFim() throws {
        let e = try EscutaAoVivoNativa()
        let rampa = try audio(20_000) { Float($0) / 20_000 }
        let tudo = [TrechoDaEscuta(audio: rampa, posicao: 0, duracao: 20_000)]
        try e.publicar(tudo, fim: 20_000, ciclo: 5000..<9000)
        e.buscar(5000)
        e.tocar(true)
        let volta = tocar(e, 10_000)
        #expect(e.posicao == 5000 + 10_000 % 4000)
        #expect(abs(volta[4000 + 200] - rampa.copiarCanal(0)[5200]) < 1e-6)
        try e.publicar(tudo, fim: 20_000)
        e.buscar(19_000)
        _ = tocar(e, 3000)
        #expect(!e.tocando && e.posicao == 20_000)
    }
}

@Suite("Escuta ao vivo: contra o render", .serialized)
struct EscutaContraORenderTests {
    private static func tom(_ segundos: Double, _ hz: Double, _ ganho: Double = 0.4) throws -> AudioNativo {
        // com um pulso por tempo, para um erro de posição aparecer
        try audio(Int(segundos * 44_100)) { Float(ganho * sin(2 * .pi * hz * Double($0) / 44_100) * exp(-Double($0 % 22_050) / 6000)) }
    }

    private static func analise() -> Analise {
        Analise(bpm: 120, tonalidade: Tonalidade(tonica: 0, modo: .maior), iniciosCompasso: (0...8).map { Double($0) * 2 },
                secoes: [Secao(id: "S1", rotulo: "a", compassoInicio: 0, compassos: 8, energia: 0.6, vocal: 0.5)], duracao: 16,
                notasBaixo: Array(repeating: 0, count: 8), acordes: [])
    }

    private static func texto(kit: String = "house", fx: String = "[]") -> String {
        """
        {"bpm": 124, "kit": "\(kit)", "secoes": [
          {"nome": "intro", "compassos": 4, "fonte": "S1", "bateria_original": true, "loops": [{"id": "h"}]},
          {"nome": "drop", "compassos": 8, "fonte": "S1", "bateria_original": true, "fx": \(fx),
           "loops": [{"id": "p", "volume": 0.7, "entra": 2, "sai": 6}, {"id": "b"}, {"id": "h", "volume": 0.8}]}
        ]}
        """
    }

    private static func renderizar(_ texto: String, buses: [String]) async throws -> (render: ResultadoDoRender, sons: [ChaveDoSom: SomDaEscuta]) {
        let motor = MotorNativo(threads: 4, cacheDeCompassosMB: 64)
        let plano = try Plano(json: LeitorJSON.ler(texto))
        let tabela = [LoopDoCatalogoDoRender(id: "p", audio: try tom(4, 1200), compassos: 2, ganho: 0.6, papel: .percussao),
                      LoopDoCatalogoDoRender(id: "b", audio: try tom(4.2, 90), compassos: 2, semitons: 2, ganho: 0.9, papel: .baixo),
                      LoopDoCatalogoDoRender(id: "h", audio: try tom(8.1, 500), compassos: 4, ganho: 0.8, papel: .harmonico)]
        let stems = StemsDoRender(vocal: try audio(16 * 44_100) { _ in 0 }, bateria: try tom(16, 300), loops: tabela)
        let render = try await motor.renderizar(analise: analise(), plano: plano, stems: stems,
                                                opcoes: OpcoesDeRender(buses: buses, metricas: false, flags: [LimitesDoPlano.flagDosSons, "F-VOZ-POR-SECAO"]))
        let preparo = PreparoDosSons(bpm: 124, funk: plano.kit == .funk, flags: [], reverb: nil)
        var sons: [ChaveDoSom: SomDaEscuta] = [:]
        for som in tabela {
            let pronto = try #require(try await MotorNativo.prepararSom(som, preparo))
            sons[ChaveDoSom(id: som.id, papel: nil)] = SomDaEscuta(audio: pronto, compassos: som.compassos, bus: SomDaEscuta.bus(som.papel), rms: NivelDaEscuta.rmsDoQueSoa(pronto))
        }
        return (render, sons)
    }

    private static func maiorDiferenca(_ a: AudioNativo, _ b: AudioNativo) -> Float {
        zip(a.copiarCanal(0), b.copiarCanal(0)).reduce(0) { max($0, abs($1.0 - $1.1)) }
    }

    @Test("a bateria original mais os loops ao vivo dão os buses que o motor renderiza, amostra a amostra, no mesmo tempo e volume")
    func igualAoRender() async throws {
        let texto = Self.texto()
        let (render, sons) = try await Self.renderizar(texto, buses: ["bateria", "baixo", "sintes", "escuta_bateria"])
        let d = DocumentoDoPlano(texto: texto)
        let c = CamadasDaEscuta(documento: d, bpm: 124, audios: ["bateria": try #require(render.buses["escuta_bateria"])], master: render.master)
        for bus in ["bateria", "baixo"] {
            let aoVivo = try EscutaAoVivoNativa.misturar(MontagemDaEscuta.somar(d, completas: c, sons: sons) { $0 == bus }.trechos, quadros: render.master.amostras)
            let doMotor = try #require(render.buses[bus])
            #expect(NivelDaEscuta.rms(doMotor) > 0.01)
            #expect(Self.maiorDiferenca(aoVivo, doMotor) < 0.003, "\(bus): \(Self.maiorDiferenca(aoVivo, doMotor))")
        }
        // o harmônico tem o reverb já em regime: bate depois que o do render encheu
        let h = try EscutaAoVivoNativa.misturar(MontagemDaEscuta.somar(d, completas: c, sons: sons) { $0 == "sintes" }.trechos, quadros: render.master.amostras)
        let sintes = try #require(render.buses["sintes"])
        let (a, b) = (try h.recorte(inicio: 16, fim: 22), try sintes.recorte(inicio: 16, fim: 22))
        let ganho = NivelDaEscuta.rms(b) / NivelDaEscuta.rms(a)
        let erro = zip(a.copiarCanal(0), b.copiarCanal(0)).reduce(0.0) { $0 + pow(Double($1.0) * ganho - Double($1.1), 2) }
        let energia = b.copiarCanal(0).reduce(0.0) { $0 + pow(Double($1), 2) }
        #expect(erro / energia < 0.02, "\(erro / energia)")
    }

    @Test("os buses da escuta levam o filtro da seção, ficam fora do render.json e não mudam o master")
    func busesDaEscuta() async throws {
        let texto = Self.texto(fx: #"["filtro_abrindo"]"#)
        let escuta = ["escuta_bateria", "escuta_harmonia", "escuta_chops"]
        let (com, sons) = try await Self.renderizar(texto, buses: ["bateria"] + escuta)
        let (sem, _) = try await Self.renderizar(texto, buses: ["bateria"])
        #expect(com.nomesDosBuses == sem.nomesDosBuses && com.json == sem.json)
        #expect(Self.maiorDiferenca(com.master, sem.master) == 0 && Set(com.buses.keys) == ["bateria", "escuta_bateria"])
        #expect(!sons.isEmpty)
        // no começo da varredura o filtro corta quase tudo; o bus comum sai sem ele
        let inicio = 4 * 240.0 / 124
        func nivel(_ bus: String) throws -> Double { NivelDaEscuta.rms(try #require(com.buses[bus]).recorte(inicio: inicio, fim: inicio + 0.4)) }
        #expect(try nivel("escuta_bateria") < 0.7 * nivel("bateria"))
    }

    @Test("no funk, o loop de bateria ao vivo ganha a pegada, no nível do bus do motor")
    func funk() async throws {
        let texto = Self.texto(kit: "funk")
        let (render, sons) = try await Self.renderizar(texto, buses: ["bateria", "escuta_bateria"])
        let d = DocumentoDoPlano(texto: texto)
        let c = CamadasDaEscuta(documento: d, bpm: 124, audios: ["bateria": try #require(render.buses["escuta_bateria"])], master: render.master)
        let aoVivo = try EscutaAoVivoNativa.misturar(MontagemDaEscuta.somar(d, completas: c, sons: sons) { $0 == "bateria" }.trechos, quadros: render.master.amostras)
        let db = 20 * log10(NivelDaEscuta.rms(aoVivo) / NivelDaEscuta.rms(try #require(render.buses["bateria"])))
        #expect(abs(db) < 2, "\(db) dB")
    }
}

@Suite("Escuta ao vivo: a mesa", .serialized)
struct EscutaDaMesaTests {
    @Test("o render completo traz o master e as camadas no nível dele; uma seção sozinha sai à parte; um plano com erro é recusado")
    func mesa() async throws {
        let bancada = try BancadaDoEditor()
        defer { bancada.apagar() }
        let pipeline = bancada.pipeline()
        let projeto = try await bancada.projetoComMusicaDeTeste(pipeline)
        var opcoes = OpcoesDoJob()
        opcoes.planejador = .regras
        opcoes.bpmAlvo = 124
        let planejado = try #require(try await executarNoEditor(pipeline, .planejar, projeto.id, opcoes).plano)
        let mesa = try await pipeline.abrirMesaDoEditor(projeto: projeto.id, opcoes: opcoes, comLetra: false)
        let texto = EscritorJSON.escrever(planejado, indentacao: 2)
        let d = DocumentoDoPlano(texto: texto)
        let (c, sons) = try await mesa.camadasDaEscuta(texto)
        let master = try #require(c.master)
        #expect(c.tocam(d) && c.picos.count == 600)
        #expect(MontagemDaEscuta.montar(d, completas: c, sons: sons)?.assentada == true)
        let soma = try EscutaAoVivoNativa.misturar(MontagemDaEscuta.somar(d, completas: c, sons: sons) { _ in true }.trechos, quadros: master.amostras)
        let db = 20 * log10(NivelDaEscuta.rms(soma) / NivelDaEscuta.rms(master))
        #expect(abs(db) < 0.1, "a soma ao vivo fica \(db) dB fora do master")

        let editado = try EdicaoDoPlano.aplicar([.moverSecao(1, para: 0)], em: texto).texto
        #expect(MontagemDaEscuta.montar(DocumentoDoPlano(texto: editado), completas: c, sons: sons)?.pendentes.isEmpty == true)
        let avulsa = try await mesa.camadasDaEscuta(texto, secao: 1)
        #expect(avulsa.master == nil && !avulsa.audios.isEmpty && avulsa.secoes.count == 1)
        await #expect(throws: ErroDaMesa.self) { _ = try await mesa.camadasDaEscuta("{") }
    }
}
