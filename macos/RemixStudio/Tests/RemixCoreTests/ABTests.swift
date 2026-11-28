import Foundation
import Synchronization
import PropertyBased
import Testing
@testable import RemixCore

// Tarefas 9.3 a 9.6: sessão A/B em disco, preparo (loudness e sorteio), resumo estatístico e a Property 34 (A/B cego e reproduzível).

// MARK: - Apoio

private let baseOrigem = OrigemAB(perfil: "v1")
private let candidataOrigem = OrigemAB(perfil: "v2", flags: ["F-GRAVE-DUCK"])

private func estimulosFalsos(pares: Int, lufs: Double = -14) -> [EstimuloAB] {
    (0..<(2 * pares)).map { i in
        EstimuloAB(id: "e\(i + 1)", musica: "Música \(i / 2 + 1)", versaoDoPlano: 1, origem: i % 2 == 0 ? baseOrigem : candidataOrigem,
                   trecho: TrechoAB(inicioS: 30, fimS: 38), lufs: lufs, ganhoDB: 0, lufsIgualado: lufs, arquivo: "estimulos/e\(i + 1).wav")
    }
}

private func pedidoFalso(tipo: TipoDeSessaoAB, semente: UInt64, pares: Int, repeticoes: Int = 3, controles: Int = 2) -> PedidoDeSessaoAB {
    let url = URL(fileURLWithPath: "/nao/existe.wav")
    let trecho = TrechoAB(inicioS: 30, fimS: 38)
    return PedidoDeSessaoAB(tipo: tipo, semente: semente, pares: (0..<pares).map {
        ParAB(musica: "Música \($0 + 1)", linhaDeBase: ComponenteAB(origem: baseOrigem, versaoDoPlano: 1, arquivo: url, trecho: trecho),
              candidata: ComponenteAB(origem: candidataOrigem, versaoDoPlano: 1, arquivo: url, trecho: trecho))
    }, repeticoes: repeticoes, controles: controles)
}

private func sessaoFalsa(tipo: TipoDeSessaoAB, semente: UInt64 = 1, pares: Int = 2, repeticoes: Int = 3, controles: Int = 2) -> SessaoAB {
    let estimulos = estimulosFalsos(pares: pares)
    return SessaoAB(id: UUID(), tipo: tipo, semente: semente, criadaEm: Date(timeIntervalSince1970: 1_800_000_000),
                    comparacao: ComparacaoAB(linhaDeBase: baseOrigem, candidata: candidataOrigem), estimulos: estimulos,
                    ensaios: PreparoAB.sortear(pedidoFalso(tipo: tipo, semente: semente, pares: pares, repeticoes: repeticoes, controles: controles), estimulos: estimulos))
}

