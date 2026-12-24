import CryptoKit
import Darwin
import Foundation

// Função 8 e Componente 8: chave de cache da música
// e gerenciamento de caches em `~/Library/Caches/RemixStudio/`.

/// O nome sem a última extensão; um nome que começa com o único ponto (`.env`) ou termina nele fica como está.
func nomeSemExtensao(_ nome: String) -> String {
    guard let ponto = nome.lastIndex(of: ".") else { return nome }
    if ponto > nome.startIndex && nome.index(after: ponto) < nome.endIndex {
        return String(nome[..<ponto])
    }
    return nome
}

/// Porta exata de `separacao._chave_cache` (Função 8):
/// `"\(stem)_\(hex8)"`, em que `hex8` são os 8 primeiros dígitos hexadecimais minúsculos de
/// `SHA256(String(tamanho) + 64 KiB iniciais + (64 KiB finais se tamanho > 65536))`.
public func chaveDaMusica(_ url: URL) throws -> String {
    let handle = try FileHandle(forReadingFrom: url)
    defer { try? handle.close() }

    var st = stat()
    guard Darwin.fstat(handle.fileDescriptor, &st) == 0 else {
        let motivo = String(cString: strerror(errno))
        throw ErroDePersistencia.leitura(arquivo: url.lastPathComponent, motivo: motivo)
    }
    guard (st.st_mode & S_IFMT) != S_IFDIR else {
        throw ErroDePersistencia.leitura(arquivo: url.lastPathComponent, motivo: "o caminho é uma pasta")
    }

    let tamanho = UInt64(max(0, st.st_size))
    let bloco = 65_536

    var hasher = SHA256()
    hasher.update(data: Data(String(tamanho).utf8))

    let inicio = try handle.read(upToCount: bloco) ?? Data()
    hasher.update(data: inicio)

    if tamanho > UInt64(bloco) {
        try handle.seek(toOffset: tamanho - UInt64(bloco))
        let fim = try handle.read(upToCount: bloco) ?? Data()
        hasher.update(data: fim)
    }

    let digest = hasher.finalize()
    let hex8 = digest.prefix(4).map { String(format: "%02x", $0) }.joined()
    return "\(nomeSemExtensao(url.lastPathComponent))_\(hex8)"
}

/// De onde vieram os stems localizados pelo `GerenciadorDeCaches`.
public enum OrigemDeStems: String, Sendable, Equatable, Codable {
    case projeto
    case htdemucsCpp = "htdemucs-cpp"
    case htdemucs
    /// A separação pelo HTDemucs em CoreML (tarefa 47.8).
    case htdemucsCoreML = "htdemucs-coreml"
    /// A separação em 2 estágios (HTDemucs + Mel-Band RoFormer em CoreML, Frente 3).
    case htdemucsRoformer = "htdemucs-roformer"
}

/// Resultado da busca de stems no projeto e nos caches.
public struct StemsEncontrados: Sendable, Equatable {
    public let pasta: URL
    public let origem: OrigemDeStems
    public var disponiveis: Set<String>
    /// Pasta de cache com `kick.wav`, `snare.wav`, `toms.wav` e `cymbals.wav` gerados pelo DrumSep (Frente 3), quando disponível.
    public var pastaSubStemsDeBateria: URL?

    public init(pasta: URL, origem: OrigemDeStems, disponiveis: Set<String>, pastaSubStemsDeBateria: URL? = nil) {
        self.pasta = pasta
        self.origem = origem
        self.disponiveis = disponiveis
        self.pastaSubStemsDeBateria = pastaSubStemsDeBateria
    }
}

/// Categorias de cache em `~/Library/Caches/RemixStudio/`.
public enum CategoriaDeCache: String, Sendable, CaseIterable, Hashable {
    case stems
    case analises
    case detalhes
}

/// Gerencia os caches de stems e análises em `~/Library/Caches/RemixStudio/` (D15, Componente 8).
public struct GerenciadorDeCaches: Sendable {
    public static let nomesStemsDemucs = ["vocals", "drums", "bass", "other"]
    public static let todosOsStems = ["vocals", "drums", "bass", "other", "instrumental", "harmonia"]

    public let raiz: URL
    /// Onde fica o modelo do Whisper: a pasta dos modelos do app, e não `~/Library/Caches`, que o macOS esvazia quando falta disco (o modelo
    /// tem 1,5 GB e voltaria a ser baixado sem aviso; item 2.4 do mapeamento de 22/12). `nil` mantém o Whisper dentro de `raiz` (testes).
    public let pastaDosModelos: URL?

    public static var raizPadrao: URL {
        URL.cachesDirectory.appending(path: "RemixStudio", directoryHint: .isDirectory)
    }

    /// Sem `raiz`, os caches e os modelos padrão do app; com uma `raiz` própria (testes, `REMIX_ESTUDIO_RAIZ`), o Whisper só sai dela se
    /// `pastaDosModelos` vier junto.
    public init(raiz: URL = GerenciadorDeCaches.raizPadrao, pastaDosModelos: URL? = nil) {
        self.raiz = raiz
        self.pastaDosModelos = pastaDosModelos ?? (raiz == Self.raizPadrao ? GerenciadorDePesos.pastaPadrao : nil)
    }

