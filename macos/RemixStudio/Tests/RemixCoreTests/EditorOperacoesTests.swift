import Foundation
import Testing
@testable import RemixCore

// Fase 2 do editor completo (26/12/2026): o vocabulário `OperacaoDoPlano`, que a timeline, a biblioteca de loops e o chat usam. As operações
// trabalham no JSON, todas ou nenhuma, preservam o que o app não conhece e deixam o plano válido quando ele era válido.

private let plano = """
{
  "formato": 2, "bpm": 120, "kit": "house", "chave_do_futuro": {"a": [1, 2.0]},
  "secoes": [
    {"nome": "intro", "compassos": 8, "fonte": "S1", "vocal": "normal", "extra": "fica",
     "loops": [{"id": "loop:a", "volume": 0.7, "papel": "percussao", "nota": 1}, {"id": "loop:b", "entra": 5}],
     "batidas": [{"id": "batida:x", "compasso": 8, "tempo": 3}]},
    {"nome": "drop 1", "compassos": 16, "fonte": "S2", "vocal": "loop", "loop_compassos": 4, "bateria_original": true, "volumes": {"voz": 1.2},
     "fx": ["filtro_abrindo", "pausa_antes_do_drop"], "breque": {"tempos": 1}},
    {"nome": "fim", "compassos": 8, "vocal": "nenhum", "chops": {"padrao": "x...x...x...x...", "fonte": "S2", "volume": 0.8}}
  ]
}
"""

private func editar(_ operacoes: OperacaoDoPlano..., em texto: String = plano) throws -> DocumentoDoPlano {
    DocumentoDoPlano(texto: try EdicaoDoPlano.aplicar(operacoes, em: texto).texto)
}

