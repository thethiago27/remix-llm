/// O que uma célula da grade desenha (Requisitos 4.3 e 4.8).
public enum CelulaDaGrade: Sendable, Equatable { case forte, fraca, silencio, desligada, repete }

/// A grade de passos de kick, clap, hat e perc (E3, Requisito 4). Um padrão é `""` (linha desligada) ou 16 ou 32 caracteres de `x` (forte),
/// `o` (fraca) e `.` (silêncio), a regra de `padraoValido` (`Validacao.swift:325-332`); com 32, os compassos A e B se alternam
/// (`grade.cpp:19-25`). Toda edição que deixa a linha toda em `.` grava `""` (Requisito 4.7).
public enum GradeDePassos {
    /// O padrão segue a regra do validador. Um padrão fora dela (digitado no JSON) não é editado pela grade.
    /// shortcut: o `\n` final que o `$` do Python aceita conta como fora da regra aqui; a grade só mostra a linha sem edição.
    public static func valido(_ padrao: String) -> Bool {
        [0, 16, 32].contains(padrao.count) && padrao.allSatisfy { $0 == "x" || $0 == "o" || $0 == "." }
    }

    /// O ciclo `.` → `x` → `o` → `.` no passo (a partir de 0). `""` vira 16 passos `.` antes do clique (Requisito 4.4); um passo fora do
    /// tamanho (a coluna B de uma linha de 16) devolve o padrão igual.
    public static func clicar(_ padrao: String, passo: Int) -> String {
        guard valido(padrao) else { return padrao }
        var passos = Array(padrao.isEmpty ? String(repeating: ".", count: 16) : padrao)
        guard passos.indices.contains(passo) else { return padrao }
        passos[passo] = switch passos[passo] {
        case ".": "x"
        case "x": "o"
        default: "."
        }
        return semLinhaVazia(String(passos))
    }

    /// 16 → 32 repete o compasso (A A, que soa igual); 32 → 16 fica com A; `""` não muda (Requisito 4.5).
    public static func alternarTamanho(_ padrao: String) -> String {
        guard valido(padrao), !padrao.isEmpty else { return padrao }
        return semLinhaVazia(padrao.count == 16 ? padrao + padrao : String(padrao.prefix(16)))
    }

    /// As células para desenhar, com `colunas` 16 ou 32 (32 quando alguma linha da seção tem 32). Numa linha de 16, as colunas B repetem A
    /// (Requisito 4.8); a linha `""` ou fora da regra fica toda desligada.
    public static func celulas(_ padrao: String, colunas: Int) -> [CelulaDaGrade] {
        guard valido(padrao), !padrao.isEmpty else { return Array(repeating: .desligada, count: colunas) }
        let passos = Array(padrao)
        return (0..<colunas).map { coluna in
            guard coluna < passos.count else { return .repete }
            return switch passos[coluna] {
            case "x": .forte
            case "o": .fraca
            default: .silencio
            }
        }
    }

    private static func semLinhaVazia(_ padrao: String) -> String { padrao.allSatisfy { $0 == "." } ? "" : padrao }
}
