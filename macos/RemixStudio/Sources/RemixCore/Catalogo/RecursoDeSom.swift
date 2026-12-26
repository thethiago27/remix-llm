import Foundation

/// Tipos de Recurso de Som indexados no Catálogo de Sons: loops e, desde 25/12/2026, batidas avulsas (uma amostra de bateria de um patch do
/// Logic, para impactos, viradas e reforços). O remix não toca instrumentos.
public enum TipoDeRecurso: String, Sendable, Codable, CaseIterable, Equatable, Hashable {
    case loop
    case batida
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

/// As Fontes de Sons somente-leitura do Catálogo de Sons.
public enum FonteDeSons: String, Sendable, Codable, CaseIterable, Equatable, Hashable, Identifiable {
    case appleLoops
    case pastaDoUsuario
    case patchesDoLogic

    public var id: String { rawValue }

    public var rotulo: String {
        switch self {
        case .appleLoops: "Apple Loops"
        case .pastaDoUsuario: "Pastas do Usuário"
        case .patchesDoLogic: "Batidas do Logic"
        }
    }
}

/// Um item do Catálogo de Sons: um loop de áudio ou uma batida avulsa (nela, `caminhoRelativo` é a pasta `.patch`).
/// `raiz` nunca é enviada ao LLM (Requisito 19.1).
public struct RecursoDeSom: Sendable, Equatable, Codable, Identifiable {
    public let id: String                  // <tipo>:<fonte>/<caminho>
    public let tipo: TipoDeRecurso
    public let fonte: FonteDeSons
    public let fonteID: String             // "apple", "usuario-<slug>-<4hex>"
    public let raiz: URL                   // raiz da fonte (não vai ao LLM)
    public let caminhoRelativo: String
    public let nome: String
    public let pacote: String              // pasta imediata ("Cory Wong")
    public let categoria: String
    public let subcategoria: String
    public let genero: String
    public let descritores: [String]
    public let beatCount: Int
    public let compassos: Int              // 1, 2, 4, 8
    public let bpmOriginal: Double?
    public let tonica: Int?                // 0..11
    public let modo: Modo?
    public let timeSignature: String       // "4/4" para loops compatíveis
    public let papelPadrao: PapelDoLoop?
    public let papeisPermitidos: [PapelDoLoop]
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

    /// Prefixo canônico da fonte para `FormadorDeID` quando não é uma pasta do usuário.
    public static func fonteIDPadrao(para fonte: FonteDeSons) -> String {
        switch fonte {
        case .appleLoops: "apple"
        case .pastaDoUsuario: "usuario"
        case .patchesDoLogic: "logic"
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
