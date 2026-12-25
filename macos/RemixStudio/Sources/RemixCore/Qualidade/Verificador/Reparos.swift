import Foundation

// Tarefa 33.7 (Componente 12, Algoritmo 10, Requisitos 35.6, 42.3, 42.4 e 42.5): os reparos determinísticos do plano e o laço de verificação.
// Um reparo só edita o plano: nunca cria seção nem muda `bpm`, `fonte` ou o total de compassos, e cada edição é validada antes de valer. Só os
// portões suaves que reprovaram pedem reparo; os que só avisam (limiar "a validar", B1) e os duros não. O laço faz no máximo 2 rodadas (3 renders)
// e só aceita a rodada que reduz estritamente a dívida; um portão duro reprovado no fim vira erro do job.

/// O job termina com este erro quando o render reprova num portão duro; o plano e o relatório vão para o log (Error Scenarios 12 e 18).
public enum ErroDoVerificador: Error, Equatable, Sendable, LocalizedError {
    case portaoDuro(portao: String, secao: Int?, plano: JSONValor, relatorio: RelatorioDoVerificador)

    public var errorDescription: String? {
        switch self {
        case .portaoDuro(let portao, let secao?, _, _): "O render reprovou num portão duro (\(portao), seção \(secao))."
        case .portaoDuro(let portao, nil, _, _): "O render reprovou num portão duro (\(portao))."
        }
    }
}

extension Verificador {
    /// Um passo de volume dos reparos; o volume fica na faixa de `LimitesDoPlano.faixaDoVolume`.
    static let passoDoVolume = 0.1
    /// O plano com um reparo para cada portão suave reprovado que tem reparo na tabela do Componente 12, na ordem do relatório, e as edições em
    /// caminho JSON. Uma edição que deixaria o plano inválido não entra. `nil` quando nenhum portão reprovado tem reparo. `flags` são as do job.
    public func reparar(_ plano: JSONValor, relatorio: RelatorioDoVerificador, analise: Analise, stems: Set<String>?,
                        flags: Set<FlagDoMotor.ID> = [], retrato: RetratoDoCatalogo? = nil,
                        indiceDeCatalogo: IndiceDoCatalogo? = nil, detalhes: DetalhesDaAnalise? = nil) -> (plano: JSONValor, reparos: [ReparoAplicado])? {
        guard case .objeto(var raiz) = plano, case .lista(var secoes)? = raiz["secoes"] else { return nil }
        let ctxSons = (flags.contains(LimitesDoPlano.flagDosSons) && retrato != nil) ? ContextoDeValidacaoDeSons(retrato: retrato!) : nil
        var reparos: [ReparoAplicado] = []
        for portao in relatorio.portoes where portao.tipo == .suave && portao.reprova {
            var candidatas = secoes
            guard let edicao = Self.reparo(portao, &candidatas, raiz: raiz, analise: analise, flags: flags,
                                           retrato: retrato, indiceDeCatalogo: indiceDeCatalogo, detalhes: detalhes) else { continue }
            var candidato = raiz
            candidato["secoes"] = .lista(candidatas)
            guard validarPlano(.objeto(candidato), analise: analise, stems: stems, flags: flags, sons: ctxSons).ok else { continue }
            secoes = candidatas
            reparos.append(ReparoAplicado(portao: portao.id, edicao: edicao))
        }
        guard !reparos.isEmpty else { return nil }
        raiz["secoes"] = .lista(secoes)
        return (.objeto(raiz), reparos)
    }

