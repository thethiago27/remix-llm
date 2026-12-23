/// O texto do plano lido uma vez por mudança (Requisito 2.10, M6 da R0): a timeline, a grade e o inspector leem daqui, sem reler o JSON a cada
/// redesenho. Lê só o que a timeline desenha (`nome`, `compassos` e o começo de cada seção); o plano inteiro é validado por
/// `EditorDoPlano.verificar`.
public struct DocumentoDoPlano: Sendable, Equatable {
    public struct Secao: Sendable, Equatable {
        /// A posição em `secoes` do texto, a partir de 0. Uma seção que não entra deixa um buraco nos índices.
        public let indice: Int
        public let nome: String
        public let compassos: Int
        /// O primeiro compasso da seção no arranjo, a partir de 0, logo depois da seção anterior que entrou.
        public let inicio: Int
        /// O objeto cru da seção, para o inspector e a grade.
        public let objeto: ObjetoJSON
    }

    public let texto: String
    public let json: JSONValor?
    /// `EscritorJSON.escrever(json, indentacao: 2)`: a Forma Canônica, para comparar com a da versão atual.
    public let formaCanonica: String?
    /// O primeiro problema da leitura: o JSON quebrado, com a mensagem de `EditorDoPlano.verificar`, ou a primeira seção que não entra.
    public let erro: String?
    public let secoes: [Secao]

    public init(texto: String) {
        self.texto = texto
        let lido: JSONValor
        do { lido = try LeitorJSON.ler(texto) } catch {
            // a mesma mensagem de `EditorDoPlano.verificar` (Estudio.swift:53), que o teste compara
            json = nil
            formaCanonica = nil
            erro = "JSON do plano inválido: \(error.motivo) (linha \(error.linha), coluna \(error.coluna))"
            secoes = []
            return
        }
        json = lido
        formaCanonica = EscritorJSON.escrever(lido, indentacao: 2)
        let lidas = Self.lerSecoes(lido)
        secoes = lidas.secoes
        erro = lidas.erro
    }

    private static func lerSecoes(_ json: JSONValor) -> (secoes: [Secao], erro: String?) {
        guard case .objeto(let plano) = json else { return ([], "O plano precisa ser um objeto JSON.") }
        guard case .lista(let itens)? = plano["secoes"] else { return ([], "'secoes' precisa ser uma lista.") }
        var secoes: [Secao] = []
        var primeiroErro: String?
        var inicio = 0
        for (indice, item) in itens.enumerated() {
            switch lerSecao(item, indice: indice, inicio: inicio) {
            case .entra(let secao):
                secoes.append(secao)
                inicio += secao.compassos
            case .ficaDeFora(let motivo):
                primeiroErro = primeiroErro ?? motivo
            }
        }
        return (secoes, primeiroErro)
    }

    private enum LeituraDaSecao {
        case entra(Secao)
        case ficaDeFora(String)
    }

    private static func lerSecao(_ item: JSONValor, indice: Int, inicio: Int) -> LeituraDaSecao {
        let rotulo = "secoes[\(indice)]"
        guard case .objeto(let objeto) = item else { return .ficaDeFora("\(rotulo) precisa ser um objeto.") }
        guard case .texto(let nome)? = objeto["nome"] else { return .ficaDeFora("\(rotulo): 'nome' precisa ser um texto.") }
        // A timeline desenha qualquer inteiro de 1 ao máximo do remix; o formato (múltiplo de 4, de 4 a 32) é da validação. O teto evita o
        // estouro da soma dos começos com um número enorme digitado no JSON.
        let maximo = Int64(LimitesDoPlano.maximoDeCompassos)
        guard case .inteiro(let compassos)? = objeto["compassos"], (1...maximo).contains(compassos) else {
            let recebi = objeto["compassos"].map(reprDoValor) ?? "None"
            return .ficaDeFora("\(rotulo): 'compassos' precisa ser um inteiro de 1 a \(maximo) (recebi \(recebi)).")
        }
        return .entra(Secao(indice: indice, nome: nome, compassos: Int(compassos), inicio: inicio, objeto: objeto))
    }
}
