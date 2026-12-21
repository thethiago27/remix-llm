import Foundation

// Catálogo de Sons (Requisitos 8.1–8.14, 11.1–11.5, 19.1):
// declaração, validação de argumentos, execução e resposta de `buscar_sons`, mais a Ficha de Sons determinística.

extension FerramentasV2 {
    static let tiposDeBuscaDeSons = ["loop", "instrumento", "kit"]
    static let formatosDeBuscaDeSons = ["conciso", "detalhado"]
    /// Máximo de resultados por busca (Requisito 8.3 emendado pelo 21).
    static let limiteDeResultadosDeSons = 12
    /// Máximo de tags pedidas numa busca e de caracteres de cada uma (Requisito 21.1).
    static let limiteDeTagsDeSons = 8
    static let tamanhoMaximoDaTag = 40

    /// Declaração JSON da ferramenta `buscar_sons` (só incluída quando `F-SONS-DO-CATALOGO` está ligada e o Retrato não é vazio).
    static func declaracaoDeBuscarSons(analise: Analise) -> DeclaracaoDeFerramenta {
        let papeis = PapelDoLoop.allCases.map(\.rawValue)
        let idsSecoes = analise.secoes.map(\.id)
        return DeclaracaoDeFerramenta(
            nome: Self.buscarSons,
            descricao: "Busca sons no Catálogo de Sons local (loops, instrumentos e kits) com esticamento, transposição e compatibilidade harmônica por seção. "
                + "Só tipo, papel, instrumento e o esticamento de 0,8 a 1,25 filtram; tags e consulta só reordenam e nunca tiram resultados. "
                + "Cada resultado traz as tags dele e o que casou; a resposta traz candidatos, tags_disponiveis (as tags mais comuns entre os candidatos, "
                + "com a contagem) e nao_encontradas. Devolve só metadados (nunca caminhos ou áudio).",
            parametros: Self.parametros([
                ("tipo", ["type": "string", "enum": .textos(Self.tiposDeBuscaDeSons), "description": "Opcional: loop, instrumento ou kit (padrão loop)."]),
                ("papel", ["type": "string", "enum": .textos(papeis), "description": "Opcional (para loops): percussao, bateria, baixo, harmonico ou textura."]),
                ("instrumento", ["type": "string", "description": "Opcional (para instrumento): piano, orgao, guitarra, pad, sino, stab, lead, pluck, baixo_eletrico, slap, etc."]),
                ("tags", ["type": "array", "items": ["type": "string"],
                          "description": .texto("Opcional: até \(Self.limiteDeTagsDeSons) tags para priorizar, combinadas à vontade. São os metadados da Apple: "
                              + "gênero (House, Funk, Hip Hop…), categoria (Drums, Percussion, Bass, Keyboards…), subcategoria (Shaker, Hi-hat, Synthesizer…), "
                              + "pacote e descritores (Dark/Cheerful, Intense/Relaxed, Clean/Distorted, Dry/Processed, Acoustic/Electric, Grooving/Arrhythmic, "
                              + "Melodic/Dissonant, Single/Ensemble, Part/Fill; Fill é virada curta). Veja as que existem em tags_disponiveis. Português comum "
                              + "é traduzido (escuro, seco, chimbal).")]),
                ("consulta", ["type": "string", "description": "Opcional: palavras livres (até 120 caracteres) procuradas no nome e nas tags; só reordenam, nunca tiram resultados."]),
                ("secoes", ["type": "array", "items": ["type": "string", "enum": .textos(idsSecoes)],
                            "description": "Opcional: ids das seções da original para calcular compatibilidade harmônica."]),
                ("bpm_alvo", ["type": "number", "description": "Opcional: BPM alvo (padrão: BPM do último plano registrado ou da original)."]),
                ("ids", ["type": "array", "items": ["type": "string"],
                         "description": "Opcional: até 8 IDs do Recurso para consultar em formato detalhado na ordem pedida."]),
                ("limite", ["type": "integer", "minimum": 1, "maximum": .inteiro(Int64(Self.limiteDeResultadosDeSons)),
                            "description": .texto("Opcional: máximo de resultados (1 a \(Self.limiteDeResultadosDeSons); padrão 5).")]),
                ("formato", ["type": "string", "enum": .textos(Self.formatosDeBuscaDeSons), "description": "Opcional: conciso (padrão) ou detalhado."]),
            ], requeridos: [])
        )
    }

