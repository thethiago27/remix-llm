import Foundation

/// Uma edição do plano, igual para a tela e para o chat: a timeline, o inspector, a biblioteca de loops e a ferramenta `editar_plano` falam este
/// vocabulário. Os índices são posições na lista do JSON, a partir de 0 (o `indice` de `DocumentoDoPlano.Secao`); os compassos são os do
/// plano, a partir de 1 dentro da seção.
public enum OperacaoDoPlano: Sendable, Equatable {
    // loops de uma seção
    case adicionarLoop(secao: Int, id: String, papel: PapelDoLoop? = nil, volume: Double? = nil, entra: Int? = nil, sai: Int? = nil)
    /// Outro loop no lugar, com o mesmo volume e o mesmo intervalo; sem `papel`, vale o padrão do loop novo.
    case trocarLoop(secao: Int, loop: Int, id: String, papel: PapelDoLoop? = nil)
    /// O intervalo novo do loop, na mesma seção ou em outra; `nil` é o começo e o fim da seção.
    case moverLoop(secao: Int, loop: Int, paraSecao: Int, entra: Int?, sai: Int?)
    case volumeDoLoop(secao: Int, loop: Int, Double)
    case papelDoLoop(secao: Int, loop: Int, PapelDoLoop?)
    case tirarLoop(secao: Int, loop: Int)

    // seções do arranjo
    case criarSecao(em: Int, nome: String, compassos: Int, fonte: String? = nil)
    case duplicarSecao(Int)
    /// A segunda parte começa no compasso depois de `compasso`.
    case dividirSecao(Int, depoisDoCompasso: Int)
    case apagarSecao(Int)
    case moverSecao(Int, para: Int)
    case redimensionarSecao(Int, compassos: Int)
    /// Um campo da seção; `nil` tira o campo, que volta ao padrão.
    case campoDaSecao(Int, CampoDaSecao, JSONValor?)
    /// O volume de um canal na seção, ou em todas quando `secao` é `nil`.
    case volumeDoCanal(secao: Int?, CanalDoMixer, Double)

    // batidas avulsas
    case adicionarBatida(secao: Int, id: String, compasso: Int, tempo: Double? = nil, volume: Double? = nil)
    case tirarBatida(secao: Int, batida: Int)

    // músicos (F-INSTRUMENTOS)
    /// Põe o músico na seção, no lugar do que já houver do mesmo tipo.
    case instrumento(secao: Int, InstrumentoDoPlano)
    /// Muda só estes campos do músico; ele entra na seção se ainda não estiver.
    case ajustarInstrumento(secao: Int, TipoDeInstrumento, ObjetoJSON)
    case tirarInstrumento(secao: Int, TipoDeInstrumento)
    /// Outra ideia para as camadas pedidas, nos músicos da seção ou, sem seção, no remix todo. O resto fica nota por nota igual.
    case regenerar(secao: Int?, [CamadaDaGeracao])

    // o plano inteiro
    case campoDoPlano(CampoDoPlano, JSONValor?)
}

/// Os canais do mixer que o plano guarda por seção: `volumes` tem a voz, a bateria e a harmonia originais; os chops têm o volume deles.
public enum CanalDoMixer: String, CaseIterable, Sendable, Identifiable {
    case voz, bateria, harmonia, chops

    public var id: String { rawValue }
    public var nome: String {
        switch self {
        case .voz: "Voz"
        case .bateria: "Bateria"
        case .harmonia: "Harmonia"
        case .chops: "Chops"
        }
    }

    /// O volume deste canal na seção; 1 sem o campo.
    public func volume(em secao: ObjetoJSON) -> Double {
        let guardado: JSONValor? = switch self {
        case .chops: if case .objeto(let chops)? = secao["chops"] { chops["volume"] } else { nil }
        default: if case .objeto(let volumes)? = secao["volumes"] { volumes[rawValue] } else { nil }
        }
        return guardado?.comoNumero ?? 1
    }
}

