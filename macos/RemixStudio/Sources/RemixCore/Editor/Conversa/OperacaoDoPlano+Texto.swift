import Foundation

// O vocabulário de edição em JSON, para o `editar_plano` do chat, e em frases, para o cartão da proposta e o menu Desfazer. Fora do código as
// posições contam de 1: a seção 1 é a primeira.

extension OperacaoDoPlano {
    /// Os nomes de `op` no `editar_plano`, com os campos de cada uma.
    static let formatos: [(op: String, campos: String)] = [
        ("adicionar_loop", "secao, id, papel?, volume?, entra?, sai?"),
        ("trocar_loop", "secao, loop, id, papel?"),
        ("mover_loop", "secao, loop, para_secao?, entra?, sai?"),
        ("volume_do_loop", "secao, loop, volume"),
        ("papel_do_loop", "secao, loop, papel"),
        ("tirar_loop", "secao, loop"),
        ("criar_secao", "posicao, nome, compassos, fonte?"),
        ("duplicar_secao", "secao"),
        ("dividir_secao", "secao, compasso (o último da primeira parte)"),
        ("apagar_secao", "secao"),
        ("mover_secao", "secao, posicao"),
        ("redimensionar_secao", "secao, compassos"),
        ("campo_da_secao", "secao, campo, valor (sem valor, o campo sai)"),
        ("volume_do_canal", "canal, volume, secao? (sem secao, em todas)"),
        ("adicionar_batida", "secao, id, compasso, tempo?, volume?"),
        ("tirar_batida", "secao, batida"),
        ("instrumento_da_secao", "secao, tipo, timbre?, estilo?, complexidade?, intensidade?, viradas?, segue?, volume? (muda só o que vier; sem músico do tipo, ele entra)"),
        ("tirar_instrumento", "secao, tipo"),
        ("regenerar_camada", "camada, secao? (sem secao, no remix todo; o resto não muda)"),
        ("campo_do_plano", "campo, valor (sem valor, o campo sai)"),
    ]

    /// Os campos que o `campo_da_secao` troca. Loops, batidas, volumes, nome e tamanho têm operação própria ou são texto simples.
    static let camposDaSecaoNoChat: [CampoDaSecao] = [.nome, .fonte, .vocal, .loopCompassos, .bateriaOriginal, .harmoniaOriginal, .bateriaPecas, .fx,
                                                      .chops, .breque]

