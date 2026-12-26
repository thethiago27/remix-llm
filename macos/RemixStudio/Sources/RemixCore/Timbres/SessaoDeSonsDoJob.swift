import Foundation

/// Erros bloqueantes da Trava de Sons (Requisitos 13.6 e 13.10).
public enum ErroDeTravaDeSons: Error, Equatable, Sendable, LocalizedError {
    case loopAusente(ids: [String])
    case abInconsistente(motivo: String)

    public var errorDescription: String? {
        switch self {
        case .loopAusente(let ids):
            "Os loops da Trava de Sons não foram encontrados no disco: \(ids.joined(separator: ", ")). Gere um plano novo ou reinstale o pacote."
        case .abInconsistente(let motivo):
            "Sessão A/B recusada pela Trava de Sons: \(motivo)"
        }
    }
}

/// Sessão de Sons imutável durante um job do `Pipeline` (Requisitos 5.1, 5.2, 13.1–13.8, 15.1–15.6, 16.1–16.2).
public final class SessaoDeSonsDoJob: @unchecked Sendable {
    public let retrato: RetratoDoCatalogo
    public let trava: TravaDeSons?
    public let preferencia: PreferenciaDeSons
    public let indiceDeCatalogo: IndiceDoCatalogo?
    public let flagAtiva: Bool

    private let lock = NSLock()
    private var cacheLoopsDecodificados: [String: AudioNativo] = [:]
    private var avisosAcumulados: [String] = []

    public init(
        retrato: RetratoDoCatalogo = .vazio,
        trava: TravaDeSons? = nil,
        preferencia: PreferenciaDeSons = .padrao,
        indiceDeCatalogo: IndiceDoCatalogo? = nil,
        flagAtiva: Bool = true
    ) {
        self.retrato = retrato
        self.trava = trava
        self.preferencia = preferencia
        self.indiceDeCatalogo = indiceDeCatalogo
        self.flagAtiva = flagAtiva
    }

    /// Linha de log resumida (Requisito 5.4).
    public var linhaDeLog: String {
        guard flagAtiva else {
            return "Catálogo de Sons desligado (sem F-SONS-DO-CATALOGO): o remix usa só a voz e os stems da original."
        }
        let fontes = FonteDeSons.allCases
            .compactMap { f in retrato.contagemPorFonte[f].map { "\(f.rawValue)=\($0)" } }
            .joined(separator: ", ")
        let tipos = TipoDeRecurso.allCases
            .compactMap { t in retrato.contagemPorTipo[t].map { "\(t.rawValue)=\($0)" } }
            .joined(separator: ", ")
        let sig = retrato.assinatura.prefix(12)
        return "Catálogo de Sons: assinatura \(sig), \(retrato.recursos.count) recurso(s) [\(fontes.isEmpty ? "nenhum" : fontes)] [\(tipos.isEmpty ? "nenhum" : tipos)]."
    }

    public func avisos() -> [String] {
        lock.withLock { avisosAcumulados }
    }

