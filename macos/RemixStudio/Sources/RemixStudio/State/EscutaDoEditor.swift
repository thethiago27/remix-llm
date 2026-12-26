import Accelerate
@preconcurrency import AVFoundation
import Foundation
import Observation
import RemixCore

/// Um áudio que a escuta toca a partir de qualquer ponto: um WAV do render ou um buffer da prévia.
nonisolated struct TrilhaDaEscuta: @unchecked Sendable {
    // `@unchecked`: o arquivo só é lido por quem agenda, na thread principal, e o buffer não muda depois de pronto
    enum Origem {
        case arquivo(AVAudioFile)
        case buffer(AVAudioPCMBuffer)
    }

    let origem: Origem
    let formato: AVAudioFormat
    let quadros: AVAudioFramePosition

    init?(arquivo url: URL) {
        guard let arquivo = try? AVAudioFile(forReading: url), arquivo.length > 0 else { return nil }
        origem = .arquivo(arquivo)
        formato = arquivo.processingFormat
        quadros = arquivo.length
    }

    init?(_ audio: AudioNativo) {
        guard let buffer = Self.buffer(audio) else { return nil }
        origem = .buffer(buffer)
        formato = buffer.format
        quadros = AVAudioFramePosition(buffer.frameLength)
    }

    /// Agenda o trecho de `inicio` a `fim`; com `repetir`, volta ao começo sem emenda (só os buffers).
    func agendar(em no: AVAudioPlayerNode, de inicio: AVAudioFramePosition, ate fim: AVAudioFramePosition, repetir: Bool) {
        let fim = min(fim, quadros)
        guard inicio < fim else { return }
        switch origem {
        case .arquivo(let arquivo):
            no.scheduleSegment(arquivo, startingFrame: inicio, frameCount: AVAudioFrameCount(fim - inicio), at: nil, completionHandler: nil)
        case .buffer(let buffer):
            guard let trecho = Self.trecho(buffer, de: inicio, ate: fim) else { return }
            no.scheduleBuffer(trecho, at: nil, options: [], completionHandler: nil)
            if repetir, let volta = Self.trecho(buffer, de: 0, ate: fim) { no.scheduleBuffer(volta, at: nil, options: .loops, completionHandler: nil) }
        }
    }

    /// Lê um trecho em mono e estéreo planar, para medir o nível. Num arquivo, abre outro leitor, para não mexer na posição do que toca.
    func ler(de inicio: AVAudioFramePosition, quadros pedidos: Int) -> AVAudioPCMBuffer? {
        guard inicio >= 0, inicio < quadros else { return nil }
        let n = AVAudioFrameCount(min(AVAudioFramePosition(pedidos), quadros - inicio))
        switch origem {
        case .buffer(let buffer): return Self.trecho(buffer, de: inicio, ate: inicio + AVAudioFramePosition(n))
        case .arquivo(let arquivo):
            guard let leitor = try? AVAudioFile(forReading: arquivo.url), let saida = AVAudioPCMBuffer(pcmFormat: leitor.processingFormat, frameCapacity: n)
            else { return nil }
            leitor.framePosition = inicio
            guard (try? leitor.read(into: saida, frameCount: n)) != nil, saida.frameLength > 0 else { return nil }
            return saida
        }
    }

    /// Uma cópia do áudio do motor num buffer do AVFoundation, com o tamanho pedido em quadros (o que faltar é silêncio).
    static func buffer(_ audio: AudioNativo, quadros pedidos: Int? = nil) -> AVAudioPCMBuffer? {
        let n = pedidos ?? audio.amostras
        guard n > 0, audio.canais > 0, let formato = AVAudioFormat(standardFormatWithSampleRate: audio.taxa, channels: AVAudioChannelCount(audio.canais)),
              let buffer = AVAudioPCMBuffer(pcmFormat: formato, frameCapacity: AVAudioFrameCount(n)), let canais = buffer.floatChannelData else { return nil }
        buffer.frameLength = AVAudioFrameCount(n)
        for canal in 0..<audio.canais {
            audio.comCanal(canal) { origem in
                let copiados = min(n, origem.count)
                if let base = origem.baseAddress { canais[canal].update(from: base, count: copiados) }
                if copiados < n { (canais[canal] + copiados).update(repeating: 0, count: n - copiados) }
            }
        }
        return buffer
    }

    /// Um pedaço do buffer sem copiar as amostras: ele segura o buffer de origem enquanto existir.
    private static func trecho(_ buffer: AVAudioPCMBuffer, de inicio: AVAudioFramePosition, ate fim: AVAudioFramePosition) -> AVAudioPCMBuffer? {
        guard let canais = buffer.floatChannelData, inicio >= 0, inicio < fim, fim <= AVAudioFramePosition(buffer.frameLength) else { return nil }
        if inicio == 0, fim == AVAudioFramePosition(buffer.frameLength) { return buffer }
        let n = Int(buffer.format.channelCount), quadros = Int(fim - inicio)
        let lista = AudioBufferList.allocate(maximumBuffers: n)
        for canal in 0..<n {
            lista[canal] = AudioBuffer(mNumberChannels: 1, mDataByteSize: UInt32(quadros * MemoryLayout<Float>.size), mData: canais[canal] + Int(inicio))
        }
        let ponteiro = lista.unsafeMutablePointer
        return AVAudioPCMBuffer(pcmFormat: buffer.format, bufferListNoCopy: ponteiro) { [buffer] _ in
            withExtendedLifetime(buffer) { free(ponteiro) }
        }
    }
}

