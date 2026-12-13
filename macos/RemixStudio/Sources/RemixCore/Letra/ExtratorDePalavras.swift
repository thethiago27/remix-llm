import Foundation

// Feature da Letra (Componente 1, tarefa 1.3): a função pura que vira as *runs* de um `SpeechTranscriber.Result` em palavras com tempo.
// Fica fora do `Speech.framework` para os testes a alcançarem: recebe runs já extraídas (texto, intervalo?, confiança?) e o intervalo total do
// Result (para interpolar as bordas). O `TranscritorDaApple` (2.2) é quem lê o `AttributedString` e monta as `RunDeFala`.

public enum ExtratorDePalavras {
    /// Uma run do `AttributedString` do Result: o texto, o intervalo de áudio (quando há) e a confiança da transcrição.
    public struct RunDeFala: Sendable, Equatable {
        public let texto: String
        public let inicio: Double?
        public let fim: Double?
        public let confianca: Double?

        public init(texto: String, inicio: Double? = nil, fim: Double? = nil, confianca: Double? = nil) {
            self.texto = texto
            self.inicio = inicio
            self.fim = fim
            self.confianca = confianca
        }
    }

    /// Divide cada run em palavras (por espaço), repartindo o intervalo de uma run com várias palavras por número de caracteres (bordas não
    /// decrescentes) e interpolando as runs sem intervalo entre as vizinhas com tempo. Devolve `[PalavraTranscrita]` ordenada por início, sem
    /// texto vazio, com `fim >= inicio`.
    public static func palavras(deRuns runs: [RunDeFala], intervalo: (inicio: Double, fim: Double)? = nil) -> [PalavraTranscrita] {
        // 1. Expande as runs em palavras; as com intervalo ganham tempo já; as sem ficam pendentes (inicio/fim nil).
        var textos: [String] = []
        var confiancas: [Double?] = []
        var inicios: [Double?] = []
        var fins: [Double?] = []

        for run in runs {
            let palavras = run.texto.split(whereSeparator: { $0.isWhitespace }).map(String.init)
            guard !palavras.isEmpty else { continue }
            if let a = run.inicio, let b = run.fim, a.isFinite, b.isFinite {
                let alto = max(a, b)
                let lens = palavras.map { Double(max($0.count, 1)) }
                let total = lens.reduce(0, +)
                var acc = 0.0
                for (i, palavra) in palavras.enumerated() {
                    let ini = a + (alto - a) * acc / total
                    acc += lens[i]
                    let fim = a + (alto - a) * acc / total
                    textos.append(palavra); confiancas.append(run.confianca); inicios.append(ini); fins.append(fim)
                }
            } else {
                for palavra in palavras { textos.append(palavra); confiancas.append(run.confianca); inicios.append(nil); fins.append(nil) }
            }
        }

        // 2. Interpola cada bloco de palavras pendentes entre as âncoras vizinhas (ou as bordas do intervalo total).
        var i = 0
        while i < textos.count {
            guard inicios[i] == nil else { i += 1; continue }
            var j = i
            while j < textos.count && inicios[j] == nil { j += 1 }   // [i, j) é o bloco pendente

            let esquerda = i > 0 ? fins[i - 1] : nil
            let direita = j < textos.count ? inicios[j] : nil
            let lo = esquerda ?? intervalo?.inicio ?? direita ?? 0
            var hi = direita ?? intervalo?.fim ?? esquerda ?? lo
            if hi < lo { hi = lo }

            let lens = (i..<j).map { Double(max(textos[$0].count, 1)) }
            let total = lens.reduce(0, +)
            var acc = 0.0
            for k in i..<j {
                let ini = lo + (hi - lo) * acc / total
                acc += lens[k - i]
                let fim = lo + (hi - lo) * acc / total
                inicios[k] = ini; fins[k] = fim
            }
            i = j
        }

        // 3. Monta as palavras e ordena por início (estável).
        let palavras = (0..<textos.count).map { idx in
            PalavraTranscrita(texto: textos[idx], inicio: inicios[idx] ?? 0, fim: max(fins[idx] ?? 0, inicios[idx] ?? 0), confianca: confiancas[idx])
        }
        return palavras.enumerated().sorted { ($0.element.inicio, $0.offset) < ($1.element.inicio, $1.offset) }.map(\.element)
    }
}