/// O texto depois das operações e o que saiu do plano por consequência (um loop que não cabe na seção encurtada, por exemplo), para a tela e o
/// chat contarem.
public struct PlanoEditado: Sendable, Equatable {
    public let texto: String
    public let ajustes: [String]
}

extension EdicaoDoPlano {
    /// Aplica as operações em ordem, todas ou nenhuma: em erro, o texto de quem chamou fica como estava. Como as outras edições, trabalha no
    /// JSON e preserva o que o app não conhece.
    public static func aplicar(_ operacoes: [OperacaoDoPlano], em texto: String) throws(ErroDeEdicao) -> PlanoEditado {
        var edicao = PlanoEmEdicao(plano: try objetoDoPlano(texto))
        for operacao in operacoes { try edicao.aplicar(operacao) }
        return PlanoEditado(texto: EscritorJSON.escrever(.objeto(edicao.plano), indentacao: 2), ajustes: edicao.ajustes)
    }

    /// O corte depois de `compasso` não se ouve: a segunda parte recomeça a `fonte` do início, então só um múltiplo do ciclo do que toca
    /// (a fonte inteira, ou o loop da voz) continua a música de onde ela estava.
    public static func corteContinua(_ secao: ObjetoJSON, depoisDoCompasso compasso: Int, compassosDaFonte: Int?) -> Bool {
        var ciclos: [Int] = []
        let fonte = compassosDaFonte ?? 0
        switch secao["vocal"] {
        case .texto("normal")?: ciclos.append(fonte)
        case .texto("loop")?:
            let loop = secao["loop_compassos"]?.comoNumero.map { Int($0) } ?? 2
            ciclos.append(fonte > 0 ? min(loop, fonte) : loop)
        case .texto("stutter")?: return false  // o picotado acelera nos dois últimos compassos de cada seção
        default: break
        }
        let pecas = if case .lista(let itens)? = secao["bateria_pecas"] { !itens.isEmpty } else { false }
        if pecas || secao["bateria_original"] == .booleano(true) || secao["harmonia_original"] == .booleano(true) { ciclos.append(fonte) }
        return ciclos.allSatisfy { $0 > 0 && compasso % $0 == 0 }
    }
}

/// O plano aberto por uma sequência de operações.
private struct PlanoEmEdicao {
    var plano: ObjetoJSON
    var ajustes: [String] = []

    // MARK: Leitura e escrita

    private func secoes() throws(ErroDeEdicao) -> [JSONValor] {
        guard case .lista(let secoes)? = plano["secoes"] else { throw .valorInvalido("'secoes' precisa ser uma lista.") }
        return secoes
    }

    private func secao(_ indice: Int) throws(ErroDeEdicao) -> ObjetoJSON {
        let secoes = try secoes()
        guard secoes.indices.contains(indice), case .objeto(let secao) = secoes[indice] else { throw .secaoInexistente(indice) }
        return secao
    }

    private mutating func gravar(_ secao: ObjetoJSON, em indice: Int) throws(ErroDeEdicao) {
        var secoes = try secoes()
        guard secoes.indices.contains(indice) else { throw .secaoInexistente(indice) }
        secoes[indice] = .objeto(secao)
        plano["secoes"] = .lista(secoes)
    }

    private static func compassos(_ secao: ObjetoJSON) throws(ErroDeEdicao) -> Int {
        guard case .inteiro(let n)? = secao["compassos"], (1...Int64(LimitesDoPlano.maximoDeCompassos)).contains(n) else {
            throw .valorInvalido("A seção precisa de 'compassos' inteiro antes desta edição.")
        }
        return Int(n)
    }

    private static func objetos(_ chave: String, em secao: ObjetoJSON) throws(ErroDeEdicao) -> [ObjetoJSON] {
        guard let valor = secao[chave], valor != .nulo else { return [] }
        guard case .lista(let itens) = valor else { throw .valorInvalido("'\(chave)' precisa ser uma lista.") }
        var objetos: [ObjetoJSON] = []
        for item in itens {
            guard case .objeto(let objeto) = item else { throw .valorInvalido("'\(chave)' precisa ser uma lista de objetos.") }
            objetos.append(objeto)
        }
        return objetos
    }

