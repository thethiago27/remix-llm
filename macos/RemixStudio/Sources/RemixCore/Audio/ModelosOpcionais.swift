import Foundation

// Tarefas 47.8 e 47.9 (design de 09/12/2026, Fases 4 e 5): os modelos opcionais em CoreML e BNNS Graph, cada um num `.mlmodelc.zip`
// conferido pelo `GerenciadorDePesos` (tamanho e SHA-256 obrigatórios) e baixado só com a confirmação do usuário. Os três artefatos
// ficam publicados no GitHub Releases do repositório (`modelos-v1`); sem o arquivo baixado localmente, a flag correspondente fica de
// fora com o aviso do motor.

public enum ModelosOpcionais {
    /// Base dos `.mlmodelc.zip` publicados na release `modelos-v1` do repositório.
    public static let baseDoGitHubReleases = URL(string: "https://github.com/thethiago27/remix-llm/releases/download/modelos-v1/")!
    /// Base dos `.mlmodelc.zip` publicados na release `modelos-v2` do repositório.
    public static let baseDoGitHubReleasesV2 = URL(string: "https://github.com/thethiago27/remix-llm/releases/download/modelos-v2/")!
    /// Base dos `.mlmodelc.zip` publicados na release `modelos-v3` do repositório.
    public static let baseDoGitHubReleasesV3 = URL(string: "https://github.com/thethiago27/remix-llm/releases/download/modelos-v3/")!
    /// Base dos `.mlmodelc.zip` publicados na release `modelos-v4` do repositório.
    public static let baseDoGitHubReleasesV4 = URL(string: "https://github.com/thethiago27/remix-llm/releases/download/modelos-v4/")!

    /// Base dos `.mlmodelc.zip` publicados na release `modelos-v5` do repositório (o Beat This! final e o RoFormer v2).
    public static let baseDoGitHubReleasesV5 = URL(string: "https://github.com/thethiago27/remix-llm/releases/download/modelos-v5/")!

    /// O nome do Beat This! convertido nos detalhes (`grade_neural.modelo`) e na chave do cache da grade neural.
    public static let identificadorDaGrade = "beat-this-final-fp32-v1"
    /// O Beat This! final0 em CoreML FP32 (`F-GRADE-NEURAL`), com 20,3 milhões de parâmetros contra 2,1 milhões do small0.
    public static let gradeNeural: PesoDoModelo? = PesoDoModelo(
        arquivo: "beat-this-final-fp32-v1.mlmodelc.zip",
        tamanho: 75_403_806,
        sha256: "6b5740d5b25a5c17be809cbf19bea78490637f409189f77af423f4cfb5919c0b",
        base: baseDoGitHubReleasesV5,
        pastaDoModelo: "beat-this-final-fp32-v1.mlmodelc"
    )
    public static let identificadorDaGradeSmall = "beat-this-small-fp32-v1"
    /// O Beat This! small0, publicado em `modelos-v1`: a reserva de quem ainda não tem o final.
    public static let gradeNeuralSmall = PesoDoModelo(
        arquivo: "beat-this-small-fp32-v1.mlmodelc.zip",
        tamanho: 8_033_993,
        sha256: "c46179323b161ed275ee0a65c67fe3ff366923e85cf6bb95882d02b940342cca",
        base: baseDoGitHubReleases,
        pastaDoModelo: "beat-this-small-fp32-v1.mlmodelc"
    )

    /// O modelo de grade instalado e conferido, pronto para rodar. Com o descritor padrão (o final) ausente, vale o small de reserva. Nulo sem
    /// nenhum dos dois ou com o arquivo corrompido: nunca baixa (o download só sai dos Ajustes, com a confirmação do usuário).
    public static func gradeInstalada(descritor: PesoDoModelo? = ModelosOpcionais.gradeNeural,
                                      reserva: PesoDoModelo? = ModelosOpcionais.gradeNeuralSmall,
                                      pasta: URL = GerenciadorDePesos.pastaPadrao) async throws -> (any ModeloDeGrade)? {
        let candidatos = [(descritor, identificadorDaGrade), (descritor == gradeNeural ? reserva : nil, identificadorDaGradeSmall)]
        for case let (peso?, identificador) in candidatos {
            let pesos = GerenciadorDePesos(peso: peso, pasta: pasta)
            guard await pesos.situacao() == .verificado else { continue }
            return try ModeloDeGradeCoreML(compilado: try await pesos.garantir(), identificador: identificador + "-" + peso.sha256.prefix(12))
        }
        return nil
    }

