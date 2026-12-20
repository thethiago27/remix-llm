import Foundation

/// Tipos de Recurso de Som indexados no Catálogo de Sons.
public enum TipoDeRecurso: String, Sendable, Codable, CaseIterable, Equatable, Hashable {
    case loop
    case inst
    case gm
    case kit
}

/// Papel musical de um loop no remix (usado em `secoes[].loops[].papel`, no ranqueador, no lint e no bus do motor).
public enum PapelDoLoop: String, Sendable, Codable, CaseIterable, Equatable, Hashable {
    case percussao
    case bateria
    case baixo
    case harmonico
    case textura

    /// Verdadeiro para papéis melódicos/harmônicos sujeitos a compatibilidade harmônica e transposição.
    public var ehTonal: Bool {
        switch self {
        case .baixo, .harmonico, .textura: true
        case .percussao, .bateria: false
        }
    }
}

/// As quatro Fontes de Sons somente-leitura do Catálogo de Sons.
public enum FonteDeSons: String, Sendable, Codable, CaseIterable, Equatable, Hashable, Identifiable {
    case appleLoops
    case logic
    case bancoLivre
    case pastaDoUsuario

    public var id: String { rawValue }

    public var rotulo: String {
        switch self {
        case .appleLoops: "Apple Loops"
        case .logic: "Instrumentos do Logic"
        case .bancoLivre: "Banco Livre"
        case .pastaDoUsuario: "Pastas do Usuário"
        }
    }
}

/// Um item do Catálogo de Sons: loop de áudio, instrumento `.exs`, programa SoundBank/GM ou kit de bateria.
/// `raiz` nunca é enviada ao LLM (Requisito 19.1).
public struct RecursoDeSom: Sendable, Equatable, Codable, Identifiable {
    public let id: String                  // <tipo>:<fonte>/<caminho>
    public let tipo: TipoDeRecurso
    public let fonte: FonteDeSons
    public let fonteID: String             // "apple", "logic", "livre", "gm-macos", "usuario-<slug>-<4hex>"
    public let raiz: URL                   // raiz da fonte (não vai ao LLM)
    public let caminhoRelativo: String
    public let nome: String
    public let pacote: String              // pasta imediata ("Cory Wong", "GM macOS")
    public let categoria: String
    public let subcategoria: String
    public let genero: String
    public let descritores: [String]
    public let beatCount: Int
    public let compassos: Int              // 1, 2, 4, 8 (0 para inst/gm/kit)
    public let bpmOriginal: Double?
    public let tonica: Int?                // 0..11
    public let modo: Modo?
    public let timeSignature: String       // "4/4" para loops compatíveis; "" para inst/gm/kit
    public let papelPadrao: PapelDoLoop?   // nil para inst/gm/kit
    public let papeisPermitidos: [PapelDoLoop]
    // Sampler (inst/gm) e kit
    public let program: Int?
    public let bankMSB: Int?
    public let bankLSB: Int?
    public let slotsDeBateria: [String: String]?  // "kick": "caminho.wav" ou "gm:<program>:<nota>" (kit)
    public let ganhoCalibracaoDB: Float
    // Metadados de arquivo (usados na assinatura do Retrato, no cache de Perfil Harmônico e na Trava)
    public let tamanhoArquivo: Int64
    public let mtimeArquivo: Double
    /// Menor valor = maior prioridade na deduplicação de Apple Loops (0 = custom, 1 = Logic bundle, 2 = /Library).
    public let prioridadeRaiz: Int

    public init(
        id: String,
        tipo: TipoDeRecurso,
        fonte: FonteDeSons,
        fonteID: String? = nil,
        raiz: URL,
        caminhoRelativo: String,
        nome: String,
        pacote: String = "",
        categoria: String = "",
        subcategoria: String = "",
        genero: String = "",
        descritores: [String] = [],
        beatCount: Int = 0,
        compassos: Int = 0,
        bpmOriginal: Double? = nil,
        tonica: Int? = nil,
        modo: Modo? = nil,
        timeSignature: String = "",
        papelPadrao: PapelDoLoop? = nil,
        papeisPermitidos: [PapelDoLoop] = [],
        program: Int? = nil,
        bankMSB: Int? = nil,
        bankLSB: Int? = nil,
        slotsDeBateria: [String: String]? = nil,
        ganhoCalibracaoDB: Float = 0,
        tamanhoArquivo: Int64 = 0,
        mtimeArquivo: Double = 0,
        prioridadeRaiz: Int = 0
    ) {
        self.id = id
        self.tipo = tipo
        self.fonte = fonte
        self.fonteID = fonteID ?? Self.fonteIDPadrao(para: fonte)
        self.raiz = raiz
        self.caminhoRelativo = caminhoRelativo
        self.nome = nome
        self.pacote = pacote
        self.categoria = categoria
        self.subcategoria = subcategoria
        self.genero = genero
        self.descritores = descritores
        self.beatCount = beatCount
        self.compassos = compassos
        self.bpmOriginal = bpmOriginal
        self.tonica = tonica
        self.modo = modo
        self.timeSignature = timeSignature
        self.papelPadrao = papelPadrao
        self.papeisPermitidos = papeisPermitidos
        self.program = program
        self.bankMSB = bankMSB
        self.bankLSB = bankLSB
        self.slotsDeBateria = slotsDeBateria
        self.ganhoCalibracaoDB = ganhoCalibracaoDB
        self.tamanhoArquivo = tamanhoArquivo
        self.mtimeArquivo = mtimeArquivo
        self.prioridadeRaiz = prioridadeRaiz
    }