    // MARK: Execução de buscar_sons

    func buscarSonsDaFerramenta(_ argumentos: JSONValor, _ contexto: ContextoDaSessaoV2,
                                estado: EstadoDaSessaoV2, orcamento: inout ConsumoDoOrcamento) -> ResultadoDeFerramenta {
        guard contexto.flags.contains(LimitesDoPlano.flagDosSons), let retrato = contexto.retrato, !retrato.recursos.isEmpty else {
            return .recusa(Self.mensagemDeFerramentaDesconhecida(Self.buscarSons, disponiveis: nomesDisponiveis(estado)))
        }

        let formatoUso = "buscar_sons(tipo?: loop|instrumento|kit, papel?: percussao|bateria|baixo|harmonico|textura, instrumento?: texto, "
            + "tags?: [<=\(Self.limiteDeTagsDeSons) textos<=\(Self.tamanhoMaximoDaTag)], consulta?: texto<=120, secoes?: [ids], bpm_alvo?: numero>0, "
            + "ids?: [<=8 ids], limite?: 1..\(Self.limiteDeResultadosDeSons), formato?: conciso|detalhado)"
        let chaves = ["tipo", "papel", "instrumento", "tags", "consulta", "secoes", "bpm_alvo", "ids", "limite", "formato"]
        let args: Argumentos
        switch Argumentos.ler(argumentos, ferramenta: Self.buscarSons, chaves: chaves, formato: formatoUso) {
        case .failure(let m): return .recusa(m.texto)
        case .success(let a): args = a
        }

        // Valida `tipo` (padrão: loop).
        let tipoConsulta: String
        switch args.objeto["tipo"] {
        case nil, .nulo?: tipoConsulta = "loop"
        case .texto(let t)? where Self.tiposDeBuscaDeSons.contains(t): tipoConsulta = t
        default: return .recusa(args.recusa("'tipo' é um de \(Self.tiposDeBuscaDeSons.joined(separator: ", ")).").texto)
        }
        let tiposFiltro: Set<TipoDeRecurso> = switch tipoConsulta {
        case "instrumento": [.inst, .gm]
        case "kit": [.kit]
        default: [.loop]
        }

        // Valida `papel`.
        let papel: PapelDoLoop?
        switch args.objeto["papel"] {
        case nil, .nulo?: papel = nil
        case .texto(let t)?:
            guard let p = PapelDoLoop(rawValue: t) else {
                let aceitos = PapelDoLoop.allCases.map(\.rawValue).joined(separator: ", ")
                return .recusa(args.recusa("'papel' é um de \(aceitos).").texto)
            }
            papel = p
        default: return .recusa(args.recusa("'papel' deve ser um texto.").texto)
        }

        // Valida `instrumento`.
        let instrumento: String?
        switch args.objeto["instrumento"] {
        case nil, .nulo?: instrumento = nil
        case .texto(let t)?:
            let limpo = t.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !limpo.isEmpty, limpo.count <= 60 else {
                return .recusa(args.recusa("'instrumento' deve ser um texto não vazio (até 60 caracteres).").texto)
            }
            instrumento = limpo
        default: return .recusa(args.recusa("'instrumento' deve ser um texto.").texto)
        }

        // Valida `tags` (Requisito 21.1): até 8 textos de 1 a 40 caracteres; lista vazia é o mesmo que nenhuma.
        var tagsPedidas: [String] = []
        let recusaDasTags = "'tags' é uma lista de até \(Self.limiteDeTagsDeSons) textos de 1 a \(Self.tamanhoMaximoDaTag) caracteres (ex.: [\"Dark\", \"House\"])."
        switch args.objeto["tags"] {
        case nil, .nulo?: break
        case .lista(let itens)?:
            guard itens.count <= Self.limiteDeTagsDeSons else { return .recusa(args.recusa(recusaDasTags).texto) }
            for item in itens {
                guard case .texto(let t) = item else { return .recusa(args.recusa(recusaDasTags).texto) }
                let limpa = t.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !limpa.isEmpty, limpa.count <= Self.tamanhoMaximoDaTag else { return .recusa(args.recusa(recusaDasTags).texto) }
                tagsPedidas.append(limpa)
            }
        default: return .recusa(args.recusa(recusaDasTags).texto)
        }

        // Valida `consulta` (até 120 caracteres).
        let termosConsulta: [String]
        switch args.objeto["consulta"] {
        case nil, .nulo?: termosConsulta = []
        case .texto(let t)?:
            guard t.count <= 120 else {
                return .recusa(args.recusa("'consulta' aceita no máximo 120 caracteres.").texto)
            }
            termosConsulta = t.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        default: return .recusa(args.recusa("'consulta' deve ser um texto.").texto)
        }

        // Valida `secoes`.
        var secoesPedidas: [Secao] = []
        if let bruto = args.objeto["secoes"], bruto != .nulo {
            let validos = contexto.analise.secoes.map(\.id).joined(separator: ", ")
            guard case .lista(let itens) = bruto else {
                return .recusa(args.recusa("'secoes' é uma lista de ids da original (\(validos)).").texto)
            }
            for item in itens {
                guard case .texto(let id) = item, let sec = contexto.analise.secao(id) else {
                    return .recusa(args.recusa("a seção \(item.textoDoValor) não existe; as seções da original são \(validos).").texto)
                }
                if !secoesPedidas.contains(where: { $0.id == sec.id }) {
                    secoesPedidas.append(sec)
                }
            }
        }

        // Valida `bpm_alvo` (8.5, 8.6).
        let bpmAlvo: Double
        let bpmAlvoDe: String
        switch args.objeto["bpm_alvo"] {
        case nil, .nulo?:
            if let ultimo = estado.registros.last?.plano.campo("bpm")?.comoNumero, ultimo.isFinite, ultimo > 0 {
                bpmAlvo = ultimo
                bpmAlvoDe = "plano"
            } else {
                bpmAlvo = contexto.analise.bpm
                bpmAlvoDe = "original"
            }
        case .inteiro(let i)? where i > 0:
            bpmAlvo = Double(i)
            bpmAlvoDe = "argumento"
        case .real(let x)? where x.isFinite && x > 0:
            bpmAlvo = x
            bpmAlvoDe = "argumento"
        default:
            return .recusa(args.recusa("'bpm_alvo' deve ser um número positivo.").texto)
        }

        // Valida `ids` (até 8 IDs).
        var idsPedidos: [String]?
        if let bruto = args.objeto["ids"], bruto != .nulo {
            guard case .lista(let itens) = bruto, itens.count <= 8 else {
                return .recusa(args.recusa("'ids' é uma lista com no máximo 8 IDs em texto.").texto)
            }
            var lista: [String] = []
            for item in itens {
                guard case .texto(let id) = item, !id.isEmpty else {
                    return .recusa(args.recusa("'ids' aceita apenas textos não vazios.").texto)
                }
                lista.append(id)
            }
            idsPedidos = lista
        }

        // Valida `limite` (1..12, padrão 5).
        let limite: Int
        switch args.objeto["limite"] {
        case nil, .nulo?: limite = 5
        case .inteiro(let n)? where n >= 1 && n <= Int64(Self.limiteDeResultadosDeSons): limite = Int(n)
        default: return .recusa(args.recusa("'limite' é um inteiro entre 1 e \(Self.limiteDeResultadosDeSons).").texto)
        }

        // Valida `formato` (`conciso` | `detalhado`, padrão `conciso`).
        let formatoResp: String
        switch args.objeto["formato"] {
        case nil, .nulo?: formatoResp = "conciso"
        case .texto(let f)? where Self.formatosDeBuscaDeSons.contains(f): formatoResp = f
        default: return .recusa(args.recusa("'formato' é 'conciso' ou 'detalhado'.").texto)
        }

        // Orçamento de buscas (8.12, 8.13).
        guard orcamento.contar(.buscaDeSons) else {
            return .recusa(orcamento.motivoDaRecusa(.buscaDeSons))
        }

        let planoAtual = estado.registros.last?.plano
        let transporPlano = planoAtual?.campo("transpor_semitons")?.comoNumero.map(Int.init) ?? 0
        let tomBase: Tonalidade? = {
            guard let t = planoAtual?.campo("tom"), case .objeto(let to) = t,
                  let ton = classeDaNota(to["tonica"]),
                  case .texto(let m)? = to["modo"], let modo = Modo(rawValue: m) else { return nil }
            return Tonalidade(tonica: ton, modo: modo)
        }()
        let kitAtual: Kit = planoAtual?.campo("kit").flatMap {
            if case .texto(let k) = $0 { Kit(rawValue: k) } else { nil }
        } ?? .house
        let acordes = transporPlano == 0
            ? contexto.acordesTranspostos
            : PerfilHarmonico.acordesPorSecao(analise: contexto.analise, detalhes: contexto.detalhes, flags: contexto.flags, transporSemitons: transporPlano)
        let tomEfetivo = PerfilHarmonico.tomEfetivo(tomDoPlano: tomBase, analise: contexto.analise, transporSemitons: transporPlano)

        // Modo `ids` (8.9, 8.10): devolve na ordem pedida em formato detalhado, sem outros filtros.
        if let idsPedidos {
            var encontrados: [JSONValor] = []
            var naoEncontrados: [JSONValor] = []
            for id in idsPedidos {
                if let r = retrato.porID[id] {
                    let est = r.tipo == .loop ? r.bpmOriginal.map { bpmAlvo / $0 } : nil
                    var compat: [String: Double] = [:]
                    var shift = 0
                    var indisp = false
                    if r.tipo == .loop && !secoesPedidas.isEmpty && (r.papelPadrao?.ehTonal ?? false) {
                        if let perfil = PerfilHarmonico.obterOuCalcular(recurso: r, indice: contexto.indiceDeCatalogo), !perfil.isEmpty {
                            let listas = secoesPedidas.map { acordes[$0.id] ?? [] }
                            let m = PerfilHarmonico.melhorTransposicao(perfil: perfil, acordesPorSecao: listas, tomEfetivo: tomEfetivo, papel: r.papelPadrao ?? .harmonico)
                            shift = m.shift
                            let pT = PerfilHarmonico.transporPerfil(perfil, semitons: shift)
                            for s in secoesPedidas {
                                compat[s.id] = PerfilHarmonico.compatibilidade(perfil: pT, acordesPorCompasso: acordes[s.id] ?? [], tomEfetivo: tomEfetivo)
                            }
                        } else {
                            indisp = true
                        }
                    }
                    let item = ResultadoDeSom(recurso: r, esticamento: est, transposicao: shift, compatibilidadePorSecao: compat,
                                              compatibilidadeMedia: nil, compatibilidadeIndisponivel: indisp, pontuacao: 0)
                    encontrados.append(Self.resultadoDeSomJSON(item, detalhado: true, secoes: secoesPedidas))
                } else {
                    let tipoSug = Self.inferirTipoDoID(id)
                    let parecidos = CatalogoDeSons.sugerirSimilares(para: id, tipo: tipoSug, em: retrato, limite: 3)
                    naoEncontrados.append(.objeto(ObjetoJSON([
                        ("id", .texto(id)),
                        ("erro", .texto("ID não encontrado no catálogo.")),
                        ("parecidos", .textos(parecidos)),
                    ])))
                }
            }
            var pares: [(String, JSONValor)] = [
                ("bpm_alvo", .real(bpmAlvo)),
                ("bpm_alvo_de", .texto(bpmAlvoDe)),
                ("total", .inteiro(Int64(encontrados.count))),
                ("resultados", .lista(encontrados)),
            ]
            if !naoEncontrados.isEmpty {
                pares.append(("ids_nao_encontrados", .lista(naoEncontrados)))
            }
            return ResultadoDeFerramenta(texto: SaidaDaFerramenta.texto(.objeto(ObjetoJSON(pares))), aceita: true)
        }

        // Busca filtrada e ranqueada (8.7, 8.8). O pool inteiro é pontuado uma vez (como antes do corte pelo limite), para as facetas e as
        // pedidas sem casamento do Requisito 21.
        let consulta = ConsultaDeSons(
            tipo: nil, tipos: tiposFiltro, papel: papel, instrumento: instrumento, termos: termosConsulta, tags: tagsPedidas,
            secoes: secoesPedidas, bpmAlvo: bpmAlvo, acordesPorSecao: acordes,
            tomEfetivo: tomEfetivo, kit: kitAtual, transpor: transporPlano, limite: 0
        )
        let todos = RanqueadorDeSons.buscar(consulta, no: retrato, indice: contexto.indiceDeCatalogo)
        let resultados = Array(todos.prefix(limite))
        let detalhado = formatoResp == "detalhado"
        let pedidas = PedidasDaConsulta(consulta).textos

        var pares: [(String, JSONValor)] = [
            ("bpm_alvo", .real(bpmAlvo)),
            ("bpm_alvo_de", .texto(bpmAlvoDe)),
            ("candidatos", .inteiro(Int64(todos.count))),
            ("total", .inteiro(Int64(resultados.count))),
            ("resultados", .lista(resultados.map {
                Self.resultadoDeSomJSON($0, detalhado: detalhado, secoes: secoesPedidas, comCasou: !pedidas.isEmpty)
            })),
        ]
        // Requisito 21.6: as pedidas que nenhum candidato tem, e as tags mais comuns entre os candidatos.
        let casadas = Set(todos.flatMap(\.casou))
        let naoEncontradas = pedidas.filter { !casadas.contains($0) }
        if !naoEncontradas.isEmpty {
            pares.append(("nao_encontradas", .textos(naoEncontradas)))
        }
        pares.append(("tags_disponiveis", Self.tagsDisponiveisJSON(todos.map(\.recurso))))

        // Requisito 8.11: diagnóstico quando nenhum resultado bate com os filtros.
        if resultados.isEmpty {
            if let diag = Self.diagnosticarFiltroVazio(consulta, no: retrato, indice: contexto.indiceDeCatalogo) {
                pares.append(("diagnostico_filtro_vazio", .objeto(ObjetoJSON([
                    ("filtro", .texto(diag.filtro)),
                    ("resultados_sem_ele", .inteiro(Int64(diag.quantidade))),
                ]))))
            }
        }

        return ResultadoDeFerramenta(texto: SaidaDaFerramenta.texto(.objeto(ObjetoJSON(pares))), aceita: true)
    }

