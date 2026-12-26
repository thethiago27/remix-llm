import Accelerate
import CoreML
import Foundation

// O que os separadores em CoreML (HTDemucs, DrumSep e Mel-Band RoFormer) têm em comum: abrir o modelo, prever um bloco e percorrer a música
// em blocos com sobreposição. As contas por amostra são do Accelerate, que roda igual no build de debug (o do `swift run`), e os blocos podem
// ser previstos ao mesmo tempo: a CPU não ocupa todos os núcleos com um bloco só.

/// Um `.mlmodelc` que recebe um bloco estéreo `[1, 2, L]` em Float32 e devolve faixas de `L` amostras em Float32 ou Float16.
final class PrevisorDeAudioCoreML: @unchecked Sendable {
    let bloco: Int
    let unidades: MLComputeUnits
    private let modelo: MLModel
    private let entrada: String
    private let saida: String
    private let formaDaSaida: [Int]

    /// `faixas`: as dimensões da saída entre o lote e as amostras ([4, 2] no HTDemucs, [2] no refino vocal). `interface` descreve o contrato na
    /// mensagem de recusa.
    init(compilado: URL, unidades: MLComputeUnits, faixas: [Int], interface: String) throws {
        let configuracao = MLModelConfiguration()
        configuracao.computeUnits = unidades
        self.unidades = unidades
        do {
            modelo = try MLModel(contentsOf: compilado, configuration: configuracao)
        } catch {
            throw ErroDaSeparacaoCoreML.modelo("o CoreML não abriu \(compilado.lastPathComponent) (\(error.localizedDescription))")
        }
        let entradas = modelo.modelDescription.inputDescriptionsByName
        let saidas = modelo.modelDescription.outputDescriptionsByName
        guard entradas.count == 1, saidas.count == 1, let (nomeDaEntrada, descricaoDaEntrada) = entradas.first,
              let (nomeDaSaida, descricaoDaSaida) = saidas.first,
              let restricaoDaEntrada = descricaoDaEntrada.multiArrayConstraint, let restricaoDaSaida = descricaoDaSaida.multiArrayConstraint
        else { throw ErroDaSeparacaoCoreML.modelo(interface) }
        let formaDaEntrada = restricaoDaEntrada.shape.map(\.intValue)
        guard restricaoDaEntrada.dataType == .float32, [.float32, .float16].contains(restricaoDaSaida.dataType),
              formaDaEntrada.count == 3, formaDaEntrada[0] == 1, formaDaEntrada[1] == 2, formaDaEntrada[2] > 0,
              restricaoDaSaida.shape.map(\.intValue) == [1] + faixas + [formaDaEntrada[2]]
        else { throw ErroDaSeparacaoCoreML.modelo(interface) }
        bloco = formaDaEntrada[2]
        entrada = nomeDaEntrada
        saida = nomeDaSaida
        formaDaSaida = [1] + faixas + [bloco]
    }

    /// As faixas do bloco, uma depois da outra. Usa a previsão assíncrona do CoreML (macOS 14), que aceita várias chamadas ao mesmo tempo no mesmo
    /// `MLModel` (a síncrona promete só uma por vez) e não prende uma thread do Swift Concurrency. Nunca espere por ela com um semáforo: o CoreML
    /// responde pelo mesmo pool de threads, e com todas elas esperando nada anda.
    func prever(_ mix: [Float]) async throws -> [Float] {
        precondition(mix.count == 2 * bloco, "o bloco do mix precisa de 2 × \(bloco) amostras")
        let resultado = try await modelo.prediction(from: entradas(mix))
        return try autoreleasepool {
            guard let valores = resultado.featureValue(for: saida)?.multiArrayValue, valores.shape.map(\.intValue) == formaDaSaida else {
                throw ErroDaSeparacaoCoreML.modelo("a saída não tem a forma \(formaDaSaida)")
            }
            return try Self.faixas(de: valores)
        }
    }

    private func entradas(_ mix: [Float]) throws -> MLDictionaryFeatureProvider {
        let array = try MLMultiArray(shape: [1, 2, NSNumber(value: bloco)], dataType: .float32)
        array.withUnsafeMutableBufferPointer(ofType: Float.self) { destino, passos in
            mix.withUnsafeBufferPointer { origem in
                for canal in 0..<2 {
                    Self.copiar(origem.baseAddress! + canal * bloco, 1, destino.baseAddress! + canal * passos[1], passos[2], bloco)
                }
            }
        }
        return try MLDictionaryFeatureProvider(dictionary: [entrada: MLFeatureValue(multiArray: array)])
    }

    private static func copiar(_ origem: UnsafePointer<Float>, _ passoDaOrigem: Int, _ destino: UnsafeMutablePointer<Float>, _ passoDoDestino: Int, _ n: Int) {
        if passoDaOrigem == 1 && passoDoDestino == 1 {
            destino.update(from: origem, count: n)
        } else {
            for i in 0..<n { destino[i * passoDoDestino] = origem[i * passoDaOrigem] }
        }
    }

