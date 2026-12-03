import Foundation
import Testing
@testable import RemixCore

// Tarefa 4.5 do editor de remix (Requisitos 17.1, 17.6, 17.7, 17.8, 17.11 e 17.12; R1-B1 e R2-I4): nenhuma edição some sem aviso. A
// `GuardaDasEdicoes` diz, para cada evento, se o editor grava, apaga ou oferece o rascunho; o `RascunhoDoEditor` lê e grava o
// `editor/rascunho.json` do projeto.

private let versao = "{\n  \"bpm\": 120,\n  \"secoes\": []\n}"
private let editado = "{\n  \"bpm\": 124,\n  \"secoes\": []\n}"
private let doJob = "{\n  \"bpm\": 118,\n  \"secoes\": []\n}"

private func forma(_ texto: String) -> String? { DocumentoDoPlano(texto: texto).formaCanonica }

@Suite("GuardaDasEdicoes e RascunhoDoEditor (tarefa 4.5 do editor)")
struct EditorGuardaTests {
    @Test("edições não salvas pela Forma Canônica: reformatar não conta, um texto que não abre conta, e o projeto sem plano não conta")
    func naoSalvas() {
        func naoSalvas(_ texto: String, versao: String?) -> Bool {
            GuardaDasEdicoes.temEdicoesNaoSalvas(texto: texto, formaDoTexto: forma(texto), formaDaVersaoAtual: versao.flatMap(forma))
        }
        #expect(!naoSalvas(versao, versao: versao))
        #expect(!naoSalvas("{\"bpm\": 120, \"secoes\": []}", versao: versao), "só reformatado")
        #expect(naoSalvas(editado, versao: versao))
        #expect(naoSalvas("{\"bpm\": 120, \"secoes\": [", versao: versao), "o texto que não abre conta como não salvo")
        #expect(!naoSalvas("", versao: nil), "projeto sem plano e texto vazio")
        #expect(!naoSalvas("  \n", versao: nil))
        #expect(naoSalvas("{\"bpm\": 1", versao: nil), "o JSON pela metade num projeto sem versão também conta")
        #expect(naoSalvas(versao, versao: nil), "um plano digitado num projeto sem versão")
        #expect(naoSalvas("", versao: versao), "apagar o texto todo")
    }

    @Test("grava a cada mudança com edições não salvas, do editor ou de fora (a digitação no JSON)")
    func gravar() {
        var guarda = GuardaDasEdicoes(rascunhoNoDisco: nil)
        #expect(guarda.textoMudou(editado, naoSalvas: true, origem: .editor) == [.gravar(editado)])
        #expect(guarda.rascunho == editado)
        let digitado = editado + " "
        #expect(guarda.textoMudou(digitado, naoSalvas: true, origem: .fora) == [.gravar(digitado)])
        #expect(guarda.textoMudou("{\"bpm\": 12", naoSalvas: true, origem: .fora) == [.gravar("{\"bpm\": 12")], "JSON quebrado é guardado cru")
    }

    @Test("apaga quando o editor volta o texto à versão atual, no salvar e no descartar")
    func apagar() {
        var guarda = GuardaDasEdicoes(rascunhoNoDisco: nil)
        _ = guarda.textoMudou(editado, naoSalvas: true, origem: .editor)
        #expect(guarda.textoMudou(versao, naoSalvas: false, origem: .editor) == [.apagar], "desfazer tudo")
        #expect(guarda.rascunho == nil)
        #expect(guarda.textoMudou(versao, naoSalvas: false, origem: .editor) == [], "sem rascunho, nada a apagar")

        _ = guarda.textoMudou(editado, naoSalvas: true, origem: .editor)
        #expect(guarda.salvou() == [.apagar])
        #expect(guarda.rascunho == nil)

        var comOferta = GuardaDasEdicoes(rascunhoNoDisco: editado)
        #expect(comOferta.projetoAbriu(texto: versao) == [.oferecer])
        #expect(comOferta.descartar() == [.apagar])
        #expect(comOferta.rascunho == nil && !comOferta.oferecendo)
    }

    @Test("oferece quando uma mudança de fora deixa o texto sem edições não salvas e diferente do rascunho")
    func oferecerDepoisDeFora() {
        var guarda = GuardaDasEdicoes(rascunhoNoDisco: nil)
        _ = guarda.textoMudou(editado, naoSalvas: true, origem: .editor)
        // o fim de um job, "Usar esta" ou "Importar": o texto vira a versão atual nova
        #expect(guarda.textoMudou(doJob, naoSalvas: false, origem: .fora) == [.oferecer])
        #expect(guarda.oferecendo)
        #expect(guarda.rascunho == editado)
        // com a oferta aberta, nada muda o rascunho, nem do editor nem de fora
        #expect(guarda.textoMudou(doJob + " ", naoSalvas: true, origem: .fora) == [])
        #expect(guarda.textoMudou(versao, naoSalvas: false, origem: .editor) == [])
        #expect(guarda.rascunho == editado)
    }