private func pastaTemporaria() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appending(path: "ab-\(UUID().uuidString)", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

// MARK: - Estatística (9.5)

@Suite("Binomial exata e Clopper-Pearson")
struct BinomialTests {
    @Test("a tabela do design: 7 de 8 (p ≈ 0,035), 10 de 12 (p ≈ 0,019) e 12 de 16 (p ≈ 0,038)")
    func tabelaDoDesign() {
        #expect(Binomial.caudaSuperior(7, n: 8) == 0.03515625)
        #expect(Binomial.caudaSuperior(10, n: 12) == 0.019287109375)
        #expect(Binomial.caudaSuperior(12, n: 16) == 0.0384063720703125)
        // e são as menores contagens com p ≤ 0,05
        for (n, minimo) in [(8, 7), (12, 10), (16, 12)] {
            #expect(Binomial.caudaSuperior(minimo, n: n) <= 0.05)
            #expect(Binomial.caudaSuperior(minimo - 1, n: n) > 0.05, "n = \(n)")
        }
    }

    @Test("Clopper-Pearson bate com scipy.stats.binomtest(...).proportion_ci(method='exact')")
    func clopperPearsonContraOScipy() throws {
        // valores do scipy 1.x: (k, n, p da cauda superior, inferior, superior)
        let casos: [(Int, Int, Double, Double, Double)] = [
            (7, 8, 0.03515625, 0.4734903291248362, 0.9968402764687477),
            (10, 12, 0.019287109375, 0.5158622513139235, 0.9791374745403382),
            (12, 16, 0.0384063720703125, 0.4762291801038724, 0.9273379617471178),
            (0, 5, 1.0, 0.0, 0.5218237501049814),
            (5, 5, 0.03125, 0.47817624989501856, 1.0),
            (3, 10, 0.9453125, 0.06673951117773447, 0.652452850060008),
            (20, 40, 0.5626853438097896, 0.3380178137372346, 0.6619821862627654),
            (55, 100, 0.18410080866334802, 0.44728018877395, 0.6496797707603279),
        ]
        for (k, n, p, baixo, alto) in casos {
            let ic = try #require(Binomial.clopperPearson(k, n: n))
            #expect(abs(Binomial.caudaSuperior(k, n: n) - p) < 1e-12, "p de \(k)/\(n)")
            #expect(abs(ic.lowerBound - baixo) < 1e-9, "limite inferior de \(k)/\(n): \(ic.lowerBound)")
            #expect(abs(ic.upperBound - alto) < 1e-9, "limite superior de \(k)/\(n): \(ic.upperBound)")
        }
        #expect(Binomial.clopperPearson(0, n: 0) == nil)
    }

    @Test("propriedades da cauda: complemento, simetria em p = 0,5, monotonia e soma 1")
    func propriedadesDaCauda() async {
        await propertyCheck(count: 200, input: Gen.int(in: 0...200), Gen.int(in: 0...200)) { n, k0 in
            let k = n == 0 ? 0 : k0 % (n + 1)
            #expect(abs(Binomial.caudaSuperior(k, n: n) + Binomial.caudaInferior(k - 1, n: n) - 1) < 1e-12)
            #expect(abs(Binomial.caudaSuperior(k, n: n) - Binomial.caudaInferior(n - k, n: n)) < 1e-12)
            if k > 0 { #expect(Binomial.caudaSuperior(k, n: n) <= Binomial.caudaSuperior(k - 1, n: n)) }
            #expect(Binomial.caudaSuperior(0, n: n) == 1)
            if let ic = Binomial.clopperPearson(k, n: n) {
                let proporcao = Double(k) / Double(n)
                #expect(ic.lowerBound <= proporcao && proporcao <= ic.upperBound)
                #expect(ic.lowerBound >= 0 && ic.upperBound <= 1)
            }
        }
    }
}

@Suite("Resumo da sessão A/B")
struct ResumoTests {
    /// Responde todos os ensaios com uma regra e revela.
    private func respondida(_ sessao: SessaoAB, _ regra: (EnsaioAB, SessaoAB) -> RespostaAB) -> SessaoAB {
        var s = sessao
        for i in s.ensaios.indices { s.ensaios[i].resposta = regra(s.ensaios[i], s) }
        s.revelada = true
        return s
    }

    /// Resposta de preferência que sempre escolhe a candidata no geral e dá `nota` ao sintoma `grave` a favor dela.
    private func favoravel(_ ensaio: EnsaioAB, _ s: SessaoAB, notas: [Criterio: Int] = [.grave: 2]) -> RespostaAB {
        let candidataEmY = s.ehCandidata(ensaio.y ?? "")
        var sintomas: [String: Int] = [:]
        for (c, n) in notas { sintomas[c.rawValue] = candidataEmY ? n : -n }  // +: Y melhor
        return RespostaAB(preferido: candidataEmY ? .y : .x, sintomas: sintomas)
    }

    @Test("a candidata vence sempre: vitórias contadas, controles fora e p da binomial")
    func candidataVenceSempre() {
        let sessao = sessaoFalsa(tipo: .preferencia, pares: 4, repeticoes: 3, controles: 2)  // 12 ensaios válidos + 2 controles
        let s = respondida(sessao) { e, s in e.controle ? RespostaAB(preferido: .x) : favoravel(e, s) }
        let r = resumir(s)
        #expect(r.ensaiosContados == 12 && r.controlesRespondidos == 2)
        let geral = r.criterios[.geral]!
        #expect(geral.vitorias == 12 && geral.derrotas == 0 && geral.empates == 0 && geral.n == 12)
        #expect(geral.proporcao == 1.0)
        #expect(geral.pMelhora == Binomial.caudaSuperior(12, n: 12))
        #expect(geral.pPiora == 1.0)  // P(X ≥ 0)
        #expect(r.criterios[.grave]!.vitorias == 12)
        #expect(r.criterios[.voz]!.n == 0 && r.criterios[.voz]!.empates == 12 && r.criterios[.voz]!.proporcao == nil)
        #expect(r.viesDeLado == 1.0)  // os dois controles escolheram X
        #expect(r.consistencia == 1.0)
    }

    @Test("empates (sem preferência e nota 0) ficam fora de n; derrotas contam para pPiora")
    func empatesEDerrotas() {
        let sessao = sessaoFalsa(tipo: .preferencia, pares: 2, repeticoes: 4, controles: 0)  // 8 ensaios
        var contador = 0
        let s = respondida(sessao) { e, s in
            contador += 1
            switch contador % 4 {
            case 0: return RespostaAB(preferido: nil, sintomas: ["grave": 0])                  // empate
            case 1, 2: return favoravel(e, s, notas: [.voz: -1])                               // candidata vence no geral e perde em voz
            default:
                let candidataEmY = s.ehCandidata(e.y ?? "")
                return RespostaAB(preferido: candidataEmY ? .x : .y, sintomas: ["voz": candidataEmY ? -2 : 2])   // candidata perde
            }
        }
        let r = resumir(s)
        let geral = r.criterios[.geral]!
        #expect(geral.empates == 2 && geral.vitorias == 4 && geral.derrotas == 2 && geral.n == 6)
        #expect(abs(geral.proporcao! - 4.0 / 6) < 1e-15)
        #expect(geral.pPiora == Binomial.caudaSuperior(2, n: 6))
        #expect(r.criterios[.voz]!.derrotas == 6 && r.criterios[.voz]!.vitorias == 0)
        #expect(r.criterios[.voz]!.pPiora == Binomial.caudaSuperior(6, n: 6))
    }

    @Test("o lado da candidata não muda o resultado: escolher sempre X dá metade de vitórias")
    func escolherSempreX() {
        let sessao = sessaoFalsa(tipo: .preferencia, pares: 3, repeticoes: 4, controles: 0)
        let r = resumir(respondida(sessao) { _, _ in RespostaAB(preferido: .x) })
        let geral = r.criterios[.geral]!
        #expect(geral.vitorias == 6 && geral.derrotas == 6)  // R par: a candidata fica metade das vezes em X
    }

    @Test("estímulo ausente descarta só os ensaios que o usam, e o resumo conta quantos")
    func estimuloAusente() {
        let sessao = sessaoFalsa(tipo: .preferencia, pares: 2, repeticoes: 2, controles: 0)
        let s = respondida(sessao) { e, s in favoravel(e, s) }
        let ausentes: Set<String> = ["e1"]  // linha de base do primeiro par: invalida os 2 ensaios desse par
        let r = resumir(s, ausentes: ausentes)
        #expect(r.descartados == 2 && r.ensaiosContados == 2)
        #expect(s.ensaiosInvalidos(ausentes: ausentes).count == 2)
        #expect(resumir(s).descartados == 0)
    }

    @Test("ABX: acertos, p da cauda superior e a decisão de paridade com α = 0,05")
    func abx() {
        let sessao = sessaoFalsa(tipo: .abx, pares: 4, repeticoes: 2, controles: 0)  // 8 ensaios
        func ate(_ acertos: Int) -> ResumoAB {
            var restantes = acertos
            return resumir(respondida(sessao) { e, _ in
                let certo: PosicaoAB = e.x == e.a ? .a : .b
                if restantes > 0 { restantes -= 1; return RespostaAB(xE: certo) }
                return RespostaAB(xE: certo == .a ? .b : .a)
            })
        }
        let sete = ate(7).abx!
        #expect(sete.acertos == 7 && sete.n == 8 && sete.p == 0.03515625 && !sete.aprovada)  // distinguiu: paridade reprovada
        let seis = ate(6).abx!
        #expect(seis.p == Binomial.caudaSuperior(6, n: 8) && seis.aprovada)                     // 6 de 8: p ≈ 0,145, não distinguiu
        let quatro = ate(4).abx!
        #expect(quatro.aprovada && quatro.proporcao == 0.5)
    }

    @Test("regra de aprovação: alvo com p ≤ 0,05, nenhum outro sintoma piorando e confirmação do ouvinte")
    func regraDeDecisao() {
        let sessao = sessaoFalsa(tipo: .preferencia, pares: 4, repeticoes: 3, controles: 0)  // 12 ensaios
        let boa = resumir(respondida(sessao) { e, s in favoravel(e, s, notas: [.grave: 2]) })
        #expect(decidirCorrecao(boa, sintomaAlvo: .grave, confirmadaPeloOuvinte: true).aprovada)
        let semConfirmar = decidirCorrecao(boa, sintomaAlvo: .grave, confirmadaPeloOuvinte: false)
        #expect(!semConfirmar.aprovada && semConfirmar.motivos.count == 1)
        let outroAlvo = decidirCorrecao(boa, sintomaAlvo: .voz, confirmadaPeloOuvinte: true)  // voz não melhorou
        #expect(!outroAlvo.aprovada)
        let pioraOutro = resumir(respondida(sessao) { e, s in favoravel(e, s, notas: [.grave: 2, .voz: -2]) })  // grave melhora, voz piora sempre
        let decisao = decidirCorrecao(pioraOutro, sintomaAlvo: .grave, confirmadaPeloOuvinte: true)
        #expect(!decisao.aprovada && decisao.motivos.contains { $0.contains("voz") })
        let sessaoAbx = respondida(sessaoFalsa(tipo: .abx), { e, _ in RespostaAB(xE: e.x == e.a ? .a : .b) })
        #expect(!decidirCorrecao(resumir(sessaoAbx), sintomaAlvo: .grave, confirmadaPeloOuvinte: true).aprovada)
    }
}

// MARK: - Sessão em disco (9.3)

@Suite("Armazém das sessões A/B")
struct ArmazemABTests {
    private func armazem(_ raiz: URL, hook: (@Sendable () throws -> Void)? = nil) -> ArmazemAB { ArmazemAB(raiz: raiz, aoGravarTemporario: hook) }

    private func respostaDePreferencia(_ preferido: LadoAB? = .x) -> RespostaAB { RespostaAB(preferido: preferido, sintomas: ["grave": 1], comentario: "ok", segundos: 12) }

    @Test("salvar e carregar devolvem a mesma sessão, com a semente de 64 bits inteira e as chaves do Modelo 12 no JSON")
    func idaEVolta() async throws {
        let raiz = try pastaTemporaria()
        defer { try? FileManager.default.removeItem(at: raiz) }
        let sessao = sessaoFalsa(tipo: .preferencia, semente: UInt64.max)
        let a = armazem(raiz)
        try await a.salvar(sessao)
        let lida = try await a.carregar(sessao.id)
        #expect(lida.semente == UInt64.max && lida.id == sessao.id && lida.criadaEm == sessao.criadaEm)
        #expect(lida.ensaios == sessao.ensaios && lida.estimulos == sessao.estimulos && lida.comparacao == sessao.comparacao)
        let texto = try String(contentsOf: raiz.appending(path: "\(sessao.id.uuidString)/sessao.json"), encoding: .utf8)
        for chave in ["\"linha_de_base\"", "\"criada_em\"", "\"ganho_db\"", "\"versao_do_plano\"", "\"inicio_s\"", "\"revelada\""] {
            #expect(texto.contains(chave), "falta \(chave)")
        }
        let listadas = await a.listar().map(\.id)
        #expect(listadas == [sessao.id])
    }

    @Test("cada resposta é gravada assim que dada; a sessão reabre no próximo ensaio sem resposta")
    func continuaDeOndeParou() async throws {
        let raiz = try pastaTemporaria()
        defer { try? FileManager.default.removeItem(at: raiz) }
        let sessao = sessaoFalsa(tipo: .preferencia)
        try await armazem(raiz).salvar(sessao)
        #expect(sessao.proximoEnsaio?.indice == 1)
        for i in 1...3 {
            // um armazém novo a cada resposta: o app "fechou e abriu" entre elas
            let atualizada = try await armazem(raiz).registrar(respostaDePreferencia(), noEnsaio: i, da: sessao.id)
            #expect(atualizada.respondidos == i)
        }
        let reaberta = try await armazem(raiz).carregar(sessao.id)
        #expect(reaberta.respondidos == 3 && reaberta.proximoEnsaio?.indice == 4)
        #expect(reaberta.ensaios[0].resposta == respostaDePreferencia() && !reaberta.completa)
    }

    @Test("nenhuma resposta é aceita depois de revelada")
    func depoisDeRevelada() async throws {
        let raiz = try pastaTemporaria()
        defer { try? FileManager.default.removeItem(at: raiz) }
        let sessao = sessaoFalsa(tipo: .preferencia)
        let a = armazem(raiz)
        try await a.salvar(sessao)
        try await a.registrar(respostaDePreferencia(), noEnsaio: 1, da: sessao.id)
        let revelada = try await a.revelar(sessao.id)
        #expect(revelada.revelada)
        await #expect(throws: ErroDeSessaoAB.jaRevelada) { try await a.registrar(respostaDePreferencia(), noEnsaio: 2, da: sessao.id) }
        let aposRecusa = try await a.carregar(sessao.id)
        #expect(aposRecusa.respondidos == 1)
        let reveladaDeNovo = try await a.revelar(sessao.id)
        #expect(reveladaDeNovo.revelada)  // revelar de novo não muda nada
    }

    @Test("respostas inválidas e ensaios inexistentes são recusados sem tocar no arquivo")
    func respostasInvalidas() async throws {
        let raiz = try pastaTemporaria()
        defer { try? FileManager.default.removeItem(at: raiz) }
        let pref = sessaoFalsa(tipo: .preferencia), abx = sessaoFalsa(tipo: .abx)
        let a = armazem(raiz)
        try await a.salvar(pref)
        try await a.salvar(abx)
        await #expect(throws: ErroDeSessaoAB.ensaioInexistente(99)) { try await a.registrar(respostaDePreferencia(), noEnsaio: 99, da: pref.id) }
        for invalida in [RespostaAB(sintomas: ["grave": 3]), RespostaAB(sintomas: ["grave": -3]), RespostaAB(sintomas: ["cheiro": 1]), RespostaAB(xE: .a), RespostaAB(segundos: -1)] {
            await #expect(throws: ErroDeSessaoAB.self) { try await a.registrar(invalida, noEnsaio: 1, da: pref.id) }
        }
        for invalida in [RespostaAB(), RespostaAB(preferido: .x), RespostaAB(sintomas: ["grave": 1], xE: .a)] {
            await #expect(throws: ErroDeSessaoAB.self) { try await a.registrar(invalida, noEnsaio: 1, da: abx.id) }
        }
        let prefIntacta = try await a.carregar(pref.id), abxIntacta = try await a.carregar(abx.id)
        #expect(prefIntacta.respondidos == 0 && abxIntacta.respondidos == 0)
        try await a.registrar(RespostaAB(xE: .b), noEnsaio: 1, da: abx.id)
        let abxRespondida = try await a.carregar(abx.id)
        #expect(abxRespondida.respondidos == 1)
    }

    @Test("interrupção entre o temporário e o rename: a resposta anterior continua inteira e a próxima gravação funciona")
    func interrupcao() async throws {
        let raiz = try pastaTemporaria()
        defer { try? FileManager.default.removeItem(at: raiz) }
        struct Interrompido: Error {}
        let escritas = Mutex(0)
        let falhaNaTerceira: @Sendable () throws -> Void = {
            let n = escritas.withLock { $0 += 1; return $0 }
            if n == 3 { throw Interrompido() }
        }
        let sessao = sessaoFalsa(tipo: .preferencia)
        let a = armazem(raiz, hook: falhaNaTerceira)
        try await a.salvar(sessao)                                                  // escrita 1
        try await a.registrar(respostaDePreferencia(.x), noEnsaio: 1, da: sessao.id)  // escrita 2
        await #expect(throws: Interrompido.self) { try await a.registrar(respostaDePreferencia(.y), noEnsaio: 2, da: sessao.id) }  // escrita 3: cai
        let depois = try await armazem(raiz).carregar(sessao.id)
        #expect(depois.respondidos == 1 && depois.ensaios[0].resposta?.preferido == .x && depois.ensaios[1].resposta == nil)
        #expect(FileManager.default.fileExists(atPath: raiz.appending(path: "\(sessao.id.uuidString)/sessao.json.tmp").path))  // o temporário ficou
        let aindaListada = await armazem(raiz).listar()
        #expect(aindaListada.count == 1)
        try await armazem(raiz).registrar(respostaDePreferencia(.y), noEnsaio: 2, da: sessao.id)
        let recuperada = try await armazem(raiz).carregar(sessao.id)
        #expect(recuperada.respondidos == 2)
    }

    @Test("estímulo ausente do disco invalida só os ensaios que o usam")
    func ausentes() async throws {
        let raiz = try pastaTemporaria()
        defer { try? FileManager.default.removeItem(at: raiz) }
        let sessao = sessaoFalsa(tipo: .preferencia, pares: 2, repeticoes: 2, controles: 0)
        let a = armazem(raiz)
        try await a.salvar(sessao)
        let pasta = a.pasta(de: sessao.id)
        try FileManager.default.createDirectory(at: pasta.appending(path: "estimulos"), withIntermediateDirectories: true)
        for e in sessao.estimulos where e.id != "e3" { try Data([0]).write(to: pasta.appending(path: e.arquivo)) }  // só o e3 falta
        let ausentes = await a.estimulosAusentes(sessao)
        #expect(ausentes == ["e3"])
        let invalidos = sessao.ensaiosInvalidos(ausentes: ausentes)
        #expect(invalidos.count == 2)  // os dois ensaios do segundo par (e3 e e4)
        for e in sessao.ensaios { #expect(invalidos.contains(e.indice) == e.estimulosUsados.contains("e3")) }
    }

    @Test("apagar remove a pasta e listar ignora pastas sem sessão")
    func apagarEListar() async throws {
        let raiz = try pastaTemporaria()
        defer { try? FileManager.default.removeItem(at: raiz) }
        let a = armazem(raiz)
        let s1 = sessaoFalsa(tipo: .abx, semente: 1), s2 = sessaoFalsa(tipo: .preferencia, semente: 2)
        try await a.salvar(s1)
        try await a.salvar(s2)
        try FileManager.default.createDirectory(at: raiz.appending(path: UUID().uuidString), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: raiz.appending(path: "lixo"), withIntermediateDirectories: true)
        let duas = await a.listar().map(\.id)
        #expect(Set(duas) == [s1.id, s2.id])
        try await a.apagar(s1.id)
        let uma = await a.listar().map(\.id)
        #expect(uma == [s2.id])
        await #expect(throws: ErroDeSessaoAB.naoEncontrada(s1.id)) { try await a.carregar(s1.id) }
    }
}

// MARK: - Property 34: A/B cego e reproduzível (9.6)

@Suite("Property 34: A/B cego e reproduzível")
struct Property34Tests {
    @Test("a mesma semente gera a mesma ordem, os mesmos lados e o mesmo X; semente diferente muda o sorteio")
    func reproduzivel() async {
        await propertyCheck(count: 150, input: Gen.uint64(in: 0...UInt64.max), Gen.int(in: 1...5), Gen.int(in: 2...6), Gen.bool) { semente, pares, repeticoes, abx in
            let tipo: TipoDeSessaoAB = abx ? .abx : .preferencia
            let estimulos = estimulosFalsos(pares: pares)
            let pedido = pedidoFalso(tipo: tipo, semente: semente, pares: pares, repeticoes: repeticoes)
            let um = PreparoAB.sortear(pedido, estimulos: estimulos), dois = PreparoAB.sortear(pedido, estimulos: estimulos)
            #expect(um == dois, "semente \(semente)")
            let outro = PreparoAB.sortear(pedidoFalso(tipo: tipo, semente: semente &+ 1, pares: pares, repeticoes: repeticoes), estimulos: estimulos)
            if pares * repeticoes >= 6 { #expect(um != outro, "sementes vizinhas deram o mesmo sorteio") }
        }
    }

    @Test("cada par aparece nas duas posições, com metade das repetições de cada lado, e os controles repetem o mesmo estímulo")
    func estrutura() async {
        await propertyCheck(count: 200, input: Gen.uint64(in: 0...UInt64.max), Gen.int(in: 1...5), Gen.int(in: 2...6), Gen.int(in: 0...3), Gen.bool) { semente, pares, repeticoes, controles, abx in
            let tipo: TipoDeSessaoAB = abx ? .abx : .preferencia
            let sessao = sessaoFalsa(tipo: tipo, semente: semente, pares: pares, repeticoes: repeticoes, controles: controles)
            #expect(sessao.problemas().isEmpty, "\(sessao.problemas())")
            #expect(sessao.ensaios.count == pares * repeticoes + controles)
            #expect(sessao.ensaios.map(\.indice) == Array(1...sessao.ensaios.count))
            #expect(sessao.ensaios.filter(\.controle).count == controles)
            for k in 0..<pares {
                let base = "e\(2 * k + 1)", candidata = "e\(2 * k + 2)"
                let doPar = sessao.ensaios.filter { !$0.controle && Set($0.estimulosUsados) == [base, candidata] }
                #expect(doPar.count == repeticoes)
                let primeiros = doPar.map { tipo == .preferencia ? $0.x : ($0.a ?? "") }
                let comBaseNoPrimeiro = primeiros.filter { $0 == base }.count
                #expect(comBaseNoPrimeiro > 0 && comBaseNoPrimeiro < repeticoes, "o par \(k) não aparece nas duas posições")
                #expect(abs(comBaseNoPrimeiro - (repeticoes - comBaseNoPrimeiro)) <= 1, "o par \(k) não está equilibrado entre os lados")
            }
            for c in sessao.ensaios where c.controle { #expect(Set(c.estimulosUsados).count == 1) }
            if tipo == .abx { for e in sessao.ensaios where !e.controle { #expect(e.x == e.a || e.x == e.b) } }
        }
    }

    @Test("o X do ABX não tem viés: cerca de metade dos ensaios sorteia a linha de base")
    func xSemVies() {
        var comBase = 0, total = 0
        for semente in 0..<300 {
            for e in sessaoFalsa(tipo: .abx, semente: UInt64(semente), pares: 4, repeticoes: 3, controles: 0).ensaios {
                total += 1
                if e.x == "e1" || e.x == "e3" || e.x == "e5" || e.x == "e7" { comBase += 1 }
            }
        }
        let fracao = Double(comBase) / Double(total)
        #expect(abs(fracao - 0.5) < 0.03, "fração de X = linha de base: \(fracao)")  // 3.600 ensaios: 4 desvios-padrão ≈ 0,033
    }

    @Test("a visão do ouvinte tem só X e Y (ou A, B e X) e nenhuma informação de origem; revelada, some")
    func cegueira() async {
        await propertyCheck(count: 100, input: Gen.uint64(in: 0...UInt64.max), Gen.bool) { semente, abx in
            var sessao = sessaoFalsa(tipo: abx ? .abx : .preferencia, semente: semente)
            let pasta = URL(fileURLWithPath: "/sessao")
            for ensaio in sessao.ensaios {
                let visao = try #require(sessao.ensaioParaOuvinte(ensaio.indice, pasta: pasta))
                #expect(visao.botoes.map(\.rotulo) == (abx ? ["A", "B", "X"] : ["X", "Y"]))
                #expect(visao.total == sessao.ensaios.count)
                let texto = String(describing: visao)
                for vazamento in ["v1", "v2", "F-GRAVE", "python", "Música", "linha_de_base", "candidata", "lufs", "ganho"] {
                    #expect(!texto.localizedCaseInsensitiveContains(vazamento), "a visão mostra '\(vazamento)': \(texto)")
                }
                #expect(visao.trocaSincronizada)  // trechos de 30 s a 38 s nos dois lados
            }
            sessao.revelada = true
            #expect(sessao.ensaioParaOuvinte(1, pasta: pasta) == nil)
        }
    }

    @Test("trechos de durações diferentes não têm troca sincronizada")
    func trocaSincronizada() {
        var sessao = sessaoFalsa(tipo: .preferencia, pares: 1, repeticoes: 2, controles: 0)
        sessao.estimulos[1].trecho = TrechoAB(inicioS: 30, fimS: 36)
        #expect(sessao.ensaioParaOuvinte(1, pasta: URL(fileURLWithPath: "/s"))?.trocaSincronizada == false)
        sessao.estimulos[1].trecho = TrechoAB(inicioS: 31, fimS: 39)  // mesma duração, começo musical diferente
        #expect(sessao.ensaioParaOuvinte(1, pasta: URL(fileURLWithPath: "/s"))?.trocaSincronizada == false)
    }

    @Test("a validação acusa ganho positivo, resíduo acima de 0,1 LU, controle torto e par em uma posição só")
    func validacaoPegaDefeitos() {
        var sessao = sessaoFalsa(tipo: .preferencia, pares: 1, repeticoes: 2, controles: 1)
        #expect(sessao.problemas().isEmpty)
        sessao.estimulos[0].ganhoDB = 0.5
        #expect(sessao.problemas().contains { $0.contains("ganho de igualação positivo") })
        sessao.estimulos[0].ganhoDB = 0
        sessao.estimulos[1].lufsIgualado += 0.2
        #expect(sessao.problemas().contains { $0.contains("LU de diferença") })
        sessao.estimulos[1].lufsIgualado -= 0.2
        let i = sessao.ensaios.firstIndex { $0.controle }!
        sessao.ensaios[i].y = sessao.ensaios[i].x == "e1" ? "e2" : "e1"
        #expect(sessao.problemas().contains { $0.contains("controle") })
        sessao = sessaoFalsa(tipo: .preferencia, pares: 1, repeticoes: 2, controles: 0)
        let primeiro = sessao.ensaios[0].x
        for k in sessao.ensaios.indices { sessao.ensaios[k].x = primeiro; sessao.ensaios[k].y = primeiro == "e1" ? "e2" : "e1" }
        #expect(sessao.problemas().contains { $0.contains("nas duas posições") })
    }
}

// MARK: - Preparo com áudio de verdade (9.4)

/// A música de teste do motor gravada em WAV, uma vez para todos os testes de preparo: o mix (alto) e o baixo (bem mais baixo).
private actor FontesDeAudio {
    static let compartilhadas = FontesDeAudio()
    private var pronta: (pasta: URL, mix: URL, baixo: URL, motor: MotorNativo)?

    func obter() async throws -> (pasta: URL, mix: URL, baixo: URL, motor: MotorNativo) {
        if let pronta { return pronta }
        let pasta = try pastaTemporaria()
        let motor = MotorNativo(threads: 2, cacheDeCompassosMB: 16)
        let (mix, stems) = try await motor.gerarMusicaDeTeste()
        let urlMix = pasta.appending(path: "mix.wav"), urlBaixo = pasta.appending(path: "baixo.wav")
        try await motor.gravarWAV(mix, em: urlMix, bits: 16)
        try await motor.gravarWAV(stems.bass, em: urlBaixo, bits: 16)
        pronta = (pasta, urlMix, urlBaixo, motor)
        return pronta!
    }
}

@Suite("Preparo da sessão A/B")
struct PreparoABTests {
    private func pedido(_ fontes: (pasta: URL, mix: URL, baixo: URL, motor: MotorNativo), tipo: TipoDeSessaoAB = .preferencia, semente: UInt64 = 914_371,
                        trechos: [TrechoAB] = [TrechoAB(inicioS: 30, fimS: 38), TrechoAB(inicioS: 60, fimS: 68)]) -> PedidoDeSessaoAB {
        PedidoDeSessaoAB(tipo: tipo, semente: semente, pares: trechos.enumerated().map { i, trecho in
            ParAB(musica: "Teste \(i + 1)", linhaDeBase: ComponenteAB(origem: baseOrigem, versaoDoPlano: 1, arquivo: fontes.mix, trecho: trecho),
                  candidata: ComponenteAB(origem: candidataOrigem, versaoDoPlano: 1, arquivo: fontes.baixo, trecho: trecho))
        }, repeticoes: 3, controles: 2)
    }

    @Test("iguala só com atenuação até o trecho mais baixo, com resíduo de até 0,1 LU, e grava os WAV igualados")
    func igualacao() async throws {
        let fontes = try await FontesDeAudio.compartilhadas.obter()
        let pasta = try pastaTemporaria()
        defer { try? FileManager.default.removeItem(at: pasta) }
        let sessao = try await PreparoAB.preparar(pedido(fontes), motor: fontes.motor, pasta: pasta)
        #expect(sessao.problemas().isEmpty, "\(sessao.problemas())")
        #expect(sessao.estimulos.count == 4 && sessao.ensaios.count == 2 * 3 + 2 && !sessao.revelada)
        #expect(sessao.estimulos.allSatisfy { $0.ganhoDB <= 0 })
        #expect(sessao.estimulos.contains { $0.ganhoDB == 0 }, "o trecho mais baixo fica com ganho 0")
        let alvo = sessao.estimulos.map(\.lufs).min()!
        for e in sessao.estimulos {
            #expect(abs(e.ganhoDB - (alvo - e.lufs)) < 0.05, "ganho de \(e.id)")
            #expect(abs(e.lufsIgualado - alvo) <= PreparoAB.toleranciaLU, "resíduo de \(e.id): \(e.lufsIgualado - alvo)")
        }
        // o mix é uns 3 LU mais alto que o baixo: a igualação precisa ter atenuado de verdade
        #expect(sessao.estimulos.filter { $0.origem == baseOrigem }.allSatisfy { $0.ganhoDB < -2 })
        // os WAV gravados medem o mesmo que o preparo registrou (a quantização de 24 bits não mexe no LUFS)
        for e in sessao.estimulos {
            let lido = try await fontes.motor.decodificar(pasta.appending(path: e.arquivo))
            let medido = try #require(try await fontes.motor.medir(lido).lufsIgualadoOuNada)
            #expect(abs(medido - e.lufsIgualado) < 0.01, "\(e.id): \(medido) contra \(e.lufsIgualado)")
            #expect(abs(lido.duracao - e.trecho.duracaoS) < 1.0 / lido.taxa)
        }
    }

    @Test("rejeita trecho com menos de 0,45 s com a mensagem do design")
    func trechoCurto() async throws {
        let fontes = try await FontesDeAudio.compartilhadas.obter()
        let pasta = try pastaTemporaria()
        defer { try? FileManager.default.removeItem(at: pasta) }
        let erro = await #expect(throws: ErroDePreparoAB.self) {
            try await PreparoAB.preparar(pedido(fontes, trechos: [TrechoAB(inicioS: 30, fimS: 30.4)]), motor: fontes.motor, pasta: pasta)
        }
        #expect(erro == .trechoCurto(id: "e1"))
        #expect(erro?.errorDescription == "O trecho e1 tem menos de 0,45 s; escolha outro.")
        // 0,45 s exatos passam
        _ = try await PreparoAB.preparar(pedido(fontes, trechos: [TrechoAB(inicioS: 30, fimS: 30.45)]), motor: fontes.motor, pasta: pasta)
    }

    @Test("rejeita trecho que passa do fim do arquivo, pedido sem pares e menos de 2 repetições")
    func pedidosInvalidos() async throws {
        let fontes = try await FontesDeAudio.compartilhadas.obter()
        let pasta = try pastaTemporaria()
        defer { try? FileManager.default.removeItem(at: pasta) }
        let fora = await #expect(throws: ErroDePreparoAB.self) {
            try await PreparoAB.preparar(pedido(fontes, trechos: [TrechoAB(inicioS: 30, fimS: 5000)]), motor: fontes.motor, pasta: pasta)
        }
        if case .trechoForaDoArquivo(let id, _)? = fora { #expect(id == "e1") } else { Issue.record("esperava trechoForaDoArquivo, veio \(String(describing: fora))") }
        var vazio = pedido(fontes)
        vazio.pares = []
        await #expect(throws: ErroDePreparoAB.self) { try await PreparoAB.preparar(vazio, motor: fontes.motor, pasta: pasta) }
        var umaRepeticao = pedido(fontes)
        umaRepeticao.repeticoes = 1
        await #expect(throws: ErroDePreparoAB.self) { try await PreparoAB.preparar(umaRepeticao, motor: fontes.motor, pasta: pasta) }
    }

    @Test("a mesma semente dá a mesma sessão (ordem, lados e X) e o ABX também sai válido")
    func reproducao() async throws {
        let fontes = try await FontesDeAudio.compartilhadas.obter()
        for tipo in [TipoDeSessaoAB.preferencia, .abx] {
            let p1 = try pastaTemporaria(), p2 = try pastaTemporaria()
            defer { try? FileManager.default.removeItem(at: p1); try? FileManager.default.removeItem(at: p2) }
            let a = try await PreparoAB.preparar(pedido(fontes, tipo: tipo, semente: 7), motor: fontes.motor, pasta: p1)
            let b = try await PreparoAB.preparar(pedido(fontes, tipo: tipo, semente: 7), motor: fontes.motor, pasta: p2)
            #expect(a.ensaios == b.ensaios && a.estimulos == b.estimulos && a.semente == 7)
            #expect(a.problemas().isEmpty, "\(tipo): \(a.problemas())")
            let c = try await PreparoAB.preparar(pedido(fontes, tipo: tipo, semente: 8), motor: fontes.motor, pasta: p1)
            #expect(a.ensaios != c.ensaios)
        }
    }
}

extension MetricasDeAudio {
    fileprivate var lufsIgualadoOuNada: Double? { lufsIntegrado }
}

// MARK: - Controlador da tela (9.7, a parte que não é SwiftUI)

@Suite("Controlador da tela A/B")
@MainActor
struct ControladorABTests {
    private func pedido(_ fontes: (pasta: URL, mix: URL, baixo: URL, motor: MotorNativo), tipo: TipoDeSessaoAB, curto: Bool = false) -> PedidoDeSessaoAB {
        let trecho = TrechoAB(inicioS: 30, fimS: curto ? 30.2 : 36)
        return PedidoDeSessaoAB(tipo: tipo, semente: 5, pares: [
            ParAB(musica: "Teste", linhaDeBase: ComponenteAB(origem: baseOrigem, versaoDoPlano: 1, arquivo: fontes.mix, trecho: trecho),
                  candidata: ComponenteAB(origem: candidataOrigem, versaoDoPlano: 1, arquivo: fontes.baixo, trecho: trecho)),
        ], repeticoes: 2, controles: 1)
    }

    private func relogio() -> @Sendable () -> Date {
        let segundos = Mutex(0.0)
        return { Date(timeIntervalSince1970: 1_800_000_000 + segundos.withLock { $0 += 5; return $0 }) }
    }

    @Test("preparar, responder todos os ensaios, revelar e ver o resumo; a resposta leva o tempo gasto")
    func fluxoCompleto() async throws {
        let fontes = try await FontesDeAudio.compartilhadas.obter()
        let raiz = try pastaTemporaria()
        defer { try? FileManager.default.removeItem(at: raiz) }
        let c = ControladorAB(armazem: ArmazemAB(raiz: raiz), motor: fontes.motor, relogio: relogio())
        #expect(c.fase == .inicio && c.ensaioAtual == nil)
        await c.preparar(pedido(fontes, tipo: .preferencia))
        #expect(c.fase == .ensaios && c.total == 3 && c.respondidos == 0)
        #expect(c.mensagemDeErro == nil && c.progresso == nil)
        var vistos = 0
        while let visao = c.ensaioAtual {
            vistos += 1
            #expect(visao.indice == vistos && visao.botoes.map(\.rotulo) == ["X", "Y"])
            #expect(visao.botoes.allSatisfy { FileManager.default.fileExists(atPath: $0.arquivo.path) })
            await c.responder(RespostaAB(preferido: .y, sintomas: ["grave": 1]))
        }
        #expect(vistos == 3 && c.fase == .completa && c.respondidos == 3 && c.resumo == nil)
        #expect(c.sessao?.ensaios.allSatisfy { $0.resposta?.segundos == 5 } == true)
        await c.revelar()
        #expect(c.fase == .revelada)
        let resumo = try #require(c.resumo)
        #expect(resumo.ensaiosContados == 2 && resumo.controlesRespondidos == 1 && resumo.viesDeLado == 0)  // o controle também respondeu Y
        let geral = try #require(resumo.criterios[.geral])
        #expect(geral.vitorias + geral.derrotas == 2)
        #expect(c.decidir(sintomaAlvo: .grave, confirmadaPeloOuvinte: true) != nil)
        await c.responder(RespostaAB(preferido: .x))  // depois de revelada, nada muda
        #expect(c.respondidos == 3)
    }

    @Test("reabrir a sessão continua no próximo ensaio sem resposta; sessão revelada abre no resumo")
    func reabrir() async throws {
        let fontes = try await FontesDeAudio.compartilhadas.obter()
        let raiz = try pastaTemporaria()
        defer { try? FileManager.default.removeItem(at: raiz) }
        let primeiro = ControladorAB(armazem: ArmazemAB(raiz: raiz), motor: fontes.motor, relogio: relogio())
        await primeiro.preparar(pedido(fontes, tipo: .abx))
        let id = try #require(primeiro.sessao?.id)
        #expect(primeiro.ensaioAtual?.botoes.map(\.rotulo) == ["A", "B", "X"])
        await primeiro.responder(RespostaAB(xE: .a))
        await primeiro.responder(RespostaAB(xE: .b))
        // "fecha o app": outro controlador, o mesmo disco
        let segundo = ControladorAB(armazem: ArmazemAB(raiz: raiz), motor: fontes.motor, relogio: relogio())
        await segundo.recarregarSessoes()
        #expect(segundo.sessoes.map(\.id) == [id])
        await segundo.abrir(id)
        #expect(segundo.fase == .ensaios && segundo.respondidos == 2 && segundo.ensaioAtual?.indice == 3)
        await segundo.responder(RespostaAB(xE: .a))  // o terceiro e último ensaio (o de controle, em algum ponto da ordem sorteada)
        #expect(segundo.fase == .completa)
        await segundo.revelar()
        let abx = try #require(segundo.resumo?.abx)
        #expect(abx.n == 2 && abx.acertos <= 2)
        let terceiro = ControladorAB(armazem: ArmazemAB(raiz: raiz), motor: fontes.motor)
        await terceiro.abrir(id)
        #expect(terceiro.fase == .revelada && terceiro.resumo?.abx == abx)
        await terceiro.apagar(id)
        #expect(terceiro.fase == .inicio && terceiro.sessoes.isEmpty)
    }

    @Test("trecho curto: volta ao início com a mensagem e não deixa pasta pela metade")
    func erroNoPreparo() async throws {
        let fontes = try await FontesDeAudio.compartilhadas.obter()
        let raiz = try pastaTemporaria()
        defer { try? FileManager.default.removeItem(at: raiz) }
        let c = ControladorAB(armazem: ArmazemAB(raiz: raiz), motor: fontes.motor)
        await c.preparar(pedido(fontes, tipo: .preferencia, curto: true))
        #expect(c.fase == .inicio && c.mensagemDeErro == "O trecho e1 tem menos de 0,45 s; escolha outro." && c.sessao == nil)
        #expect(try FileManager.default.contentsOfDirectory(atPath: raiz.path).isEmpty)
    }
}
