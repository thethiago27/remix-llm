import Foundation

// Tarefa 39.3 (Componente 11, Requisitos 39.1, 39.2, 39.4, 53.4 e 53.5): as ferramentas locais do v2. Nenhuma usa rede nem motor; nenhuma
// executa código, comando ou caminho vindo do LLM: cada argumento passa por um enum ou um formato fechado antes de qualquer conta.

extension FerramentasV2 {
    static let aspectos = ["secoes", "frases_vocais", "harmonia", "confianca", "esticamento"]
    static let tiposRAG = TipoDeDocumentoRAG.allCases.map(\.rawValue)

    static func parametros(_ propriedades: [(String, JSONValor)], requeridos: [String]) -> JSONValor {
        .objeto(ObjetoJSON([("type", "object"), ("properties", .objeto(ObjetoJSON(propriedades))), ("required", .textos(requeridos))]))
    }

    static let planoJSON: JSONValor = ["type": "string", "description": "O plano completo do remix como uma string JSON."]

    func declaracoesLocais(flags: Set<FlagDoMotor.ID>, analise: Analise) -> [DeclaracaoDeFerramenta] {
        let referencias = Array(Set(skills.skills.flatMap { $0.referencias.keys })).sorted()
        var referencia: JSONValor = ["type": "string", "description": "Opcional: um arquivo da skill, como references/evidencias.md ou exemplos/ruim.json."]
        if !referencias.isEmpty { referencia = referencia.comChave("enum", .textos(referencias)) }
        let campos = CampoDoFormato2.catalogo.filter { flags.contains($0.flag) }.map { "\($0.nome) (\($0.flag))" }
        let formato2 = campos.isEmpty ? "Nenhuma flag deste job honra campos do formato 2." : "Campos do formato 2 que as flags deste job honram: \(campos.joined(separator: ", "))."
        var lista: [DeclaracaoDeFerramenta] = [
            DeclaracaoDeFerramenta(
                nome: "obter_schema_plano",
                descricao: "Devolve o JSON Schema do plano formato 2 desta música: limites de BPM, as seções da original, os stems e os campos do formato 2 ligados. \(formato2)",
                parametros: nil),
            DeclaracaoDeFerramenta(
                nome: "carregar_skill",
                descricao: "Carrega no histórico o corpo de uma skill de produção do catálogo, ou uma referência dela. Conta no orçamento de skills; uma skill já carregada não é carregada de novo.",
                parametros: Self.parametros([
                    ("nome", ["type": "string", "enum": .textos(skills.skills.map(\.id)), "description": "O nome da skill no catálogo."]),
                    ("referencia", referencia),
                ], requeridos: ["nome"])),
        ]
        if rag != nil {
            lista.append(DeclaracaoDeFerramenta(
                nome: Self.buscarConhecimento,
                descricao: "Busca híbrida local (vetorial + BM25, 100% offline) nos trechos das skills, evidências, exemplos, limiares e flags do motor. Devolve citações pontuais sem gastar o orçamento de carregar_skill.",
                parametros: Self.parametros([
                    ("consulta", ["type": "string", "description": "Pergunta ou termos técnicos em pt-BR (ex.: \"breque com cauda\", \"saturação clube\", \"choque harmônico\")."]),
                    ("tipo", ["type": "string", "enum": .textos(Self.tiposRAG), "description": "Opcional: restringe a um tipo de documento do catálogo."]),
                    ("limite", ["type": "integer", "minimum": 1, "maximum": 8, "description": "Opcional: número máximo de trechos (1 a 8; padrão 4)."]),
                ], requeridos: ["consulta"])))
        }
        lista += [
            DeclaracaoDeFerramenta(
                nome: "inspecionar_analise",
                descricao: "Lê um aspecto da análise da original e dos detalhes dela: secoes (forma e frases de 4 compassos), frases_vocais (frases e pausas da voz), harmonia (acorde e baixo por compasso), confianca (tom, trava da grade, grave e afinação) ou esticamento (razão de BPM por seção para um bpm_alvo).",
                parametros: Self.parametros([
                    ("aspecto", ["type": "string", "enum": .textos(Self.aspectos)]),
                    ("secoes", ["type": "array", "items": ["type": "string", "enum": .textos(analise.secoes.map(\.id))],
                                "description": "Opcional: os ids das seções da original; sem ele, todas."]),
                    ("bpm_alvo", ["type": "number", "description": "Só no aspecto esticamento: o bpm do remix."]),
                ], requeridos: ["aspecto"])),
        ]
        if letra != nil {
            lista.append(DeclaracaoDeFerramenta(
                nome: Self.lerLetra,
                descricao: "Lê a letra da música alinhada à grade: o cabeçalho (origem, idioma, confiança/fração ancorada, aviso), os Ganchos (refrões repetidos) e, por seção, as linhas com o texto, a posição na grade, o início em segundos e as palavras incertas. Sem tempos quando a letra foi só colada.",
                parametros: Self.parametros([
                    ("secoes", ["type": "array", "items": ["type": "string", "enum": .textos(analise.secoes.map(\.id))],
                                "description": "Opcional: os ids das seções da original; sem ele, todas."]),
                ], requeridos: [])))
        }
        if flags.contains(LimitesDoPlano.flagDosSons), let retratoDeSons, !retratoDeSons.recursos.isEmpty {
            lista.append(Self.declaracaoDeBuscarSons(analise: analise))
        }
        lista += [
            Self.declaracaoDeVariacoes,
            DeclaracaoDeFerramenta(
                nome: "lint_musical",
                descricao: "Confere o plano com as regras de produção das skills e devolve os achados (forte, aviso ou sugestão), cada um com a skill e o título que explicam a regra. Não registra nem bloqueia.",
                parametros: Self.parametros([("plano_json", Self.planoJSON)], requeridos: ["plano_json"])),
            DeclaracaoDeFerramenta(
                nome: "registrar_plano",
                descricao: "Valida e registra o plano. Só esta ferramenta muda o plano registrado; os erros de validação bloqueiam, os avisos e o resumo do lint voltam junto. \(formato2)",
                parametros: Self.parametros([("plano_json", Self.planoJSON)], requeridos: ["plano_json"])),
        ]
        return lista
    }

