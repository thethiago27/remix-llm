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
/// Substitui a antiga `SessaoDeTimbresDoJob` com injeção automática.
public final class SessaoDeSonsDoJob: @unchecked Sendable {
    public let retrato: RetratoDoCatalogo
    public let trava: TravaDeSons?
    public let preferencia: PreferenciaDeTimbres
    public let indiceDeCatalogo: IndiceDoCatalogo?
    public let projetoSamples: [AudioNativo?]
    public let flagAtiva: Bool
    public let bancoLivre: BancoLivre

    private let lock = NSLock()
    private var cacheLoopsDecodificados: [String: AudioNativo] = [:]
    private var cacheKits: [String: (samples: [AudioNativo?], fontes: [FonteDeTimbre?])] = [:]
    private var renderizadorAtivo: RenderizadorSamplerOffline?
    private var avisosAcumulados: [String] = []

    public init(
        retrato: RetratoDoCatalogo = .vazio,
        trava: TravaDeSons? = nil,
        preferencia: PreferenciaDeTimbres = .automatico,
        indiceDeCatalogo: IndiceDoCatalogo? = nil,
        projetoSamples: [AudioNativo?] = [nil, nil, nil, nil],
        flagAtiva: Bool = true,
        bancoLivre: BancoLivre = BancoLivre()
    ) {
        self.retrato = retrato
        self.trava = trava
        self.preferencia = preferencia
        self.indiceDeCatalogo = indiceDeCatalogo
        self.projetoSamples = projetoSamples
        self.flagAtiva = flagAtiva
        self.bancoLivre = bancoLivre
    }

