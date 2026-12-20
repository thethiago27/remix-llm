import AVFoundation
import Foundation

/// Renderizador MIDI offline baseado em `AVAudioEngine` (modo manual offline) + `AVAudioUnitSampler`.
///
/// Mantém um cache *lazy* por instrumento com escopo de job: cada instância é carregada apenas
/// uma vez (reaproveitada entre prévias, verificador v2, revisões e render final).
/// Em qualquer falha (arquivo ausente, `.exs` silencioso, erro de AudioUnit), cai para o próximo
/// candidato (Banco Livre) e, por fim, retorna `nil` para acionar a síntese C++20 do `RemixMotor`.
public final class RenderizadorSamplerOffline: SintetizadorExterno, @unchecked Sendable {
    public static let taxaPadrao = 44_100.0
    private static let maxFramesPorBloco: AVAudioFrameCount = 4096
    private static let instrumentosBaixo: Set<String> = ["sintetizado", "808", "slap", "reese", "baixo_eletrico"]
    private static let duracaoFadeOutAmostras = 132 // ~3 ms a 44.100 Hz
    /// CoreAudio/AUSampler não é thread-safe durante `AudioUnitInitialize` (`engine.start()` / `load*` / `stop()`).
    private static let lockAudioUnit = NSLock()

    private final class SlotDeInstrumento: @unchecked Sendable {
        let lock = NSLock()
        let fonte: FonteDeTimbre
        let engine: AVAudioEngine?
        let sampler: AVAudioUnitSampler?
        let formato: AVAudioFormat?
        let ganhoLinear: Float

        init(fonte: FonteDeTimbre, engine: AVAudioEngine? = nil, sampler: AVAudioUnitSampler? = nil,
             formato: AVAudioFormat? = nil, ganhoDB: Float = 0) {
            self.fonte = fonte
            self.engine = engine
            self.sampler = sampler
            self.formato = formato
            self.ganhoLinear = powf(10.0, ganhoDB / 20.0)
        }

        deinit {
            guard let engine else { return }
            RenderizadorSamplerOffline.lockAudioUnit.withLock { engine.stop() }
        }
    }

    private let resolvedor: ResolvedorDeTimbres?
    private let retrato: RetratoDoCatalogo?
    private let kitAtual: Kit
    private let modoAtual: ModoDeTimbres
    private let lockMapa = NSLock()
    private var slots: [String: SlotDeInstrumento] = [:]
    private var slotsPorID: [String: SlotDeInstrumento] = [:]
    private var mapaDeTimbres: [String: String] = [:]
    private var trocasRegistradas: [(instrumento: String, falhou: String, usado: String)] = []
    private let procedenciaBateriaLock = NSLock()
    private var procedenciaBateria: [String: FonteDeTimbre] = [:]

    public init(resolvedor: ResolvedorDeTimbres) {
        self.resolvedor = resolvedor
        self.retrato = nil
        self.kitAtual = .house
        self.modoAtual = resolvedor.modo
    }

    /// Inicializador do Catálogo de Sons (`F-SONS-DO-CATALOGO`): carrega cada `RecursoDeSom` por ID uma vez por job (Requisito 15.3).
    public init(retrato: RetratoDoCatalogo, modo: ModoDeTimbres = .automatico, kit: Kit = .house, mapaDeTimbres: [String: String] = [:]) {
        self.resolvedor = nil
        self.retrato = retrato
        self.kitAtual = kit
        self.modoAtual = modo
        self.mapaDeTimbres = mapaDeTimbres
    }

    public func atualizarMapaDeTimbres(_ novo: [String: String]) {
        lockMapa.withLock {
            for (k, v) in novo { mapaDeTimbres[k.lowercased()] = v }
        }
    }

    public func trocasDeTimbre() -> [(instrumento: String, falhou: String, usado: String)] {
        lockMapa.withLock { trocasRegistradas }
    }

    public func limparTrocasDeTimbre() {
        lockMapa.withLock { trocasRegistradas.removeAll() }
    }

    public func registrarProcedenciaBateria(_ nova: [String: FonteDeTimbre]) {
        procedenciaBateriaLock.withLock {
            for (k, v) in nova { procedenciaBateria[k] = v }
        }
    }

    public func procedenciaAtual() -> [String: FonteDeTimbre] {
        var resultado = procedenciaBateriaLock.withLock { procedenciaBateria }
        lockMapa.withLock {
            for (inst, slot) in slots {
                resultado[inst] = slot.fonte
            }
        }
        return resultado
    }

