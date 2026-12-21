import Foundation
import PropertyBased
import Testing
@testable import RemixCore

// Tarefas 14.3 e 15.2:
// - Property 20: Trava de Sons ida e volta e sem caminho absoluto (Requisitos 13.1, 19.2)
// - Property 21: Versões sem Trava abrem como antes, sem chave `trava` no JSON (Requisito 13.11)

@Suite("Trava de Sons e compatibilidade de versões (tarefas 14.3 e 15.2)")
struct CatalogoTravaTests {
    @Test("Propriedade 20: Trava de Sons sobrevive ao JSON e nunca guarda caminho absoluto")
    func travaIdaEVoltaESemCaminhoAbsoluto() async throws {
        await propertyCheck(
            count: 60,
            input: Gen.int(in: 1...5),
            Gen.int(in: 90...140),
            Gen.int(in: -4...4)
        ) { nItens, bpmInt, shift in
            let prefixoAbsoluto = "/Users/alguem/Library/Application Support/Logic"
            var itens: [ItemDaTravaDeSons] = []
            for i in 0..<nItens {
                let rec = RecursoDeSom(
                    id: "loop:apple-loops/item-\(i)",
                    tipo: .loop,
                    fonte: .appleLoops,
                    fonteID: "apple-loops",
                    raiz: URL(fileURLWithPath: prefixoAbsoluto, isDirectory: true),
                    caminhoRelativo: "sub/pasta/item-\(i).caf",
                    nome: "Item \(i)",
                    compassos: 4,
                    bpmOriginal: Double(bpmInt),
                    papelPadrao: .percussao,
                    tamanhoArquivo: Int64(1000 + i * 77)
                )
                itens.append(TravaDeSons.item(
                    de: rec, bpmPlano: 120.0, transposicao: shift,
                    ganho: 0.75, papel: .percussao, sha256: String(repeating: "a", count: 64)
                ))
            }
            let trava = TravaDeSons(
                assinaturaCatalogo: String(repeating: "b", count: 64),
                itens: itens,
                loopsPorSecao: ["drop": itens.map(\.id)],
                timbresResolvidos: ["bateria": "sintese"]
            )
            do {
                let data = try JSONEncoder().encode(trava)
                let texto = String(decoding: data, as: UTF8.self)
                #expect(!texto.contains(prefixoAbsoluto))
                #expect(!texto.contains("\"caminho_relativo\":\"/"))
                let lida = try JSONDecoder().decode(TravaDeSons.self, from: data)
                #expect(lida == trava)
                for item in lida.itens {
                    #expect(!item.caminhoRelativo.hasPrefix("/"))
                    #expect(!item.caminhoRelativo.contains(".."))
                }
            } catch {
                Issue.record("Falha no round trip da trava: \(error)")
            }
        }
    }

    @Test("sanitizarCaminhoRelativo remove prefixo absoluto e componentes ..")
    func sanitizacao() {
        #expect(TravaDeSons.sanitizarCaminhoRelativo("/Volumes/Ext/../a/b/./c.wav") == "Volumes/Ext/a/b/c.wav")
        #expect(TravaDeSons.sanitizarCaminhoRelativo("kits\\house\\kick.wav") == "kits/house/kick.wav")
    }

    @Test("Propriedade 21: VersaoDoPlano e RenderDoProjeto sem trava abrem com trava == nil e não emitem chave trava")
    func versoesSemTrava() async throws {
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        await propertyCheck(count: 40, input: Gen.int(in: 1...20)) { numero in
            let jsonVersao = """
            {
              "numero": \(numero),
              "arquivo": "planos/0001-regras.json",
              "origem": "regras",
              "criado_em": "2026-01-01T00:00:00Z"
            }
            """
            let jsonRender = """
            {
              "job": "j\(numero)",
              "pasta": "renders/j\(numero)",
              "versao_do_plano": \(numero),
              "secoes": "",
              "arquivos": ["remix.wav"],
              "perfil": "v2",
              "flags_efetivas": ["F-GRADE-NEURAL"],
              "criado_em": "2026-01-01T00:00:00Z"
            }
            """
            do {
                let v = try dec.decode(VersaoDoPlano.self, from: Data(jsonVersao.utf8))
                #expect(v.trava == nil)
                let vOut = String(decoding: try enc.encode(v), as: UTF8.self)
                #expect(!vOut.contains("\"trava\""))

                let r = try dec.decode(RenderDoProjeto.self, from: Data(jsonRender.utf8))
                #expect(r.versaoDoPlano == numero && r.flagsEfetivas == ["F-GRADE-NEURAL"])
                #expect(r.criadoEm == v.criadoEm)
                #expect(r.trava == nil)
                let rOut = String(decoding: try enc.encode(r), as: UTF8.self)
                #expect(!rOut.contains("\"trava\""))
            } catch {
                Issue.record("Versão/Render sem trava deveria abrir: \(error)")
            }
        }
    }
}