    // MARK: Serialização segura (sem caminhos, sem áudio, sem bytes — Property 16, Requisito 8.14 / 19.1)

    /// `tags_disponiveis`: por faceta, as tags mais comuns entre os candidatos, com a contagem (Requisito 21.6, Property 26).
    static func tagsDisponiveisJSON(_ recursos: [RecursoDeSom]) -> JSONValor {
        .objeto(ObjetoJSON(TagsDeSom.facetas(recursos).map { item in
            (item.faceta.rawValue, JSONValor.objeto(ObjetoJSON(item.contagens.map { ($0.tag, JSONValor.inteiro(Int64($0.quantidade))) })))
        }))
    }

    /// Um resultado em JSON. `tags` vai em todo formato (Requisito 21.6); `casou` só quando a busca pediu tags ou consulta.
    static func resultadoDeSomJSON(_ item: ResultadoDeSom, detalhado: Bool, secoes: [Secao], comCasou: Bool = false) -> JSONValor {
        let r = item.recurso
        var pares: [(String, JSONValor)] = [
            ("id", .texto(r.id)),
            ("nome", .texto(r.nome)),
            ("tipo", .texto(r.tipo.rawValue)),
        ]
        if r.tipo == .loop {
            pares.append(("papel", r.papelPadrao.map { .texto($0.rawValue) } ?? .nulo))
            pares.append(("bpm_original", r.bpmOriginal.map { .real($0) } ?? .nulo))
            pares.append(("esticamento", item.esticamento.map { .real($0) } ?? .nulo))
            pares.append(("compassos", .inteiro(Int64(r.compassos))))
            pares.append(("transposicao", .inteiro(Int64(item.transposicao))))
            if !secoes.isEmpty {
                var compatObj = ObjetoJSON()
                for s in secoes {
                    if item.compatibilidadeIndisponivel {
                        compatObj[s.id] = .nulo
                    } else if let c = item.compatibilidadePorSecao[s.id] {
                        compatObj[s.id] = .real(c)
                    }
                }
                pares.append(("compatibilidade", .objeto(compatObj)))
            } else {
                pares.append(("compatibilidade", .objeto(ObjetoJSON())))
            }
        }
        pares.append(("tags", .textos(TagsDeSom.doRecurso(r))))
        if comCasou {
            pares.append(("casou", .textos(item.casou)))
        }
        if detalhado {
            pares.append(("pacote", .texto(r.pacote)))
            pares.append(("categoria", .texto(r.categoria)))
            pares.append(("subcategoria", .texto(r.subcategoria)))
            pares.append(("genero", .texto(r.genero)))
            pares.append(("descritores", .textos(r.descritores)))
            if let tonica = r.tonica, let modo = r.modo, (0...11).contains(tonica) {
                pares.append(("tom_original", .texto(Tonalidade(tonica: tonica, modo: modo).nome)))
            } else {
                pares.append(("tom_original", .nulo))
            }
            pares.append(("fonte", .texto(r.fonte.rawValue)))
            pares.append(("papeis_permitidos", .textos(r.papeisPermitidos.map(\.rawValue))))
        }
        return .objeto(ObjetoJSON(pares))
    }

