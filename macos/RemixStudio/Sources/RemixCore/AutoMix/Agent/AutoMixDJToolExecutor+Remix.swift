import Foundation

/// O que uma sessão de DJ tem além do plano: a biblioteca do set e quem cria remixes.
public struct RecursosDoDJ: Sendable {
    public var biblioteca: [AutoMixLibraryItem]
    public var remixador: RemixadorDoSet?
    /// O Catálogo de Sons, para os loops sobre as transições; `nil` com os loops desligados.
    public var sons: SonsDoSet?

    /// Renderiza e mede uma transição (`check_render`); `nil`, a sessão só tem a auditoria do plano.
    public var renderizador: RenderizadorDoSet?
    /// O que a medição do último render deste plano achou.
    public var achadosDoRender: [AuditIssue]
    /// Os ajudantes que o modelo pode chamar; `nil`, a sessão trabalha sozinha.
    public var equipe: EquipeDeAjudantes?

    public init(biblioteca: [AutoMixLibraryItem] = [], remixador: RemixadorDoSet? = nil, sons: SonsDoSet? = nil, renderizador: RenderizadorDoSet? = nil,
                achadosDoRender: [AuditIssue] = []) {
        self.renderizador = renderizador
        self.achadosDoRender = achadosDoRender
        self.sons = sons.flatMap { $0.vazio ? nil : $0 }
        self.biblioteca = biblioteca
        self.remixador = remixador
    }
}

/// Um trabalho longo da sessão (um remix, uma prévia): roda numa tarefa própria, que o fim da sessão cancela, e só muda o executor quando a chamada
/// que o espera recolhe o resultado.
final class TrabalhoDoDJ: Sendable {
    enum Resultado: Sendable {
        /// Antes de wait_remix, a bancada pertence ao trabalho. Se for cancelado, cabe a ele descartá-la.
        case abertura(BancadaDeRemix, instrucoes: String, motivo: String)
        case aplicar(@Sendable (AutoMixDJToolExecutor) throws -> String)
    }

    let nome: String
    let tarefa: Task<Resultado, any Error>
    private let fim: Protegido<Bool>

    init(nome: String, _ corpo: @escaping @Sendable () async throws -> Resultado) {
        let fim = Protegido(false)
        self.nome = nome
        self.fim = fim
        self.tarefa = Task {
            defer { fim.mudar { $0 = true } }
            return try await corpo()
        }
    }

    var terminou: Bool { fim.mudar { $0 } }
}

extension AutoMixDJToolExecutor {
    // MARK: Declarações

    private static func objeto(_ propriedades: JSONValor, _ requeridos: [String]) -> JSONValor {
        ["type": "object", "properties": propriedades, "required": .textos(requeridos)]
    }

