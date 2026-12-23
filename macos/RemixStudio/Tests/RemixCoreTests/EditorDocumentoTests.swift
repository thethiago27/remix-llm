import Foundation
import Testing
@testable import RemixCore

// Tarefa 1.1 do editor de remix (Requisitos 2.1, 2.9, 2.10 e 6.5): o `DocumentoDoPlano` lê o texto do plano uma vez por mudança e dá à timeline
// as seções, o começo de cada uma no arranjo e a Forma Canônica. O JSON quebrado tem a mensagem de `EditorDoPlano.verificar`, e uma seção que a
// timeline não sabe desenhar fica de fora, com o motivo.

/// Uma análise pequena: os casos de JSON quebrado falham antes de a análise ser usada (as análises capturadas do Python saíram em e078f42).
private func analiseSintetica() throws -> Analise {
    try Analise(json: [
        "bpm": 128.0,
        "tonalidade": ["tonica": 0, "modo": "maior"],
        "inicios_compasso": [0.0, 1.875, 3.75, 5.625, 7.5],
        "secoes": [[
            "id": "S1", "rotulo": "refrao", "compasso_inicio": 0, "compassos": 4, "energia": 0.9, "vocal": 0.8,
        ]],
        "duracao": 7.5,
        "notas_baixo": [0, 0, 0, 0],
        "acordes": [[0, "maior"], [0, "maior"], [0, "maior"], [0, "maior"]],
    ])
}

private func textoDoExemplo(_ nome: String) throws -> String {
    try String(contentsOf: Referencias.repositorio.appendingPathComponent("exemplos/\(nome)"), encoding: .utf8)
}

/// O texto compacto de um plano com as seções dadas.
private func textoDoPlano(_ secoes: [JSONValor]) -> String {
    EscritorJSON.escrever(["bpm": 120, "secoes": .lista(secoes)], indentacao: nil)
}

/// Uma seção com `compassos` trocado; `nil` tira a chave.
private func secao(_ nome: String, compassos: JSONValor?) -> JSONValor {
    var objeto = ObjetoJSON([("nome", .texto(nome))])
    objeto["compassos"] = compassos
    return .objeto(objeto)
}

@Suite("DocumentoDoPlano: as seções do texto do plano para a timeline (tarefa 1.1 do editor)")
struct EditorDocumentoTests {
    @Test("lê as 8 seções de plano_funk.json com nome, compassos, o começo no arranjo e o objeto cru, e a Forma Canônica do EscritorJSON")
    func planoFunk() throws {
        let texto = try textoDoExemplo("plano_funk.json")
        let json = try LeitorJSON.ler(texto)
        let documento = DocumentoDoPlano(texto: texto)

        #expect(documento.erro == nil)
        #expect(documento.texto == texto)
        #expect(documento.json == json)
        #expect(documento.secoes.map(\.nome) == ["intro", "verso", "breque", "drop", "respiro", "breque", "drop", "outro"])
        #expect(documento.secoes.map(\.compassos) == [8, 16, 4, 16, 8, 4, 16, 8])
        #expect(documento.secoes.map(\.inicio) == [0, 8, 24, 28, 44, 52, 56, 72])
        #expect(documento.secoes.map(\.indice) == Array(0..<8))
        let crus = try #require(json.objeto?["secoes"]?.lista).compactMap(\.objeto)
        #expect(crus.count == 8)
        #expect(documento.secoes.map(\.objeto) == crus)
        #expect(documento.formaCanonica == EscritorJSON.escrever(json, indentacao: 2))
        #expect(documento.formaCanonica != texto, "o exemplo tem objetos numa linha só, então o texto não está na Forma Canônica")
    }

