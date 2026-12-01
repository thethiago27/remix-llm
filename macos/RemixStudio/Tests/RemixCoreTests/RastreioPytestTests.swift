import Foundation
import Testing
@testable import RemixCore

// Tarefa 27.1: os testes pytest de planejamento e validação que não tinham um equivalente direto em Swift (a tabela fica em
// `Tests/RASTREIO-PYTEST.md`). Cada teste leva no título o nome do pytest de onde veio e faz as mesmas perguntas, com as mesmas análises de teste:
// `analise` de tests/test_plano.py e tests/test_sprint1.py, e `analise_base` de tests/test_sprint4.py.

/// `analise` de tests/test_plano.py e tests/test_sprint1.py: 118 BPM, Lá menor, 5 seções em 48 compassos, sem baixo nem acordes.
private let analiseDosPytest = Analise(
    bpm: 118, tonalidade: Tonalidade(tonica: 9, modo: .menor), iniciosCompasso: (0...48).map { Double($0 * 240) / 118 },
    secoes: [Secao(id: "S1", rotulo: "A", compassoInicio: 0, compassos: 8, energia: 0, vocal: 0),
             Secao(id: "S2", rotulo: "B", compassoInicio: 8, compassos: 16, energia: 0.6, vocal: 1),
             Secao(id: "S3", rotulo: "C", compassoInicio: 24, compassos: 8, energia: 1, vocal: 1),
             Secao(id: "S4", rotulo: "B", compassoInicio: 32, compassos: 8, energia: 0.6, vocal: 1),
             Secao(id: "S5", rotulo: "C", compassoInicio: 40, compassos: 8, energia: 1, vocal: 1)],
    duracao: 100)

/// `analise_base` de tests/test_sprint4.py: 120 BPM, Dó maior, 3 seções em 32 compassos, baixo e acordes Lám, Fá, Dó, Sol.
private let analiseBaseDosPytest = Analise(
    bpm: 120, tonalidade: Tonalidade(tonica: 0, modo: .maior), iniciosCompasso: (0...32).map { Double($0) * 2 },
    secoes: [Secao(id: "S1", rotulo: "A", compassoInicio: 0, compassos: 8, energia: 0.1, vocal: 0),
             Secao(id: "S2", rotulo: "B", compassoInicio: 8, compassos: 16, energia: 0.6, vocal: 1),
             Secao(id: "S3", rotulo: "C", compassoInicio: 24, compassos: 8, energia: 1, vocal: 1)],
    duracao: 64, notasBaixo: Array(repeating: [9, 5, 0, 7], count: 8).flatMap { $0 },
    acordes: Array(repeating: [Acorde(tonica: 9, qualidade: .menor), Acorde(tonica: 5, qualidade: .maior), Acorde(tonica: 0, qualidade: .maior),
                               Acorde(tonica: 7, qualidade: .maior)], count: 8).flatMap { $0 })

/// Um passo do caminho dentro do JSON: a chave de um objeto ou o índice de uma lista.
private enum Passo: ExpressibleByStringLiteral, ExpressibleByIntegerLiteral {
    case chave(String), indice(Int)
    init(stringLiteral valor: String) { self = .chave(valor) }
    init(integerLiteral valor: Int) { self = .indice(valor) }
}

private extension JSONValor {
    /// Como `dados[...][...] = novo` no Python: a chave existente fica no lugar, a nova vai para o fim e `nil` remove a chave (o `pop`).
    mutating func trocar(_ caminho: [Passo], por novo: JSONValor?) {
        guard let passo = caminho.first else {
            if let novo { self = novo }
            return
        }
        let resto = Array(caminho.dropFirst())
        switch (self, passo) {
        case (.objeto(var objeto), .chave(let chave)):
            if resto.isEmpty {
                objeto[chave] = novo
            } else {
                var filho = objeto[chave] ?? .nulo
                filho.trocar(resto, por: novo)
                objeto[chave] = filho
            }
            self = .objeto(objeto)
        case (.lista(var lista), .indice(let i)) where lista.indices.contains(i):
            if resto.isEmpty {
                if let novo { lista[i] = novo } else { lista.remove(at: i) }
            } else {
                lista[i].trocar(resto, por: novo)
            }
            self = .lista(lista)
        default:
            Issue.record("o caminho \(caminho) não existe no plano")
        }
    }
}

