/// As quatro linhas da grade de passos, que tocam no bus `bateria` (Requisito 4.1).
public enum LinhaDaBateria: String, CaseIterable, Sendable { case kick, clap, hat, perc }

/// Os campos de uma seção que a grade e o inspector editam (Requisitos 4 e 5.1).
public enum CampoDaSecao: Sendable, Equatable {
    case fonte, vocal, loopCompassos, bateriaOriginal, harmoniaOriginal
    case baixoPadrao, baixoTimbre, baixoSeguirOriginal, baixoVolume
    case fx
    case padrao(LinhaDaBateria)
}

/// Os campos do plano inteiro que o inspector edita (Requisito 5.3).
public enum CampoDoPlano: String, Sendable { case bpm, kit, transporSemitons = "transpor_semitons", swing }

/// O tipo de um número que falta no objeto, pelo schema do plano (Requisito 5.7).
public enum TipoNumerico: Sendable { case inteiro, real }

public enum ErroDeEdicao: Error, Equatable, Sendable {
    case jsonInvalido(mensagem: String, linha: Int, coluna: Int)
    case secaoInexistente(Int)
    case valorInvalido(String)
}

/// A edição que preserva o JSON (E5, Requisito 6): lê o texto com o `LeitorJSON`, troca só o valor do campo no `JSONValor` e escreve na Forma
/// Canônica com o `EscritorJSON`. Nunca passa pelo `Plano` (Requisito 6.2), então `formato`, `grave`, chaves que o app não conhece, a ordem das
/// chaves e a escrita dos números ficam. Em erro, nada é devolvido, e o texto de quem chamou fica como estava.
public enum EdicaoDoPlano {
    public static func trocar(_ campo: CampoDaSecao, daSecao indice: Int, por valor: JSONValor, em texto: String) throws(ErroDeEdicao) -> String {
        var plano = try objetoDoPlano(texto)
        guard case .lista(var secoes)? = plano["secoes"], secoes.indices.contains(indice), case .objeto(var secao) = secoes[indice] else {
            throw .secaoInexistente(indice)
        }
        let (pai, chave) = campo.chave
        if let pai {
            // `baixo` é campo do formato: ausente ou nulo, vira um objeto com o campo pedido (Requisito 5.5)
            var filho: ObjetoJSON
            switch secao[pai] {
            case .objeto(let existente)?: filho = existente
            case nil, .nulo?: filho = ObjetoJSON()
            default: throw .valorInvalido("secoes[\(indice)].\(pai) precisa ser um objeto para editar '\(chave)'.")
            }
            filho[chave] = try conferido(valor, campo.tipo, nome: "\(pai).\(chave)", antigo: filho[chave])
            secao[pai] = .objeto(filho)
        } else {
            secao[chave] = try conferido(valor, campo.tipo, nome: chave, antigo: secao[chave])
        }
        secoes[indice] = .objeto(secao)
        plano["secoes"] = .lista(secoes)
        return EscritorJSON.escrever(.objeto(plano), indentacao: 2)
    }

    public static func trocar(_ campo: CampoDoPlano, por valor: JSONValor, em texto: String) throws(ErroDeEdicao) -> String {
        var plano = try objetoDoPlano(texto)
        plano[campo.rawValue] = try conferido(valor, campo.tipo, nome: campo.rawValue, antigo: plano[campo.rawValue])
        return EscritorJSON.escrever(.objeto(plano), indentacao: 2)
    }

    /// O número no tipo JSON certo (Requisito 5.7): inteiro continua inteiro quando o novo é inteiro; real continua real; sem valor antigo,
    /// vale o tipo do schema (`bpm`, `transpor_semitons` e `loop_compassos` inteiros quando o número é inteiro; `swing` e `baixo.volume` reais).
    public static func numero(_ novo: Double, como antigo: JSONValor?, tipoDoSchema: TipoNumerico) -> JSONValor {
        let cabeEmInteiro = novo.isFinite && novo.rounded() == novo && abs(novo) < 9e15
        switch antigo {
        case .real?: return .real(novo)
        case .inteiro?: return cabeEmInteiro ? .inteiro(Int64(novo)) : .real(novo)
        default: return tipoDoSchema == .inteiro && cabeEmInteiro ? .inteiro(Int64(novo)) : .real(novo)
        }
    }

    private static func objetoDoPlano(_ texto: String) throws(ErroDeEdicao) -> ObjetoJSON {
        let lido: JSONValor
        do { lido = try LeitorJSON.ler(texto) } catch { throw .jsonInvalido(mensagem: error.motivo, linha: error.linha, coluna: error.coluna) }
        guard case .objeto(let plano) = lido else { throw .valorInvalido("O plano precisa ser um objeto JSON.") }
        return plano
    }

    /// O valor no tipo do campo; os números passam por `numero(_:como:tipoDoSchema:)`. O limite de cada valor é da validação (`validarPlano`).
    private static func conferido(_ valor: JSONValor, _ tipo: TipoDoCampo, nome: String, antigo: JSONValor?) throws(ErroDeEdicao) -> JSONValor {
        switch (tipo, valor) {
        case (.texto, .texto), (.booleano, .booleano): return valor
        case (.numero(let doSchema), .inteiro(let inteiro)): return numero(Double(inteiro), como: antigo, tipoDoSchema: doSchema)
        case (.numero(let doSchema), .real(let real)) where real.isFinite: return numero(real, como: antigo, tipoDoSchema: doSchema)
        case (.listaDeTextos, .lista(let itens)) where itens.allSatisfy({ if case .texto = $0 { true } else { false } }): return valor
        default: throw .valorInvalido("'\(nome)' não aceita \(reprDoValor(valor)).")
        }
    }
}

private enum TipoDoCampo { case texto, booleano, numero(TipoNumerico), listaDeTextos }

private extension CampoDaSecao {
    /// A chave no objeto da seção; os campos do baixo ficam dentro de `baixo`.
    var chave: (pai: String?, nome: String) {
        switch self {
        case .fonte: (nil, "fonte")
        case .vocal: (nil, "vocal")
        case .loopCompassos: (nil, "loop_compassos")
        case .bateriaOriginal: (nil, "bateria_original")
        case .harmoniaOriginal: (nil, "harmonia_original")
        case .baixoPadrao: ("baixo", "padrao")
        case .baixoTimbre: ("baixo", "timbre")
        case .baixoSeguirOriginal: ("baixo", "seguir_original")
        case .baixoVolume: ("baixo", "volume")
        case .fx: (nil, "fx")
        case .padrao(let linha): (nil, linha.rawValue)
        }
    }

    var tipo: TipoDoCampo {
        switch self {
        case .fonte, .vocal, .baixoPadrao, .baixoTimbre, .padrao: .texto
        case .bateriaOriginal, .harmoniaOriginal, .baixoSeguirOriginal: .booleano
        case .loopCompassos: .numero(.inteiro)
        case .baixoVolume: .numero(.real)
        case .fx: .listaDeTextos
        }
    }
}

private extension CampoDoPlano {
    var tipo: TipoDoCampo {
        switch self {
        case .kit: .texto
        case .bpm, .transporSemitons: .numero(.inteiro)
        case .swing: .numero(.real)
        }
    }
}
