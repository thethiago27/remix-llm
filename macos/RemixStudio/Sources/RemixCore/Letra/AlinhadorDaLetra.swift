import Foundation

// Feature da Letra (Componente 5): o Alinhador monta a Letra Alinhada (função pura). Construído em camadas:
//  5.2 — linhas a partir da Transcrição (Algoritmo 1) + a `posicao` da grade portada do motor.
//  5.3 — grade e seções (Algoritmo 3) · 5.4 — Letra Colada (Algoritmo 2) · 5.5 — Ganchos (Algoritmo 4) · 5.6 — `alinhar`.

public enum AlinhadorDaLetra {
    /// Silêncio entre palavras que abre uma nova linha (R6.3). Calibrável.
    public static let silencioDeLinhaS = 0.45
    /// O teto de tempos de grade por linha antes de dividir (R6.4).
    public static let temposMaximosPorLinha = 8.0

    // MARK: Posição na grade (porta de `posicao` de detalhes.cpp)

    /// `[compasso, tempo]`: o compasso da grade e o tempo de 0 a 4 dentro dele, com 2 casas (nearbyint, meio-para-par). `inicios` com ≥ 2 pontos.
    public static func posicao(_ t: Double, _ inicios: [Double]) -> [Double] {
        guard inicios.count >= 2 else { return [0, 0] }
        let k = indiceDoCompasso(t, inicios)
        let largura = inicios[k + 1] - inicios[k]
        let tempo = largura > 0 ? 4.0 * (t - inicios[k]) / largura : 0
        return [Double(k), (tempo * 100).rounded(.toNearestOrEven) / 100]
    }

    /// A posição contínua em tempos de grade (compasso·4 + tempo), sem arredondar, para medir e dividir linhas.
    static func temposGlobais(_ t: Double, _ inicios: [Double]) -> Double {
        guard inicios.count >= 2 else { return 0 }
        let k = indiceDoCompasso(t, inicios)
        let largura = inicios[k + 1] - inicios[k]
        let tempo = largura > 0 ? 4.0 * (t - inicios[k]) / largura : 0
        return Double(k) * 4.0 + tempo
    }

    /// O índice `k` do compasso que contém `t` (como o `upper_bound − 1` do C++), limitado a `inicios.count − 2`.
    private static func indiceDoCompasso(_ t: Double, _ inicios: [Double]) -> Int {
        var lo = 0, hi = inicios.count
        while lo < hi { let mid = (lo + hi) / 2; if inicios[mid] > t { hi = mid } else { lo = mid + 1 } }   // upper_bound
        let k = lo == 0 ? 0 : lo - 1
        return min(k, inicios.count - 2)
    }

    // MARK: Algoritmo 1 — linhas a partir da Transcrição

    /// Quebra as palavras da Transcrição em linhas: uma nova linha a cada silêncio ≥ `silencioDeLinhaS`; depois divide cada linha que passa de
    /// `temposMaximosPorLinha` tempos no maior silêncio interno, até cada parte ter ≤ teto tempos ou uma palavra só.
    public static func linhasTranscritas(de palavras: [PalavraTranscrita], inicios: [Double]) -> [[PalavraTranscrita]] {
        guard !palavras.isEmpty else { return [] }
        // Quebra por silêncio.
        var brutas: [[PalavraTranscrita]] = []
        var atual: [PalavraTranscrita] = [palavras[0]]
        for i in 1..<palavras.count {
            if palavras[i].inicio - palavras[i - 1].fim >= silencioDeLinhaS {
                brutas.append(atual); atual = []
            }
            atual.append(palavras[i])
        }
        if !atual.isEmpty { brutas.append(atual) }

        // Divide por tamanho (> 8 tempos), recursivamente, no maior silêncio interno.
        var linhas: [[PalavraTranscrita]] = []
        for bruta in brutas { dividirPorTamanho(bruta, inicios: inicios, em: &linhas) }
        return linhas
    }

