import Foundation

// Item 3.1 do mapeamento de 22/12: levar o remix (e o set) para o Rekordbox e para os CDJs com o BPM, o tom, a grade de batidas e os cues
// já marcados, sem o DJ ter de analisar e marcar de novo.

/// Um cue de uma faixa exportada para DJ.
public struct MarcoParaDJ: Sendable, Equatable {
    public var nome: String
    public var inicio: Double

    public init(nome: String, inicio: Double) {
        self.nome = nome
        self.inicio = inicio
    }
}

/// Uma faixa do XML do Rekordbox.
public struct FaixaParaDJ: Sendable, Equatable {
    public var titulo: String
    public var arquivo: URL
    public var duracao: Double
    public var bpm: Double?
    /// O tom na notação do Rekordbox e da tag TKEY ("Am", "F#").
    public var tom: String?
    /// Onde cai a primeira batida (o tempo 1 do primeiro compasso), em segundos. `nil` deixa o Rekordbox analisar a grade: o set muda de
    /// andamento nas transições e não tem uma grade fixa.
    public var primeiraBatida: Double?
    /// Os primeiros 8 viram hot cues (A–H) e todos viram memory cues.
    public var marcos: [MarcoParaDJ]

    public init(titulo: String, arquivo: URL, duracao: Double, bpm: Double?, tom: String?, primeiraBatida: Double?, marcos: [MarcoParaDJ]) {
        self.titulo = titulo
        self.arquivo = arquivo
        self.duracao = duracao
        self.bpm = bpm
        self.tom = tom
        self.primeiraBatida = primeiraBatida
        self.marcos = marcos
    }
}

/// O XML de coleção do Rekordbox (`DJ_PLAYLISTS` 1.0.0), que se importa em Preferências ▸ Avançado ▸ rekordbox xml.
public enum XMLDoRekordbox {
    /// As cores dos hot cues A–H, na ordem da paleta do Rekordbox.
    static let cores: [(Int, Int, Int)] = [(40, 226, 20), (48, 90, 255), (255, 127, 0), (230, 40, 40),
                                           (165, 0, 255), (0, 200, 200), (255, 220, 0), (255, 60, 160)]

    /// O XML com as faixas na coleção e numa playlist com o nome dado.
    public static func gerar(_ faixas: [FaixaParaDJ], playlist: String) -> String {
        var linhas = [#"<?xml version="1.0" encoding="UTF-8"?>"#, #"<DJ_PLAYLISTS Version="1.0.0">"#,
                      #"  <PRODUCT Name="RemixStudio" Version="1" Company=""/>"#,
                      "  <COLLECTION Entries=\"\(faixas.count)\">"]
        for (i, faixa) in faixas.enumerated() {
            var atributos = [("TrackID", "\(i + 1)"), ("Name", faixa.titulo), ("Kind", tipo(de: faixa.arquivo)),
                             ("TotalTime", "\(Int(faixa.duracao.rounded()))"), ("Location", local(faixa.arquivo))]
            if let bpm = faixa.bpm { atributos.append(("AverageBpm", String(format: "%.2f", bpm))) }
            if let tom = faixa.tom { atributos.append(("Tonality", tom)) }
            linhas.append("    <TRACK " + atributos.map { "\($0.0)=\"\(escapar($0.1))\"" }.joined(separator: " ") + ">")
            if let bpm = faixa.bpm, let inicio = faixa.primeiraBatida {
                linhas.append("      <TEMPO Inizio=\"\(segundos(inicio))\" Bpm=\"\(String(format: "%.2f", bpm))\" Metro=\"4/4\" Battito=\"1\"/>")
            }
            for (n, marco) in faixa.marcos.prefix(8).enumerated() {
                let (r, g, b) = cores[n]
                linhas.append("      <POSITION_MARK Name=\"\(escapar(marco.nome))\" Type=\"0\" Start=\"\(segundos(marco.inicio))\" Num=\"\(n)\" "
                              + "Red=\"\(r)\" Green=\"\(g)\" Blue=\"\(b)\"/>")
            }
            for marco in faixa.marcos {
                linhas.append("      <POSITION_MARK Name=\"\(escapar(marco.nome))\" Type=\"0\" Start=\"\(segundos(marco.inicio))\" Num=\"-1\"/>")
            }
            linhas.append("    </TRACK>")
        }
        linhas += ["  </COLLECTION>", "  <PLAYLISTS>", #"    <NODE Type="0" Name="ROOT" Count="1">"#,
                   "      <NODE Name=\"\(escapar(playlist))\" Type=\"1\" KeyType=\"0\" Entries=\"\(faixas.count)\">"]
        linhas += faixas.indices.map { "        <TRACK Key=\"\($0 + 1)\"/>" }
        linhas += ["      </NODE>", "    </NODE>", "  </PLAYLISTS>", "</DJ_PLAYLISTS>"]
        return linhas.joined(separator: "\n") + "\n"
    }

    /// `file://localhost/...`, com o caminho em percent-encoding, como o Rekordbox grava.
    static func local(_ url: URL) -> String {
        let absoluto = url.standardizedFileURL.absoluteString
        return absoluto.hasPrefix("file:///") ? "file://localhost/" + absoluto.dropFirst("file:///".count) : absoluto
    }

