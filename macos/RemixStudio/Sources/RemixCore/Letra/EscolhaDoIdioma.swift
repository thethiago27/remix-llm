import Foundation
import NaturalLanguage

// Feature da Letra (Componente 3): a Escolha do Idioma. Os modelos e a lógica `decidir(...)` (tarefa 6.1).

public enum PreferenciaDeIdioma: Equatable, Sendable {
    case automatico
    case fixo(String)   // BCP-47
}

/// A decisão de idioma automático, guardada em cache por música para o próximo job não repetir o trecho de teste.
public struct DecisaoDeIdioma: Sendable, Equatable, Codable {
    public let idioma: String
    public let como: ComoEscolhido      // fixado | coladaDominante | trechoDeTeste | unico
    public let candidatos: [String]

    public init(idioma: String, como: ComoEscolhido, candidatos: [String]) {
        self.idioma = idioma
        self.como = como
        self.candidatos = candidatos
    }

    public var json: JSONValor {
        .objeto(ObjetoJSON([
            ("versao", .texto(TranscricaoDaVoz.versaoDoFormato)),
            ("idioma", .texto(idioma)),
            ("como", .texto(como.rawValue)),
            ("candidatos", .textos(candidatos)),
        ]))
    }

    public init?(json: JSONValor) {
        guard case .objeto(let o) = json,
              case .texto(let idioma)? = o["idioma"],
              case .texto(let comoBruto)? = o["como"],
              let como = ComoEscolhido(rawValue: comoBruto),
              case .lista(let lista)? = o["candidatos"]
        else { return nil }
        var candidatos: [String] = []
        for item in lista { guard case .texto(let c) = item else { return nil }; candidatos.append(c) }
        self.init(idioma: idioma, como: como, candidatos: candidatos)
    }
}

/// A Escolha do Idioma da letra (Componente 3, tarefa 6.1). Resultado: o idioma (ou `nil` = seguir sem Transcrição), o como e os candidatos.
public enum EscolhaDoIdioma {
    public struct Resultado: Sendable, Equatable {
        public let idioma: String?
        public let como: ComoEscolhido
        public let candidatos: [String]
        public init(idioma: String?, como: ComoEscolhido, candidatos: [String]) {
            self.idioma = idioma; self.como = como; self.candidatos = candidatos
        }
    }

    /// Quantos idiomas instalados o trecho de teste chega a transcrever.
    public static let maximoDeCandidatos = 3
    /// Duração máxima do trecho de teste, em segundos.
    public static let duracaoDoTrechoS = 30.0

    public static func decidir(preferencia: PreferenciaDeIdioma, colada: String?, transcritor: any TranscritorDeVoz,
                               voz: URL, analise: Analise, cache: CacheDaLetra) async throws -> Resultado {
        // 1. Idioma fixo.
        if case .fixo(let l) = preferencia {
            return Resultado(idioma: l, como: .fixado, candidatos: [l])
        }

        let idiomas = await transcritor.idiomas()
        let instalados = idiomas.instalados

        // 2. Automático + Letra Colada: língua dominante do texto; usa-a se tem Modelo instalado.
        if let colada, let dominante = linguaDominante(colada) {
            if let casado = instalados.first(where: { codigoDeLingua($0) == dominante }) {
                return Resultado(idioma: casado, como: .coladaDominante, candidatos: [casado])
            }
            if !instalados.isEmpty, transcritor.entende(lingua: dominante) {
                return Resultado(idioma: dominante, como: .coladaDominante, candidatos: [dominante])
            }
            return Resultado(idioma: nil, como: .coladaDominante, candidatos: [dominante])   // dominante sem Modelo: seguir sem Transcrição
        }

        // Sem nenhum idioma instalado: não dá para transcrever.
        guard !instalados.isEmpty else { return Resultado(idioma: nil, como: .unico, candidatos: []) }

        // 3. Um único instalado: esse, sem trecho de teste.
        if instalados.count == 1 {
            return Resultado(idioma: instalados[0], como: .unico, candidatos: instalados)
        }

        // 4. Vários instalados: usa a decisão em cache, ou transcreve o trecho de teste.
        if let guardada = try? cache.lerDecisaoDeIdioma(voz: voz, transcritor: transcritor.identificador) {
            return Resultado(idioma: guardada.idioma, como: guardada.como, candidatos: guardada.candidatos)
        }

        let (inicio, duracao) = trechoDeTeste(analise)
        func guardar(_ idioma: String, _ candidatos: [String]) -> Resultado {
            let decisao = DecisaoDeIdioma(idioma: idioma, como: .trechoDeTeste, candidatos: candidatos)
            _ = try? cache.gravarDecisaoDeIdioma(decisao, voz: voz, transcritor: transcritor.identificador)
            return Resultado(idioma: idioma, como: .trechoDeTeste, candidatos: candidatos)
        }
        // um modelo multilíngue detecta a língua direto do áudio, inclusive uma que não está na lista da interface
        if let lingua = try await transcritor.detectarIdioma(voz, inicio: inicio, duracao: duracao).map(codigoDeLingua) {
            let idioma = instalados.first { codigoDeLingua($0) == lingua } ?? lingua
            return guardar(idioma, [idioma])
        }

        let candidatos = Array(instalados.prefix(maximoDeCandidatos))
        var melhor: (idioma: String, soma: Double)?
        for idioma in candidatos {
            let transcricao = try await transcritor.transcreverTrecho(voz, idioma: idioma, inicio: inicio, duracao: duracao)
            let soma = transcricao?.palavras.reduce(0.0) { $0 + ($1.confianca ?? 0) } ?? -Double.infinity
            if melhor == nil || soma > melhor!.soma { melhor = (idioma, soma) }   // empate pela ordem: só troca com soma estritamente maior
        }
        return guardar(melhor?.idioma ?? candidatos[0], candidatos)
    }

    /// A língua dominante do texto colado, em código de língua (ex.: "pt", "en"), ou `nil`.
    static func linguaDominante(_ texto: String) -> String? {
        let reconhecedor = NLLanguageRecognizer()
        reconhecedor.processString(texto)
        guard let lingua = reconhecedor.dominantLanguage, lingua != .undetermined else { return nil }
        return codigoDeLingua(lingua.rawValue)   // "zh-Hans" → "zh"
    }

    /// O código de língua de um BCP-47 (ex.: "pt-BR" → "pt").
    static func codigoDeLingua(_ bcp47: String) -> String {
        String(bcp47.split(separator: "-").first ?? Substring(bcp47)).lowercased()
    }

    /// O trecho de teste: até `duracaoDoTrechoS` s a partir do início da seção de maior fração de voz (R3.5).
    static func trechoDeTeste(_ analise: Analise) -> (inicio: Double, duracao: Double) {
        guard let secao = analise.secoes.max(by: { $0.vocal < $1.vocal }),
              secao.compassoInicio < analise.iniciosCompasso.count else { return (0, duracaoDoTrechoS) }
        let inicio = analise.iniciosCompasso[secao.compassoInicio]
        let restante = max(0, analise.duracao - inicio)
        return (inicio, min(duracaoDoTrechoS, restante))
    }
}
