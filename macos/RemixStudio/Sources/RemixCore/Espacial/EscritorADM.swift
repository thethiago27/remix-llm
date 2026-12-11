import Foundation

// Tarefa 48.3: o `axml` (Dolby Atmos Master ADM Profile / ITU-R BS.2076), o `chna` (EBU Tech 3364) e os cabeçalhos RF64/BWF do master Atmos.
// Os IDs saem todos de `IDsADM` (hexadecimal maiúsculo, customizados a partir de 0x1000) e os tempos de `TempoADM`, que converte cada fronteira
// em amostras inteiras de 48 kHz para unidades de 10 µs uma vez só, para nenhuma lacuna aparecer entre os blocos.

/// Os IDs do ADM, por uma função só.
public enum IDsADM {
    static let tipoDoBed = 0x0001
    static let tipoDosObjetos = 0x0003
    /// Os índices customizados começam em 0x1000: o bed é o pacote 0x1001, com os canais 0x1001–0x100A; os objetos são os pacotes e canais
    /// 0x1001–0x100C.
    static let primeiroIndice = 0x1001

    public static let programa = "APR_1001"
    public static let conteudo = "ACO_1001"
    public static func objeto(_ n: Int) -> String { String(format: "AO_%04X", n) }
    public static func pacote(tipo: Int, _ indice: Int) -> String { String(format: "AP_%04X%04X", tipo, indice) }
    public static func canal(tipo: Int, _ indice: Int) -> String { String(format: "AC_%04X%04X", tipo, indice) }
    public static func bloco(tipo: Int, _ indice: Int, _ n: Int) -> String { String(format: "AB_%04X%04X_%08X", tipo, indice, n) }
    public static func fluxo(tipo: Int, _ indice: Int) -> String { String(format: "AS_%04X%04X", tipo, indice) }
    public static func trilhaDeFormato(tipo: Int, _ indice: Int) -> String { String(format: "AT_%04X%04X_%02X", tipo, indice, 1) }
    public static func trilha(_ n: Int) -> String { String(format: "ATU_%08X", n) }

    /// A trilha PCM `canal` (0–21): o tipo, o índice do canal e o índice do pacote.
    static func daTrilha(_ canal: Int) -> (tipo: Int, indice: Int, pacote: Int) {
        canal < PalcoAtmos.canaisDoBed
            ? (tipoDoBed, primeiroIndice + canal, primeiroIndice)
            : (tipoDosObjetos, primeiroIndice + canal - PalcoAtmos.canaisDoBed, primeiroIndice + canal - PalcoAtmos.canaisDoBed)
    }
}

/// Os tempos do ADM em unidades inteiras de 10 µs (5 casas decimais de segundo).
public enum TempoADM {
    public static let unidadesPorSegundo = 100_000

    /// A amostra de 48 kHz em unidades de 10 µs, arredondada (uma amostra são 2,08 unidades, então amostras diferentes nunca se juntam).
    public static func unidades(amostra: Int) -> Int { (amostra * unidadesPorSegundo + PalcoAtmos.taxa / 2) / PalcoAtmos.taxa }

    /// `HH:MM:SS.fffff`.
    public static func texto(_ unidades: Int) -> String {
        let f = unidades % unidadesPorSegundo, s = unidades / unidadesPorSegundo
        return String(format: "%02d:%02d:%02d.%05d", s / 3600, (s / 60) % 60, s % 60, f)
    }

    /// `S.fffff`, a duração da interpolação.
    public static func segundos(_ unidades: Int) -> String {
        String(format: "%d.%05d", unidades / unidadesPorSegundo, unidades % unidadesPorSegundo)
    }

    /// O inverso de `texto`; `nil` fora do formato.
    public static func ler(_ texto: String) -> Int? {
        let partes = texto.split(separator: ":", omittingEmptySubsequences: false)
        guard partes.count == 3, partes[0].count == 2, partes[1].count == 2, let h = Int(partes[0]), let m = Int(partes[1]), m < 60 else { return nil }
        let segundos = partes[2].split(separator: ".", omittingEmptySubsequences: false)
        guard segundos.count == 2, segundos[0].count == 2, segundos[1].count == 5, let s = Int(segundos[0]), s < 60, let f = Int(segundos[1]),
              partes.allSatisfy({ $0.allSatisfy { $0.isASCII } }) else { return nil }
        return ((h * 60 + m) * 60 + s) * unidadesPorSegundo + f
    }

