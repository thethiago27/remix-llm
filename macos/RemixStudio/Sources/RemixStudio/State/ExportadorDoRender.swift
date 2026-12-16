import AppKit
import Foundation
import RemixCore
import UniformTypeIdentifiers

/// Onde gravar um arquivo exportado. Na tela é o `NSSavePanel`; `nil` quando o usuário cancela.
protocol EscolhaDeDestino {
    func escolher(nome: String, tipo: UTType) -> URL?
}

struct PainelDeSalvar: EscolhaDeDestino {
    func escolher(nome: String, tipo: UTType) -> URL? {
        let painel = NSSavePanel()
        painel.nameFieldStringValue = nome
        painel.allowedContentTypes = [tipo]
        painel.canCreateDirectories = true
        return painel.runModal() == .OK ? painel.url : nil
    }
}

/// Os itens de Arquivo ▸ Exportar.
enum ItemDeExportacao {
    case remix, midi, plano, stems, atmos
}

/// O render aberto não tem o arquivo pedido; a mensagem diz como gerá-lo.
struct FaltaNoRender: LocalizedError {
    let mensagem: String
    var errorDescription: String? { mensagem }
}

/// Arquivo ▸ Exportar: confere o que o render aberto tem e pergunta o destino. A gravação fica numa `Exportacao`, que roda fora da tela.
struct ExportadorDoRender {
    let destino: any EscolhaDeDestino

    /// O que gravar e onde; `nil` quando o usuário cancela (ou não há plano no editor). Lança `FaltaNoRender` sem o arquivo no render.
    func preparar(_ item: ItemDeExportacao, pastaDoRender: URL?, textoDoPlano: String) throws -> Exportacao? {
        switch item {
        case .remix: return try arquivo("remix.wav", tipo: .wav, de: pastaDoRender)
        case .midi: return try arquivo("arranjo.mid", tipo: UTType(filenameExtension: "mid") ?? .data, de: pastaDoRender)
        case .plano:
            guard !textoDoPlano.isEmpty, let alvo = destino.escolher(nome: "plano.json", tipo: .json) else { return nil }
            return Exportacao(conteudo: .texto(textoDoPlano), destino: alvo)
        case .atmos:
            guard let origem = pastaDoRender?.appendingPathComponent(MasterAtmos.nomeDoWAV), FileManager.default.fileExists(atPath: origem.path) else {
                throw FaltaNoRender(mensagem: "Este render não tem o master Dolby Atmos: ligue “Exportar Dolby Atmos (ADM BWF)” na Saída e renderize de novo.")
            }
            return destino.escolher(nome: MasterAtmos.nomeDoWAV, tipo: .wav).map { Exportacao(conteudo: .arquivo(origem), destino: $0) }
        case .stems:
            guard let pasta = pastaDoRender?.appendingPathComponent("stems", isDirectory: true), FileManager.default.fileExists(atPath: pasta.path) else {
                throw FaltaNoRender(mensagem: "Este render não tem stems: ligue “Exportar stems” na Saída e renderize de novo.")
            }
            // uma pasta nova com um WAV por bus, com o nome escolhido no NSSavePanel
            return destino.escolher(nome: "stems do remix", tipo: .folder).map { Exportacao(conteudo: .wavsDaPasta(pasta), destino: $0) }
        }
    }

    private func arquivo(_ nome: String, tipo: UTType, de pastaDoRender: URL?) throws -> Exportacao? {
        guard let origem = pastaDoRender?.appendingPathComponent(nome), FileManager.default.fileExists(atPath: origem.path) else {
            throw FaltaNoRender(mensagem: "Ainda não há \(nome) neste projeto: gere o remix primeiro.")
        }
        return destino.escolher(nome: nome, tipo: tipo).map { Exportacao(conteudo: .arquivo(origem), destino: $0) }
    }
}

/// Uma exportação com o destino escolhido: falta só gravar, o que substitui o que já houver no destino.
nonisolated struct Exportacao: Sendable {
    enum Conteudo: Sendable {
        case arquivo(URL)
        case texto(String)
        /// Os `.wav` da pasta, copiados para a pasta de destino (criada se preciso).
        case wavsDaPasta(URL)
    }

    let conteudo: Conteudo
    let destino: URL

    func gravar() throws {
        let arquivos = FileManager.default
        switch conteudo {
        case .arquivo(let origem):
            do {
                if arquivos.fileExists(atPath: destino.path) { try arquivos.removeItem(at: destino) }
                try arquivos.copyItem(at: origem, to: destino)
            } catch { throw ErroDePersistencia.gravacao(arquivo: destino.lastPathComponent, motivo: error.localizedDescription) }
        case .texto(let texto):
            do { try Data(texto.utf8).write(to: destino, options: .atomic) }
            catch { throw ErroDePersistencia.gravacao(arquivo: destino.lastPathComponent, motivo: error.localizedDescription) }
        case .wavsDaPasta(let pasta):
            try arquivos.createDirectory(at: destino, withIntermediateDirectories: true)
            for arquivo in try arquivos.contentsOfDirectory(at: pasta, includingPropertiesForKeys: nil) where arquivo.pathExtension == "wav" {
                let alvo = destino.appendingPathComponent(arquivo.lastPathComponent)
                if arquivos.fileExists(atPath: alvo.path) { try arquivos.removeItem(at: alvo) }
                try arquivos.copyItem(at: arquivo, to: alvo)
            }
        }
    }
}
