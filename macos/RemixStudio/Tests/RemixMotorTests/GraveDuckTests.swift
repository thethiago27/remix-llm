import Foundation
import RemixMotor
import Testing
@testable import RemixCore

// Tarefa 34.1 (Componente 12, Modelo 9, Requisitos 36.3, 37.3 e 49.3): a F-GRAVE-DUCK abaixa o 808 sob o kick também no kit funk, com a
// profundidade e a recuperação de `L-GRAVE-DUCK-PROFUNDIDADE` e `L-GRAVE-DUCK-RECUPERACAO-S`, ou segue `secoes[].grave`. O sintoma é o da
// triagem: kick e 808 no mesmo padrão, e no funk o 808 sem o sidechain, então os dois somam sub no mesmo instante. Que a flag sozinha só muda
// o baixo e o master é a Propriedade 28 (`IsolamentoDasFlagsTests`); que sem a flag o campo `grave` é ignorado, com o aviso, é a 27.

private let duck: Set<FlagDoMotor.ID> = ["F-GRAVE-DUCK"]
private let taxa = 44100.0

/// Seções de 2 compassos com o kick e o baixo no mesmo padrão, um por tempo, e sem voz: o caso "kick e 808 juntos" da triagem.
private func planoDoGrave(kit: Kit, timbre: TimbreDoBaixo = .b808, graves: [JSONValor?] = [nil, nil]) -> Plano {
    let secoes = graves.enumerated().map { i, grave -> SecaoDoPlano in
        var secao = SecaoDoPlano(nome: "s\(i)", compassos: 2)
        secao.kick = "x...x...x...x..."
        secao.baixo.padrao = "x...x...x...x..."
        secao.baixo.timbre = timbre
        if let grave { secao.camposDoFormato2["grave"] = grave }
        return secao
    }
    var plano = Plano(bpm: 118, secoes: secoes)
    plano.kit = kit
    return plano
}

private func graveJSON(_ pares: (String, JSONValor)...) -> JSONValor { .objeto(ObjetoJSON(pares)) }

/// A amostra de cada kick (um por tempo), pela grade do motor: `round(compasso * 240 / bpm * taxa)`, meio-para-par.
private func kicks(_ plano: Plano, secao: Int? = nil) -> [Int] {
    var inicio = 0, lista: [Int] = []
    for (i, s) in plano.secoes.enumerated() {
        if secao == nil || secao == i {
            for tempo in 0..<(s.compassos * 4) {
                lista.append(Int(((Double(inicio) + Double(tempo) / 4) * 240 / plano.bpm * taxa).rounded(.toNearestOrEven)))
            }
        }
        inicio += s.compassos
    }
    return lista
}

private func janelas(_ kicks: [Int], de: Double, ate: Double) -> [Range<Int>] {
    kicks.map { ($0 + Int(de * taxa))..<($0 + Int(ate * taxa)) }
}

private func mono(_ audio: AudioNativo?) -> [Double] {
    guard let audio else { return [] }
    var soma = [Double](repeating: 0, count: audio.amostras)
    for c in 0..<audio.canais { audio.comCanal(c) { b in for i in soma.indices { soma[i] += Double(b[i]) } } }
    return soma.map { $0 / Double(audio.canais) }
}

/// O grave abaixo de 120 Hz, o corte das métricas v2 (`L-GRAVE-CORTE-HZ`): Butterworth de 4ª ordem em dois biquads, pela bilinear.
private func grave(_ x: [Double]) -> [Double] {
    let k = tan(Double.pi * 120 / taxa)
    var y = x
    for q in [1 / (2 * cos(Double.pi / 8)), 1 / (2 * cos(3 * Double.pi / 8))] {
        let norma = 1 / (1 + k / q + k * k)
        let b0 = k * k * norma, b1 = 2 * b0
        let a1 = 2 * (k * k - 1) * norma, a2 = (1 - k / q + k * k) * norma
        var z1 = 0.0, z2 = 0.0
        for i in y.indices {
            let entrada = y[i]
            let saida = b0 * entrada + z1
            z1 = b1 * entrada - a1 * saida + z2
            z2 = b0 * entrada - a2 * saida
            y[i] = saida
        }
    }
    return y
}

private func rmsDb(_ x: [Double], _ janelas: [Range<Int>]) -> Double {
    var soma = 0.0, n = 0
    for janela in janelas { for i in janela where i < x.count { soma += x[i] * x[i]; n += 1 } }
    return 10 * log10(soma / Double(max(n, 1)) + 1e-30)
}