    private static func dividirPorTamanho(_ linha: [PalavraTranscrita], inicios: [Double], em saida: inout [[PalavraTranscrita]]) {
        guard linha.count > 1 else { saida.append(linha); return }
        let tempos = temposGlobais(linha.last!.fim, inicios) - temposGlobais(linha.first!.inicio, inicios)
        guard tempos > temposMaximosPorLinha else { saida.append(linha); return }

        // Maior silêncio interno entre palavras consecutivas.
        var melhor = 1
        var maiorGap = -Double.infinity
        for i in 1..<linha.count {
            let gap = linha[i].inicio - linha[i - 1].fim
            if gap > maiorGap { maiorGap = gap; melhor = i }
        }
        dividirPorTamanho(Array(linha[..<melhor]), inicios: inicios, em: &saida)
        dividirPorTamanho(Array(linha[melhor...]), inicios: inicios, em: &saida)
    }
}

// MARK: - Limiares (calibráveis)

extension AlinhadorDaLetra {
    /// Confiança abaixo da qual uma palavra transcrita é incerta.
    public static let confiancaIncerta = 0.5
    /// Similaridade de caractere a partir da qual dois tokens "quase iguais" contam como âncora (Algoritmo 2).
    public static let limiarDeCaractere = 0.7
    /// Similaridade de Palavras a partir da qual duas linhas formam um Gancho (Algoritmo 4).
    public static let limiarDeGancho = 0.75
    /// Fração Ancorada abaixo da qual o alinhamento é fraco.
    public static let limiarDeAlinhamentoFraco = 0.3
    /// Palavras transcritas seguidas sem par que viram uma linha transcrita (Algoritmo 2).
    public static let blocoTranscritoMinimo = 4
}

// MARK: - Algoritmo 3: grade e seções (5.3)

extension AlinhadorDaLetra {
    struct Grade: Equatable {
        var inicioNaGrade: [Double]?
        var fimNaGrade: [Double]?
        var secao: String?
        var anacruse: Bool
        var terminaDepoisDaSecao: Bool
    }

    /// Posição na grade de início/fim, seção pelo ponto médio (bordas na primeira/última), Anacruse e "termina depois".
    static func grade(inicioS: Double?, fimS: Double?, analise: Analise) -> Grade {
        guard let inicioS, let fimS, analise.iniciosCompasso.count >= 2 else {
            return Grade(inicioNaGrade: nil, fimNaGrade: nil, secao: nil, anacruse: false, terminaDepoisDaSecao: false)
        }
        let inicios = analise.iniciosCompasso
        let meio = (inicioS + fimS) / 2
        let secao = secaoNoPontoMedio(meio, analise)
        var anacruse = false, terminaDepois = false
        if let secao, let s = analise.secao(secao) {
            let ini = inicios[min(max(s.compassoInicio, 0), inicios.count - 1)]
            let fim = inicios[min(s.compassoInicio + s.compassos, inicios.count - 1)]
            anacruse = inicioS < ini
            terminaDepois = fimS > fim
        }
        return Grade(inicioNaGrade: posicao(inicioS, inicios), fimNaGrade: posicao(fimS, inicios),
                     secao: secao, anacruse: anacruse, terminaDepoisDaSecao: terminaDepois)
    }

    /// A seção cujo intervalo em segundos contém o ponto médio; antes da primeira → primeira; depois da última → última.
    static func secaoNoPontoMedio(_ t: Double, _ analise: Analise) -> String? {
        let inicios = analise.iniciosCompasso
        guard let primeira = analise.secoes.first, let ultima = analise.secoes.last, inicios.count >= 2 else { return nil }
        for s in analise.secoes {
            let ini = inicios[min(max(s.compassoInicio, 0), inicios.count - 1)]
            let fim = inicios[min(s.compassoInicio + s.compassos, inicios.count - 1)]
            if t >= ini && t < fim { return s.id }
        }
        let iniPrimeira = inicios[min(max(primeira.compassoInicio, 0), inicios.count - 1)]
        return t < iniPrimeira ? primeira.id : ultima.id
    }
}

// MARK: - Algoritmo 4: Ganchos (5.5)