    /// URL absoluta local do arquivo principal do recurso (nunca exposta ao LLM nem à Trava).
    public var urlCompleta: URL {
        raiz.appendingPathComponent(caminhoRelativo)
    }

    /// Assinatura textual do arquivo usada como chave do cache de Perfil Harmônico.
    public var assinaturaDoArquivo: String {
        "\(id)|\(tamanhoArquivo)|\(Int64((mtimeArquivo * 1000.0).rounded()))"
    }

    /// Prefixo canônico da fonte para `FormadorDeID` quando não é uma pasta do usuário nem o `gs_instruments.dls`.
    public static func fonteIDPadrao(para fonte: FonteDeSons) -> String {
        switch fonte {
        case .appleLoops: "apple"
        case .logic: "logic"
        case .bancoLivre: "livre"
        case .pastaDoUsuario: "usuario"
        }
    }
}

/// Recurso lido por uma Fonte de Sons antes da resolução final de colisões de ID e do cálculo de Perfil Harmônico.
public struct RecursoDeSomBruto: Sendable, Equatable {
    public let tipo: TipoDeRecurso
    public let fonte: FonteDeSons
    public let fonteID: String
    public let raiz: URL
    public let caminhoRelativo: String
    public let nome: String
    public let pacote: String
    public let categoria: String
    public let subcategoria: String
    public let genero: String
    public let descritores: [String]
    public let beatCount: Int
    public let compassos: Int
    public let bpmOriginal: Double?
    public let tonica: Int?
    public let modo: Modo?
    public let timeSignature: String
    public let papelPadrao: PapelDoLoop?
    public let papeisPermitidos: [PapelDoLoop]
    public let program: Int?
    public let bankMSB: Int?
    public let bankLSB: Int?
    public let slotsDeBateria: [String: String]?
    public let ganhoCalibracaoDB: Float
    public let tamanhoArquivo: Int64
    public let mtimeArquivo: Double
    public let prioridadeRaiz: Int

    public init(
        tipo: TipoDeRecurso,
        fonte: FonteDeSons,
        fonteID: String,
        raiz: URL,
        caminhoRelativo: String,
        nome: String,
        pacote: String = "",
        categoria: String = "",
        subcategoria: String = "",
        genero: String = "",
        descritores: [String] = [],
        beatCount: Int = 0,
        compassos: Int = 0,
        bpmOriginal: Double? = nil,
        tonica: Int? = nil,
        modo: Modo? = nil,
        timeSignature: String = "",
        papelPadrao: PapelDoLoop? = nil,
        papeisPermitidos: [PapelDoLoop] = [],
        program: Int? = nil,
        bankMSB: Int? = nil,
        bankLSB: Int? = nil,
        slotsDeBateria: [String: String]? = nil,
        ganhoCalibracaoDB: Float = 0,
        tamanhoArquivo: Int64 = 0,
        mtimeArquivo: Double = 0,
        prioridadeRaiz: Int = 0
    ) {
        self.tipo = tipo
        self.fonte = fonte
        self.fonteID = fonteID
        self.raiz = raiz
        self.caminhoRelativo = caminhoRelativo
        self.nome = nome
        self.pacote = pacote
        self.categoria = categoria
        self.subcategoria = subcategoria
        self.genero = genero
        self.descritores = descritores
        self.beatCount = beatCount
        self.compassos = compassos
        self.bpmOriginal = bpmOriginal
        self.tonica = tonica
        self.modo = modo
        self.timeSignature = timeSignature
        self.papelPadrao = papelPadrao
        self.papeisPermitidos = papeisPermitidos
        self.program = program
        self.bankMSB = bankMSB
        self.bankLSB = bankLSB
        self.slotsDeBateria = slotsDeBateria
        self.ganhoCalibracaoDB = ganhoCalibracaoDB
        self.tamanhoArquivo = tamanhoArquivo
        self.mtimeArquivo = mtimeArquivo
        self.prioridadeRaiz = prioridadeRaiz
    }

    public func comID(_ id: String) -> RecursoDeSom {
        RecursoDeSom(
            id: id,
            tipo: tipo,
            fonte: fonte,
            fonteID: fonteID,
            raiz: raiz,
            caminhoRelativo: caminhoRelativo,
            nome: nome,
            pacote: pacote,
            categoria: categoria,
            subcategoria: subcategoria,
            genero: genero,
            descritores: descritores,
            beatCount: beatCount,
            compassos: compassos,
            bpmOriginal: bpmOriginal,
            tonica: tonica,
            modo: modo,
            timeSignature: timeSignature,
            papelPadrao: papelPadrao,
            papeisPermitidos: papeisPermitidos,
            program: program,
            bankMSB: bankMSB,
            bankLSB: bankLSB,
            slotsDeBateria: slotsDeBateria,
            ganhoCalibracaoDB: ganhoCalibracaoDB,
            tamanhoArquivo: tamanhoArquivo,
            mtimeArquivo: mtimeArquivo,
            prioridadeRaiz: prioridadeRaiz
        )
    }

    /// Chave estável do arquivo no índice SQLite (`<fonteID>::<caminhoRelativo>` ou para Apple Loops `<raiz>::<caminhoRelativo>`).
    public var chaveNoIndice: String {
        "\(raiz.standardizedFileURL.path)/\(caminhoRelativo)"
    }
}
