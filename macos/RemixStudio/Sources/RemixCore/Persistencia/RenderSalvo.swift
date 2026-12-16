import Foundation

/// O que um render guardado no projeto tem além do áudio, lido dos arquivos da pasta dele: a crítica (`relatorio.json`), os marcos e o
/// master de estúdio (`render.json`), o diagnóstico (`metricas-v2.json`), a verificação (`verificador.json`), o lint (`lint.json`) e as
/// sessões do planejador v2 (`sessao-llm.jsonl`). O que falta ou não abre fica `nil` ou vazio.
public struct RenderSalvo: Sendable {
    /// `nil` quando `relatorio.json` falta ou não abre: quem mostra mantém a crítica que tinha.
    public let relatorio: RelatorioCritica?
    /// `nil` quando `render.json` falta ou não abre: quem mostra mantém os marcos que tinha.
    public let marcos: [MarcoDoRemix]?
    public let diagnostico: DiagnosticoDoRender?
    public let relatorioDoVerificador: RelatorioDoVerificador?
    public let lint: [AchadoDoLint]
    public let sessoesV2: [ResumoDaSessaoV2]

    /// Lê os arquivos da pasta do render. São vários, e o jsonl de uma sessão longa passa de megabytes: quem chama da tela roda fora da
    /// thread principal.
    public static func ler(pasta: URL) -> RenderSalvo {
        func texto(_ nome: String) -> String? { try? String(contentsOf: pasta.appendingPathComponent(nome), encoding: .utf8) }
        let relatorio = texto("relatorio.json").flatMap { try? LeitorJSON.ler($0) }.flatMap { try? RelatorioCritica(json: $0) }
        let render = texto("render.json").flatMap { try? LeitorJSON.ler($0) }
        let masterEstudio = render.flatMap { RelatorioMasterEstudio(renderJSON: $0) }
        return RenderSalvo(
            relatorio: relatorio,
            marcos: render.map { MarcoDoRemix.lista(renderJSON: $0) },
            diagnostico: texto("metricas-v2.json").flatMap { try? MetricasV2(texto: $0) }.map { DiagnosticoDoRender(metricas: $0, masterEstudio: masterEstudio) },
            relatorioDoVerificador: texto("verificador.json").flatMap { try? LeitorJSON.ler($0) }.flatMap { try? RelatorioDoVerificador(json: $0) },
            lint: texto("lint.json").flatMap { try? LeitorJSON.ler($0) }.map(lerLint) ?? [],
            sessoesV2: texto("sessao-llm.jsonl").map { ResumoDaSessaoV2.ler(jsonl: $0) } ?? [])
    }
}
