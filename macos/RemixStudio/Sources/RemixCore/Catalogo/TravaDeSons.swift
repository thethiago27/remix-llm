import CryptoKit
import Foundation

/// Registro imutável de um arquivo de som efetivamente resolvido para um plano ou render.
/// Nunca guarda caminho absoluto nem áudio (Requisitos 13.1 e 19.2, Property 20).
public struct ItemDaTravaDeSons: Sendable, Equatable, Hashable, Codable {
    public let id: String
    public let tipo: TipoDeRecurso
    public let fonte: FonteDeSons
    public let raizID: String
    public let caminhoRelativo: String
    public let tamanho: Int64
    public let sha256: String
    public let bpmOriginal: Double?
    public let esticamento: Double?
    public let transposicao: Int
    public let ganho: Double
    public let papel: PapelDoLoop?
    public let nome: String?

    public init(
        id: String,
        tipo: TipoDeRecurso,
        fonte: FonteDeSons,
        raizID: String,
        caminhoRelativo: String,
        tamanho: Int64,
        sha256: String,
        bpmOriginal: Double? = nil,
        esticamento: Double? = nil,
        transposicao: Int = 0,
        ganho: Double = 1.0,
        papel: PapelDoLoop? = nil,
        nome: String? = nil
    ) {
        self.id = id
        self.tipo = tipo
        self.fonte = fonte
        self.raizID = raizID
        self.caminhoRelativo = caminhoRelativo
        self.tamanho = tamanho
        self.sha256 = sha256
        self.bpmOriginal = bpmOriginal
        self.esticamento = esticamento
        self.transposicao = transposicao
        self.ganho = ganho
        self.papel = papel
        self.nome = nome
    }

    enum CodingKeys: String, CodingKey {
        case id, tipo, fonte
        case raizID = "raiz_id"
        case caminhoRelativo = "caminho_relativo"
        case tamanho, sha256
        case bpmOriginal = "bpm_original"
        case esticamento, transposicao, ganho, papel, nome
    }
}

/// Trava de Sons gravada com a Versão do Plano e com o render (Requisitos 13.1–13.11, 19.2, Property 20).
public struct TravaDeSons: Sendable, Equatable, Hashable, Codable {
    public let assinaturaCatalogo: String
    public let itens: [ItemDaTravaDeSons]
    /// Mapa opcional `nomeDaSecao -> [idDeLoop]` (para o Diagnóstico, Requisito 18.6).
    public let loopsPorSecao: [String: [String]]?
    public init(
        assinaturaCatalogo: String,
        itens: [ItemDaTravaDeSons],
        loopsPorSecao: [String: [String]]? = nil
    ) {
        self.assinaturaCatalogo = assinaturaCatalogo
        self.itens = itens.sorted { ($0.id, $0.papel?.rawValue ?? "") < ($1.id, $1.papel?.rawValue ?? "") }
        self.loopsPorSecao = loopsPorSecao
    }

    public var ids: Set<String> { Set(itens.map(\.id)) }

    public func item(id: String) -> ItemDaTravaDeSons? {
        itens.first { $0.id == id }
    }

    enum CodingKeys: String, CodingKey {
        case assinaturaCatalogo = "assinatura_catalogo"
        case itens
        case loopsPorSecao = "loops_por_secao"
    }

    /// As travas de antes de 24/12/2026 também guardavam instrumentos e kits: esses itens ficam de fora, e os loops são lidos.
    public init(from decoder: Decoder) throws {
        struct Item: Decodable {
            let valor: ItemDaTravaDeSons?
            init(from decoder: Decoder) throws {
                enum Chave: String, CodingKey { case tipo }
                let tipo = try decoder.container(keyedBy: Chave.self).decode(String.self, forKey: .tipo)
                valor = ["inst", "gm", "kit"].contains(tipo) ? nil : try ItemDaTravaDeSons(from: decoder)
            }
        }
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(assinaturaCatalogo: try c.decode(String.self, forKey: .assinaturaCatalogo),
                  itens: try c.decode([Item].self, forKey: .itens).compactMap(\.valor),
                  loopsPorSecao: try c.decodeIfPresent([String: [String]].self, forKey: .loopsPorSecao))
    }

    /// Calcula o SHA-256 hexadecimal completo do conteúdo de um arquivo local (somente leitura).
    public static func sha256DoArquivo(_ url: URL) -> String? {
        // o patch do Logic é uma pasta: o que identifica o som é o arquivo dela
        let arquivo = url.pathExtension.lowercased() == "patch" ? url.appendingPathComponent(LeitorDePatch.nomeDoArquivo) : url
        guard let fh = try? FileHandle(forReadingFrom: arquivo) else { return nil }
        defer { try? fh.close() }
        var hasher = SHA256()
        while true {
            let chunk: Data?
            do {
                chunk = try fh.read(upToCount: 65_536)
            } catch {
                return nil
            }
            guard let chunk, !chunk.isEmpty else { break }
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// Remove qualquer prefixo absoluto acidental mantendo apenas um caminho relativo limpo.
    public static func sanitizarCaminhoRelativo(_ caminho: String) -> String {
        var limpo = caminho.replacingOccurrences(of: "\\", with: "/")
        while limpo.hasPrefix("/") { limpo.removeFirst() }
        let partes = limpo.split(separator: "/").filter { $0 != ".." && $0 != "." && !$0.isEmpty }
        return partes.joined(separator: "/")
    }

    /// Cria um item de trava a partir de um `RecursoDeSom` já resolvido (calculando SHA-256 sob demanda).
    public static func item(
        de recurso: RecursoDeSom,
        bpmPlano: Double?,
        transposicao: Int = 0,
        ganho: Double? = nil,
        papel: PapelDoLoop? = nil,
        sha256: String? = nil
    ) -> ItemDaTravaDeSons {
        let est: Double?
        if let bpmOrig = recurso.bpmOriginal, bpmOrig > 0, let bpmPlano, bpmPlano > 0 {
            est = bpmPlano / bpmOrig
        } else {
            est = nil
        }
        let ganhoLinear = ganho ?? Double(powf(10.0, recurso.ganhoCalibracaoDB / 20.0))
        let hash = sha256 ?? sha256DoArquivo(recurso.urlCompleta) ?? ""
        let caminhoSeguro = sanitizarCaminhoRelativo(recurso.caminhoRelativo)
        return ItemDaTravaDeSons(
            id: recurso.id,
            tipo: recurso.tipo,
            fonte: recurso.fonte,
            raizID: recurso.fonteID,
            caminhoRelativo: caminhoSeguro,
            tamanho: recurso.tamanhoArquivo,
            sha256: hash,
            bpmOriginal: recurso.bpmOriginal,
            esticamento: est,
            transposicao: transposicao,
            ganho: ganhoLinear,
            papel: papel ?? recurso.papelPadrao,
            nome: recurso.nome
        )
    }
}
