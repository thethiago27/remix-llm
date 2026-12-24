import Foundation

// As faixas de um set (AutoMix) passam pelas mesmas peças de um job de remix: os stems do cache ou do separador escolhido em Ajustes, a análise
// do motor com o `CacheDeAnalise` e a grade neural do Beat This! com o `CacheDaGradeNeural`. Os caches são os mesmos, então uma música que já
// virou remix chega ao set sem separar nem analisar de novo.

/// O que o remix-llm já sabe de uma faixa do set.
public struct InsumosDaFaixa: Sendable {
    public let analise: Analise
    /// A grade do Beat This! (inícios de compasso), quando o modelo está instalado e a grade saiu.
    public let grade: GradeNeural?
    /// Os stems da faixa, quando há no cache ou quando a separação foi pedida.
    public let stems: StemsEncontrados?

    public init(analise: Analise, grade: GradeNeural?, stems: StemsEncontrados?) {
        self.analise = analise
        self.grade = grade
        self.stems = stems
    }
}

extension Pipeline {
    /// Os insumos de uma faixa do set. Sem `separar`, os stems só vêm do cache; com ele, o separador escolhido roda (a pasta de stems prontos
    /// não existe num set, então vira a separação nativa), e os pesos do htdemucs só são baixados com `permitirDownloadDosPesos`. Uma falha
    /// nos stems ou na grade não impede a análise: a faixa segue sem eles, com o motivo em `aoInformar`.
    public func insumosDaFaixaDoSet(_ musica: URL, pastaDoSet: URL, separador: TipoDeSeparador, separar: Bool,
                                    permitirDownloadDosPesos: Bool = false,
                                    aoInformar: @escaping @Sendable (String) -> Void = { _ in }) async throws -> InsumosDaFaixa {
        let chave = try chaveDaMusica(musica)
        let (eventos, continuacao) = AsyncStream.makeStream(of: EventoDoJob.self, bufferingPolicy: .unbounded)
        let leitor = Task {
            for await evento in eventos {
                switch evento {
                case .etapa(let texto, _), .log(let texto): aoInformar(texto)
                case .progresso: break
                }
            }
        }
        defer {
            continuacao.finish()
            leitor.cancel()
        }

        var opcoes = OpcoesDoJob()
        opcoes.separador = separador == .stemsProntos ? .demucsNativo : separador
        opcoes.permitirDownloadDosPesos = permitirDownloadDosPesos
        var stems: StemsEncontrados?
        if separar {
            do {
                stems = try await obterStems(musica, chave: chave, pastaDoProjeto: pastaDoSet, opcoes: opcoes, continuacao)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                aoInformar("Stems indisponíveis (\(Self.descrever(error))); a faixa segue sem eles.")
            }
        } else {
            stems = caches.buscarStemsDeQualquerSeparador(chave: chave, pastaDoProjeto: pastaDoSet, preferido: opcoes.separador)
            if let achados = stems, !(await stemsIntegros(achados)) {
                try Task.checkCancellation()
                aoInformar("Há stems ilegíveis, vazios ou com valores inválidos no cache. A faixa segue sem eles até ser separada de novo.")
                stems = nil
            }
        }

        func caminho(_ nome: String?) -> URL? { nome.flatMap { n in stems.map { $0.pasta.appendingPathComponent("\(n).wav") } } }
        let vocal = stems.flatMap { $0.disponiveis.contains("vocals") ? $0.vocal : nil }
        let base = caminho(stems.flatMap { Self.baseDaAnalise($0.disponiveis) })
        let harmonia = caminho(stems.flatMap { Self.harmoniaDaAnalise($0.disponiveis) })
        let (analise, _) = try await cacheDeAnalise.analisarComCache(motor: motor, mix: musica, vocal: vocal, base: base, harmonia: harmonia)

        var grade: GradeNeural?
        do {
            if let modelo = try await modeloDeGrade() {
                grade = try await CacheDaGradeNeural(caches: caches).gradeComCache(motor: motor, mix: musica, vocal: vocal, base: base,
                                                                                    harmonia: harmonia, analise: analise, modelo: modelo).grade
            }
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            aoInformar("Grade neural indisponível (\(Self.descrever(error))); a faixa usa a grade da análise.")
        }
        return InsumosDaFaixa(analise: analise, grade: grade, stems: stems)
    }
}
