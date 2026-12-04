import Foundation
@testable import RemixCore

// Os planos e os detalhes de teste do lint (tarefas 39.1 e 39.2), das ferramentas (39.3 e 39.4) e do loop v2 (40.2 a 40.4), sobre a análise da
// música sintética (118 BPM, Dó maior, S1 a S6). O plano base é válido e não dispara nenhuma regra; cada teste muda o campo que quer.
enum PlanosDeLint {
    static let quatro = "x...x...x...x..."
    static let contratempo = "..x...x...x...x."
    static let palmas = "....x.......x..."

    /// 7 seções, 72 compassos: intro, build_1, drop_1, break, build_2, drop_2 e outro.
    static let base: JSONValor = [
        "bpm": 118, "kit": "house", "swing": 0.0, "justificativa": "plano base dos testes do lint",
        "secoes": [
            ["nome": "intro", "compassos": 8, "vocal": "nenhum", "kick": .texto(quatro),
             "baixo": ["padrao": .texto(contratempo), "timbre": "sintetizado"], "fx": ["filtro_abrindo"]],
            ["nome": "build_1", "compassos": 8, "fonte": "S2", "vocal": "stutter", "clap": .texto(palmas), "fx": ["filtro_fechando", "riser"]],
            ["nome": "drop_1", "compassos": 16, "fonte": "S3", "vocal": "normal", "kick": .texto(quatro),
             "baixo": ["padrao": .texto(contratempo), "timbre": "808"], "fx": ["impacto"]],
            ["nome": "break", "compassos": 8, "fonte": "S2", "vocal": "normal", "clap": .texto(palmas), "fx": ["reverb_no_vocal"]],
            ["nome": "build_2", "compassos": 8, "fonte": "S4", "vocal": "stutter", "clap": .texto(palmas), "fx": ["rolo_de_caixa", "pausa_antes_do_drop"]],
            ["nome": "drop_2", "compassos": 16, "fonte": "S5", "vocal": "normal", "kick": .texto(quatro),
             "baixo": ["padrao": .texto(contratempo), "timbre": "808"], "fx": ["impacto"]],
            ["nome": "outro", "compassos": 8, "vocal": "nenhum", "kick": .texto(quatro), "fx": ["filtro_fechando"]],
        ],
    ]

    static func analise() throws -> Analise { try AnalisesDeReferencia.carregar("sintetica") }

    /// O plano com o campo `campo` da seção `secao` (contada de 1) trocado; `nil` apaga o campo.
    static func mudando(_ plano: JSONValor, secao: Int, _ campo: String, _ valor: JSONValor?) -> JSONValor {
        guard case .objeto(var raiz) = plano, case .lista(var secoes)? = raiz["secoes"], secoes.indices.contains(secao - 1),
              case .objeto(var s) = secoes[secao - 1] else { return plano }
        s[campo] = valor
        secoes[secao - 1] = .objeto(s)
        raiz["secoes"] = .lista(secoes)
        return .objeto(raiz)
    }

    /// O plano com um campo de topo trocado.
    static func mudando(_ plano: JSONValor, _ campo: String, _ valor: JSONValor?) -> JSONValor {
        guard case .objeto(var raiz) = plano else { return plano }
        raiz[campo] = valor
        return .objeto(raiz)
    }
}

/// Os detalhes da análise (Modelo 8) montados para uma análise: cada campo começa no caso em que nada pede correção (margem larga, grade travada
/// e baixo com confiança total), como o `DetalhesDeTeste` dos testes do motor.
struct DetalhesSinteticos {
    var margem = 0.5
    var afinacaoCents = 0.0
    /// O contraste do bloco de 8 compassos que começa no compasso dado.
    var contraste: (_ primeiro: Int) -> Double = { _ in 8.0 }
    var atrasoMs: (_ primeiro: Int) -> Double = { _ in 0.0 }
    /// A confiança do baixo em cada compasso (nil sem nota).
    var confianca: (_ compasso: Int) -> Double? = { _ in 1.0 }
    var frasesVocais: JSONValor = []

    func detalhes(para analise: Analise) throws -> DetalhesDaAnalise {
        let n = analise.nCompassos
        var blocos: [JSONValor] = []
        for primeiro in stride(from: 0, to: n, by: 8) {
            blocos.append(["compassos": [.inteiro(Int64(primeiro)), .inteiro(Int64(min(primeiro + 7, n - 1)))],
                           "atraso_ms": .real(atrasoMs(primeiro)), "contraste": .real(contraste(primeiro))])
        }
        var baixo: [JSONValor] = []
        for k in 0..<n {
            let nota = k < analise.notasBaixo.count ? analise.notasBaixo[k] : -1
            baixo.append(["compasso": .inteiro(Int64(k)), "analise": .inteiro(Int64(nota)), "alternativo": .inteiro(Int64(nota)),
                          "confianca": confianca(k).map { .real($0) } ?? .nulo])
        }
        let tonica = Int64(analise.tonalidade.tonica)
        let raiz: JSONValor = [
            "versao": 1,
            "tom": ["candidatos": [["tonica": .inteiro(tonica), "modo": .texto(analise.tonalidade.modo.rawValue), "r": 0.7],
                                   ["tonica": .inteiro(tonica), "modo": .texto(analise.tonalidade.modo == .maior ? "menor" : "maior"), "r": .real(0.7 - margem)],
                                   ["tonica": 7, "modo": "maior", "r": 0.1]],
                    "margem": .real(margem), "classes_fortes_harmonia": [0, 4, 7], "classes_fortes_voz": [0, 4, 7]],
            "afinacao_cents": .real(afinacaoCents),
            "grade": ["blocos": .lista(blocos), "forca_grave_por_tempo": [1.0, 0.8, 0.9, 0.8], "fonte": "bateria"],
            "frases_vocais": frasesVocais,
            "baixo": .lista(baixo),
        ]
        return try DetalhesDaAnalise(texto: EscritorJSON.escrever(raiz, indentacao: nil))
    }
}
