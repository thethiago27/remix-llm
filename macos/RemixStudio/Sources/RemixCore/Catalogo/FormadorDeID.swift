import CryptoKit
import Foundation

/// Formador puro e determinístico de IDs estáveis do Catálogo de Sons (`<tipo>:<fonte>/<caminho>`).
/// Cumpre os Requisitos 1.2, 1.3, 1.5 e 1.6 (teto de 96 caracteres, ASCII `[a-z0-9:/-]`, sem `--` nem `/` final).
public enum FormadorDeID {
    public static let comprimentoMaximo = 96

    /// Normaliza um componente de fonte do usuário no formato `usuario-<slug>-<4 hex>`.
    public static func fonteIDUsuario(pasta: URL) -> String {
        let slugBruto = normalizarSegmento(pasta.lastPathComponent)
        let slugLimitado = String((slugBruto.isEmpty ? "pasta" : slugBruto).prefix(24))
            .trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        let slug = slugLimitado.isEmpty ? "pasta" : slugLimitado
        let hex4 = sha256Hex(pasta.standardizedFileURL.path, digitos: 4)
        return "usuario-\(slug)-\(hex4)"
    }

    /// Normaliza o texto de uma extensão (sem ponto), devolvendo só `[a-z0-9]`.
    public static func normalizarExtensao(_ caminhoRelativo: String) -> String {
        guard let barraOuInicio = caminhoRelativo.lastIndex(of: "/").map({ caminhoRelativo.index(after: $0) }) ?? Optional(caminhoRelativo.startIndex) else {
            return ""
        }
        let nome = String(caminhoRelativo[barraOuInicio...])
        guard let ponto = nome.lastIndex(of: "."), ponto > nome.startIndex, nome.index(after: ponto) < nome.endIndex else {
            return ""
        }
        let ext = String(nome[nome.index(after: ponto)...])
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .lowercased()
        let filtrada = ext.unicodeScalars.filter { ("a"..."z").contains($0) || ("0"..."9").contains($0) }
        return String(String.UnicodeScalarView(filtrada))
    }

    /// Caminho relativo normalizado sem extensão (usado para detectar colisões por extensão na mesma pasta).
    public static func caminhoBaseNormalizado(_ caminhoRelativo: String) -> String {
        let semExt = removerExtensao(caminhoRelativo)
        let normalizado = normalizarCaminho(semExt)
        return normalizado.isEmpty ? "som" : normalizado
    }

    /// Forma o ID completo `<tipo>:<fonte>/<caminho>`.
    /// - Parameter colisoes: conjunto de caminhos base normalizados que colidem com outro arquivo da mesma pasta;
    ///   quando presente (1.5), acrescenta `-<ext>` ao final antes de aplicar o teto de 96 caracteres.
    public static func id(
        tipo: TipoDeRecurso,
        fonte: String,
        caminhoRelativo: String,
        colisoes: Set<String> = []
    ) -> String {
        let fonteSegura = normalizarSegmento(fonte)
        let fonteFinal = fonteSegura.isEmpty ? "fonte" : fonteSegura
        let prefixo = "\(tipo.rawValue):\(fonteFinal)/"

        let base = caminhoBaseNormalizado(caminhoRelativo)
        var corpo = base
        if colisoes.contains(base) {
            let ext = normalizarExtensao(caminhoRelativo)
            if !ext.isEmpty {
                corpo = "\(base)-\(ext)"
            }
        }
        corpo = limparPontas(colapsarHifensEBarras(corpo))
        if corpo.isEmpty { corpo = "som" }

        let completo = prefixo + corpo
        guard completo.count > comprimentoMaximo else { return completo }

        // Requisito 1.6: corta o caminho e acrescenta -<6 hex do SHA-256 do caminho relativo completo>.
        let hex6 = sha256Hex(caminhoRelativo, digitos: 6)
        let sufixo = "-\(hex6)"
        let disponivel = comprimentoMaximo - prefixo.count - sufixo.count
        if disponivel <= 0 {
            return String((prefixo + hex6).prefix(comprimentoMaximo))
        }
        var cortado = String(corpo.prefix(disponivel))
        while cortado.hasSuffix("-") || cortado.hasSuffix("/") {
            cortado.removeLast()
        }
        if cortado.isEmpty {
            return prefixo + hex6
        }
        return prefixo + cortado + sufixo
    }