    /// A lista na seção; vazia, a chave sai, a não ser que já estivesse lá.
    private static func por(_ itens: [ObjetoJSON], em chave: String, de secao: inout ObjetoJSON) {
        secao[chave] = itens.isEmpty && secao[chave] == nil ? nil : .lista(itens.map { .objeto($0) })
    }

    private static func nome(_ secao: ObjetoJSON) -> String { if case .texto(let nome)? = secao["nome"] { nome } else { "sem nome" } }

    // MARK: Operações

    mutating func aplicar(_ operacao: OperacaoDoPlano) throws(ErroDeEdicao) {
        switch operacao {
        case .adicionarLoop(let indice, let id, let papel, let volume, let entra, let sai):
            guard !id.isEmpty else { throw .valorInvalido("O loop precisa de um ID do catálogo.") }
            var item = ObjetoJSON([("id", .texto(id))])
            if let volume { item["volume"] = .real(Self.volume(volume)) }
            if let papel { item["papel"] = .texto(papel.rawValue) }
            try por(item, entra: entra, sai: sai, naSecao: indice)
        case .trocarLoop(let indice, let loop, let id, let papel):
            guard !id.isEmpty else { throw .valorInvalido("O loop precisa de um ID do catálogo.") }
            try mudarLoop(loop, daSecao: indice) { item in
                item["id"] = .texto(id)
                item["papel"] = papel.map { .texto($0.rawValue) }
            }
        case .moverLoop(let origem, let loop, let destino, let entra, let sai):
            var daOrigem = try secao(origem)
            var loops = try Self.objetos("loops", em: daOrigem)
            guard loops.indices.contains(loop) else { throw .itemInexistente("loop", loop) }
            if origem == destino {
                try Self.intervalar(&loops[loop], entra: entra, sai: sai, compassos: try Self.compassos(daOrigem))
                try Self.conferirCruzamento(loops, em: daOrigem)
                Self.por(loops, em: "loops", de: &daOrigem)
                try gravar(daOrigem, em: origem)
            } else {
                let item = loops.remove(at: loop)
                Self.por(loops, em: "loops", de: &daOrigem)
                try gravar(daOrigem, em: origem)
                try por(item, entra: entra, sai: sai, naSecao: destino)
            }
        case .volumeDoLoop(let indice, let loop, let volume):
            try mudarLoop(loop, daSecao: indice) { $0["volume"] = .real(Self.volume(volume)) }
        case .papelDoLoop(let indice, let loop, let papel):
            try mudarLoop(loop, daSecao: indice) { $0["papel"] = papel.map { .texto($0.rawValue) } }
        case .tirarLoop(let indice, let loop):
            try tirar(loop, de: "loops", rotulo: "loop", daSecao: indice)

        case .criarSecao(let posicao, let nome, let compassos, let fonte):
            var secoes = try secoes()
            guard (0...secoes.count).contains(posicao) else { throw .secaoInexistente(posicao) }
            var nova = ObjetoJSON([("nome", .texto(nome)), ("compassos", .inteiro(Int64(try Self.tamanho(compassos))))])
            if let fonte { nova["fonte"] = .texto(fonte) }
            nova["vocal"] = "nenhum"
            secoes.insert(.objeto(nova), at: posicao)
            plano["secoes"] = .lista(secoes)
        case .duplicarSecao(let indice):
            var copia = try secao(indice)
            copia["nome"] = .texto(try nomeLivre(parecidoCom: Self.nome(copia)))
            var secoes = try secoes()
            secoes.insert(.objeto(copia), at: indice + 1)
            plano["secoes"] = .lista(secoes)
        case .dividirSecao(let indice, let compasso):
            try dividir(indice, depoisDoCompasso: compasso)
        case .apagarSecao(let indice):
            _ = try secao(indice)
            var secoes = try secoes()
            guard secoes.count > 1 else { throw .valorInvalido("O remix precisa de pelo menos uma seção.") }
            secoes.remove(at: indice)
            plano["secoes"] = .lista(secoes)
        case .moverSecao(let indice, let destino):
            var secoes = try secoes()
            guard secoes.indices.contains(indice) else { throw .secaoInexistente(indice) }
            guard secoes.indices.contains(destino) else { throw .secaoInexistente(destino) }
            secoes.insert(secoes.remove(at: indice), at: destino)
            plano["secoes"] = .lista(secoes)
        case .redimensionarSecao(let indice, let compassos):
            let novo = try Self.tamanho(compassos)
            var secao = try secao(indice)
            try recortar(&secao, para: 1...novo, de: try Self.compassos(secao))
            try gravar(secao, em: indice)
        case .campoDaSecao(let indice, let campo, let valor):
            var secao = try secao(indice)
            guard let valor else {
                guard !campo.obrigatorio else { throw .valorInvalido("'\(campo.chave)' é obrigatório na seção.") }
                secao[campo.chave] = nil
                try gravar(secao, em: indice)
                return
            }
            if campo == .compassos {
                guard let novo = valor.comoNumero, novo == novo.rounded(), abs(novo) < 1e6 else {
                    throw .valorInvalido("'compassos' não aceita \(reprDoValor(valor)).")
                }
                try aplicar(.redimensionarSecao(indice, compassos: Int(novo)))
                return
            }
            secao[campo.chave] = try EdicaoDoPlano.conferido(valor, campo.tipo, nome: campo.chave, antigo: secao[campo.chave])
            try gravar(secao, em: indice)
        case .volumeDoCanal(let indice, let canal, let volume):
            let indices = if let indice { [indice] } else { Array(try secoes().indices) }
            for i in indices { try mudarCanal(canal, para: Self.volume(volume), naSecao: i, todas: indice == nil) }

        case .adicionarBatida(let indice, let id, let compasso, let tempo, let volume):
            guard !id.isEmpty else { throw .valorInvalido("A batida precisa de um ID do catálogo.") }
            var secao = try secao(indice)
            let total = try Self.compassos(secao)
            guard (1...total).contains(compasso) else { throw .valorInvalido("O compasso da batida vai de 1 a \(total) nesta seção.") }
            var item = ObjetoJSON([("id", .texto(id)), ("compasso", .inteiro(Int64(compasso)))])
            if let tempo { item["tempo"] = EdicaoDoPlano.numero(tempo, como: nil, tipoDoSchema: .inteiro) }
            if let volume { item["volume"] = .real(Self.volume(volume)) }
            Self.por(try Self.objetos("batidas", em: secao) + [item], em: "batidas", de: &secao)
            try gravar(secao, em: indice)
        case .tirarBatida(let indice, let batida):
            try tirar(batida, de: "batidas", rotulo: "batida", daSecao: indice)

        case .instrumento(let indice, let musico):
            var secao = try secao(indice)
            var musicos = try Self.objetos("instrumentos", em: secao)
            guard case .objeto(let novo) = musico.paraDict() else { return }
            if let lugar = musicos.firstIndex(where: { $0["tipo"] == novo["tipo"] }) { musicos[lugar] = novo } else { musicos.append(novo) }
            Self.por(musicos, em: "instrumentos", de: &secao)
            try gravar(secao, em: indice)
        case .ajustarInstrumento(let indice, let tipo, let ajustes):
            var secao = try secao(indice)
            var musicos = try Self.objetos("instrumentos", em: secao)
            let lugar = musicos.firstIndex { $0["tipo"] == .texto(tipo.rawValue) } ?? musicos.endIndex
            if lugar == musicos.endIndex { musicos.append(ObjetoJSON([("tipo", .texto(tipo.rawValue))])) }
            for (chave, valor) in ajustes.pares { musicos[lugar][chave] = valor }
            Self.por(musicos, em: "instrumentos", de: &secao)
            try gravar(secao, em: indice)
        case .tirarInstrumento(let indice, let tipo):
            let musicos = try Self.objetos("instrumentos", em: try secao(indice))
            guard let lugar = musicos.firstIndex(where: { $0["tipo"] == .texto(tipo.rawValue) }) else {
                throw .valorInvalido("A seção \(Self.nome(try secao(indice))) não tem um músico de \(tipo.rotulo.lowercased()).")
            }
            try tirar(lugar, de: "instrumentos", rotulo: "músico", daSecao: indice)
        case .regenerar(let indice, let camadas): try regenerar(camadas, naSecao: indice)

        case .campoDoPlano(let campo, let valor):
            guard let valor else {
                guard campo != .bpm else { throw .valorInvalido("'bpm' é obrigatório no plano.") }
                plano[campo.rawValue] = nil
                return
            }
            plano[campo.rawValue] = try EdicaoDoPlano.conferido(valor, campo.tipo, nome: campo.rawValue, antigo: plano[campo.rawValue])
        }
    }