    private static func diagnosticarFiltroVazio(
        _ consulta: ConsultaDeSons, no retrato: RetratoDoCatalogo, indice: IndiceDoCatalogo?
    ) -> (filtro: String, quantidade: Int)? {
        var candidatos: [(String, Int)] = []
        if consulta.papel != nil {
            var c = consulta; c.papel = nil; c.limite = 0
            candidatos.append(("papel", RanqueadorDeSons.buscar(c, no: retrato, indice: indice).count))
        }
        if consulta.instrumento != nil {
            var c = consulta; c.instrumento = nil; c.limite = 0
            candidatos.append(("instrumento", RanqueadorDeSons.buscar(c, no: retrato, indice: indice).count))
        }
        if let tipos = consulta.tipos, tipos != Set(TipoDeRecurso.allCases) {
            var c = consulta; c.tipos = Set(TipoDeRecurso.allCases); c.limite = 0
            candidatos.append(("tipo", RanqueadorDeSons.buscar(c, no: retrato, indice: indice).count))
        }
        return candidatos
            .filter { $0.1 > 0 }
            .sorted { a, b in a.1 != b.1 ? a.1 > b.1 : a.0 < b.0 }
            .first
    }

    private static func inferirTipoDoID(_ id: String) -> TipoDeRecurso? {
        if id.hasPrefix("loop:") { return .loop }
        if id.hasPrefix("inst:") { return .inst }
        if id.hasPrefix("gm:") { return .gm }
        if id.hasPrefix("kit:") { return .kit }
        return nil
    }