    /// Os três modelos da F-SAT-NEURAL v2 (calor, fita e clube, WaveNetStateful de tools/treino-bnns) num `.mlmodelc.zip` só.
    public static let identificadorDaSaturacao = "sat-bnns-v2"
    /// Os três perfis WaveNetStateful v2 de saturação (`F-SAT-NEURAL`, RF = 13.873 amostras / 314,6 ms), publicados em `modelos-v4`.
    public static let saturacaoNeural: PesoDoModelo? = PesoDoModelo(
        arquivo: "sat-bnns-v2.mlmodelc.zip",
        tamanho: 711_207,
        sha256: "4dda124f14c36ad08fa0701f85e23ffda247cd35767100783baa364c5a35aba7",
        base: baseDoGitHubReleasesV4,
        pastaDoModelo: "sat-bnns-v2"
    )
    /// Descritor legado v1 (`modelos-v1`, TCN overlap-save) aceito em fallback local enquanto o usuário ainda não baixou `sat-bnns-v2`.
    public static let saturacaoNeuralV1: PesoDoModelo = PesoDoModelo(
        arquivo: "sat-bnns-v1.mlmodelc.zip",
        tamanho: 425_741,
        sha256: "c0ac3ca4008ebb2c9a47729b00921273070dfcffdaf19391ab22a6eaf359003d",
        base: baseDoGitHubReleases,
        pastaDoModelo: "sat-bnns-v1"
    )

    /// A pasta com calor.mlmodelc, fita.mlmodelc e clube.mlmodelc, instalada e conferida, que vai ao motor em `pesos_saturacao`. Nula sem o
    /// descritor publicado, sem o arquivo ou com ele corrompido; nunca baixa. Com o descritor padrão (v2), aceita `sat-bnns-v1` já verificado
    /// localmente como fallback automático (o motor autodetecta v1 vs v2 no `SaturacaoBNNS::abrir`).
    public static func saturacaoInstalada(descritor: PesoDoModelo? = ModelosOpcionais.saturacaoNeural,
                                          fallback: PesoDoModelo? = ModelosOpcionais.saturacaoNeuralV1,
                                          pasta: URL = GerenciadorDePesos.pastaPadrao) async throws -> URL? {
        guard let descritor else { return nil }
        let pesos = GerenciadorDePesos(peso: descritor, pasta: pasta)
        if await pesos.situacao() == .verificado { return try await pesos.garantir() }
        if descritor == ModelosOpcionais.saturacaoNeural, let fallback {
            let legado = GerenciadorDePesos(peso: fallback, pasta: pasta)
            if await legado.situacao() == .verificado { return try await legado.garantir() }
        }
        return nil
    }

    /// Os três perfis da F-SAT-NEURAL-V3 (experimental): a interface com estado da v2 com outros pesos, num pacote de
    /// tools/treino-bnns/exportar.py --v3.
    public static let identificadorDaSaturacaoV3 = "sat-bnns-v3"
    /// Nulo até um pacote passar nos pares reservados e na escuta e ser publicado: sem ele, a F-SAT-NEURAL-V3 fica de fora, com o aviso.
    public static let saturacaoNeuralV3: PesoDoModelo? = nil