    static func declaracoesDosRecursos(_ recursos: RecursosDoDJ, comEspera: Bool) -> [DeclaracaoDeFerramenta] {
        var lista: [DeclaracaoDeFerramenta] = []
        let daBiblioteca: JSONValor = ["type": "integer", "minimum": 0, "description": "O library_index de list_library."]
        if !recursos.biblioteca.isEmpty {
            let refaz = " Refaz as transições e descarta as edições finas e as camadas de loop: faça antes de refinar."
            lista += [
                DeclaracaoDeFerramenta(nome: "list_library", descricao: "Lista a biblioteca do set: library_index, BPM, tom, energia, duração, a posição "
                    + "no plano (null se está de fora) e, nos remixes já criados, de qual faixa vieram e com que pedido.", parametros: nil),
                DeclaracaoDeFerramenta(nome: "add_track", descricao: "Põe uma faixa da biblioteca no set, em `position` (0..N; sem ela, no fim)." + refaz,
                                       parametros: objeto(["library_index": daBiblioteca, "position": ["type": "integer", "minimum": 0]], ["library_index"])),
                DeclaracaoDeFerramenta(nome: "remove_track", descricao: "Tira do set a faixa `index` do plano; ela continua na biblioteca." + refaz,
                                       parametros: objeto(["index": ["type": "integer", "minimum": 0]], ["index"])),
                DeclaracaoDeFerramenta(nome: "replace_track", descricao: "Troca a faixa `index` do plano por outra da biblioteca, como a original pelo remix dela."
                    + refaz, parametros: objeto(["index": ["type": "integer", "minimum": 0], "library_index": daBiblioteca], ["index", "library_index"])),
            ]
        }
        if recursos.sons != nil { lista += declaracoesDosLoops }
        if recursos.renderizador != nil {
            lista.append(DeclaracaoDeFerramenta(
                nome: "check_render",
                descricao: "Renderiza a transição `index` do plano de trabalho com um pouco das duas faixas em volta e mede o áudio: batida, emendas, volume, grave "
                    + "e pico. Devolve os achados (códigos RENDER_*) com o tempo no set. Leva uns segundos: use nas transições que você mudou, depois do audit_mix.",
                parametros: objeto(["index": ["type": "integer", "minimum": 0]], ["index"])))
        }
        guard let remixador = recursos.remixador, !recursos.biblioteca.isEmpty else { return lista }
        let estilo: JSONValor = ["type": "string", "enum": .textos(PlanejadorPorRegras.estilos)]
        let flags: JSONValor = ["type": "array", "items": ["type": "string"], "description": .texto("Opcional: correções do motor a desligar neste remix "
            + "(ids de remix_options). Todas entram ligadas; desligue só com um motivo musical.")]
        let bpm: JSONValor = ["type": "number", "description": "Entre 0,8 e 1,25 vez o BPM da faixa; de 0,9 a 1,12 a voz soa melhor."]
        lista += [
            DeclaracaoDeFerramenta(nome: "remix_options", descricao: "Os estilos de remix, os limites de BPM e as correções do motor (flags) com o que cada uma trata.",
                                   parametros: nil),
            DeclaracaoDeFerramenta(
                nome: "create_remix",
                descricao: "Cria um remix de uma faixa da biblioteca e o põe na biblioteca, já analisado: um planejador de remix recebe o seu `brief` e usa todas "
                    + "as ferramentas de produção. Leva minutos. Não muda o plano: troque com replace_track depois.",
                parametros: objeto([
                    "library_index": daBiblioteca, "style": estilo, "bpm": bpm,
                    "brief": ["type": "string", "description": .texto("O pedido ao planejador: a função da faixa no set, a energia, a forma (intro e outro mixáveis, "
                        + "quantos compassos), o que manter da voz e da harmonia, o grave, os vizinhos (BPM e tom).")],
                    "disable_flags": flags,
                    "sound_ids": ["type": "array", "items": ["type": "string"], "description": "Opcional: ids de sons do Catálogo para o planejador usar."],
                    "reason": ["type": "string", "description": "Por que o set precisa deste remix."],
                ], ["library_index", "style", "bpm", "brief", "reason"])),
            DeclaracaoDeFerramenta(
                nome: "open_remix",
                descricao: "Abre um remix para você mesmo escrever o plano com as ferramentas remix_*. Separa e analisa a faixa e devolve as instruções do formato, "
                    + "a análise e as skills. Um por vez; termine com finish_remix ou discard_remix.",
                parametros: objeto(["library_index": daBiblioteca, "style": estilo, "bpm": bpm, "disable_flags": flags, "reason": ["type": "string"]],
                                   ["library_index", "style", "bpm", "reason"])),
            DeclaracaoDeFerramenta(nome: "finish_remix", descricao: "Renderiza o melhor plano registrado no remix aberto e põe o resultado na biblioteca, já analisado.",
                                   parametros: nil),
            DeclaracaoDeFerramenta(nome: "discard_remix", descricao: "Desiste do remix aberto, sem renderizar.", parametros: nil),
        ]
        lista += (try? remixador.declaracoesDoRemix()) ?? []
        if comEspera {
            lista += [
                DeclaracaoDeFerramenta(nome: "wait_remix", descricao: "Espera o trabalho em curso (create_remix, open_remix, finish_remix ou uma prévia). Se voltar "
                    + "status running, chame de novo.", parametros: nil),
                DeclaracaoDeFerramenta(nome: "cancel_remix", descricao: "Cancela o trabalho em curso.", parametros: nil),
            ]
        }
        return lista
    }

    // MARK: Execução

    /// Por que a sessão ainda não pode propor o plano.
    var pendenciaDoRemix: String? {
        if let trabalho { return "\(trabalho.nome) ainda está rodando: use wait_remix ou cancel_remix antes de propor o plano" }
        return bancada == nil ? nil : "há um remix aberto: use finish_remix ou discard_remix antes de propor o plano"
    }