    /// Resolve o plano em loops decodificados e Trava de Sons efetiva.
    /// Sem `flagAtiva`, devolve os stems sem loops (Requisito 16.2).
    public func aplicar(
        em base: StemsDoRender,
        plano: Plano,
        analise: Analise,
        detalhes: DetalhesDaAnalise? = nil
    ) throws -> (stems: StemsDoRender, trava: TravaDeSons) {
        var saida = base
        guard flagAtiva else {
            saida.loops = []
            return (saida, TravaDeSons(assinaturaCatalogo: "", itens: []))
        }

        var itensTrava: [ItemDaTravaDeSons] = []
        var avisosNovos: [String] = []
        var loopsAusentes: [String] = []

        // Resolve somente os sons citados em `secoes[].loops` (Requisito 16.1) e `secoes[].batidas`.
        let acordes = PerfilHarmonico.acordesPorSecao(
            analise: analise, detalhes: detalhes, transporSemitons: plano.transporSemitons
        )
        let tomEfetivo = PerfilHarmonico.tomEfetivo(tomDoPlano: plano.tom, analise: analise, transporSemitons: plano.transporSemitons)

        var loopsPorID: [String: (recurso: RecursoDeSom, url: URL, papel: PapelDoLoop, shift: Int, sha: String, ganho: Double)] = [:]
        var loopsPorSecao: [String: [String]] = [:]

        for secao in plano.secoes {
            let citados = secao.sonsCitados
            guard !citados.isEmpty else { continue }
            loopsPorSecao[secao.nome] = citados.map(\.id)
            for citado in citados {
                if loopsPorID[citado.id] != nil { continue }
                let itemTrava = trava?.item(id: citado.id)
                let recurso = retrato.porID[citado.id]

                // Requisito 13.4: resolve pela Trava antes do Retrato.
                if let itemTrava {
                    guard let url = localizarArquivo(raizID: itemTrava.raizID, fonte: itemTrava.fonte, caminhoRelativo: itemTrava.caminhoRelativo, recurso: recurso),
                          FileManager.default.fileExists(atPath: url.path) else {
                        loopsAusentes.append(citado.id)
                        continue
                    }
                    let shaAtual = TravaDeSons.sha256DoArquivo(url) ?? ""
                    if !itemTrava.sha256.isEmpty && shaAtual != itemTrava.sha256 {
                        avisosNovos.append("Trava de Sons: o arquivo do loop '\(citado.id)' mudou (SHA-256 diferente do gravado); seguindo com o arquivo atual.")
                    }
                    let papel = citado.papel ?? itemTrava.papel ?? recurso?.papelPadrao ?? .textura
                    let rec = recurso ?? RecursoDeSom(
                        id: itemTrava.id, tipo: itemTrava.tipo, fonte: itemTrava.fonte, fonteID: itemTrava.raizID,
                        raiz: url.deletingLastPathComponent(), caminhoRelativo: itemTrava.caminhoRelativo,
                        nome: itemTrava.nome ?? itemTrava.id, compassos: 4, bpmOriginal: itemTrava.bpmOriginal,
                        papelPadrao: papel, papeisPermitidos: [papel]
                    )
                    loopsPorID[citado.id] = (rec, url, papel, itemTrava.transposicao, shaAtual, itemTrava.ganho)
                } else if let recurso {
                    let papel = citado.papel ?? recurso.papelPadrao ?? .textura
                    var shift = 0
                    if recurso.tipo == .loop, papel.ehTonal, let perfil = PerfilHarmonico.obterOuCalcular(recurso: recurso, indice: indiceDeCatalogo), !perfil.isEmpty {
                        let acs = analise.secao(secao.fonte).flatMap { acordes[$0.id] } ?? []
                        shift = PerfilHarmonico.melhorTransposicao(perfil: perfil, acordesPorSecao: [acs], tomEfetivo: tomEfetivo, papel: papel).shift
                    }
                    let url = recurso.urlCompleta
                    let sha = TravaDeSons.sha256DoArquivo(url) ?? ""
                    let ganho = Double(powf(10.0, recurso.ganhoCalibracaoDB / 20.0))
                    loopsPorID[citado.id] = (recurso, url, papel, shift, sha, ganho)
                } else {
                    loopsAusentes.append(citado.id)
                }
            }
        }

        // Requisito 13.6: loop da Trava ausente falha o job antes do render.
        if !loopsAusentes.isEmpty {
            throw ErroDeTravaDeSons.loopAusente(ids: loopsAusentes.sorted())
        }

        var loopsMotor: [LoopDoCatalogoDoRender] = []
        for id in loopsPorID.keys.sorted() {
            guard let info = loopsPorID[id] else { continue }
            guard let audio = decodificarLoopEmCache(id: id, url: info.url) else {
                avisosNovos.append("Loop '\(id)' não pôde ser decodificado; ignorado no render.")
                continue
            }
            // a batida toca uma vez: 0 compassos na tabela do motor
            let compassos = info.recurso.tipo == .batida ? 0 : [1, 2, 4, 8].contains(info.recurso.compassos) ? info.recurso.compassos : max(1, min(8, [1, 2, 4, 8].min(by: { abs($0 - info.recurso.compassos) < abs($1 - info.recurso.compassos) }) ?? 4))
            loopsMotor.append(LoopDoCatalogoDoRender(
                id: id, audio: audio, compassos: compassos,
                semitons: Double(max(-12, min(12, info.shift))),
                ganho: max(0.001, info.ganho),
                papel: info.papel
            ))
            itensTrava.append(TravaDeSons.item(
                de: info.recurso, bpmPlano: plano.bpm, transposicao: info.shift,
                ganho: info.ganho, papel: info.papel, sha256: info.sha
            ))
        }
        saida.loops = loopsMotor

        if !avisosNovos.isEmpty {
            lock.withLock { avisosAcumulados.append(contentsOf: avisosNovos) }
        }

        let travaFinal = TravaDeSons(
            assinaturaCatalogo: retrato.assinatura,
            itens: deduplicarItens(itensTrava),
            loopsPorSecao: loopsPorSecao.isEmpty ? nil : loopsPorSecao
        )
        return (saida, travaFinal)
    }