    public func sintetizar(instrumento: String, notasMIDI: [Double], duracaoAmostras: Int,
                           taxa: Double, desvioSemitons: Double, acento: Bool) -> AudioNativo? {
        guard modoAtual != .sintese else { return nil }
        guard taxa == Self.taxaPadrao, duracaoAmostras > 0, !notasMIDI.isEmpty else { return nil }
        guard let slot = obterOuCarregarSlot(instrumento) else { return nil }
        guard let engine = slot.engine, let sampler = slot.sampler, let formato = slot.formato else { return nil }

        let canaisSaida = Self.instrumentosBaixo.contains(instrumento.lowercased()) ? 1 : 2

        return slot.lock.withLock {
            // Silencia vozes residuais sem descarregar o instrumento.
            sampler.sendController(120, withValue: 0, onChannel: 0) // All Sound Off
            sampler.sendController(123, withValue: 0, onChannel: 0) // All Notes Off
            if let flush = AVAudioPCMBuffer(pcmFormat: formato, frameCapacity: 256) {
                _ = try? engine.renderOffline(256, to: flush)
            }

            // Aplica microafinação via Pitch Bend 14-bit (range padrão ±2 semitons do AUSampler).
            let notasInteiras: [UInt8] = notasMIDI.map { n in
                let base = Int((n - desvioSemitons).rounded())
                return UInt8(max(0, min(127, base)))
            }
            let bendClamped = max(-2.0, min(2.0, desvioSemitons))
            let valorBend = UInt16(max(0, min(16383, Int((8192.0 + (bendClamped / 2.0) * 8192.0).rounded()))))
            sampler.sendPitchBend(valorBend, onChannel: 0)

            let velocity: UInt8 = acento ? 112 : 88
            for nota in notasInteiras {
                sampler.startNote(nota, withVelocity: velocity, onChannel: 0)
            }

            var esquerda = [Float](repeating: 0, count: duracaoAmostras)
            var direita = [Float](repeating: 0, count: duracaoAmostras)
            let frameNoteOff = max(1, Int(Double(duracaoAmostras) * 0.92))
            var cursor = 0
            var enviouNoteOff = false

            guard let blocoBuffer = AVAudioPCMBuffer(pcmFormat: formato, frameCapacity: Self.maxFramesPorBloco) else {
                return nil
            }

            while cursor < duracaoAmostras {
                if !enviouNoteOff && cursor >= frameNoteOff {
                    for nota in notasInteiras { sampler.stopNote(nota, onChannel: 0) }
                    enviouNoteOff = true
                }
                let limite = (!enviouNoteOff && cursor < frameNoteOff) ? (frameNoteOff - cursor) : (duracaoAmostras - cursor)
                let frames = AVAudioFrameCount(min(Int(Self.maxFramesPorBloco), limite))
                guard frames > 0 else { break }
                blocoBuffer.frameLength = 0
                let status: AVAudioEngineManualRenderingStatus
                do {
                    status = try engine.renderOffline(frames, to: blocoBuffer)
                } catch {
                    return nil
                }
                guard status == .success || status == .insufficientDataFromInputNode else {
                    return nil
                }
                guard let dados = blocoBuffer.floatChannelData else { return nil }
                let copiados = min(Int(blocoBuffer.frameLength), duracaoAmostras - cursor)
                if copiados > 0 {
                    let lSrc = dados[0]
                    let rSrc = formato.channelCount > 1 ? dados[1] : dados[0]
                    for i in 0..<copiados {
                        let l = lSrc[i]
                        let r = rSrc[i]
                        esquerda[cursor + i] = l.isFinite ? l : 0
                        direita[cursor + i] = r.isFinite ? r : 0
                    }
                    cursor += copiados
                } else {
                    break
                }
            }
            if !enviouNoteOff {
                for nota in notasInteiras { sampler.stopNote(nota, onChannel: 0) }
            }

            // Fade-out curto no fim para evitar cliques.
            let fade = min(Self.duracaoFadeOutAmostras, duracaoAmostras)
            if fade > 1 {
                let inicioFade = duracaoAmostras - fade
                for i in 0..<fade {
                    let g = Float(fade - 1 - i) / Float(fade - 1)
                    esquerda[inicioFade + i] *= g
                    direita[inicioFade + i] *= g
                }
            }

            // Calibração de ganho e teto de segurança (<= 0.95).
            var pico: Float = 0
            for i in 0..<duracaoAmostras {
                let a = max(abs(esquerda[i]), abs(direita[i]))
                if a > pico { pico = a }
            }
            guard pico > 1e-6 else { return nil }

            let ganho = min(slot.ganhoLinear, 0.95 / pico)
            if canaisSaida == 1 {
                return try? AudioNativo.construir(canais: 1, amostras: duracaoAmostras, taxa: taxa) { _, dst in
                    for i in 0..<duracaoAmostras {
                        dst[i] = 0.5 * (esquerda[i] + direita[i]) * ganho
                    }
                }
            } else {
                return try? AudioNativo.construir(canais: 2, amostras: duracaoAmostras, taxa: taxa) { c, dst in
                    let src = c == 0 ? esquerda : direita
                    for i in 0..<duracaoAmostras {
                        dst[i] = src[i] * ganho
                    }
                }
            }
        }
    }

