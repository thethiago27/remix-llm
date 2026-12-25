import Foundation
import Testing
@testable import RemixCore

// Tarefa 4.2 do editor de remix (Requisitos 5.5, 5.6, 5.7, 6.1 a 6.5): a `EdicaoDoPlano` troca um valor no `JSONValor` e escreve o texto na
// Forma Canônica, sem passar pelo `Plano`. A propriedade: o texto depois é igual ao de antes em tudo menos o valor editado.

/// Os planos de `exemplos/`, crus (fora da Forma Canônica: várias chaves por linha).
private func planosDeExemplo() throws -> [(nome: String, texto: String)] {
    let pasta = Referencias.repositorio.appendingPathComponent("exemplos", isDirectory: true)
    let nomes = try FileManager.default.contentsOfDirectory(atPath: pasta.path).filter { $0.hasSuffix(".json") }.sorted()
    return try nomes.map { ($0, try String(contentsOf: pasta.appendingPathComponent($0), encoding: .utf8)) }
}

/// Um plano com o que o editor não edita e não pode perder: `formato` 2, `breque`, um `1.0`, uma chave desconhecida, um `kick` de
/// plano antigo, uma seção sem `loops` e uma com `loops` nulo.
private let planoDoFormato2 = """
{
  "formato": 2,
  "bpm": 120.0,
  "kit": "funk",
  "secoes": [
    {"nome": "intro", "compassos": 8, "fonte": "S1", "vocal": "normal", "loops": [{"id": "loop:a/bateria", "volume": 1.0, "papel": "bateria"}],
     "fx": ["riser"], "kick": "x...x...x...x...", "breque": true, "chave_que_o_app_nao_conhece": {"a": [1, 2.0, null]}},
    {"nome": "drop", "compassos": 16, "fonte": "S2", "vocal": "loop", "bateria_original": true, "fx": []},
    {"nome": "outro", "compassos": 8, "fonte": "S1", "vocal": "nenhum", "loops": null}
  ],
  "justificativa": "teste"
}
"""

private func chave(_ campo: CampoDaSecao) -> String {
    switch campo {
    case .fonte: "fonte"
    case .vocal: "vocal"
    case .loopCompassos: "loop_compassos"
    case .bateriaOriginal: "bateria_original"
    case .harmoniaOriginal: "harmonia_original"
    case .fx: "fx"
    case .loops: "loops"
    }
}

/// As edições da propriedade: cada campo da seção, com um valor válido.
private let edicoesDaSecao: [(CampoDaSecao, JSONValor)] = [
    (.fonte, "S3"), (.vocal, "stutter"), (.loopCompassos, .inteiro(4)), (.bateriaOriginal, true), (.harmoniaOriginal, false),
    (.fx, .lista(["filtro_abrindo", "pausa_antes_do_drop"])),
    (.loops, .lista([["id": "loop:a/outro", "volume": .real(0.5), "papel": "percussao"]])),
]

private let edicoesDoPlano: [(CampoDoPlano, JSONValor)] = [(.bpm, .inteiro(123)), (.kit, "house"), (.transporSemitons, .inteiro(-2)), (.swing, .real(0.25))]

/// O plano editado com o campo de volta ao valor de antes (ou sem ele, se não existia), para comparar com o de antes.
private func deVolta(_ editado: JSONValor, secao indice: Int, campo: CampoDaSecao, antes: JSONValor) throws -> JSONValor {
    guard case .objeto(var plano) = editado, case .lista(var secoes)? = plano["secoes"], case .objeto(var secao) = secoes[indice],
          case .objeto(let planoAntes) = antes, case .lista(let secoesAntes)? = planoAntes["secoes"], case .objeto(let secaoAntes) = secoesAntes[indice]
    else { throw ErroDeModelo("plano sem a seção \(indice)") }
    secao[chave(campo)] = secaoAntes[chave(campo)]
    secoes[indice] = .objeto(secao)
    plano["secoes"] = .lista(secoes)
    return .objeto(plano)
}

private func linhasDiferentes(_ a: String, _ b: String) -> Int {
    let la = a.split(separator: "\n", omittingEmptySubsequences: false), lb = b.split(separator: "\n", omittingEmptySubsequences: false)
    guard la.count == lb.count else { return -1 }
    return zip(la, lb).filter { $0 != $1 }.count
}