    /// A pasta da v3 instalada, com os três perfis conferidos. Nula sem o descritor publicado ou sem o arquivo; um pacote adulterado, incompleto
    /// ou com modelos de versões ou variantes misturadas é `ErroDaSaturacaoV3`. Nunca baixa.
    public static func saturacaoV3Instalada(descritor: PesoDoModelo? = ModelosOpcionais.saturacaoNeuralV3,
                                            pasta: URL = GerenciadorDePesos.pastaPadrao) async throws -> URL? {
        guard let descritor else { return nil }
        let pesos = GerenciadorDePesos(peso: descritor, pasta: pasta)
        switch await pesos.situacao() {
        case .ausente: return nil
        case .corrompido: throw ErroDaSaturacaoV3.adulterado(arquivo: descritor.arquivo)
        case .verificado: break
        }
        let instalada = try await pesos.garantir()
        try conferirSaturacaoV3(instalada)
        return instalada
    }

    /// Os três perfis da mesma versão e variante, pelos metadados que o exportador grava em cada modelo: a interface da v3 é a da v2, e só eles
    /// dizem quais pesos são.
    static func conferirSaturacaoV3(_ pasta: URL) throws {
        struct Descricao: Decodable { let userDefinedMetadata: [String: String]? }
        var variantes: Set<String> = []
        for perfil in ["calor", "fita", "clube"] {
            let modelo = pasta.appendingPathComponent("\(perfil).mlmodelc", isDirectory: true)
            guard FileManager.default.fileExists(atPath: modelo.path) else { throw ErroDaSaturacaoV3.semPerfil(perfil) }
            let descricao = try? JSONDecoder().decode([Descricao].self, from: Data(contentsOf: modelo.appendingPathComponent("metadata.json")))
            guard let metadados = descricao?.first?.userDefinedMetadata, metadados["pesos"] == identificadorDaSaturacaoV3, metadados["perfil"] == perfil,
                  let variante = metadados["variante"] else { throw ErroDaSaturacaoV3.pesosTrocados(perfil: perfil) }
            variantes.insert(variante)
        }
        guard variantes.count == 1 else { throw ErroDaSaturacaoV3.variantesMisturadas(variantes.sorted()) }
    }

    /// O HTDemucs de 4 stems convertido para CoreML FP16 (Frente E1), num `.mlmodelc.zip`.
    public static let identificadorDaSeparacao = "htdemucs-4s-fp16-v1"
    /// O HTDemucs 4-stems em CoreML FP16 (`SeparadorCoreML`), publicado em `modelos-v1`.
    public static let separacaoCoreML: PesoDoModelo? = PesoDoModelo(
        arquivo: "htdemucs-4s-fp16-v1.mlmodelc.zip",
        tamanho: 110_324_027,
        sha256: "e3c7ec1319dc9ff68f57cb96b0ade96cbc83673d85b8478dddc27737d53e06a2",
        base: baseDoGitHubReleases,
        pastaDoModelo: "htdemucs-4s-fp16-v1.mlmodelc"
    )

    /// O `.mlmodelc` do separador, instalado e conferido. O `SeparadorCoreML` só o abre depois de conferir a memória. Nulo sem o descritor
    /// publicado, sem o arquivo ou com ele corrompido; nunca baixa.
    public static func separacaoInstalada(descritor: PesoDoModelo? = ModelosOpcionais.separacaoCoreML,
                                          pasta: URL = GerenciadorDePesos.pastaPadrao) async throws -> URL? {
        guard let descritor else { return nil }
        let pesos = GerenciadorDePesos(peso: descritor, pasta: pasta)
        guard await pesos.situacao() == .verificado else { return nil }
        return try await pesos.garantir()
    }

    /// O nome do SwiftF0 convertido nos detalhes (`f0_vocal.modelo`) e na chave do cache do pitch vocal.
    public static let identificadorDoPitchVocal = "swift-f0-fp32-v1"
    /// O SwiftF0 (MIT) em CoreML FP32 (`F-CHOPS-PITCH-NEURAL`), publicado em `modelos-v2`.
    public static let pitchVocal: PesoDoModelo? = PesoDoModelo(
        arquivo: "swift-f0-fp32-v1.mlmodelc.zip",
        tamanho: 120_708,
        sha256: "b57b0e4f3166146417d866bd54d1acf7d80ccac67b5be978831c1b97fcf6023e",
        base: baseDoGitHubReleasesV2,
        pastaDoModelo: "swift-f0-fp32-v1.mlmodelc"
    )