    /// O inverso de `segundos`; `nil` fora do formato.
    public static func lerSegundos(_ texto: String) -> Int? {
        let partes = texto.split(separator: ".", omittingEmptySubsequences: false)
        guard partes.count == 2, !partes[0].isEmpty, partes[1].count == 5, let s = Int(partes[0]), s >= 0, let f = Int(partes[1]), f >= 0 else { return nil }
        return s * unidadesPorSegundo + f
    }
}

/// O XML do ADM e o `chna`.
enum EscritorADM {
    static func coordenada(_ v: Double) -> String { String(format: "%.6f", v == 0 ? 0 : v) }  // sem "-0.000000"

    static func escapar(_ texto: String) -> String {
        texto.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }

    /// O `axml` inteiro: um programa, um conteúdo, o objeto do bed 7.1.2 e os 12 objetos, com `total` amostras de 48 kHz e os blocos dados.
    static func xml(total: Int, blocos: [[BlocoDoObjeto]]) -> String {
        let fim = TempoADM.unidades(amostra: total)
        let duracao = TempoADM.texto(fim)
        let zero = TempoADM.texto(0)
        let bedIdx = IDsADM.primeiroIndice
        var x = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n"
        x += "<ebuCoreMain xmlns=\"urn:ebu:metadata-schema:ebuCore_2014\" xmlns:xsi=\"http://www.w3.org/2001/XMLSchema-instance\" schema=\"EBU_CORE_20140201.xsd\" xml:lang=\"en\">\n"
        x += "<coreMetadata>\n<format>\n<audioFormatExtended>\n"
        x += "<audioProgramme audioProgrammeID=\"\(IDsADM.programa)\" audioProgrammeName=\"RemixStudio Atmos\" start=\"\(zero)\" end=\"\(duracao)\">\n"
        x += "<audioContentIDRef>\(IDsADM.conteudo)</audioContentIDRef>\n</audioProgramme>\n"
        x += "<audioContent audioContentID=\"\(IDsADM.conteudo)\" audioContentName=\"RemixStudio\">\n"
        for n in 0...PalcoAtmos.totalDeObjetos { x += "<audioObjectIDRef>\(IDsADM.objeto(bedIdx + n))</audioObjectIDRef>\n" }
        x += "</audioContent>\n"

        // os objetos: o bed (AO_1001) e os 12 objetos mono (AO_1002–AO_100D)
        x += "<audioObject audioObjectID=\"\(IDsADM.objeto(bedIdx))\" audioObjectName=\"Bed 7.1.2\" start=\"\(zero)\" duration=\"\(duracao)\">\n"
        x += "<audioPackFormatIDRef>\(IDsADM.pacote(tipo: IDsADM.tipoDoBed, bedIdx))</audioPackFormatIDRef>\n"
        for c in 0..<PalcoAtmos.canaisDoBed { x += "<audioTrackUIDRef>\(IDsADM.trilha(c + 1))</audioTrackUIDRef>\n" }
        x += "</audioObject>\n"
        for (i, nome) in PalcoAtmos.nomesDosObjetos.enumerated() {
            x += "<audioObject audioObjectID=\"\(IDsADM.objeto(bedIdx + 1 + i))\" audioObjectName=\"\(escapar(nome))\" start=\"\(zero)\" duration=\"\(duracao)\">\n"
            x += "<audioPackFormatIDRef>\(IDsADM.pacote(tipo: IDsADM.tipoDosObjetos, bedIdx + i))</audioPackFormatIDRef>\n"
            x += "<audioTrackUIDRef>\(IDsADM.trilha(PalcoAtmos.canaisDoBed + i + 1))</audioTrackUIDRef>\n</audioObject>\n"
        }

        // os pacotes
        x += "<audioPackFormat audioPackFormatID=\"\(IDsADM.pacote(tipo: IDsADM.tipoDoBed, bedIdx))\" audioPackFormatName=\"Bed 7.1.2\" typeLabel=\"0001\" typeDefinition=\"DirectSpeakers\">\n"
        for c in 0..<PalcoAtmos.canaisDoBed { x += "<audioChannelFormatIDRef>\(IDsADM.canal(tipo: IDsADM.tipoDoBed, bedIdx + c))</audioChannelFormatIDRef>\n" }
        x += "</audioPackFormat>\n"
        for (i, nome) in PalcoAtmos.nomesDosObjetos.enumerated() {
            x += "<audioPackFormat audioPackFormatID=\"\(IDsADM.pacote(tipo: IDsADM.tipoDosObjetos, bedIdx + i))\" audioPackFormatName=\"\(escapar(nome))\" typeLabel=\"0003\" typeDefinition=\"Objects\">\n"
            x += "<audioChannelFormatIDRef>\(IDsADM.canal(tipo: IDsADM.tipoDosObjetos, bedIdx + i))</audioChannelFormatIDRef>\n</audioPackFormat>\n"
        }

        // os canais do bed: um bloco estático do começo ao fim
        for (c, alto) in PalcoAtmos.bed.enumerated() {
            let idx = bedIdx + c
            x += "<audioChannelFormat audioChannelFormatID=\"\(IDsADM.canal(tipo: IDsADM.tipoDoBed, idx))\" audioChannelFormatName=\"\(alto.nome)\" typeLabel=\"0001\" typeDefinition=\"DirectSpeakers\">\n"
            x += "<audioBlockFormat audioBlockFormatID=\"\(IDsADM.bloco(tipo: IDsADM.tipoDoBed, idx, 1))\" rtime=\"\(zero)\" duration=\"\(duracao)\">\n"
            x += "<speakerLabel>\(alto.rotulo)</speakerLabel>\n<cartesian>1</cartesian>\n"
            x += "<position coordinate=\"X\">\(coordenada(alto.x))</position>\n<position coordinate=\"Y\">\(coordenada(alto.y))</position>\n"
            x += "<position coordinate=\"Z\">\(coordenada(alto.z))</position>\n</audioBlockFormat>\n</audioChannelFormat>\n"
        }
        // os canais dos objetos: os blocos da cena, sem lacunas, cada fronteira convertida uma vez
        for (i, nome) in PalcoAtmos.nomesDosObjetos.enumerated() {
            let idx = bedIdx + i
            x += "<audioChannelFormat audioChannelFormatID=\"\(IDsADM.canal(tipo: IDsADM.tipoDosObjetos, idx))\" audioChannelFormatName=\"\(escapar(nome))\" typeLabel=\"0003\" typeDefinition=\"Objects\">\n"
            for (k, bloco) in blocos[i].enumerated() {
                let inicio = TempoADM.unidades(amostra: bloco.inicio), fimDoBloco = TempoADM.unidades(amostra: bloco.fim)
                let interpolacao = min(TempoADM.unidades(amostra: bloco.interpolacao), fimDoBloco - inicio)
                let p = bloco.posicao
                x += "<audioBlockFormat audioBlockFormatID=\"\(IDsADM.bloco(tipo: IDsADM.tipoDosObjetos, idx, k + 1))\" rtime=\"\(TempoADM.texto(inicio))\" duration=\"\(TempoADM.texto(fimDoBloco - inicio))\">\n"
                x += "<cartesian>1</cartesian>\n"
                x += "<position coordinate=\"X\">\(coordenada(p.x))</position>\n<position coordinate=\"Y\">\(coordenada(p.y))</position>\n"
                x += "<position coordinate=\"Z\">\(coordenada(p.z))</position>\n"
                x += "<width>\(coordenada(p.tamanho))</width>\n<depth>\(coordenada(p.tamanho))</depth>\n<height>\(coordenada(p.tamanho))</height>\n"
                x += "<diffuse>0</diffuse>\n"
                x += "<jumpPosition interpolationLength=\"\(TempoADM.segundos(k == 0 ? 0 : interpolacao))\">1</jumpPosition>\n</audioBlockFormat>\n"
            }
            x += "</audioChannelFormat>\n"
        }

        // os fluxos, os formatos de trilha e as trilhas, um por canal PCM
        for canal in 0..<PalcoAtmos.totalDeCanais {
            let (tipo, idx, _) = IDsADM.daTrilha(canal)
            let nome = canal < PalcoAtmos.canaisDoBed ? PalcoAtmos.bed[canal].nome : PalcoAtmos.nomesDosObjetos[canal - PalcoAtmos.canaisDoBed]
            x += "<audioStreamFormat audioStreamFormatID=\"\(IDsADM.fluxo(tipo: tipo, idx))\" audioStreamFormatName=\"PCM_\(escapar(nome))\" formatLabel=\"0001\" formatDefinition=\"PCM\">\n"
            x += "<audioChannelFormatIDRef>\(IDsADM.canal(tipo: tipo, idx))</audioChannelFormatIDRef>\n"
            x += "<audioTrackFormatIDRef>\(IDsADM.trilhaDeFormato(tipo: tipo, idx))</audioTrackFormatIDRef>\n</audioStreamFormat>\n"
        }
        for canal in 0..<PalcoAtmos.totalDeCanais {
            let (tipo, idx, _) = IDsADM.daTrilha(canal)
            let nome = canal < PalcoAtmos.canaisDoBed ? PalcoAtmos.bed[canal].nome : PalcoAtmos.nomesDosObjetos[canal - PalcoAtmos.canaisDoBed]
            x += "<audioTrackFormat audioTrackFormatID=\"\(IDsADM.trilhaDeFormato(tipo: tipo, idx))\" audioTrackFormatName=\"PCM_\(escapar(nome))\" formatLabel=\"0001\" formatDefinition=\"PCM\">\n"
            x += "<audioStreamFormatIDRef>\(IDsADM.fluxo(tipo: tipo, idx))</audioStreamFormatIDRef>\n</audioTrackFormat>\n"
        }
        for canal in 0..<PalcoAtmos.totalDeCanais {
            let (tipo, idx, pacote) = IDsADM.daTrilha(canal)
            x += "<audioTrackUID UID=\"\(IDsADM.trilha(canal + 1))\" sampleRate=\"\(PalcoAtmos.taxa)\" bitDepth=\"\(PalcoAtmos.bitsPorAmostra)\">\n"
            x += "<audioTrackFormatIDRef>\(IDsADM.trilhaDeFormato(tipo: tipo, idx))</audioTrackFormatIDRef>\n"
            x += "<audioPackFormatIDRef>\(IDsADM.pacote(tipo: tipo, pacote))</audioPackFormatIDRef>\n</audioTrackUID>\n"
        }
        x += "</audioFormatExtended>\n</format>\n</coreMetadata>\n</ebuCoreMain>\n"
        return x
    }

