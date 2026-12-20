import Foundation

/// Modo de resolução do Banco de Timbres Híbrido.
public enum ModoDeTimbres: String, Codable, Sendable, CaseIterable, Equatable, Identifiable {
    case automatico
    case bancoLivre
    case sintese

    public var id: String { rawValue }

    public var rotulo: String {
        switch self {
        case .automatico: "Automático (Logic → Livre → Síntese)"
        case .bancoLivre: "Somente Banco Livre"
        case .sintese: "Síntese Clássica"
        }
    }

    public var descricao: String {
        switch self {
        case .automatico:
            "Aproveita localmente a biblioteca do Logic Pro instalada no Mac (sem copiar nada), usa o Banco Livre nos timbres ausentes e cai para a síntese clássica quando necessário."
        case .bancoLivre:
            "Ignora a biblioteca do Logic Pro e usa apenas SoundFonts/one-shots livres (ou General MIDI nativo do macOS), com fallback para a síntese clássica."
        case .sintese:
            "Usa apenas a síntese determinística C++20 do RemixMotor (mantém samples explícitos de <projeto>/samples/*.wav)."
        }
    }
}

/// Preferência global do Catálogo de Sons e fontes de timbres, guardada dentro de `AjustesDaQualidade` no `UserDefaults`.
public struct PreferenciaDeTimbres: Codable, Sendable, Equatable {
    public var modo: ModoDeTimbres
    /// Caminho opcional escolhido pelo usuário caso a biblioteca do Logic esteja em outro volume.
    public var caminhoLogicCustomizado: String?
    /// Bookmark opcional para o caminho customizado.
    public var bookmarkLogic: Data?
    /// Fontes de Sons habilitadas em Ajustes ▸ Timbres (Requisito 2.5, 18.1).
    public var fontesLigadas: Set<FonteDeSons>
    /// Pastas de loops adicionadas pelo usuário (Requisito 2.4, 18.2).
    public var pastasDoUsuario: [String]

    public static let automatico = PreferenciaDeTimbres(modo: .automatico)
    public static let bancoLivre = PreferenciaDeTimbres(modo: .bancoLivre)
    public static let sintese = PreferenciaDeTimbres(modo: .sintese)

    public init(modo: ModoDeTimbres = .automatico,
                caminhoLogicCustomizado: String? = nil,
                bookmarkLogic: Data? = nil,
                fontesLigadas: Set<FonteDeSons> = Set(FonteDeSons.allCases),
                pastasDoUsuario: [String] = []) {
        self.modo = modo
        self.caminhoLogicCustomizado = caminhoLogicCustomizado
        self.bookmarkLogic = bookmarkLogic
        self.fontesLigadas = fontesLigadas
        self.pastasDoUsuario = pastasDoUsuario
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        modo = try c.decodeIfPresent(ModoDeTimbres.self, forKey: .modo) ?? .automatico
        caminhoLogicCustomizado = try c.decodeIfPresent(String.self, forKey: .caminhoLogicCustomizado)
        bookmarkLogic = try c.decodeIfPresent(Data.self, forKey: .bookmarkLogic)
        fontesLigadas = try c.decodeIfPresent(Set<FonteDeSons>.self, forKey: .fontesLigadas) ?? Set(FonteDeSons.allCases)
        pastasDoUsuario = try c.decodeIfPresent([String].self, forKey: .pastasDoUsuario) ?? []
        // Requisito 16.3: chaves antigas `usar_apple_loops_ritmicos` e `usar_apple_loops_melodicos` são ignoradas silenciosamente.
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
    public func configuracaoDeFontes(bancoLivre: BancoLivre = BancoLivre()) -> FontesDeSons.ConfiguracaoDeFontes {
        FontesDeSons.ConfiguracaoDeFontes(
            logicCustomizado: resolverPastaLogicCustomizada(),
            bancoLivre: bancoLivre,
            pastasDoUsuario: pastasDoUsuario.map { URL(fileURLWithPath: $0, isDirectory: true) },
            fontesLigadas: fontesLigadas
        )
    }

    enum CodingKeys: String, CodingKey {
        case modo
        case caminhoLogicCustomizado = "caminho_logic_customizado"
        case bookmarkLogic = "bookmark_logic"
        case fontesLigadas = "fontes_ligadas"
        case pastasDoUsuario = "pastas_do_usuario"
    }
}
