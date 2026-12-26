import Foundation

/// O que a biblioteca de loops do editor mostra: o texto da busca e os filtros, cada um opcional.
public struct FiltroDaBiblioteca: Sendable, Equatable {
    public var tipo: TipoDeRecurso
    public var texto: String
    public var papel: PapelDoLoop?
    public var fonte: FonteDeSons?
    public var genero: String?
    public var instrumento: String?
    public var pacote: String?

    public init(tipo: TipoDeRecurso = .loop, texto: String = "", papel: PapelDoLoop? = nil, fonte: FonteDeSons? = nil, genero: String? = nil,
                instrumento: String? = nil, pacote: String? = nil) {
        self.tipo = tipo
        self.texto = texto
        self.papel = papel
        self.fonte = fonte
        self.genero = genero
        self.instrumento = instrumento
        self.pacote = pacote
    }

    /// Algum filtro além do tipo e do texto está ligado.
    public var temFiltro: Bool { papel != nil || fonte != nil || genero != nil || instrumento != nil || pacote != nil }

    public mutating func limpar() { self = FiltroDaBiblioteca(tipo: tipo, texto: texto) }
}

/// O remix em que o loop vai entrar: o BPM e o kit do plano e, com uma seção escolhida, os acordes da `fonte` dela.
public struct ContextoDaBiblioteca: Sendable, Equatable {
    public let bpm: Double?
    public let kit: Kit
    public let transpor: Int
    public let secao: Secao?
    public let acordes: [Acorde]
    public let tom: Tonalidade?

    public static let vazio = ContextoDaBiblioteca(documento: DocumentoDoPlano(texto: ""), secao: nil, analise: nil)

    public init(documento: DocumentoDoPlano, secao indice: Int?, analise: Analise?, detalhes: DetalhesDaAnalise? = nil) {
        let plano: ObjetoJSON = if case .objeto(let objeto)? = documento.json { objeto } else { ObjetoJSON() }
        bpm = plano["bpm"]?.comoNumero.flatMap { $0.isFinite && $0 > 0 ? $0 : nil } ?? analise?.bpm
        kit = if case .texto(let nome)? = plano["kit"] { Kit(rawValue: nome) ?? .house } else { .house }
        let transpor = plano["transpor_semitons"]?.comoNumero.map { Int($0.clamped(-12, 12)) } ?? 0
        self.transpor = transpor
        let objeto = documento.secoes.first { $0.indice == indice }?.objeto
        let fonte: Secao? = if case .texto(let id)? = objeto?["fonte"] { analise?.secao(id) } else { nil }
        secao = fonte
        guard let analise else {
            acordes = []
            tom = nil
            return
        }
        let porSecao = fonte == nil ? [:] : PerfilHarmonico.acordesPorSecao(analise: analise, detalhes: detalhes, transporSemitons: transpor)
        acordes = fonte.flatMap { porSecao[$0.id] } ?? []
        tom = PerfilHarmonico.tomEfetivo(tomDoPlano: nil, analise: analise, transporSemitons: transpor)
    }

    var consulta: ConsultaDeSons {
        ConsultaDeSons(tipo: nil, secoes: secao.map { [$0] } ?? [], bpmAlvo: bpm ?? 0, acordesPorSecao: secao.map { [$0.id: acordes] } ?? [:],
                       tomEfetivo: tom, kit: kit, transpor: transpor, limite: 0)
    }
}

/// Uma linha da biblioteca. O som que não serve ao remix também aparece, apagado, com o motivo.
public struct ItemDaBiblioteca: Sendable, Equatable, Identifiable {
    public let som: ResultadoDeSom
    public let motivoDeNaoCaber: String?

    public var id: String { som.recurso.id }
    public var recurso: RecursoDeSom { som.recurso }
    /// Quanto combina com os acordes da seção escolhida, de 0 a 1; `nil` nos loops de ritmo, sem seção ou sem o perfil do loop.
    public var combinacao: Double? { som.compatibilidadeMedia }
}

/// A listagem de loops do editor sobre o mesmo catálogo e o mesmo ranqueador do `buscar_sons`. Aqui o texto e os filtros escolhem o que
/// aparece (na ferramenta do modelo, eles só pontuam); a ordem é a do ranqueador.
public struct BibliotecaDeLoops: Sendable {
    public let retrato: RetratoDoCatalogo
    /// As palavras de cada recurso, na ordem de `retrato.recursos`: o nome, as tags e o ID.
    private let palavras: [[String]]

    public init(retrato: RetratoDoCatalogo) {
        self.retrato = retrato
        palavras = retrato.recursos.map { TagsDeSom.palavras(([$0.nome, $0.id] + TagsDeSom.doRecurso($0)).joined(separator: " ")) }
    }

    /// De onde vem a combinação com os acordes: do índice, que é imediato, ou calculada para quem ainda não tem (decodifica o loop).
    public enum Perfis: Sendable { case soGuardados, calcular }