    /// O reparo de um portão em `secoes`, e a edição dele; `nil` sem reparo (o portão não tem, ou já não há o que mudar).
    private static func reparo(_ portao: PortaoDoVerificador, _ secoes: inout [JSONValor], raiz: ObjetoJSON,
                               analise: Analise, flags: Set<FlagDoMotor.ID>, retrato: RetratoDoCatalogo?,
                               indiceDeCatalogo: IndiceDoCatalogo?, detalhes: DetalhesDaAnalise?) -> String? {
        guard let primeira = portao.secoes.first else { return nil }
        switch portao.id {
        case "V-GRAVE-SOMADO":
            return baixarLoop([.baixo], primeira - 1, &secoes, retrato: retrato)
        case "V-CHOQUE":
            // Requisitos 17.1–17.3: remove o loop tonal de menor compatibilidade da seção.
            return tirarLoopTonalComChoque(primeira - 1, &secoes, raiz: raiz, analise: analise, retrato: retrato,
                                           indiceDeCatalogo: indiceDeCatalogo, detalhes: detalhes)
        case "V-SMR-DA-VOZ": return abrirEspacoParaAVoz(primeira - 1, &secoes, retrato: retrato)
        case "V-BUILD-MAIS-ALTO": return baixarLoop(Set(PapelDoLoop.allCases), primeira - 1, &secoes, retrato: retrato)
        case "V-IMPACTO-DO-DROP":
            return flags.contains(CampoDoFormato2.breque.flag) ? brequeComCauda(primeira - 2, &secoes) : pausaAntesDoDrop(primeira - 2, &secoes)
        default: return nil
        }
    }

    /// Requisitos 17.1 e 17.2: remove o loop tonal (`baixo`, `harmonico`, `textura`) de menor compatibilidade harmônica da seção.
    private static func tirarLoopTonalComChoque(_ i: Int, _ secoes: inout [JSONValor], raiz: ObjetoJSON,
                                                analise: Analise,
                                                retrato: RetratoDoCatalogo?, indiceDeCatalogo: IndiceDoCatalogo?,
                                                detalhes: DetalhesDaAnalise?) -> String? {
        guard var s = secao(i, secoes), case .lista(var loops)? = s["loops"], !loops.isEmpty else { return nil }
        let transpor = raiz["transpor_semitons"]?.comoNumero.map(Int.init) ?? 0
        let tomBase: Tonalidade? = {
            guard let t = raiz["tom"], case .objeto(let to) = t, let ton = classeDaNota(to["tonica"]),
                  case .texto(let m)? = to["modo"], let modo = Modo(rawValue: m) else { return nil }
            return Tonalidade(tonica: ton, modo: modo)
        }()
        let acordes = PerfilHarmonico.acordesPorSecao(analise: analise, detalhes: detalhes, transporSemitons: transpor)
        let tomEfetivo = PerfilHarmonico.tomEfetivo(tomDoPlano: tomBase, analise: analise, transporSemitons: transpor)
        let fonteID: String? = if case .texto(let f)? = s["fonte"], !f.isEmpty { f } else { nil }
        let acs = fonteID.flatMap { acordes[$0] } ?? []

        var pior: (indice: Int, id: String, compat: Double)?
        for (j, item) in loops.enumerated() {
            guard case .objeto(let obj) = item, case .texto(let id)? = obj["id"] else { continue }
            let papelExplicito: PapelDoLoop? = if case .texto(let p)? = obj["papel"] { PapelDoLoop(rawValue: p) } else { nil }
            let recurso = retrato?.porID[id]
            let papel = papelExplicito ?? recurso?.papelPadrao
            guard let papel, papel.ehTonal else { continue }
            let compat: Double
            if let recurso, let perfil = PerfilHarmonico.obterOuCalcular(recurso: recurso, indice: indiceDeCatalogo), !perfil.isEmpty {
                compat = PerfilHarmonico.melhorTransposicao(perfil: perfil, acordesPorSecao: [acs], tomEfetivo: tomEfetivo, papel: papel).compat
            } else {
                compat = 0.0
            }
            if let atual = pior {
                if compat < atual.compat - 1e-12 || (abs(compat - atual.compat) <= 1e-12 && id < atual.id) {
                    pior = (j, id, compat)
                }
            } else {
                pior = (j, id, compat)
            }
        }
        guard let escolhido = pior else { return nil }
        loops.remove(at: escolhido.indice)
        s["loops"] = loops.isEmpty ? .nulo : .lista(loops)
        secoes[i] = .objeto(s)
        return "/secoes/\(i)/loops: -\(escolhido.id)"
    }