    // MARK: obter_schema_plano

    func obterSchemaPlano(_ argumentos: JSONValor, _ contexto: ContextoDaSessaoV2) -> ResultadoDeFerramenta {
        if case .failure(let m) = Argumentos.ler(argumentos, ferramenta: "obter_schema_plano", chaves: [], formato: "obter_schema_plano(), sem argumentos") {
            return .recusa(m.texto)
        }
        let schema = SchemaDoFormato2.para(contexto.analise, stems: contexto.stems, flags: contexto.flags, retrato: contexto.retrato)
        return ResultadoDeFerramenta(texto: EscritorJSON.escrever(schema, indentacao: nil), aceita: true)
    }

    // MARK: carregar_skill

    func carregarSkill(_ argumentos: JSONValor, estado: inout EstadoDaSessaoV2, orcamento: inout ConsumoDoOrcamento) -> ResultadoDeFerramenta {
        let args: Argumentos
        switch Argumentos.ler(argumentos, ferramenta: "carregar_skill", chaves: ["nome", "referencia"],
                              formato: "carregar_skill(nome: o nome no catálogo, referencia?: um arquivo da skill)") {
        case .failure(let m): return .recusa(m.texto)
        case .success(let a): args = a
        }
        guard case .texto(let nome)? = args.objeto["nome"] else { return .recusa(args.recusa("falta 'nome', o nome da skill no catálogo.").texto) }
        let referencia: String?
        switch args.objeto["referencia"] {
        case nil, .nulo?: referencia = nil
        case .texto(let r)?: referencia = r
        default: return .recusa(args.recusa("'referencia' é o caminho de um arquivo da skill, como texto.").texto)
        }
        if nome == CatalogoDeSkills.nomeDoFluxo, referencia == nil {
            return .recusa("A skill \(nome) já está inteira na instrução de sistema; não precisa carregá-la.")
        }
        let item = referencia.map { "\(nome)/\($0)" } ?? nome
        if estado.itensCarregados.contains(item) {
            return .recusa("A skill \(item) já foi carregada nesta sessão e está no histórico; releia a resposta anterior.")
        }
        let conteudo: String
        do { conteudo = try skills.corpo(nome, referencia: referencia) } catch { return .recusa(error.mensagem) }
        guard let skill = skills.skills.first(where: { $0.id == nome }), orcamento.contar(.skill) else { return .recusa(orcamento.motivoDaRecusa(.skill)) }
        estado.anotarSkill(skill, item: item)
        var saida = ObjetoJSON([("nome", .texto(nome)), ("versao", .texto(skill.versao))])
        if let referencia { saida["referencia"] = .texto(referencia) }
        saida["conteudo"] = .texto(conteudo)
        return ResultadoDeFerramenta(texto: EscritorJSON.escrever(.objeto(saida), indentacao: nil), aceita: true)
    }

    // MARK: buscar_conhecimento (RAG local híbrido)

    func buscarConhecimento(_ argumentos: JSONValor, estado: EstadoDaSessaoV2) async -> ResultadoDeFerramenta {
        guard let rag else {
            return .recusa(Self.mensagemDeFerramentaDesconhecida(Self.buscarConhecimento, disponiveis: nomesDisponiveis(estado)))
        }
        let args: Argumentos
        let formato = "buscar_conhecimento(consulta: texto não vazio, tipo?: \(Self.tiposRAG.joined(separator: " | ")), limite?: inteiro 1..8)"
        switch Argumentos.ler(argumentos, ferramenta: Self.buscarConhecimento, chaves: ["consulta", "tipo", "limite"], formato: formato) {
        case .failure(let m): return .recusa(m.texto)
        case .success(let a): args = a
        }
        guard case .texto(let bruta)? = args.objeto["consulta"] else {
            return .recusa(args.recusa("falta 'consulta', um texto com a pergunta ou termos técnicos.").texto)
        }
        let consulta = bruta.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !consulta.isEmpty, consulta.count <= 400 else {
            return .recusa(args.recusa("'consulta' deve ter entre 1 e 400 caracteres.").texto)
        }
        var filtro = FiltroRAG.nenhum
        switch args.objeto["tipo"] {
        case nil, .nulo?: break
        case .texto(let t)?:
            guard let doc = TipoDeDocumentoRAG(rawValue: t) else {
                return .recusa(args.recusa("'tipo' é um de \(Self.tiposRAG.joined(separator: ", ")).").texto)
            }
            filtro = FiltroRAG(tipos: [doc])
        default:
            return .recusa(args.recusa("'tipo' é um de \(Self.tiposRAG.joined(separator: ", ")).").texto)
        }
        let limite: Int
        switch args.objeto["limite"] {
        case nil, .nulo?: limite = 4
        case .inteiro(let n)? where n >= 1 && n <= 8: limite = Int(n)
        default: return .recusa(args.recusa("'limite' é um inteiro de 1 a 8.").texto)
        }
        do {
            let encontrados = try await rag.buscar(consulta, limite: limite, filtro: filtro)
            let itens: [JSONValor] = encontrados.map { r in
                let trecho = r.trecho
                let corpo = trecho.conteudo.trimmingCharacters(in: .whitespacesAndNewlines)
                let recortado = corpo.count <= 700 ? corpo : String(corpo.prefix(699)) + "…"
                return .objeto(ObjetoJSON([
                    ("citacao", .texto(trecho.citacao)),
                    ("tipo", .texto(trecho.tipo.rawValue)),
                    ("fonte", .texto(trecho.fonte)),
                    ("titulo", .texto(trecho.titulo)),
                    ("pontuacao", .real(r.pontuacao.pontuacaoFinal)),
                    ("conteudo", .texto(recortado)),
                ]))
            }
            let saida: JSONValor = .objeto(ObjetoJSON([
                ("consulta", .texto(consulta)),
                ("total", .inteiro(Int64(itens.count))),
                ("resultados", .lista(itens)),
            ]))
            return ResultadoDeFerramenta(texto: SaidaDaFerramenta.texto(saida), aceita: true)
        } catch {
            return .recusa("Falha na busca local de conhecimento: \(error.localizedDescription)")
        }
    }