    /// Atalho que recebe `FonteDeSons` diretamente e usa o identificador padrão (`apple`, `logic`, `livre`, `usuario`).
    public static func id(
        tipo: TipoDeRecurso,
        fonte: FonteDeSons,
        caminhoRelativo: String,
        colisoes: Set<String> = []
    ) -> String {
        id(tipo: tipo, fonte: RecursoDeSom.fonteIDPadrao(para: fonte), caminhoRelativo: caminhoRelativo, colisoes: colisoes)
    }

    /// Calcula os caminhos base que aparecem mais de uma vez (colisão por extensão ou normalização).
    public static func detectarColisoes(em caminhosRelativos: [String]) -> Set<String> {
        var contagem: [String: Int] = [:]
        for caminho in caminhosRelativos {
            contagem[caminhoBaseNormalizado(caminho), default: 0] += 1
        }
        return Set(contagem.compactMap { $0.value > 1 ? $0.key : nil })
    }

    /// Hexadecimal minúsculo do SHA-256 de uma string UTF-8.
    public static func sha256Hex(_ texto: String, digitos: Int = 64) -> String {
        let hash = SHA256.hash(data: Data(texto.utf8))
        let hex = hash.map { String(format: "%02x", $0) }.joined()
        return digitos >= 64 ? hex : String(hex.prefix(digitos))
    }

    // MARK: Auxiliares

    static func normalizarSegmento(_ texto: String) -> String {
        let dobrado = texto
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .lowercased()
        var out = String.UnicodeScalarView()
        var anteriorHifen = false
        for s in dobrado.unicodeScalars {
            if ("a"..."z").contains(s) || ("0"..."9").contains(s) {
                out.append(s)
                anteriorHifen = false
            } else if !anteriorHifen {
                out.append("-")
                anteriorHifen = true
            }
        }
        return limparPontas(String(out))
    }

    static func normalizarCaminho(_ texto: String) -> String {
        let dobrado = texto
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .lowercased()
        var out = String.UnicodeScalarView()
        for s in dobrado.unicodeScalars {
            if ("a"..."z").contains(s) || ("0"..."9").contains(s) || s == "/" || s == "-" {
                out.append(s)
            } else {
                out.append("-")
            }
        }
        return limparPontas(colapsarHifensEBarras(String(out)))
    }

    private static func colapsarHifensEBarras(_ texto: String) -> String {
        var segmentos: [String] = []
        for parte in texto.split(separator: "/", omittingEmptySubsequences: true) {
            var seg = ""
            var anteriorHifen = false
            for c in parte {
                if c == "-" {
                    if !anteriorHifen {
                        seg.append("-")
                        anteriorHifen = true
                    }
                } else {
                    seg.append(c)
                    anteriorHifen = false
                }
            }
            let limpo = seg.trimmingCharacters(in: CharacterSet(charactersIn: "-"))
            if !limpo.isEmpty {
                segmentos.append(limpo)
            }
        }
        return segmentos.joined(separator: "/")
    }

    private static func limparPontas(_ texto: String) -> String {
        texto.trimmingCharacters(in: CharacterSet(charactersIn: "-/"))
    }

    private static func removerExtensao(_ caminhoRelativo: String) -> String {
        let partes = caminhoRelativo.replacingOccurrences(of: "\\", with: "/").split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        guard var ultimo = partes.last else { return "" }
        if let ponto = ultimo.lastIndex(of: "."), ponto > ultimo.startIndex, ultimo.index(after: ponto) < ultimo.endIndex {
            ultimo = String(ultimo[..<ponto])
        }
        if partes.count == 1 { return ultimo }
        return (partes.dropLast() + [ultimo]).joined(separator: "/")
    }
}