private func planoDasRegras(bpmAlvo: Double = 124) -> JSONValor { PlanejadorPorRegras(bpmAlvo: bpmAlvo).planejar(analiseDosPytest, stems: nil) }
private func erros(_ dados: JSONValor, stems: Set<String>? = nil) -> [String] { validarPlano(dados, analise: analiseDosPytest, stems: stems).erros }
private func valido(_ dados: JSONValor) -> Bool { validarPlano(dados, analise: analiseDosPytest, stems: nil).ok }

@Suite("Rastreio dos pytest: planejamento e validação (tarefa 27.1)")
struct RastreioPytestTests {
    @Test("test_plano_das_regras_e_valido_e_usa_o_refrao: o plano das regras a 124 BPM é válido e todo drop toca o refrão (S3)")
    func planoDasRegrasUsaORefrao() throws {
        let dados = planoDasRegras()
        #expect(valido(dados))
        let plano = try Plano(json: dados)
        let drops = plano.secoes.filter { $0.nome == "drop" }
        #expect(!drops.isEmpty && drops.allSatisfy { $0.fonte == "S3" }, "\(drops.map(\.fonte))")
        #expect(plano.bpm == 124)
    }

    @Test("test_validacao_aponta_cada_erro: BPM fora da faixa, compassos, fonte, padrão e efeito errados dão um erro cada, e um cita S9")
    func validacaoApontaCadaErro() {
        var dados = planoDasRegras()
        dados.trocar(["bpm"], por: 174)
        dados.trocar(["secoes", 1, "compassos"], por: 7)
        dados.trocar(["secoes", 2, "fonte"], por: "S9")
        dados.trocar(["secoes", 2, "kick"], por: "x...x")
        dados.trocar(["secoes", 3, "fx"], por: ["inventado"])
        let lista = erros(dados)
        #expect(lista.count == 5, "\(lista)")
        #expect(lista.contains { $0.contains("S9") })
    }

    @Test("test_funk_com_tambor_e_808: perc e o baixo 808 passam e chegam ao plano; timbre 'tuba' e perc de 4 passos dão erro")
    func funkComTamborE808() throws {
        var dados = planoDasRegras()
        dados.trocar(["secoes", 2, "kick"], por: "x..x..x...x..x..")
        dados.trocar(["secoes", 2, "perc"], por: "..x..x..x..x..x.")
        dados.trocar(["secoes", 2, "baixo"], por: ["padrao": "x..x..x...x..x..", "graus": [1], "timbre": "808"])
        #expect(valido(dados), "\(erros(dados))")
        let secao = try Plano(json: dados).secoes[2]
        #expect(secao.perc == "..x..x..x..x..x." && secao.baixo.timbre == .b808)

        dados.trocar(["secoes", 2, "baixo", "timbre"], por: "tuba")
        dados.trocar(["secoes", 2, "perc"], por: "x..x")
        let lista = erros(dados)
        #expect(lista.contains { $0.contains("timbre") } && lista.contains { $0.contains("'perc'") }, "\(lista)")
    }

    @Test("test_kit_funk_padroes_de_dois_compassos_e_harmonia: kit funk, kick de 32 passos, harmonia e baixo seguindo o original passam; kit techno e seção sem fonte dão erro")
    func kitFunkEHarmonia() throws {
        var dados = planoDasRegras()
        dados.trocar(["kit"], por: "funk")
        dados.trocar(["secoes", 2, "kick"], por: "x..x..x...x..x..x..x..x...x.x.x.")
        dados.trocar(["secoes", 2, "harmonia_original"], por: true)
        dados.trocar(["secoes", 2, "baixo"], por: ["padrao": "x..x..x...x..x..", "graus": [1], "timbre": "808", "seguir_original": true])
        #expect(valido(dados), "\(erros(dados))")
        let plano = try Plano(json: dados)
        #expect(plano.kit == .funk && plano.secoes[2].harmoniaOriginal && plano.secoes[2].baixo.seguirOriginal)

        dados.trocar(["secoes", 0, "harmonia_original"], por: true)  // a intro não tem fonte
        dados.trocar(["secoes", 0, "baixo"], por: ["padrao": "x...............", "graus": [1], "seguir_original": true])
        dados.trocar(["kit"], por: "techno")
        let lista = erros(dados)
        #expect(lista.contains { $0.contains("kit") }, "\(lista)")
        #expect(lista.contains { $0.contains("harmonia") }, "\(lista)")
        #expect(lista.contains { $0.contains("seguir_original") }, "\(lista)")
    }