    /// Copia o tensor linha a linha. A saída pode vir com as linhas acolchoadas (a Neural Engine e a GPU alinham a última dimensão): os strides
    /// mandam, nunca o índice corrido.
    static func faixas(de valores: MLMultiArray) throws -> [Float] {
        let forma = valores.shape.map(\.intValue), passos = valores.strides.map(\.intValue)
        let n = forma.last ?? 0, passo = passos.last ?? 1
        let linhas = forma.dropLast().reduce(1, *)
        func deslocamento(_ linha: Int) -> Int {
            var resto = linha, total = 0
            for d in stride(from: forma.count - 2, through: 0, by: -1) {
                total += (resto % forma[d]) * passos[d]
                resto /= forma[d]
            }
            return total
        }
        let tipo = valores.dataType
        guard tipo == .float32 || tipo == .float16 else { throw ErroDaSeparacaoCoreML.modelo("a saída não é Float32 nem Float16") }
        return [Float](unsafeUninitializedCapacity: linhas * n) { destino, contagem in
            valores.withUnsafeBytes { bytes in
                for linha in 0..<linhas where n > 0 {
                    let alvo = destino.baseAddress! + linha * n
                    if tipo == .float32 {
                        copiar(bytes.baseAddress!.assumingMemoryBound(to: Float.self) + deslocamento(linha), passo, alvo, 1, n)
                    } else {
                        let origem = bytes.baseAddress!.assumingMemoryBound(to: UInt16.self) + deslocamento(linha)
                        var contiguos: [UInt16] = []
                        if passo != 1 { contiguos = (0..<n).map { origem[$0 * passo] } }
                        contiguos.withUnsafeBufferPointer { juntos in
                            var de = vImage_Buffer(data: UnsafeMutableRawPointer(mutating: passo == 1 ? origem : juntos.baseAddress!),
                                                   height: 1, width: vImagePixelCount(n), rowBytes: n * 2)
                            var para = vImage_Buffer(data: alvo, height: 1, width: vImagePixelCount(n), rowBytes: n * 4)
                            vImageConvert_Planar16FtoPlanarF(&de, &para, 0)
                        }
                    }
                }
            }
            contagem = linhas * n
        }
    }
}

/// Uma música inteira por blocos do modelo, com 25% de sobreposição em seno² e cosseno² (somam 1).
enum MotorDeBlocos {
    /// O que o modelo recebe e devolve, fora do áudio.
    struct Contrato {
        let bloco: Int
        /// As faixas de `bloco` amostras que o modelo devolve.
        let faixas: Int
        /// As primeiras faixas que interessam a quem chama; as outras não são acumuladas.
        let faixasUteis: Int
        /// O modelo recebe `(x − media) / desvio` e a saída volta com os dois.
        var media: Float = 0
        var desvio: Float = 1
        /// "o modelo", nas mensagens de erro.
        let nome: String
        /// `faixasUteis` × `mix.amostras` valores subtraídos da saída de cada bloco antes da soma: o resultado passa a ser a diferença para eles, e
        /// uma saída igual à referência dá zero exato, sem o arredondamento das janelas.
        var referencia: [Float]?
    }

    /// Quantos blocos podem ser previstos ao mesmo tempo com a memória que sobra depois da `necessaria` (sempre ao menos um).
    static func simultaneas(maximo: Int, extraPorBloco: UInt64, necessaria: UInt64, limite: UInt64) -> Int {
        guard maximo > 1, extraPorBloco > 0, limite > necessaria else { return 1 }
        return 1 + min(maximo - 1, Int((limite - necessaria) / extraPorBloco))
    }

