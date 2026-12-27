import Foundation
import PropertyBased
import Testing
@testable import RemixCore

/// Uma análise de 40 compassos de 2 s em Lá menor: S1 com Lá menor, Fá, Dó e Sol, S2 com Ré menor, Mi, e buracos sem harmonia.
private func analiseDeTeste(energia: Double = 0.7) -> Analise {
    let volta: [Acorde] = [.init(tonica: 9, qualidade: .menor), .init(tonica: 5, qualidade: .maior), .init(tonica: 0, qualidade: .maior), .init(tonica: 7, qualidade: .maior)]
    let ponte: [Acorde] = [.init(tonica: 2, qualidade: .menor), .init(tonica: 2, qualidade: .menor), .init(tonica: 4, qualidade: .maior), .init(tonica: -1, qualidade: .indefinida)]
    let acordes = (0..<40).map { k in k < 16 ? volta[k % 4] : k < 32 ? ponte[k % 4] : Acorde(tonica: -1, qualidade: .indefinida) }
    return Analise(bpm: 120, tonalidade: Tonalidade(tonica: 9, modo: .menor), iniciosCompasso: (0...40).map { Double($0) * 2 },
                   secoes: [Secao(id: "S1", rotulo: "a", compassoInicio: 0, compassos: 16, energia: energia, vocal: 1),
                            Secao(id: "S2", rotulo: "b", compassoInicio: 16, compassos: 16, energia: 0.4, vocal: 0.5),
                            Secao(id: "S3", rotulo: "c", compassoInicio: 32, compassos: 8, energia: 0.2, vocal: 0)],
                   duracao: 80, notasBaixo: acordes.map(\.tonica), acordes: acordes)
}

private func planoDeTeste(_ secoes: [(nome: String, compassos: Int, fonte: String)], kit: Kit = .house) -> Plano {
    var plano = Plano(bpm: 124, secoes: secoes.map { s in
        var secao = SecaoDoPlano(nome: s.nome, compassos: s.compassos)
        secao.fonte = s.fonte
        return secao
    })
    plano.kit = kit
    return plano
}

private func contexto(compassos: Int = 8, papel: PapelDaSecao = .drop, suingue: Double = 0, temposMudos: Double = 0,
                      acordes: [Acorde] = [.init(tonica: 9, qualidade: .menor), .init(tonica: 5, qualidade: .maior)]) -> ContextoMusical {
    ContextoMusical(bpm: 124, suingue: suingue, compassos: compassos, papel: papel, tom: Tonalidade(tonica: 9, modo: .menor),
                    acordes: (0..<max(1, compassos)).map { .init(acordes[$0 % acordes.count]) }, temposMudos: temposMudos, assinatura: "teste")
}

private func classe(_ altura: Int) -> Int { ((altura % 12) + 12) % 12 }

@Suite("Geração musical: composição (camadas 1 a 3)")
struct ComposicaoTests {
    @Test("a articulação pertence à peça e a peça ao ramo; o contrário não vale")
    func taxonomia() {
        #expect(UIDDePeca.caixaAro.pertence(a: .caixa) && UIDDePeca.caixaAro.pertence(a: .bateria) && UIDDePeca.caixa.pertence(a: .caixa))
        #expect(!UIDDePeca.caixa.pertence(a: .caixaAro) && !UIDDePeca.palma.pertence(a: .caixa) && !UIDDePeca.conga.pertence(a: .bateria))
        #expect(UIDDePeca.tomGrave.ancestral == .tom && UIDDePeca.tom.ancestral == .bateria && UIDDePeca.bateria.ancestral == nil)
        for (nome, peca, nota) in UIDDePeca.tabela {
            #expect(UIDDePeca(nome: nome) == peca && peca.nome == nome && peca.notaGM == nota)
        }
        #expect(Set(UIDDePeca.tabela.map(\.peca)).count == UIDDePeca.tabela.count)
    }

    @Test("o memento sobrevive ao JSON, cabe em 53 bits e só a camada regenerada muda de semente")
    func memento() {
        let antes = MementoDeSementes([.viradas: 3, .baixo: 999_999])
        #expect(MementoDeSementes(json: antes.paraDict()) == antes)
        #expect(MementoDeSementes().paraDict() == nil)
        #expect(MementoDeSementes(json: ["viradas": -1, "nada": 2, "baixo": 1.5]) == MementoDeSementes())
        let depois = antes.regenerando(.camada(.viradas))
        for camada in CamadaDaGeracao.allCases {
            let igual = antes.semente(camada, contexto: "x") == depois.semente(camada, contexto: "x")
            #expect(igual == (camada != .viradas), "\(camada)")
            #expect(depois.semente(camada, contexto: "x") < 1 << 53)
        }
        #expect(antes.regenerando(.camada(.baixo))[.baixo] == 0)
        #expect(antes.regenerando(.groove).escolhas == [.viradas: 3, .baixo: 999_999, .sistema: 1, .acentos: 1])
    }

