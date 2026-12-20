import Foundation
import PropertyBased
import Testing
@testable import RemixCore

@Suite("Catálogo · Metadados, Papel e Exclusões (2.2–2.5)")
struct CatalogoMetadadosTests {
    @Test("BPM e tom lidos do nome do arquivo (4.4, 4.5)")
    func bpmETomDoNome() {
        // 8 tempos a 120 BPM = 4.0 segundos
        let r1 = FontesDeSons.lerBPMDoNome("deep_house_loop_120bpm_Am", duracaoSegundos: 4.0)
        #expect(r1?.bpm == 120.0 && r1?.beatCount == 8)

        let r2 = FontesDeSons.lerBPMDoNome("synth-pad-128", duracaoSegundos: 7.5) // 16 tempos a 128 BPM
        #expect(r2?.bpm == 128.0 && r2?.beatCount == 16)

        // Tolerância > 2% é rejeitada
        let rInvalido = FontesDeSons.lerBPMDoNome("loop_120bpm", duracaoSegundos: 5.0)
        #expect(rInvalido == nil)

        #expect(FontesDeSons.lerTomDoNome("pad_Am_120")?.tonica == 9)
        #expect(FontesDeSons.lerTomDoNome("pad_Am_120")?.modo == .menor)
        #expect(FontesDeSons.lerTomDoNome("keys-C#min-124")?.tonica == 1)
        #expect(FontesDeSons.lerTomDoNome("keys-C#min-124")?.modo == .menor)
        #expect(FontesDeSons.lerTomDoNome("lead F maj")?.tonica == 5)
        #expect(FontesDeSons.lerTomDoNome("lead F maj")?.modo == .maior)
        #expect(FontesDeSons.lerTomDoNome("bass_Ebm")?.tonica == 3)
        #expect(FontesDeSons.lerTomDoNome("bass_Ebm")?.modo == .menor)
    }

    @Test("Property 3: BPM pelos tempos")
    func property3() async {
        let contagens = [4, 8, 16, 32]
        await propertyCheck(count: 100, input: Gen.int(in: 0...3), Gen.double(in: 0.25...60.0)) { idx, duracao in
            let tempos = contagens[idx]
            let bpm = FontesDeSons.calcularBPM(beatCount: tempos, duracaoSegundos: duracao)
            #expect(bpm != nil)
            if let bpm {
                let esperado = (Double(tempos) * 60.0) / duracao
                #expect(bpm.isFinite && bpm > 0)
                #expect(abs(bpm - esperado) < 1e-9)
            }
        }
    }

    @Test("Property 4: BPM inferido é o mais próximo de 120 (ou nil fora de [70, 180])")
    func property4() async {
        await propertyCheck(count: 150, input: Gen.double(in: 0.1...40.0)) { duracao in
            let obtido = FontesDeSons.inferirBPM(duracaoSegundos: duracao)
            var esperado: (bpm: Double, beatCount: Int)?
            for tempos in [4, 8, 16, 32] {
                let b = (Double(tempos) * 60.0) / duracao
                guard b >= 70.0 && b <= 180.0 else { continue }
                if let e = esperado {
                    let dn = abs(b - 120.0), de = abs(e.bpm - 120.0)
                    if dn < de - 1e-12 || (abs(dn - de) <= 1e-12 && tempos < e.beatCount) {
                        esperado = (b, tempos)
                    }
                } else {
                    esperado = (b, tempos)
                }
            }
            if let esperado {
                #expect(obtido != nil)
                #expect(obtido?.beatCount == esperado.beatCount)
                if let b = obtido?.bpm { #expect(abs(b - esperado.bpm) < 1e-9) }
            } else {
                #expect(obtido == nil)
            }
        }
    }

    @Test("Property 5: papel padrão nos permitidos e exclusões do retrato")
    func property5() async {
        let categorias = ["Percussion", "Drums", "Bass", "Keyboards", "Guitars", "Sound Effects", "Vocals", "", "Outro"]
        let subs = ["Shaker", "Drum Kit", "Electric Bass", "Piano", "Synth", "Ambient", ""]
        let descs = [["atmosphere"], ["shaker", "top loop"], ["chord"], ["bassline"], ["kick"], []]
        let formulas = ["4/4", "3/4", "6/8", ""]
        let contagens = [0, 2, 4, 8, 12, 16, 32, 64]

        await propertyCheck(count: 150, input: Gen.int(in: 0...(categorias.count - 1)), Gen.int(in: 0...(subs.count - 1)),
                            Gen.int(in: 0...(descs.count - 1)), Gen.int(in: 0...(formulas.count - 1)),
                            Gen.int(in: 0...(contagens.count - 1)), Gen.bool()) { ic, isub, idesc, iform, icont, temBPM in
            let cat = categorias[ic]
            let sub = subs[isub]
            let desc = descs[idesc]
            let (padrao, permitidos) = AtribuidorDePapel.papel(categoria: cat, subcategoria: sub, descritores: desc)
            #expect(permitidos.contains(padrao), "padrão \(padrao) fora de \(permitidos)")

            let rec = RecursoDeSom(
                id: "loop:apple/t/\(ic)-\(isub)", tipo: .loop, fonte: .appleLoops,
                raiz: URL(fileURLWithPath: "/tmp"), caminhoRelativo: "t.caf", nome: "T",
                categoria: cat, subcategoria: sub, descritores: desc,
                beatCount: contagens[icont], compassos: contagens[icont] / 4,
                bpmOriginal: temBPM ? 120.0 : nil,
                timeSignature: formulas[iform],
                papelPadrao: padrao, papeisPermitidos: permitidos
            )
            let retrato = CatalogoDeSons.filtrarRetrato(recursos: [rec], modo: .automatico, fontesLigadas: Set(FonteDeSons.allCases))
            let deveEntrar = cat.lowercased() != "vocals"
                && formulas[iform] == "4/4"
                && temBPM
                && [4, 8, 16, 32].contains(contagens[icont])
            #expect((!retrato.recursos.isEmpty) == deveEntrar)
        }
    }
}