    func executarDosRecursos(_ call: ChamadaDeFuncao, _ obj: ObjetoJSON) async throws -> String {
        if let resposta = try await executarDosLoops(call, obj) { return resposta }
        if let resposta = try await executarDosAjudantes(call, obj) { return resposta }
        func texto(_ k: String) -> String? { if case .texto(let t)? = obj[k] { t } else { nil } }
        func erro(_ motivo: String) throws -> String { try json(["error": motivo]) }
        func anotar(_ resumo: String) { toolCalls.append(AutoMixToolCallRecord(name: call.nome, summary: resumo)) }
        func daBiblioteca() throws -> AutoMixLibraryItem { try itemDaBiblioteca(obj) }
        func pedidoDeRemix(_ brief: String) throws -> PedidoDeRemixDoSet { try self.pedidoDeRemix(obj, brief: brief) }

        switch call.nome {
        case "list_library":
            anotar("Listou a biblioteca (\(biblioteca.count) faixas)")
            return try json(["library": biblioteca.indices.map(retratoDaFaixa)])

        case "add_track":
            let item = try daBiblioteca()
            guard let nova = analisesOriginais[item.id] else { return try erro("a faixa não foi analisada") }
            guard posicaoNoPlano(item) == nil else { return try erro("a faixa já está no set") }
            var lista = try analisesDoPlano()
            let posicao = Self.inteiro(obj["position"]) ?? lista.count
            guard (0...lista.count).contains(posicao) else { return try erro("position vai de 0 a \(lista.count)") }
            lista.insert(nova, at: posicao)
            let r = try await remontar(lista)
            anotar("Pôs \(item.filename) na posição \(posicao + 1)")
            return try json(respostaDaRemontagem(r))

        case "remove_track":
            var lista = try analisesDoPlano()
            guard let i = Self.inteiro(obj["index"]), lista.indices.contains(i) else { return try erro("index fora do set") }
            guard lista.count > 2 else { return try erro("o set precisa de pelo menos 2 faixas") }
            let nome = URL(fileURLWithPath: workingPlan.tracks[i].file).lastPathComponent
            lista.remove(at: i)
            let r = try await remontar(lista)
            anotar("Tirou \(nome) do set")
            return try json(respostaDaRemontagem(r))

        case "replace_track":
            let item = try daBiblioteca()
            var lista = try analisesDoPlano()
            guard let i = Self.inteiro(obj["index"]), lista.indices.contains(i) else { return try erro("index fora do set") }
            guard let nova = analisesOriginais[item.id] else { return try erro("a faixa não foi analisada") }
            guard posicaoNoPlano(item) == nil else { return try erro("a faixa já está no set") }
            lista[i] = nova
            let r = try await remontar(lista)
            anotar("Trocou a faixa #\(i + 1) por \(item.filename)")
            return try json(respostaDaRemontagem(r))

        case "remix_options":
            let catalogo = try MotorNativo.catalogoDeFlags()
            let ligadas = remixador?.opcoes.flags ?? []
            anotar("Leu as opções de remix")
            return try json([
                "styles": PlanejadorPorRegras.estilos,
                "bpm_ratio": ["min": LimitesDoPlano.razaoDoBPM.minimo, "max": LimitesDoPlano.razaoDoBPM.maximo,
                              "comfortable_min": LimitesDoPlano.razaoConfortavelDoBPM.minimo, "comfortable_max": LimitesDoPlano.razaoConfortavelDoBPM.maximo],
                "flags": catalogo.filter { ligadas.contains($0.id) }.map {
                    ["id": $0.id, "fixes": $0.rotuloDosSintomas, "buses": $0.busesAlterados.sorted()] as [String: Any]
                },
            ] as [String: Any])

        case "create_remix":
            guard let remixador else { return try erro("os remixes estão desligados neste set") }
            let item = try daBiblioteca()
            let pedido = try pedidoDeRemix(texto("brief") ?? "")
            let (motivo, informar) = (texto("reason") ?? "", rotulado("remix de \(item.filename)"))
            return try await iniciar(call.nome) {
                let remix = try await remixador.criar(item, pedido, aoInformar: informar)
                return .aplicar { try $0.guardar(remix, ferramenta: "create_remix", motivo: motivo) }
            }

        case "open_remix":
            guard let remixador else { return try erro("os remixes estão desligados neste set") }
            guard bancada == nil else { return try erro("já há um remix aberto: termine com finish_remix ou discard_remix") }
            let item = try daBiblioteca()
            let motivo = texto("reason") ?? ""
            let pedido = try pedidoDeRemix(motivo)
            let informar = rotulado("abrindo o remix de \(item.filename)")
            return try await iniciar(call.nome) {
                let aberta = try await remixador.abrir(item, pedido, aoInformar: informar)
                return .abertura(aberta, instrucoes: await aberta.instrucoes(), motivo: motivo)
            }

        case "finish_remix":
            guard let remixador, let bancada else { return try erro("não há remix aberto") }
            let informar = rotulado("renderizando o remix de \(bancada.faixa.filename)")
            return try await iniciar(call.nome) {
                let remix = try await remixador.terminar(bancada, aoInformar: informar)
                return .aplicar { executor in
                    executor.bancada = nil
                    return try executor.guardar(remix, ferramenta: "finish_remix", motivo: bancada.pedido.pedido)
                }
            }

        case "discard_remix":
            guard let remixador, let aberta = bancada else { return try erro("não há remix aberto") }
            guard trabalho == nil else { return try erro(pendenciaDoRemix ?? "há um trabalho em curso") }
            bancada = nil
            await remixador.descartar(aberta)
            anotar("Desistiu do remix de \(aberta.faixa.filename)")
            return #"{"ok":true}"#

        case "wait_remix":
            return try await recolher()

        case "cancel_remix":
            guard let t = trabalho else { return try erro("não há trabalho em curso") }
            await cancelarTrabalho(t)
            anotar("Cancelou \(t.nome)")
            return #"{"ok":true,"cancelled":true}"#

        default:
            guard call.nome.hasPrefix(BancadaDeRemix.prefixo) else { return try erro("ferramenta desconhecida") }
            guard let bancada else { return try erro("não há remix aberto: use open_remix primeiro") }
            let nome = String(call.nome.dropFirst(BancadaDeRemix.prefixo.count))
            return try await iniciar(call.nome) {
                let r = try await bancada.executar(nome, argumentos: call.argumentos, id: call.id)
                return .aplicar { executor in
                    guard r.aceita else { return try executor.json(["error": r.texto]) }
                    executor.toolCalls.append(AutoMixToolCallRecord(name: call.nome, summary: "No remix de \(bancada.faixa.filename)"))
                    return r.texto
                }
            }
        }
    }