    // MARK: inspecionar_analise

    func inspecionarAnalise(_ argumentos: JSONValor, _ contexto: ContextoDaSessaoV2) -> ResultadoDeFerramenta {
        let analise = contexto.analise
        let args: Argumentos
        switch Argumentos.ler(argumentos, ferramenta: "inspecionar_analise", chaves: ["aspecto", "secoes", "bpm_alvo"],
                              formato: "inspecionar_analise(aspecto: \(Self.aspectos.joined(separator: " | ")), secoes?: [ids da original], bpm_alvo?: número, só no esticamento)") {
        case .failure(let m): return .recusa(m.texto)
        case .success(let a): args = a
        }
        guard case .texto(let aspecto)? = args.objeto["aspecto"], Self.aspectos.contains(aspecto) else {
            return .recusa(args.recusa("'aspecto' é um de \(Self.aspectos.joined(separator: ", ")).").texto)
        }
        var escolhidas = analise.secoes
        if let bruto = args.objeto["secoes"], bruto != .nulo {
            let ids = analise.secoes.map(\.id).joined(separator: ", ")
            guard case .lista(let itens) = bruto else { return .recusa(args.recusa("'secoes' é uma lista de ids das seções da original (\(ids)).").texto) }
            var pedidas: [String] = []
            for item in itens {
                guard case .texto(let id) = item, analise.secao(id) != nil else {
                    return .recusa(args.recusa("a seção \(item.textoDoValor) não existe; as seções da original são \(ids).").texto)
                }
                pedidas.append(id)
            }
            escolhidas = analise.secoes.filter { pedidas.contains($0.id) }
        }
        let bpm: Double?
        switch args.objeto["bpm_alvo"] {
        case nil, .nulo?: bpm = nil
        case .inteiro(let i)?: bpm = Double(i)
        case .real(let x)? where x.isFinite: bpm = x
        default: return .recusa(args.recusa("'bpm_alvo' é um número.").texto)
        }
        if aspecto != "esticamento", bpm != nil { return .recusa(args.recusa("'bpm_alvo' só vale com o aspecto esticamento.").texto) }
        let saida: JSONValor
        switch aspecto {
        case "secoes": saida = InspecaoDaAnalise.secoes(escolhidas, analise)
        case "frases_vocais": saida = InspecaoDaAnalise.frasesVocais(escolhidas, analise, contexto.detalhes)
        case "harmonia": saida = InspecaoDaAnalise.harmonia(escolhidas, analise, contexto.detalhes, viterbi: contexto.flags.contains("F-HARMONIA-VITERBI"))
        case "confianca":
            saida = InspecaoDaAnalise.confianca(analise, contexto.detalhes, contexto.limiares,
                                                viterbi: contexto.flags.contains("F-HARMONIA-VITERBI"),
                                                smartTempo: contexto.flags.contains("F-SMART-TEMPO"))
        default:
            guard let bpm, bpm > 0 else { return .recusa(args.recusa("o aspecto esticamento pede 'bpm_alvo', o bpm do remix.").texto) }
            saida = InspecaoDaAnalise.esticamento(escolhidas, analise, bpmAlvo: bpm)
        }
        return ResultadoDeFerramenta(texto: SaidaDaFerramenta.texto(saida), aceita: true)
    }

    static let declaracaoDeVariacoes = DeclaracaoDeFerramenta(
        nome: "sugerir_variacoes",
        descricao: "Propõe substituições de fx nas subidas e de hat nos drops repetidos do rascunho válido. Seções a partir de 1. Não registra.",
        parametros: Self.parametros([("plano_json", Self.planoJSON)], requeridos: ["plano_json"]))

    static func sugerirVariacoes(_ argumentos: JSONValor, analise: Analise, stems: Set<String>?,
                                 flags: Set<FlagDoMotor.ID> = [], sons: ContextoDeValidacaoDeSons? = nil) -> ResultadoDeFerramenta {
        let dados: JSONValor
        switch Argumentos.ler(argumentos, ferramenta: "sugerir_variacoes", chaves: ["plano_json"],
                              formato: "sugerir_variacoes(plano_json: o plano como string JSON)").flatMap({ $0.plano() }) {
        case .failure(let m): return .recusa(m.texto)
        case .success(let p): dados = p
        }
        let validacao = validarPlano(dados, analise: analise, stems: stems, flags: flags, sons: sons)
        guard validacao.ok else { return .recusa(validacao.erros.joined(separator: "\n")) }
        guard let plano = try? Plano(json: dados) else { return .recusa("Não consegui ler o plano.") }
        let sugestoes: [JSONValor] = VariacaoDeArranjo.sugerir(plano).map { v in
            ["secao": .inteiro(Int64(v.indice + 1)), "campos": .objeto(ObjetoJSON([(v.campo, v.valor)])), "motivo": .texto(v.motivo)]
        }
        return ResultadoDeFerramenta(texto: SaidaDaFerramenta.texto(["sugestoes": .lista(sugestoes)]), aceita: true)
    }

    // MARK: lint_musical e registrar_plano