    // MARK: Músicos

    private mutating func regenerar(_ camadas: [CamadaDaGeracao], naSecao indice: Int?) throws(ErroDeEdicao) {
        guard !camadas.isEmpty else { throw .valorInvalido("Diga a camada para gerar de novo.") }
        let daRaiz = MementoDeSementes(json: plano["memento"])
        var mudou = false
        let onde = if let indice { [indice] } else { Array(try secoes().indices) }
        for i in onde {
            var secao = try secao(i)
            var musicos = try Self.objetos("instrumentos", em: secao)
            for k in musicos.indices {
                guard case .texto(let t)? = musicos[k]["tipo"], let tipo = TipoDeInstrumento(rawValue: t) else { continue }
                let dele = camadas.filter { (tipo.camadas + [.toque]).contains($0) }
                guard !dele.isEmpty else { continue }
                let memento = MementoDeSementes(json: musicos[k]["memento"])
                // no remix todo, a escolha da raiz volta a valer nas seções que tinham a própria
                musicos[k]["memento"] = (indice == nil ? memento.sem(dele) : memento.sobrescrito(por: daRaiz.sobrescrito(por: memento).regenerando(dele))).paraDict()
                mudou = true
            }
            guard !musicos.isEmpty else { continue }
            Self.por(musicos, em: "instrumentos", de: &secao)
            try gravar(secao, em: i)
        }
        guard mudou else { throw .valorInvalido("Nenhum músico \(indice == nil ? "do remix" : "desta seção") tem o que gerar de novo aí.") }
        if indice == nil { plano["memento"] = daRaiz.sobrescrito(por: daRaiz.regenerando(camadas)).paraDict() }
    }