    static func ler(_ valor: JSONValor) throws(ErroDeEdicao) -> OperacaoDoPlano {
        guard case .objeto(let objeto) = valor else { throw .valorInvalido("Cada operação é um objeto com 'op'.") }
        let c = CamposDaOperacao(objeto: objeto)
        let op = try c.texto("op")
        switch op {
        case "adicionar_loop":
            return .adicionarLoop(secao: try c.posicao("secao"), id: try c.texto("id"), papel: try c.papel(), volume: try c.numeroSeHouver("volume"),
                                  entra: try c.inteiroSeHouver("entra"), sai: try c.inteiroSeHouver("sai"))
        case "trocar_loop": return .trocarLoop(secao: try c.posicao("secao"), loop: try c.posicao("loop"), id: try c.texto("id"), papel: try c.papel())
        case "mover_loop":
            let secao = try c.posicao("secao")
            return .moverLoop(secao: secao, loop: try c.posicao("loop"), paraSecao: try c.posicaoSeHouver("para_secao") ?? secao,
                              entra: try c.inteiroSeHouver("entra"), sai: try c.inteiroSeHouver("sai"))
        case "volume_do_loop": return .volumeDoLoop(secao: try c.posicao("secao"), loop: try c.posicao("loop"), try c.numero("volume"))
        case "papel_do_loop": return .papelDoLoop(secao: try c.posicao("secao"), loop: try c.posicao("loop"), try c.papel())
        case "tirar_loop": return .tirarLoop(secao: try c.posicao("secao"), loop: try c.posicao("loop"))
        case "criar_secao":
            return .criarSecao(em: try c.posicao("posicao"), nome: try c.texto("nome"), compassos: try c.inteiro("compassos"),
                               fonte: try c.textoSeHouver("fonte"))
        case "duplicar_secao": return .duplicarSecao(try c.posicao("secao"))
        case "dividir_secao": return .dividirSecao(try c.posicao("secao"), depoisDoCompasso: try c.inteiro("compasso"))
        case "apagar_secao": return .apagarSecao(try c.posicao("secao"))
        case "mover_secao": return .moverSecao(try c.posicao("secao"), para: try c.posicao("posicao"))
        case "redimensionar_secao": return .redimensionarSecao(try c.posicao("secao"), compassos: try c.inteiro("compassos"))
        case "campo_da_secao":
            let nome = try c.texto("campo")
            guard let campo = camposDaSecaoNoChat.first(where: { $0.chave == nome }) else {
                throw .valorInvalido("'campo' é um de \(camposDaSecaoNoChat.map(\.chave).joined(separator: ", ")) (recebi '\(nome)').")
            }
            return .campoDaSecao(try c.posicao("secao"), campo, c.valor())
        case "volume_do_canal":
            let nome = try c.texto("canal")
            guard let canal = CanalDoMixer(rawValue: nome) else {
                throw .valorInvalido("'canal' é um de \(CanalDoMixer.allCases.map(\.rawValue).joined(separator: ", ")) (recebi '\(nome)').")
            }
            return .volumeDoCanal(secao: try c.posicaoSeHouver("secao"), canal, try c.numero("volume"))
        case "adicionar_batida":
            return .adicionarBatida(secao: try c.posicao("secao"), id: try c.texto("id"), compasso: try c.inteiro("compasso"),
                                    tempo: try c.numeroSeHouver("tempo"), volume: try c.numeroSeHouver("volume"))
        case "tirar_batida": return .tirarBatida(secao: try c.posicao("secao"), batida: try c.posicao("batida"))
        case "instrumento_da_secao": return .ajustarInstrumento(secao: try c.posicao("secao"), try c.tipoDeInstrumento(), c.ajustesDoInstrumento())
        case "tirar_instrumento": return .tirarInstrumento(secao: try c.posicao("secao"), try c.tipoDeInstrumento())
        case "regenerar_camada":
            let nome = try c.texto("camada")
            guard let camada = CamadaDaGeracao(rawValue: nome) else {
                throw .valorInvalido("'camada' é uma de \(CamadaDaGeracao.allCases.map(\.rawValue).joined(separator: ", ")) (recebi '\(nome)').")
            }
            return .regenerar(secao: try c.posicaoSeHouver("secao"), [camada])
        case "campo_do_plano":
            let nome = try c.texto("campo")
            guard let campo = CampoDoPlano(rawValue: nome) else {
                throw .valorInvalido("'campo' é um de \(CampoDoPlano.allCases.map(\.rawValue).joined(separator: ", ")) (recebi '\(nome)').")
            }
            return .campoDoPlano(campo, c.valor())
        default:
            throw .valorInvalido("'op' é uma de \(formatos.map(\.op).joined(separator: ", ")) (recebi '\(op)').")
        }
    }

    /// O nome curto, para o menu Editar ▸ Desfazer.
    public var nome: String {
        switch self {
        case .adicionarLoop: "adicionar loop"
        case .trocarLoop: "trocar loop"
        case .moverLoop: "mover loop"
        case .volumeDoLoop: "volume do loop"
        case .papelDoLoop: "papel do loop"
        case .tirarLoop: "tirar loop"
        case .criarSecao: "criar seção"
        case .duplicarSecao: "duplicar seção"
        case .dividirSecao: "dividir seção"
        case .apagarSecao: "apagar seção"
        case .moverSecao: "mover seção"
        case .redimensionarSecao: "tamanho da seção"
        case .campoDaSecao(_, let campo, _): campo.rotulo.lowercased() + " da seção"
        case .volumeDoCanal(_, let canal, _): "volume de \(canal.nome.lowercased())"
        case .adicionarBatida: "adicionar batida"
        case .tirarBatida: "tirar batida"
        case .instrumento(_, let musico): musico.tipo.rotulo.lowercased()
        case .ajustarInstrumento(_, let tipo, _): tipo.rotulo.lowercased()
        case .tirarInstrumento(_, let tipo): "tirar \(tipo.rotulo.lowercased())"
        case .regenerar(_, let camadas): "gerar de novo: \(camadas.map { $0.rotulo.lowercased() }.joined(separator: ", "))"
        case .campoDoPlano(let campo, _): campo.rotulo
        }
    }

