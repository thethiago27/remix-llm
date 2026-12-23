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
        let pesos = raiz.map { GerenciadorDePesos(pasta: $0.appendingPathComponent("Modelos", isDirectory: true)) } ?? GerenciadorDePesos()
        self.pesos = pesos
        // o Whisper fica com os modelos (item 2.4 do mapeamento de 22/12); o que já estava nos caches muda de pasta uma vez, sem baixar de novo
        caches = GerenciadorDeCaches(raiz: raiz.map { $0.appendingPathComponent("Caches", isDirectory: true) } ?? GerenciadorDeCaches.raizPadrao,
                                     pastaDosModelos: pesos.pasta)
        caches.migrarWhisperParaOsModelos()
        cofre = CofreDeChavesKeychain()
        cofreMeta = CofreDeChavesMetaKeychain()
        raizDosSets = raiz.map { $0.appendingPathComponent("Sets", isDirectory: true) } ?? RepositorioDeSetsEmDisco.raizPadrao
    }
}
