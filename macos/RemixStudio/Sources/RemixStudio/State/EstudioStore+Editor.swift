import Foundation
import RemixCore

/// Por que o editor não fez o que foi pedido, com a frase para a barra de status.
enum ErroDoEditor: Error, LocalizedError {
    case semProjeto
    case semAnalise
    case reprovado([String])
    case flags(String)
    case gravacao(String)

    var errorDescription: String? {
        switch self {
        case .semProjeto: "Abra um projeto."
        case .semAnalise: "Analise a música (Só analisar) antes de salvar a versão."
        case .reprovado(let erros):
            erros.count == 1 ? "Salvar versão: o plano não passou na validação: \(erros[0])"
                : "Salvar versão: o plano não passou na validação (\(erros.count) erros): \(erros.first ?? "")"
        case .flags(let mensagem): "Salvar versão: \(mensagem)"
        case .gravacao(let mensagem): "Salvar versão: \(mensagem)"
        }
    }
}

/// A ponte do editor de remix (design, "A ponte EstudioStore+Editor.swift"): uma extensão num arquivo novo, que só usa o que o
/// `EstudioStore` não esconde (F21), então o `EstudioStore.swift` não muda. O preview chega na task 6.
extension EstudioStore {
    /// A pasta de um render do projeto aberto, pelo `resolverCaminho` do repositório; `nil` sem projeto ou com um caminho que sai da pasta
    /// do projeto.
    func pasta(doRender render: RenderDoProjeto) -> URL? {
        guard let id = projeto?.id else { return nil }
        return try? repositorio.resolverCaminho(render.pasta, campo: "renders.pasta", em: id)
    }

    /// "Salvar versão" (R1-B1, Requisito 17.2): valida o texto e grava uma versão `.edicao`, que vira a atual, pela chamada longa de
    /// `salvarVersaoDoPlano`, com as flags efetivas das opções do projeto, como o pipeline (`Pipeline.swift:127, 208-211`, R2-M4). `reparos` fica
    /// vazio: só o laço do verificador cria reparos. Uma flag fora do catálogo do motor recusa com a mensagem dele e não grava nada (R4-M2).
    func salvarVersaoDoEditor() async -> Result<Int, ErroDoEditor> {
        guard let id = projeto?.id else { return .failure(.semProjeto) }
        guard let analise else { return .failure(.semAnalise) }
        let plano: JSONValor
        switch EditorDoPlano.verificar(textoDoPlano, analise: analise, stems: stemsDisponiveis, flags: opcoes.flags, sons: contextoDosSons) {
        case .jsonInvalido(let mensagem, _, _): return .failure(.reprovado([mensagem]))
        case .reprovado(let erros): return .failure(.reprovado(erros))
        case .aprovado(let aprovado, _): plano = aprovado
        }
        let flags: [String]
        do { flags = try FlagDoMotor.efetivas(opcoes.flags, catalogo: MotorNativo.catalogoDeFlags()) } catch {
            return .failure(.flags((error as? ErroDoMotor)?.mensagem ?? error.localizedDescription))
        }
        do {
            let versao = try await repositorio.salvarVersaoDoPlano(plano, origem: .edicao, planejador: "edicao", transporte: nil, modelo: nil,
                                                                   skills: [], flagsEfetivas: flags, em: id)
            await recarregar()
            return .success(versao.numero)
        } catch {
            return .failure(.gravacao(error.localizedDescription))
        }
    }

    /// A versão atual lida do disco, e não do `projeto` em memória, que pode estar atrás de um "Usar esta" ou do fim de um job: o número e a
    /// Forma Canônica do plano dela, para "edições não salvas". `nil` sem projeto ou sem versão.
    func versaoAtualDoDisco() async -> (numero: Int, forma: String)? {
        guard let id = projeto?.id, let atual = try? await repositorio.carregar(id), let numero = atual.versaoAtual,
              let plano = try? await repositorio.carregarPlano(versao: numero, em: id) else { return nil }
        return (numero, EscritorJSON.escrever(plano, indentacao: 2))
    }

    /// O rascunho `editor/rascunho.json` do projeto aberto (R2-I4).
    func rascunhoDoProjeto() -> RascunhoDoEditor? {
        pastaDoProjeto.flatMap { RascunhoDoEditor.ler(pastaDoProjeto: $0) }
    }

    func gravarRascunho(_ rascunho: RascunhoDoEditor) throws {
        guard let pasta = pastaDoProjeto else { throw ErroDoEditor.semProjeto }
        try rascunho.gravar(pastaDoProjeto: pasta)
    }

    func apagarRascunho() {
        if let pasta = pastaDoProjeto { RascunhoDoEditor.apagar(pastaDoProjeto: pasta) }
    }
}