/// O que a escuta tem para tocar: o master, os buses à parte e o plano que os gerou.
nonisolated struct MaterialDaEscuta: Sendable {
    let master: TrilhaDaEscuta
    let buses: [String: TrilhaDaEscuta]
    /// O ganho que põe a soma dos buses no nível do master.
    let nivelamento: Float
    let mapa: MapaDaEscuta
    let documento: DocumentoDoPlano
    let duracao: TimeInterval
    /// A onda da prévia; vazia no remix, que já tem a dele no estúdio.
    let picos: [Float]
    /// Uma proposta do chat: as seções são as do plano proposto, que não é o da tela.
    let daProposta: Bool

    /// O remix renderizado em `pasta`, com os stems que ainda estiverem lá.
    static func remix(pasta: URL, documento: DocumentoDoPlano, marcos: [MarcoDoRemix], bpm: Double) -> MaterialDaEscuta? {
        guard let master = TrilhaDaEscuta(arquivo: pasta.appendingPathComponent("remix.wav")) else { return nil }
        var buses: [String: TrilhaDaEscuta] = [:]
        for bus in Pipeline.buses {
            buses[bus] = TrilhaDaEscuta(arquivo: pasta.appendingPathComponent("stems/\(bus).wav"))
        }
        return MaterialDaEscuta(master: master, buses: buses, nivelamento: nivelar(master, buses), mapa: MapaDaEscuta(render: documento, marcos: marcos, bpm: bpm),
                                documento: documento, duracao: Double(master.quadros) / master.formato.sampleRate, picos: [], daProposta: false)
    }

    /// Uma prévia, do tamanho exato dos compassos dela, para repetir sem emenda.
    static func previa(_ previa: PreviaDoEditor, daProposta: Bool) -> MaterialDaEscuta? {
        guard let master = TrilhaDaEscuta(previa.master) else { return nil }
        let buses = previa.buses.compactMapValues { TrilhaDaEscuta($0) }
        let compassos = Double(previa.compassos) * 240 / previa.bpm
        return MaterialDaEscuta(master: master, buses: buses, nivelamento: nivelar(master, buses),
                                mapa: MapaDaEscuta(secoes: previa.secoes, marcos: previa.marcos, bpm: previa.bpm), documento: DocumentoDoPlano(texto: previa.texto),
                                duracao: min(compassos, previa.master.duracao), picos: FormaDeOnda.picos(previa.master, colunas: 600), daProposta: daProposta)
    }

    /// Mede o master e a soma dos buses em oito janelas de meio segundo espalhadas pelo áudio.
    private static func nivelar(_ master: TrilhaDaEscuta, _ buses: [String: TrilhaDaEscuta]) -> Float {
        guard !buses.isEmpty else { return 1 }
        let janela = Int(master.formato.sampleRate / 2)
        var doMaster = 0.0, dosBuses = 0.0
        for k in 0..<8 {
            let inicio = (master.quadros - AVAudioFramePosition(janela)) * AVAudioFramePosition(2 * k + 1) / 16
            guard let trecho = master.ler(de: max(0, inicio), quadros: janela), let canais = trecho.floatChannelData else { continue }
            let n = Int(trecho.frameLength), quantos = Int(trecho.format.channelCount)
            let partes = buses.values.compactMap { $0.ler(de: max(0, inicio), quadros: n) }
            for canal in 0..<quantos {
                doMaster += Double(vDSP.sumOfSquares(UnsafeBufferPointer(start: canais[canal], count: n)))
                var soma = [Float](repeating: 0, count: n)
                for parte in partes {
                    guard let dela = parte.floatChannelData else { continue }
                    let m = min(n, Int(parte.frameLength)), origem = dela[min(canal, Int(parte.format.channelCount) - 1)]
                    for i in 0..<m { soma[i] += origem[i] }
                }
                dosBuses += Double(vDSP.sumOfSquares(soma))
            }
        }
        return Float(GanhosDaEscuta.nivelamento(rmsDoMaster: doMaster.squareRoot(), rmsDosBuses: dosBuses.squareRoot()))
    }
}