    /// O modelo de pitch vocal instalado e conferido, pronto para rodar. Nulo sem o descritor publicado, sem o arquivo ou corrompido; nunca baixa.
    public static func pitchVocalInstalado(descritor: PesoDoModelo? = ModelosOpcionais.pitchVocal,
                                            pasta: URL = GerenciadorDePesos.pastaPadrao) async throws -> (any ModeloDePitchVocal)? {
        guard let descritor else { return nil }
        let pesos = GerenciadorDePesos(peso: descritor, pasta: pasta)
        guard await pesos.situacao() == .verificado else { return nil }
        let modelo = try await pesos.garantir()
        return try ModeloDePitchVocalCoreML(compilado: modelo, identificador: identificadorDoPitchVocal + "-" + descritor.sha256.prefix(12))
    }

    /// O Mel-Band RoFormer Vocals (MIT) com o grafo reescrito para a GPU (`tools/conversao-coreml/converter_roformer_v2.py`): 0,24 s por bloco
    /// num M4 contra 0,90 s do v1 na CPU.
    public static let identificadorDoRefinoVocal = "melband-roformer-vocals-gpu-v2"
    /// O RoFormer v2 do `SeparadorCoreMLPro`.
    public static let refinoVocal: PesoDoModelo? = PesoDoModelo(
        arquivo: "melband-roformer-vocals-gpu-v2.mlmodelc.zip",
        tamanho: 71_561_505,
        sha256: "7c46fcf7068e5b2933dfa6ff75cdf271f6983f3ce09d8b5dc6fd297f73708250",
        base: baseDoGitHubReleasesV5,
        pastaDoModelo: "melband-roformer-vocals-gpu-v2.mlmodelc"
    )
    public static let identificadorDoRefinoVocalV1 = "melband-roformer-vocals-fp16-v1"
    /// A mesma rede na primeira conversão (pesos lineares FP16, STFT e cálculo FP32), só para a CPU, publicada em `modelos-v2`: a reserva de quem
    /// ainda não tem o v2.
    public static let refinoVocalV1 = PesoDoModelo(
        arquivo: "melband-roformer-vocals-fp16-v1.mlmodelc.zip",
        tamanho: 65_308_243,
        sha256: "b8a67d35a512910e0c72290becc901b52f254e06b6e8ecde22b12a1321061015",
        base: baseDoGitHubReleasesV2,
        pastaDoModelo: "melband-roformer-vocals-fp16-v1.mlmodelc"
    )

    /// O `.mlmodelc` do Mel-Band RoFormer instalado e conferido: o do `descritor`, ou o v1 de reserva quando o padrão (o v2) não está na pasta. O
    /// `SeparadorCoreMLPro` só o abre depois de conferir a memória. Nulo sem nenhum dos dois ou com o arquivo corrompido; nunca baixa.
    public static func refinoVocalInstalado(descritor: PesoDoModelo? = ModelosOpcionais.refinoVocal,
                                            reserva: PesoDoModelo? = ModelosOpcionais.refinoVocalV1,
                                            pasta: URL = GerenciadorDePesos.pastaPadrao) async throws -> URL? {
        for peso in [descritor, descritor == refinoVocal ? reserva : nil].compactMap({ $0 }) {
            let pesos = GerenciadorDePesos(peso: peso, pasta: pasta)
            if await pesos.situacao() == .verificado { return try await pesos.garantir() }
        }
        return nil
    }

    /// Onde abrir o refino vocal: o v2 na GPU; o v1 na CPU, porque na GPU ele fica sem memória.
    public static func refinoVocalNaGPU(_ compilado: URL) -> Bool { compilado.lastPathComponent == refinoVocal?.pastaDoModelo }