    // MARK: Ficha de Sons (Requisitos 11.1–11.5, Property 17)

    /// Monta a Ficha de Sons determinística de um plano sobre o Retrato do Catálogo (sem caminhos nem áudio).
    public static func fichaDeSons(plano: Plano, contexto: ContextoDaSessaoV2) -> JSONValor {
        guard let retrato = contexto.retrato else {
            return .objeto(ObjetoJSON([("secoes", .lista([])), ("timbres", .lista([]))]))
        }
        let acordes = PerfilHarmonico.acordesPorSecao(
            analise: contexto.analise, detalhes: contexto.detalhes, flags: contexto.flags, transporSemitons: plano.transporSemitons
        )
        let tomEfetivo = PerfilHarmonico.tomEfetivo(tomDoPlano: plano.tom, analise: contexto.analise, transporSemitons: plano.transporSemitons)

        var secoesJSON: [JSONValor] = []
        var instrumentosUsados = Set<String>()
        var baixosUsados = Set<String>()

        for secao in plano.secoes {
            for s in secao.sintes { instrumentosUsados.insert(s.instrumento.rawValue) }
            if !secao.baixo.padrao.isEmpty { baixosUsados.insert(secao.baixo.timbre.rawValue) }
            guard !secao.loops.isEmpty else { continue }
            var loopsJSON: [JSONValor] = []
            for loop in secao.loops {
                guard let r = retrato.porID[loop.id] else {
                    loopsJSON.append(.objeto(ObjetoJSON([
                        ("id", .texto(loop.id)), ("nome", .texto(loop.id)),
                        ("papel", loop.papel.map { .texto($0.rawValue) } ?? .nulo),
                        ("volume", .real(loop.volume)),
                        ("esticamento", .nulo), ("transposicao", .inteiro(0)), ("compatibilidade", .nulo),
                    ])))
                    continue
                }
                let papel = loop.papel ?? r.papelPadrao ?? .textura
                let est = r.bpmOriginal.map { plano.bpm / $0 }
                var transposicao = 0
                var compatVal: JSONValor = .nulo
                if papel.ehTonal, let secOrig = contexto.analise.secao(secao.fonte) {
                    if let perfil = PerfilHarmonico.obterOuCalcular(recurso: r, indice: contexto.indiceDeCatalogo), !perfil.isEmpty {
                        let acs = acordes[secOrig.id] ?? []
                        let m = PerfilHarmonico.melhorTransposicao(perfil: perfil, acordesPorSecao: [acs], tomEfetivo: tomEfetivo, papel: papel)
                        transposicao = m.shift
                        compatVal = .real(m.compat)
                    }
                }
                loopsJSON.append(.objeto(ObjetoJSON([
                    ("id", .texto(r.id)),
                    ("nome", .texto(r.nome)),
                    ("papel", .texto(papel.rawValue)),
                    ("volume", .real(loop.volume)),
                    ("esticamento", est.map { .real($0) } ?? .nulo),
                    ("transposicao", .inteiro(Int64(transposicao))),
                    ("compatibilidade", compatVal),
                ])))
            }
            secoesJSON.append(.objeto(ObjetoJSON([
                ("secao", .texto(secao.nome)),
                ("loops", .lista(loopsJSON)),
            ])))
        }

        var timbresJSON: [JSONValor] = []
        for inst in instrumentosUsados.sorted() {
            if let escolhido = plano.timbres?.sintes?[inst] {
                timbresJSON.append(.objeto(ObjetoJSON([
                    ("chave", .texto("sintes.\(inst)")), ("id", .texto(escolhido)), ("origem", "plano"),
                ])))
            } else {
                let auto = RanqueadorDeSons.candidatosDeTimbre(instrumento: inst, kit: plano.kit, no: retrato).first?.id ?? "sintese"
                timbresJSON.append(.objeto(ObjetoJSON([
                    ("chave", .texto("sintes.\(inst)")), ("id", .texto(auto)), ("origem", "automatico"),
                ])))
            }
        }
        for bx in baixosUsados.sorted() {
            if let escolhido = plano.timbres?.baixo?[bx] {
                timbresJSON.append(.objeto(ObjetoJSON([
                    ("chave", .texto("baixo.\(bx)")), ("id", .texto(escolhido)), ("origem", "plano"),
                ])))
            } else {
                let auto = RanqueadorDeSons.candidatosDeTimbre(instrumento: bx, kit: plano.kit, no: retrato).first?.id ?? "sintese"
                timbresJSON.append(.objeto(ObjetoJSON([
                    ("chave", .texto("baixo.\(bx)")), ("id", .texto(auto)), ("origem", "automatico"),
                ])))
            }
        }
        if let bat = plano.timbres?.bateria {
            timbresJSON.append(.objeto(ObjetoJSON([
                ("chave", "bateria"), ("id", .texto(bat)), ("origem", "plano"),
            ])))
        } else {
            let auto = RanqueadorDeSons.candidatosDeKit(kit: plano.kit, no: retrato).first?.id ?? "sintese"
            timbresJSON.append(.objeto(ObjetoJSON([
                ("chave", "bateria"), ("id", .texto(auto)), ("origem", "automatico"),
            ])))
        }

        return .objeto(ObjetoJSON([
            ("secoes", .lista(secoesJSON)),
            ("timbres", .lista(timbresJSON)),
        ]))
    }

    /// Texto compacto da Ficha de Sons para o pedido de revisão (Requisito 11.3).
    public static func fichaDeSonsEmTexto(plano: Plano, contexto: ContextoDaSessaoV2) -> String {
        EscritorJSON.escrever(SaidaDaFerramenta.arredondar(fichaDeSons(plano: plano, contexto: contexto)), indentacao: nil)
    }
}