private func renderizar(_ musica: MusicaSinteticaDeRender, _ plano: Plano, flags: Set<FlagDoMotor.ID> = []) async throws -> ResultadoDoRender {
    try await musica.motor.renderizar(analise: musica.analise, plano: plano, stems: musica.stems,
                                      opcoes: OpcoesDeRender(buses: todosOsBusesDoRender, flags: flags))
}

/// O mesmo trecho de amostras de um bus nos dois renders, bit a bit.
private func iguais(_ a: AudioNativo?, _ b: AudioNativo?, de: Int, ate: Int) -> Bool {
    guard let a, let b, a.canais == b.canais, a.amostras == b.amostras else { return false }
    return (0..<a.canais).allSatisfy { c in
        a.comCanal(c) { x in b.comCanal(c) { y in (de..<min(ate, a.amostras)).allSatisfy { x[$0].bitPattern == y[$0].bitPattern } } }
    }
}

@Suite("F-GRAVE-DUCK e o campo secoes[].grave (tarefa 34.1)", .serialized)
struct GraveDuckTests {
    @Test("a F-GRAVE-DUCK está no catálogo do motor (sintoma 3, buses baixo e master, experimental) e honra o campo grave, o mesmo do CampoDoFormato2.catalogo do Swift")
    func catalogo() throws {
        var texto: OpaquePointer?, erro: OpaquePointer?
        #expect(rm_catalogo_de_flags(&texto, &erro) == RM_OK, Comment(rawValue: consumir(erro)))
        let json = try JSONDecoder().decode(JSONExato.self, from: Data(consumir(texto).utf8)).comoAny as? [String: Any]
        let flags = try #require(json?["flags"] as? [[String: Any]])
        let flag = try #require(flags.first { $0["id"] as? String == "F-GRAVE-DUCK" }, "a F-GRAVE-DUCK não está no catálogo")
        #expect(flag["sintomas"] as? [Int] == [3])
        #expect(flag["buses"] as? [String] == ["baixo", "master"])
        #expect(flag["altera_analise"] as? Bool == false)
        #expect(flag["estado"] as? String == "experimental")
        #expect(flag["campos"] as? [String] == ["grave"])
        // os dois catálogos de campos do formato 2 dizem o mesmo: cada campo do Swift aponta a flag do motor que o declara, e vice-versa
        var doMotor: [String: String] = [:]
        for f in flags { for campo in f["campos"] as? [String] ?? [] { doMotor[campo] = f["id"] as? String } }
        let doSwift = Dictionary(uniqueKeysWithValues: CampoDoFormato2.catalogo.map { ($0.nome, $0.flag) })
        #expect(doSwift == doMotor, "Swift \(doSwift), motor \(doMotor)")
        let catalogoNoSwift = try MotorNativo.catalogoDeFlags()
        #expect(catalogoNoSwift.first { $0.id == "F-GRAVE-DUCK" } == FlagDoMotor(id: "F-GRAVE-DUCK", sintomas: [3], busesAlterados: ["baixo", "master"]))
    }

    @Test("kick e 808 juntos no funk: com a flag, o 808 abaixa sob cada kick e o sub somado cai; longe do kick, o 808 não muda; a bateria fica igual")
    func kickE808NoFunk() async throws {
        let musica = try await MusicaSinteticaDeRender.criar(threads: 2)
        let plano = planoDoGrave(kit: .funk)
        let semFlag = try await renderizar(musica, plano)
        let comFlag = try await renderizar(musica, plano, flags: duck)
        #expect(comFlag.flagsEfetivas == ["F-GRAVE-DUCK"] && comFlag.avisos.isEmpty, "\(comFlag.flagsEfetivas) \(comFlag.avisos)")
        #expect(ImpressaoDoRender(comFlag).audio["bateria"] == ImpressaoDoRender(semFlag).audio["bateria"], "a flag mudou a bateria")

        let noKick = janelas(kicks(plano), de: 0, ate: 0.05), longe = janelas(kicks(plano), de: 0.30, ate: 0.45)
        let oitoSem = grave(mono(semFlag.buses["baixo"])), oitoCom = grave(mono(comFlag.buses["baixo"]))
        let somaSem = grave(zip(mono(semFlag.buses["bateria"]), mono(semFlag.buses["baixo"])).map(+))
        let somaCom = grave(zip(mono(comFlag.buses["bateria"]), mono(comFlag.buses["baixo"])).map(+))
        let quedaDo808 = rmsDb(oitoSem, noKick) - rmsDb(oitoCom, noKick)
        let quedaDaSoma = rmsDb(somaSem, noKick) - rmsDb(somaCom, noKick)
        let longeDoKick = rmsDb(oitoCom, longe) - rmsDb(oitoSem, longe)
        print("F-GRAVE-DUCK funk: o 808 abaixo de 120 Hz cai \(quedaDo808) dB nos 50 ms depois do kick, o sub somado cai \(quedaDaSoma) dB, longe do kick muda \(longeDoKick) dB")
        #expect(quedaDo808 >= 3, "o 808 caiu só \(quedaDo808) dB sob o kick")
        #expect(quedaDaSoma >= 1, "o sub somado caiu só \(quedaDaSoma) dB sob o kick")
        #expect(abs(longeDoKick) <= 0.5, "longe do kick, o 808 mudou \(longeDoKick) dB")
    }

