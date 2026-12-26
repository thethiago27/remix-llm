import Foundation
import Testing
@testable import RemixCore

// Ajustes ▸ Modelos e o seletor da Fonte: a lista dos modelos opcionais, o que cada separador exige e as flags que dependem de um modelo.

@Suite struct CatalogoDeModelosTests {
    @Test("o catálogo traz os sete modelos publicados, com os identificadores e descritores de ModelosOpcionais")
    func catalogoCompleto() {
        let catalogo = ModelosOpcionais.catalogo
        #expect(catalogo.map(\.id) == [
            ModelosOpcionais.identificadorDaSeparacao, ModelosOpcionais.identificadorDoRefinoVocal, ModelosOpcionais.identificadorDoDrumSplitter,
            ModelosOpcionais.identificadorDaGrade, ModelosOpcionais.identificadorDoPitchVocal, ModelosOpcionais.identificadorDaSaturacao,
            ModelosOpcionais.identificadorDoDiretorEspacial,
        ])
        #expect(catalogo.map(\.descritor) == [
            ModelosOpcionais.separacaoCoreML, ModelosOpcionais.refinoVocal, ModelosOpcionais.drumSplitter,
            ModelosOpcionais.gradeNeural, ModelosOpcionais.pitchVocal, ModelosOpcionais.saturacaoNeural, ModelosOpcionais.diretorEspacial,
        ])
        #expect(catalogo.allSatisfy { $0.descritor != nil && !$0.nome.isEmpty && !$0.usadoPor.isEmpty })
        #expect(Set(catalogo.map(\.id)).count == catalogo.count)
    }

    @Test("a saturação v3 é experimental: sem pacote publicado, não tem descritor nem linha nos Ajustes, e o padrão segue o sat-bnns-v2")
    func saturacaoV3ForaDoCatalogo() async throws {
        #expect(ModelosOpcionais.saturacaoNeuralV3 == nil)
        #expect(ModelosOpcionais.identificadorDaSaturacaoV3 == "sat-bnns-v3" && ModelosOpcionais.identificadorDaSaturacao == "sat-bnns-v2")
        #expect(!ModelosOpcionais.catalogo.contains { $0.id == ModelosOpcionais.identificadorDaSaturacaoV3 })
        #expect(try await ModelosOpcionais.saturacaoV3Instalada() == nil)
    }

    @Test("a pergunta do download é a de cada modelo: nome, tamanho e GitHub Releases, nunca a do htdemucs")
    func perguntaDoDownload() throws {
        let pergunta = try #require(ModelosOpcionais.bateria.perguntaDoDownload)
        #expect(pergunta.hasPrefix("Baixar o DrumSep 4 peças (CoreML), "))
        #expect(pergunta.hasSuffix(", do GitHub Releases?"))
        #expect(pergunta != GerenciadorDePesos.perguntaDoDownload)
        let semDescritor = ModeloOpcional(id: "x", nome: "X", usadoPor: "nada", descritor: nil)
        #expect(semDescritor.perguntaDoDownload == nil)
        #expect(semDescritor.pesos() == nil)
    }

    @Test("o gerenciador de cada modelo fica na pasta pedida, com o descritor do modelo")
    func gerenciadorNaPasta() throws {
        let pasta = URL(fileURLWithPath: "/tmp/modelos-\(UUID().uuidString)", isDirectory: true)
        let pesos = try #require(ModelosOpcionais.refino.pesos(pasta: pasta))
        #expect(pesos.pasta == pasta)
        #expect(pesos.peso == ModelosOpcionais.refinoVocal)
        #expect(pesos.caminhoDoModelo.lastPathComponent == "melband-roformer-vocals-gpu-v2.mlmodelc")
    }

    @Test("a letra é transcrita pelo Whisper medium multilíngue, na pasta da variante")
    func whisperMedium() {
        let transcritor = TranscritorWhisper(pastaBase: URL(fileURLWithPath: "/tmp/whisper", isDirectory: true))
        #expect(transcritor.modelo == "openai_whisper-medium")
        #expect(transcritor.identificador == "whisperkit-openai_whisper-medium-v1")
        #expect(transcritor.pastaDoModelo.path == "/tmp/whisper/models/argmaxinc/whisperkit-coreml/openai_whisper-medium")
        #expect(TranscritorWhisper.nomeDoPadrao == "Whisper medium" && TranscritorWhisper.tamanhoDoPadrao == "~1,5 GB")
    }

    @Test("as marcações do Whisper ([Music], ♪, [BLANK _AUDIO]) não viram palavras da letra; parênteses e colchete sem par ficam")
    func marcacoesDoWhisper() {
        func limpar(_ texto: String) -> [String] {
            let palavras = texto.split(separator: " ").enumerated().map {
                PalavraTranscrita(texto: String($1), inicio: Double($0), fim: Double($0) + 0.5, confianca: 0.9)
            }
            return TranscritorWhisper.semMarcacoes(palavras).map(\.texto)
        }
        #expect(limpar("[Music] Just wanna say you're all mine") == ["Just", "wanna", "say", "you're", "all", "mine"])
        #expect(limpar("♪ Must be joking ♪ ♪Not today,♪") == ["Must", "be", "joking", "Not", "today,"])
        #expect(limpar("you can't hide [BLANK _AUDIO]") == ["you", "can't", "hide"])
        #expect(limpar("(oh yeah) às 3 - [aberto sem par") == ["(oh", "yeah)", "às", "3", "[aberto", "sem", "par"])
        #expect(limpar("[Music] ♪ [BLANK_AUDIO]").isEmpty)
    }

    @Test("o separador em CoreML exige o HTDemucs; o de 2 estágios, também o RoFormer; o nativo e os stems prontos, nenhum")
    func necessariosPorSeparador() {
        #expect(ModelosOpcionais.necessarios(para: .demucsNativo).isEmpty)
        #expect(ModelosOpcionais.necessarios(para: .stemsProntos).isEmpty)
        #expect(ModelosOpcionais.necessarios(para: .demucsCoreML).map(\.id) == [ModelosOpcionais.identificadorDaSeparacao])
        #expect(ModelosOpcionais.necessarios(para: .demucsCoreMLPro).map(\.id)
                == [ModelosOpcionais.identificadorDaSeparacao, ModelosOpcionais.identificadorDoRefinoVocal])
    }

    @Test("o seletor da Fonte mostra os quatro separadores, uma vez cada, com rótulos distintos")
    func seletorDaFonte() {
        #expect(Set(TipoDeSeparador.ordemNaTela) == Set(TipoDeSeparador.allCases))
        #expect(TipoDeSeparador.ordemNaTela.count == TipoDeSeparador.allCases.count)
        #expect(Set(TipoDeSeparador.allCases.map(\.rotulo)).count == TipoDeSeparador.allCases.count)
    }

    @Test("as flags que dependem de um modelo existem no catálogo do motor")
    func flagsNoCatalogoDoMotor() throws {
        let doMotor = Set(try MotorNativo.catalogoDeFlags().map(\.id))
        let flags = ModelosOpcionais.catalogo.compactMap(\.flag)
        #expect(flags == ["F-BATERIA-PECAS", "F-GRADE-NEURAL", "F-CHOPS-PITCH-NEURAL", "F-SAT-NEURAL"])
        for flag in flags { #expect(doMotor.contains(flag), "\(flag) fora do catálogo do motor") }
    }
}