    // MARK: Carregamento lazy e probe de sanidade

    private func obterOuCarregarSlot(_ instrumento: String) -> SlotDeInstrumento? {
        let chave = instrumento.lowercased()
        if let retrato {
            return obterOuCarregarSlotPorID(chave, retrato: retrato)
        }
        if let existente = lockMapa.withLock({ slots[chave] }) {
            return existente.sampler != nil ? existente : nil
        }

        let candidatos = resolvedor?.candidatosDeInstrumento(para: chave) ?? []
        var escolhido: SlotDeInstrumento?
        for candidato in candidatos {
            if let carregado = Self.carregarCandidato(candidato) {
                escolhido = carregado
                break
            }
        }

        if let jaCriado = lockMapa.withLock({ slots[chave] }) {
            return jaCriado.sampler != nil ? jaCriado : nil
        }

        let final = escolhido ?? SlotDeInstrumento(fonte: .sintese)
        return lockMapa.withLock {
            if let jaCriado = slots[chave] {
                return jaCriado.sampler != nil ? jaCriado : nil
            }
            slots[chave] = final
            return final.sampler != nil ? final : nil
        }
    }

    /// Requisitos 15.3–15.5: carrega cada `RecursoDeSom` por ID uma única vez por job; `"sintese"` devolve `nil`;
    /// em caso de falha, cai para o próximo candidato determinístico do `RanqueadorDeSons` e registra a troca.
    private func obterOuCarregarSlotPorID(_ chave: String, retrato: RetratoDoCatalogo) -> SlotDeInstrumento? {
        let escolhidoID = lockMapa.withLock { mapaDeTimbres[chave] }
        if escolhidoID == "sintese" { return nil }

        let cacheChave = escolhidoID.map { "\(chave)|\($0)" } ?? "\(chave)|auto"
        if let existente = lockMapa.withLock({ slots[cacheChave] }) {
            return existente.sampler != nil ? existente : nil
        }

        var fila: [RecursoDeSom] = []
        if let id = escolhidoID, let r = retrato.porID[id] {
            fila.append(r)
        }
        for cand in RanqueadorDeSons.candidatosDeTimbre(instrumento: chave, kit: kitAtual, no: retrato) {
            if !fila.contains(where: { $0.id == cand.id }) {
                fila.append(cand)
            }
        }

        var slotFinal: SlotDeInstrumento?
        var idUsado: String?
        let idPedido = escolhidoID ?? fila.first?.id
        for recurso in fila {
            if let jaPorID = lockMapa.withLock({ slotsPorID[recurso.id] }) {
                if jaPorID.sampler != nil {
                    slotFinal = jaPorID
                    idUsado = recurso.id
                    break
                }
                continue
            }
            if let candidato = Self.candidato(de: recurso), let carregado = Self.carregarCandidato(candidato) {
                lockMapa.withLock { slotsPorID[recurso.id] = carregado }
                slotFinal = carregado
                idUsado = recurso.id
                break
            } else {
                lockMapa.withLock { slotsPorID[recurso.id] = SlotDeInstrumento(fonte: .sintese) }
            }
        }

        if let idPedido, idUsado != idPedido {
            lockMapa.withLock {
                trocasRegistradas.append((instrumento: chave, falhou: idPedido, usado: idUsado ?? "sintese"))
            }
        }

        let final = slotFinal ?? SlotDeInstrumento(fonte: .sintese)
        return lockMapa.withLock {
            slots[cacheChave] = final
            slots[chave] = final
            return final.sampler != nil ? final : nil
        }
    }

