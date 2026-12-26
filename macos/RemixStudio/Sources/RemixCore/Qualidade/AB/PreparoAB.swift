import Foundation

// Algoritmo 11 do design (preparo): recorta, mede, iguala só com atenuação, grava os estímulos e sorteia os ensaios.

/// Um lado de um par: um render pronto (WAV) e o trecho dele que entra na sessão.
public struct ComponenteAB: Sendable {
    public var origem: OrigemAB
    public var versaoDoPlano: Int
    public var arquivo: URL
    public var trecho: TrechoAB

    public init(origem: OrigemAB, versaoDoPlano: Int, arquivo: URL, trecho: TrechoAB) {
        self.origem = origem
        self.versaoDoPlano = versaoDoPlano
        self.arquivo = arquivo
        self.trecho = trecho
    }
}

/// Uma comparação numa música: a linha de base contra a candidata. No ABX, é o par A e B.
public struct ParAB: Sendable {
    public var musica: String
    public var linhaDeBase: ComponenteAB
    public var candidata: ComponenteAB

    public init(musica: String, linhaDeBase: ComponenteAB, candidata: ComponenteAB) {
        self.musica = musica
        self.linhaDeBase = linhaDeBase
        self.candidata = candidata
    }
}

public struct PedidoDeSessaoAB: Sendable {
    public var tipo: TipoDeSessaoAB
    public var semente: UInt64
    public var pares: [ParAB]
    /// Quantas vezes cada par aparece (padrão 3). Pelo menos 2, para o par aparecer nas duas posições.
    public var repeticoes: Int
    /// Ensaios de controle (padrão 2): o mesmo estímulo em todos os lugares.
    public var controles: Int

    public init(tipo: TipoDeSessaoAB, semente: UInt64, pares: [ParAB], repeticoes: Int = 3, controles: Int = 2) {
        self.tipo = tipo
        self.semente = semente
        self.pares = pares
        self.repeticoes = repeticoes
        self.controles = controles
    }
}

public enum ErroDePreparoAB: Error, Equatable, Sendable, LocalizedError {
    case pedidoInvalido(String)
    case trechoCurto(id: String)
    case trechoForaDoArquivo(id: String, duracao: Double)
    case trechoMudo(id: String)
    case igualacaoImpossivel(id: String, residualLU: Double)
    /// O A/B das flags: o trecho sai igual, amostra por amostra, nos dois lados destas músicas (a flag não age nele).
    case trechosIguais(musicas: [String])
    /// O A/B das flags: o motor deixou de fora alguma flag pedida num lado (os avisos dele dizem por quê).
    case flagsIgnoradas(musica: String, avisos: [String])
    /// Os pesos de saturação mudaram durante o render de um lado: a comparação não diria de que versão é o som.
    case pesosMudaram(musica: String)

    public var errorDescription: String? {
        switch self {
        case .pedidoInvalido(let m): m
        case .trechoCurto(let id): "O trecho \(id) tem menos de 0,45 s; escolha outro."
        case .trechoForaDoArquivo(let id, let d): "O trecho \(id) passa do fim do arquivo (\(String(format: "%.1f", d)) s); escolha outro."
        case .trechoMudo(let id): "O trecho \(id) está em silêncio; escolha outro."
        case .igualacaoImpossivel(let id, let r): "Não foi possível igualar a loudness do trecho \(id) (sobrou \(String(format: "%.2f", r)) LU)."
        case .trechosIguais(let musicas):
            "O trecho sai igual, amostra por amostra, nos dois lados em: \(musicas.joined(separator: ", ")). As flags não agem nele; "
                + "tire essas músicas do pedido ou use um plano em que elas ajam."
        case .flagsIgnoradas(let musica, let avisos):
            "O motor deixou de fora flags pedidas em \(musica): \(avisos.isEmpty ? "sem aviso" : avisos.joined(separator: " "))"
        case .pesosMudaram(let musica): "Os pesos de saturação mudaram durante o render de \(musica). Prepare a comparação de novo."
        }
    }
}

public enum PreparoAB {
    public static let duracaoMinimaS = 0.45
    public static let toleranciaLU = 0.1