    func lintMusicalDaFerramenta(_ argumentos: JSONValor, _ contexto: ContextoDaSessaoV2) -> ResultadoDeFerramenta {
        let plano: JSONValor
        switch Argumentos.ler(argumentos, ferramenta: "lint_musical", chaves: ["plano_json"], formato: "lint_musical(plano_json: o plano como string JSON)")
            .flatMap({ $0.plano() }) {
        case .failure(let m): return .recusa(m.texto)
        case .success(let p): plano = p
        }
        let validacao = validarPlano(plano, analise: contexto.analise, stems: contexto.stems, flags: contexto.flags,
                                     sons: contexto.contextoDeValidacaoDeSons)
        let achados = lintMusical(plano, analise: contexto.analise, detalhes: contexto.detalhes, stems: contexto.stems, flags: contexto.flags,
                                  limiares: contexto.limiares, retrato: contexto.retrato, indiceDeCatalogo: contexto.indiceDeCatalogo)
        var saida = lintComoJSON(achados)
        if !validacao.ok { saida = saida.comChave("erros_de_validacao", .textos(validacao.erros)) }
        if !validacao.avisos.isEmpty { saida = saida.comChave("avisos_de_validacao", .textos(validacao.avisos)) }
        return ResultadoDeFerramenta(texto: SaidaDaFerramenta.texto(saida), aceita: true)
    }

    func registrarPlano(_ argumentos: JSONValor, _ contexto: ContextoDaSessaoV2, estado: inout EstadoDaSessaoV2) -> ResultadoDeFerramenta {
        let plano: JSONValor
        switch Argumentos.ler(argumentos, ferramenta: "registrar_plano", chaves: ["plano_json"], formato: "registrar_plano(plano_json: o plano como string JSON)")
            .flatMap({ $0.plano() }) {
        case .failure(let m):
            estado.ultimosErros = [m.texto]
            return .recusa(m.texto)
        case .success(let p): plano = p
        }
        let validacao = validarPlano(plano, analise: contexto.analise, stems: contexto.stems, flags: contexto.flags,
                                     sons: contexto.contextoDeValidacaoDeSons)
        guard validacao.ok else {
            estado.ultimosErros = validacao.erros
            return .recusa("ERROS DE VALIDAÇÃO (corrija todos e chame registrar_plano novamente):\n- " + validacao.erros.joined(separator: "\n- "))
        }
        let achados = lintMusical(plano, analise: contexto.analise, detalhes: contexto.detalhes, stems: contexto.stems, flags: contexto.flags,
                                  limiares: contexto.limiares, retrato: contexto.retrato, indiceDeCatalogo: contexto.indiceDeCatalogo)
        let lintAnterior = estado.registros.last?.lint
        let deltaPlano = estado.cacheDeSnapshot.atualizar(com: plano)
        let deltaLint = lintAnterior.map { DeltaDeLint.calcular(de: $0, para: achados) }
        let registro = estado.registrar(plano, lint: achados)
        var pares: [(String, JSONValor)] = [
            ("registrado", true), ("registro", .inteiro(Int64(registro.numero))), ("avisos", .textos(validacao.avisos)), ("lint", lintComoJSON(achados)),
        ]
        if contexto.flags.contains(LimitesDoPlano.flagDosSons), contexto.retrato != nil, let decodificado = try? Plano(json: plano) {
            pares.append(("ficha_de_sons", Self.fichaDeSons(plano: decodificado, contexto: contexto)))
        }
        if let deltaPlano { pares.append(("delta_plano", deltaPlano.paraJSON())) }
        if let deltaLint { pares.append(("delta_lint", deltaLint.paraJSON())) }
        if let resumoDelta = RenderizadorDeDeltaDeContexto.renderizar(plano: deltaPlano, lint: deltaLint) {
            pares.append(("resumo_delta", .texto(resumoDelta)))
        }
        let saida: JSONValor = .objeto(ObjetoJSON(pares))
        return ResultadoDeFerramenta(texto: SaidaDaFerramenta.texto(saida), aceita: true)
    }
}

/// O schema do plano formato 2 (Modelo 9): o da música, mais `formato` e os campos do formato 2 das flags ligadas (D23: um campo só entra junto
/// da flag que o usa).
public enum SchemaDoFormato2 {
    static let grave: JSONValor = [
        "type": "object", "additionalProperties": false,
        "properties": ["dono": ["type": "string", "enum": ["kick", "808", "baixo", "compartilhado"]], "ducking": ["type": "number", "minimum": 0, "maximum": 1]],
        "description": "Só com a flag F-GRAVE-DUCK: o dono do grave na seção; ducking (0 a 1) só com dono kick, 808 ou baixo.",
    ]
    static let breque: JSONValor = [
        "type": "object", "additionalProperties": false,
        "properties": ["tempos": ["type": "integer", "enum": [1, 2, 4]], "cauda": ["type": "boolean"]],
        "description": "Só com a flag F-BREQUE-COM-CAUDA: o breque antes do drop; não use junto de pausa_antes_do_drop na mesma seção.",
    ]

    static let groove: JSONValor = [
        "type": "object", "additionalProperties": false,
        "properties": [
            "variacao": ["type": "number", "minimum": 0, "maximum": 1],
            "fills": ["type": "string", "enum": ["nenhum", "sutil", "frase"]],
            "humanizar": ["type": "number", "minimum": 0, "maximum": 1],
            "transicoes_baixo": ["type": "boolean"],
        ],
        "description": "Só com a flag F-GROOVE-SIMBOLICO: o groove da seção. Sem o campo, o motor já usa variacao 0.5, fills frase, humanizar 0.35 e transicoes_baixo true. variacao: hats fantasmas na segunda metade e a nota de aproximação nova do baixo; fills: as viradas no fim das frases de 4 e 8 compassos; humanizar: acentos e até 6 ms de micro-timing no hat e no perc; transicoes_baixo: nota de aproximação antes de cada troca de nota do baixo.",
    ]

