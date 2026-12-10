import Foundation

// Tarefas 47.8 e 47.9 (design de 09/12/2026, Fases 4 e 5): os modelos opcionais em CoreML, cada um num `.mlmodelc.zip` conferido pelo
// `GerenciadorDePesos` (tamanho e SHA-256 obrigatórios) e baixado só com a confirmação do usuário. O descritor de cada um nasce quando o
// artefato convertido (tools/conversao-coreml) for publicado, com o endereço, o tamanho e o SHA-256; até lá ele é nulo, e a flag que o usa
// fica de fora com o aviso do motor ("pesos do modelo de grade não instalados").

public enum ModelosOpcionais {
    /// O nome do Beat This! convertido nos detalhes (`grade_neural.modelo`) e na chave do cache da grade neural.
    public static let identificadorDaGrade = "beat-this-small-fp32-v1"
    /// O Beat This! convertido (F-GRADE-NEURAL). Nulo até a publicação: o lugar do arquivo é decisão do usuário.
    public static let gradeNeural: PesoDoModelo? = nil

    /// O modelo de grade instalado e conferido, pronto para rodar. Nulo sem o descritor publicado, sem o arquivo ou com ele corrompido: nunca
    /// baixa (o download só sai dos Ajustes, com a confirmação do usuário).
    public static func gradeInstalada(descritor: PesoDoModelo? = ModelosOpcionais.gradeNeural,
                                      pasta: URL = GerenciadorDePesos.pastaPadrao) async throws -> (any ModeloDeGrade)? {
        guard let descritor else { return nil }
        let pesos = GerenciadorDePesos(peso: descritor, pasta: pasta)
        guard await pesos.situacao() == .verificado else { return nil }
        let modelo = try await pesos.garantir()
        return try ModeloDeGradeCoreML(compilado: modelo, identificador: identificadorDaGrade + "-" + descritor.sha256.prefix(12))
    }

    /// Os três modelos da F-SAT-NEURAL (calor, fita e clube, de tools/treino-bnns) num `.mlmodelc.zip` só, que se abre na pasta deste nome.
    public static let identificadorDaSaturacao = "sat-bnns-v1"
    /// Os modelos de saturação treinados (F-SAT-NEURAL). Nulo até a publicação, como o da grade.
    public static let saturacaoNeural: PesoDoModelo? = nil

    /// A pasta com calor.mlmodelc, fita.mlmodelc e clube.mlmodelc, instalada e conferida, que vai ao motor em `pesos_saturacao`. Nula sem o
    /// descritor publicado, sem o arquivo ou com ele corrompido; nunca baixa. O motor abre o perfil do plano e confere a interface dele.
    public static func saturacaoInstalada(descritor: PesoDoModelo? = ModelosOpcionais.saturacaoNeural,
                                          pasta: URL = GerenciadorDePesos.pastaPadrao) async throws -> URL? {
        guard let descritor else { return nil }
        let pesos = GerenciadorDePesos(peso: descritor, pasta: pasta)
        guard await pesos.situacao() == .verificado else { return nil }
        return try await pesos.garantir()
    }

    /// O HTDemucs de 4 stems convertido para CoreML FP16 (Frente E1), num `.mlmodelc.zip`.
    public static let identificadorDaSeparacao = "htdemucs-4s-fp16-v1"
    /// O separador em CoreML. Nulo até a publicação, como os outros.
    public static let separacaoCoreML: PesoDoModelo? = nil

    /// O `.mlmodelc` do separador, instalado e conferido. O `SeparadorCoreML` só o abre depois de conferir a memória. Nulo sem o descritor
    /// publicado, sem o arquivo ou com ele corrompido; nunca baixa.
    public static func separacaoInstalada(descritor: PesoDoModelo? = ModelosOpcionais.separacaoCoreML,
                                          pasta: URL = GerenciadorDePesos.pastaPadrao) async throws -> URL? {
        guard let descritor else { return nil }
        let pesos = GerenciadorDePesos(peso: descritor, pasta: pasta)
        guard await pesos.situacao() == .verificado else { return nil }
        return try await pesos.garantir()
    }
}