/// O áudio do editor: o último render, a prévia de seções e os loops da biblioteca, num `AVAudioEngine` só. O master e os buses tocam juntos, em
/// sincronia: sem mudo, solo nem volume mudado, soa o master; com algum, a soma dos buses no nível dele. Nada daqui vai para o plano.
@Observable
final class EscutaDoEditor {
    enum Fonte: String, CaseIterable, Identifiable {
        case remix = "Remix"
        case previa = "Prévia"

        var id: String { rawValue }
    }

    private(set) var fonte = Fonte.remix
    private(set) var materiais: [Fonte: MaterialDaEscuta] = [:]
    private(set) var tocando = false
    private(set) var posicao: TimeInterval = 0
    /// O loop da biblioteca que está soando.
    private(set) var loopTocando: String?
    private(set) var erro: String?
    /// A prévia volta ao começo sem parar.
    var repetir = true { didSet { if tocando, repetir != oldValue { tocar() } } }
    var mixagem = MixagemDaEscuta() { didSet { aplicarGanhos() } }
    /// Os volumes do plano da tela sobre os do plano que toca, por trecho do material.
    private var ganhos: [[String: Double]] = []
    @ObservationIgnored private var motor: MotorDaEscuta?
    @ObservationIgnored private var relogio: Task<Void, Never>?
    @ObservationIgnored private var fimDoLoop: Task<Void, Never>?
    @ObservationIgnored private var pedidoDeLoop = 0
    @ObservationIgnored private var partida: (instante: UInt64, posicao: TimeInterval) = (0, 0)
    /// O loop toca por cima do remix: ele para junto com o transporte.
    @ObservationIgnored private var loopComORemix = false

    var material: MaterialDaEscuta? { materiais[fonte] }
    var duracao: TimeInterval { material?.duracao ?? 0 }
    /// Os stems estão à mão: sem eles não há mudo, solo nem volume na hora.
    var temBuses: Bool { !(material?.buses.isEmpty ?? true) }

    func tem(_ fonte: Fonte) -> Bool { materiais[fonte] != nil }

    // MARK: Material

    /// Põe ou tira (com `nil`) o material de uma fonte. O que toca só para se era dela.
    func carregar(_ material: MaterialDaEscuta?, em destino: Fonte) {
        if destino == fonte { parar() }
        materiais[destino] = material
        if material == nil, destino == fonte, let outra = Fonte.allCases.first(where: { materiais[$0] != nil }) { fonte = outra }
        if destino == fonte { posicao = 0 }
    }

