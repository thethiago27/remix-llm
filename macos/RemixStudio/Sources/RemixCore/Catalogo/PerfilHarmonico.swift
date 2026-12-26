import Accelerate
import Foundation

/// Análise de croma por compasso, compatibilidade harmônica por seção, busca de transposição
/// e estimativa de tom via perfis de Krumhansl-Schmuckler (Requisitos 6.1–6.11, Properties 7–10).
public enum PerfilHarmonico {
    public static let versaoAlgoritmo = 1

    /// Perfis tonais de Krumhansl-Schmuckler (Dó maior e Dó menor).
    public static let krumhanslMaior: [Double] = [6.35, 2.23, 3.48, 2.33, 4.38, 4.09, 2.52, 5.19, 2.39, 3.66, 2.29, 2.88]
    public static let krumhanslMenor: [Double] = [6.33, 2.68, 3.52, 5.38, 2.60, 3.53, 2.54, 4.75, 3.98, 2.69, 3.34, 3.17]

    // MARK: Extração de croma por compasso (6.1)

    /// Calcula o croma de 12 classes de altura por compasso, cada vetor normalizado para somar 1 (ou zeros se silencioso).
    public static func cromaPorCompasso(audio: AudioNativo, compassos: Int) -> [[Double]] {
        let nCompassos = max(1, compassos)
        let total = audio.amostras
        guard total > 0, audio.canais > 0, audio.taxa.isFinite, audio.taxa > 0 else {
            return Array(repeating: [Double](repeating: 0, count: 12), count: nCompassos)
        }

        // Mixagem mono plana. As contas são do Accelerate: num build de debug, os mesmos laços em Swift levavam 0,3 s por loop.
        let n = vDSP_Length(total)
        var mono = [Double](repeating: 0, count: total)
        audio.comCanal(0) { vDSP_vspdp($0.baseAddress!, 1, &mono, 1, n) }
        if audio.canais > 1 {
            var direito = [Double](repeating: 0, count: total)
            audio.comCanal(1) { vDSP_vspdp($0.baseAddress!, 1, &direito, 1, n) }
            var metade = 0.5
            vDSP_vasmD(mono, 1, direito, 1, &metade, &mono, 1, n)
        }

        // Subamostragem pela média de cada bloco (5.512,5 Hz para 44.100 Hz), leve e suficiente para o croma até B5.
        let fator = max(1, Int((audio.taxa / 5512.5).rounded()))
        let taxaEfetiva = audio.taxa / Double(fator)
        let nSub = max(1, total / fator)
        var sinal = [Double](repeating: 0, count: nSub)
        if fator == 1 {
            sinal = mono
        } else if total < fator {
            vDSP_meanvD(mono, 1, &sinal, n)
        } else {
            vDSP_desampD(mono, vDSP_Stride(fator), [Double](repeating: 1 / Double(fator), count: fator), &sinal, vDSP_Length(nSub), vDSP_Length(fator))
        }

        // Frequências MIDI 36..83 (C2..B5) abaixo de Nyquist.
        let notas: [(classe: Int, omega: Double)] = (36...83).compactMap { midi in
            let freq = 440.0 * pow(2.0, Double(midi - 69) / 12.0)
            return freq < taxaEfetiva * 0.45 ? (midi % 12, 2.0 * Double.pi * freq / taxaEfetiva) : nil
        }

        var resultado: [[Double]] = []
        resultado.reserveCapacity(nCompassos)
        let tamJanela = 512
        let hop = 256

        for k in 0..<nCompassos {
            let inicio = (k * nSub) / nCompassos
            let fim = ((k + 1) * nSub) / nCompassos
            var croma = [Double](repeating: 0, count: 12)
            let len = fim - inicio
            guard len > 0 else {
                resultado.append(croma)
                continue
            }

            // até 16 janelas por compasso; um compasso menor que a janela entra inteiro
            let passo = max(hop, (len - tamJanela) / 16)
            let janelas = len <= tamJanela ? 1 : min(16, (len - tamJanela) / passo + 1)
            acumular(sinal, inicio: inicio, tamanho: min(len, tamJanela), passo: passo, janelas: janelas, notas: notas, em: &croma)

            let soma = croma.reduce(0, +)
            if soma > 1e-12 && soma.isFinite {
                for i in 0..<12 { croma[i] /= soma }
            } else {
                croma = [Double](repeating: 0, count: 12)
            }
            resultado.append(croma)
        }

        return resultado
    }