    /// Converte um `RecursoDeSom` do Catálogo (`inst`/`gm`) em `CandidatoDeInstrumento`.
    static func candidato(de recurso: RecursoDeSom) -> CandidatoDeInstrumento? {
        switch recurso.tipo {
        case .inst:
            return .exs(url: recurso.urlCompleta, nome: recurso.nome, ganhoDB: recurso.ganhoCalibracaoDB)
        case .gm:
            let relDir = (recurso.caminhoRelativo as NSString).deletingLastPathComponent
            let urlBanco: URL
            if relDir.isEmpty || relDir == "." {
                urlBanco = recurso.urlCompleta
            } else {
                let candidato = recurso.raiz.appendingPathComponent(recurso.caminhoRelativo)
                var isDir: ObjCBool = false
                if FileManager.default.fileExists(atPath: candidato.path, isDirectory: &isDir), !isDir.boolValue {
                    urlBanco = candidato
                } else {
                    urlBanco = recurso.urlCompleta
                }
            }
            let prog = ProgramaSoundBank(
                url: urlBanco,
                nomeDoBanco: recurso.pacote,
                nomeDoPrograma: recurso.nome,
                program: UInt8(max(0, min(127, recurso.program ?? 0))),
                bankMSB: UInt8(max(0, min(127, recurso.bankMSB ?? 0x79))),
                bankLSB: UInt8(max(0, min(127, recurso.bankLSB ?? 0))),
                ganhoDB: recurso.ganhoCalibracaoDB
            )
            return .soundBank(prog)
        case .loop, .kit:
            return nil
        }
    }

    /// Garante que o teto de calibração respeitado por cada nota é <= 0.95 (Property 22).
    public static let tetoCalibracao: Float = 0.95

    /// Aplica ganho de calibração + teto de segurança a amostras já renderizadas (usado também em teste de propriedade).
    public static func calibrarAmostras(_ amostras: [Float], ganhoDB: Float) -> [Float] {
        guard !amostras.isEmpty else { return [] }
        let finitas = amostras.map { $0.isFinite ? $0 : 0 }
        let pico = finitas.reduce(Float(0)) { max($0, abs($1)) }
        guard pico > 0 else { return finitas }
        let ganhoLinear = powf(10.0, ganhoDB / 20.0)
        let ganho = min(ganhoLinear, tetoCalibracao / pico)
        return finitas.map { $0 * ganho }
    }

    private static func carregarCandidato(_ candidato: CandidatoDeInstrumento) -> SlotDeInstrumento? {
        guard let formato = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: taxaPadrao,
            channels: 2,
            interleaved: false
        ) else { return nil }

        let engine = AVAudioEngine()
        let sampler = AVAudioUnitSampler()
        let ganhoDB: Float
        let iniciou: Bool = lockAudioUnit.withLock {
            engine.attach(sampler)
            engine.connect(sampler, to: engine.mainMixerNode, format: formato)
            do {
                try engine.enableManualRenderingMode(.offline, format: formato, maximumFrameCount: maxFramesPorBloco)
                try engine.start()
                switch candidato {
                case .exs(let url, _, _):
                    try sampler.loadInstrument(at: url)
                case .soundBank(let prog):
                    try sampler.loadSoundBankInstrument(at: prog.url, program: prog.program, bankMSB: prog.bankMSB, bankLSB: prog.bankLSB)
                }
                return true
            } catch {
                engine.stop()
                return false
            }
        }
        guard iniciou else { return nil }
        switch candidato {
        case .exs(_, _, let db): ganhoDB = db
        case .soundBank(let prog): ganhoDB = prog.ganhoDB
        }

        // Probe de sanidade: garante que o preset realmente gera áudio finito (protege contra `.exs`
        // que carrega sem erro mas não encontra seus samples relativos).
        guard probeDeSanidade(engine: engine, sampler: sampler, formato: formato) else {
            lockAudioUnit.withLock { engine.stop() }
            return nil
        }