    /// Prepara uma sessão: grava os estímulos igualados em `<pasta>/estimulos/` e devolve a sessão (ainda sem respostas, não revelada).
    /// A mesma semente gera a mesma ordem, os mesmos lados e o mesmo X (Propriedade 34).
    public static func preparar(_ pedido: PedidoDeSessaoAB, motor: MotorNativo, pasta: URL, id: UUID = UUID(), criadaEm: Date = Date(),
                                progresso: @escaping @Sendable (Progresso) -> Void = { _ in }) async throws -> SessaoAB {
        try validar(pedido)
        // Um estímulo por lado de cada par, na ordem do pedido: e1 = linha de base do primeiro par, e2 = candidata do primeiro par...
        struct Pendente { var id: String; var musica: String; var componente: ComponenteAB }
        var pendentes: [Pendente] = []
        for par in pedido.pares {
            for componente in [par.linhaDeBase, par.candidata] {
                pendentes.append(Pendente(id: "e\(pendentes.count + 1)", musica: par.musica, componente: componente))
            }
        }
        for p in pendentes where p.componente.trecho.duracaoS < duracaoMinimaS - 1e-9 { throw ErroDePreparoAB.trechoCurto(id: p.id) }  // a conta exata é no recorte

        // Recorte e medição, um arquivo por vez (cada WAV é decodificado uma vez e só os trechos ficam na memória).
        var recortes: [String: AudioNativo] = [:]
        var lufsOriginal: [String: Double] = [:]
        let arquivos = pendentes.reduce(into: [URL]()) { if !$0.contains($1.componente.arquivo) { $0.append($1.componente.arquivo) } }
        for (n, arquivo) in arquivos.enumerated() {
            try Task.checkCancellation()
            progresso(Progresso(fracao: 0.6 * Double(n) / Double(arquivos.count), etapa: "Medindo os trechos"))
            let inteiro = try await motor.decodificar(arquivo)
            for p in pendentes where p.componente.arquivo == arquivo {
                let trecho = p.componente.trecho
                if trecho.fimS > inteiro.duracao + 1.0 / inteiro.taxa { throw ErroDePreparoAB.trechoForaDoArquivo(id: p.id, duracao: inteiro.duracao) }
                let recorte = try inteiro.recorte(inicio: trecho.inicioS, fim: trecho.fimS)
                guard recorte.duracao >= duracaoMinimaS else { throw ErroDePreparoAB.trechoCurto(id: p.id) }
                guard let lufs = try await motor.medir(recorte).lufsIntegrado else { throw ErroDePreparoAB.trechoMudo(id: p.id) }
                recortes[p.id] = recorte
                lufsOriginal[p.id] = lufs
            }
        }

        // Igualação só com atenuação, até o trecho mais baixo, sem limiter.
        let alvo = lufsOriginal.values.min()!
        let pastaDosEstimulos = pasta.appending(path: "estimulos", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: pastaDosEstimulos, withIntermediateDirectories: true)
        var estimulos: [EstimuloAB] = []
        for (n, p) in pendentes.enumerated() {
            try Task.checkCancellation()
            progresso(Progresso(fracao: 0.6 + 0.4 * Double(n) / Double(pendentes.count), etapa: "Igualando a loudness"))
            let original = recortes[p.id]!, lufs = lufsOriginal[p.id]!
            var ganho = min(0, alvo - lufs)
            var igualado = try original.recorte(inicio: 0, fim: original.duracao + 1, ganhoDB: ganho)
            var medido = try await motor.medir(igualado).lufsIntegrado ?? -.infinity
            if abs(medido - alvo) > toleranciaLU / 2 {  // a porta absoluta de −70 LUFS pode fazer o ganho não ser linear: uma correção
                ganho = min(0, ganho + (alvo - medido))
                igualado = try original.recorte(inicio: 0, fim: original.duracao + 1, ganhoDB: ganho)
                medido = try await motor.medir(igualado).lufsIntegrado ?? -.infinity
            }
            guard abs(medido - alvo) <= toleranciaLU else { throw ErroDePreparoAB.igualacaoImpossivel(id: p.id, residualLU: abs(medido - alvo)) }
            let nome = "estimulos/\(p.id).wav"
            try await motor.gravarWAV(igualado, em: pasta.appending(path: nome), bits: 24)
            estimulos.append(EstimuloAB(id: p.id, musica: p.musica, versaoDoPlano: p.componente.versaoDoPlano, origem: p.componente.origem,
                                        trecho: p.componente.trecho, lufs: lufs, ganhoDB: ganho, lufsIgualado: medido, arquivo: nome))
        }

        let comparacao = ComparacaoAB(linhaDeBase: pedido.pares[0].linhaDeBase.origem, candidata: pedido.pares[0].candidata.origem)
        let ensaios = sortear(pedido, estimulos: estimulos)
        progresso(Progresso(fracao: 1, etapa: "Sessão pronta"))
        return SessaoAB(id: id, tipo: pedido.tipo, semente: pedido.semente, criadaEm: criadaEm, comparacao: comparacao, estimulos: estimulos, ensaios: ensaios)
    }