    /// Soma em `croma` a amplitude de cada nota em cada janela de Hann: um produto de matrizes entre as senoides das notas e as janelas.
    private static func acumular(_ sinal: [Double], inicio: Int, tamanho: Int, passo: Int, janelas: Int,
                                 notas: [(classe: Int, omega: Double)], em croma: inout [Double]) {
        guard tamanho >= 8, !notas.isEmpty else { return }
        let n = vDSP_Length(tamanho)
        // cada linha é uma nota: primeiro os cossenos de todas, depois os senos
        var senoides = [Double](repeating: 0, count: 2 * notas.count * tamanho)
        var fases = [Double](repeating: 0, count: tamanho)
        senoides.withUnsafeMutableBufferPointer { s in
            var quantos = Int32(tamanho)
            for (k, nota) in notas.enumerated() {
                var (zero, omega) = (0.0, nota.omega)
                vDSP_vrampD(&zero, &omega, &fases, 1, n)
                vvsincos(s.baseAddress! + (notas.count + k) * tamanho, s.baseAddress! + k * tamanho, fases, &quantos)
            }
        }
        // cada coluna é uma janela do sinal
        var hann = [Double](repeating: 0, count: tamanho)
        var (zero, omega) = (0.0, 2.0 * Double.pi / Double(tamanho - 1))
        vDSP_vrampD(&zero, &omega, &fases, 1, n)
        var quantos = Int32(tamanho)
        vvcos(&hann, fases, &quantos)
        var (menosMeio, meio) = (-0.5, 0.5)
        vDSP_vsmsaD(hann, 1, &menosMeio, &meio, &hann, 1, n)
        var trechos = [Double](repeating: 0, count: tamanho * janelas)
        sinal.withUnsafeBufferPointer { x in
            trechos.withUnsafeMutableBufferPointer { t in
                for j in 0..<janelas {
                    vDSP_vmulD(x.baseAddress! + inicio + j * passo, 1, hann, 1, t.baseAddress! + j, vDSP_Stride(janelas), n)
                }
            }
        }
        var partes = [Double](repeating: 0, count: 2 * notas.count * janelas)
        vDSP_mmulD(senoides, 1, trechos, 1, &partes, 1, vDSP_Length(2 * notas.count), vDSP_Length(janelas), n)
        partes.withUnsafeBufferPointer { p in
            var amplitudes = [Double](repeating: 0, count: janelas)
            for (k, nota) in notas.enumerated() {
                var soma = 0.0
                vDSP_vdistD(p.baseAddress! + k * janelas, 1, p.baseAddress! + (notas.count + k) * janelas, 1, &amplitudes, 1, vDSP_Length(janelas))
                vDSP_sveD(amplitudes, 1, &soma, vDSP_Length(janelas))
                croma[nota.classe] += soma
            }
        }
    }