    @Test("a flag dá o render sem flags, bit a bit, no house sem o campo (o bombeado começa igual ao do house) e com grave.dono compartilhado em todas as seções, no funk e no house")
    func equivalenteAoRenderSemFlags() async throws {
        let musica = try await MusicaSinteticaDeRender.criar(threads: 2)
        let compartilhado = graveJSON(("dono", .texto("compartilhado")))
        for (rotulo, kit, graves) in [("house sem o campo", Kit.house, [JSONValor?](repeating: nil, count: 2)),
                                      ("house compartilhado", .house, [compartilhado, compartilhado]),
                                      ("funk compartilhado", .funk, [compartilhado, compartilhado])] {
            let semFlag = ImpressaoDoRender(try await renderizar(musica, planoDoGrave(kit: kit)))
            let comFlag = ImpressaoDoRender(try await renderizar(musica, planoDoGrave(kit: kit, graves: graves), flags: duck))
            #expect(comFlag.flagsEfetivas == ["F-GRAVE-DUCK"], "\(rotulo)")
            #expect(comFlag.audio == semFlag.audio, "\(rotulo): mudou \(semFlag.audio.keys.filter { comFlag.audio[$0] != semFlag.audio[$0] }.sorted())")
        }
    }

    @Test("grave.dono por seção: o dono 808 tira o bombeado do 808, o dono kick com ducking 1 cala o 808 no kick, e o baixo sintetizado segue o dono; as outras seções ficam como sem o campo")
    func donoPorSecao() async throws {
        let musica = try await MusicaSinteticaDeRender.criar(threads: 2)
        let s0 = 0..<Int((2 * 240 / 118.0 * taxa).rounded(.toNearestOrEven)), s1Inicio = s0.upperBound

        // house: o render sem flags abaixa o 808 sob o kick; com o dono 808, a seção 0 não abaixa, e a 1, sem o campo, fica igual
        var plano = planoDoGrave(kit: .house, graves: [graveJSON(("dono", .texto("808"))), nil])
        var semFlag = try await renderizar(musica, planoDoGrave(kit: .house)), comFlag = try await renderizar(musica, plano, flags: duck)
        var noKick = janelas(kicks(plano, secao: 0), de: 0, ate: 0.05)
        let subida = rmsDb(grave(mono(comFlag.buses["baixo"])), noKick) - rmsDb(grave(mono(semFlag.buses["baixo"])), noKick)
        print("F-GRAVE-DUCK house, dono 808: o 808 sob o kick sobe \(subida) dB")
        #expect(subida >= 3, "com o dono 808, o 808 sob o kick subiu só \(subida) dB")
        #expect(iguais(comFlag.buses["baixo"], semFlag.buses["baixo"], de: s1Inicio, ate: .max), "a seção sem o campo mudou")

        // funk: dono kick com ducking 1 na seção 0 (o 808 some no ataque do kick); a seção 1, sem o campo, abaixa com o padrão da flag
        plano = planoDoGrave(kit: .funk, graves: [graveJSON(("dono", .texto("kick")), ("ducking", .inteiro(1))), nil])
        semFlag = try await renderizar(musica, planoDoGrave(kit: .funk))
        comFlag = try await renderizar(musica, plano, flags: duck)
        let padrao = try await renderizar(musica, planoDoGrave(kit: .funk), flags: duck)
        noKick = janelas(kicks(plano, secao: 0), de: 0, ate: 0.02)
        let queda = rmsDb(grave(mono(semFlag.buses["baixo"])), noKick) - rmsDb(grave(mono(comFlag.buses["baixo"])), noKick)
        print("F-GRAVE-DUCK funk, dono kick com ducking 1: o 808 cai \(queda) dB nos 20 ms depois do kick")
        #expect(queda >= 10, "com ducking 1, o 808 caiu só \(queda) dB no ataque do kick")
        #expect(iguais(comFlag.buses["baixo"], padrao.buses["baixo"], de: s1Inicio, ate: .max), "a seção sem o campo não ficou com o padrão da flag")

        // baixo sintetizado no house: o dono baixo tira o bombeado dele (sem a flag ele abaixa 0,75 sob o kick); o dono kick sem ducking é o de sempre
        plano = planoDoGrave(kit: .house, timbre: .sintetizado, graves: [graveJSON(("dono", .texto("baixo"))), graveJSON(("dono", .texto("kick")))])
        semFlag = try await renderizar(musica, planoDoGrave(kit: .house, timbre: .sintetizado))
        comFlag = try await renderizar(musica, plano, flags: duck)
        noKick = janelas(kicks(plano, secao: 0), de: 0, ate: 0.05)
        let doBaixo = rmsDb(grave(mono(comFlag.buses["baixo"])), noKick) - rmsDb(grave(mono(semFlag.buses["baixo"])), noKick)
        print("F-GRAVE-DUCK house, dono baixo: o baixo sintetizado sob o kick sobe \(doBaixo) dB")
        #expect(doBaixo >= 3, "com o dono baixo, o baixo sintetizado sob o kick subiu só \(doBaixo) dB")
        #expect(iguais(comFlag.buses["baixo"], semFlag.buses["baixo"], de: s1Inicio, ate: .max), "o dono kick sem ducking mudou o baixo sintetizado")
    }