    static let saturacao: JSONValor = [
        "type": "object", "additionalProperties": false,
        "properties": [
            "perfil": ["type": "string", "enum": ["calor", "fita", "clube"]],
            "drive": ["type": "number", "minimum": 0, "maximum": 1],
            "buses": ["type": "array", "minItems": 1, "uniqueItems": true, "items": ["type": "string", "enum": ["bateria", "baixo", "master"]]],
            "bypass_below_hz": [
                "type": "number", "minimum": 0, "maximum": 250,
                "description": "Opcional (padrão 0 = full-band): 0 para desativado, ou 30 a 250 Hz para manter o sub-grave limpo em paralelo (ex.: 110 a 130 Hz em funk/rave/brazilian bass).",
            ],
        ],
        "description": "Só com a flag F-SAT-NEURAL: a saturação neural do plano inteiro. Sem o campo, o motor já usa perfil fita, drive 0.35, buses bateria e master e bypass_below_hz 0 (full-band). perfil: calor (válvula e transformador), fita (histerese, agudos macios e corpo no grave) ou clube (clipper paralelo e cola de bus); drive: quanto o modelo empurra; buses: onde ele satura; bypass_below_hz: corte opcional para preservar o sub-grave intacto. O volume de cada bus não muda: a flag muda a cor, não o nível.",
    ]

    static let reverb: JSONValor = [
        "type": "object", "additionalProperties": false,
        "properties": [
            "sala": ["type": "string", "enum": .textos(CampoDoFormato2.salasDeReverb)],
            "pre_delay_ms": ["type": "number", "minimum": 0, "maximum": 80],
            "mono_maker_hz": ["type": "number", "minimum": 0, "maximum": 250],
        ],
        "description": "Só com a flag F-REVERB-ESTUDIO: ajusta o reverb FDN de estúdio (8 caminhos modulados) do plano inteiro em vocal, chops, sintes e breque. sala: vocal_hall (padrão vocal), chamber (chops), room, dense_room (sintes) ou airy (cauda longa); pre_delay_ms (0 a 80): distância antes da cauda para separar a voz; mono_maker_hz (0 ou 40 a 250): mono no canal Side do reverb abaixo da frequência para manter o grave centrado.",
    ]

    static let master: JSONValor = [
        "type": "object", "additionalProperties": false,
        "properties": [
            "perfil": ["type": "string", "enum": .textos(CampoDoFormato2.perfisDeMaster)],
            "largura": ["type": "number", "minimum": 0, "maximum": 1],
            "cola": ["type": "number", "minimum": 0, "maximum": 1],
        ],
        "description": "Só com a flag F-MASTER-ESTUDIO: ajusta a masterização do plano inteiro. perfil: house, rave, brazilian_bass, piano_house, funk, garage ou transparente (sem ele, segue funk se kit==funk, senão house); largura (0 a 1): abertura Mid/Side acima de 250 Hz protegida por correlação (>= 0.35) e mono < 120 Hz; cola (0 a 1): compressor multibanda + saturação analógica + release do limiter.",
    ]

    static let bateriaPecas: JSONValor = [
        "type": "array", "minItems": 1, "uniqueItems": true,
        "items": ["type": "string", "enum": .textos(CampoDoFormato2.pecasDeBateria)],
        "description": "Só com a flag F-BATERIA-PECAS (e Drum Splitter instalado): seleciona peças isoladas da bateria original da seção 'fonte' (kick, snare, toms, cymbals) sem trazer o resto da bateria. Funciona mesmo com bateria_original: false (ex.: [\"snare\", \"cymbals\"] sem o kick original).",
    ]

    /// `espacial` (48.2), na raiz e na seção: campo nativo, sem flag, que só a exportação Dolby Atmos lê.
    static func espacial(naSecao: Bool) -> JSONValor {
        let numero: JSONValor = ["type": "number", "minimum": 0, "maximum": 1]
        let onde = naSecao
            ? "Opcional, na seção: sobrescreve só as chaves presentes do espacial da raiz nesta seção (por exemplo, o drop mais aberto e alto)."
            : "Opcional: o palco do master Dolby Atmos (ADM BWF), lido só quando a exportação Atmos está ligada; não muda o remix estéreo nem os stems. Sem ele, segue o kit (funk: abertura 0.55, movimento 0.40, altura 0.50; house: 0.72, 0.55, 0.65)."
        return [
            "type": "object", "additionalProperties": false,
            "properties": ["abertura": numero, "movimento": numero, "altura": numero],
            "description": .texto(onde + " abertura (0 a 1): quanto os objetos abrem para os lados e para trás; movimento (0 a 1): quanto as trajetórias andam batida a batida; altura (0 a 1): quanto o brilho (pratos, ambiência da voz, efeitos) sobe ao teto."),
        ]
    }

    static func loopsSchema() -> JSONValor {
        [
            "type": "array", "maxItems": 3,
            "items": [
                "type": "object", "additionalProperties": false,
                "properties": [
                    "id": ["type": "string", "description": "ID retornado por buscar_sons."],
                    "volume": ["type": "number", "minimum": 0.2, "maximum": 1.5],
                    "papel": ["type": "string", "enum": .textos(PapelDoLoop.allCases.map(\.rawValue))],
                ],
                "required": ["id"],
            ],
            "description": "Só com a flag F-SONS-DO-CATALOGO: até 3 loops explícitos que tocam só nesta seção, repetidos e cortados no fim dela.",
        ]
    }

