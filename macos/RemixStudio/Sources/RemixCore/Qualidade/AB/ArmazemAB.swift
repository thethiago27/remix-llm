import Foundation

public enum ErroDeSessaoAB: Error, Equatable, Sendable, LocalizedError {
    case naoEncontrada(UUID)
    case jaRevelada
    case ensaioInexistente(Int)
    case respostaInvalida(String)
    case estimulosAusentes([String])
    case leitura(String)

    public var errorDescription: String? {
        switch self {
        case .naoEncontrada(let id): "A sessão \(id.uuidString) não foi encontrada."
        case .jaRevelada: "A sessão já foi revelada: nenhuma resposta é aceita."
        case .ensaioInexistente(let i): "O ensaio \(i) não existe nesta sessão."
        case .respostaInvalida(let motivo): "Resposta inválida: \(motivo)"
        case .estimulosAusentes(let ids): "Faltam os arquivos dos estímulos: \(ids.joined(separator: ", "))."
        case .leitura(let motivo): "Não foi possível ler a sessão: \(motivo)"
        }
    }
}

/// As sessões A/B em disco: `<raiz>/<id>/sessao.json` e os estímulos igualados em `<raiz>/<id>/estimulos/`. Cada gravação escreve num
/// temporário e renomeia, então uma interrupção em qualquer ponto deixa a versão anterior inteira. Um ator, para que duas respostas
/// nunca se cruzem na leitura-modificação-gravação.
public actor ArmazemAB {
    public nonisolated let raiz: URL
    private let aoGravarTemporario: (@Sendable () throws -> Void)?

    /// `aoGravarTemporario` só existe para os testes simularem uma interrupção entre o temporário e o rename.
    public init(raiz: URL = ArmazemAB.raizPadrao, aoGravarTemporario: (@Sendable () throws -> Void)? = nil) {
        self.raiz = raiz
        self.aoGravarTemporario = aoGravarTemporario
    }

    public static var raizPadrao: URL {
        URL.applicationSupportDirectory.appending(path: "RemixStudio/AB", directoryHint: .isDirectory)
    }

    public nonisolated func pasta(de id: UUID) -> URL { raiz.appending(path: id.uuidString, directoryHint: .isDirectory) }
    nonisolated func arquivoDaSessao(_ id: UUID) -> URL { pasta(de: id).appending(path: "sessao.json") }

    // MARK: JSON

    private static func codificador() -> JSONEncoder {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        e.dateEncodingStrategy = .iso8601
        return e
    }

    private static func decodificador() -> JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }

    // MARK: Operações

    /// Grava uma sessão nova (ou substitui uma existente). Cria as pastas.
    public func salvar(_ sessao: SessaoAB) throws {
        try FileManager.default.createDirectory(at: pasta(de: sessao.id), withIntermediateDirectories: true)
        try gravar(sessao)
    }

    public func carregar(_ id: UUID) throws -> SessaoAB {
        let url = arquivoDaSessao(id)
        guard FileManager.default.fileExists(atPath: url.path) else { throw ErroDeSessaoAB.naoEncontrada(id) }
        do { return try Self.decodificador().decode(SessaoAB.self, from: Data(contentsOf: url)) } catch {
            throw ErroDeSessaoAB.leitura(error.localizedDescription)
        }
    }

    /// As sessões que existem, da mais recente para a mais antiga. Pastas sem `sessao.json` legível são ignoradas.
    public func listar() -> [SessaoAB] {
        let pastas = (try? FileManager.default.contentsOfDirectory(at: raiz, includingPropertiesForKeys: nil)) ?? []
        return pastas.compactMap { UUID(uuidString: $0.lastPathComponent) }.compactMap { try? carregar($0) }.sorted { $0.criadaEm > $1.criadaEm }
    }

    /// Grava a resposta de um ensaio assim que ela é dada. Depois de `revelada` nada é aceito. Responder de novo o mesmo ensaio substitui a resposta.
    @discardableResult
    public func registrar(_ resposta: RespostaAB, noEnsaio indice: Int, da sessaoId: UUID) throws -> SessaoAB {
        var sessao = try carregar(sessaoId)
        guard !sessao.revelada else { throw ErroDeSessaoAB.jaRevelada }
        guard let i = sessao.ensaios.firstIndex(where: { $0.indice == indice }) else { throw ErroDeSessaoAB.ensaioInexistente(indice) }
        if let motivo = Self.motivoDeRespostaInvalida(resposta, tipo: sessao.tipo) { throw ErroDeSessaoAB.respostaInvalida(motivo) }
        sessao.ensaios[i].resposta = resposta
        try gravar(sessao)
        return sessao
    }

    /// Revela os rótulos. Só depois disso o resumo pode ser calculado, e a partir daí a sessão não aceita mais respostas.
    @discardableResult
    public func revelar(_ sessaoId: UUID) throws -> SessaoAB {
        var sessao = try carregar(sessaoId)
        guard !sessao.revelada else { return sessao }
        sessao.revelada = true
        try gravar(sessao)
        return sessao
    }

    /// Estímulos cujo WAV sumiu do disco. Só invalidam os ensaios que os usam (`ensaiosInvalidos`); o resumo diz quantos foram descartados.
    public func estimulosAusentes(_ sessao: SessaoAB) -> Set<String> {
        let pasta = pasta(de: sessao.id)
        return Set(sessao.estimulos.filter { !FileManager.default.fileExists(atPath: pasta.appendingPathComponent($0.arquivo).path) }.map(\.id))
    }

    public func apagar(_ id: UUID) throws {
        let url = pasta(de: id)
        guard FileManager.default.fileExists(atPath: url.path) else { throw ErroDeSessaoAB.naoEncontrada(id) }
        try FileManager.default.removeItem(at: url)
    }

    // MARK: Gravação atômica

    private func gravar(_ sessao: SessaoAB) throws {
        let destino = arquivoDaSessao(sessao.id)
        let temporario = destino.deletingLastPathComponent().appending(path: "sessao.json.tmp")
        let dados = try Self.codificador().encode(sessao)
        try dados.write(to: temporario)  // um temporário sobrando de uma interrupção é simplesmente sobrescrito
        try aoGravarTemporario?()
        if FileManager.default.fileExists(atPath: destino.path) {
            _ = try FileManager.default.replaceItemAt(destino, withItemAt: temporario)
        } else {
            try FileManager.default.moveItem(at: temporario, to: destino)
        }
    }

    // MARK: Validação das respostas

    static func motivoDeRespostaInvalida(_ r: RespostaAB, tipo: TipoDeSessaoAB) -> String? {
        switch tipo {
        case .abx:
            if r.xE == nil { return "no ABX é preciso dizer se X é A ou B." }
            if r.preferido != nil || !r.sintomas.isEmpty { return "preferência e notas não existem no ABX." }
        case .preferencia:
            if r.xE != nil { return "a preferência não tem a resposta de ABX." }
            let conhecidos = Set(Criterio.sintomas.map(\.rawValue))
            for (sintoma, nota) in r.sintomas {
                if !conhecidos.contains(sintoma) { return "sintoma desconhecido: \(sintoma)." }
                if !(-2...2).contains(nota) { return "a nota de \(sintoma) precisa estar entre −2 e +2 (veio \(nota))." }
            }
        }
        if r.segundos < 0 { return "o tempo de resposta não pode ser negativo." }
        return nil
    }
}

extension SessaoAB {
    /// Os ensaios que usam algum estímulo ausente: o resumo os descarta.
    public func ensaiosInvalidos(ausentes: Set<String>) -> Set<Int> {
        Set(ensaios.filter { !Set($0.estimulosUsados).isDisjoint(with: ausentes) }.map(\.indice))
    }
}
