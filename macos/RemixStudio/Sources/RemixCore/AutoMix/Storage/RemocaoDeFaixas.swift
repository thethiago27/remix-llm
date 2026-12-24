import Foundation

/// O que saiu de um set ao remover faixas da biblioteca, com o necessário para o Desfazer.
public struct FaixasRemovidas: Sendable {
    public struct Item: Sendable {
        /// A posição na biblioteca antes da remoção.
        public let indice: Int
        public let faixa: AutoMixLibraryItem
        /// Onde o áudio e a análise foram parar no Lixo; `nil` se o arquivo já não existia ou não pôde ser movido.
        public internal(set) var audioNoLixo: URL?
        public internal(set) var analiseNoLixo: URL?
    }

    public internal(set) var itens: [Item]
    /// O plano só muda quando uma das faixas estava nele.
    public let mudouOPlano: Bool
    public let planoAntes: MixPlan?
    public let planoDepois: MixPlan?

    public var ids: Set<String> { Set(itens.map(\.faixa.id)) }

    /// O plano usa alguma destas faixas?
    public func aparecem(em plano: MixPlan) -> Bool {
        let nomes = Set(itens.map(\.faixa.nomeDoAudio))
        return plano.tracks.contains { nomes.contains($0.nomeDoAudio) }
    }
}

private extension AutoMixLibraryItem {
    var nomeDoAudio: String { URL(fileURLWithPath: relativePath).lastPathComponent }
}

private extension TrackEntry {
    var nomeDoAudio: String { URL(fileURLWithPath: file).lastPathComponent }
}

public extension AutoMixSetProject {
    /// Tira as faixas da biblioteca e do plano. As outras faixas do plano ficam como estão; só a emenda entre as novas vizinhas é refeita. Sem
    /// nenhuma faixa restante, o set volta a não ter plano. `analises` usa as chaves de `MixPlan.analisesPorFaixa`.
    mutating func removerFaixas(_ ids: Set<String>, analises: [String: AutoMixTrackAnalysis] = [:]) throws -> FaixasRemovidas {
        let itens = library.enumerated().filter { ids.contains($0.element.id) }.map { FaixasRemovidas.Item(indice: $0.offset, faixa: $0.element) }
        let nomes = Set(itens.map(\.faixa.nomeDoAudio))
        let noPlano = Set((plan?.tracks ?? []).enumerated().filter { nomes.contains($0.element.nomeDoAudio) }.map(\.offset))
        var depois = plan
        if let plan, !noPlano.isEmpty { depois = try MixPlanEditor.removeTracks(plan, at: noPlano, analyses: analises) }
        let removidas = FaixasRemovidas(itens: itens, mudouOPlano: !noPlano.isEmpty, planoAntes: plan, planoDepois: depois)
        aplicar(removidas)
        return removidas
    }

    /// Aplica uma remoção já calculada a outra cópia do set (a do disco ou a da tela).
    mutating func aplicar(_ removidas: FaixasRemovidas) {
        let ids = removidas.ids
        library.removeAll { ids.contains($0.id) }
        if removidas.mudouOPlano { plan = removidas.planoDepois }
    }

    /// O Desfazer de `removerFaixas`: as faixas voltam às posições delas. O plano de antes só volta se ninguém o editou depois da remoção.
    mutating func devolver(_ removidas: FaixasRemovidas) {
        for item in removidas.itens.sorted(by: { $0.indice < $1.indice }) where !library.contains(where: { $0.id == item.faixa.id }) {
            library.insert(item.faixa, at: min(item.indice, library.count))
        }
        if removidas.mudouOPlano, plan.map(AutoMixPlanRevision.hash(of:)) == removidas.planoDepois.map(AutoMixPlanRevision.hash(of:)) {
            plan = removidas.planoAntes
        }
    }
}

public extension RepositorioDeSetsEmDisco {
    /// Grava a remoção no `set.json` e manda o áudio e a análise de cada faixa para o Lixo do Finder.
    func removerFaixas(_ removidas: FaixasRemovidas, em id: UUID) throws -> FaixasRemovidas {
        try removerFaixas(removidas, em: id, mover: Lixo.mover)
    }

    /// O set é gravado primeiro: se o Lixo recusar um arquivo, ele só sobra na pasta, e o set nunca aponta para um áudio que saiu.
    internal func removerFaixas(_ removidas: FaixasRemovidas, em id: UUID, mover: (URL) throws -> URL) throws -> FaixasRemovidas {
        try atualizar(id) { $0.aplicar(removidas) }
        func jogarFora(_ caminho: String) -> URL? {
            let arquivo = pasta(de: id).appending(path: caminho)
            return FileManager.default.fileExists(atPath: arquivo.path) ? try? mover(arquivo) : nil
        }
        var r = removidas
        for i in r.itens.indices {
            r.itens[i].audioNoLixo = jogarFora(r.itens[i].faixa.relativePath)
            r.itens[i].analiseNoLixo = r.itens[i].faixa.analysisRelativePath.flatMap(jogarFora)
        }
        return r
    }

    /// Traz as faixas de volta do Lixo. Se um áudio não voltar, nada muda no set, e os arquivos já trazidos voltam para onde estavam.
    func devolverFaixas(_ removidas: FaixasRemovidas, em id: UUID) throws {
        let base = pasta(de: id)
        var projeto = try carregar(id)
        var trazidos: [(noLixo: URL, destino: URL)] = []
        do {
            for item in removidas.itens {
                if let noLixo = item.audioNoLixo {
                    let destino = base.appending(path: item.faixa.relativePath)
                    try Lixo.restaurar(noLixo, para: destino)
                    trazidos.append((noLixo, destino))
                }
                // sem a análise, a faixa volta do mesmo jeito: basta analisar de novo
                if let noLixo = item.analiseNoLixo, let caminho = item.faixa.analysisRelativePath {
                    let destino = base.appending(path: caminho)
                    if (try? Lixo.restaurar(noLixo, para: destino)) != nil { trazidos.append((noLixo, destino)) }
                }
            }
            projeto.devolver(removidas)
            try salvar(projeto)
        } catch {
            for (noLixo, destino) in trazidos { try? FileManager.default.moveItem(at: destino, to: noLixo) }
            throw error
        }
    }
}
