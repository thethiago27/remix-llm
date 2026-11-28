import Foundation
import PropertyBased
import Testing
@testable import RemixCore

// Tarefas 11.2 e 11.3 — Property 22: Catálogo de modelos Gemini e níveis de raciocínio (Reqs 26.1–26.5).

@Suite("Catálogo Gemini e níveis (Property 22)")
struct CatalogoGeminiTests {
    @Test("tabela exata do Componente 5 com descrições idênticas a MODELOS_GEMINI e gemini-4-hydrogen como padrão")
    func tabelaDoCatalogo() throws {
        #expect(CatalogoGemini.idPadrao == "gemini-4-hydrogen")
        #expect(CatalogoGemini.modeloPadrao.id == "gemini-4-hydrogen")
        #expect(CatalogoGemini.modeloPadrao.nivelPadrao == .high)
        #expect(CatalogoGemini.modelos.count == 7)

        let esperados: [(id: String, nome: String, descricao: String, niveis: [NivelDeRaciocinio], padrao: NivelDeRaciocinio)] = [
            ("gemini-4-carbon", "Gemini 4 Carbon", "Fronteira — raciocínio máximo para arranjos complexos", [.low, .medium, .high], .medium),
            ("gemini-4-neon", "Gemini 4 Neon", "Raciocínio analítico profundo para produção", [.low, .medium, .high, .xhigh], .high),
            ("gemini-4-hydrogen", "Gemini 4 Hydrogen", "Padrão agêntico oficial do Antigravity SDK", [.low, .medium, .high, .xhigh], .high),
            ("gemini-4-argon", "Gemini 4 Argon", "Rápido e enxuto da família Gemini 4", [.low, .medium, .high], .medium),
            ("gemini-3.8-flash", "Gemini 3.8 Flash", "Alta velocidade e ótimo custo-benefício", [.low, .medium, .high], .medium),
            ("gemini-3.7-flash", "Gemini 3.7 Flash", "Rápido e equilibrado para iterações ágeis", [.low, .medium, .high], .medium),
            ("gemini-3.5-flash-lite", "Gemini 3.5 Flash Lite", "Ultraleve e econômico", [.minimal, .low, .medium, .high], .minimal),
        ]

        for (obtido, esperado) in zip(CatalogoGemini.modelos, esperados) {
            #expect(obtido.id == esperado.id)
            #expect(obtido.nome == esperado.nome)
            #expect(obtido.descricao == esperado.descricao)
            #expect(obtido.niveis == esperado.niveis)
            #expect(obtido.nivelPadrao == esperado.padrao)
            #expect(obtido.transporte == .interactions)
            #expect(obtido.estaNoCatalogo)
        }
    }