    /// Baixa um passo o volume do loop mais alto da seção entre os `papeis` (o papel citado, ou o do catálogo), até o mínimo da faixa. Serve ao
    /// grave somado (o loop de baixo), à voz sem espaço (os harmônicos e as texturas) e ao build mais alto que o drop (qualquer loop).
    private static func baixarLoop(_ papeis: Set<PapelDoLoop>, _ i: Int, _ secoes: inout [JSONValor], retrato: RetratoDoCatalogo?) -> String? {
        guard var s = secao(i, secoes), case .lista(var loops)? = s["loops"] else { return nil }
        let candidatos = loops.enumerated().compactMap { j, item -> (indice: Int, volume: Double)? in
            guard case .objeto(let o) = item, case .texto(let id)? = o["id"] else { return nil }
            let citado: PapelDoLoop? = if case .texto(let p)? = o["papel"] { PapelDoLoop(rawValue: p) } else { nil }
            guard papeis.contains(citado ?? retrato?.porID[id]?.papelPadrao ?? .textura) else { return nil }
            return (j, o["volume"]?.comoNumero ?? 1)
        }
        guard let alvo = candidatos.max(by: { $0.volume < $1.volume }), case .objeto(var loop) = loops[alvo.indice],
              let novo = umPassoAbaixo(alvo.volume) else { return nil }
        loop["volume"] = .real(novo)
        loops[alvo.indice] = .objeto(loop)
        s["loops"] = .lista(loops)
        secoes[i] = .objeto(s)
        return "/secoes/\(i)/loops/\(alvo.indice)/volume: \(reprDoValor(alvo.volume)) -> \(reprDoValor(novo))"
    }

    /// SMR da voz baixo: tira `harmonia_original` da seção, ou baixa um passo o volume do loop harmônico ou de textura mais alto.
    private static func abrirEspacoParaAVoz(_ i: Int, _ secoes: inout [JSONValor], retrato: RetratoDoCatalogo?) -> String? {
        guard var s = secao(i, secoes) else { return nil }
        if s["harmonia_original"]?.ehVerdadeiro == true {
            s["harmonia_original"] = .booleano(false)
            secoes[i] = .objeto(s)
            return "/secoes/\(i)/harmonia_original: true -> false"
        }
        return baixarLoop([.harmonico, .textura], i, &secoes, retrato: retrato)
    }

    /// Impacto do drop baixo: garante `pausa_antes_do_drop` no build anterior (no formato 2, a 34.12 passa a usar o `breque`).
    private static func pausaAntesDoDrop(_ i: Int, _ secoes: inout [JSONValor]) -> String? {
        guard var s = secao(i, secoes) else { return nil }
        var fx: [JSONValor] = []
        if case .lista(let lista)? = s["fx"] { fx = lista }
        guard !fx.contains(.texto("pausa_antes_do_drop")) else { return nil }
        fx.append(.texto("pausa_antes_do_drop"))
        s["fx"] = .lista(fx)
        secoes[i] = .objeto(s)
        return "/secoes/\(i)/fx: +pausa_antes_do_drop"
    }

    /// Impacto do drop baixo, com a F-BREQUE-COM-CAUDA no job (tarefa 34.12): o build ganha `breque` de 1 tempo com cauda, no lugar da pausa. `nil`
    /// quando o build já tem breque ou `pausa_antes_do_drop`, que com a flag já tem a cauda.
    private static func brequeComCauda(_ i: Int, _ secoes: inout [JSONValor]) -> String? {
        guard var s = secao(i, secoes) else { return nil }
        if let atual = s["breque"], atual != .nulo { return nil }
        if case .lista(let fx)? = s["fx"], fx.contains(.texto("pausa_antes_do_drop")) { return nil }
        let novo = JSONValor.objeto(ObjetoJSON([("tempos", .inteiro(1)), ("cauda", .booleano(true))]))
        s["breque"] = novo
        secoes[i] = .objeto(s)
        return "/secoes/\(i)/breque: ausente -> \(EscritorJSON.escrever(novo, indentacao: nil))"
    }

    private static func secao(_ i: Int, _ secoes: [JSONValor]) -> ObjetoJSON? {
        guard secoes.indices.contains(i), case .objeto(let s) = secoes[i] else { return nil }
        return s
    }