    /// `faixasUteis` × `mix.amostras` valores, faixa por faixa. Prevê `simultaneas` blocos por vez e soma na ordem da música, então o resultado
    /// não depende de quantos rodam juntos. `cancelado` é conferido antes de cada grupo e `progresso` recebe a fração depois de cada bloco.
    static func processar(_ mix: AudioNativo, contrato: Contrato, simultaneas: Int, progresso: (Double) -> Void, cancelado: () -> Bool,
                          prever: @escaping @Sendable ([Float]) async throws -> [Float]) async throws -> [Float] {
        let n = mix.amostras, bloco = contrato.bloco, faixas = contrato.faixasUteis
        var soma = [Float](repeating: 0, count: faixas * n)
        guard n > 0 else { return soma }
        if let referencia = contrato.referencia { precondition(referencia.count == soma.count, "a referência precisa do tamanho da saída") }
        let cruzamento = SeparacaoEmBlocos.sobreposicao(bloco: bloco)
        let inicios = Array(stride(from: 0, to: max(n - cruzamento, 1), by: max(bloco - cruzamento, 1)))
        let subida = (0..<cruzamento).map { Float(pow(sin(Double.pi / 2 * (Double($0) + 0.5) / Double(cruzamento)), 2)) }
        let descida = (0..<cruzamento).map { Float(pow(cos(Double.pi / 2 * (Double($0) + 0.5) / Double(cruzamento)), 2)) }
        let unidade = [Float](repeating: 1, count: bloco)

        var feitos = 0
        while feitos < inicios.count {
            if cancelado() { throw CancellationError() }
            let grupo = feitos..<min(feitos + max(simultaneas, 1), inicios.count)
            let saidas = try await preverGrupo(grupo.map { entrada(mix, inicio: inicios[$0], contrato: contrato) }) {
                try await preverFinito($0, nome: contrato.nome, prever)
            }
            for (w, var saida) in zip(grupo, saidas) {
                guard saida.count == contrato.faixas * bloco else {
                    throw ErroDaSeparacaoCoreML.modelo("\(contrato.nome) devolveu \(saida.count) valores no lugar de \(contrato.faixas * bloco)")
                }
                let inicio = inicios[w], m = min(bloco, n - inicio)
                var janela = unidade
                if w > 0 { janela.replaceSubrange(0..<cruzamento, with: subida) }
                if w < inicios.count - 1 { janela.replaceSubrange((bloco - cruzamento)..<bloco, with: descida) }
                var (desvio, media) = (contrato.desvio, contrato.media)
                saida.withUnsafeMutableBufferPointer { s in
                    soma.withUnsafeMutableBufferPointer { destino in
                        for faixa in 0..<faixas {
                            let origem = s.baseAddress! + faixa * bloco, alvo = destino.baseAddress! + faixa * n + inicio
                            vDSP_vsmsa(origem, 1, &desvio, &media, origem, 1, vDSP_Length(m))
                            contrato.referencia?.withUnsafeBufferPointer {
                                vDSP_vsub($0.baseAddress! + faixa * n + inicio, 1, origem, 1, origem, 1, vDSP_Length(m))
                            }
                            vDSP_vma(origem, 1, janela, 1, alvo, 1, alvo, 1, vDSP_Length(m))
                        }
                    }
                }
                progresso(Double(w + 1) / Double(inicios.count))
            }
            feitos = grupo.upperBound
        }
        return soma
    }

    /// A previsão do bloco, sem NaN nem infinito. Num trecho quase mudo (um fade-out), as contas em FP16 do HTDemucs perdem a precisão e o bloco
    /// inteiro sai NaN. Aí o bloco é previsto de novo com o pico em 1, e a saída volta à escala dele (o modelo acompanha o ganho da entrada).
    /// Se nem assim sair finito, é erro: um stem com NaN não pode chegar ao cache.
    private static func preverFinito(_ entrada: [Float], nome: String, _ prever: @Sendable ([Float]) async throws -> [Float]) async throws -> [Float] {
        let saida = try await prever(entrada)
        if finitos(saida) { return saida }
        let pico = vDSP.maximumMagnitude(entrada)
        if pico.isFinite, pico > 0 {
            let refeita = vDSP.multiply(pico, try await prever(vDSP.divide(entrada, pico)))
            if finitos(refeita) { return refeita }
        }
        throw ErroDaSeparacaoCoreML.modelo("\(nome) devolveu valores inválidos (NaN ou infinito)")
    }

    /// Zero vezes um NaN ou um infinito é NaN, e a soma leva o NaN até o fim.
    static func finitos(_ valores: UnsafeBufferPointer<Float>) -> Bool {
        guard let base = valores.baseAddress else { return true }
        var zeros: Float = 0, soma: Float = 0
        vDSP_dotpr(base, 1, &zeros, 0, &soma, vDSP_Length(valores.count))
        return soma == 0
    }

    static func finitos(_ valores: [Float]) -> Bool { valores.withUnsafeBufferPointer { finitos($0) } }

    /// Os dois canais do bloco em sequência, normalizados, com zeros depois do fim da música.
    private static func entrada(_ mix: AudioNativo, inicio: Int, contrato: Contrato) -> [Float] {
        let bloco = contrato.bloco, m = min(bloco, mix.amostras - inicio)
        var (menosMedia, desvio) = (-contrato.media, contrato.desvio)
        var entrada = [Float](repeating: 0, count: 2 * bloco)
        entrada.withUnsafeMutableBufferPointer { destino in
            for canal in 0..<2 {
                let alvo = destino.baseAddress! + canal * bloco
                mix.comCanal(canal) { vDSP_vsadd($0.baseAddress! + inicio, 1, &menosMedia, alvo, 1, vDSP_Length(m)) }
                vDSP_vsdiv(alvo, 1, &desvio, alvo, 1, vDSP_Length(m))
            }
        }
        return entrada
    }

    /// As saídas na ordem das entradas. O primeiro erro cancela os outros blocos do grupo.
    private static func preverGrupo(_ entradas: [[Float]], _ prever: @escaping @Sendable ([Float]) async throws -> [Float]) async throws -> [[Float]] {
        if entradas.count == 1 { return [try await prever(entradas[0])] }
        return try await withThrowingTaskGroup(of: (Int, [Float]).self) { grupo in
            for (i, entrada) in entradas.enumerated() { grupo.addTask { (i, try await prever(entrada)) } }
            var saidas = [[Float]](repeating: [], count: entradas.count)
            for try await (i, saida) in grupo { saidas[i] = saida }
            return saidas
        }
    }
}