    /// Obtém o Perfil Harmônico do cache SQLite ou calcula decodificando o áudio (Requisitos 6.1, 6.2, 6.11).
    /// Devolve `nil` se o arquivo não puder ser decodificado.
    public static func obterOuCalcular(recurso: RecursoDeSom, indice: IndiceDoCatalogo?) -> [[Double]]? {
        guard recurso.tipo == .loop else { return nil }
        let chave = recurso.assinaturaDoArquivo
        if let salvo = try? indice?.lerPerfil(chaveArquivo: chave, versao: versaoAlgoritmo) {
            return salvo
        }
        guard let audio = DecodificadorDeLoops.decodificar(
            recurso.urlCompleta, duracaoMaximaS: 32.0, forcarEstereo: true
        ) else {
            return nil
        }
        let compassos = max(1, recurso.compassos > 0 ? recurso.compassos : 1)
        let croma = cromaPorCompasso(audio: audio, compassos: compassos)
        try? indice?.gravarPerfil(chaveArquivo: chave, croma: croma, versao: versaoAlgoritmo)
        return croma
    }

    /// Os perfis de vários loops, na ordem pedida, calculados em vários núcleos. Cada perfil novo vai para o índice assim que sai, então uma
    /// busca cancelada no meio não perde o que já fez; os loops que ela não chegou a analisar ficam `nil`.
    public static func obterOuCalcular(recursos: [RecursoDeSom], indice: IndiceDoCatalogo?) -> [[[Double]]?] {
        var perfis = [[[Double]]?](repeating: nil, count: recursos.count)
        let bloco = 64  // entre um bloco e outro, a busca confere o cancelamento
        perfis.withUnsafeMutableBufferPointer { buffer in
            nonisolated(unsafe) let saida = buffer  // cada iteração escreve só a posição dela
            for inicio in stride(from: 0, to: recursos.count, by: bloco) where !Task.isCancelled {
                DispatchQueue.concurrentPerform(iterations: min(bloco, recursos.count - inicio)) { k in
                    saida[inicio + k] = obterOuCalcular(recurso: recursos[inicio + k], indice: indice)
                }
            }
        }
        return perfis
    }

    // MARK: Compatibilidade harmônica, alinhamento e transposição (6.3–6.10)

    /// Classes de altura (0..11) que formam um acorde.
    public static func notasDoAcorde(_ acorde: Acorde) -> Set<Int> {
        guard acorde.tonica >= 0 else { return [] }
        let base = ((acorde.tonica % 12) + 12) % 12
        let intervalos: [Int] = switch acorde.qualidade {
        case .maior: [0, 4, 7]
        case .menor: [0, 3, 7]
        case .cinco: [0, 7]
        case .indefinida: [0]
        }
        return Set(intervalos.map { (base + $0) % 12 })
    }

    /// Transpõe um perfil harmônico ciclicamente por `semitons`.
    public static func transporPerfil(_ perfil: [[Double]], semitons: Int) -> [[Double]] {
        let s = ((semitons % 12) + 12) % 12
        guard s != 0 else { return perfil }
        return perfil.map { vetor in
            var out = [Double](repeating: 0, count: 12)
            for i in 0..<min(12, vetor.count) {
                out[(i + s) % 12] = vetor[i]
            }
            return out
        }
    }

    /// Média dos vetores de croma ao longo dos compassos do loop.
    public static func cromaMedio(_ perfil: [[Double]]) -> [Double] {
        guard !perfil.isEmpty else { return [Double](repeating: 0, count: 12) }
        var soma = [Double](repeating: 0, count: 12)
        for v in perfil {
            for i in 0..<min(12, v.count) { soma[i] += v[i] }
        }
        let n = Double(perfil.count)
        return soma.map { $0 / n }
    }

