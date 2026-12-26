import Foundation
import Observation
import RemixCore

/// Ajustes ▸ Separação e Ajustes ▸ Modelos: os pesos do htdemucs, os modelos opcionais (CoreML) e os idiomas de fala do transcritor. As ações
/// devolvem a mensagem de erro para a tela, ou `nil`.
@Observable
final class ControladorDeModelos {
    /// Os pesos do htdemucs (Ajustes ▸ Separação e a separação nativa); a pasta deles guarda também os modelos opcionais.
    let pesos: GerenciadorDePesos
    private let pastaDoWhisper: URL
    /// Muda a cada download, arquivo local ou remoção de um modelo, para a Fonte reler o que falta ao separador escolhido.
    private(set) var versao = 0

    init(pesos: GerenciadorDePesos, pastaDoWhisper: URL) {
        self.pesos = pesos
        self.pastaDoWhisper = pastaDoWhisper
    }

    // MARK: Pesos do htdemucs

    func situacaoDosPesos() async -> SituacaoDoPeso { await pesos.situacao() }

    /// Baixa e confere os pesos; devolve a mensagem de erro do Error Scenario 4, ou nil.
    func baixarPesos(progresso: @escaping @Sendable (Double) -> Void) async -> String? {
        do { _ = try await pesos.baixar(progresso: progresso); return nil } catch { return Pipeline.descrever(error) }
    }

    func usarPesosLocais(_ url: URL) async -> String? {
        do { _ = try await pesos.usarArquivoLocal(url); return nil } catch { return Pipeline.descrever(error) }
    }

    func apagarPesos() async -> String? {
        do { try await pesos.apagar(); return nil } catch { return Pipeline.descrever(error) }
    }

    // MARK: Modelos opcionais

    /// A situação do modelo na pasta dos pesos do estúdio, a mesma em que o `Pipeline` o procura; nula sem descritor publicado.
    func situacao(de modelo: ModeloOpcional) async -> SituacaoDoPeso? {
        guard let gerenciador = modelo.pesos(pasta: pesos.pasta) else { return nil }
        return await gerenciador.situacao()
    }

    /// Os modelos que o separador exige e que não estão verificados (ausentes, corrompidos ou não publicados), nem têm a reserva instalada.
    func faltando(para separador: TipoDeSeparador) async -> [ModeloOpcional] {
        var faltando: [ModeloOpcional] = []
        for modelo in ModelosOpcionais.necessarios(para: separador) {
            if await !modelo.pronto(pasta: pesos.pasta) { faltando.append(modelo) }
        }
        return faltando
    }

    /// Baixa do GitHub Releases, confere (tamanho e SHA-256) e extrai o `.mlmodelc`; devolve a mensagem de erro, ou nil.
    func baixar(_ modelo: ModeloOpcional, progresso: @escaping @Sendable (Double) -> Void) async -> String? {
        await alterar(modelo) { _ = try await $0.baixar(progresso: progresso) }
    }

    /// Um `.mlmodelc.zip` já baixado ou convertido (`tools/conversao-coreml/saida`): só com o tamanho e o SHA-256 do descritor.
    func usarArquivoLocal(_ url: URL, para modelo: ModeloOpcional) async -> String? {
        await alterar(modelo) { _ = try await $0.usarArquivoLocal(url) }
    }

    func apagar(_ modelo: ModeloOpcional) async -> String? {
        guard modelo.pesos(pasta: pesos.pasta) != nil else { return nil }
        return await alterar(modelo) { try await $0.apagar() }
    }

    /// Aplica a ação ao gerenciador do modelo e muda a `versao`, deu certo ou não.
    private func alterar(_ modelo: ModeloOpcional, _ acao: (GerenciadorDePesos) async throws -> Void) async -> String? {
        guard let gerenciador = modelo.pesos(pasta: pesos.pasta) else { return "O \(modelo.nome) ainda não foi publicado." }
        let erro: String?
        do { try await acao(gerenciador); erro = nil } catch { erro = Pipeline.descrever(error) }
        versao += 1
        return erro
    }

    // MARK: Idiomas de fala (feature da Letra)

    /// O transcritor de voz da UI do modelo; barato de criar, o modelo pesado fica em cache no Pool.
    private var transcritorDeFala: any TranscritorDeVoz { TranscritorWhisper(pastaBase: pastaDoWhisper) }

    /// Se o transcritor de voz funciona neste Mac.
    func transcritorDeFalaDisponivel() async -> Bool { await transcritorDeFala.disponivel() }
    /// Os idiomas de fala aceitos e os já instalados (BCP-47).
    func idiomasDeFala() async -> IdiomasDeFala { await transcritorDeFala.idiomas() }
    /// Baixa e instala o Modelo de Fala do idioma; o chamador confirma antes. Propaga o erro para a UI manter a situação.
    func instalarIdiomaDeFala(_ idioma: String, progresso: @escaping @Sendable (Double) -> Void) async throws {
        try await transcritorDeFala.instalarIdioma(idioma, progresso: progresso)
    }
}