    @Test("test_chops_e_swing: swing 0,2 e chops passam e voltam iguais; swing 0,9, padrão de 4 passos, grau 15 e fonte S9 dão erro")
    func chopsESwing() throws {
        var dados = planoDasRegras()
        dados.trocar(["swing"], por: 0.2)
        dados.trocar(["secoes", 0, "chops"], por: ["padrao": "x..x..x...x.x...", "graus": [5, 4, 8, 10], "fonte": "S3"])
        #expect(valido(dados), "\(erros(dados))")
        let plano = try Plano(json: dados)
        #expect(plano.swing == 0.2 && plano.secoes[0].chops?.graus == [5, 4, 8, 10])
        #expect(try Plano(json: plano.paraDict()) == plano)

        dados.trocar(["swing"], por: 0.9)
        dados.trocar(["secoes", 0, "chops"], por: ["padrao": "x..x", "graus": [15], "fonte": "S9"])
        let lista = erros(dados)
        for trecho in ["swing", "chops.padrao", "chops.graus", "sílabas"] { #expect(lista.contains { $0.contains(trecho) }, "\(trecho): \(lista)") }
    }

    @Test("test_sintes_validacao: supersaw com voicing 5, melodia com graus, baixo slap e os efeitos passam; instrumento, melodia sem graus, voicing e acordes sem fonte dão erro")
    func sintesValidacao() throws {
        var dados = planoDasRegras()
        dados.trocar(["secoes", 2, "sintes"], por: [
            ["instrumento": "supersaw", "papel": "acordes", "padrao": "x..x..x...x..x..", "voicing": "5"],
            ["instrumento": "pluck", "papel": "melodia", "padrao": "x.x.x.x.x.x.x.x.", "graus": [1, 3, 5, 8]],
        ])
        dados.trocar(["secoes", 2, "baixo"], por: ["padrao": "..x...x...x...x.", "graus": [1], "timbre": "slap", "seguir_original": true])
        dados.trocar(["secoes", 2, "fx"], por: ["impacto"])
        dados.trocar(["secoes", 1, "fx"], por: ["rolo_de_caixa"])
        #expect(valido(dados), "\(erros(dados))")
        let plano = try Plano(json: dados)
        #expect(plano.secoes[2].sintes[0].voicing == .cinco && plano.secoes[2].baixo.timbre == .slap)
        #expect(try Plano(json: plano.paraDict()) == plano)

        dados.trocar(["secoes", 0, "sintes"], por: [  // a intro não tem fonte: acordes precisam de graus
            ["instrumento": "theremin", "papel": "acordes", "padrao": "x..............."],
            ["instrumento": "piano", "papel": "melodia", "padrao": "x..............."],
            ["instrumento": "piano", "papel": "acordes", "padrao": "x...............", "voicing": "sus4"],
        ])
        let texto = erros(dados).joined(separator: " ")
        for trecho in ["instrumento", "melodia precisa", "voicing", "graus"] { #expect(texto.contains(trecho), "\(trecho): \(texto)") }
    }

    @Test("test_tom_do_plano_corrige_a_escala: o tom Réb maior passa, vira (1, maior) e volta igual; tom 'Xis lídio' dá erro")
    func tomDoPlano() throws {
        var dados = planoDasRegras()
        dados.trocar(["tom"], por: ["tonica": "Réb", "modo": "maior"])
        #expect(valido(dados), "\(erros(dados))")
        let plano = try Plano(json: dados)
        #expect(plano.tom == Tonalidade(tonica: 1, modo: .maior))
        #expect(try Plano(json: plano.paraDict()) == plano)
        dados.trocar(["tom"], por: ["tonica": "Xis", "modo": "lídio"])
        #expect(erros(dados).contains { $0.contains("tom") }, "\(erros(dados))")
    }

    @Test("test_validacao_nao_quebra_com_planos_malformados: tipos errados em cada campo viram erros com o nome do campo, sem lançar")
    func planosMalformados() {
        var dados = planoDasRegras()
        dados.trocar(["swing"], por: false)
        dados.trocar(["transpor_semitons"], por: true)
        dados.trocar(["secoes", 0, "nome"], por: nil)
        dados.trocar(["secoes", 1, "baixo"], por: "x...x...")
        dados.trocar(["secoes", 1, "fx"], por: 123)
        dados.trocar(["secoes", 2, "vocal"], por: "loop")
        dados.trocar(["secoes", 2, "loop_compassos"], por: true)
        dados.trocar(["secoes", 2, "baixo", "graus"], por: [true])
        dados.trocar(["secoes", 2, "sintes"], por: [["instrumento": "piano", "papel": "melodia", "padrao": "x...............", "graus": [true], "oitava": true]])
        let resultado = validarPlano(dados, analise: analiseDosPytest, stems: nil)
        #expect(!resultado.ok)
        let texto = resultado.erros.joined(separator: "\n")
        for trecho in ["swing", "transpor_semitons", "'nome'", "'baixo'", "fx", "loop_compassos", "baixo.graus", "oitava"] {
            #expect(texto.contains(trecho), "\(trecho): \(texto)")
        }
    }

    @Test("test_validacao_chops_vazio_nao_mascara_vocal_exposto: chops com padrão vazio passa, e o aviso do vocal exposto (artefatos) continua")
    func chopsVazioNaoMascaraVocalExposto() {
        let dados: JSONValor = ["justificativa": "teste", "bpm": 120, "secoes": [
            ["nome": "solo", "compassos": 4, "fonte": "S3", "vocal": "normal", "chops": ["padrao": "", "graus": [1], "fonte": "S1"]],
        ]]
        let resultado = validarPlano(dados, analise: analiseDosPytest, stems: nil)
        #expect(resultado.ok, "\(resultado.erros)")
        #expect(resultado.avisos.contains { $0.contains("artefatos") }, "\(resultado.avisos)")
    }

    @Test("test_validacao_stems_e_llm_corrige_com_stems_uvr: com vocals e instrumental o resumo traz stems_disponiveis e a bateria original pede drums.wav")
    func stemsDoUVR() {
        let stems: Set<String> = ["vocals", "instrumental"]
        #expect(EscritorJSON.escrever(resumoParaLLM(analiseDosPytest, stems: stems), indentacao: nil).contains("stems_disponiveis"))
        var ruim = planoDasRegras()
        ruim.trocar(["secoes", 2, "bateria_original"], por: true)
        let resultado = validarPlano(ruim, analise: analiseDosPytest, stems: stems)
        #expect(!resultado.ok && resultado.erros.contains { $0.contains("drums.wav") }, "\(resultado.erros)")
    }

    @Test("test_volume_por_camada_validacao_e_efeito_no_render (validação): volume 0,6 e 1,3 e voicing 7 passam e voltam iguais; 2,5 e true dão erro")
    func volumePorCamada() throws {
        var dados = try PlanejadorPorRegras(bpmAlvo: 124, estilo: "piano_house").planejar(analiseBaseDosPytest, stems: nil)
        dados.trocar(["secoes", 1, "baixo", "volume"], por: 0.6)
        dados.trocar(["secoes", 1, "sintes", 0, "volume"], por: 1.3)
        dados.trocar(["secoes", 1, "sintes", 0, "voicing"], por: "7")
        #expect(validarPlano(dados, analise: analiseBaseDosPytest, stems: nil).ok, "\(validarPlano(dados, analise: analiseBaseDosPytest, stems: nil).erros)")
        let plano = try Plano(json: dados)
        #expect(plano.secoes[1].baixo.volume == 0.6 && plano.secoes[1].sintes[0].volume == 1.3 && plano.secoes[1].sintes[0].voicing == .setima)
        #expect(try Plano(json: plano.paraDict()) == plano)

        dados.trocar(["secoes", 1, "baixo", "volume"], por: 2.5)
        dados.trocar(["secoes", 1, "sintes", 0, "volume"], por: true)
        let texto = validarPlano(dados, analise: analiseBaseDosPytest, stems: nil).erros.joined(separator: "\n")
        #expect(texto.contains("baixo.volume") && texto.contains("'volume'"), "\(texto)")
    }
}