    func itemDaBiblioteca(_ obj: ObjetoJSON) throws -> AutoMixLibraryItem {
        guard let i = Self.inteiro(obj["library_index"]), biblioteca.indices.contains(i) else {
            throw AutoMixDomainError.invalidValue("library_index fora da biblioteca (0..\(biblioteca.count - 1))")
        }
        return biblioteca[i]
    }

    /// O pedido de um remix nos argumentos de uma ferramenta, conferido contra o catálogo e o andamento da faixa.
    func pedidoDeRemix(_ obj: ObjetoJSON, brief: String) throws -> PedidoDeRemixDoSet {
        func textos(_ k: String) -> [String] {
            guard case .lista(let itens)? = obj[k] else { return [] }
            return itens.compactMap { if case .texto(let t) = $0 { t } else { nil } }
        }
        let estilo = if case .texto(let t)? = obj["style"] { t } else { "" }
        let pedido = PedidoDeRemixDoSet(estilo: estilo, bpm: obj["bpm"]?.comoNumero ?? 0, pedido: brief,
                                        flagsDesligadas: Set(textos("disable_flags")), sons: textos("sound_ids"))
        _ = try remixador?.opcoes(para: pedido)
        if let bpm = analisesOriginais[try itemDaBiblioteca(obj).id]?.bpm, bpm > 0 {
            let razao = LimitesDoPlano.razaoDoBPM
            guard (razao.minimo...razao.maximo).contains(pedido.bpm / bpm) else {
                throw AutoMixDomainError.invalidValue(String(format: "bpm longe demais da faixa (%.1f): use entre %.0f e %.0f", bpm,
                                                             (bpm * razao.minimo).rounded(.up), (bpm * razao.maximo).rounded(.down)))
            }
        }
        return pedido
    }

    private func rotulado(_ rotulo: String) -> @Sendable (String) -> Void {
        let informar = aoInformar
        return { informar("\(rotulo): \($0)") }
    }

    // MARK: Trabalhos longos

    private func iniciar(_ nome: String, _ corpo: @escaping @Sendable () async throws -> TrabalhoDoDJ.Resultado) async throws -> String {
        if let trabalho {
            return try json(["error": "um trabalho de cada vez: \(trabalho.nome) ainda está rodando; use wait_remix"])
        }
        try Task.checkCancellation()
        trabalho = TrabalhoDoDJ(nome: nome, corpo)
        return try await recolher()
    }

