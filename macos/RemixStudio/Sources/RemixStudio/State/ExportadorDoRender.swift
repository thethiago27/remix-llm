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

    /// Remix para DJ (item 3.1 do mapeamento de 22/12): o `remix.wav` com as tags de BPM e tom e, ao lado, o XML do Rekordbox com a grade de
    /// batidas e os cues nas seções. O BPM e o tom saem do plano do render, lido na gravação, fora da tela.
    func prepararParaDJ(pastaDoRender: URL?, titulo: String, tonalidadeOriginal: Tonalidade?, marcos: [MarcoDoRemix],
                        duracao: Double) throws -> Exportacao? {
        guard let pasta = pastaDoRender, FileManager.default.fileExists(atPath: pasta.appendingPathComponent("remix.wav").path) else {
            throw FaltaNoRender(mensagem: "Ainda não há remix.wav neste projeto: gere o remix primeiro.")
        }
        let cues = marcos.map { MarcoParaDJ(nome: $0.nome, inicio: $0.inicioS) }
        return destino.escolher(nome: "\(titulo).wav", tipo: .wav).map {
            Exportacao(conteudo: .paraDJ(pastaDoRender: pasta, titulo: titulo, tonalidadeOriginal: tonalidadeOriginal, marcos: cues,
                                         duracao: duracao), destino: $0)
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
        /// O `remix.wav` com tags de BPM e tom e o XML do Rekordbox ao lado (item 3.1).
        case paraDJ(pastaDoRender: URL, titulo: String, tonalidadeOriginal: Tonalidade?, marcos: [MarcoParaDJ], duracao: Double)
    }

    /// O XML do Rekordbox que acompanha um WAV exportado para DJ: `<nome> (rekordbox).xml`, na mesma pasta.
    static func xmlAoLado(de wav: URL) -> URL {
        wav.deletingLastPathComponent().appendingPathComponent("\(wav.deletingPathExtension().lastPathComponent) (rekordbox).xml")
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
        case .paraDJ(let pasta, let titulo, let tonalidadeOriginal, let marcos, let duracao):
            let plano = (try? String(contentsOf: pasta.appendingPathComponent("plano.json"), encoding: .utf8))
                .flatMap { try? LeitorJSON.ler($0) }.flatMap { try? Plano(json: $0) }
            let base = plano?.tom ?? tonalidadeOriginal
            let tom = base.map { TagsDoWAV.tom(Tonalidade(tonica: (($0.tonica + (plano?.transporSemitons ?? 0)) % 12 + 12) % 12, modo: $0.modo)) }
            do {
                try TagsDoWAV.copiarComTags(pasta.appendingPathComponent("remix.wav"), para: destino, titulo: titulo, bpm: plano?.bpm, tom: tom)
                let faixa = FaixaParaDJ(titulo: titulo, arquivo: destino, duracao: duracao, bpm: plano?.bpm, tom: tom,
                                        primeiraBatida: plano == nil ? nil : (marcos.first?.inicio ?? 0), marcos: marcos)
                try Data(XMLDoRekordbox.gerar([faixa], playlist: "RemixStudio").utf8).write(to: Self.xmlAoLado(de: destino), options: .atomic)
            } catch { throw ErroDePersistencia.gravacao(arquivo: destino.lastPathComponent, motivo: error.localizedDescription) }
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