@Suite("EdicaoDoPlano (tarefa 4.2 do editor)")
struct EditorEdicaoTests {
    @Test("propriedade: em cada plano de exemplos/ e no do formato 2, cada edição de seção muda só o campo, na Forma Canônica")
    func propriedadeDaSecao() throws {
        let planos = try planosDeExemplo() + [("formato 2", planoDoFormato2)]
        #expect(planos.count >= 8)
        for (nome, texto) in planos {
            let antes = try LeitorJSON.ler(texto)
            let canonico = EscritorJSON.escrever(antes, indentacao: 2)
            let secoes = DocumentoDoPlano(texto: texto).secoes
            #expect(!secoes.isEmpty, "\(nome) sem seções")
            for secao in secoes {
                for (campo, valor) in edicoesDaSecao {
                    let editado = try EdicaoDoPlano.trocar(campo, daSecao: secao.indice, por: valor, em: texto)
                    let lido = try LeitorJSON.ler(editado)
                    #expect(editado == EscritorJSON.escrever(lido, indentacao: 2), "\(nome) \(campo): fora da Forma Canônica")
                    #expect(try deVolta(lido, secao: secao.indice, campo: campo, antes: antes) == antes, "\(nome) secoes[\(secao.indice)] \(campo)")
                    // um escalar que já existia muda uma linha só da Forma Canônica (uma lista ou uma chave nova mexem em mais linhas)
                    if let existente = secao.objeto[chave(campo)], ![.fx, .loops].contains(campo), existente != valor {
                        #expect(linhasDiferentes(canonico, editado) == 1, "\(nome) secoes[\(secao.indice)] \(campo): mais de uma linha mudou")
                    }
                }
            }
        }
    }

    @Test("propriedade: cada edição do plano inteiro muda só o campo")
    func propriedadeDoPlano() throws {
        for (nome, texto) in try planosDeExemplo() + [("formato 2", planoDoFormato2)] {
            guard case .objeto(let antes) = try LeitorJSON.ler(texto) else { Issue.record("\(nome) não é objeto"); continue }
            for (campo, valor) in edicoesDoPlano {
                let editado = try EdicaoDoPlano.trocar(campo, por: valor, em: texto)
                guard case .objeto(var lido) = try LeitorJSON.ler(editado) else { Issue.record("\(nome) virou outra coisa"); continue }
                #expect(lido[campo.rawValue] != nil, "\(nome) \(campo) não foi gravado")
                lido[campo.rawValue] = antes[campo.rawValue]
                #expect(lido == antes, "\(nome) \(campo)")
            }
        }
    }

    @Test("o campo do formato que falta vai para o fim do objeto, e os loops ausentes ou nulos viram a lista")
    func campoQueFalta() throws {
        let semLoop = try EdicaoDoPlano.trocar(.loopCompassos, daSecao: 1, por: .inteiro(2), em: planoDoFormato2)
        let secao1 = try #require(DocumentoDoPlano(texto: semLoop).secoes.first { $0.indice == 1 })
        #expect(secao1.objeto.chaves.last == "loop_compassos")
        #expect(secao1.objeto["loop_compassos"] == .inteiro(2))

        let loops: JSONValor = [["id": "loop:a/x", "volume": .real(0.8), "papel": "baixo"]]
        for indice in [1, 2] {
            let editado = try EdicaoDoPlano.trocar(.loops, daSecao: indice, por: loops, em: planoDoFormato2)
            let secao = try #require(DocumentoDoPlano(texto: editado).secoes.first { $0.indice == indice })
            #expect(secao.objeto["loops"] == loops)
            #expect(secao.objeto.chaves.last == "loops", "a chave que falta vai para o fim, e a nula muda no lugar")
        }
    }

