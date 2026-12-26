import Foundation

/// Preferência global do Catálogo de Sons, guardada dentro de `AjustesDaQualidade` no `UserDefaults`.
public struct PreferenciaDeSons: Codable, Sendable, Equatable {
    /// Caminho opcional escolhido pelo usuário caso a biblioteca do Logic esteja em outro volume.
    public var caminhoLogicCustomizado: String?
    /// Bookmark opcional para o caminho customizado.
    public var bookmarkLogic: Data?
    /// Fontes de Sons habilitadas em Ajustes ▸ Timbres (Requisito 2.5, 18.1).
    public var fontesLigadas: Set<FonteDeSons>
    /// Pastas de loops adicionadas pelo usuário (Requisito 2.4, 18.2).
    public var pastasDoUsuario: [String]


    public static let padrao = PreferenciaDeSons()

    public init(caminhoLogicCustomizado: String? = nil,
                bookmarkLogic: Data? = nil,
                fontesLigadas: Set<FonteDeSons> = Set(FonteDeSons.allCases),
                pastasDoUsuario: [String] = []) {
        self.caminhoLogicCustomizado = caminhoLogicCustomizado
        self.bookmarkLogic = bookmarkLogic
        self.fontesLigadas = fontesLigadas
        self.pastasDoUsuario = pastasDoUsuario
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        caminhoLogicCustomizado = try c.decodeIfPresent(String.self, forKey: .caminhoLogicCustomizado)
        bookmarkLogic = try c.decodeIfPresent(Data.self, forKey: .bookmarkLogic)
        // as fontes de instrumentos ("logic" e "bancoLivre") saíram em 24/12/2026, e um ajuste salvo ainda pode citá-las
        let salvas = try c.decodeIfPresent([String].self, forKey: .fontesLigadas)
        var ligadas = salvas.map { Set($0.compactMap(FonteDeSons.init(rawValue:))) } ?? Set(FonteDeSons.allCases)
        // uma fonte que o ajuste salvo ainda não conhecia nasce ligada, como numa instalação nova
        let conhecidas = try c.decodeIfPresent([String].self, forKey: .fontesConhecidas) ?? [FonteDeSons.appleLoops.rawValue, FonteDeSons.pastaDoUsuario.rawValue]
        ligadas.formUnion(FonteDeSons.allCases.filter { !conhecidas.contains($0.rawValue) })
        fontesLigadas = ligadas
        pastasDoUsuario = try c.decodeIfPresent([String].self, forKey: .pastasDoUsuario) ?? []
        // Requisito 16.3: as chaves antigas `modo`, `usar_apple_loops_ritmicos` e `usar_apple_loops_melodicos` são ignoradas silenciosamente.
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encodeIfPresent(caminhoLogicCustomizado, forKey: .caminhoLogicCustomizado)
        try c.encodeIfPresent(bookmarkLogic, forKey: .bookmarkLogic)
        try c.encode(fontesLigadas, forKey: .fontesLigadas)
        try c.encode(FonteDeSons.allCases, forKey: .fontesConhecidas)
        try c.encode(pastasDoUsuario, forKey: .pastasDoUsuario)
    }

    /// Resolve a URL da biblioteca customizada (via bookmark se disponível, senão pelo caminho salvo).
    public func resolverPastaLogicCustomizada() -> URL? {
        if let bookmark = bookmarkLogic {
            var stale = false
            if let url = try? URL(resolvingBookmarkData: bookmark, options: [], relativeTo: nil, bookmarkDataIsStale: &stale) {
                return url
            }
        }
        guard let caminho = caminhoLogicCustomizado?.trimmingCharacters(in: .whitespacesAndNewlines), !caminho.isEmpty else {
            return nil
        }
        return URL(fileURLWithPath: caminho, isDirectory: true)
    }

    /// Constrói a configuração de varredura das fontes a partir desta preferência.
    public func configuracaoDeFontes() -> FontesDeSons.ConfiguracaoDeFontes {
        FontesDeSons.ConfiguracaoDeFontes(
            logicCustomizado: resolverPastaLogicCustomizada(),
            pastasDoUsuario: pastasDoUsuario.map { URL(fileURLWithPath: $0, isDirectory: true) },
            fontesLigadas: fontesLigadas
        )
    }

    enum CodingKeys: String, CodingKey {
        case caminhoLogicCustomizado = "caminho_logic_customizado"
        case bookmarkLogic = "bookmark_logic"
        case fontesLigadas = "fontes_ligadas"
        case fontesConhecidas = "fontes_conhecidas"
        case pastasDoUsuario = "pastas_do_usuario"
    }
}