    /// A frase do que a operação faz no plano de `documento`, antes de ela ser aplicada. `nomeDoSom` troca o ID pelo nome no catálogo.
    func descricao(em documento: DocumentoDoPlano, nomeDoSom: (String) -> String) -> String {
        func objeto(_ indice: Int) -> ObjetoJSON? { documento.secoes.first { $0.indice == indice }?.objeto }
        func secao(_ indice: Int) -> String {
            documento.secoes.first { $0.indice == indice }.map { "Seção \(indice + 1) (\($0.nome))" } ?? "Seção \(indice + 1)"
        }
        func som(_ chave: String, _ indice: Int, _ posicao: Int) -> String {
            guard case .lista(let itens)? = objeto(indice)?[chave], itens.indices.contains(posicao), case .texto(let id)? = itens[posicao].campo("id") else {
                return "item \(posicao + 1)"
            }
            return "“\(nomeDoSom(id))”"
        }
        func compassos(_ entra: Int?, _ sai: Int?) -> String {
            switch (entra, sai) {
            case (nil, nil): "na seção inteira"
            case (let entra?, nil): "do compasso \(entra) ao fim"
            case (let entra, let sai?): "do compasso \(entra ?? 1) ao \(sai)"
            }
        }
        func texto(_ valor: JSONValor?) -> String {
            switch valor {
            case nil, .nulo?: "padrão"
            case .texto(let t)?: t
            case .booleano(let b)?: b ? "ligado" : "desligado"
            case .inteiro(let n)?: String(n)
            case .real(let x)?: TextoDoLint.numero(x)
            case let outro?: EscritorJSON.escrever(outro, indentacao: nil)
            }
        }
        switch self {
        case .adicionarLoop(let indice, let id, let papel, let volume, let entra, let sai):
            return "\(secao(indice)): entra “\(nomeDoSom(id))”\(papel.map { " (\($0.rawValue))" } ?? ""), \(compassos(entra, sai))"
                + (volume.map { ", \(TextoDoVolume.decibeis($0))" } ?? "")
        case .trocarLoop(let indice, let loop, let id, _): return "\(secao(indice)): \(som("loops", indice, loop)) dá lugar a “\(nomeDoSom(id))”"
        case .moverLoop(let indice, let loop, let destino, let entra, let sai):
            let inicio = destino == indice ? "\(secao(indice)): \(som("loops", indice, loop)) toca " : "\(som("loops", indice, loop)) vai para a \(secao(destino).lowercased()), "
            return inicio + compassos(entra, sai)
        case .volumeDoLoop(let indice, let loop, let volume): return "\(secao(indice)): \(som("loops", indice, loop)) em \(TextoDoVolume.decibeis(volume))"
        case .papelDoLoop(let indice, let loop, let papel): return "\(secao(indice)): \(som("loops", indice, loop)) como \(papel?.rawValue ?? "o papel do loop")"
        case .tirarLoop(let indice, let loop): return "\(secao(indice)): sai \(som("loops", indice, loop))"
        case .criarSecao(let posicao, let nome, let tamanho, let fonte):
            return "Seção nova “\(nome)” na posição \(posicao + 1), \(tamanho) compassos\(fonte.map { ", fonte \($0)" } ?? "")"
        case .duplicarSecao(let indice): return "\(secao(indice)) duplicada"
        case .dividirSecao(let indice, let compasso): return "\(secao(indice)) dividida depois do compasso \(compasso)"
        case .apagarSecao(let indice): return "\(secao(indice)) apagada"
        case .moverSecao(let indice, let destino): return "\(secao(indice)) vai para a posição \(destino + 1)"
        case .redimensionarSecao(let indice, let tamanho): return "\(secao(indice)) passa a ter \(tamanho) compassos"
        case .campoDaSecao(let indice, let campo, let valor): return "\(secao(indice)): \(campo.rotulo.lowercased()): \(texto(valor))"
        case .volumeDoCanal(let indice, let canal, let volume):
            return "\(indice.map { secao($0) } ?? "Todas as seções"): \(canal.nome.lowercased()) em \(TextoDoVolume.decibeis(volume))"
        case .adicionarBatida(let indice, let id, let compasso, let tempo, _):
            return "\(secao(indice)): batida “\(nomeDoSom(id))” no compasso \(compasso), tempo \(TextoDoLint.numero(tempo ?? 1))"
        case .tirarBatida(let indice, let batida): return "\(secao(indice)): sai a batida \(som("batidas", indice, batida))"
        case .instrumento(let indice, let musico):
            return "\(secao(indice)): \(musico.tipo.rotulo.lowercased()) com \(musico.timbre.map { TipoDeInstrumento.rotulo(doTimbre: $0).lowercased() } ?? "o timbre do estilo")"
        case .ajustarInstrumento(let indice, let tipo, let ajustes):
            let mudancas = ajustes.pares.map { "\($0.chave) \(texto($0.valor))" }.joined(separator: ", ")
            return "\(secao(indice)): \(tipo.rotulo.lowercased())" + (mudancas.isEmpty ? " tocando nos acordes da seção" : ": \(mudancas)")
        case .tirarInstrumento(let indice, let tipo): return "\(secao(indice)): sai \(tipo.rotulo.lowercased())"
        case .regenerar(let indice, let camadas):
            return "\(indice.map { secao($0) } ?? "Remix todo"): outra ideia para \(camadas.map { $0.rotulo.lowercased() }.joined(separator: ", "))"
        case .campoDoPlano(let campo, let valor): return "\(campo.rotulo): \(texto(valor))"
        }
    }
}

