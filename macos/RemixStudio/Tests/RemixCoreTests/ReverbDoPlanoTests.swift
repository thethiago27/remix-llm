import Foundation
import Testing
@testable import RemixCore

// Testes do campo `reverb` na raiz do plano (`F-REVERB-ESTUDIO`) e da extensão `bypass_below_hz` em `saturacao` (`F-SAT-NEURAL`).

private func base() throws -> (analise: Analise, plano: JSONValor) {
    let bases = try #require(LeitorJSON.ler(Referencias.texto("planejamento/validacao_bases.json")).objeto)
    let bloco = try #require(bases.pares.first)
    let plano = try #require(bloco.valor["planos"]?.objeto?.pares.first?.valor)
    return (try AnalisesDeReferencia.carregar(bloco.chave), plano)
}

private func comReverb(_ plano: JSONValor, _ valor: JSONValor) throws -> JSONValor {
    guard case .objeto(var objeto) = plano else { throw ErroDeModelo("plano sem objeto") }
    objeto["reverb"] = valor
    return .objeto(objeto)
}

private func obj(_ pares: (String, JSONValor)...) -> JSONValor { .objeto(ObjetoJSON(pares)) }

@Suite("O campo reverb do formato 2, na raiz do plano (F-REVERB-ESTUDIO)")
struct ReverbDoPlanoTests {
    @Test("o catálogo do formato 2 tem reverb na raiz, honrado pela F-REVERB-ESTUDIO")
    func noCatalogo() throws {
        let campo = try #require(CampoDoFormato2.catalogo.first { $0.nome == "reverb" })
        #expect(campo.flag == "F-REVERB-ESTUDIO" && campo.nivel == .raiz)
        #expect(CampoDoFormato2.salasDeReverb == ["vocal_hall", "chamber", "room", "dense_room", "airy"])
    }

    @Test("valores válidos validam como o plano sem o campo, com e sem a flag")
    func valoresValidos() throws {
        let (analise, plano) = try base()
        let todos = try AnalisesDeReferencia.conjunto("todos")
        let semCampo = validarPlano(plano, analise: analise, stems: todos)
        #expect(semCampo.ok, "\(semCampo.erros)")
        let validos: [JSONValor] = [
            .nulo,
            obj(),
            obj(("sala", .nulo), ("pre_delay_ms", .nulo), ("mono_maker_hz", .nulo)),
            obj(("sala", .texto("vocal_hall")), ("pre_delay_ms", .real(18)), ("mono_maker_hz", .real(140))),
            obj(("sala", .texto("chamber")), ("pre_delay_ms", .inteiro(0)), ("mono_maker_hz", .inteiro(0))),
            obj(("sala", .texto("room")), ("pre_delay_ms", .inteiro(80)), ("mono_maker_hz", .inteiro(40))),
            obj(("sala", .texto("dense_room")), ("mono_maker_hz", .inteiro(250))),
            obj(("sala", .texto("airy"))),
        ]
        for valor in validos {
            #expect(validarPlano(try comReverb(plano, valor), analise: analise, stems: todos) == semCampo, "\(valor)")
            #expect(validarPlano(try comReverb(plano, valor), analise: analise, stems: todos, flags: ["F-REVERB-ESTUDIO"]) == semCampo, "\(valor)")
        }
    }

    @Test("valores inválidos dão erro claro com a mensagem do motor")
    func valoresInvalidos() throws {
        let (analise, plano) = try base()
        let todos = try AnalisesDeReferencia.conjunto("todos")
        let semCampo = validarPlano(plano, analise: analise, stems: todos)
        let casos: [(JSONValor, String)] = [
            (.texto("vocal_hall"), "reverb deve ser um objeto com 'sala', 'pre_delay_ms' e/ou 'mono_maker_hz'."),
            (obj(("sala", .texto("catedral"))), "reverb.sala deve ser um de vocal_hall, chamber, room, dense_room, airy."),
            (obj(("pre_delay_ms", .real(-1))), "reverb.pre_delay_ms deve ser um número entre 0 e 80."),
            (obj(("pre_delay_ms", .real(81))), "reverb.pre_delay_ms deve ser um número entre 0 e 80."),
            (obj(("pre_delay_ms", .booleano(true))), "reverb.pre_delay_ms deve ser um número entre 0 e 80."),
            (obj(("mono_maker_hz", .real(25))), "reverb.mono_maker_hz deve ser 0 ou um número entre 40 e 250."),
            (obj(("mono_maker_hz", .real(300))), "reverb.mono_maker_hz deve ser 0 ou um número entre 40 e 250."),
            (obj(("tamanho", .real(0.5))), "reverb só aceita 'sala', 'pre_delay_ms' e 'mono_maker_hz' (recebi 'tamanho')."),
        ]
        for (valor, mensagem) in casos {
            let r = validarPlano(try comReverb(plano, valor), analise: analise, stems: todos)
            #expect(r.erros == semCampo.erros + [mensagem], "\(valor): \(r.erros)")
        }
    }

    @Test("leitor e escritor preservam reverb na raiz em ida e volta; schema só expõe com F-REVERB-ESTUDIO")
    func leitorEscritorESchema() throws {
        let (analise, plano) = try base()
        let valor = obj(("sala", .texto("airy")), ("pre_delay_ms", .real(24)), ("mono_maker_hz", .real(150)))
        let lido = try Plano(json: try comReverb(plano, valor))
        #expect(lido.camposDaRaiz["reverb"] == valor)
        let escrito = lido.paraDict()
        #expect(try Plano(json: escrito) == lido)

        func prop(_ s: JSONValor, _ caminho: [String]) -> JSONValor? {
            caminho.reduce(Optional(s)) { atual, chave in if case .objeto(let o)? = atual { o[chave] } else { nil } }
        }
        let sem = SchemaDoFormato2.para(analise, stems: nil, flags: [])
        let com = SchemaDoFormato2.para(analise, stems: nil, flags: ["F-REVERB-ESTUDIO"])
        #expect(prop(sem, ["properties", "reverb"]) == nil)
        let rev = try #require(prop(com, ["properties", "reverb"]))
        #expect(prop(rev, ["properties", "sala", "enum"]) == .textos(CampoDoFormato2.salasDeReverb))
        #expect(prop(rev, ["properties", "pre_delay_ms", "maximum"]) == .inteiro(80))
        #expect(prop(rev, ["properties", "mono_maker_hz", "maximum"]) == .inteiro(250))
        #expect(prop(rev, ["additionalProperties"]) == .booleano(false))

        // Schema de saturacao agora também expõe bypass_below_hz
        let comSat = SchemaDoFormato2.para(analise, stems: nil, flags: ["F-SAT-NEURAL"])
        #expect(prop(comSat, ["properties", "saturacao", "properties", "bypass_below_hz", "maximum"]) == .inteiro(250))
    }
}