    /// O DrumSep Hybrid-Demucs (`inagoy/drumsep`, MIT) de 4 peças (`kick`, `snare`, `toms`, `cymbals`) em CoreML (Frente 3B).
    public static let identificadorDoDrumSplitter = "drumsep-4s-fp16-v1"
    /// O DrumSep 4-peças em CoreML (`DivisorDeBateriaCoreML` / `F-BATERIA-PECAS`), publicado em `modelos-v2`.
    public static let drumSplitter: PesoDoModelo? = PesoDoModelo(
        arquivo: "drumsep-4s-fp16-v1.mlmodelc.zip",
        tamanho: 185_298_344,
        sha256: "efc4fdeb06e629044f95c013b4cbfcfa08a3bc3f1c20ac0527d7b5878fd107a1",
        base: baseDoGitHubReleasesV2,
        pastaDoModelo: "drumsep-4s-fp16-v1.mlmodelc"
    )

    /// O `.mlmodelc` do Drum Splitter instalado e conferido. O `DivisorDeBateriaCoreML` só o abre depois de conferir a memória. Nulo sem o
    /// descritor publicado, sem o arquivo ou corrompido; nunca baixa.
    public static func drumSplitterInstalado(descritor: PesoDoModelo? = ModelosOpcionais.drumSplitter,
                                             pasta: URL = GerenciadorDePesos.pastaPadrao) async throws -> URL? {
        guard let descritor else { return nil }
        let pesos = GerenciadorDePesos(peso: descritor, pasta: pasta)
        guard await pesos.situacao() == .verificado else { return nil }
        return try await pesos.garantir()
    }

    /// O diretor espacial do master Dolby Atmos (tarefa 48), treinado em tools/treino-espacial.
    public static let identificadorDoDiretorEspacial = "espacial-atmos-v1"
    /// O `espacial-atmos-v1` em CoreML (`DiretorEspacialCoreML`), publicado em `modelos-v3` em 10/12/2026 (2.048 músicas sintéticas, 60 min;
    /// em 128 de validação, desmascaramento vocal 0,9776 contra 0,9649 do palco determinístico e desequilíbrio L/R 0,0054 contra 0,0123).
    /// Sem ele instalado, o master Atmos usa o palco determinístico, com o aviso.
    public static let diretorEspacial: PesoDoModelo? = PesoDoModelo(
        arquivo: "espacial-atmos-v1.mlmodelc.zip",
        tamanho: 319_811,
        sha256: "25ef3ca72d5011c3885d24bf0376612c12c6c3692dd2c9cf8a907aa0e2e3d2fc",
        base: baseDoGitHubReleasesV3,
        pastaDoModelo: "espacial-atmos-v1.mlmodelc"
    )

    /// O diretor espacial instalado e conferido, pronto para rodar. Nulo sem o descritor publicado, sem o arquivo ou com ele corrompido:
    /// nunca baixa (o download só sai dos Ajustes, com a confirmação do usuário).
    public static func diretorEspacialInstalado(descritor: PesoDoModelo? = ModelosOpcionais.diretorEspacial,
                                                pasta: URL = GerenciadorDePesos.pastaPadrao) async throws -> (any DiretorEspacial)? {
        guard let descritor else { return nil }
        let pesos = GerenciadorDePesos(peso: descritor, pasta: pasta)
        guard await pesos.situacao() == .verificado else { return nil }
        let modelo = try await pesos.garantir()
        return try DiretorEspacialCoreML(compilado: modelo, identificador: identificadorDoDiretorEspacial + "-" + descritor.sha256.prefix(12))
    }
}

/// Por que um pacote `sat-bnns-v3` instalado não serve. As mensagens entram no meio de um aviso, sem ponto final.
public enum ErroDaSaturacaoV3: Error, Equatable, Sendable, LocalizedError {
    case adulterado(arquivo: String)
    case semPerfil(String)
    case pesosTrocados(perfil: String)
    case variantesMisturadas([String])

    public var errorDescription: String? {
        switch self {
        case .adulterado(let arquivo): "o \(arquivo) instalado não confere (SHA-256)"
        case .semPerfil(let perfil): "o pacote sat-bnns-v3 não tem o perfil \(perfil)"
        case .pesosTrocados(let perfil): "o modelo \(perfil) não é da sat-bnns-v3"
        case .variantesMisturadas(let variantes): "o pacote sat-bnns-v3 mistura as variantes \(variantes.joined(separator: " e "))"
        }
    }
}
