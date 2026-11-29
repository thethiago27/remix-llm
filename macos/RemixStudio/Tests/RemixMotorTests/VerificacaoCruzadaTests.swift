import AVFoundation
import CoreMedia
import Foundation
import MusicUnderstanding
import Testing
@testable import RemixCore

// Tarefa 19.7 (D14): verificação cruzada OPCIONAL com o framework MusicUnderstanding do macOS 27. Só informa: o BPM e os inícios de compasso
// das músicas reais, do Python e da análise nativa, contra os do framework. Nada aqui reprova por divergência; o teste só garante que a
// comparação roda e que as listas de compassos têm sentido. Se o framework ou o modelo não estiverem disponíveis, o teste registra isso e passa.

@Suite("Verificação cruzada com o MusicUnderstanding (informativa)", .serialized,
       .enabled(if: Referencias.locaisDisponiveis && MusicaReal.todas.allSatisfy(\.temMP3)))
struct VerificacaoCruzadaTests {
    @Test("BPM e inícios de compasso das músicas reais contra o MusicUnderstanding", arguments: MusicaReal.todas.map(\.chave))
    func comparar(chave: String) async throws {
        let musica = try #require(MusicaReal.todas.first { $0.chave == chave })
        let mp3 = try #require(try musica.mp3DoMix())
        let python = try Analise(json: try LeitorJSON.ler(String(contentsOf: Referencias.local("\(chave)/analise/analise.json"), encoding: .utf8)))

        let ritmo: RhythmResult?
        do {
            let sessao = try await MusicUnderstandingSession(asset: AVURLAsset(url: mp3))
            ritmo = try await sessao.analyze(for: [.rhythm]).rhythm
        } catch {
            print("MUSICUNDERSTANDING \(chave): indisponível (\(error))")
            return
        }
        guard let ritmo else {
            print("MUSICUNDERSTANDING \(chave): o framework não devolveu o ritmo")
            return
        }
        let compassos = ritmo.bars.map(\.seconds)
        let bpm = ritmo.beatsPerMinute.map(Double.init)
        // o início de cada compasso do Python contra o do framework mais próximo
        let distancias = python.iniciosCompasso.map { t in compassos.map { abs($0 - t) }.min() ?? .infinity }.sorted()
        let mediana = distancias.isEmpty ? Double.infinity : distancias[distancias.count / 2]
        let dentroDeMeioTempo = distancias.filter { $0 <= 30 / python.bpm }.count
        print("""
            MUSICUNDERSTANDING \(chave): BPM \(bpm.map { String(format: "%.2f", $0) } ?? "-") contra \(String(format: "%.2f", python.bpm)) do Python; \
            \(compassos.count) compassos contra \(python.nCompassos); mediana da distância ao compasso mais próximo \(String(format: "%.1f", mediana * 1000)) ms; \
            \(dentroDeMeioTempo) de \(python.iniciosCompasso.count) inícios do Python a até meio tempo de um compasso do framework
            """)
        #expect(compassos.allSatisfy { $0.isFinite && $0 >= 0 })
    }
}