/// O volume do plano (1 é o original) em decibéis, com a vírgula do pt-BR.
public enum TextoDoVolume {
    public static func decibeis(_ volume: Double) -> String {
        guard volume.isFinite, volume > 0 else { return "mudo" }
        let db = 20 * log10(volume)
        return (abs(db) < 0.05 ? "0,0" : String(format: "%+.1f", db).replacingOccurrences(of: ".", with: ",")) + " dB"
    }
}

extension CampoDaSecao {
    /// O nome do campo na tela.
    public var rotulo: String {
        switch self {
        case .fonte: "Fonte"
        case .vocal: "Voz"
        case .loopCompassos: "Trecho repetido da voz"
        case .bateriaOriginal: "Bateria original"
        case .harmoniaOriginal: "Harmonia original"
        case .fx: "Efeitos"
        case .loops: "Loops"
        case .nome: "Nome"
        case .compassos: "Compassos"
        case .chops: "Chops"
        case .breque: "Breque"
        case .bateriaPecas: "Peças da bateria"
        case .batidas: "Batidas"
        case .volumes: "Volumes"
        }
    }
}

extension CampoDoPlano: CaseIterable {
    public static let allCases: [CampoDoPlano] = [.bpm, .kit, .transporSemitons, .swing]

    /// O nome do campo na tela.
    public var rotulo: String {
        switch self {
        case .bpm: "BPM"
        case .kit: "Kit"
        case .transporSemitons: "Transposição"
        case .swing: "Swing"
        }
    }
}

/// Os campos de uma operação do chat, conferidos: posições de 1, inteiros que aceitam 4 e 4.0, e o valor solto em JSON ou em texto.
private struct CamposDaOperacao {
    let objeto: ObjetoJSON

    private func campo(_ chave: String) -> JSONValor? {
        guard let valor = objeto[chave], valor != .nulo else { return nil }
        return valor
    }