    // MARK: Pastas

    public var pastaDeStems: URL {
        raiz.appending(path: "stems", directoryHint: .isDirectory)
    }

    public var pastaDeAnalises: URL {
        raiz.appending(path: "analises", directoryHint: .isDirectory)
    }

    public var pastaDeDetalhes: URL {
        raiz.appending(path: "detalhes", directoryHint: .isDirectory)
    }

    /// `downloadBase` dos modelos Whisper do WhisperKit (feature da Letra): `<pasta dos modelos>/whisper`
    /// (`~/Library/Application Support/RemixStudio/Modelos/whisper`).
    public var pastaDoWhisper: URL {
        (pastaDosModelos ?? raiz).appending(path: "whisper", directoryHint: .isDirectory)
    }

    /// Onde o Whisper ficava até 22/12/2026, dentro dos caches.
    var pastaAntigaDoWhisper: URL { raiz.appending(path: "whisper", directoryHint: .isDirectory) }

    /// Leva para a pasta dos modelos o Whisper já baixado na pasta antiga, para não baixar 1,5 GB de novo. Sem a pasta antiga, ou com o Whisper
    /// já no lugar novo, nada muda. Devolve se moveu.
    @discardableResult
    public func migrarWhisperParaOsModelos() -> Bool {
        let antiga = pastaAntigaDoWhisper, nova = pastaDoWhisper
        let fm = FileManager.default
        guard antiga.standardizedFileURL != nova.standardizedFileURL, fm.fileExists(atPath: antiga.path), !fm.fileExists(atPath: nova.path)
        else { return false }
        do {
            try fm.createDirectory(at: nova.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fm.moveItem(at: antiga, to: nova)
            return true
        } catch {
            return false
        }
    }

    /// Banco SQLite3 + FTS5 do RAG local (`~/Library/Caches/RemixStudio/rag/conhecimento.sqlite`).
    public var arquivoBancoRAG: URL {
        raiz.appending(path: "rag/conhecimento.sqlite", directoryHint: .notDirectory)
    }

    /// Índice SQLite do Catálogo de Sons (`~/Library/Caches/RemixStudio/catalogo-de-sons/indice.sqlite`).
    public var arquivoIndiceCatalogo: URL {
        raiz.appending(path: "catalogo-de-sons/indice.sqlite", directoryHint: .notDirectory)
    }

    public func pastaStemsNativos(chave: String) -> URL {
        pastaDeStems.appending(path: "htdemucs-cpp/\(chave)", directoryHint: .isDirectory)
    }

    /// Os stems da separação em CoreML (tarefa 47.8), numa pasta só deles: a escolha do separador nunca devolve os stems do outro.
    public func pastaStemsCoreML(chave: String) -> URL {
        pastaDeStems.appending(path: "htdemucs-coreml/\(chave)", directoryHint: .isDirectory)
    }

    /// Os stems do refino vocal em 2º estágio (HTDemucs + Mel-Band RoFormer, Frente 3), isolados do cache do HTDemucs simples.
    public func pastaStemsRoformer(chave: String) -> URL {
        pastaDeStems.appending(path: "htdemucs-roformer/\(chave)", directoryHint: .isDirectory)
    }

    /// Os 4 sub-stems da bateria (`kick`, `snare`, `toms`, `cymbals`) do DrumSep (Frente 3), chaveados pelo `drums.wav` de entrada.
    public func pastaSubStemsDeBateria(chaveDoDrums: String) -> URL {
        pastaDeStems.appending(path: "drumsep/\(chaveDoDrums)", directoryHint: .isDirectory)
    }

    public func pastaStemsImportados(chave: String) -> URL {
        pastaDeStems.appending(path: "htdemucs/\(chave)", directoryHint: .isDirectory)
    }

    // MARK: Busca de stems

    /// Busca stems na ordem do Componente 8:
    /// 1. `stems/` do projeto (stems prontos, basta existir `vocals.wav`);
    /// 2. `stems/htdemucs-cpp/<chave>/` (separação nativa, 4 stems do Demucs);
    /// 3. `stems/htdemucs/<chave>/` (4 stems do Demucs).
    /// Quando `forcarSeparacaoNativa` é `true` ("Separar de novo"), ignora os caches e devolve `nil`.
    public func buscarStems(
        chave: String,
        pastaDoProjeto: URL? = nil,
        forcarSeparacaoNativa: Bool = false,
        separador: TipoDeSeparador = .demucsNativo
    ) -> StemsEncontrados? {
        guard !forcarSeparacaoNativa else { return nil }

        if let pastaDoProjeto {
            let stemsDoProjeto = pastaDoProjeto.appending(path: "stems", directoryHint: .isDirectory)
            let disponiveis = stemsDisponiveis(em: stemsDoProjeto)
            if disponiveis.contains("vocals") {
                return StemsEncontrados(pasta: stemsDoProjeto, origem: .projeto, disponiveis: disponiveis)
            }
        }

        guard Self.chaveSegura(chave) else { return nil }

        // com o CoreML escolhido, só os stems dele (tarefa 47.8): os do htdemucs-cpp seriam outra separação
        if separador == .demucsCoreML {
            let coreML = pastaStemsCoreML(chave: chave)
            let disponiveisCoreML = stemsDisponiveis(em: coreML)
            return Self.temTodosOsStemsDemucs(disponiveisCoreML)
                ? StemsEncontrados(pasta: coreML, origem: .htdemucsCoreML, disponiveis: disponiveisCoreML) : nil
        }

        // com o CoreML Pro (HTDemucs + Mel-Band RoFormer, Frente 3), só os stems do cache dele
        if separador == .demucsCoreMLPro {
            let roformer = pastaStemsRoformer(chave: chave)
            let disponiveisRoformer = stemsDisponiveis(em: roformer)
            return Self.temTodosOsStemsDemucs(disponiveisRoformer)
                ? StemsEncontrados(pasta: roformer, origem: .htdemucsRoformer, disponiveis: disponiveisRoformer) : nil
        }

        let nativo = pastaStemsNativos(chave: chave)
        let disponiveisNativos = stemsDisponiveis(em: nativo)
        if Self.temTodosOsStemsDemucs(disponiveisNativos) {
            return StemsEncontrados(pasta: nativo, origem: .htdemucsCpp, disponiveis: disponiveisNativos)
        }

        let importado = pastaStemsImportados(chave: chave)
        let disponiveisImportados = stemsDisponiveis(em: importado)
        if Self.temTodosOsStemsDemucs(disponiveisImportados) {
            return StemsEncontrados(pasta: importado, origem: .htdemucs, disponiveis: disponiveisImportados)
        }

        return nil
    }

    /// Os stems da música em qualquer cache: os do separador preferido e, sem eles, os do melhor que houver. O render de um set usa a separação que
    /// já existe em vez de tocar a mixagem inteira no lugar dos stems.
    public func buscarStemsDeQualquerSeparador(chave: String, pastaDoProjeto: URL? = nil, preferido: TipoDeSeparador) -> StemsEncontrados? {
        for separador in [preferido, .demucsCoreMLPro, .demucsCoreML, .demucsNativo] {
            if let achados = buscarStems(chave: chave, pastaDoProjeto: pastaDoProjeto, separador: separador) { return achados }
        }
        return nil
    }

    private static func chaveSegura(_ chave: String) -> Bool {
        guard !chave.isEmpty,
              !chave.contains("/"),
              !chave.contains("\\"),
              !chave.contains("\0"),
              chave != ".",
              chave != ".."
        else { return false }
        return true
    }

    private func stemsDisponiveis(em pasta: URL) -> Set<String> {
        let fm = FileManager.default
        var achados: Set<String> = []
        for nome in Self.todosOsStems {
            let arquivo = pasta.appending(path: "\(nome).wav")
            if fm.fileExists(atPath: arquivo.path(percentEncoded: false)) {
                achados.insert(nome)
            }
        }
        return achados
    }

    private static func temTodosOsStemsDemucs(_ disponiveis: Set<String>) -> Bool {
        nomesStemsDemucs.allSatisfy { disponiveis.contains($0) }
    }

    // MARK: Tamanho e limpeza

    public func tamanhoTotal() -> UInt64 {
        Self.tamanhoRecursivo(de: raiz)
    }

    public func tamanhoPorCategoria() -> [CategoriaDeCache: UInt64] {
        [
            .stems: Self.tamanhoRecursivo(de: pastaDeStems),
            .analises: Self.tamanhoRecursivo(de: pastaDeAnalises),
            .detalhes: Self.tamanhoRecursivo(de: pastaDeDetalhes),
        ]
    }

    public func limparStems() throws {
        try Self.removerSeExistir(pastaDeStems)
    }

    public func limparAnalises() throws {
        try Self.removerSeExistir(pastaDeAnalises)
        try Self.removerSeExistir(pastaDeDetalhes)
    }

    /// Tudo o que `tamanhoPorCategoria` mostra. O modelo Whisper, o banco do RAG e o índice do catálogo também moram na raiz e ficam: não são
    /// refeitos sozinhos por um job (o Whisper é um download de 1,6 GB que o usuário confirmou).
    public func limparTudo() throws {
        try limparStems()
        try limparAnalises()
    }

    private static func removerSeExistir(_ url: URL) throws {
        let fm = FileManager.default
        if fm.fileExists(atPath: url.path(percentEncoded: false)) {
            try fm.removeItem(at: url)
        }
    }

    private static func tamanhoRecursivo(de pasta: URL) -> UInt64 {
        let fm = FileManager.default
        guard fm.fileExists(atPath: pasta.path(percentEncoded: false)) else { return 0 }
        guard let enumerador = fm.enumerator(
            at: pasta,
            includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey],
            options: [.skipsPackageDescendants]
        ) else { return 0 }

        var total: UInt64 = 0
        for case let item as URL in enumerador {
            guard let valores = try? item.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                  valores.isRegularFile == true,
                  let bytes = valores.fileSize,
                  bytes > 0
            else { continue }
            total += UInt64(bytes)
        }
        return total
    }
}