    // MARK: Loops

    private mutating func mudarLoop(_ loop: Int, daSecao indice: Int, _ mudar: (inout ObjetoJSON) -> Void) throws(ErroDeEdicao) {
        var secao = try secao(indice)
        var loops = try Self.objetos("loops", em: secao)
        guard loops.indices.contains(loop) else { throw .itemInexistente("loop", loop) }
        mudar(&loops[loop])
        try Self.conferirCruzamento(loops, em: secao)
        Self.por(loops, em: "loops", de: &secao)
        try gravar(secao, em: indice)
    }

    /// Põe o loop na seção, com o intervalo pedido, se ainda cabe um.
    private mutating func por(_ item: ObjetoJSON, entra: Int?, sai: Int?, naSecao indice: Int) throws(ErroDeEdicao) {
        var secao = try secao(indice), item = item
        var loops = try Self.objetos("loops", em: secao)
        guard loops.count < LimitesDoPlano.maximoDeLoops else {
            throw .valorInvalido("A seção \(Self.nome(secao)) já tem \(LimitesDoPlano.maximoDeLoops) loops, o máximo.")
        }
        try Self.intervalar(&item, entra: entra, sai: sai, compassos: try Self.compassos(secao))
        loops.append(item)
        try Self.conferirCruzamento(loops, em: secao)
        Self.por(loops, em: "loops", de: &secao)
        try gravar(secao, em: indice)
    }

    private mutating func tirar(_ posicao: Int, de chave: String, rotulo: String, daSecao indice: Int) throws(ErroDeEdicao) {
        var secao = try secao(indice)
        var itens = try Self.objetos(chave, em: secao)
        guard itens.indices.contains(posicao) else { throw .itemInexistente(rotulo, posicao) }
        itens.remove(at: posicao)
        secao[chave] = itens.isEmpty ? nil : .lista(itens.map { .objeto($0) })
        try gravar(secao, em: indice)
    }