    public func listar(_ filtro: FiltroDaBiblioteca, contexto: ContextoDaBiblioteca, indice: IndiceDoCatalogo? = nil, perfis: Perfis = .soGuardados,
                       limite: Int = 300) -> (itens: [ItemDaBiblioteca], total: Int) {
        let termos = filtro.texto.split(whereSeparator: \.isWhitespace).map { TagsDeSom.formas(String($0)) }.filter { !$0.isEmpty }
        let escolhidos = zip(retrato.recursos, palavras).compactMap { recurso, palavras in
            passa(recurso, filtro) && termos.allSatisfy { Self.casa($0, palavras) } ? recurso : nil
        }
        var consulta = contexto.consulta
        consulta.papel = filtro.papel
        let guardados: ((RecursoDeSom) -> [[Double]]?)? = switch perfis {
        case .calcular: nil
        case .soGuardados: { recurso in (try? indice?.lerPerfil(chaveArquivo: recurso.assinaturaDoArquivo)) ?? nil }
        }
        let servem = RanqueadorDeSons.buscar(consulta, em: escolhidos, indice: indice, provedorDePerfil: guardados)
        var itens = servem.prefix(limite).map { ItemDaBiblioteca(som: $0, motivoDeNaoCaber: nil) }
        if itens.count < limite, servem.count < escolhidos.count {
            let ids = Set(servem.map(\.recurso.id))
            let fora = escolhidos.filter { !ids.contains($0.id) }.sorted { ($0.nome, $0.id) < ($1.nome, $1.id) }
            itens += fora.prefix(limite - itens.count).map { recurso in
                let esticamento = zip2(contexto.bpm, recurso.bpmOriginal).map { $0 / $1 }
                return ItemDaBiblioteca(som: ResultadoDeSom(recurso: recurso, esticamento: esticamento, transposicao: 0, compatibilidadePorSecao: [:],
                                                            compatibilidadeMedia: nil, compatibilidadeIndisponivel: true, pontuacao: 0),
                                        motivoDeNaoCaber: Self.motivo(recurso, bpm: contexto.bpm))
            }
        }
        return (itens, escolhidos.count)
    }

    /// Os itens de uma lista de IDs, na ordem pedida, para o chat mostrar loops na conversa; os que não existem ficam de fora.
    public func itens(ids: [String], contexto: ContextoDaBiblioteca, indice: IndiceDoCatalogo? = nil) -> [ItemDaBiblioteca] {
        let recursos = PedidasDaConsulta.semRepetir(ids).compactMap { retrato.porID[$0] }
        let servem = Dictionary(RanqueadorDeSons.buscar(contexto.consulta, em: recursos, indice: indice).map { ($0.recurso.id, $0) }) { a, _ in a }
        return recursos.map { recurso in
            if let som = servem[recurso.id] { return ItemDaBiblioteca(som: som, motivoDeNaoCaber: nil) }
            let esticamento = zip2(contexto.bpm, recurso.bpmOriginal).map { $0 / $1 }
            return ItemDaBiblioteca(som: ResultadoDeSom(recurso: recurso, esticamento: esticamento, transposicao: 0, compatibilidadePorSecao: [:],
                                                        compatibilidadeMedia: nil, compatibilidadeIndisponivel: true, pontuacao: 0),
                                    motivoDeNaoCaber: Self.motivo(recurso, bpm: contexto.bpm))
        }
    }

    /// Os valores que os menus de filtro oferecem, em ordem alfabética, com quantos sons cada um tem.
    public func opcoes(_ faceta: TagsDeSom.Faceta, tipo: TipoDeRecurso) -> [(valor: String, quantidade: Int)] {
        var contagem: [String: Int] = [:]
        for recurso in retrato.recursos where recurso.tipo == tipo {
            for valor in Set(TagsDeSom.valores(recurso, faceta)) { contagem[valor, default: 0] += 1 }
        }
        return contagem.map { ($0.key, $0.value) }.sorted { $0.0.localizedStandardCompare($1.0) == .orderedAscending }
    }

    private func passa(_ r: RecursoDeSom, _ f: FiltroDaBiblioteca) -> Bool {
        guard r.tipo == f.tipo else { return false }
        if let papel = f.papel, !r.papeisPermitidos.contains(papel) { return false }
        if let fonte = f.fonte, r.fonte != fonte { return false }
        if let genero = f.genero, !TagsDeSom.valores(r, .genero).contains(genero) { return false }
        if let instrumento = f.instrumento, !TagsDeSom.valores(r, .subcategoria).contains(instrumento) { return false }
        if let pacote = f.pacote, !TagsDeSom.valores(r, .pacote).contains(pacote) { return false }
        return true
    }

    /// Uma palavra da busca casa pelo começo ("bat" acha "batida"), nela mesma ou na tradução para o vocabulário da Apple.
    private static func casa(_ formas: [[String]], _ palavras: [String]) -> Bool {
        formas.contains { forma in forma.allSatisfy { pedida in palavras.contains { $0.hasPrefix(pedida) } } }
    }

    private static func motivo(_ recurso: RecursoDeSom, bpm: Double?) -> String {
        guard let original = recurso.bpmOriginal, original > 0 else { return "O loop não diz o BPM dele." }
        guard let bpm else { return "Sem o BPM do remix ainda: analise a música." }
        let faixa = RanqueadorDeSons.faixaEsticamento
        return "É de \(Int(original.rounded())) BPM: a \(Int(bpm.rounded())) BPM esticaria demais (serve para remixes de "
            + "\(Int((original * faixa.lowerBound).rounded(.up))) a \(Int((original * faixa.upperBound).rounded(.down))) BPM)."
    }
}

private func zip2(_ a: Double?, _ b: Double?) -> (Double, Double)? {
    guard let a, let b, b > 0 else { return nil }
    return (a, b)
}

private extension Double {
    func clamped(_ minimo: Double, _ maximo: Double) -> Double { isFinite ? Swift.min(maximo, Swift.max(minimo, self)) : 0 }
}
