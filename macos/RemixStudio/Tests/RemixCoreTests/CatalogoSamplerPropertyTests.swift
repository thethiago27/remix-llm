import Foundation
import PropertyBased
import Testing
@testable import RemixCore

// Tarefa 13.2, Propriedade 22 (Requisito 15.7):
// toda nota sintetizada pelo sampler tem duração exata, amostras finitas, pico calibrado <= 0.95;
// mapeamento explícito `"sintese"` devolve nil; falha de carga cai para o próximo candidato.

@Suite("Propriedade 22: nota do sampler calibrada e finita (tarefa 13.2)", .serialized)
struct CatalogoSamplerPropertyTests {
    @Test("Propriedade 22: duração exata, finita, calibrada <= 0.95 e respeito a 'sintese'")
    func notaDoSamplerCalibradaEFinita() async throws {
        guard FileManager.default.fileExists(atPath: BancoLivre.soundBankNativoMacOS.path) else {
            return
        }
        let gmPiano = RecursoDeSom(
            id: "gm:macos/piano",
            tipo: .gm,
            fonte: .bancoLivre,
            fonteID: "banco-livre",
            raiz: BancoLivre.soundBankNativoMacOS.deletingLastPathComponent(),
            caminhoRelativo: BancoLivre.soundBankNativoMacOS.lastPathComponent,
            nome: "Acoustic Grand Piano",
            pacote: "GM",
            categoria: "Keyboards",
            subcategoria: "Piano",
            program: 0,
            bankMSB: 0x79,
            bankLSB: 0
        )
        let gmBaixo = RecursoDeSom(
            id: "gm:macos/baixo-eletrico",
            tipo: .gm,
            fonte: .bancoLivre,
            fonteID: "banco-livre",
            raiz: BancoLivre.soundBankNativoMacOS.deletingLastPathComponent(),
            caminhoRelativo: BancoLivre.soundBankNativoMacOS.lastPathComponent,
            nome: "Fingered Bass",
            pacote: "GM",
            categoria: "Bass",
            subcategoria: "Electric",
            program: 33,
            bankMSB: 0x79,
            bankLSB: 0
        )
        let retrato = RetratoDoCatalogo(recursos: [gmPiano, gmBaixo])
        let renderer = RenderizadorSamplerOffline(
            retrato: retrato,
            modo: .automatico,
            kit: .house,
            mapaDeTimbres: [
                "piano": gmPiano.id,
                "baixo_eletrico": gmBaixo.id,
                "orgao": "sintese",
            ]
        )

        await propertyCheck(
            count: 24,
            input: Gen.int(in: 0...1),
            Gen.int(in: 48...76),
            Gen.int(in: 4096...22050),
            Gen.int(in: 0...1)
        ) { idxInst, midi, duracao, acentoInt in
            let inst = idxInst == 0 ? "piano" : "baixo_eletrico"
            let esperadoCanais = idxInst == 0 ? 2 : 1
            let nota = idxInst == 0 ? Double(midi) : Double(max(36, midi - 18))
            let audio = renderer.sintetizar(
                instrumento: inst, notasMIDI: [nota], duracaoAmostras: duracao,
                taxa: 44100.0, desvioSemitons: 0.0, acento: acentoInt == 1
            )
            #expect(audio != nil)
            if let audio {
                #expect(audio.canais == esperadoCanais)
                #expect(audio.amostras == duracao)
                #expect(audio.taxa == 44100.0)
                var pico: Float = 0
                var finito = true
                for c in 0..<audio.canais {
                    audio.comCanal(c) { buf in
                        for v in buf {
                            if !v.isFinite { finito = false }
                            let a = abs(v)
                            if a > pico { pico = a }
                        }
                    }
                }
                #expect(finito)
                #expect(pico <= RenderizadorSamplerOffline.tetoCalibracao + 1e-4)
            }
        }

        // `"sintese"` devolve nil (cai na síntese C++20)
        #expect(renderer.sintetizar(
            instrumento: "orgao", notasMIDI: [60.0], duracaoAmostras: 8192,
            taxa: 44100.0, desvioSemitons: 0.0, acento: true
        ) == nil)
    }

    @Test("falha de carga no ID explícito cai para o próximo candidato e registra troca")
    func fallbackDeCargaRegistraTroca() throws {
        guard FileManager.default.fileExists(atPath: BancoLivre.soundBankNativoMacOS.path) else {
            return
        }
        let pastaTemp = FileManager.default.temporaryDirectory.appendingPathComponent("sampler-fb-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: pastaTemp) }
        try FileManager.default.createDirectory(at: pastaTemp, withIntermediateDirectories: true)
        let exsQuebrado = pastaTemp.appendingPathComponent("quebrado.exs")
        try Data("nao-e-exs".utf8).write(to: exsQuebrado)

        let ruim = RecursoDeSom(
            id: "inst:logic/piano-quebrado", tipo: .inst, fonte: .logic, fonteID: "logic",
            raiz: pastaTemp, caminhoRelativo: "quebrado.exs", nome: "Quebrado",
            categoria: "Keyboards", subcategoria: "Piano"
        )
        let bom = RecursoDeSom(
            id: "gm:banco-livre/piano-bom", tipo: .gm, fonte: .bancoLivre, fonteID: "banco-livre",
            raiz: BancoLivre.soundBankNativoMacOS.deletingLastPathComponent(),
            caminhoRelativo: BancoLivre.soundBankNativoMacOS.lastPathComponent,
            nome: "Piano GM", categoria: "Keyboards", subcategoria: "Piano",
            program: 0, bankMSB: 0x79, bankLSB: 0
        )
        let retrato = RetratoDoCatalogo(recursos: [ruim, bom])
        let renderer = RenderizadorSamplerOffline(
            retrato: retrato, modo: .automatico, kit: .house,
            mapaDeTimbres: ["piano": ruim.id]
        )
        let audio = try #require(renderer.sintetizar(
            instrumento: "piano", notasMIDI: [60.0], duracaoAmostras: 8192,
            taxa: 44100.0, desvioSemitons: 0.0, acento: true
        ))
        #expect(audio.amostras == 8192)
        let trocas = renderer.trocasDeTimbre()
        #expect(trocas.contains { $0.instrumento == "piano" && $0.falhou == ruim.id && $0.usado == bom.id })
    }
}