extension AlinhadorDaLetra {
    /// Agrupa linhas de ≥ 2 palavras com Similaridade ≥ 0,75 por união determinística; grupos de ≥ 2 linhas viram Ganchos (R1...).
    /// Devolve os Ganchos e o mapa linha→gancho.
    static func ganchos(de linhas: [LinhaDaLetra], analise: Analise) -> (ganchos: [Gancho], porLinha: [String: String]) {
        let elegiveis = linhas.enumerated().filter { $0.element.palavras.count >= 2 }
        var pai = Array(0..<linhas.count)
        func raiz(_ i: Int) -> Int { var i = i; while pai[i] != i { pai[i] = pai[pai[i]]; i = pai[i] }; return i }
        func unir(_ a: Int, _ b: Int) { let ra = raiz(a), rb = raiz(b); if ra != rb { pai[max(ra, rb)] = min(ra, rb) } }

        for x in 0..<elegiveis.count {
            for y in (x + 1)..<elegiveis.count {
                let a = NormalizacaoDaLetra.tokens(elegiveis[x].element.texto)
                let b = NormalizacaoDaLetra.tokens(elegiveis[y].element.texto)
                if NormalizacaoDaLetra.similaridade(a, b) >= limiarDeGancho { unir(elegiveis[x].offset, elegiveis[y].offset) }
            }
        }

        // Grupos na ordem da primeira ocorrência.
        var grupos: [Int: [Int]] = [:]
        for (i, _) in linhas.enumerated() where linhas[i].palavras.count >= 2 {
            grupos[raiz(i), default: []].append(i)
        }
        let ordemDaSecao = Dictionary(uniqueKeysWithValues: analise.secoes.enumerated().map { ($1.id, $0) })
        var ganchos: [Gancho] = []
        var porLinha: [String: String] = [:]
        var proximo = 1
        for r in grupos.keys.sorted() {
            let membros = grupos[r]!.sorted()
            guard membros.count >= 2 else { continue }
            let id = "R\(proximo)"; proximo += 1
            let secoes = membros.compactMap { linhas[$0].secao }
            let secoesDistintas = Array(NSOrderedSet(array: secoes.sorted { (ordemDaSecao[$0] ?? 0) < (ordemDaSecao[$1] ?? 0) }).array as! [String])
            ganchos.append(Gancho(id: id, texto: linhas[membros[0]].texto, vezes: membros.count,
                                  secoes: secoesDistintas, linhas: membros.map { linhas[$0].id }))
            for m in membros { porLinha[linhas[m].id] = id }
        }
        return (ganchos, porLinha)
    }
}

// MARK: - Algoritmo 2: alinhar a Letra Colada à Transcrição (5.4) e o Alinhador completo (5.6)

extension AlinhadorDaLetra {
    /// Monta a Letra Alinhada (função pura). `colada` vazio = sem colada; `transcricao` nil = sem Transcrição.
    public static func alinhar(transcricao: TranscricaoDaVoz?, analise: Analise, colada: [LinhaColada],
                               idioma: String, como: ComoEscolhido, transcritor: String) -> LetraAlinhada {
        let inicios = analise.iniciosCompasso
        if !colada.isEmpty, let transcricao {
            return alinharColadaComTranscricao(colada: colada, transcricao: transcricao, analise: analise,
                                               idioma: idioma, como: como, transcritor: transcritor)
        }
        if !colada.isEmpty {   // só colada, sem tempos
            return letraSoColada(colada, idioma: idioma, como: como, transcritor: transcritor, analise: analise)
        }
        // Só transcrita.
        let palavras = transcricao?.palavras ?? []
        var linhas = construirLinhasTranscritas(AlinhadorDaLetra.linhasTranscritas(de: palavras, inicios: inicios), analise: analise)
        linhas = ordenarEIdentificar(linhas)
        let (ganchos, porLinha) = ganchos(de: linhas, analise: analise)
        linhas = aplicarGanchos(linhas, porLinha)
        let confs = palavras.compactMap(\.confianca)
        let media = confs.isEmpty ? nil : confs.reduce(0, +) / Double(confs.count)
        return LetraAlinhada(origem: .transcrita, transcritor: transcritor, idioma: idioma, comoEscolhido: como,
                             semTempos: false, alinhamentoFraco: false, numeroDePalavras: palavras.count,
                             confiancaMedia: media, fracaoAncorada: nil, linhas: linhas, ganchos: ganchos)
    }

