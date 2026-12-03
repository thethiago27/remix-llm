import Foundation
import Testing
@testable import RemixCore

// Preparo da parada 4.7 do editor (R5-I3): a música de teste entra no projeto de teste, com o app fechado, sem rede e sem o botão
// "Música de teste" da lateral, que criaria um projeto novo no Automático. Só roda com REMIX_PREPARO_DA_PARADA (a pasta do
// REMIX_ESTUDIO_RAIZ de teste) e REMIX_PREPARO_PROJETO (o id do projeto); nunca numa pasta fora de um `.build/tmp/`.

@Suite("Preparo da parada do editor (REMIX_PREPARO_DA_PARADA)", .serialized,
       .enabled(if: ProcessInfo.processInfo.environment["REMIX_PREPARO_DA_PARADA"] != nil))
struct EditorPreparoDaParadaTests {
    @Test("a música de teste entra no projeto de teste, sem mudar as opções nem o planejador")
    func musicaDeTesteNoProjeto() async throws {
        let ambiente = ProcessInfo.processInfo.environment
        let raiz = URL(fileURLWithPath: try #require(ambiente["REMIX_PREPARO_DA_PARADA"]), isDirectory: true).standardizedFileURL
        try #require(raiz.path.contains("/.build/tmp/"), "o preparo só escreve numa pasta de teste")
        let id = try #require(UUID(uuidString: ambiente["REMIX_PREPARO_PROJETO"] ?? ""))
        let bancada = try BancadaDoEditor(raiz: raiz)
        let antes = try await bancada.repositorio.carregar(id)
        try #require(antes.musica == nil, "o projeto já tem música; nada a preparar")

        try await executarNoEditor(bancada.pipeline(), .musicaDeTeste, id)

        let depois = try await bancada.repositorio.carregar(id)
        #expect(depois.musica?.arquivo == "fonte/musica_teste.wav")
        #expect(depois.stemsProntos.count == 4)
        #expect(depois.opcoes == antes.opcoes)
        #expect(depois.versoesDoPlano.isEmpty && depois.renders.isEmpty)
        print("PREPARO: projeto \(id) com a música de teste em \(raiz.path)")
    }
}