    /// `entra` e `sai` no item. O começo e o fim da seção ficam sem o campo: assim o loop acompanha a seção quando ela muda de tamanho.
    private static func intervalar(_ item: inout ObjetoJSON, entra: Int?, sai: Int?, compassos: Int) throws(ErroDeEdicao) {
        let inicio = entra ?? 1, fim = sai ?? compassos
        guard (1...compassos).contains(inicio), (inicio...max(inicio, compassos)).contains(fim) else {
            throw .valorInvalido("O loop vai do compasso 1 ao \(compassos) nesta seção, e entra antes de sair (recebi de \(inicio) a \(fim)).")
        }
        item["entra"] = inicio == 1 ? nil : .inteiro(Int64(inicio))
        item["sai"] = fim == compassos ? nil : .inteiro(Int64(fim))
    }

    private static func intervalo(_ item: ObjetoJSON, compassos: Int) -> ClosedRange<Int> {
        func numero(_ chave: String) -> Int? { if case .inteiro(let n)? = item[chave] { Int(clamping: n) } else { nil } }
        return LoopDoPlano(id: "", entra: numero("entra"), sai: numero("sai")).intervalo(naSecaoDe: compassos)
    }

    /// O mesmo loop não toca por cima dele mesmo.
    private static func conferirCruzamento(_ loops: [ObjetoJSON], em secao: ObjetoJSON) throws(ErroDeEdicao) {
        let compassos = try compassos(secao)
        for (i, um) in loops.enumerated() {
            for outro in loops[(i + 1)...] where um["id"] == outro["id"] && intervalo(um, compassos: compassos).overlaps(intervalo(outro, compassos: compassos)) {
                throw .valorInvalido("Este loop já toca nestes compassos da seção \(nome(secao)).")
            }
        }
    }

    // MARK: Seções

    private static func tamanho(_ compassos: Int) throws(ErroDeEdicao) -> Int {
        guard LimitesDoPlano.compassosDaSecao.contains(compassos), compassos % LimitesDoPlano.passoDaSecao == 0 else {
            throw .valorInvalido("Uma seção tem de 4 a 32 compassos, de 4 em 4 (recebi \(compassos)).")
        }
        return compassos
    }

    /// "drop 1" vira "drop 2", ou o primeiro número que nenhuma seção usa.
    private func nomeLivre(parecidoCom nome: String) throws(ErroDeEdicao) -> String {
        let usados = Set(try secoes().map { if case .objeto(let secao) = $0 { Self.nome(secao) } else { "" } })
        let partes = nome.split(separator: " ")
        let temNumero = partes.count > 1 && partes.last.flatMap { Int($0) } != nil
        let base = temNumero ? partes.dropLast().joined(separator: " ") : nome
        var numero = temNumero ? (partes.last.flatMap { Int($0) } ?? 1) + 1 : 2
        while usados.contains("\(base) \(numero)") { numero += 1 }
        return "\(base) \(numero)"
    }