    /// Requisitos 6.3 e 6.4 (Property 8): compatibilidade em `[0, 1]`, alinhando compasso `k` da seção a `k mod nLoop`.
    /// Sem acordes na seção, cai para Krumhansl (Requisito 6.9) quando `tomEfetivo` está presente.
    public static func compatibilidade(
        perfil: [[Double]],
        acordesPorCompasso: [Acorde],
        tomEfetivo: Tonalidade? = nil
    ) -> Double {
        guard !perfil.isEmpty else { return 0.0 }
        let nLoop = perfil.count
        var soma = 0.0
        var validos = 0

        for (k, acorde) in acordesPorCompasso.enumerated() {
            let notas = notasDoAcorde(acorde)
            guard !notas.isEmpty else { continue }
            let croma = perfil[k % nLoop]
            let fracaoNoAcorde = notas.reduce(0.0) { $0 + ( $1 < croma.count ? croma[$1] : 0.0 ) }
            var notasChoque = Set<Int>()
            for nota in notas {
                let meioTomAcima = (nota + 1) % 12
                if !notas.contains(meioTomAcima) {
                    notasChoque.insert(meioTomAcima)
                }
            }
            let fracaoChoque = notasChoque.reduce(0.0) { $0 + ( $1 < croma.count ? croma[$1] : 0.0 ) }
            let valor = min(1.0, max(0.0, fracaoNoAcorde - fracaoChoque))
            soma += valor
            validos += 1
        }

        if validos > 0 {
            return min(1.0, max(0.0, soma / Double(validos)))
        }
        if let tomEfetivo {
            return compatibilidadeSemAcorde(cromaMedio: cromaMedio(perfil), tomEfetivo: tomEfetivo)
        }
        return 0.5
    }

    /// Requisito 6.9 (Property 10): correlação de Pearson com o perfil de Krumhansl do Tom Efetivo, levada a `[0, 1]` por `(r + 1) / 2`.
    public static func compatibilidadeSemAcorde(cromaMedio: [Double], tomEfetivo: Tonalidade) -> Double {
        let modelo = perfilKrumhansl(para: tomEfetivo)
        let r = pearson(cromaMedio, modelo)
        return min(1.0, max(0.0, (r + 1.0) / 2.0))
    }

    /// Requisitos 6.7 e 6.8 (Property 9): argmax em `[-4, 4]` para papéis tonais, com desempate pelo menor `|shift|`
    /// e depois pelo negativo; transposição 0 para `percussao` e `bateria`.
    public static func melhorTransposicao(
        perfil: [[Double]],
        acordesPorSecao: [[Acorde]],
        tomEfetivo: Tonalidade? = nil,
        papel: PapelDoLoop
    ) -> (shift: Int, compat: Double) {
        guard papel.ehTonal else { return (0, 1.0) }
        guard !perfil.isEmpty else { return (0, 0.0) }

        var melhorShift = 0
        var melhorCompat = -1.0

        for shift in -4...4 {
            let transposto = transporPerfil(perfil, semitons: shift)
            let media: Double
            if acordesPorSecao.isEmpty {
                media = tomEfetivo.map { compatibilidadeSemAcorde(cromaMedio: cromaMedio(transposto), tomEfetivo: $0) } ?? 0.5
            } else {
                let valores = acordesPorSecao.map { compatibilidade(perfil: transposto, acordesPorCompasso: $0, tomEfetivo: tomEfetivo) }
                media = valores.reduce(0, +) / Double(valores.count)
            }

            if media > melhorCompat + 1e-12 {
                melhorCompat = media
                melhorShift = shift
            } else if abs(media - melhorCompat) <= 1e-12 {
                let absNovo = abs(shift)
                let absAtual = abs(melhorShift)
                if absNovo < absAtual || (absNovo == absAtual && shift < melhorShift) {
                    melhorCompat = media
                    melhorShift = shift
                }
            }
        }

        return (melhorShift, min(1.0, max(0.0, melhorCompat)))
    }

    /// Requisito 6.10: estima tônica e modo pela maior correlação de Pearson com os perfis de Krumhansl.
    public static func estimarTom(perfil: [[Double]]) -> Tonalidade? {
        let medio = cromaMedio(perfil)
        guard medio.reduce(0, +) > 1e-12 else { return nil }
        var melhor: (tom: Tonalidade, r: Double)?
        for tonica in 0..<12 {
            for modo in Modo.allCases {
                let tom = Tonalidade(tonica: tonica, modo: modo)
                let r = pearson(medio, perfilKrumhansl(para: tom))
                if let atual = melhor {
                    if r > atual.r { melhor = (tom, r) }
                } else {
                    melhor = (tom, r)
                }
            }
        }
        return melhor?.tom
    }