    static func tipo(de url: URL) -> String {
        switch url.pathExtension.lowercased() {
        case "wav": "WAV File"
        case "aif", "aiff": "AIFF File"
        case "m4a": "M4A File"
        case "mp3": "MP3 File"
        default: "\(url.pathExtension.uppercased()) File"
        }
    }

    static func segundos(_ valor: Double) -> String { String(format: "%.3f", max(0, valor)) }

    static func escapar(_ texto: String) -> String {
        texto.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;").replacingOccurrences(of: "'", with: "&apos;")
    }
}

/// As tags ID3 de um WAV para DJ: título, BPM (TBPM) e tom (TKEY), num chunk `id3 ` do RIFF, que o Rekordbox, o Serato e o Traktor leem.
public enum TagsDoWAV {
    /// O tom na notação do TKEY e do Rekordbox: "C", "F#", "Am".
    public static func tom(_ tonalidade: Tonalidade) -> String {
        let nomes = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]
        return nomes[((tonalidade.tonica % 12) + 12) % 12] + (tonalidade.modo == .menor ? "m" : "")
    }

    /// Uma tag ID3v2.3 com os quadros de texto em UTF-16 (o que os CDJs antigos leem).
    public static func id3(titulo: String?, bpm: Double?, tom: String?) -> Data {
        var quadros = Data()
        func quadro(_ id: String, _ texto: String) {
            var corpo = Data([0x01, 0xFF, 0xFE])  // UTF-16 com BOM little-endian
            for unidade in texto.utf16 { corpo.append(UInt8(unidade & 0xFF)); corpo.append(UInt8(unidade >> 8)) }
            quadros.append(Data(id.utf8))
            quadros.append(contentsOf: grandeEndian(UInt32(corpo.count)))
            quadros.append(contentsOf: [0, 0])
            quadros.append(corpo)
        }
        if let titulo, !titulo.isEmpty { quadro("TIT2", titulo) }
        if let bpm { quadro("TBPM", "\(Int(bpm.rounded()))") }
        if let tom, !tom.isEmpty { quadro("TKEY", tom) }
        var tag = Data("ID3".utf8)
        tag.append(contentsOf: [0x03, 0x00, 0x00])
        tag.append(contentsOf: syncsafe(UInt32(quadros.count)))
        tag.append(quadros)
        return tag
    }

    /// Copia o WAV para `destino` e acrescenta o chunk `id3 `, atualizando o tamanho do RIFF. Um arquivo que não é RIFF/WAVE (ou que passaria
    /// de 4 GiB) é copiado sem tags; devolve se marcou.
    @discardableResult
    public static func copiarComTags(_ origem: URL, para destino: URL, titulo: String?, bpm: Double?, tom: String?) throws -> Bool {
        try ArquivosDeExportacao.copiar(origem, para: destino) { copia in
            try acrescentarTags(em: copia, titulo: titulo, bpm: bpm, tom: tom)
        }
    }

    private static func acrescentarTags(em destino: URL, titulo: String?, bpm: Double?, tom: String?) throws -> Bool {
        let handle = try FileHandle(forUpdating: destino)
        defer { try? handle.close() }
        guard let cabecalho = try handle.read(upToCount: 12), cabecalho.count == 12,
              cabecalho.prefix(4) == Data("RIFF".utf8), cabecalho.suffix(4) == Data("WAVE".utf8) else { return false }
        let tag = id3(titulo: titulo, bpm: bpm, tom: tom)
        let fim = try handle.seekToEnd()
        let comPreenchimento = fim % 2 == 1  // um chunk começa em posição par
        let novoTamanho = fim + (comPreenchimento ? 1 : 0) + 8 + UInt64(tag.count) + UInt64(tag.count % 2)
        guard novoTamanho - 8 <= UInt64(UInt32.max) else { return false }
        var chunk = Data()
        if comPreenchimento { chunk.append(0) }
        chunk.append(Data("id3 ".utf8))
        chunk.append(contentsOf: pequenoEndian(UInt32(tag.count)))
        chunk.append(tag)
        if tag.count % 2 == 1 { chunk.append(0) }
        try handle.write(contentsOf: chunk)
        try handle.seek(toOffset: 4)
        try handle.write(contentsOf: pequenoEndian(UInt32(novoTamanho - 8)))
        return true
    }

    static func grandeEndian(_ v: UInt32) -> [UInt8] { [UInt8(v >> 24 & 0xFF), UInt8(v >> 16 & 0xFF), UInt8(v >> 8 & 0xFF), UInt8(v & 0xFF)] }
    static func pequenoEndian(_ v: UInt32) -> [UInt8] { [UInt8(v & 0xFF), UInt8(v >> 8 & 0xFF), UInt8(v >> 16 & 0xFF), UInt8(v >> 24 & 0xFF)] }
    static func syncsafe(_ v: UInt32) -> [UInt8] { [UInt8(v >> 21 & 0x7F), UInt8(v >> 14 & 0x7F), UInt8(v >> 7 & 0x7F), UInt8(v & 0x7F)] }
}