    func escolher(_ nova: Fonte, em posicao: TimeInterval = 0) {
        guard materiais[nova] != nil else { return }
        let tocava = tocando
        parar()
        fonte = nova
        self.posicao = min(max(0, posicao), duracao)
        if tocava { tocar() }
    }

    /// Os volumes do plano da tela mudaram.
    func comparar(com documento: DocumentoDoPlano) {
        ganhos = material.map { $0.daProposta ? [] : GanhosDaEscuta.porTrecho(tocado: $0.documento, secoes: $0.mapa.secoes, editado: documento) } ?? []
        aplicarGanhos()
    }

    // MARK: Transporte

    func alternarTocar() { tocando ? pausar() : tocar() }

    func tocar() {
        guard let material else { return }
        if loopTocando != nil { pararLoop() }
        if posicao >= duracao - 0.02 { posicao = 0 }
        do {
            let motor = try motorDaEscuta()
            try motor.agendar(material, desde: posicao, repetir: repetir && fonte == .previa)
            aplicarGanhos()
            partida = (try motor.tocar(material), posicao)
            tocando = true
            erro = nil
            ligarRelogio()
        } catch {
            self.erro = "O áudio não abriu: \(error.localizedDescription)"
        }
    }

    func pausar() {
        guard tocando else { return }
        atualizarPosicao()
        parar()
    }

    private func parar() {
        relogio?.cancel()
        tocando = false
        motor?.pararOTransporte()
        if loopComORemix { pararLoop() }
    }

    func buscar(_ segundos: TimeInterval) {
        posicao = min(max(0, segundos), duracao)
        if tocando { tocar() }
    }

    private func ligarRelogio() {
        relogio?.cancel()
        relogio = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(40))
                guard let self, self.tocando, !Task.isCancelled else { return }
                self.atualizarPosicao()
                self.aplicarGanhos()
                if self.posicao >= self.duracao {
                    self.parar()
                    self.posicao = 0
                }
            }
        }
    }

    private func atualizarPosicao() {
        let agora = mach_absolute_time()
        guard agora > partida.instante else { return }
        let andou = partida.posicao + AVAudioTime.seconds(forHostTime: agora - partida.instante)
        posicao = repetir && fonte == .previa && duracao > 0 ? andou.truncatingRemainder(dividingBy: duracao) : min(andou, duracao)
    }

    private func aplicarGanhos() {
        guard let motor, let material else { return }
        // decidido para o material inteiro, e não por trecho: o timbre do master e o da soma dos buses não são iguais
        let pelosBuses = !material.buses.isEmpty && (!mixagem.neutra || ganhos.contains { !$0.isEmpty })
        let trecho = material.mapa.trecho(em: posicao)
        let doTrecho = trecho.flatMap { ganhos.indices.contains($0) ? ganhos[$0] : nil } ?? [:]
        motor.ganhos(master: pelosBuses ? 0 : 1, nivelamento: material.nivelamento) { bus in
            pelosBuses && self.mixagem.toca(bus) ? Float(doTrecho[bus] ?? 1) : 0
        }
    }

    // MARK: Loops da biblioteca

    /// Toca um som da biblioteca: no BPM e no tom do remix ou como ele é. Com `comORemix` e o transporte tocando, ele entra no próximo compasso por
    /// cima; senão, toca sozinho.
    func ouvir(_ item: ItemDaBiblioteca, noTomDoRemix: Bool, comORemix: Bool) async {
        let recurso = item.recurso
        pararLoop()
        pedidoDeLoop += 1
        let pedido = pedidoDeLoop
        if !comORemix { pausar() }
        loopTocando = recurso.id
        let repete = recurso.tipo == .loop
        let lido = await foraDaTela { () -> TrilhaDaEscuta? in
            guard let audio = DecodificadorDeLoops.som(recurso.urlCompleta) else { return nil }
            guard repete, let bpm = recurso.bpmOriginal, bpm > 0 else { return TrilhaDaEscuta(audio) }
            // do tamanho exato dos compassos, para repetir na grade
            let batidas = recurso.beatCount > 0 ? recurso.beatCount : recurso.compassos * 4
            return TrilhaDaEscuta(audio, quadros: Int((Double(batidas) * 60 / bpm * audio.taxa).rounded()))
        }
        guard pedido == pedidoDeLoop else { return }
        guard let lido, case .buffer(let buffer) = lido.origem else {
            loopTocando = nil
            erro = "O loop “\(recurso.nome)” não abriu: o arquivo saiu do lugar ou não é um áudio que o app lê."
            return
        }
        do {
            let motor = try motorDaEscuta()
            let velocidade = noTomDoRemix && repete ? Float(item.som.esticamento ?? 1) : 1
            let espera: Double
            if comORemix, tocando, let material {
                atualizarPosicao()
                espera = material.mapa.esperaDoProximoCompasso(em: posicao, folga: 0.15)
            } else {
                espera = 0
            }
            loopComORemix = comORemix && tocando
            try motor.tocarLoop(buffer, velocidade: velocidade, semitons: noTomDoRemix ? item.som.transposicao : 0, repete: repete, espera: espera)
            erro = nil
            if !repete {
                let segundos = Double(buffer.frameLength) / buffer.format.sampleRate + espera
                fimDoLoop = Task { [weak self] in
                    try? await Task.sleep(for: .seconds(segundos))
                    if !Task.isCancelled { self?.pararLoop() }
                }
            }
        } catch {
            loopTocando = nil
            self.erro = "O áudio não abriu: \(error.localizedDescription)"
        }
    }

    func pararLoop() {
        pedidoDeLoop += 1
        fimDoLoop?.cancel()
        loopTocando = nil
        loopComORemix = false
        motor?.pararLoop()
    }

    // MARK: Motor

    /// Sai do editor: para tudo, solta a memória da prévia e desliga a saída de áudio.
    func desligar() {
        parar()
        pararLoop()
        carregar(nil, em: .previa)
        motor?.desligar()
        motor = nil
    }

    private func motorDaEscuta() throws -> MotorDaEscuta {
        let motor = try self.motor ?? MotorDaEscuta { [weak self] in
            // trocar de saída (fones, por exemplo) para o motor: a escuta pausa onde estava
            self?.pausar()
            self?.pararLoop()
        }
        self.motor = motor
        return motor
    }
}

