import Foundation

public extension MixPlan {
    /// A análise de uma faixa do plano: pelo id ou pelo arquivo da faixa, e senão pelo caminho resolvido contra `baseDir` (o planejador grava
    /// o arquivo relativo à pasta do set) ou pelo nome do arquivo.
    static func analise(de faixa: TrackEntry, em analises: [String: AutoMixTrackAnalysis], baseDir: URL?) -> AutoMixTrackAnalysis? {
        if let a = analises[faixa.id] ?? analises[faixa.file] { return a }
        let absoluto = faixa.file.hasPrefix("/") || baseDir == nil
            ? URL(fileURLWithPath: faixa.file).standardizedFileURL.path
            : baseDir!.appending(path: faixa.file).standardizedFileURL.path
        if let a = analises.values.first(where: { URL(fileURLWithPath: $0.file).standardizedFileURL.path == absoluto }) { return a }
        let nome = URL(fileURLWithPath: faixa.file).lastPathComponent
        return analises.values.first { URL(fileURLWithPath: $0.file).lastPathComponent == nome }
    }

    /// As análises com o id e o arquivo de cada faixa do plano como chaves a mais, para o auditor e o editor (que procuram por eles) acharem
    /// a análise mesmo quando o dicionário vem com outras chaves (o id da biblioteca, por exemplo).
    func analisesPorFaixa(_ analises: [String: AutoMixTrackAnalysis], baseDir: URL?) -> [String: AutoMixTrackAnalysis] {
        var indice = analises
        for faixa in tracks {
            guard let a = Self.analise(de: faixa, em: analises, baseDir: baseDir) else { continue }
            indice[faixa.id] = a
            indice[faixa.file] = a
        }
        return indice
    }
}
