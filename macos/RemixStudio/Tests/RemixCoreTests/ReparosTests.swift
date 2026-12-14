import Foundation
import Testing
@testable import RemixCore

// Tarefa 33.7 (Componente 12, Algoritmo 10, Requisitos 42.3, 42.4 e 42.5): o relatório do verificador.

private func portao(_ id: String, _ secoes: [Int], reprova: Bool = true, tipo: PortaoDoVerificador.Tipo = .suave) -> PortaoDoVerificador {
    PortaoDoVerificador(id: id, tipo: tipo, secoes: secoes, valor: 1, limiar: "L-X", valorDoLimiar: 0, reprova: reprova, excesso: 1)
}

@Suite("Reparos e laço de verificação (tarefa 33.7)")
struct ReparosTests {
    @Test("o relatório volta do verificador.json com os portões, a situação, as rodadas e os reparos")
    func relatorioDoArquivo() throws {
        var r = RelatorioDoVerificador(portoes: [portao("V-BUILD-MAIS-ALTO", [2, 3]), portao("V-CHOQUE", [2], reprova: false)])
        r.rodadasDeReparo = 2
        r.reparosAplicados = [ReparoAplicado(portao: "V-BUILD-MAIS-ALTO", edicao: "/secoes/1/fx: -sirene")]
        let lido = try RelatorioDoVerificador(json: try LeitorJSON.ler(EscritorJSON.escrever(r.paraDict(), indentacao: 2)))
        #expect(lido.portoes.map(\.id) == ["V-BUILD-MAIS-ALTO", "V-CHOQUE"] && lido.portoes.map(\.reprova) == [true, false])
        #expect(lido.portoes[0].secoes == [2, 3] && lido.rodadasDeReparo == 2 && lido.reparosAplicados == r.reparosAplicados)
        #expect(lido.dividaGravada == r.divida && !lido.aprovado)
    }
}