extension TrilhaDaEscuta {
    /// O áudio com o tamanho pedido em quadros, cortado ou completado com silêncio.
    nonisolated init?(_ audio: AudioNativo, quadros: Int) {
        guard let buffer = Self.buffer(audio, quadros: quadros) else { return nil }
        origem = .buffer(buffer)
        formato = buffer.format
        self.quadros = AVAudioFramePosition(buffer.frameLength)
    }
}

/// Os nós do `AVAudioEngine` da escuta: um tocador para o master, um por bus (somados, nivelados e com um limitador, porque a soma não passou pela
/// masterização) e um para o loop, com o tempo e o tom à parte.
private final class MotorDaEscuta {
    private let engine = AVAudioEngine()
    private let master = AVAudioPlayerNode()
    private let buses = Dictionary(uniqueKeysWithValues: Pipeline.buses.map { ($0, AVAudioPlayerNode()) })
    private let somaDosBuses = AVAudioMixerNode()
    private let limitador = AVAudioUnitEffect(audioComponentDescription: AudioComponentDescription(
        componentType: kAudioUnitType_Effect, componentSubType: kAudioUnitSubType_PeakLimiter, componentManufacturer: kAudioUnitManufacturer_Apple,
        componentFlags: 0, componentFlagsMask: 0))
    private let loop = AVAudioPlayerNode()
    private let tempoETom = AVAudioUnitTimePitch()
    private var formatos: [ObjectIdentifier: AVAudioFormat] = [:]
    private var observador: (any NSObjectProtocol)?
    /// A folga entre agendar e soar, para todos os tocadores partirem no mesmo instante.
    private static let folga = 0.05