    /// O volume um passo abaixo, até o mínimo da faixa, sem o ruído do float (1,2 − 0,1 dá 1,1); `nil` se já está no mínimo.
    private static func umPassoAbaixo(_ volume: Double) -> Double? {
        let novo = max(LimitesDoPlano.faixaDoVolume.minimo, ((volume - passoDoVolume) * 1000).rounded() / 1000)
        return novo < volume ? novo : nil
    }
}

/// Algoritmo 10: o laço de verificação com reparo, genérico no render (`R`) para os testes rodarem com renders simulados.
public enum LacoDeVerificacao {
    public static let rodadasMaximas = 2

    /// Uma rodada aceita: o plano reparado, o render dele, o relatório e os reparos. Cada uma vira uma versão "reparo" do plano.
    public struct Rodada<R> {
        public let plano: JSONValor
        public let render: R
        public let relatorio: RelatorioDoVerificador
        public let reparos: [ReparoAplicado]
    }

    public struct Resultado<R> {
        /// O plano original ou o da última rodada aceita, e o render e o relatório dele (com as rodadas tentadas e os reparos aceitos).
        public let plano: JSONValor
        public let render: R
        public let relatorio: RelatorioDoVerificador
        public let aceitas: [Rodada<R>]
    }

    /// Repara e renderiza de novo enquanto algum portão suave reprova, nenhum duro reprovou e há rodada; a rodada que não reduz a dívida é
    /// descartada e encerra o laço. `plano` é o plano válido do `render`, e `relatorio` o verificador dele. Um portão duro reprovado no render
    /// que fica é `ErroDoVerificador.portaoDuro`.
    public static func executar<R>(plano: JSONValor, render: R, relatorio: RelatorioDoVerificador, analise: Analise, stems: Set<String>?,
                                   flags: Set<FlagDoMotor.ID> = [], retrato: RetratoDoCatalogo? = nil,
                                   indiceDeCatalogo: IndiceDoCatalogo? = nil, detalhes: DetalhesDaAnalise? = nil,
                                   trava: TravaDeSons? = nil,
                                   renderizar: (JSONValor) async throws -> R,
                                   verificar: (JSONValor, R) throws -> RelatorioDoVerificador) async throws -> Resultado<R> {
        let ctxSons = (flags.contains(LimitesDoPlano.flagDosSons) && retrato != nil) ? ContextoDeValidacaoDeSons(retrato: retrato!, trava: trava) : nil
        var atual = (plano: plano, render: render, relatorio: relatorio)
        var aceitas: [Rodada<R>] = []
        var rodadas = 0
        let verificador = Verificador()
        while !atual.relatorio.aprovado, !atual.relatorio.temPortaoDuroReprovado, rodadas < rodadasMaximas {
            try Task.checkCancellation()
            guard let (novo, reparos) = verificador.reparar(atual.plano, relatorio: atual.relatorio, analise: analise, stems: stems, flags: flags,
                                                            retrato: retrato, indiceDeCatalogo: indiceDeCatalogo, detalhes: detalhes),
                  validarPlano(novo, analise: analise, stems: stems, flags: flags, sons: ctxSons).ok else { break }
            let novoRender = try await renderizar(novo)
            let novoRelatorio = try verificar(novo, novoRender)
            rodadas += 1
            guard novoRelatorio.divida < atual.relatorio.divida else { break }
            atual = (novo, novoRender, novoRelatorio)
            aceitas.append(Rodada(plano: novo, render: novoRender, relatorio: novoRelatorio, reparos: reparos))
        }
        var final = atual.relatorio
        final.rodadasDeReparo = rodadas
        final.reparosAplicados = aceitas.flatMap(\.reparos)
        if let duro = final.primeiroPortaoDuroReprovado {
            throw ErroDoVerificador.portaoDuro(portao: duro.id, secao: duro.secoes.first, plano: atual.plano, relatorio: final)
        }
        return Resultado(plano: atual.plano, render: atual.render, relatorio: final, aceitas: aceitas)
    }
}