    @Test("com a flag, um grave mal formado é RM_ERRO_ENTRADA com a mensagem e o caminho; sem a flag, o motor ignora o campo e avisa")
    func graveMalFormado() async throws {
        let musica = try await MusicaSinteticaDeRender.criar(threads: 2)
        guard case .objeto(var plano) = planoDoGrave(kit: .funk).paraDict(), case .lista(var secoes)? = plano["secoes"],
              case .objeto(var secao) = secoes[1] else { throw ErroDeModelo("plano sem a seção 1") }
        let casos: [(JSONValor, String)] = [
            (.texto("kick"), "Plano: secoes[1].grave precisa ser um objeto com 'dono' e, se quiser, 'ducking'."),
            (graveJSON(("dono", .texto("bumbo"))), "Plano: secoes[1].grave.dono aceita kick, 808, baixo ou compartilhado."),
            (graveJSON(("dono", .texto("kick")), ("ducking", .real(1.5))), "Plano: secoes[1].grave.ducking precisa ser um número entre 0 e 1."),
            (graveJSON(("dono", .texto("kick")), ("ducking", .booleano(true))), "Plano: secoes[1].grave.ducking precisa ser um número entre 0 e 1."),
            (graveJSON(("ducking", .real(0.5))), "Plano: secoes[1].grave.ducking só vale com secoes[1].grave.dono kick, 808 ou baixo."),
            (graveJSON(("dono", .texto("compartilhado")), ("ducking", .real(0.5))),
             "Plano: secoes[1].grave.ducking só vale com secoes[1].grave.dono kick, 808 ou baixo."),
            (graveJSON(("dono", .texto("kick")), ("volume", .inteiro(1))), "Plano: secoes[1].grave só aceita 'dono' e 'ducking' (recebi 'volume')."),
        ]
        for (valor, mensagem) in casos {
            secao["grave"] = valor
            secoes[1] = .objeto(secao)
            plano["secoes"] = .lista(secoes)
            let texto = EscritorJSON.escrever(.objeto(plano), indentacao: nil)
            let comFlag = try renderizarCru(musica, planoJSON: texto, opcoes: #"{"flags": ["F-GRAVE-DUCK"]}"#)
            #expect(comFlag.status == RM_ERRO_ENTRADA, "\(valor) passou com a flag")
            #expect(comFlag.erro == mensagem, Comment(rawValue: comFlag.erro))
            let semFlag = try renderizarCru(musica, planoJSON: texto, opcoes: "{}")
            #expect(semFlag.status == RM_OK, Comment(rawValue: semFlag.erro))
            #expect(semFlag.json["avisos"] as? [String] == ["Campos do formato 2 ignorados sem a flag F-GRAVE-DUCK: secoes[1].grave."], "\(valor)")
        }
    }
}