    @Test("a Forma Canônica guarda a ordem das chaves, o 1.0, o inteiro e as chaves que o app não conhece, e um texto já nela volta igual")
    func formaCanonica() throws {
        let texto = #"{"swing": 0.0, "bpm": 120.0, "formato": 2, "secoes": [{"compassos": 8, "nome": "a", "grave": {"volume": 1.0}}], "chave_nova": null}"#
        let documento = DocumentoDoPlano(texto: texto)
        let canonica = try #require(documento.formaCanonica)

        #expect(canonica == """
        {
          "swing": 0.0,
          "bpm": 120.0,
          "formato": 2,
          "secoes": [
            {
              "compassos": 8,
              "nome": "a",
              "grave": {
                "volume": 1.0
              }
            }
          ],
          "chave_nova": null
        }
        """)
        #expect(DocumentoDoPlano(texto: canonica).formaCanonica == canonica)
        #expect(documento.secoes.map(\.nome) == ["a"] && documento.erro == nil)
    }

    @Test("JSON quebrado dá a mesma mensagem de EditorDoPlano.verificar, com linha e coluna, e nenhuma seção nem Forma Canônica",
          arguments: [
              "{\n  \"bpm\": 124,\n  \"secoes\": [}\n",
              "",
              "{\"bpm\": 120, \"secoes\": [{\"nome\": \"a\", \"compassos\": 8},]}",
              "{\"bpm\": 120, \"secoes\": [{\"nome\": \"a\", \"compassos\": 8}]",
          ])
    func jsonQuebrado(texto: String) throws {
        let analise = try analiseSintetica()
        guard case .jsonInvalido(let mensagem, _, _) = EditorDoPlano.verificar(texto, analise: analise, stems: ["vocals"]) else {
            Issue.record("o texto devia ser JSON inválido para o EditorDoPlano")
            return
        }
        let documento = DocumentoDoPlano(texto: texto)
        #expect(documento.erro == mensagem)
        #expect(documento.json == nil && documento.formaCanonica == nil && documento.secoes.isEmpty)
    }

    @Test("o exemplo cortado no meio também dá a mensagem do EditorDoPlano, com a linha e a coluna do corte")
    func exemploCortado() throws {
        let texto = String(try textoDoExemplo("plano_funk.json").prefix(1500))
        let analise = try analiseSintetica()
        guard case .jsonInvalido(let mensagem, let linha, _) = EditorDoPlano.verificar(texto, analise: analise, stems: nil) else {
            Issue.record("o texto cortado devia ser JSON inválido")
            return
        }
        #expect(linha > 1)
        #expect(DocumentoDoPlano(texto: texto).erro == mensagem)
    }

    @Test("compassos que não é inteiro de 1 a 160 dá erro, a seção não entra, e a seguinte começa logo depois da anterior",
          arguments: [.real(8.0), .texto("8"), .nulo, .booleano(true), .lista([]), .inteiro(0), .inteiro(-4), .inteiro(161),
                      .inteiro(Int64.max), nil] as [JSONValor?])
    func compassosForaDoFormato(compassos: JSONValor?) {
        let texto = textoDoPlano([secao("a", compassos: 8), secao("b", compassos: compassos), secao("c", compassos: 4)])
        let documento = DocumentoDoPlano(texto: texto)

        #expect(documento.secoes.map(\.nome) == ["a", "c"])
        #expect(documento.secoes.map(\.indice) == [0, 2])
        #expect(documento.secoes.map(\.inicio) == [0, 8])
        let recebi = compassos.map(reprDoValor) ?? "None"
        #expect(documento.erro == "secoes[1]: 'compassos' precisa ser um inteiro de 1 a 160 (recebi \(recebi)).")
        #expect(documento.formaCanonica != nil, "o JSON abre, então a Forma Canônica existe")
    }

    @Test("compassos 1 e 160, as bordas, entram na timeline")
    func compassosNasBordas() {
        let documento = DocumentoDoPlano(texto: textoDoPlano([secao("a", compassos: 1), secao("b", compassos: 160), secao("c", compassos: 4)]))
        #expect(documento.erro == nil)
        #expect(documento.secoes.map(\.compassos) == [1, 160, 4])
        #expect(documento.secoes.map(\.inicio) == [0, 1, 161])
    }

    @Test("com duas seções ruins, o erro é o da primeira")
    func primeiroErro() {
        let documento = DocumentoDoPlano(texto: textoDoPlano([secao("a", compassos: 8), secao("b", compassos: 0), secao("c", compassos: "x")]))
        #expect(documento.secoes.map(\.nome) == ["a"])
        #expect(documento.erro == "secoes[1]: 'compassos' precisa ser um inteiro de 1 a 160 (recebi 0).")
    }

    @Test("seção que não é objeto ou sem nome de texto não entra, com o motivo; o nome vazio entra")
    func secaoSemNome() {
        let semObjeto = DocumentoDoPlano(texto: textoDoPlano([8, secao("b", compassos: 4)]))
        #expect(semObjeto.secoes.map(\.nome) == ["b"] && semObjeto.secoes.map(\.inicio) == [0])
        #expect(semObjeto.erro == "secoes[0] precisa ser um objeto.")

        let semNome = DocumentoDoPlano(texto: textoDoPlano([["compassos": 8], ["nome": 3, "compassos": 8], secao("", compassos: 4)]))
        #expect(semNome.secoes.map(\.nome) == [""])
        #expect(semNome.secoes.map(\.indice) == [2])
        #expect(semNome.erro == "secoes[0]: 'nome' precisa ser um texto.")
    }

    @Test("plano sem seções: a lista vazia não tem erro; sem lista, ou com outra coisa no lugar, ou sem objeto no topo, tem")
    func planoSemSecoes() {
        let vazio = DocumentoDoPlano(texto: #"{"bpm": 120, "secoes": []}"#)
        #expect(vazio.secoes.isEmpty && vazio.erro == nil && vazio.formaCanonica != nil)

        for texto in [#"{"bpm": 120}"#, #"{"bpm": 120, "secoes": {}}"#, #"{"bpm": 120, "secoes": null}"#] {
            let documento = DocumentoDoPlano(texto: texto)
            #expect(documento.secoes.isEmpty)
            #expect(documento.erro == "'secoes' precisa ser uma lista.")
        }

        let lista = DocumentoDoPlano(texto: "[]")
        #expect(lista.json == .lista([]) && lista.formaCanonica == "[]")
        #expect(lista.secoes.isEmpty && lista.erro == "O plano precisa ser um objeto JSON.")
    }
}