    // MARK: Só colada (coladaSemTempos)

    private static func letraSoColada(_ colada: [LinhaColada], idioma: String, como: ComoEscolhido, transcritor: String,
                                      analise: Analise) -> LetraAlinhada {
        var linhas: [LinhaDaLetra] = []
        for (i, linha) in colada.enumerated() {
            let palavras = linha.palavras.map { PalavraDaLetra(texto: $0, inicio: nil, fim: nil, incerta: false, ancorada: nil) }
            linhas.append(LinhaDaLetra(id: "L\(i + 1)", texto: linha.texto, palavras: palavras, inicioS: nil, fimS: nil,
                                       inicioNaGrade: nil, fimNaGrade: nil, secao: nil, anacruse: false,
                                       terminaDepoisDaSecao: false, confianca: nil, gancho: nil, origem: .coladaSemTempos))
        }
        let (ganchos, porLinha) = ganchos(de: linhas, analise: analise)
        linhas = aplicarGanchos(linhas, porLinha)
        let nPalavras = colada.reduce(0) { $0 + $1.palavras.count }
        return LetraAlinhada(origem: .coladaSemTempos, transcritor: transcritor, idioma: idioma, comoEscolhido: como,
                             semTempos: true, alinhamentoFraco: false, numeroDePalavras: nPalavras,
                             confiancaMedia: nil, fracaoAncorada: nil, linhas: linhas, ganchos: ganchos)
    }

    // MARK: Colada + Transcrição (Algoritmo 2)

    private static func alinharColadaComTranscricao(colada: [LinhaColada], transcricao: TranscricaoDaVoz, analise: Analise,
                                                    idioma: String, como: ComoEscolhido, transcritor: String) -> LetraAlinhada {
        let transcritas = transcricao.palavras
        // Tokens colados globais (ordem do texto) e o mapa de volta para (linha, posição).
        var tokensColados: [String] = []
        var mapa: [(linha: Int, pos: Int)] = []
        for (li, linha) in colada.enumerated() {
            for (pi, token) in linha.palavras.enumerated() { tokensColados.append(token); mapa.append((li, pi)) }
        }
        let tokensTranscritos = transcritas.map { NormalizacaoDaLetra.normalizar($0.texto) }

        // Needleman–Wunsch: devolve, por token colado, o índice transcrito âncora (ou nil); e quais transcritos ficaram pareados.
        let (ancoraDe, pareadas) = needlemanWunsch(colados: tokensColados, transcritos: tokensTranscritos)

        // Tempos dos tokens colados: âncora herda [inicio, fim]; sem par, interpola monótono entre âncoras.
        var inicioTok = [Double?](repeating: nil, count: tokensColados.count)
        var fimTok = [Double?](repeating: nil, count: tokensColados.count)
        var ancorado = [Bool](repeating: false, count: tokensColados.count)
        for i in tokensColados.indices {
            if let bi = ancoraDe[i] { inicioTok[i] = transcritas[bi].inicio; fimTok[i] = transcritas[bi].fim; ancorado[i] = true }
        }
        interpolar(&inicioTok, &fimTok)

        // Reconstrói as linhas coladas.
        var linhas: [LinhaConstr] = []
        var cursor = 0
        for (li, linha) in colada.enumerated() {
            var palavras: [PalavraDaLetra] = []
            var ancoras = 0
            for _ in linha.palavras.indices {
                let g = cursor; cursor += 1
                let a = ancorado[g]; if a { ancoras += 1 }
                palavras.append(PalavraDaLetra(texto: tokensColados[g], inicio: inicioTok[g], fim: fimTok[g], incerta: false, ancorada: a))
            }
            let ini = palavras.compactMap(\.inicio).min()
            let fim = palavras.compactMap(\.fim).max()
            let conf = linha.palavras.isEmpty ? nil : Double(ancoras) / Double(linha.palavras.count)
            linhas.append(LinhaConstr(texto: linha.texto, palavras: palavras, inicioS: ini, fimS: fim, origem: .colada, confianca: conf))
            _ = li
        }

        // Blocos de ≥ 4 transcritas seguidas sem par viram linhas transcritas, pela posição temporal.
        var i = 0
        while i < transcritas.count {
            if pareadas[i] { i += 1; continue }
            var j = i
            while j < transcritas.count && !pareadas[j] { j += 1 }
            if j - i >= blocoTranscritoMinimo {
                let bloco = Array(transcritas[i..<j])
                let palavras = bloco.map { PalavraDaLetra(texto: $0.texto, inicio: $0.inicio, fim: $0.fim,
                                                          incerta: ($0.confianca ?? 1) < confiancaIncerta, ancorada: nil) }
                let confs = bloco.compactMap(\.confianca)
                linhas.append(LinhaConstr(texto: bloco.map(\.texto).joined(separator: " "), palavras: palavras,
                                          inicioS: bloco.first?.inicio, fimS: bloco.last?.fim, origem: .transcrita,
                                          confianca: confs.isEmpty ? nil : confs.reduce(0, +) / Double(confs.count)))
            }
            i = j
        }

        var finais = ordenarEIdentificar(linhas.map { finalizar($0, analise: analise) })
        let (ganchos, porLinha) = ganchos(de: finais, analise: analise)
        finais = aplicarGanchos(finais, porLinha)

        let totalColadas = tokensColados.count
        let fracao = totalColadas == 0 ? 0 : Double(ancorado.filter { $0 }.count) / Double(totalColadas)
        return LetraAlinhada(origem: .colada, transcritor: transcritor, idioma: idioma, comoEscolhido: como,
                             semTempos: false, alinhamentoFraco: fracao < limiarDeAlinhamentoFraco, numeroDePalavras: totalColadas,
                             confiancaMedia: nil, fracaoAncorada: fracao, linhas: finais, ganchos: ganchos)
    }

