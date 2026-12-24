import CryptoKit
import Foundation

/// Cache em disco da grade neural (tarefa 47.8, Frente C2): `<pasta dos detalhes>/<stem do mix>_<assinatura>_grade-neural.json`, ao lado dos
/// detalhes e separado deles. A assinatura parte da da análise (mix, vocal, base e harmonia, que decidem os inícios dos compassos) e leva o
/// identificador do modelo, então instalar ou trocar o modelo depois de uma música já analisada nunca serve uma grade velha, e o cache dos
/// detalhes não muda. Gravado num temporário e renomeado, como o dos detalhes.
public struct CacheDaGradeNeural: Sendable {
    /// Muda quando o pós-processamento (`AlinhamentoDaGradeNeural`) muda de um jeito que altera o resultado.
    public static let versao = "grade-neural-v1"

    public let pasta: URL

    public init(caches: GerenciadorDeCaches = GerenciadorDeCaches()) { pasta = caches.pastaDeDetalhes }
    public init(pasta: URL) { self.pasta = pasta }

    public static func assinatura(mix: URL, vocal: URL? = nil, base: URL? = nil, harmonia: URL? = nil, modelo: String) throws -> String {
        var hasher = SHA256()
        hasher.update(data: Data(versao.utf8))
        hasher.update(data: Data(try CacheDeAnalise.assinaturaDaAnalise(mix: mix, vocal: vocal, base: base, harmonia: harmonia).utf8))
        hasher.update(data: Data(modelo.utf8))
        return hasher.finalize().prefix(6).map { String(format: "%02x", $0) }.joined()
    }

    public func arquivo(mix: URL, assinatura: String) -> URL {
        pasta.appending(path: "\(mix.deletingPathExtension().lastPathComponent)_\(assinatura)_grade-neural.json")
    }

    /// A grade guardada, ou `nil` se não existe, está corrompida ou discorda da análise sem trazer as batidas do modelo (então ela se refaz).
    public func ler(mix: URL, vocal: URL? = nil, base: URL? = nil, harmonia: URL? = nil, modelo: String) throws -> GradeNeural? {
        let destino = arquivo(mix: mix, assinatura: try Self.assinatura(mix: mix, vocal: vocal, base: base, harmonia: harmonia, modelo: modelo))
        guard let texto = try? String(contentsOf: destino, encoding: .utf8), let json = try? LeitorJSON.ler(texto) else { return nil }
        return GradeNeural(json: json).flatMap { $0.discordaDosCompassos && $0.batidas == nil ? nil : $0 }
    }

    @discardableResult
    public func gravar(_ grade: GradeNeural, mix: URL, vocal: URL? = nil, base: URL? = nil, harmonia: URL? = nil) throws -> URL {
        let destino = arquivo(mix: mix, assinatura: try Self.assinatura(mix: mix, vocal: vocal, base: base, harmonia: harmonia, modelo: grade.modelo))
        try FileManager.default.createDirectory(at: pasta, withIntermediateDirectories: true)
        let temporario = pasta.appending(path: ".\(destino.lastPathComponent).tmp")
        try Data(EscritorJSON.escrever(grade.json, indentacao: nil).utf8).write(to: temporario)
        _ = try FileManager.default.replaceItemAt(destino, withItemAt: temporario)
        return destino
    }

    /// Lê do cache ou roda o modelo e guarda. Sem grade (a análise não tem compasso, ou o sinal é curto demais), nada é gravado. Cancelado no
    /// meio, também não.
    public func gradeComCache(motor: MotorNativo, mix: URL, vocal: URL? = nil, base: URL? = nil, harmonia: URL? = nil, analise: Analise,
                              modelo: any ModeloDeGrade, leitor: LeitorDeAudio? = nil) async throws -> (grade: GradeNeural?, doCache: Bool) {
        if let guardada = try ler(mix: mix, vocal: vocal, base: base, harmonia: harmonia, modelo: modelo.identificador) { return (guardada, true) }
        let grade = try await AnalisadorDeGrade.grade(musica: mix, analise: analise, motor: motor, modelo: modelo, leitor: leitor)
        try Task.checkCancellation()
        if let grade { try gravar(grade, mix: mix, vocal: vocal, base: base, harmonia: harmonia) }
        return (grade, false)
    }
}

extension DetalhesDaAnalise {
    /// Os mesmos detalhes com a grade neural em `grade_neural` (a que já houver é trocada), para o render com a F-GRADE-NEURAL.
    public func comGradeNeural(_ grade: GradeNeural) throws -> DetalhesDaAnalise {
        var o = objeto
        o["grade_neural"] = grade.json
        return try DetalhesDaAnalise(texto: EscritorJSON.escrever(.objeto(o), indentacao: nil))
    }

    /// A grade neural destes detalhes, se houver.
    public var gradeNeural: GradeNeural? { objeto["grade_neural"].flatMap(GradeNeural.init(json:)) }
}