    /// Requisito 13.10: valida se todos os arquivos da trava existem e mantêm o SHA-256 gravado antes de uma Sessão A/B.
    public func validarConsistenciaParaAB(_ trava: TravaDeSons) throws {
        for item in trava.itens where !item.caminhoRelativo.isEmpty {
            let recurso = retrato.porID[item.id]
            guard let url = localizarArquivo(raizID: item.raizID, fonte: item.fonte, caminhoRelativo: item.caminhoRelativo, recurso: recurso),
                  FileManager.default.fileExists(atPath: url.path) else {
                throw ErroDeTravaDeSons.abInconsistente(motivo: "arquivo ausente para '\(item.id)' (\(item.caminhoRelativo)).")
            }
            if !item.sha256.isEmpty {
                let atual = TravaDeSons.sha256DoArquivo(url) ?? ""
                if atual != item.sha256 {
                    throw ErroDeTravaDeSons.abInconsistente(motivo: "SHA-256 alterado para '\(item.id)' (\(item.caminhoRelativo)).")
                }
            }
        }
    }

    // MARK: Auxiliares

    private func decodificarLoopEmCache(id: String, url: URL) -> AudioNativo? {
        if let cached = lock.withLock({ cacheLoopsDecodificados[id] }) { return cached }
        let decodificado = url.pathExtension.lowercased() == "patch"
            ? LeitorDePatch.decodificar(patch: url)
            : DecodificadorDeLoops.decodificar(url, duracaoMaximaS: 32.0, forcarEstereo: true)
        guard let audio = decodificado else {
            return nil
        }
        return lock.withLock {
            cacheLoopsDecodificados[id] = audio
            return audio
        }
    }

    private func localizarArquivo(raizID: String, fonte: FonteDeSons, caminhoRelativo: String, recurso: RecursoDeSom?) -> URL? {
        if let recurso {
            let direto = recurso.raiz.appendingPathComponent(caminhoRelativo)
            if FileManager.default.fileExists(atPath: direto.path) { return direto }
            if FileManager.default.fileExists(atPath: recurso.urlCompleta.path) { return recurso.urlCompleta }
        }
        let fm = FileManager.default
        let raizes: [URL]
        switch fonte {
        case .appleLoops:
            raizes = IndiceAppleLoops.raizesPadrao(customizada: preferencia.resolverPastaLogicCustomizada())
        case .patchesDoLogic:
            raizes = FontesDeSons.raizesDePatches(customizada: preferencia.resolverPastaLogicCustomizada())
        case .pastaDoUsuario:
            raizes = preferencia.pastasDoUsuario
                .map { URL(fileURLWithPath: $0, isDirectory: true) }
                .filter { FormadorDeID.fonteIDUsuario(pasta: $0) == raizID }
        }
        for r in raizes {
            let candidato = r.appendingPathComponent(caminhoRelativo)
            if fm.fileExists(atPath: candidato.path) { return candidato }
        }
        return nil
    }

    private func deduplicarItens(_ itens: [ItemDaTravaDeSons]) -> [ItemDaTravaDeSons] {
        var vistos = Set<String>()
        var out: [ItemDaTravaDeSons] = []
        for item in itens {
            let chave = "\(item.id)|\(item.papel?.rawValue ?? "")"
            if vistos.insert(chave).inserted { out.append(item) }
        }
        return out
    }
}