    init(aoMudarSaida: @escaping @MainActor @Sendable () -> Void) throws {
        for no in [master, somaDosBuses, limitador, loop, tempoETom] as [AVAudioNode] + Array(buses.values) { engine.attach(no) }
        try engine.connectNode(somaDosBuses, to: limitador, format: nil)
        try engine.connectNode(limitador, to: engine.mainMixerNode, format: nil)
        // a captura das telas toca de verdade, mas sem som
        if ProcessInfo.processInfo.environment["REMIX_CAPTURA"] != nil { engine.mainMixerNode.outputVolume = 0 }
        observador = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { _ in
            MainActor.assumeIsolated { aoMudarSaida() }
        }
    }

    /// Só depois de ligar os tocadores: sem nenhuma entrada, o motor não inicializa o limitador.
    private func ligar() throws {
        if !engine.isRunning {
            engine.prepare()
            try engine.start()
        }
    }

    func desligar() {
        if let observador { NotificationCenter.default.removeObserver(observador) }
        observador = nil
        engine.stop()
    }

    private func conectar(_ no: AVAudioPlayerNode, a destino: AVAudioNode, _ formato: AVAudioFormat) throws {
        guard formatos[ObjectIdentifier(no)] != formato else { return }
        engine.disconnectNodeOutput(no)
        try engine.connectNode(no, to: destino, format: formato)
        formatos[ObjectIdentifier(no)] = formato
    }

    func agendar(_ material: MaterialDaEscuta, desde segundos: TimeInterval, repetir: Bool) throws {
        pararOTransporte()
        func agendar(_ trilha: TrilhaDaEscuta, _ no: AVAudioPlayerNode, _ destino: AVAudioNode) throws {
            try conectar(no, a: destino, trilha.formato)
            let taxa = trilha.formato.sampleRate
            trilha.agendar(em: no, de: AVAudioFramePosition(segundos * taxa), ate: AVAudioFramePosition((material.duracao * taxa).rounded()), repetir: repetir)
        }
        try agendar(material.master, master, engine.mainMixerNode)
        for (bus, trilha) in material.buses {
            if let no = buses[bus] { try agendar(trilha, no, somaDosBuses) }
        }
        try ligar()
    }

    /// Parte todos juntos; devolve o instante em que o som começa.
    func tocar(_ material: MaterialDaEscuta) throws -> UInt64 {
        let instante = mach_absolute_time() + AVAudioTime.hostTime(forSeconds: Self.folga)
        let quando = AVAudioTime(hostTime: instante)
        for no in [master] + material.buses.keys.compactMap({ buses[$0] }) { try no.playAudio(at: quando) }
        return instante + AVAudioTime.hostTime(forSeconds: engine.outputNode.presentationLatency)
    }

    func pararOTransporte() {
        master.stop()
        buses.values.forEach { $0.stop() }
    }

    func ganhos(master ganhoDoMaster: Float, nivelamento: Float, _ ganho: (String) -> Float) {
        master.volume = ganhoDoMaster
        somaDosBuses.outputVolume = nivelamento
        for (bus, no) in buses { no.volume = ganho(bus) }
    }

    func tocarLoop(_ buffer: AVAudioPCMBuffer, velocidade: Float, semitons: Int, repete: Bool, espera: Double) throws {
        loop.stop()
        try conectar(loop, a: tempoETom, buffer.format)
        engine.disconnectNodeOutput(tempoETom)
        try engine.connectNode(tempoETom, to: engine.mainMixerNode, format: buffer.format)
        tempoETom.rate = min(2, max(0.5, velocidade))
        tempoETom.pitch = Float(semitons * 100)
        tempoETom.bypass = velocidade == 1 && semitons == 0
        loop.volume = 0.8
        try ligar()
        loop.scheduleBuffer(buffer, at: nil, options: repete ? .loops : [], completionHandler: nil)
        // o esticador atrasa o som: com hora marcada, o loop parte antes por essa latência
        let atraso = max(Self.folga, espera - (tempoETom.bypass ? 0 : tempoETom.latency))
        try loop.playAudio(at: AVAudioTime(hostTime: mach_absolute_time() + AVAudioTime.hostTime(forSeconds: atraso)))
    }

    func pararLoop() { loop.stop() }
}
