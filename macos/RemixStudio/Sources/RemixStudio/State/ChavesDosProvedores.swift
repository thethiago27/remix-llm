import Foundation
import Observation
import RemixCore

/// Ajustes ▸ Gemini, Ajustes ▸ Meta e a exclusão das interações em Ajustes ▸ Qualidade: a chave de cada provedor no Keychain e o que se faz
/// com ela fora de um job. O valor da chave nunca volta para a interface, só as mensagens.
@Observable
final class ChavesDosProvedores {
    let gemini: ChaveDoProvedor<ProvedorGemini>
    let meta: ChaveDoProvedor<ProvedorMeta>
    /// As interações guardadas no servidor do Gemini com o store, apagadas com a chave do Gemini.
    let interacoesGuardadas: ExclusaoDasInteracoes

    init(gemini: ChaveDoProvedor<ProvedorGemini>, meta: ChaveDoProvedor<ProvedorMeta>, interacoesGuardadas: ExclusaoDasInteracoes) {
        self.gemini = gemini
        self.meta = meta
        self.interacoesGuardadas = interacoesGuardadas
    }

    /// Com os transportes de verdade: a Interactions API testa a chave do Gemini e apaga as interações, a Responses API testa a da Meta.
    convenience init(cofre: any CofreDeChaves, cofreMeta: any CofreDeChavesMeta) {
        let gemini = TransporteInteractions()
        self.init(gemini: ChaveDoProvedor(cofre: cofre, verificador: gemini),
                  meta: ChaveDoProvedor(cofre: cofreMeta, verificador: TransporteMetaResponses()),
                  interacoesGuardadas: ExclusaoDasInteracoes(cofre: cofre, apagador: gemini))
    }
}

/// A chave de um provedor na tela: guardar, remover, importar de um `.env` e testar. Cada ação devolve a mensagem para a tela.
final class ChaveDoProvedor<Provedor: ProvedorDeLLM> {
    private let cofre: any CofreDeChave<Provedor>
    /// O transporte de Ajustes, um só para todas as ações ("Testar").
    private let verificador: any VerificadorDeChave

    init(cofre: any CofreDeChave<Provedor>, verificador: any VerificadorDeChave) {
        self.cofre = cofre
        self.verificador = verificador
    }

    func temChave() -> Bool { cofre.temChave() }

    func salvar(_ chave: String) -> String {
        do {
            try cofre.salvar(chave)
            return "Chave \(Provedor.nome(.de)) guardada no Keychain."
        } catch { return Pipeline.descrever(error) }
    }

    func remover() -> String {
        do {
            try cofre.remover()
            return "Chave \(Provedor.nome(.de)) removida do Keychain."
        } catch { return Pipeline.descrever(error) }
    }

    func importarDoEnv(_ url: URL) -> String {
        do {
            return try cofre.importarDeArquivoEnv(url)
                ? "Chave \(Provedor.nome(.de)) importada para o Keychain. O app não precisa mais do .env: você pode apagá-lo."
                : "O arquivo não tem \(Provedor.chave.variaveis.joined(separator: " nem "))."
        } catch { return Pipeline.descrever(error) }
    }

    func testar() async -> String {
        do {
            try await verificador.testarChave(try cofre.chave())
            return "Chave válida: \(verificador.rotaDoTesteDaChave) respondeu."
        } catch { return Pipeline.descrever(error) }
    }
}

/// Ajustes ▸ Qualidade: apaga no servidor as interações guardadas com o store (`DELETE /v1beta/interactions/{id}`), com a chave do Gemini.
struct ExclusaoDasInteracoes {
    let cofre: any CofreDeChaves
    let apagador: any ApagadorDeInteracoes

    /// Apaga cada id e chama `aoSair` para os que saem da lista (apagados, ou que o servidor já não tem). Devolve as mensagens para a tela.
    func apagar(_ ids: [String], aoSair: (String) -> Void) async -> String {
        let chave: String
        do { chave = try cofre.chave() } catch { return Pipeline.descrever(error) }
        var mensagens: [String] = []
        for id in ids {
            var erro: (any Error)?
            do { try await apagador.apagarInteracao(id: id, chave: chave) } catch { erro = error }
            let resultado = AjustesDaQualidade.resultadoDaExclusao(id, erro: erro)
            if resultado.sai { aoSair(id) }
            mensagens.append(resultado.mensagem)
        }
        return mensagens.joined(separator: "\n")
    }
}