private func loops(_ documento: DocumentoDoPlano, _ secao: Int) throws -> [LoopDoPlano] {
    try Plano(json: try #require(documento.json)).secoes[secao].loops
}

private func recusa(_ operacao: OperacaoDoPlano, _ trecho: String, em texto: String = plano, linha: SourceLocation = #_sourceLocation) {
    do {
        _ = try EdicaoDoPlano.aplicar([operacao], em: texto)
        Issue.record("esperava recusa de \(operacao)", sourceLocation: linha)
    } catch { #expect(error.localizedDescription.contains(trecho), "\(error.localizedDescription)", sourceLocation: linha) }
}

@Suite("OperacaoDoPlano: o vocabulário da tela e do chat")
struct EditorOperacoesTests {
    @Test("loops: adicionar, trocar, mover, volume, papel e tirar mudam só o loop pedido")
    func operacoesDeLoop() throws {
        let comNovo = try editar(.adicionarLoop(secao: 1, id: "loop:c", papel: .baixo, volume: 0.65, entra: 5, sai: 16))
        #expect(try loops(comNovo, 1) == [LoopDoPlano(id: "loop:c", volume: 0.65, papel: .baixo, entra: 5)], "o fim da seção fica sem 'sai'")

        let trocado = try editar(.trocarLoop(secao: 0, loop: 1, id: "loop:d", papel: .harmonico))
        #expect(try loops(trocado, 0)[1] == LoopDoPlano(id: "loop:d", papel: .harmonico, entra: 5), "o intervalo fica")

        let movido = try editar(.moverLoop(secao: 0, loop: 0, paraSecao: 1, entra: 3, sai: 6))
        #expect(try loops(movido, 0).map(\.id) == ["loop:b"])
        #expect(try loops(movido, 1) == [LoopDoPlano(id: "loop:a", volume: 0.7, papel: .percussao, entra: 3, sai: 6)])
        guard case .lista(let itens)? = movido.secoes[1].objeto["loops"], case .objeto(let item)? = itens.first else { Issue.record("sem loop"); return }
        #expect(item["nota"] == .inteiro(1), "a chave desconhecida do loop vai junto")

        #expect(try loops(try editar(.volumeDoLoop(secao: 0, loop: 0, 9)), 0)[0].volume == 1.5)
        #expect(try loops(try editar(.papelDoLoop(secao: 0, loop: 0, nil)), 0)[0].papel == nil)
        #expect(try loops(try editar(.tirarLoop(secao: 0, loop: 0)), 0).map(\.id) == ["loop:b"])
    }

    @Test("loops: a seção cheia, o intervalo fora dela e o mesmo loop por cima dele mesmo são recusados")
    func loopsRecusados() throws {
        let cheia = try EdicaoDoPlano.aplicar((1...6).map { .adicionarLoop(secao: 2, id: "loop:\($0)") }, em: plano).texto
        recusa(.adicionarLoop(secao: 2, id: "loop:7"), "já tem 6 loops", em: cheia)
        recusa(.adicionarLoop(secao: 0, id: "loop:c", entra: 9), "do compasso 1 ao 8")
        recusa(.adicionarLoop(secao: 0, id: "loop:c", entra: 4, sai: 3), "entra antes de sair")
        recusa(.adicionarLoop(secao: 0, id: "loop:b", entra: 1), "já toca nestes compassos")
        #expect(try loops(try editar(.adicionarLoop(secao: 0, id: "loop:b", entra: 1, sai: 4)), 0).count == 3)
        recusa(.volumeDoLoop(secao: 0, loop: 5, 1), "item 6")
        recusa(.tirarLoop(secao: 9, loop: 0), "seção 10 não existe")
    }

    @Test("seções: criar, duplicar, apagar, mover e renomear mantêm o conteúdo das outras")
    func operacoesDeSecao() throws {
        let nomes = { (d: DocumentoDoPlano) in d.secoes.map(\.nome) }
        #expect(nomes(try editar(.criarSecao(em: 1, nome: "ponte", compassos: 4, fonte: "S1"))) == ["intro", "ponte", "drop 1", "fim"])
        let duplicado = try editar(.duplicarSecao(1), .duplicarSecao(0))
        #expect(nomes(duplicado) == ["intro", "intro 2", "drop 1", "drop 2", "fim"])
        var copia = duplicado.secoes[3].objeto
        copia["nome"] = "drop 1"
        #expect(copia == duplicado.secoes[2].objeto)
        #expect(nomes(try editar(.moverSecao(2, para: 0))) == ["fim", "intro", "drop 1"])
        #expect(nomes(try editar(.moverSecao(0, para: 2))) == ["drop 1", "fim", "intro"])
        #expect(nomes(try editar(.apagarSecao(1), .campoDaSecao(1, .nome, "final"))) == ["intro", "final"])
        recusa(.apagarSecao(0), "pelo menos uma seção", em: #"{"bpm": 120, "secoes": [{"nome": "a", "compassos": 4}]}"#)
        recusa(.redimensionarSecao(0, compassos: 6), "de 4 em 4")
        recusa(.criarSecao(em: 0, nome: "x", compassos: 36), "de 4 a 32")
        recusa(.campoDaSecao(0, .nome, nil), "obrigatório")
    }

    @Test("encurtar a seção recorta os loops e conta o que saiu; crescer estende só o loop que ia até o fim")
    func redimensionar() throws {
        let curta = try EdicaoDoPlano.aplicar([.redimensionarSecao(0, compassos: 4)], em: plano)
        #expect(try loops(DocumentoDoPlano(texto: curta.texto), 0).map(\.id) == ["loop:a"])
        #expect(curta.ajustes.count == 2 && curta.ajustes[0].contains("1 loop(s)") && curta.ajustes[1].contains("1 batida(s)"))
        let comFim = try EdicaoDoPlano.aplicar([.moverLoop(secao: 0, loop: 0, paraSecao: 0, entra: 1, sai: 4), .redimensionarSecao(0, compassos: 12)], em: plano)
        #expect(comFim.ajustes.isEmpty)
        #expect(try loops(DocumentoDoPlano(texto: comFim.texto), 0).map { $0.intervalo(naSecaoDe: 12) } == [1...4, 5...12])
    }

    @Test("dividir reparte loops e batidas, e o que age no fim da seção fica só na segunda parte")
    func dividir() throws {
        let partida = try editar(.dividirSecao(0, depoisDoCompasso: 4))
        #expect(partida.secoes.map(\.nome) == ["intro", "intro 2", "drop 1", "fim"])
        #expect(partida.secoes.map(\.compassos) == [4, 4, 16, 8])
        #expect(try loops(partida, 0) == [LoopDoPlano(id: "loop:a", volume: 0.7, papel: .percussao)])
        #expect(try loops(partida, 1) == [LoopDoPlano(id: "loop:a", volume: 0.7, papel: .percussao), LoopDoPlano(id: "loop:b")])
        #expect(partida.secoes[0].objeto["batidas"] == nil)
        #expect(partida.secoes[1].objeto["batidas"] == [["id": "batida:x", "compasso": 4, "tempo": 3]])
        #expect(partida.secoes[0].objeto["extra"] == "fica" && partida.secoes[1].objeto["extra"] == "fica")

        let drop = try editar(.dividirSecao(1, depoisDoCompasso: 8))
        #expect(drop.secoes[1].objeto["fx"] == ["filtro_abrindo"] && drop.secoes[1].objeto["breque"] == nil)
        #expect(drop.secoes[2].objeto["fx"] == ["filtro_abrindo", "pausa_antes_do_drop"] && drop.secoes[2].objeto["breque"] != nil)
        recusa(.dividirSecao(0, depoisDoCompasso: 8), "dentro da seção")
        recusa(.dividirSecao(1, depoisDoCompasso: 6), "de 4 em 4")
    }

    @Test("o corte só continua a música num múltiplo do que está tocando")
    func corteContinua() {
        let secoes = DocumentoDoPlano(texto: plano).secoes.map(\.objeto)
        #expect(EdicaoDoPlano.corteContinua(secoes[0], depoisDoCompasso: 4, compassosDaFonte: 4))
        #expect(!EdicaoDoPlano.corteContinua(secoes[0], depoisDoCompasso: 4, compassosDaFonte: 8))
        #expect(!EdicaoDoPlano.corteContinua(secoes[0], depoisDoCompasso: 4, compassosDaFonte: nil), "sem saber o tamanho da fonte, avisa")
        #expect(!EdicaoDoPlano.corteContinua(secoes[1], depoisDoCompasso: 4, compassosDaFonte: 8), "a bateria original toca a fonte inteira")
        #expect(EdicaoDoPlano.corteContinua(secoes[1], depoisDoCompasso: 8, compassosDaFonte: 8))
        #expect(EdicaoDoPlano.corteContinua(secoes[2], depoisDoCompasso: 4, compassosDaFonte: nil), "sem voz nem stems, nada recomeça")
    }

    @Test("volumes: o canal vai para o plano, em uma seção ou em todas, e o 1 sai dele")
    func volumes() throws {
        let uma = try editar(.volumeDoCanal(secao: 0, .harmonia, 0.6))
        #expect(uma.secoes[0].objeto["volumes"] == ["harmonia": 0.6] && uma.secoes[1].objeto["volumes"] == ["voz": 1.2])
        let todas = try editar(.volumeDoCanal(secao: nil, .voz, 1), .volumeDoCanal(secao: nil, .chops, 0.5))
        #expect(todas.secoes.allSatisfy { $0.objeto["volumes"] == nil })
        #expect(todas.secoes.map { CanalDoMixer.chops.volume(em: $0.objeto) } == [1, 1, 0.5])
        #expect(CanalDoMixer.voz.volume(em: DocumentoDoPlano(texto: plano).secoes[1].objeto) == 1.2)
        recusa(.volumeDoCanal(secao: 0, .chops, 0.5), "não tem chops")
    }

    @Test("batidas e campos do plano")
    func batidasECampos() throws {
        let com = try editar(.adicionarBatida(secao: 1, id: "batida:y", compasso: 1, tempo: 2.5, volume: 0.8), .tirarBatida(secao: 0, batida: 0))
        #expect(com.secoes[1].objeto["batidas"] == [["id": "batida:y", "compasso": 1, "tempo": 2.5, "volume": 0.8]])
        #expect(com.secoes[0].objeto["batidas"] == nil)
        recusa(.adicionarBatida(secao: 0, id: "batida:y", compasso: 9), "de 1 a 8")
        let campos = try editar(.campoDoPlano(.bpm, .inteiro(124)), .campoDoPlano(.swing, .real(0.1)), .campoDoPlano(.kit, nil))
        #expect(campos.json?["bpm"] == .inteiro(124) && campos.json?["swing"] == .real(0.1) && campos.json?["kit"] == nil)
        recusa(.campoDoPlano(.bpm, nil), "obrigatório")
        recusa(.campoDoPlano(.kit, .inteiro(1)), "não aceita")
    }

    @Test("tudo ou nada: com uma operação ruim no meio, nada é devolvido")
    func tudoOuNada() {
        #expect(throws: ErroDeEdicao.self) { try EdicaoDoPlano.aplicar([.tirarLoop(secao: 0, loop: 0), .apagarSecao(9)], em: plano) }
    }

    @Test("propriedade: em sequências aleatórias, o plano continua válido, as chaves desconhecidas sobrevivem e o desfazer devolve o mesmo texto")
    func sequenciasAleatorias() throws {
        let analise = try Analise(json: ["bpm": 120.0, "tonalidade": ["tonica": 0, "modo": "maior"], "duracao": 64.0,
                                         "inicios_compasso": .lista((0...32).map { .real(Double($0) * 2) }), "notas_baixo": .lista([]), "acordes": .lista([]),
                                         "secoes": [["id": "S1", "rotulo": "a", "compasso_inicio": 0, "compassos": 16, "energia": 0.5, "vocal": 1.0],
                                                    ["id": "S2", "rotulo": "b", "compasso_inicio": 16, "compassos": 16, "energia": 0.8, "vocal": 1.0]]])
        // o plano de cima sem o que a validação recusa de propósito: a chave a mais no loop e o breque junto com a pausa
        let valido = plano.replacingOccurrences(of: #", "nota": 1"#, with: "").replacingOccurrences(of: #", "breque": {"tempos": 1}"#, with: "")
        #expect(validarPlano(try LeitorJSON.ler(valido), analise: analise, stems: nil).erros == [])
        var gerador = GeradorFixo(semente: 26)
        for _ in 0..<40 {
            var texto = EscritorJSON.escrever(try LeitorJSON.ler(valido), indentacao: 2)
            var historico = HistoricoDoEditor()
            let original = texto
            for _ in 0..<12 {
                let secoes = DocumentoDoPlano(texto: texto).secoes
                let operacao = Self.sortear(secoes, &gerador)
                guard let novo = try? EdicaoDoPlano.aplicar([operacao], em: texto).texto, novo != texto else { continue }
                let resultado = validarPlano(try LeitorJSON.ler(novo), analise: analise, stems: nil)
                #expect(resultado.erros.allSatisfy { $0.contains("o máximo é 160") || $0.contains("batidas podem cair") }, "\(operacao): \(resultado.erros)")
                #expect(DocumentoDoPlano(texto: novo).json?["chave_do_futuro"] == ["a": [1, 2.0]])
                historico.registrar(.init(nome: "x", antes: texto, depois: novo))
                texto = novo
            }
            while let antes = historico.desfazer(textoAtual: texto) { texto = antes }
            #expect(texto == original)
        }
    }

    private static func sortear(_ secoes: [DocumentoDoPlano.Secao], _ gerador: inout GeradorFixo) -> OperacaoDoPlano {
        let secao = secoes.randomElement(using: &gerador)!
        let entra = Int.random(in: 1...secao.compassos, using: &gerador), sai = Int.random(in: entra...secao.compassos, using: &gerador)
        let loop = Int.random(in: 0...2, using: &gerador)
        let par = (secao.compassos / 8) * 4
        let todas: [OperacaoDoPlano] = [
            .adicionarLoop(secao: secao.indice, id: "loop:\(loop)", papel: .textura, volume: Double.random(in: 0...2, using: &gerador), entra: entra, sai: sai),
            .moverLoop(secao: secao.indice, loop: loop, paraSecao: secoes.randomElement(using: &gerador)!.indice, entra: entra, sai: sai),
            .trocarLoop(secao: secao.indice, loop: loop, id: "loop:t\(loop)"),
            .duplicarSecao(secao.indice), .dividirSecao(secao.indice, depoisDoCompasso: par), .apagarSecao(secao.indice),
            .moverSecao(secao.indice, para: secoes.randomElement(using: &gerador)!.indice),
            .redimensionarSecao(secao.indice, compassos: Int.random(in: 1...8, using: &gerador) * 4),
            .volumeDoCanal(secao: nil, .bateria, Double.random(in: 0...2, using: &gerador)),
            .campoDaSecao(secao.indice, .fx, ["reverb_no_vocal"]),
        ]
        return todas.randomElement(using: &gerador)!
    }
}

/// SplitMix64: a mesma sequência em toda rodada.
private struct GeradorFixo: RandomNumberGenerator {
    var estado: UInt64
    init(semente: UInt64) { estado = semente }
    mutating func next() -> UInt64 {
        estado &+= 0x9E37_79B9_7F4A_7C15
        var z = estado
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