    /// Linha de log resumida (Requisito 5.4).
    public var linhaDeLog: String {
        guard flagAtiva else {
            return "Catálogo de Sons desligado (sem F-SONS-DO-CATALOGO): usando apenas samples do projeto e síntese C++20."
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

    public func trocasDeTimbre() -> [(instrumento: String, falhou: String, usado: String)] {
        lock.withLock { renderizadorAtivo?.trocasDeTimbre() ?? [] }
    }

    public func limparTrocasDeTimbre() {
        lock.withLock { renderizadorAtivo?.limparTrocasDeTimbre() }
    }

    /// Resolve o plano em loops decodificados, mapa de timbres, kit de bateria e Trava de Sons efetiva.
    /// Sem `flagAtiva`, devolve apenas os samples do projeto, sem loops e sem callback de sampler (Requisito 16.2).
    public func aplicar(
        em base: StemsDoRender,
        plano: Plano,
        analise: Analise,
        detalhes: DetalhesDaAnalise? = nil,
        flags: Set<FlagDoMotor.ID> = []
    ) throws -> (stems: StemsDoRender, trava: TravaDeSons) {
        var saida = base
        var samplesProjeto = base.samples
        while samplesProjeto.count < 4 { samplesProjeto.append(nil) }
        for i in 0..<4 where samplesProjeto[i] == nil && i < projetoSamples.count {
            samplesProjeto[i] = projetoSamples[i]
        }

        guard flagAtiva else {
            saida.samples = Array(samplesProjeto.prefix(4))
            saida.sintetizadorExterno = nil
            saida.loops = []
            return (saida, TravaDeSons(assinaturaCatalogo: "", itens: []))
        }

        var itensTrava: [ItemDaTravaDeSons] = []
        var avisosNovos: [String] = []
        var loopsAusentes: [String] = []

        // 1. Resolve somente os loops citados em `secoes[].loops` (Requisito 16.1).
        let acordes = PerfilHarmonico.acordesPorSecao(
            analise: analise, detalhes: detalhes, flags: flags, transporSemitons: plano.transporSemitons
        )
        let tomEfetivo = PerfilHarmonico.tomEfetivo(tomDoPlano: plano.tom, analise: analise, transporSemitons: plano.transporSemitons)

        var loopsPorID: [String: (recurso: RecursoDeSom, url: URL, papel: PapelDoLoop, shift: Int, sha: String, ganho: Double)] = [:]
        var loopsPorSecao: [String: [String]] = [:]

        for secao in plano.secoes {
            guard !secao.loops.isEmpty else { continue }
            loopsPorSecao[secao.nome] = secao.loops.map(\.id)
            for citado in secao.loops {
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
                        id: itemTrava.id, tipo: .loop, fonte: itemTrava.fonte, fonteID: itemTrava.raizID,
                        raiz: url.deletingLastPathComponent(), caminhoRelativo: itemTrava.caminhoRelativo,
                        nome: itemTrava.nome ?? itemTrava.id, compassos: 4, bpmOriginal: itemTrava.bpmOriginal,
                        papelPadrao: papel, papeisPermitidos: [papel]
                    )
                    loopsPorID[citado.id] = (rec, url, papel, itemTrava.transposicao, shaAtual, itemTrava.ganho)
                } else if let recurso {
                    let papel = citado.papel ?? recurso.papelPadrao ?? .textura
                    var shift = 0
                    if papel.ehTonal, let perfil = PerfilHarmonico.obterOuCalcular(recurso: recurso, indice: indiceDeCatalogo), !perfil.isEmpty {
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
            let compassos = [1, 2, 4, 8].contains(info.recurso.compassos) ? info.recurso.compassos : max(1, min(8, [1, 2, 4, 8].min(by: { abs($0 - info.recurso.compassos) < abs($1 - info.recurso.compassos) }) ?? 4))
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

        // 2. Resolve mapa de timbres (plano ou primeiro candidato do Ranqueador — Requisitos 15.1, 15.2, 13.8).
        var mapaDeTimbres: [String: String] = [:]
        var timbresResolvidos: [String: String] = [:]
        var instrumentosUsados = Set<String>()
        var baixosUsados = Set<String>()
        for sec in plano.secoes {
            for s in sec.sintes { instrumentosUsados.insert(s.instrumento.rawValue) }
            if !sec.baixo.padrao.isEmpty { baixosUsados.insert(sec.baixo.timbre.rawValue) }
        }

        func resolverTimbre(chave: String, explicito: String?) -> String {
            if let travado = trava?.item(id: explicito ?? ""), explicito != "sintese" {
                if let url = localizarArquivo(raizID: travado.raizID, fonte: travado.fonte, caminhoRelativo: travado.caminhoRelativo, recurso: retrato.porID[travado.id]),
                   FileManager.default.fileExists(atPath: url.path) {
                    itensTrava.append(travado)
                    return travado.id
                }
                // Requisito 13.8: timbre ausente cai para o próximo candidato do Ranqueador e loga.
                let substituto = RanqueadorDeSons.candidatosDeTimbre(instrumento: chave, kit: plano.kit, no: retrato)
                    .first { $0.id != travado.id }
                avisosNovos.append("Trava de Sons: timbre '\(travado.id)' ausente para '\(chave)'; usando '\(substituto?.id ?? "sintese")'.")
                if let substituto {
                    itensTrava.append(TravaDeSons.item(de: substituto, bpmPlano: nil))
                    return substituto.id
                }
                return "sintese"
            }
            if explicito == "sintese" { return "sintese" }
            if let id = explicito, let r = retrato.porID[id] {
                itensTrava.append(TravaDeSons.item(de: r, bpmPlano: nil))
                return r.id
            }
            if let primeiro = RanqueadorDeSons.candidatosDeTimbre(instrumento: chave, kit: plano.kit, no: retrato).first {
                itensTrava.append(TravaDeSons.item(de: primeiro, bpmPlano: nil))
                return primeiro.id
            }
            return "sintese"
        }

        for inst in instrumentosUsados.sorted() {
            let res = resolverTimbre(chave: inst, explicito: plano.timbres?.sintes?[inst])
            mapaDeTimbres[inst] = res
            timbresResolvidos["sintes.\(inst)"] = res
        }
        for bx in baixosUsados.sorted() {
            let res = resolverTimbre(chave: bx, explicito: plano.timbres?.baixo?[bx])
            mapaDeTimbres[bx] = res
            timbresResolvidos["baixo.\(bx)"] = res
        }

        // 3. Resolve kit de bateria (precedência do projeto por slot — Requisito 15.6).
        let kitID: String
        if plano.timbres?.bateria == "sintese" {
            kitID = "sintese"
        } else if let exp = plano.timbres?.bateria, retrato.porID[exp]?.tipo == .kit {
            kitID = exp
        } else if let travadoKit = trava?.itens.first(where: { $0.tipo == .kit }) {
            kitID = travadoKit.id
        } else {
            kitID = RanqueadorDeSons.candidatosDeKit(kit: plano.kit, no: retrato).first?.id ?? "sintese"
        }
        timbresResolvidos["bateria"] = kitID

        let kitResolvido = obterOuCarregarKit(id: kitID)
        if let recKit = retrato.porID[kitID], kitID != "sintese" {
            itensTrava.append(TravaDeSons.item(de: recKit, bpmPlano: nil, sha256: ""))
        }

        var samplesMesclados: [AudioNativo?] = []
        var procedenciaBateria: [String: FonteDeTimbre] = [:]
        for (i, slot) in ResolvedorDeTimbres.slotsBateria.enumerated() {
            if let doProjeto = samplesProjeto[i] {
                samplesMesclados.append(doProjeto)
                procedenciaBateria[slot] = .projeto("\(slot).wav")
            } else if i < kitResolvido.samples.count, let doKit = kitResolvido.samples[i] {
                samplesMesclados.append(doKit)
                procedenciaBateria[slot] = kitResolvido.fontes[i] ?? .sintese
            } else {
                samplesMesclados.append(nil)
                procedenciaBateria[slot] = .sintese
            }
        }
        saida.samples = samplesMesclados

        if preferencia.modo != .sintese {
            let renderizador = lock.withLock { () -> RenderizadorSamplerOffline in
                if let existente = renderizadorAtivo {
                    existente.atualizarMapaDeTimbres(mapaDeTimbres)
                    return existente
                }
                let novo = RenderizadorSamplerOffline(retrato: retrato, modo: preferencia.modo, kit: plano.kit, mapaDeTimbres: mapaDeTimbres)
                renderizadorAtivo = novo
                return novo
            }
            renderizador.registrarProcedenciaBateria(procedenciaBateria)
            saida.sintetizadorExterno = renderizador
        } else {
            saida.sintetizadorExterno = nil
        }

        if !avisosNovos.isEmpty {
            lock.withLock { avisosAcumulados.append(contentsOf: avisosNovos) }
        }

        let travaFinal = TravaDeSons(
            assinaturaCatalogo: retrato.assinatura,
            itens: deduplicarItens(itensTrava),
            loopsPorSecao: loopsPorSecao.isEmpty ? nil : loopsPorSecao,
            timbresResolvidos: timbresResolvidos.isEmpty ? nil : timbresResolvidos
        )
        return (saida, travaFinal)
    }

    /// Requisito 13.10: valida se todos os arquivos da trava existem e mantêm o SHA-256 gravado antes de uma Sessão A/B.
    public func validarConsistenciaParaAB(_ trava: TravaDeSons) throws {
        for item in trava.itens where !item.caminhoRelativo.isEmpty && item.tipo == .loop {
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
        guard let audio = ResolvedorDeTimbres.decodificarSample(url, duracaoMaximaS: 32.0, forcarEstereo: true) else {
            return nil
        }
        return lock.withLock {
            cacheLoopsDecodificados[id] = audio
            return audio
        }
    }

    private func obterOuCarregarKit(id: String) -> (samples: [AudioNativo?], fontes: [FonteDeTimbre?]) {
        guard id != "sintese", preferencia.modo != .sintese else {
            return ([nil, nil, nil, nil], [.sintese, .sintese, .sintese, .sintese])
        }
        if let pronto = lock.withLock({ cacheKits[id] }) { return pronto }
        guard let recurso = retrato.porID[id], let slotsMapa = recurso.slotsDeBateria else {
            return ([nil, nil, nil, nil], [.sintese, .sintese, .sintese, .sintese])
        }
        var audios: [AudioNativo?] = []
        var fontes: [FonteDeTimbre?] = []
        let fonteEnum: FonteDeTimbre = recurso.fonte == .logic ? .logic(recurso.nome) : .bancoLivre(recurso.nome)

        for slot in ResolvedorDeTimbres.slotsBateria {
            guard let valor = slotsMapa[slot] else {
                audios.append(nil)
                fontes.append(.sintese)
                continue
            }
            if valor.hasPrefix("gm:") {
                let partes = valor.split(separator: ":")
                if partes.count == 3, let prog = UInt8(partes[1]), let nota = UInt8(partes[2]) {
                    let urlBanco: URL
                    let candidato = recurso.raiz.appendingPathComponent(recurso.caminhoRelativo)
                    var isDir: ObjCBool = false
                    if FileManager.default.fileExists(atPath: candidato.path, isDirectory: &isDir), !isDir.boolValue {
                        urlBanco = candidato
                    } else {
                        urlBanco = recurso.urlCompleta
                    }
                    let gm = NotaPercussaoGM(url: urlBanco, nomeDoBanco: recurso.pacote, program: prog, notaMIDI: nota, rotulo: recurso.nome)
                    audios.append(RenderizadorSamplerOffline.renderizarOneShotPercussao(gm: gm))
                    fontes.append(fonteEnum)
                } else {
                    audios.append(nil)
                    fontes.append(.sintese)
                }
            } else {
                let url = recurso.raiz.appendingPathComponent(valor)
                if let audio = ResolvedorDeTimbres.decodificarSample(url) {
                    audios.append(audio)
                    fontes.append(fonteEnum)
                } else {
                    audios.append(nil)
                    fontes.append(.sintese)
                }
            }
        }
        let pacote = (samples: audios, fontes: fontes)
        return lock.withLock {
            cacheKits[id] = pacote
            return pacote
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
        case .logic:
            raizes = IndiceLogicPro.raizesPadrao(customizada: preferencia.resolverPastaLogicCustomizada())
        case .bancoLivre:
            raizes = [bancoLivre.pastaBase] + bancoLivre.pastasExtrasSoundFonts + (bancoLivre.soundBankFallback.map { [$0.deletingLastPathComponent()] } ?? [])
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