        return SlotDeInstrumento(fonte: candidato.fonte, engine: engine, sampler: sampler, formato: formato, ganhoDB: ganhoDB)
    }

    private static func probeDeSanidade(engine: AVAudioEngine, sampler: AVAudioUnitSampler, formato: AVAudioFormat) -> Bool {
        let frames: AVAudioFrameCount = 2048
        guard let buffer = AVAudioPCMBuffer(pcmFormat: formato, frameCapacity: frames) else { return false }
        sampler.startNote(60, withVelocity: 100, onChannel: 0)
        var pico: Float = 0
        do {
            let status = try engine.renderOffline(frames, to: buffer)
            if status == .success || status == .insufficientDataFromInputNode, let dados = buffer.floatChannelData {
                let n = Int(buffer.frameLength)
                for c in 0..<Int(formato.channelCount) {
                    for i in 0..<n {
                        let v = dados[c][i]
                        if !v.isFinite {
                            sampler.stopNote(60, onChannel: 0)
                            return false
                        }
                        let a = abs(v)
                        if a > pico { pico = a }
                    }
                }
            }
        } catch {
            sampler.stopNote(60, onChannel: 0)
            return false
        }
        sampler.stopNote(60, onChannel: 0)
        sampler.sendController(120, withValue: 0, onChannel: 0)
        sampler.sendController(123, withValue: 0, onChannel: 0)
        return pico > 1e-5
    }

    // MARK: One-shot de percussão GM

    /// Renderiza um one-shot de bateria via GM Percussion (`AVAudioUnitSampler` offline) quando não há
    /// sample `.caf`/`.aif`/`.wav` no projeto, Logic ou Banco Livre.
    public static func renderizarOneShotPercussao(gm: NotaPercussaoGM, duracaoSegundos: Double = 0.65) -> AudioNativo? {
        guard let formato = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: taxaPadrao,
            channels: 2,
            interleaved: false
        ) else { return nil }

        let engine = AVAudioEngine()
        let sampler = AVAudioUnitSampler()
        let iniciou: Bool = lockAudioUnit.withLock {
            engine.attach(sampler)
            engine.connect(sampler, to: engine.mainMixerNode, format: formato)
            do {
                try engine.enableManualRenderingMode(.offline, format: formato, maximumFrameCount: maxFramesPorBloco)
                try engine.start()
                try sampler.loadSoundBankInstrument(
                    at: gm.url,
                    program: gm.program,
                    bankMSB: UInt8(kAUSampler_DefaultPercussionBankMSB),
                    bankLSB: 0
                )
                return true
            } catch {
                engine.stop()
                return false
            }
        }
        guard iniciou else { return nil }
        defer { lockAudioUnit.withLock { engine.stop() } }

        let totalFrames = max(512, Int(duracaoSegundos * taxaPadrao))
        var esquerda = [Float](repeating: 0, count: totalFrames)
        var direita = [Float](repeating: 0, count: totalFrames)
        sampler.startNote(gm.notaMIDI, withVelocity: 115, onChannel: 9)

        guard let bloco = AVAudioPCMBuffer(pcmFormat: formato, frameCapacity: maxFramesPorBloco) else { return nil }
        var cursor = 0
        while cursor < totalFrames {
            let frames = AVAudioFrameCount(min(Int(maxFramesPorBloco), totalFrames - cursor))
            bloco.frameLength = 0
            guard let status = try? engine.renderOffline(frames, to: bloco),
                  status == .success || status == .insufficientDataFromInputNode,
                  let dados = bloco.floatChannelData else { return nil }
            let n = min(Int(bloco.frameLength), totalFrames - cursor)
            if n == 0 { break }
            for i in 0..<n {
                esquerda[cursor + i] = dados[0][i].isFinite ? dados[0][i] : 0
                direita[cursor + i] = dados[1][i].isFinite ? dados[1][i] : 0
            }
            cursor += n
        }
        sampler.stopNote(gm.notaMIDI, onChannel: 9)

        // Normaliza e apara cauda silenciosa após o pico.
        var pico: Float = 0
        for i in 0..<totalFrames {
            let a = max(abs(esquerda[i]), abs(direita[i]))
            if a > pico { pico = a }
        }
        guard pico > 1e-4 else { return nil }

        let limiarFim = pico * 0.002
        var fim = totalFrames
        while fim > 2048 && max(abs(esquerda[fim - 1]), abs(direita[fim - 1])) < limiarFim {
            fim -= 1
        }
        let fade = min(duracaoFadeOutAmostras, fim)
        if fade > 1 {
            let inicio = fim - fade
            for i in 0..<fade {
                let g = Float(fade - 1 - i) / Float(fade - 1)
                esquerda[inicio + i] *= g
                direita[inicio + i] *= g
            }
        }
        let ganho = 0.95 / pico
        return try? AudioNativo.construir(canais: 2, amostras: fim, taxa: taxaPadrao) { c, dst in
            let src = c == 0 ? esquerda : direita
            for i in 0..<fim { dst[i] = src[i] * ganho }
        }
    }
}