    /// O `chna`: 22 trilhas e 22 UIDs, cada registro com 40 bytes (o índice da trilha, de 1, o UID, o formato de trilha, o pacote e um zero).
    static func chna() -> Data {
        var d = Data()
        d.anexar(UInt16(PalcoAtmos.totalDeCanais))
        d.anexar(UInt16(PalcoAtmos.totalDeCanais))
        for canal in 0..<PalcoAtmos.totalDeCanais {
            let (tipo, idx, pacote) = IDsADM.daTrilha(canal)
            d.anexar(UInt16(canal + 1))
            d.append(contentsOf: Array(IDsADM.trilha(canal + 1).utf8))  // 12
            d.append(contentsOf: Array(IDsADM.trilhaDeFormato(tipo: tipo, idx).utf8))  // 14
            d.append(contentsOf: Array(IDsADM.pacote(tipo: tipo, pacote).utf8))  // 11
            d.append(0)
        }
        return d
    }

    /// O `bext` versão 1 (602 bytes): descrição vazia, `Originator` "RemixStudio", a data e a hora, `TimeReference` 0 e `Version` 1.
    static func bext(data: Date) -> Data {
        var d = Data()
        func texto(_ s: String, _ tamanho: Int) {
            var bytes = Array(s.utf8.prefix(tamanho))
            bytes += [UInt8](repeating: 0, count: tamanho - bytes.count)
            d.append(contentsOf: bytes)
        }
        let formato = DateFormatter()
        formato.locale = Locale(identifier: "en_US_POSIX")
        formato.timeZone = TimeZone(identifier: "UTC")
        formato.dateFormat = "yyyy-MM-dd"
        let dia = formato.string(from: data)
        formato.dateFormat = "HH:mm:ss"
        let hora = formato.string(from: data)
        texto("", 256)
        texto("RemixStudio", 32)
        texto("", 32)
        texto(dia, 10)
        texto(hora, 8)
        d.anexar(UInt32(0))
        d.anexar(UInt32(0))
        d.anexar(UInt16(1))
        d.append(contentsOf: [UInt8](repeating: 0, count: 64 + 190))  // UMID e o reservado
        return d
    }

    /// O `fmt ` PCM linear: 22 canais, 48 kHz, 24 bits.
    static func fmt() -> Data {
        var d = Data()
        let bloco = PalcoAtmos.totalDeCanais * PalcoAtmos.bitsPorAmostra / 8
        d.anexar(UInt16(1))
        d.anexar(UInt16(PalcoAtmos.totalDeCanais))
        d.anexar(UInt32(PalcoAtmos.taxa))
        d.anexar(UInt32(PalcoAtmos.taxa * bloco))
        d.anexar(UInt16(bloco))
        d.anexar(UInt16(PalcoAtmos.bitsPorAmostra))
        return d
    }
}

extension Data {
    /// Little-endian.
    mutating func anexar<T: FixedWidthInteger>(_ valor: T) {
        Swift.withUnsafeBytes(of: valor.littleEndian) { append(contentsOf: $0) }
    }
}