    /// Espera o trabalho em curso, até `esperaMaxima`, e aplica o resultado dele. Cancelar a chamada cancela o trabalho.
    private func recolher() async throws -> String {
        guard let t = trabalho else { return try json(["error": "não há trabalho em curso"]) }
        if let esperaMaxima {
            let limite = ContinuousClock.now + esperaMaxima
            while !t.terminou, !Task.isCancelled, ContinuousClock.now < limite { try? await Task.sleep(for: .milliseconds(50)) }
            if !t.terminou, !Task.isCancelled { return try json(["status": "running", "job": t.nome, "next": "chame wait_remix"]) }
        }
        defer { trabalho = nil }
        do {
            let resultado = try await withTaskCancellationHandler { try await t.tarefa.value } onCancel: { t.tarefa.cancel() }
            switch resultado {
            case .abertura(let aberta, let instrucoes, let motivo):
                if Task.isCancelled {
                    await remixador?.descartar(aberta)
                    throw CancellationError()
                }
                bancada = aberta
                toolCalls.append(AutoMixToolCallRecord(name: "open_remix", summary: "Abriu um remix de \(aberta.faixa.filename): \(motivo)"))
                return try json(["ok": true, "instructions": instrucoes])
            case .aplicar(let aplicar):
                return try aplicar(self)
            }
        } catch is CancellationError {
            return try json(["error": "\(t.nome) foi cancelado"])
        } catch {
            return try json(["error": Pipeline.descrever(error)])
        }
    }

    /// Cancelar uma prévia ou render não fecha a bancada em que o modelo ainda pode trabalhar.
    private func cancelarTrabalho(_ t: TrabalhoDoDJ) async {
        t.tarefa.cancel()
        if case .success(.abertura(let aberta, _, _)) = await t.tarefa.result {
            await remixador?.descartar(aberta)
        }
        trabalho = nil
    }

    /// O fim da sessão entra na mesma fila das ferramentas. Espera o trabalho parar antes de descartar a bancada.
    func encerrarTrabalho() async {
        if let trabalho { await cancelarTrabalho(trabalho) }
        await encerrarAjudantes()
        // a bancada do Remixador é de quem o criou, que ainda pode renderizar o plano registrado
        if let aberta = bancada, papel == nil {
            bancada = nil
            await remixador?.descartar(aberta)
        }
    }

    // MARK: Biblioteca

    func guardar(_ remix: RemixDoSet, ferramenta: String, motivo: String) throws -> String {
        let item = remix.item
        biblioteca.append(item)
        ultimoRemix = remix
        // o remix pronto encerra o trabalho do Remixador
        if papel == .remixador { finalSummary = "Remix pronto: \(item.filename)" }
        for chave in [item.id, item.relativePath, remix.analise.file] { analisesOriginais[chave] = remix.analise }
        toolCalls.append(AutoMixToolCallRecord(name: ferramenta, summary: "Criou \(item.filename): \(motivo)"))
        var resposta = retratoDaFaixa(biblioteca.count - 1)
        resposta["ok"] = true
        resposta["verified"] = remix.aprovado.map { $0 as Any } ?? NSNull()
        resposta["failed_gates"] = remix.problemas
        resposta["warnings"] = Array(remix.avisos.prefix(6))
        resposta["next"] = "replace_track põe o remix no lugar da original"
        return try json(resposta)
    }

    private func analisesDoPlano() throws -> [AutoMixTrackAnalysis] {
        let lista = workingPlan.tracks.indices.compactMap { analise(daFaixa: $0) }
        guard lista.count == workingPlan.tracks.count else {
            throw AutoMixDomainError.invalidValue("há faixas sem análise; o set não pode ser remontado")
        }
        return lista
    }

    private func posicaoNoPlano(_ item: AutoMixLibraryItem) -> Int? {
        guard let arquivo = analisesOriginais[item.id]?.file else { return nil }
        return workingPlan.tracks.indices.first { analise(daFaixa: $0)?.file == arquivo }
    }

    private func retratoDaFaixa(_ i: Int) -> [String: Any] {
        let item = biblioteca[i]
        var o: [String: Any] = ["library_index": i, "file": item.filename, "plan_index": posicaoNoPlano(item).map { $0 as Any } ?? NSNull()]
        if let a = analisesOriginais[item.id] {
            o["bpm"] = Self.arredondar(a.bpm, 100)
            o["key"] = a.key.camelot
            o["energy"] = Self.arredondar(a.meanEnergy)
            o["duration_s"] = Self.arredondar(a.duration, 10)
        } else {
            o["analyzed"] = false
        }
        if let origem = item.remixOf { o["remix_of"] = biblioteca.firstIndex { $0.id == origem }.map { $0 as Any } ?? NSNull() }
        if let pedido = item.remixBrief { o["brief"] = pedido }
        return o
    }
}