    static func validar(_ pedido: PedidoDeSessaoAB) throws {
        guard !pedido.pares.isEmpty else { throw ErroDePreparoAB.pedidoInvalido("A sessão precisa de pelo menos um par de trechos.") }
        guard pedido.repeticoes >= 2 else { throw ErroDePreparoAB.pedidoInvalido("Use pelo menos 2 repetições, para cada par aparecer nas duas posições.") }
        guard pedido.controles >= 0 else { throw ErroDePreparoAB.pedidoInvalido("O número de ensaios de controle não pode ser negativo.") }
        let comparacao = (pedido.pares[0].linhaDeBase.origem, pedido.pares[0].candidata.origem)
        guard comparacao.0 != comparacao.1 else { throw ErroDePreparoAB.pedidoInvalido("A linha de base e a candidata não podem ter a mesma origem.") }
        for par in pedido.pares where (par.linhaDeBase.origem, par.candidata.origem) != comparacao {
            throw ErroDePreparoAB.pedidoInvalido("Todos os pares de uma sessão precisam comparar a mesma linha de base com a mesma candidata.")
        }
    }

    /// Ordem, lados e X sorteados pelo PCG64 semeado com a semente da sessão. A ordem de consumo do gerador é fixa:
    /// 1. o lado inicial de cada par; 2. o estímulo de cada controle; 3. o embaralhamento dos ensaios; 4. o X de cada ensaio de ABX.
    static func sortear(_ pedido: PedidoDeSessaoAB, estimulos: [EstimuloAB]) -> [EnsaioAB] {
        var gerador = Pcg64(semente: pedido.semente)
        // Os estímulos de cada par estão em posições consecutivas: (2k, 2k+1) = (linha de base, candidata) do par k.
        var rascunhos: [EnsaioAB] = []
        for k in 0..<pedido.pares.count {
            let base = estimulos[2 * k].id, candidata = estimulos[2 * k + 1].id
            let deslocamento = gerador.inteiro(abaixoDe: 2)  // com R ímpar, quem leva a repetição extra do primeiro lado também é sorteado
            for r in 0..<pedido.repeticoes {
                let primeiroEhBase = (r + deslocamento) % 2 == 0  // metade das repetições com cada lado
                let (primeiro, segundo) = primeiroEhBase ? (base, candidata) : (candidata, base)
                rascunhos.append(pedido.tipo == .preferencia
                    ? EnsaioAB(indice: 0, x: primeiro, y: segundo, repeticao: r + 1, controle: false)
                    : EnsaioAB(indice: 0, x: primeiro, a: primeiro, b: segundo, repeticao: r + 1, controle: false))
            }
        }
        for _ in 0..<pedido.controles {
            let id = estimulos[gerador.inteiro(abaixoDe: estimulos.count)].id  // o mesmo estímulo em todos os lugares
            rascunhos.append(pedido.tipo == .preferencia
                ? EnsaioAB(indice: 0, x: id, y: id, repeticao: 0, controle: true)
                : EnsaioAB(indice: 0, x: id, a: id, b: id, repeticao: 0, controle: true))
        }
        gerador.embaralhar(&rascunhos)
        for i in rascunhos.indices {
            rascunhos[i].indice = i + 1
            if pedido.tipo == .abx, !rascunhos[i].controle, let a = rascunhos[i].a, let b = rascunhos[i].b {
                rascunhos[i].x = gerador.inteiro(abaixoDe: 2) == 0 ? a : b  // sortearX
            }
        }
        return rascunhos
    }
}