    // MARK: Auxiliares de construção

    struct LinhaConstr {
        var texto: String
        var palavras: [PalavraDaLetra]
        var inicioS: Double?
        var fimS: Double?
        var origem: OrigemDaLetra
        var confianca: Double?
    }

    private static func construirLinhasTranscritas(_ grupos: [[PalavraTranscrita]], analise: Analise) -> [LinhaDaLetra] {
        grupos.map { grupo in
            let palavras = grupo.map { PalavraDaLetra(texto: $0.texto, inicio: $0.inicio, fim: $0.fim,
                                                      incerta: ($0.confianca ?? 1) < confiancaIncerta, ancorada: nil) }
            let confs = grupo.compactMap(\.confianca)
            let constr = LinhaConstr(texto: grupo.map(\.texto).joined(separator: " "), palavras: palavras,
                                     inicioS: grupo.first?.inicio, fimS: grupo.last?.fim, origem: .transcrita,
                                     confianca: confs.isEmpty ? nil : confs.reduce(0, +) / Double(confs.count))
            return finalizar(constr, analise: analise)
        }
    }

    /// Converte uma linha em construção numa `LinhaDaLetra` com a grade e a seção (id ainda provisório).
    private static func finalizar(_ c: LinhaConstr, analise: Analise) -> LinhaDaLetra {
        let g = grade(inicioS: c.inicioS, fimS: c.fimS, analise: analise)
        return LinhaDaLetra(id: "L?", texto: c.texto, palavras: c.palavras, inicioS: c.inicioS, fimS: c.fimS,
                            inicioNaGrade: g.inicioNaGrade, fimNaGrade: g.fimNaGrade, secao: g.secao, anacruse: g.anacruse,
                            terminaDepoisDaSecao: g.terminaDepoisDaSecao, confianca: c.confianca, gancho: nil, origem: c.origem)
    }

    /// Ordena por tempo (estável; sem tempo mantém a ordem) e numera L1, L2...
    private static func ordenarEIdentificar(_ linhas: [LinhaDaLetra]) -> [LinhaDaLetra] {
        let ordenadas = linhas.enumerated().sorted {
            ($0.element.inicioS ?? .greatestFiniteMagnitude, $0.offset) < ($1.element.inicioS ?? .greatestFiniteMagnitude, $1.offset)
        }.map(\.element)
        return ordenadas.enumerated().map { i, l in
            LinhaDaLetra(id: "L\(i + 1)", texto: l.texto, palavras: l.palavras, inicioS: l.inicioS, fimS: l.fimS,
                         inicioNaGrade: l.inicioNaGrade, fimNaGrade: l.fimNaGrade, secao: l.secao, anacruse: l.anacruse,
                         terminaDepoisDaSecao: l.terminaDepoisDaSecao, confianca: l.confianca, gancho: nil, origem: l.origem)
        }
    }