    static func timbresSchema(retrato: RetratoDoCatalogo?) -> JSONValor {
        var sintesProps: [(String, JSONValor)] = []
        for inst in Instrumento.allCases {
            let candidatos = retrato.map { RanqueadorDeSons.candidatosDeTimbre(instrumento: inst.rawValue, no: $0).prefix(5).map(\.id) } ?? []
            let dica = candidatos.isEmpty ? "ID inst:/gm: ou \"sintese\"." : "ID inst:/gm: ou \"sintese\". Candidatos: \(candidatos.joined(separator: ", "))."
            sintesProps.append((inst.rawValue, ["type": "string", "description": .texto(dica)]))
        }
        var baixoProps: [(String, JSONValor)] = []
        for bx in TimbreDoBaixo.allCases {
            let candidatos = retrato.map { RanqueadorDeSons.candidatosDeTimbre(instrumento: bx.rawValue, no: $0).prefix(5).map(\.id) } ?? []
            let dica = candidatos.isEmpty ? "ID inst:/gm: ou \"sintese\"." : "ID inst:/gm: ou \"sintese\". Candidatos: \(candidatos.joined(separator: ", "))."
            baixoProps.append((bx.rawValue, ["type": "string", "description": .texto(dica)]))
        }
        let kits = retrato.map { RanqueadorDeSons.candidatosDeKit(kit: .house, no: $0).prefix(5).map(\.id) } ?? []
        let dicaKit = kits.isEmpty ? "ID kit: ou \"sintese\"." : "ID kit: ou \"sintese\". Candidatos: \(kits.joined(separator: ", "))."
        return [
            "type": "object", "additionalProperties": false,
            "properties": [
                "sintes": ["type": "object", "additionalProperties": false, "properties": .objeto(ObjetoJSON(sintesProps))],
                "baixo": ["type": "object", "additionalProperties": false, "properties": .objeto(ObjetoJSON(baixoProps))],
                "bateria": ["type": "string", "description": .texto(dicaKit)],
            ],
            "description": "Só com a flag F-SONS-DO-CATALOGO: timbres do sampler por instrumento, timbre do baixo e kit de bateria (ou \"sintese\" para a síntese C++20).",
        ]
    }

    public static func para(_ analise: Analise, stems: Set<String>?, flags: Set<FlagDoMotor.ID>, retrato: RetratoDoCatalogo? = nil) -> JSONValor {
        var schema = schemaParaAnalise(analise, stems: stems)
        schema = schema.atualizando(["properties"]) {
            $0.comChave("formato", ["type": "integer", "enum": [2], "description": "Opcional: sem ele, o plano já é do formato 2."])
        }
        let ligados = Set(CampoDoFormato2.catalogo.filter { flags.contains($0.flag) }.map(\.nome))
        let secao = ["properties", "secoes", "items", "properties"]
        schema = schema.atualizando(["properties"]) { $0.comChave("espacial", espacial(naSecao: false)) }
        schema = schema.atualizando(secao) { $0.comChave("espacial", espacial(naSecao: true)) }
        if ligados.contains("grave") { schema = schema.atualizando(secao) { $0.comChave("grave", grave) } }
        if ligados.contains("breque") { schema = schema.atualizando(secao) { $0.comChave("breque", breque) } }
        if ligados.contains("groove") { schema = schema.atualizando(secao) { $0.comChave("groove", groove) } }
        if ligados.contains("saturacao") { schema = schema.atualizando(["properties"]) { $0.comChave("saturacao", saturacao) } }
        if ligados.contains("master") { schema = schema.atualizando(["properties"]) { $0.comChave("master", master) } }
        if ligados.contains("reverb") { schema = schema.atualizando(["properties"]) { $0.comChave("reverb", reverb) } }
        if ligados.contains("bateria_pecas"), let disponiveis = stems, Stems.subStemsDeBateriaDisponiveis.isSubset(of: disponiveis) {
            schema = schema.atualizando(secao) { $0.comChave("bateria_pecas", bateriaPecas) }
        }
        if flags.contains(LimitesDoPlano.flagDosSons) {
            schema = schema.atualizando(secao) { $0.comChave("loops", loopsSchema()) }
            schema = schema.atualizando(["properties"]) { $0.comChave("timbres", timbresSchema(retrato: retrato)) }
        }
        if flags.contains(LimitesDoPlano.flagDaPaleta2) { schema = comAPaleta2(schema, secao: secao) }
        return schema
    }

    /// A paleta 2 (`F-PALETA-2`, tarefa 46.8): os valores novos nos enums do instrumento, do timbre do baixo e dos efeitos, com o que cada um é.
    /// Sem a flag, o schema não os lista (D23).
    static func comAPaleta2(_ schema: JSONValor, secao: [String]) -> JSONValor {
        var schema = schema
        schema = schema.atualizando(["properties", "kit"]) {
            $0.comChave("enum", .textos(LimitesDoPlano.kits + LimitesDoPlano.kitsDaPaleta2))
                .comChave("description", "Só com F-PALETA-2: rock (kick, caixa, chimbal e prato sintéticos de rock).")
        }
        schema = schema.atualizando(secao + ["sintes", "items", "properties", "instrumento"]) {
            $0.comChave("enum", .textos(LimitesDoPlano.instrumentos + LimitesDoPlano.instrumentosDaPaleta2))
                .comChave("description", "Só com a flag F-PALETA-2: pad (cama de serras lenta, house e garage), stab (acorde curto de house e rave), lead (serra monofônica com glide, big room e brazilian bass), acid (linha 303 monofônica; o 'x' é o acento), sino (FM de sino ou marimba, melodias de brazilian bass), guitarra (serras saturadas com ataque curto, power chords sintéticos).")
        }
        schema = schema.atualizando(secao + ["baixo", "properties", "timbre"]) {
            let antes: String = if case .objeto(let o) = $0, case .texto(let t)? = o["description"] { t + " " } else { "" }
            return $0.comChave("enum", .textos(LimitesDoPlano.timbresDoBaixo + LimitesDoPlano.timbresDoBaixoDaPaleta2))
                .comChave("description", .texto(antes + "Só com a flag F-PALETA-2: reese (duas serras desafinadas, UK garage), baixo_eletrico (baixo de palheta sintético para punk/rock)."))
        }
        schema = schema.atualizando(secao + ["fx"]) {
            $0.comChave("items", ["type": "string", "enum": .textos(LimitesDoPlano.efeitos + LimitesDoPlano.efeitosDaPaleta2)])
                .comChave("description", "Só com a flag F-PALETA-2: downlifter (ruído descendo, na saída do drop), prato_reverso (antes do drop), parada_de_fita (tape stop no último tempo; não junto de pausa_antes_do_drop), eco_no_vocal (o último tempo da voz em eco pontuado), gate_ritmico (corta a harmonia e os sintes em semicolcheias).")
        }
        return schema
    }
}

/// As saídas de `inspecionar_analise` (Componente 11, Modelo 8), com os números da análise v1 e dos detalhes.
enum InspecaoDaAnalise {
    static let indisponiveis: JSONValor = "indisponíveis"