    /// Deixa a seção só com os `compassos` do intervalo, e os loops e as batidas com o que cabe nele.
    private mutating func recortar(_ secao: inout ObjetoJSON, para compassos: ClosedRange<Int>, de total: Int, avisar: Bool = true) throws(ErroDeEdicao) {
        let tamanho = compassos.count
        var tirados = 0
        var loops: [ObjetoJSON] = []
        for var item in try Self.objetos("loops", em: secao) {
            let toca = Self.intervalo(item, compassos: total)
            // o loop sem `sai` vai até o fim da seção, também quando ela cresce
            let fim = item["sai"] == nil || item["sai"] == .nulo ? max(toca.upperBound, compassos.upperBound) : toca.upperBound
            guard toca.lowerBound <= compassos.upperBound, fim >= compassos.lowerBound else { tirados += 1; continue }
            try Self.intervalar(&item, entra: max(toca.lowerBound, compassos.lowerBound) - compassos.lowerBound + 1,
                                sai: min(fim, compassos.upperBound) - compassos.lowerBound + 1, compassos: tamanho)
            loops.append(item)
        }
        var batidasTiradas = 0
        var batidas: [ObjetoJSON] = []
        for var item in try Self.objetos("batidas", em: secao) {
            guard case .inteiro(let c)? = item["compasso"] else { batidas.append(item); continue }
            guard compassos.contains(Int(clamping: c)) else { batidasTiradas += 1; continue }
            item["compasso"] = .inteiro(c - Int64(compassos.lowerBound) + 1)
            batidas.append(item)
        }
        if secao["loops"] != nil, secao["loops"] != .nulo { secao["loops"] = loops.isEmpty ? nil : .lista(loops.map { .objeto($0) }) }
        if secao["batidas"] != nil, secao["batidas"] != .nulo { secao["batidas"] = batidas.isEmpty ? nil : .lista(batidas.map { .objeto($0) }) }
        secao["compassos"] = .inteiro(Int64(tamanho))
        guard avisar else { return }
        if tirados > 0 { ajustes.append("\(Self.nome(secao)): \(tirados) loop(s) saíram, porque só tocavam nos compassos cortados.") }
        if batidasTiradas > 0 { ajustes.append("\(Self.nome(secao)): \(batidasTiradas) batida(s) saíram, porque caíam nos compassos cortados.") }
    }

    private mutating func dividir(_ indice: Int, depoisDoCompasso compasso: Int) throws(ErroDeEdicao) {
        let inteira = try secao(indice)
        let total = try Self.compassos(inteira)
        guard compasso > 0, compasso < total else { throw .valorInvalido("O corte precisa cair dentro da seção, de 4 em 4 compassos.") }
        _ = try Self.tamanho(compasso)
        _ = try Self.tamanho(total - compasso)
        var primeira = inteira, segunda = inteira
        try recortar(&primeira, para: 1...compasso, de: total, avisar: false)
        try recortar(&segunda, para: (compasso + 1)...total, de: total, avisar: false)
        // o que age no fim da seção fica só na parte que tem o fim
        primeira["breque"] = nil
        if case .lista(let fx)? = primeira["fx"] {
            primeira["fx"] = .lista(fx.filter { $0 != "pausa_antes_do_drop" && $0 != "parada_de_fita" })
        }
        segunda["nome"] = .texto(try nomeLivre(parecidoCom: Self.nome(inteira)))
        var secoes = try secoes()
        secoes[indice] = .objeto(primeira)
        secoes.insert(.objeto(segunda), at: indice + 1)
        plano["secoes"] = .lista(secoes)
    }

    // MARK: Volumes

    /// O volume no passo de 0,01, dentro dos limites do plano.
    private static func volume(_ pedido: Double) -> Double {
        let faixa = LimitesDoPlano.faixaDoVolume
        let limitado = pedido.isFinite ? min(faixa.maximo, max(faixa.minimo, pedido)) : 1
        return (limitado * 100).rounded() / 100
    }

    /// O volume 1 é o padrão, e sai do plano. Em todas as seções de uma vez, as que não têm chops ficam como estão.
    private mutating func mudarCanal(_ canal: CanalDoMixer, para volume: Double, naSecao indice: Int, todas: Bool) throws(ErroDeEdicao) {
        var secao = try secao(indice)
        if canal == .chops {
            guard case .objeto(var chops)? = secao["chops"] else {
                if todas { return }
                throw .valorInvalido("A seção \(Self.nome(secao)) não tem chops.")
            }
            chops["volume"] = volume == 1 ? nil : .real(volume)
            secao["chops"] = .objeto(chops)
        } else {
            var volumes = if case .objeto(let volumes)? = secao["volumes"] { volumes } else { ObjetoJSON() }
            volumes[canal.rawValue] = volume == 1 ? nil : .real(volume)
            secao["volumes"] = volumes.count == 0 ? nil : .objeto(volumes)
        }
        try gravar(secao, em: indice)
    }
}