    private static func aplicarGanchos(_ linhas: [LinhaDaLetra], _ porLinha: [String: String]) -> [LinhaDaLetra] {
        linhas.map { l in
            guard let g = porLinha[l.id] else { return l }
            return LinhaDaLetra(id: l.id, texto: l.texto, palavras: l.palavras, inicioS: l.inicioS, fimS: l.fimS,
                                inicioNaGrade: l.inicioNaGrade, fimNaGrade: l.fimNaGrade, secao: l.secao, anacruse: l.anacruse,
                                terminaDepoisDaSecao: l.terminaDepoisDaSecao, confianca: l.confianca, gancho: g, origem: l.origem)
        }
    }

    /// Interpola os tempos nulos entre âncoras (inícios não decrescentes), como o `ExtratorDePalavras`.
    private static func interpolar(_ inicios: inout [Double?], _ fins: inout [Double?]) {
        var i = 0
        while i < inicios.count {
            guard inicios[i] == nil else { i += 1; continue }
            var j = i
            while j < inicios.count && inicios[j] == nil { j += 1 }
            let esquerda = i > 0 ? fins[i - 1] : nil
            let direita = j < inicios.count ? inicios[j] : nil
            let lo = esquerda ?? direita ?? 0
            var hi = direita ?? esquerda ?? lo
            if hi < lo { hi = lo }
            let n = j - i
            for k in i..<j {
                let f = n > 1 ? Double(k - i) / Double(n) : 0
                let f2 = n > 0 ? Double(k - i + 1) / Double(n) : 1
                inicios[k] = lo + (hi - lo) * f
                fins[k] = lo + (hi - lo) * f2
            }
            i = j
        }
    }

    /// Needleman–Wunsch entre tokens colados (ordem do texto) e transcritos (ordem do tempo). Devolve, por token colado, a âncora
    /// transcrita (índice, ou nil); e o vetor de transcritos pareados.
    static func needlemanWunsch(colados a: [String], transcritos b: [String]) -> (ancoraDe: [Int?], pareadas: [Bool]) {
        let n = a.count, m = b.count
        var ancoraDe = [Int?](repeating: nil, count: n)
        var pareadas = [Bool](repeating: false, count: m)
        guard n > 0, m > 0 else { return (ancoraDe, pareadas) }

        func casa(_ i: Int, _ j: Int) -> Bool {
            a[i] == b[j] || NormalizacaoDaLetra.similaridadeDeCaracteres(a[i], b[j]) >= limiarDeCaractere
        }
        // custo: 0 em casamento (igual/quase), 1 em substituição, 1 em lacuna.
        var dp = Array(repeating: Array(repeating: 0, count: m + 1), count: n + 1)
        for i in 0...n { dp[i][0] = i }
        for j in 0...m { dp[0][j] = j }
        for i in 1...n {
            for j in 1...m {
                let diag = dp[i - 1][j - 1] + (casa(i - 1, j - 1) ? 0 : 1)
                dp[i][j] = min(diag, dp[i - 1][j] + 1, dp[i][j - 1] + 1)
            }
        }
        // Traceback (preferência: diagonal, depois cima, depois esquerda — determinístico).
        var i = n, j = m
        while i > 0 && j > 0 {
            let diag = dp[i - 1][j - 1] + (casa(i - 1, j - 1) ? 0 : 1)
            if dp[i][j] == diag {
                if casa(i - 1, j - 1) { ancoraDe[i - 1] = j - 1; pareadas[j - 1] = true }
                i -= 1; j -= 1
            } else if dp[i][j] == dp[i - 1][j] + 1 {
                i -= 1
            } else {
                j -= 1
            }
        }
        return (ancoraDe, pareadas)
    }
}