    static func nota(_ classe: Int) -> JSONValor { (0...11).contains(classe) ? .texto(Notas.nomes[classe]) : "-" }

    static func inicio(_ compasso: Int, _ analise: Analise) -> Double {
        analise.iniciosCompasso.indices.contains(compasso) ? analise.iniciosCompasso[compasso] : 0
    }

    static func secoes(_ escolhidas: [Secao], _ analise: Analise) -> JSONValor {
        ["secoes": .lista(escolhidas.map { s in
            let fim = s.compassoInicio + s.compassos
            let frases: [JSONValor] = stride(from: s.compassoInicio, to: fim, by: 4).map { [.inteiro(Int64($0)), .inteiro(Int64(min($0 + 3, fim - 1)))] }
            return .objeto(ObjetoJSON([
                ("id", .texto(s.id)), ("rotulo", .texto(s.rotulo)), ("compasso_inicio", .inteiro(Int64(s.compassoInicio))),
                ("compassos", .inteiro(Int64(s.compassos))), ("inicio_s", .real(inicio(s.compassoInicio, analise))), ("energia", .real(s.energia)),
                ("vocal_frac", .real(s.vocal)), ("frases_de_4_compassos", .lista(frases)), ("multiplo_de_8", .booleano(s.compassos % 8 == 0)),
            ]))
        })]
    }

    /// A posição `[compasso, tempo]` em tempos desde o compasso 0.
    static func posicao(_ valor: JSONValor?) -> Double? {
        guard case .lista(let par)? = valor, par.count == 2, let c = par[0].comoNumero, let t = par[1].comoNumero else { return nil }
        return c * 4 + t
    }

    static func frasesVocais(_ escolhidas: [Secao], _ analise: Analise, _ detalhes: DetalhesDaAnalise?) -> JSONValor {
        var listaDosDetalhes: [JSONValor] = []
        if case .lista(let l)? = detalhes?.objeto["frases_vocais"] { listaDosDetalhes = l }
        let secoes: [JSONValor] = escolhidas.map { s in
            var o = ObjetoJSON([("id", .texto(s.id)), ("vocal_frac", .real(s.vocal))])
            guard detalhes != nil else { return .objeto(o) }
            let daSecao = listaDosDetalhes.first { $0.campo("secao") == .texto(s.id) }
            func lista(_ chave: String) -> [JSONValor] {
                guard case .lista(let l)? = daSecao?.campo(chave) else { return [] }
                return l
            }
            let frases = lista("frases"), pausas = lista("pausas")
            o["frases"] = .lista(frases)
            o["pausas"] = .lista(pausas)
            // os cortes seguros: o começo da seção se a voz entra depois dele, senão o início da primeira pausa; e, no fim, o fim da seção se a
            // voz acaba antes, senão o fim da última pausa
            let comeco = Double(s.compassoInicio * 4), fim = Double((s.compassoInicio + s.compassos) * 4)
            let inicioDaVoz = frases.compactMap { posicao($0.campo("inicio")) }.min(), fimDaVoz = frases.compactMap { posicao($0.campo("fim")) }.max()
            if let inicioDaVoz, inicioDaVoz > comeco { o["corte_seguro_no_comeco"] = [.inteiro(Int64(s.compassoInicio)), 0] }
            else if let primeira = pausas.first?.campo("inicio") { o["corte_seguro_no_comeco"] = primeira }
            if let fimDaVoz, fimDaVoz < fim { o["corte_seguro_no_fim"] = [.inteiro(Int64(s.compassoInicio + s.compassos)), 0] }
            else if let ultima = pausas.last?.campo("fim") { o["corte_seguro_no_fim"] = ultima }
            return .objeto(o)
        }
        var saida = ObjetoJSON([("secoes", .lista(secoes))])
        if detalhes == nil { saida["detalhes"] = indisponiveis }
        return .objeto(saida)
    }

    static func classes(_ valor: JSONValor?) -> JSONValor {
        guard case .lista(let l)? = valor else { return .nulo }
        return .lista(l.compactMap { $0.comoNumero.map { nota(Int($0)) } })
    }

    /// O tom de Viterbi, para o agente (tarefa 47.4): o nome e a confiança.
    static func tomViterbi(_ h: DetalhesDaAnalise.HarmoniaViterbi) -> JSONValor {
        .objeto(ObjetoJSON([("tom", .texto(h.tom.nome)), ("confianca", .real(h.confianca))]))
    }

    /// Com `viterbi` (a F-HARMONIA-VITERBI no job, tarefa 47.4) e a harmonia nos detalhes, cada compasso ganha os dois acordes de meio compasso, e
    /// a saída, o tom de Viterbi: os acordes que o render toca nas camadas com `seguir_original`. Sem a flag, a saída de sempre.
    static func harmonia(_ escolhidas: [Secao], _ analise: Analise, _ detalhes: DetalhesDaAnalise?, viterbi: Bool = false) -> JSONValor {
        let baixo = Dictionary((detalhes?.baixo ?? []).map { ($0.compasso, $0) }, uniquingKeysWith: { a, _ in a })
        let harmoniaViterbi = viterbi ? detalhes?.harmoniaViterbi : nil
        var compassos: [JSONValor] = []
        for s in escolhidas {
            for k in s.compassoInicio..<(s.compassoInicio + s.compassos) {
                var o = ObjetoJSON([("compasso", .inteiro(Int64(k))), ("secao", .texto(s.id)), ("acorde", .texto(analise.nomeDoAcorde(k))),
                                    ("baixo_da_analise", nota(k < analise.notasBaixo.count ? analise.notasBaixo[k] : -1))])
                if let b = baixo[k] {
                    o["baixo_alternativo"] = nota(b.alternativo)
                    o["confianca_do_baixo"] = b.confianca.map { .real($0) } ?? .nulo
                }
                if let harmoniaViterbi {
                    o["acordes_meio_compasso"] = .lista([.texto(harmoniaViterbi.nome(2 * k)), .texto(harmoniaViterbi.nome(2 * k + 1))])
                }
                compassos.append(.objeto(o))
            }
        }
        var saida = ObjetoJSON([("compassos", .lista(compassos))])
        if let harmoniaViterbi { saida["tom_viterbi"] = tomViterbi(harmoniaViterbi) }
        if let detalhes, case .objeto(let tom)? = detalhes.objeto["tom"] {
            saida["classes_fortes_voz"] = classes(tom["classes_fortes_voz"])
            saida["classes_fortes_harmonia"] = classes(tom["classes_fortes_harmonia"])
        } else {
            saida["detalhes"] = indisponiveis
        }
        return .objeto(saida)
    }

