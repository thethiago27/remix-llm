import Foundation
import Testing
@testable import RemixCore

@Suite("Catálogo Meta (Muse Wonder & Muse Ember)")
struct CatalogoMetaTests {
    @Test("catálogo contém apenas Muse Wonder 1.0 e Muse Ember 1.1 / 1.0")
    func catalogoCurado() {
        #expect(CatalogoMeta.ids == ["muse-wonder-1.0", "muse-ember-1.1", "muse-ember-1.0"])
        #expect(CatalogoMeta.idPadraoPrincipal == "muse-wonder-1.0")
        #expect(CatalogoMeta.idPadraoRevisao == "muse-ember-1.1")
        #expect(CatalogoMeta.buscar("muse-spark-1.3") == nil)
        #expect(CatalogoMeta.modeloPadraoPrincipal.id == "muse-wonder-1.0")
        #expect(CatalogoMeta.modeloPadraoRevisao.id == "muse-ember-1.1")
    }

    @Test("resolução aceita catálogo, IDs personalizados muse-* e rejeita outros prefixos")
    func resolucaoDeModelos() throws {
        #expect(try CatalogoMeta.resolver(nil).id == "muse-wonder-1.0")
        #expect(try CatalogoMeta.resolver("   ", padrao: CatalogoMeta.modeloPadraoRevisao).id == "muse-ember-1.1")
        #expect(try CatalogoMeta.resolver("muse-ember-1.0").id == "muse-ember-1.0")

        let custom = try CatalogoMeta.resolver("muse-wonder-2.0")
        #expect(custom.id == "muse-wonder-2.0")
        #expect(!custom.estaNoCatalogo)
        #expect(custom.esforcos == EsforcoMeta.allCases)

        #expect(throws: ErroDeModeloMeta.self) {
            _ = try CatalogoMeta.resolver("gemini-4-hydrogen")
        }
        #expect(throws: ErroDeModeloMeta.self) {
            _ = try CatalogoMeta.resolver("gpt-5")
        }
    }

    @Test("EsforcoMeta aceita minimal..max e rejeita none")
    func analiseDeEsforco() throws {
        #expect(try EsforcoMeta.analisar(nil) == nil)
        #expect(try EsforcoMeta.analisar("  ") == nil)
        for esforco in EsforcoMeta.allCases {
            #expect(try EsforcoMeta.analisar(esforco.rawValue.uppercased()) == esforco)
        }
        #expect(throws: ErroDeModeloMeta.self) {
            _ = try EsforcoMeta.analisar("none")
        }
        #expect(throws: ErroDeModeloMeta.self) {
            _ = try EsforcoMeta.analisar("turbo")
        }
    }
}