    @Test("não oferece sem rascunho, com o rascunho igual ao texto, nem num job que não troca o texto (Só analisar)")
    func naoOferecer() {
        var semRascunho = GuardaDasEdicoes(rascunhoNoDisco: nil)
        #expect(semRascunho.textoMudou(doJob, naoSalvas: false, origem: .fora) == [])

        var igual = GuardaDasEdicoes(rascunhoNoDisco: nil)
        _ = igual.textoMudou(editado, naoSalvas: true, origem: .editor)
        #expect(igual.textoMudou("{\"bpm\": 124, \"secoes\": []}", naoSalvas: false, origem: .fora) == [], "o mesmo plano, só reformatado")

        // Só analisar não troca o texto: a mudança que chega, se chega, é o mesmo texto com as edições
        var soAnalisar = GuardaDasEdicoes(rascunhoNoDisco: nil)
        _ = soAnalisar.textoMudou(editado, naoSalvas: true, origem: .editor)
        #expect(!soAnalisar.textoMudou(editado, naoSalvas: true, origem: .fora).contains(.oferecer))
        #expect(!soAnalisar.oferecendo)
    }

    @Test("ao abrir o projeto: rascunho diferente oferece, igual apaga, sem rascunho nada")
    func abrirOProjeto() {
        var diferente = GuardaDasEdicoes(rascunhoNoDisco: editado)
        #expect(diferente.projetoAbriu(texto: versao) == [.oferecer])
        #expect(diferente.oferecendo)

        var igual = GuardaDasEdicoes(rascunhoNoDisco: versao)
        #expect(igual.projetoAbriu(texto: versao) == [.apagar])
        #expect(igual.rascunho == nil && !igual.oferecendo)

        var reformatado = GuardaDasEdicoes(rascunhoNoDisco: "{\"bpm\": 120, \"secoes\": []}")
        #expect(reformatado.projetoAbriu(texto: versao) == [.apagar], "o mesmo plano, só reformatado")

        var nenhum = GuardaDasEdicoes(rascunhoNoDisco: nil)
        #expect(nenhum.projetoAbriu(texto: versao) == [])
    }

    @Test("restaurar devolve o rascunho para virar o texto e fecha a oferta; sem oferta, não devolve nada")
    func restaurar() {
        var guarda = GuardaDasEdicoes(rascunhoNoDisco: editado)
        #expect(guarda.restaurar() == nil, "sem oferta aberta")
        _ = guarda.projetoAbriu(texto: versao)
        #expect(guarda.restaurar() == editado)
        #expect(!guarda.oferecendo)
        // o texto restaurado volta a ter edições não salvas, e o rascunho já é ele
        #expect(guarda.textoMudou(editado, naoSalvas: true, origem: .editor) == [])
        #expect(guarda.rascunho == editado)
    }

    @Test("RascunhoDoEditor numa pasta de teste: ler, gravar atômico, apagar, JSON quebrado guardado cru, arquivo ilegível dá nil")
    func rascunhoNoDisco() throws {
        let pasta = FileManager.default.temporaryDirectory.appendingPathComponent("rascunho-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: pasta, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: pasta) }
        let arquivo = pasta.appendingPathComponent(RascunhoDoEditor.arquivo)
        #expect(RascunhoDoEditor.arquivo == "editor/rascunho.json")
        #expect(RascunhoDoEditor.ler(pastaDoProjeto: pasta) == nil, "sem arquivo")

        let quando = Date(timeIntervalSince1970: 1_796_241_140)
        let quebrado = RascunhoDoEditor(texto: "{\"bpm\": 12", versaoAtual: 3, gravadoEm: quando)
        try quebrado.gravar(pastaDoProjeto: pasta)
        #expect(FileManager.default.fileExists(atPath: arquivo.path))
        #expect(RascunhoDoEditor.ler(pastaDoProjeto: pasta) == quebrado)

        let outro = RascunhoDoEditor(texto: editado, versaoAtual: nil, gravadoEm: quando.addingTimeInterval(1))
        try outro.gravar(pastaDoProjeto: pasta)
        #expect(RascunhoDoEditor.ler(pastaDoProjeto: pasta) == outro)
        let sobras = try FileManager.default.contentsOfDirectory(atPath: arquivo.deletingLastPathComponent().path)
        #expect(sobras == ["rascunho.json"], "a gravação atômica não deixa temporário")

        try Data("isto não é um rascunho".utf8).write(to: arquivo)
        #expect(RascunhoDoEditor.ler(pastaDoProjeto: pasta) == nil, "arquivo ilegível")

        RascunhoDoEditor.apagar(pastaDoProjeto: pasta)
        #expect(!FileManager.default.fileExists(atPath: arquivo.path))
        RascunhoDoEditor.apagar(pastaDoProjeto: pasta)  // apagar o que não existe não quebra
    }
}