    /// Requisitos 6.5 e 6.6: extrai acordes por seção (`S1`, `S2`...), preferindo os do Viterbi dos detalhes quando há,
    /// e transpondo pelo `transporSemitons` do plano.
    public static func acordesPorSecao(
        analise: Analise,
        detalhes: DetalhesDaAnalise?,
        transporSemitons: Int
    ) -> [String: [Acorde]] {
        let fonteAcordes: [Acorde]
        if let viterbi = detalhes?.harmoniaViterbi, !viterbi.acordes.isEmpty {
            var porCompasso: [Acorde] = []
            porCompasso.reserveCapacity(analise.nCompassos)
            let total = max(0, analise.nCompassos)
            for i in 0..<total {
                let idx1 = 2 * i
                let idx2 = 2 * i + 1
                if idx1 < viterbi.acordes.count, viterbi.acordes[idx1].tonica >= 0 {
                    porCompasso.append(viterbi.acordes[idx1])
                } else if idx2 < viterbi.acordes.count {
                    porCompasso.append(viterbi.acordes[idx2])
                } else {
                    porCompasso.append(Acorde(tonica: -1, qualidade: .indefinida))
                }
            }
            fonteAcordes = porCompasso
        } else {
            fonteAcordes = analise.acordes
        }

        let transpostos = fonteAcordes.map { a -> Acorde in
            guard a.tonica >= 0 else { return a }
            return Acorde(tonica: (((a.tonica + transporSemitons) % 12) + 12) % 12, qualidade: a.qualidade)
        }

        var mapa: [String: [Acorde]] = [:]
        for secao in analise.secoes {
            let ini = max(0, secao.compassoInicio)
            let fim = max(ini, min(transpostos.count, ini + secao.compassos))
            if ini < fim {
                mapa[secao.id] = Array(transpostos[ini..<fim])
            } else {
                mapa[secao.id] = Array(repeating: Acorde(tonica: -1, qualidade: .indefinida), count: max(0, secao.compassos))
            }
        }
        return mapa
    }

    /// Calcula o Tom Efetivo (tom do plano ou da análise transposto por `transporSemitons`).
    public static func tomEfetivo(tomDoPlano: Tonalidade?, analise: Analise, transporSemitons: Int) -> Tonalidade {
        let base = tomDoPlano ?? analise.tonalidade
        return Tonalidade(tonica: (((base.tonica + transporSemitons) % 12) + 12) % 12, modo: base.modo)
    }

    // MARK: Auxiliares matemáticos

    public static func perfilKrumhansl(para tom: Tonalidade) -> [Double] {
        let base = tom.modo == .maior ? krumhanslMaior : krumhanslMenor
        let shift = ((tom.tonica % 12) + 12) % 12
        var out = [Double](repeating: 0, count: 12)
        for i in 0..<12 {
            out[(i + shift) % 12] = base[i]
        }
        return out
    }

    public static func pearson(_ x: [Double], _ y: [Double]) -> Double {
        let n = min(x.count, y.count)
        guard n > 0 else { return 0 }
        let mediaX = x.prefix(n).reduce(0, +) / Double(n)
        let mediaY = y.prefix(n).reduce(0, +) / Double(n)
        var num = 0.0, denX = 0.0, denY = 0.0
        for i in 0..<n {
            let dx = x[i] - mediaX
            let dy = y[i] - mediaY
            num += dx * dy
            denX += dx * dx
            denY += dy * dy
        }
        let den = sqrt(denX * denY)
        guard den > 1e-12, den.isFinite else { return 0 }
        return min(1.0, max(-1.0, num / den))
    }
}
