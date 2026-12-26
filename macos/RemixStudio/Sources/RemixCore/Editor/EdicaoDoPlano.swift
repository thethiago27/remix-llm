import Foundation

/// Os campos de uma seção que o painel de loops, o inspector e o chat editam (Requisitos 4 e 5.1).
public enum CampoDaSecao: Sendable, Equatable, CaseIterable {
    case fonte, vocal, loopCompassos, bateriaOriginal, harmoniaOriginal
    case fx, loops
    case nome, compassos, chops, breque, bateriaPecas, batidas, volumes
}

/// Os campos do plano inteiro que o inspector edita (Requisito 5.3).
public enum CampoDoPlano: String, Sendable { case bpm, kit, transporSemitons = "transpor_semitons", swing }

/// O tipo de um número que falta no objeto, pelo schema do plano (Requisito 5.7).
public enum TipoNumerico: Sendable { case inteiro, real }

public enum ErroDeEdicao: Error, Equatable, Sendable {
    case jsonInvalido(mensagem: String, linha: Int, coluna: Int)
    case secaoInexistente(Int)
    /// Um loop ou uma batida que a seção não tem: o nome do item e a posição.
    case itemInexistente(String, Int)
    case valorInvalido(String)
}

/// A edição que preserva o JSON (E5, Requisito 6): lê o texto com o `LeitorJSON`, troca só o valor do campo no `JSONValor` e escreve na Forma
/// Canônica com o `EscritorJSON`. Nunca passa pelo `Plano` (Requisito 6.2), então `formato`, chaves que o app não conhece, a ordem das
/// chaves e a escrita dos números ficam. Em erro, nada é devolvido, e o texto de quem chamou fica como estava.
public enum EdicaoDoPlano {
    public static func trocar(_ campo: CampoDaSecao, daSecao indice: Int, por valor: JSONValor, em texto: String) throws(ErroDeEdicao) -> String {
        var plano = try objetoDoPlano(texto)
        guard case .lista(var secoes)? = plano["secoes"], secoes.indices.contains(indice), case .objeto(var secao) = secoes[indice] else {
            throw .secaoInexistente(indice)
        }
        secao[campo.chave] = try conferido(valor, campo.tipo, nome: campo.chave, antigo: secao[campo.chave])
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
    /// vale o tipo do schema (`bpm`, `transpor_semitons` e `loop_compassos` inteiros quando o número é inteiro; `swing` real).
    public static func numero(_ novo: Double, como antigo: JSONValor?, tipoDoSchema: TipoNumerico) -> JSONValor {
        let cabeEmInteiro = novo.isFinite && novo.rounded() == novo && abs(novo) < 9e15
        switch antigo {
        case .real?: return .real(novo)
        case .inteiro?: return cabeEmInteiro ? .inteiro(Int64(novo)) : .real(novo)
        default: return tipoDoSchema == .inteiro && cabeEmInteiro ? .inteiro(Int64(novo)) : .real(novo)
        }
    }

    static func objetoDoPlano(_ texto: String) throws(ErroDeEdicao) -> ObjetoJSON {
        let lido: JSONValor
        do { lido = try LeitorJSON.ler(texto) } catch { throw .jsonInvalido(mensagem: error.motivo, linha: error.linha, coluna: error.coluna) }
        guard case .objeto(let plano) = lido else { throw .valorInvalido("O plano precisa ser um objeto JSON.") }
        return plano
    }

    /// O valor no tipo do campo; os números passam por `numero(_:como:tipoDoSchema:)`. O limite de cada valor é da validação (`validarPlano`).
    static func conferido(_ valor: JSONValor, _ tipo: TipoDoCampo, nome: String, antigo: JSONValor?) throws(ErroDeEdicao) -> JSONValor {
        switch (tipo, valor) {
        case (.texto, .texto), (.booleano, .booleano): return valor
        case (.numero(let doSchema), .inteiro(let inteiro)): return numero(Double(inteiro), como: antigo, tipoDoSchema: doSchema)
        case (.numero(let doSchema), .real(let real)) where real.isFinite: return numero(real, como: antigo, tipoDoSchema: doSchema)
        case (.listaDeTextos, .lista(let itens)) where itens.allSatisfy({ if case .texto = $0 { true } else { false } }): return valor
        case (.listaDeObjetos, .lista(let itens)) where itens.allSatisfy({ if case .objeto = $0 { true } else { false } }): return valor
        case (.objeto, .objeto): return valor
        default: throw .valorInvalido("'\(nome)' não aceita \(reprDoValor(valor)).")
        }
    }
}

enum TipoDoCampo { case texto, booleano, numero(TipoNumerico), listaDeTextos, listaDeObjetos, objeto }

extension CampoDaSecao {
    /// A chave no objeto da seção.
    var chave: String {
        switch self {
        case .fonte: "fonte"
        case .vocal: "vocal"
        case .loopCompassos: "loop_compassos"
        case .bateriaOriginal: "bateria_original"
        case .harmoniaOriginal: "harmonia_original"
        case .fx: "fx"
        case .loops: "loops"
        case .nome: "nome"
        case .compassos: "compassos"
        case .chops: "chops"
        case .breque: "breque"
        case .bateriaPecas: "bateria_pecas"
        case .batidas: "batidas"
        case .volumes: "volumes"
        }
    }

    var obrigatorio: Bool { self == .nome || self == .compassos }

    var tipo: TipoDoCampo {
        switch self {
        case .fonte, .vocal, .nome: .texto
        case .bateriaOriginal, .harmoniaOriginal: .booleano
        case .loopCompassos, .compassos: .numero(.inteiro)
        case .fx, .bateriaPecas: .listaDeTextos
        case .loops, .batidas: .listaDeObjetos
        case .chops, .breque, .volumes: .objeto
        }
    }
}

extension CampoDoPlano {
    var tipo: TipoDoCampo {
        switch self {
        case .kit: .texto
        case .bpm, .transporSemitons: .numero(.inteiro)
        case .swing: .numero(.real)
        }
    }
}

extension ErroDeEdicao: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .jsonInvalido(let mensagem, let linha, let coluna): "JSON do plano inválido: \(mensagem) (linha \(linha), coluna \(coluna))"
        case .secaoInexistente(let indice): "A seção \(indice + 1) não existe no plano."
        case .itemInexistente(let item, let indice): "A seção não tem o item \(indice + 1) (\(item))."
        case .valorInvalido(let mensagem): mensagem
        }
    }
}
