import Foundation
import RemixCore

/// A raiz de composição do estúdio: as pastas, os cofres e os pesos que o `EstudioStore`, o `Pipeline` e os controladores de Ajustes
/// dividem, montados uma vez quando o app abre.
struct AmbienteDoEstudio {
    let repositorio: RepositorioDeProjetosEmDisco
    let caches: GerenciadorDeCaches
    let cofre: any CofreDeChaves
    let cofreMeta: any CofreDeChavesMeta
    /// Os pesos do htdemucs; a pasta deles guarda também os modelos opcionais.
    let pesos: GerenciadorDePesos
    /// A pasta dos sets do AutoMix (com `REMIX_ESTUDIO_RAIZ`, uma subpasta dela, como os projetos).
    let raizDosSets: URL
    /// Que remix veio de que faixa de que set (o "Remixar faixa" e o "Devolver ao set").
    var arquivoDosVinculos: URL { raizDosSets.deletingLastPathComponent().appendingPathComponent("vinculos-remix-set.json") }

    /// `REMIX_ESTUDIO_RAIZ` aponta projetos, sets, caches e modelos para outra pasta (testes manuais), sem tocar nos dados de verdade.
    init(variaveis: [String: String] = ProcessInfo.processInfo.environment) {
        let raiz = variaveis["REMIX_ESTUDIO_RAIZ"].map { URL(fileURLWithPath: $0, isDirectory: true) }
        repositorio = raiz.map { RepositorioDeProjetosEmDisco(raiz: $0.appendingPathComponent("Projetos", isDirectory: true)) }
            ?? RepositorioDeProjetosEmDisco()
        caches = raiz.map { GerenciadorDeCaches(raiz: $0.appendingPathComponent("Caches", isDirectory: true)) } ?? GerenciadorDeCaches()
        cofre = CofreDeChavesKeychain()
        cofreMeta = CofreDeChavesMetaKeychain()
        pesos = raiz.map { GerenciadorDePesos(pasta: $0.appendingPathComponent("Modelos", isDirectory: true)) } ?? GerenciadorDePesos()
        raizDosSets = raiz.map { $0.appendingPathComponent("Sets", isDirectory: true) } ?? RepositorioDeSetsEmDisco.raizPadrao
    }
}