    /// Com `viterbi` (a F-HARMONIA-VITERBI no job, tarefa 47.4) e a harmonia nos detalhes, o tom ganha o de Viterbi, com a confiança.
    /// Com `smartTempo` (F-SMART-TEMPO) ou `keyAccumulator` nos detalhes, expõe também fase de downbeat, estabilidade tonal e grafia enarmônica.
    static func confianca(_ analise: Analise, _ detalhes: DetalhesDaAnalise?, _ limiares: Limiares, viterbi: Bool = false,
                          smartTempo: Bool = false) -> JSONValor {
        var tom = ObjetoJSON([("analise", .texto(analise.tonalidade.nome))])
        guard let detalhes else {
            return .objeto(ObjetoJSON([("tom", .objeto(tom)), ("detalhes", indisponiveis)]))
        }
        if case .objeto(let t)? = detalhes.objeto["tom"], case .lista(let candidatos)? = t["candidatos"] {
            tom["candidatos"] = .lista(candidatos.compactMap { c in
                guard let tonica = c.campo("tonica")?.comoNumero, case .texto(let m)? = c.campo("modo"), let modo = Modo(rawValue: m),
                      (0...11).contains(Int(tonica)) else { return nil }
                return .objeto(ObjetoJSON([("tom", .texto(Tonalidade(tonica: Int(tonica), modo: modo).nome)), ("r", c.campo("r") ?? .nulo)]))
            })
        }
        tom["margem"] = .real(detalhes.margemDoTom)
        if viterbi, let h = detalhes.harmoniaViterbi { tom["viterbi"] = tomViterbi(h) }
        if let ka = detalhes.keyAccumulator {
            tom["enarmonico"] = .objeto(ObjetoJSON([
                ("tom", .texto(ka.tomEnarmonico)),
                ("estabilidade", .real(ka.estabilidade)),
                ("janelas", .inteiro(Int64(ka.janelasAcumuladas))),
            ]))
        }
        let contrasteMinimo = limiares.entrada("L-GRADE-LOCAL-CONTRASTE-MIN")?.valor ?? Verificador.contrasteMinimoDaGrade
        let blocos: [JSONValor] = detalhes.blocos.map { b in
            .objeto(ObjetoJSON([("compassos", [.inteiro(Int64(b.compassos.lowerBound)), .inteiro(Int64(b.compassos.upperBound))]),
                                ("atraso_ms", .real(b.atrasoMs)), ("contraste", .real(b.contraste)), ("trava", .booleano(b.contraste >= contrasteMinimo))]))
        }
        let soltos: [JSONValor] = detalhes.blocos.filter { $0.contraste < contrasteMinimo }
            .map { [.inteiro(Int64($0.compassos.lowerBound)), .inteiro(Int64($0.compassos.upperBound))] }
        var gradeObj = ObjetoJSON([("blocos", .lista(blocos)), ("blocos_sem_trava", .lista(soltos)), ("limiar_de_contraste", .real(contrasteMinimo))])
        if smartTempo, let st = detalhes.smartTempo {
            gradeObj["smart_tempo"] = .objeto(ObjetoJSON([
                ("bpm_ajustado", .real(st.bpmAjustado)),
                ("bpm_snapped", .booleano(st.bpmSnapped)),
                ("deslocamento_tempos", .inteiro(Int64(st.deslocamentoTempos))),
                ("confianca_downbeat", .real(st.confiancaDownbeat)),
            ]))
        }
        return .objeto(ObjetoJSON([
            ("tom", .objeto(tom)),
            ("grade", .objeto(gradeObj)),
            ("forca_grave_por_tempo", .lista(detalhes.forcaDoGravePorTempo.map { .real($0) })), ("afinacao_cents", .real(detalhes.afinacaoCents)),
        ]))
    }

    static func esticamento(_ escolhidas: [Secao], _ analise: Analise, bpmAlvo: Double) -> JSONValor {
        let faixa = LimitesDoPlano.razaoConfortavelDoBPM
        let medidas = escolhidas.map { s -> (secao: Secao, bpm: Double, razao: Double) in
            let bpm = TextoDoLint.bpmDaSecao(s, analise)
            return (s, bpm, bpmAlvo / bpm)
        }
        let secoes: [JSONValor] = medidas.map { m in
            .objeto(ObjetoJSON([("id", .texto(m.secao.id)), ("bpm_da_secao", .real(m.bpm)), ("razao", .real(m.razao)),
                                ("na_faixa", .booleano(faixa.minimo <= m.razao && m.razao <= faixa.maximo)), ("vocal_frac", .real(m.secao.vocal))]))
        }
        // voz exposta: as seções em que a voz canta (vocal de pelo menos 0,3, o limite do aviso da validação), da maior razão para a menor
        let expostas = medidas.filter { $0.secao.vocal >= 0.3 }.sorted { abs($0.razao - 1) > abs($1.razao - 1) }.map { JSONValor.texto($0.secao.id) }
        return .objeto(ObjetoJSON([
            ("bpm_alvo", .real(bpmAlvo)), ("faixa_confortavel", [.real(faixa.minimo), .real(faixa.maximo)]), ("secoes", .lista(secoes)),
            ("voz_exposta_onde_a_razao_e_maior", .lista(expostas)),
        ]))
    }
}