    @Test("inteiro continua inteiro, real continua real, e o campo novo segue o tipo do schema")
    func tiposDosNumeros() throws {
        // bpm 120.0 (real) continua real, mesmo com um inteiro
        let bpmReal = try EdicaoDoPlano.trocar(.bpm, por: .inteiro(124), em: planoDoFormato2)
        #expect(try LeitorJSON.ler(bpmReal)["bpm"] == .real(124))
        // bpm 120 (inteiro) continua inteiro com um real inteiro, e vira real com fração
        let funk = try #require(try planosDeExemplo().first { $0.nome == "plano_funk.json" }).texto
        #expect(try LeitorJSON.ler(try EdicaoDoPlano.trocar(.bpm, por: .real(124), em: funk))["bpm"] == .inteiro(124))
        #expect(try LeitorJSON.ler(try EdicaoDoPlano.trocar(.bpm, por: .real(124.5), em: funk))["bpm"] == .real(124.5))
        // campos que faltam: swing real; transpor_semitons e loop_compassos inteiros
        #expect(try LeitorJSON.ler(try EdicaoDoPlano.trocar(.swing, por: .inteiro(0), em: funk))["swing"] == .real(0))
        #expect(try LeitorJSON.ler(try EdicaoDoPlano.trocar(.transporSemitons, por: .real(2), em: planoDoFormato2))["transpor_semitons"] == .inteiro(2))
        let loop = try EdicaoDoPlano.trocar(.loopCompassos, daSecao: 0, por: .real(4), em: planoDoFormato2)
        #expect(DocumentoDoPlano(texto: loop).secoes.first?.objeto["loop_compassos"] == .inteiro(4))
        // o 1.0 de antes segue 1.0 no texto
        #expect(loop.contains("\"volume\": 1.0"))
        // a função dos números
        #expect(EdicaoDoPlano.numero(3, como: .inteiro(2), tipoDoSchema: .real) == .inteiro(3))
        #expect(EdicaoDoPlano.numero(3, como: .real(2), tipoDoSchema: .inteiro) == .real(3))
        #expect(EdicaoDoPlano.numero(3, como: nil, tipoDoSchema: .inteiro) == .inteiro(3))
        #expect(EdicaoDoPlano.numero(3, como: nil, tipoDoSchema: .real) == .real(3))
        #expect(EdicaoDoPlano.numero(2.5, como: .inteiro(2), tipoDoSchema: .inteiro) == .real(2.5))
    }

    @Test("texto fora da Forma Canônica sai na Forma Canônica, igual ao Formatar, menos a linha editada")
    func formaCanonica() throws {
        let funk = try #require(try planosDeExemplo().first { $0.nome == "plano_funk.json" }).texto
        let formatado = try EditorDoPlano.formatar(funk)
        #expect(formatado != funk)
        let editado = try EdicaoDoPlano.trocar(.fonte, daSecao: 0, por: "S1", em: funk)
        #expect(linhasDiferentes(formatado, editado) == 1)
        #expect(editado.contains("\"fonte\": \"S1\""))
    }

    @Test("índice fora do intervalo, JSON quebrado e valor de outro tipo dão erro")
    func erros() throws {
        #expect(throws: ErroDeEdicao.secaoInexistente(3)) { try EdicaoDoPlano.trocar(.fonte, daSecao: 3, por: "S1", em: planoDoFormato2) }
        #expect(throws: ErroDeEdicao.secaoInexistente(-1)) { try EdicaoDoPlano.trocar(.fonte, daSecao: -1, por: "S1", em: planoDoFormato2) }
        let quebrado = "{\n  \"bpm\": 120,\n  \"secoes\": [\n"
        let erroDoLeitor: ErroDeJSON
        do { _ = try LeitorJSON.ler(quebrado); Issue.record("o JSON abriu"); return } catch { erroDoLeitor = error }
        #expect(throws: ErroDeEdicao.jsonInvalido(mensagem: erroDoLeitor.motivo, linha: erroDoLeitor.linha, coluna: erroDoLeitor.coluna)) {
            try EdicaoDoPlano.trocar(.fonte, daSecao: 0, por: "S1", em: quebrado)
        }
        #expect(throws: ErroDeEdicao.self) { try EdicaoDoPlano.trocar(.fonte, daSecao: 0, por: .inteiro(3), em: planoDoFormato2) }
        #expect(throws: ErroDeEdicao.self) { try EdicaoDoPlano.trocar(.bpm, por: "rápido", em: planoDoFormato2) }
        #expect(throws: ErroDeEdicao.self) { try EdicaoDoPlano.trocar(.fx, daSecao: 0, por: .lista([.inteiro(1)]), em: planoDoFormato2) }
        #expect(throws: ErroDeEdicao.self) { try EdicaoDoPlano.trocar(.bpm, por: 120, em: "[1, 2]") }
    }
}
