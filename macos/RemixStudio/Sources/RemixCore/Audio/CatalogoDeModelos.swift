import Foundation

/// Um dos modelos de `ModelosOpcionais` como aparece em Ajustes ▸ Modelos: o nome, quem o usa (um separador da Fonte ou uma flag do motor)
/// e o descritor conferido pelo `GerenciadorDePesos`. A pergunta do download é a de cada modelo: a do htdemucs fala do Hugging Face e dos
/// 84 MB, e estes vêm do GitHub Releases.
public struct ModeloOpcional: Sendable, Identifiable, Equatable {
    /// O identificador do modelo (`ModelosOpcionais.identificadorDa…`).
    public let id: String
    public let nome: String
    /// O que o modelo liga: "Separação ▸ …" ou o ID da flag do motor.
    public let usadoPor: String
    /// A flag do motor que fica de fora sem o modelo, quando é uma flag que o usa.
    public let flag: FlagDoMotor.ID?
    /// Nulo enquanto o modelo não está publicado.
    public let descritor: PesoDoModelo?
    /// O modelo anterior, que o app ainda usa enquanto este não está instalado.
    public let reserva: PesoDoModelo?

    public init(id: String, nome: String, usadoPor: String, flag: FlagDoMotor.ID? = nil, descritor: PesoDoModelo?, reserva: PesoDoModelo? = nil) {
        self.id = id
        self.nome = nome
        self.usadoPor = usadoPor
        self.flag = flag
        self.descritor = descritor
        self.reserva = reserva
    }

    /// "Baixar o <nome>, <tamanho>, do GitHub Releases?"; sem descritor publicado, nula.
    public var perguntaDoDownload: String? {
        descritor.map { "Baixar o \(nome), \(ByteCountFormatter.string(fromByteCount: $0.tamanho, countStyle: .file)), do GitHub Releases?" }
    }

    /// O gerenciador deste modelo na pasta dos pesos do estúdio; nulo sem descritor publicado.
    public func pesos(pasta: URL = GerenciadorDePesos.pastaPadrao) -> GerenciadorDePesos? {
        descritor.map { GerenciadorDePesos(peso: $0, pasta: pasta) }
    }

    /// Se há o que usar na pasta: este modelo ou o de reserva, conferido.
    public func pronto(pasta: URL = GerenciadorDePesos.pastaPadrao) async -> Bool {
        for peso in [descritor, reserva].compactMap({ $0 }) where await GerenciadorDePesos(peso: peso, pasta: pasta).situacao() == .verificado {
            return true
        }
        return false
    }
}

extension ModelosOpcionais {
    public static let separacao = ModeloOpcional(
        id: identificadorDaSeparacao, nome: "HTDemucs 4 stems (CoreML FP16)",
        usadoPor: "Separação ▸ HTDemucs em CoreML e HTDemucs + Mel-Band RoFormer", descritor: separacaoCoreML)
    public static let refino = ModeloOpcional(
        id: identificadorDoRefinoVocal, nome: "Mel-Band RoFormer Vocals v2 (CoreML, GPU)",
        usadoPor: "Separação ▸ HTDemucs + Mel-Band RoFormer (2 estágios)", descritor: refinoVocal, reserva: refinoVocalV1)
    public static let bateria = ModeloOpcional(
        id: identificadorDoDrumSplitter, nome: "DrumSep 4 peças (CoreML)",
        usadoPor: "F-BATERIA-PECAS (kick, snare, toms e cymbals)", flag: "F-BATERIA-PECAS", descritor: drumSplitter)
    public static let grade = ModeloOpcional(
        id: identificadorDaGrade, nome: "Beat This! final (CoreML FP32)",
        usadoPor: "F-GRADE-NEURAL (beats e downbeats)", flag: "F-GRADE-NEURAL", descritor: gradeNeural, reserva: gradeNeuralSmall)
    public static let pitch = ModeloOpcional(
        id: identificadorDoPitchVocal, nome: "SwiftF0 (CoreML FP32)",
        usadoPor: "F-CHOPS-PITCH-NEURAL (pitch da voz)", flag: "F-CHOPS-PITCH-NEURAL", descritor: pitchVocal)
    public static let saturacao = ModeloOpcional(
        id: identificadorDaSaturacao, nome: "Saturação neural v2 (WaveNet BNNS: calor, fita e clube)",
        usadoPor: "F-SAT-NEURAL", flag: "F-SAT-NEURAL", descritor: saturacaoNeural, reserva: saturacaoNeuralV1)
    public static let espacial = ModeloOpcional(
        id: identificadorDoDiretorEspacial, nome: "Diretor espacial Atmos (CoreML)",
        usadoPor: "Saída ▸ Exportar Dolby Atmos (ADM BWF)", descritor: diretorEspacial)

    /// A lista de Ajustes ▸ Modelos: primeiro os da separação, depois os das flags, e por fim o do master Atmos.
    public static let catalogo: [ModeloOpcional] = [separacao, refino, bateria, grade, pitch, saturacao, espacial]

    /// Os modelos sem os quais o separador recusa o job (`separacaoCoreMLIndisponivel` e `refinoVocalCoreMLIndisponivel`).
    public static func necessarios(para separador: TipoDeSeparador) -> [ModeloOpcional] {
        switch separador {
        case .demucsNativo, .stemsProntos: []
        case .demucsCoreML: [separacao]
        case .demucsCoreMLPro: [separacao, refino]
        }
    }
}

extension TipoDeSeparador {
    /// Como o separador aparece no seletor da Fonte.
    public var rotulo: String {
        switch self {
        case .demucsNativo: "HTDemucs (nativo, demucs.cpp)"
        case .demucsCoreML: "HTDemucs em CoreML"
        case .demucsCoreMLPro: "HTDemucs + Mel-Band RoFormer (CoreML, 2 estágios)"
        case .stemsProntos: "Stems prontos"
        }
    }

    /// A ordem do seletor da Fonte: as separações, depois os stems prontos.
    public static let ordemNaTela: [TipoDeSeparador] = [.demucsNativo, .demucsCoreML, .demucsCoreMLPro, .stemsProntos]
}