    @Test("Property 22: para todo modelo do catálogo e todo nível oferecido, nível ∈ modelo.niveis; nil envia nivelPadrao; nível fora de niveis é rejeitado")
    func propriedadeCatalogoENiveis() async throws {
        let modelos = CatalogoGemini.modelos
        let todosOsNiveis = NivelDeRaciocinio.allCases

        await propertyCheck(
            count: 300,
            input: Gen.int(in: 0..<modelos.count), Gen.int(in: 0..<todosOsNiveis.count)
        ) { indiceModelo, indiceNivel in
            let modelo = modelos[indiceModelo]
            let nivelTestado = todosOsNiveis[indiceNivel]

            // Todo nível oferecido pela UI pertence a modelo.niveis e é aceito antes do envio.
            for oferecido in modelo.niveisOferecidos {
                #expect(modelo.niveis.contains(oferecido))
                #expect(modelo.aceita(oferecido))
                let resolvido = try? CatalogoGemini.nivelParaEnviar(solicitado: oferecido, para: modelo)
                #expect(resolvido == oferecido)
            }

            // "Padrão do modelo" (nil) envia nivelPadrao explicitamente, e nivelPadrao pertence a modelo.niveis.
            let padrao = try? CatalogoGemini.nivelParaEnviar(solicitado: nil, para: modelo)
            #expect(padrao != nil)
            #expect(padrao == modelo.nivelPadrao)
            if let padrao {
                #expect(modelo.niveis.contains(padrao))
            }

            // Nível aceito passa; nível não aceito falha antes do envio.
            if modelo.niveis.contains(nivelTestado) {
                let enviado = try? CatalogoGemini.nivelParaEnviar(solicitado: nivelTestado, para: modelo)
                #expect(enviado == nivelTestado)
            } else {
                #expect(throws: ErroDeModeloGemini.self) {
                    _ = try CatalogoGemini.nivelParaEnviar(solicitado: nivelTestado, para: modelo)
                }
            }
        }
    }

    @Test("IDs fora do catálogo começando com gemini- são aceitos com todos os níveis e transporte interactions; outros são rejeitados")
    func idsForaDoCatalogoERejeicao() async throws {
        let sufixos = ["5-pro-preview", "4-krypton", "3.9-flash-exp", "2.5-pro", "custom-001"]
        let invalidos = ["gpt-5", "claude-4", "llama-3", "GEMINI-4-hydrogen", "palm-2", "gemini", "my-gemini-4"]

        await propertyCheck(
            count: 200,
            input: Gen.int(in: 0..<sufixos.count),
            Gen.int(in: 0..<NivelDeRaciocinio.allCases.count),
            Gen.int(in: 0..<invalidos.count)
        ) { iSufixo, iNivel, iInvalido in
            let idCustom = "gemini-\(sufixos[iSufixo])"
            let nivel = NivelDeRaciocinio.allCases[iNivel]

            let modelo = try! CatalogoGemini.resolver("  \(idCustom)  ")
            #expect(modelo.id == idCustom)
            #expect(!modelo.estaNoCatalogo)
            #expect(modelo.transporte == .interactions)
            #expect(modelo.niveis == NivelDeRaciocinio.allCases)
            #expect(modelo.niveisOferecidos == NivelDeRaciocinio.allCases)
            #expect(modelo.nivelPadrao == nil)
            #expect(try! modelo.resolverNivel(nil) == nil)
            #expect(try! modelo.resolverNivel(nivel) == nivel)

            let invalido = invalidos[iInvalido]
            #expect(throws: ErroDeModeloGemini.self) {
                _ = try CatalogoGemini.resolver(invalido)
            }
        }

        // Mensagem idêntica à de `validar_modelo_gemini` do Python.
        do {
            _ = try CatalogoGemini.validarModelo("gpt-5")
            Issue.record("esperava erro para modelo não-Gemini")
        } catch let erro as ErroDeModeloGemini {
            let esperado = "Modelo 'gpt-5' não é Gemini. Use um modelo Gemini moderno: \(CatalogoGemini.ids.joined(separator: ", "))."
            #expect(erro.errorDescription == esperado)
        }

        // Vazio / nil cai no padrão gemini-4-hydrogen.
        #expect(try CatalogoGemini.validarModelo(nil) == nil)
        #expect(try CatalogoGemini.validarModelo("   ") == nil)
        #expect(try CatalogoGemini.resolver(nil) == CatalogoGemini.modeloPadrao)
        #expect(try CatalogoGemini.resolver("  ") == CatalogoGemini.modeloPadrao)
    }

    @Test("NivelDeRaciocinio.analisar aceita maiúsculas/espaços e rejeita nível desconhecido")
    func analisarNivel() throws {
        #expect(try NivelDeRaciocinio.analisar(nil) == nil)
        #expect(try NivelDeRaciocinio.analisar("  ") == nil)
        #expect(try NivelDeRaciocinio.analisar(" HIGH ") == .high)
        #expect(try NivelDeRaciocinio.analisar("xhigh") == .xhigh)

        do {
            _ = try NivelDeRaciocinio.analisar("turbo")
            Issue.record("esperava erro para thinking_level desconhecido")
        } catch let erro as ErroDeModeloGemini {
            #expect(erro.mensagem == "thinking_level 'turbo' inválido; use um de minimal, low, medium, high, xhigh.")
        }
    }

    @Test("PlanejadorGemini valida modelo e nível na construção antes de enviar qualquer requisição")
    func planejadorValidaAntesDeEnviar() throws {
        let cofre = CofreDeChavesEmMemoria(chaveInicial: "chave-falsa")
        let transporte = TransporteInteractions()

        // minimal não é aceito por gemini-4-hydrogen
        #expect(throws: ErroDeModeloGemini.self) {
            _ = try PlanejadorGemini(modelo: "gemini-4-hydrogen", nivel: .minimal, transporte: transporte, cofre: cofre)
        }
        // xhigh não é aceito por gemini-4-carbon
        #expect(throws: ErroDeModeloGemini.self) {
            _ = try PlanejadorGemini(modelo: "gemini-4-carbon", nivel: .xhigh, transporte: transporte, cofre: cofre)
        }
        // modelo fora da família gemini- falha imediatamente
        #expect(throws: ErroDeModeloGemini.self) {
            _ = try PlanejadorGemini(modelo: "claude-opus", nivel: nil, transporte: transporte, cofre: cofre)
        }
        // padrão do modelo (nil) resolve explicitamente para nivelPadrao
        let padrao = try PlanejadorGemini(modelo: nil, nivel: nil, transporte: transporte, cofre: cofre)
        #expect(padrao.modelo.id == "gemini-4-hydrogen")
        #expect(padrao.nivel == .high)
        #expect(padrao.rotuloDoModelo == "gemini-4-hydrogen [thinking=high]")
    }
}