    func textoSeHouver(_ chave: String) throws(ErroDeEdicao) -> String? {
        guard let valor = campo(chave) else { return nil }
        guard case .texto(let texto) = valor else { throw .valorInvalido("'\(chave)' é um texto.") }
        return texto.isEmpty ? nil : texto
    }

    func texto(_ chave: String) throws(ErroDeEdicao) -> String {
        guard let texto = try textoSeHouver(chave) else { throw .valorInvalido("Falta '\(chave)'.") }
        return texto
    }

    func numeroSeHouver(_ chave: String) throws(ErroDeEdicao) -> Double? {
        guard let valor = campo(chave) else { return nil }
        guard let numero = valor.comoNumero, numero.isFinite else { throw .valorInvalido("'\(chave)' é um número.") }
        return numero
    }

    func numero(_ chave: String) throws(ErroDeEdicao) -> Double {
        guard let numero = try numeroSeHouver(chave) else { throw .valorInvalido("Falta '\(chave)'.") }
        return numero
    }

    func inteiroSeHouver(_ chave: String) throws(ErroDeEdicao) -> Int? {
        guard let numero = try numeroSeHouver(chave) else { return nil }
        guard let inteiro = Int(exactly: numero) else { throw .valorInvalido("'\(chave)' é um número inteiro.") }
        return inteiro
    }

    func inteiro(_ chave: String) throws(ErroDeEdicao) -> Int {
        guard let inteiro = try inteiroSeHouver(chave) else { throw .valorInvalido("Falta '\(chave)'.") }
        return inteiro
    }

    /// Uma posição contada de 1, devolvida contando de 0.
    func posicaoSeHouver(_ chave: String) throws(ErroDeEdicao) -> Int? {
        guard let numero = try inteiroSeHouver(chave) else { return nil }
        guard numero >= 1 else { throw .valorInvalido("'\(chave)' conta de 1.") }
        return numero - 1
    }

    func posicao(_ chave: String) throws(ErroDeEdicao) -> Int {
        guard let posicao = try posicaoSeHouver(chave) else { throw .valorInvalido("Falta '\(chave)'.") }
        return posicao
    }

    func papel() throws(ErroDeEdicao) -> PapelDoLoop? {
        guard let nome = try textoSeHouver("papel") else { return nil }
        guard let papel = PapelDoLoop(rawValue: nome) else {
            throw .valorInvalido("'papel' é um de \(PapelDoLoop.allCases.map(\.rawValue).joined(separator: ", ")) (recebi '\(nome)').")
        }
        return papel
    }

    func tipoDeInstrumento() throws(ErroDeEdicao) -> TipoDeInstrumento {
        let nome = try texto("tipo")
        guard let tipo = TipoDeInstrumento(rawValue: nome), TipoDeInstrumento.disponiveis.contains(tipo) else {
            throw .valorInvalido("'tipo' é um de \(TipoDeInstrumento.disponiveis.map(\.rawValue).joined(separator: ", ")) (recebi '\(nome)').")
        }
        return tipo
    }

    /// Os campos do músico que vieram; a validação do plano confere os valores.
    func ajustesDoInstrumento() -> ObjetoJSON {
        ObjetoJSON(["timbre", "estilo", "complexidade", "intensidade", "viradas", "segue", "volume"].compactMap { chave in
            guard let valor = campo(chave) else { return nil }
            // o modelo às vezes manda 70.0 onde o plano pede 70
            if chave != "volume", let numero = valor.comoNumero, let inteiro = Int64(exactly: numero) { return (chave, .inteiro(inteiro)) }
            return (chave, valor)
        })
    }

    /// `valor` vem como texto (os esquemas de ferramenta pedem um tipo só): um JSON dentro do texto vale por ele, e o resto é texto mesmo.
    func valor() -> JSONValor? {
        guard let valor = campo("valor") else { return nil }
        guard case .texto(let texto) = valor else { return valor }
        let lido = (try? LeitorJSON.ler(texto)) ?? .texto(texto)
        return lido == .nulo ? nil : lido
    }
}