    @Test("a correlação separa desenhos: igual dá 1, o complemento dá -1 e o padrão sem desenho dá 0")
    func correlacao() {
        let contra = (0..<16).map { $0 % 4 == 2 ? 1.0 : 0 }, chao = (0..<16).map { $0 % 4 == 0 ? 1.0 : 0 }
        let clave = ClaveRitmica(ataques: contra)
        #expect(abs(clave.correlacao(com: contra) - 1) < 1e-9)
        #expect(abs(clave.correlacao(com: contra.map { 1 - $0 }) + 1) < 1e-9)
        #expect(clave.correlacao(com: chao) < 0 && clave.correlacao(com: [Double](repeating: 1, count: 16)) == 0)
        #expect(clave.espacoLivre(para: chao) == 1 && clave.espacoLivre(para: contra) == 0)
    }

    @Test("a clave medida acha os passos em que o som ataca, nos dois canais e com a grade atrasada")
    func claveMedida() throws {
        let taxa = 44_100.0, passos = [0, 3, 6, 10, 12], atraso = 0.31
        let audio = try AudioNativo.construir(canais: 2, amostras: Int(taxa * 9), taxa: taxa) { _, x in
            for i in x.indices { x[i] = 0.0005 * sin(Float(i) * 0.05) }
            for compasso in 0..<4 {
                for passo in passos {
                    let inicio = Int((atraso + Double(compasso) * 2 + Double(passo) * 0.125) * taxa)
                    for n in 0..<3000 { x[inicio + n] += 0.5 * exp(-Float(n) / 700) * sin(Float(n) * 0.06) }
                }
            }
        }
        let clave = ClaveRitmica.medir(audio, inicios: (0...4).map { atraso + Double($0) * 2 }, compassos: 0..<4)
        #expect(clave.ataques.indices.filter { clave.ataques[$0] > 0.4 } == passos)
        #expect(ClaveRitmica.medir(audio, inicios: [0, 2], compassos: 5..<9).vazia)
    }

    @Test("todo estilo carrega, tem todas as camadas e toca em todos os papéis de seção", arguments: EstilosMusicais.ids)
    func estilos(id: String) throws {
        let estilo = try EstilosMusicais.ler(id)
        #expect(estilo.id == id)
        for camada in TipoDeInstrumento.bateria.camadas { #expect(try #require(estilo.bateria.grafo(camada)).padroes.count >= 3, "\(camada)") }
        for papel in PapelDaSecao.allCases {
            let toques = GeradorDeBateria(estilo: estilo).gerar(contexto(papel: papel), pedido: PedidoDeGeracao(intensidade: 80))
            #expect(!toques.isEmpty || papel == .breakdown || papel == .breque, "\(papel)")
            for camada in [CamadaDaGeracao.baixo, .teclas, .pad] {
                let gerador = try #require(GeradorMelodico(estilo: estilo, camada: camada))
                #expect(!gerador.gerar(contexto(papel: papel), pedido: PedidoDeGeracao()).notas.isEmpty, "\(camada) em \(papel)")
            }
        }
    }

    @Test("gerar de novo só as viradas não muda o groove fora delas, e gerar uma camada não toca nas outras")
    func camadasIndependentes() throws {
        let gerador = GeradorDeBateria(estilo: try EstilosMusicais.ler("house")), onde = contexto(compassos: 16)
        let pedido = PedidoDeGeracao(complexidade: 60, intensidade: 80, viradas: 0)
        let original = gerador.gerar(onde, pedido: pedido)
        for camada in [CamadaDaGeracao.base, .sistema, .acentos, .percussao] {
            var mudou = false
            for vez in 1...6 {
                var outro = pedido
                outro.memento = MementoDeSementes([camada: vez])
                let novo = gerador.gerar(onde, pedido: outro)
                // onde a camada trocada bate a mesma peça no mesmo pulso de outra, os dois toques já eram um só
                let dela = (novo + original).filter { $0.camada == camada }
                func outras(_ toques: [ToqueDePeca]) -> [ToqueDePeca] {
                    toques.filter { t in t.camada != camada && !dela.contains { $0.inicio == t.inicio && $0.peca == t.peca } }
                }
                #expect(outras(novo) == outras(original), "\(camada)")
                mudou = mudou || novo != original
            }
            #expect(mudou, "\(camada) nunca mudou")
        }
        var comViradas = pedido
        comViradas.viradas = 100
        for vez in 0..<4 {
            comViradas.memento = MementoDeSementes([.viradas: vez])
            let novo = gerador.gerar(onde, pedido: comViradas)
            // as frases do house têm 8 compassos: só o último de cada uma pode mudar (fora o prato da chegada, que é da virada)
            let foraDaVirada = { (t: ToqueDePeca) in (t.inicio / Pulso.compasso) % 8 != 7 && t.camada != .viradas }
            #expect(novo.filter(foraDaVirada) == original.filter(foraDaVirada))
        }
    }

    @Test("a virada termina na chegada, só tira as peças que não mantém e recua quando o render cala o fim")
    func viradas() throws {
        let estilo = try EstilosMusicais.ler("pop")
        for mudo in [0.0, 1, 2] {
            let onde = contexto(compassos: 8, temposMudos: mudo)
            let gerador = GeradorDeViradas(grafo: estilo.bateria.viradas, regras: estilo.bateria.regras)
            for semente in 0..<12 {
                var sorteio = Pcg64(semente: UInt64(semente))
                for virada in gerador.gerar(onde, x: 0.8, y: 0.9, quantidade: 100, sorteio: &sorteio) {
                    let fim = virada.janela.upperBound
                    #expect(fim == 4 * Pulso.compasso || fim == onde.fimMusical)
                    #expect(virada.toques.allSatisfy { virada.janela.contains($0.inicio) })
                    let groove = [ToqueDePeca(inicio: fim - 1, peca: .bumbo, forca: 1, camada: .base), ToqueDePeca(inicio: 0, peca: .prato, forca: 1, camada: .acentos)]
                    let sobraram = GeradorDeViradas.sobrepor([virada], a: groove).filter { $0.camada != .viradas }
                    #expect(sobraram.contains(groove[1]) && sobraram.contains(groove[0]) == virada.mantem.contains(.bumbo))
                }
            }
        }
    }

    @Test("menos viradas só tira viradas: as que ficam são as mesmas")
    func quantidadeDeViradas() throws {
        let estilo = try EstilosMusicais.ler("trap"), onde = contexto(compassos: 32)
        let gerador = GeradorDeViradas(grafo: estilo.bateria.viradas, regras: estilo.bateria.regras)
        func gerar(_ quantidade: Double) -> [ViradaGerada] {
            var sorteio = Pcg64(semente: 7)
            return gerador.gerar(onde, x: 0.5, y: 0.7, quantidade: quantidade, sorteio: &sorteio)
        }
        let todas = gerar(100), algumas = gerar(40)
        #expect(gerar(0).isEmpty && algumas.count < todas.count && !algumas.isEmpty)
        #expect(algumas.allSatisfy(todas.contains))
    }

    @Test("o suingue atrasa só as semicolcheias ímpares, e nada começa no silêncio do fim")
    func metrica() {
        let metrica = AdaptacaoMetrica(contexto(compassos: 2, suingue: 0.25, temposMudos: 1))
        #expect(metrica.pulso(passo: 4) == 480 && metrica.pulso(passo: 5) == 630)
        #expect(metrica.janela(passo: 28, passos: 1) == nil)
        #expect(metrica.janela(passo: 26, passos: 8)! == (26 * 120, 240))
    }
}

@Suite("Geração musical: harmonia (camadas 4 e 5)")
struct HarmoniaGeradaTests {
    @Test("a nota abstrata lê a escrita dos estilos e recusa o resto")
    func escrita() {
        #expect(NotaAbstrata(texto: "8") == .acorde(8) && NotaAbstrata(texto: "-5") == .acorde(-5) && NotaAbstrata(texto: "*") == .acordeInteiro)
        #expect(NotaAbstrata(texto: "p-1") == .referencia(.proxima, .semitons(-1)) && NotaAbstrata(texto: "a+e2") == .referencia(.anterior, .daEscala(2)))
        #expect(NotaAbstrata(texto: "v3") == .voz(3))
        for ruim in ["", "0", "+5", "p1", "p-", "v0", "x", "p-e", "99"] { #expect(NotaAbstrata(texto: ruim) == nil, "\(ruim)") }
    }

    @Test("a escala troca o grau vizinho pela nota do acorde: Mi maior em Lá menor usa Sol#")
    func escala() {
        let escala = Escala(tom: Tonalidade(tonica: 9, modo: .menor), acorde: .init(Acorde(tonica: 4, qualidade: .maior)))
        #expect(escala.contem(8) && !escala.contem(7) && escala.classes.count == 7)
        #expect(escala.andar(de: 64, passos: 1) == 65 && escala.andar(de: 69, passos: -1) == 68)
    }

    private func concretizar(_ notas: [String], _ c: ContextoMusical, tessitura: ClosedRange<Int> = 28...50, centro: Int = 36) -> [Int] {
        let eventos = notas.enumerated().map { i, n in EventoAbstrato(inicio: i * Pulso.seminima, duracao: 240, forca: 0.8, nota: NotaAbstrata(texto: n)!) }
        return ConcretizadorHarmonico(contexto: c, tessitura: tessitura, centro: centro).concretizar(eventos).map(\.altura)
    }

    @Test("os graus viram altura com a oitava certa, e a aproximação mira a próxima nota, do acorde seguinte")
    func graus() {
        #expect(concretizar(["1", "3", "5", "8"], contexto()) == [33, 36, 40, 45])
        #expect(concretizar(["1", "5", "8", "p-1", "1"], contexto()) == [33, 40, 45, 40, 41])
        #expect(concretizar(["1", "a+2", "a+e1", "1"], contexto()) == [33, 35, 36, 33])
        #expect(concretizar(["1", "1", "1", "p-1"], contexto(compassos: 1)).count == 4, "sem próxima nota, a aproximação vira a tônica")
    }

    @Test("o grupo inteiro muda de oitava para caber, e a oitava ligada continua a 12 semitons")
    func passadas() {
        let alto = concretizar(["1", "5", "8"], contexto(), tessitura: 40...60, centro: 36)
        #expect(alto == [45, 52, 57])
        let apertado = concretizar(["1", "8", "10"], contexto(), tessitura: 33...46)
        #expect(apertado.allSatisfy((33...46).contains) && apertado[1] - apertado[0] == 12)
    }

    @Test("sem terça conhecida, o acorde de quinta não inventa uma")
    func acordeDeQuinta() {
        let quinta = contexto(acordes: [Acorde(tonica: 9, qualidade: .cinco)])
        #expect(concretizar(["1", "3", "5"], quinta).allSatisfy { [9, 4].contains(classe($0)) })
    }

    @Test("a condução dos acordes mexe pouco: a voz de cima anda no máximo uma quinta de um acorde para o outro")
    func vozes() throws {
        let volta: [Acorde] = [.init(tonica: 9, qualidade: .menor), .init(tonica: 5, qualidade: .maior), .init(tonica: 0, qualidade: .maior), .init(tonica: 7, qualidade: .maior)]
        let regra = RegraDasVozes(contexto: contexto(compassos: 8, acordes: volta), aberturas: [[1, 3, 5], [1, 3, 5, 7]], maximo: 4, tessitura: 52...81, centro: 65)
        for semente in 0..<8 {
            var sorteio = Pcg64(semente: UInt64(semente))
            let vozes = regra.conduzir(&sorteio)
            #expect(vozes.count == 8)
            for (a, b) in zip(vozes, vozes.dropFirst()) { #expect(abs(try #require(a.last) - (try #require(b.last))) <= 7) }
            for (k, notas) in vozes.enumerated() {
                #expect(Set(volta[k % 4].notasDeTeste).isSubset(of: Set(notas.map(classe))), "compasso \(k)")
            }
        }
    }

    @Test("propriedade: em qualquer música, o baixo é uma nota por vez, na extensão, e nada toca no silêncio; as teclas ficam no acorde ou na escala")
    func propriedade() async {
        let qualidades: [QualidadeDoAcorde] = [.maior, .menor, .cinco, .indefinida]
        await propertyCheck(count: 60, input: Gen.int(in: 0...11), Gen.bool, Gen.int(in: -1...11).array(of: 1...8), Gen.int(in: 1...20), Gen.int(in: 0...100),
                            Gen.int(in: 0...9999)) { tonica, maior, raizes, compassos, medida, semente in
            let acordes = raizes.enumerated().map { Acorde(tonica: $1, qualidade: $1 < 0 ? .indefinida : qualidades[($0 + semente) % 4]) }
            var plano = planoDeTeste([("drop", compassos, "S1"), ("break", compassos, "")])
            plano.tom = Tonalidade(tonica: tonica, modo: maior ? .maior : .menor)
            plano.transporSemitons = semente % 7 - 3
            plano.swing = Double(semente % 5) / 12.5
            if semente % 2 == 0 { plano.secoes[0].fx = [.pausaAntesDoDrop] }
            let analise = Analise(bpm: 120, tonalidade: Tonalidade(tonica: tonica, modo: .menor), iniciosCompasso: (0...raizes.count).map(Double.init),
                                  secoes: [Secao(id: "S1", rotulo: "a", compassoInicio: 0, compassos: raizes.count, energia: 0.5, vocal: 1)],
                                  duracao: Double(raizes.count), notasBaixo: raizes, acordes: acordes)
            let preparo = PreparoDaGeracao(plano: plano, analise: analise)
            for tipo in TipoDeInstrumento.allCases {
                for (i, id) in EstilosMusicais.ids.enumerated() where (i + semente) % 3 == 0 {
                    var instrumento = InstrumentoDoPlano(tipo: tipo)
                    instrumento.estilo = id
                    instrumento.complexidade = medida
                    instrumento.intensidade = 100 - medida
                    instrumento.memento = MementoDeSementes([.baixo: semente, .teclas: semente, .viradas: semente])
                    for secao in 0...1 {
                        guard let parte = preparo.parte(instrumento, naSecao: secao) else { Issue.record("sem parte"); continue }
                        #expect(parte == preparo.parte(instrumento, naSecao: secao))
                        #expect(parte.notas.allSatisfy { $0.inicio >= 0 && $0.duracao > 0 && $0.inicio < parte.fimMusical && (0...1).contains($0.forca) })
                        guard tipo != .bateria else { continue }
                        #expect(parte.notas.allSatisfy { $0.fim <= parte.fimMusical })
                        let contexto = preparo.contexto(secao), estilo = EstilosMusicais.estilo(id)!
                        let regras = tipo == .baixo ? estilo.baixo : tipo == .teclas ? estilo.teclas : estilo.pad
                        #expect(parte.notas.allSatisfy { (regras.tessitura[0]...regras.tessitura[1]).contains($0.altura) })
                        if tipo == .baixo {
                            #expect(zip(parte.notas, parte.notas.dropFirst()).allSatisfy { $0.fim <= $1.inicio })
                        } else {
                            // a antecipada já toca o acorde seguinte
                            #expect(parte.notas.allSatisfy { contexto.escala(em: $0.inicio).contem($0.altura) || contexto.escala(em: min($0.fim, contexto.fim - 1)).contem($0.altura) })
                        }
                    }
                }
            }
        }
    }

    @Test("sem acordes nem fonte, a parte toca na tônica do tom do remix")
    func semHarmonia() throws {
        let analise = analiseDeTeste()
        let preparo = PreparoDaGeracao(plano: planoDeTeste([("drop", 4, "S3")]), analise: analise)
        #expect(preparo.contexto(0).acorde(noCompasso: 0).tonica == 9)
        var muda = analise
        muda.acordes = []
        muda.notasBaixo = []
        #expect(PreparoDaGeracao(plano: planoDeTeste([("drop", 4, "")]), analise: muda).contexto(0).acorde(noCompasso: 2).tonica == 9)
    }

    @Test("a intro sem fonte usa a harmonia da seção mais forte, igual no preview dela sozinha, e dois drops iguais tocam o mesmo")
    func fontes() throws {
        let preparo = PreparoDaGeracao(plano: planoDeTeste([("intro", 8, ""), ("drop_1", 8, "S1"), ("break", 8, "S2"), ("drop_2", 8, "S1")]), analise: analiseDeTeste())
        #expect(preparo.contexto(0).acordes.map(\.tonica) == [9, 5, 0, 7, 9, 5, 0, 7])
        let sozinha = PreparoDaGeracao(plano: planoDeTeste([("intro", 8, "")]), analise: analiseDeTeste())
        #expect(sozinha.parte(InstrumentoDoPlano(tipo: .baixo), naSecao: 0)?.notas == preparo.parte(InstrumentoDoPlano(tipo: .baixo), naSecao: 0)?.notas)
        for tipo in TipoDeInstrumento.allCases {
            let a = try #require(preparo.parte(InstrumentoDoPlano(tipo: tipo), naSecao: 1)), b = try #require(preparo.parte(InstrumentoDoPlano(tipo: tipo), naSecao: 3))
            #expect(a.notas == b.notas && a.sementeDoToque == b.sementeDoToque)
        }
    }
}

private extension Acorde {
    var notasDeTeste: [Int] { PerfilHarmonico.notasDoAcorde(self).sorted() }
}

@Suite("Geração musical: MIDI dos instrumentos")
struct MIDIDosInstrumentosTests {
    /// As faixas de um SMF: o nome e os pares (pulso, bytes) de cada uma.
    private func faixas(_ dados: Data) throws -> [(nome: String, eventos: [(pulso: Int, bytes: [UInt8])])] {
        let b = [UInt8](dados)
        var i = 14, saida: [(nome: String, eventos: [(pulso: Int, bytes: [UInt8])])] = []
        while i < b.count {
            #expect(Array(b[i..<i + 4]) == Array("MTrk".utf8))
            let n = b[(i + 4)..<(i + 8)].reduce(0) { $0 << 8 | Int($1) }
            var j = i + 8, pulso = 0, nome = "", eventos: [(pulso: Int, bytes: [UInt8])] = []
            let fim = j + n
            while j < fim {
                var delta = 0
                while b[j] & 0x80 != 0 { delta = delta << 7 | Int(b[j] & 0x7F); j += 1 }
                pulso += delta << 7 | Int(b[j]); j += 1
                if b[j] == 0xFF {
                    let tamanho = Int(b[j + 2])
                    if b[j + 1] == 3 { nome = String(decoding: b[(j + 3)..<(j + 3 + tamanho)], as: UTF8.self) }
                    j += 3 + tamanho
                } else {
                    let tamanho = b[j] & 0xF0 == 0xC0 ? 2 : 3
                    eventos.append((pulso, Array(b[j..<j + tamanho]))); j += tamanho
                }
            }
            saida.append((nome, eventos)); i = fim
        }
        return saida
    }

    @Test("uma faixa por músico entra depois das que existiam, sem mudar os bytes delas, e toda nota ligada é solta")
    func faixasNovas() throws {
        let vazia: [UInt8] = Array("MTrk".utf8) + [0, 0, 0, 4, 0, 0xFF, 0x2F, 0]
        let original = Data(Array("MThd".utf8) + [0, 0, 0, 6, 0, 1, 0, 1, 1, 0xE0] + vazia)
        var plano = planoDeTeste([("drop", 8, "S1"), ("break", 8, "S2")])
        plano.secoes[0].instrumentos = TipoDeInstrumento.allCases.map(InstrumentoDoPlano.init(tipo:))
        plano.secoes[1].instrumentos = [InstrumentoDoPlano(tipo: .baixo)]
        let partes = PreparoDaGeracao(plano: plano, analise: analiseDeTeste()).partes()
        #expect(partes.count == 5)
        let novo = try MIDIDosInstrumentos.acrescentar(partes, a: original, compassosPorSecao: [8, 8])
        #expect(novo[14..<original.count] == original[14...] && novo[0..<10] == original[0..<10] && novo[11] == 5)
        let lidas = try faixas(novo)
        #expect(lidas.map(\.nome) == ["", "Baixo", "Teclas", "Pad e cordas", "Bateria e percussão"])
        for faixa in lidas.dropFirst() {
            var soando: [UInt8: Int] = [:]
            for evento in faixa.eventos {
                if evento.bytes[0] & 0xF0 == 0x90 { soando[evento.bytes[1], default: 0] += 1 }
                if evento.bytes[0] & 0xF0 == 0x80 { soando[evento.bytes[1], default: 0] -= 1 }
            }
            #expect(soando.values.allSatisfy { $0 == 0 })
        }
        #expect(lidas[1].eventos.contains { $0.pulso >= 8 * 1920 && $0.bytes[0] == 0x91 })
        #expect(throws: ErroDoMIDI.arquivoInvalido) { try MIDIDosInstrumentos.acrescentar(partes, a: Data([1, 2]), compassosPorSecao: [8, 8]) }
    }

    @Test("um plano sem músicos ganha baixo e acordes de sugestão; com músicos, não")
    func sugestoes() {
        var plano = planoDeTeste([("drop", 8, "S1"), ("break", 8, "S2")])
        #expect(PreparoDaGeracao(plano: plano, analise: analiseDeTeste()).sugestoes().map(\.tipo) == [.baixo, .teclas, .baixo, .teclas])
        plano.secoes[0].instrumentos = [InstrumentoDoPlano(tipo: .pad)]
        #expect(PreparoDaGeracao(plano: plano, analise: analiseDeTeste()).sugestoes().isEmpty)
    }
}
