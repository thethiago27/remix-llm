import Foundation

// Tarefa 48.3 (design de 10/12/2026, seções 3.3 e 6): o validador estrito do perfil Dolby Atmos Master ADM, que relê o arquivo gravado. Os
// chunks em ordem (`ds64`, `bext`, `fmt `, `data`, `axml`, `chna`), o PCM linear de 24 bits, 48 kHz e 22 canais, o `chna` 1:1 sem lacunas, o
// XML lido pelo `XMLDocument` (IDs hexadecimais a partir de 0x1000, os rótulos `RoomCentric*`/`RC_*` do bed, só coordenadas cartesianas nas
// faixas, `width == depth == height`, `diffuse` binário, `jumpPosition` 1 com a interpolação dentro do bloco, nenhum vão entre blocos, todos os
// objetos do começo ao fim do programa) e o áudio remedido: os canais do bed que devem ser silêncio, o LUFS no fold-down 5.1 e o true peak.

public struct RelatorioDoADMBWF: Sendable, Hashable {
    public var problemas: [String] = []
    public var quadros = 0
    public var lufsIntegrado51: Double?
    public var truePeakDBTP: Double?
    /// Os blocos de cada objeto, lidos do `axml` (em amostras de 48 kHz).
    public var blocos: [[BlocoDoObjeto]] = []
    public var ok: Bool { problemas.isEmpty }
}

public enum ValidadorADMBWF {
    /// `lufsAlvo` nulo não confere o loudness; com `ganhoLimitado`, o LUFS pode ficar abaixo do alvo (o teto de true peak ou o boost máximo
    /// seguraram o ganho), mas nunca acima da tolerância.
    public static func validar(_ url: URL, lufsAlvo: Double? = -18, toleranciaLU: Double = 0.5, tetoTruePeakDBTP: Double = -1.0,
                               ganhoLimitado: Bool = false) throws -> RelatorioDoADMBWF {
        var r = RelatorioDoADMBWF()
        let arquivo = try FileHandle(forReadingFrom: url)
        defer { try? arquivo.close() }
        let tamanho = try arquivo.seekToEnd()
        try arquivo.seek(toOffset: 0)
        func ler(_ n: Int) throws -> Data {
            guard let d = try arquivo.read(upToCount: n), d.count == n else { throw ErroDoExportadorAtmos.arquivo("arquivo truncado") }
            return d
        }
        let cabecalho = try ler(12)
        guard texto(cabecalho, 0, 4) == "RF64", texto(cabecalho, 8, 4) == "WAVE" else {
            r.problemas.append("o arquivo não começa com RF64 … WAVE")
            return r
        }
        if inteiro(cabecalho, 4, UInt32.self) != UInt32.max { r.problemas.append("o tamanho RIFF de 32 bits não é 0xFFFFFFFF") }

        // os chunks
        var ordem: [String] = []
        var conteudo: [String: Data] = [:]
        var inicioDoData: UInt64 = 0
        var tamanhoDoDataDs64: UInt64 = 0, quadrosDs64: UInt64 = 0, riffDs64: UInt64 = 0
        var posicao: UInt64 = 12
        while posicao + 8 <= tamanho {
            try arquivo.seek(toOffset: posicao)
            let h = try ler(8)
            let id = texto(h, 0, 4)
            var n = UInt64(inteiro(h, 4, UInt32.self))
            ordem.append(id)
            if id == "data" {
                if n == UInt64(UInt32.max) { n = tamanhoDoDataDs64 }
                inicioDoData = posicao + 8
            } else {
                guard posicao + 8 + n <= tamanho else {
                    r.problemas.append("o chunk \(id) passa do fim do arquivo")
                    break
                }
                let d = try ler(Int(n))
                conteudo[id] = d
                if id == "ds64", d.count >= 28 {
                    riffDs64 = inteiro(d, 0, UInt64.self)
                    tamanhoDoDataDs64 = inteiro(d, 8, UInt64.self)
                    quadrosDs64 = inteiro(d, 16, UInt64.self)
                }
            }
            posicao += 8 + n + (n % 2)
        }
        if ordem != ["ds64", "bext", "fmt ", "data", "axml", "chna"] { r.problemas.append("os chunks estão fora de ordem ou faltam: \(ordem)") }
        if riffDs64 != tamanho - 8 { r.problemas.append("o ds64 diz \(riffDs64) bytes de RIFF, e o arquivo tem \(tamanho - 8)") }
        if posicao != tamanho { r.problemas.append("sobram \(Int64(tamanho) - Int64(posicao)) bytes depois do último chunk") }

        // bext e fmt
        if let bext = conteudo["bext"] {
            if bext.count < 602 { r.problemas.append("o bext tem \(bext.count) bytes, e não 602") }
            if bext.count >= 348 {
                if texto(bext, 256, 32).trimmingCharacters(in: CharacterSet(charactersIn: "\0")) != "RemixStudio" {
                    r.problemas.append("o Originator do bext não é RemixStudio")
                }
                if inteiro(bext, 346, UInt16.self) != 1 { r.problemas.append("o bext não é da versão 1") }
                if inteiro(bext, 338, UInt32.self) != 0 || inteiro(bext, 342, UInt32.self) != 0 { r.problemas.append("o TimeReference do bext não é 0") }
            }
        }
        let canais = PalcoAtmos.totalDeCanais, bytesPorQuadro = canais * 3
        if let fmt = conteudo["fmt "] {
            let esperado: [(String, UInt64, UInt64)] = fmt.count >= 16 ? [
                ("wFormatTag", UInt64(inteiro(fmt, 0, UInt16.self)), 1), ("nChannels", UInt64(inteiro(fmt, 2, UInt16.self)), UInt64(canais)),
                ("nSamplesPerSec", UInt64(inteiro(fmt, 4, UInt32.self)), UInt64(PalcoAtmos.taxa)),
                ("nAvgBytesPerSec", UInt64(inteiro(fmt, 8, UInt32.self)), UInt64(PalcoAtmos.taxa * bytesPorQuadro)),
                ("nBlockAlign", UInt64(inteiro(fmt, 12, UInt16.self)), UInt64(bytesPorQuadro)), ("wBitsPerSample", UInt64(inteiro(fmt, 14, UInt16.self)), 24),
            ] : []
            if fmt.count != 16 { r.problemas.append("o fmt tem \(fmt.count) bytes, e não 16 (PCM linear)") }
            for (campo, valor, alvo) in esperado where valor != alvo { r.problemas.append("fmt.\(campo) é \(valor), e não \(alvo)") }
        }
        if tamanhoDoDataDs64 != quadrosDs64 * UInt64(bytesPorQuadro) {
            r.problemas.append("o data tem \(tamanhoDoDataDs64) bytes, e não \(quadrosDs64) quadros × \(bytesPorQuadro)")
        }
        r.quadros = Int(quadrosDs64)
        let fim = TempoADM.unidades(amostra: r.quadros)

        // chna
        var trilhasDoChna: [(uid: String, trilha: String, pacote: String)] = []
        if let chna = conteudo["chna"] {
            if chna.count != 4 + 40 * canais { r.problemas.append("o chna tem \(chna.count) bytes, e não \(4 + 40 * canais)") }
            if chna.count >= 4 {
                if inteiro(chna, 0, UInt16.self) != UInt16(canais) || inteiro(chna, 2, UInt16.self) != UInt16(canais) {
                    r.problemas.append("o chna não diz 22 trilhas e 22 UIDs")
                }
                var k = 4
                while k + 40 <= chna.count {
                    let indice = Int(inteiro(chna, k, UInt16.self))
                    if indice != trilhasDoChna.count + 1 { r.problemas.append("a entrada \(trilhasDoChna.count + 1) do chna aponta a trilha \(indice)") }
                    if chna[chna.startIndex + k + 39] != 0 { r.problemas.append("o byte de preenchimento da entrada \(indice) do chna não é zero") }
                    trilhasDoChna.append((texto(chna, k + 2, 12), texto(chna, k + 14, 14), texto(chna, k + 28, 11)))
                    k += 40
                }
                for (i, t) in trilhasDoChna.enumerated() where t.uid != IDsADM.trilha(i + 1) {
                    r.problemas.append("a trilha \(i + 1) do chna tem o UID \(t.uid), e não \(IDsADM.trilha(i + 1))")
                }
            }
        }

        // axml
        if let axml = conteudo["axml"] {
            validarXML(axml, fim: fim, chna: trilhasDoChna, relatorio: &r)
        }

        // o áudio
        guard r.quadros > 0, inicioDoData > 0, r.blocos.count == PalcoAtmos.totalDeObjetos else { return r }
        let medicao = MedicaoDoPalco(blocos: r.blocos, total: r.quadros, ignorar: [Bool](repeating: false, count: PalcoAtmos.totalDeObjetos))
        try arquivo.seek(toOffset: inicioDoData)
        let bloco = 32_768
        var canaisLidos = [[Double]](repeating: [Double](repeating: 0, count: bloco), count: canais)
        var naoNulos = [Int](repeating: 0, count: canais)
        var feito = 0
        while feito < r.quadros {
            let m = min(bloco, r.quadros - feito)
            let d = try ler(m * bytesPorQuadro)
            d.withUnsafeBytes { cru in
                let b = cru.bindMemory(to: UInt8.self)
                for i in 0..<m {
                    for c in 0..<canais {
                        let k = 3 * (i * canais + c)
                        let u = UInt32(b[k]) | UInt32(b[k + 1]) << 8 | UInt32(b[k + 2]) << 16
                        let v = Int32(bitPattern: u << 8) >> 8
                        if v != 0 { naoNulos[c] += 1 }
                        canaisLidos[c][i] = Double(v) / 8_388_608
                    }
                }
            }
            medicao.adicionar(canaisLidos, m)
            feito += m
        }
        for c in 4..<PalcoAtmos.canaisDoBed where naoNulos[c] > 0 {
            r.problemas.append("o canal \(c + 1) do bed (\(PalcoAtmos.bed[c].rotulo)) devia ser silêncio e tem \(naoNulos[c]) amostras não nulas")
        }
        let medida = medicao.finalizar()
        r.lufsIntegrado51 = medida.lufs
        r.truePeakDBTP = medida.truePeak > 0 ? 20 * log10(medida.truePeak) : nil
        if let tp = r.truePeakDBTP, tp > tetoTruePeakDBTP + 1e-9 {
            r.problemas.append("o true peak é \(tp) dBTP, acima do teto de \(tetoTruePeakDBTP)")
        }
        if let alvo = lufsAlvo {
            if let lufs = medida.lufs {
                let acima = lufs - alvo > toleranciaLU, abaixo = alvo - lufs > toleranciaLU
                if acima || (abaixo && !ganhoLimitado) { r.problemas.append("o loudness é \(lufs) LUFS no 5.1, fora de \(alvo) ± \(toleranciaLU)") }
            } else if !ganhoLimitado {
                r.problemas.append("o master está em silêncio")
            }
        }
        return r
    }

    // MARK: O XML

    private static func validarXML(_ dados: Data, fim: Int, chna: [(uid: String, trilha: String, pacote: String)], relatorio r: inout RelatorioDoADMBWF) {
        let documento: XMLDocument
        do { documento = try XMLDocument(data: dados, options: []) } catch {
            r.problemas.append("o axml não é XML válido: \(error.localizedDescription)")
            return
        }
        guard let raiz = documento.rootElement(), raiz.localName == "ebuCoreMain" else {
            r.problemas.append("o axml não começa por ebuCoreMain")
            return
        }
        func todos(_ nome: String) -> [XMLElement] { ((try? raiz.nodes(forXPath: "//*[local-name()='\(nome)']")) ?? []).compactMap { $0 as? XMLElement } }
        func filhos(_ e: XMLElement, _ nome: String) -> [XMLElement] { e.children?.compactMap { $0 as? XMLElement }.filter { $0.localName == nome } ?? [] }
        func atributo(_ e: XMLElement, _ nome: String) -> String? { e.attribute(forName: nome)?.stringValue }
        func refs(_ e: XMLElement, _ nome: String) -> [String] { filhos(e, nome).compactMap(\.stringValue) }

        let padroes: [(String, String, Int?)] = [
            ("AO_", "^AO_[0-9A-F]{4}$", 0), ("AP_", "^AP_[0-9A-F]{8}$", 4), ("AC_", "^AC_[0-9A-F]{8}$", 4), ("AB_", "^AB_[0-9A-F]{8}_[0-9A-F]{8}$", 4),
            ("AS_", "^AS_[0-9A-F]{8}$", 4), ("AT_", "^AT_[0-9A-F]{8}_[0-9A-F]{2}$", 4), ("ATU_", "^ATU_[0-9A-F]{8}$", nil),
        ]
        func conferirID(_ id: String?) {
            guard let id else { return r.problemas.append("um elemento do ADM está sem ID") }
            guard let padrao = padroes.first(where: { id.hasPrefix($0.0) }) else { return }
            if id.range(of: padrao.1, options: .regularExpression) == nil {
                r.problemas.append("o ID \(id) não é hexadecimal maiúsculo no formato \(padrao.1)")
            } else if let inicio = padrao.2 {
                let corpo = id.dropFirst(padrao.0.count)
                let indice = Int(corpo.dropFirst(inicio).prefix(4), radix: 16) ?? 0
                if indice < 0x1000 { r.problemas.append("o ID \(id) não é customizado (o índice \(String(indice, radix: 16)) fica abaixo de 0x1000)") }
            }
        }
        let zero = TempoADM.texto(0), duracao = TempoADM.texto(fim)

        // programa, conteúdo e objetos
        let programas = todos("audioProgramme")
        if programas.count != 1 { r.problemas.append("o axml tem \(programas.count) audioProgramme, e não 1") }
        for p in programas {
            if atributo(p, "start") != zero { r.problemas.append("o audioProgramme não começa em \(zero)") }
            if atributo(p, "end") != duracao { r.problemas.append("o audioProgramme termina em \(atributo(p, "end") ?? "?"), e não em \(duracao)") }
        }
        let objetos = todos("audioObject")
        let idsDosObjetos = objetos.compactMap { atributo($0, "audioObjectID") }
        if idsDosObjetos != (0...PalcoAtmos.totalDeObjetos).map({ IDsADM.objeto(IDsADM.primeiroIndice + $0) }) {
            r.problemas.append("os audioObject são \(idsDosObjetos), e não AO_1001…AO_100D")
        }
        let conteudos = todos("audioContent")
        if conteudos.count != 1 || conteudos.first.map({ refs($0, "audioObjectIDRef") }) != idsDosObjetos {
            r.problemas.append("o audioContent não referencia os 13 objetos")
        }
        for o in objetos {
            conferirID(atributo(o, "audioObjectID"))
            if atributo(o, "start") != zero || atributo(o, "duration") != duracao {
                r.problemas.append("o objeto \(atributo(o, "audioObjectID") ?? "?") não cobre o programa inteiro (start \(atributo(o, "start") ?? "?"), duration \(atributo(o, "duration") ?? "?"))")
            }
        }
        if !todos("importance").isEmpty || objetos.contains(where: { atributo($0, "importance") != nil }) { r.problemas.append("o axml tem importance") }

        // os pacotes e os canais
        let pacotes = todos("audioPackFormat")
        for p in pacotes { conferirID(atributo(p, "audioPackFormatID")) }
        let canaisFormato = todos("audioChannelFormat")
        let bed = canaisFormato.filter { atributo($0, "typeDefinition") == "DirectSpeakers" }
        let objetosFormato = canaisFormato.filter { atributo($0, "typeDefinition") == "Objects" }
        if bed.map({ atributo($0, "audioChannelFormatName") ?? "" }) != PalcoAtmos.bed.map(\.nome) {
            r.problemas.append("os canais do bed não são os RoomCentric* do 7.1.2 na ordem")
        }
        if objetosFormato.count != PalcoAtmos.totalDeObjetos { r.problemas.append("o axml tem \(objetosFormato.count) canais de objeto, e não 12") }
        if canaisFormato.contains(where: { !["DirectSpeakers", "Objects"].contains(atributo($0, "typeDefinition") ?? "") }) {
            r.problemas.append("há um audioChannelFormat que não é DirectSpeakers nem Objects")
        }
        for (c, canal) in bed.enumerated() where c < PalcoAtmos.bed.count {
            conferirID(atributo(canal, "audioChannelFormatID"))
            if atributo(canal, "typeLabel") != "0001" { r.problemas.append("o canal \(PalcoAtmos.bed[c].nome) não tem typeLabel 0001") }
            let blocos = filhos(canal, "audioBlockFormat")
            if blocos.count != 1 { r.problemas.append("o canal \(PalcoAtmos.bed[c].nome) tem \(blocos.count) blocos, e não 1") }
            for b in blocos {
                conferirID(atributo(b, "audioBlockFormatID"))
                if filhos(b, "speakerLabel").first?.stringValue != PalcoAtmos.bed[c].rotulo {
                    r.problemas.append("o canal \(PalcoAtmos.bed[c].nome) não tem o speakerLabel \(PalcoAtmos.bed[c].rotulo)")
                }
                if atributo(b, "rtime") != zero || atributo(b, "duration") != duracao {
                    r.problemas.append("o bloco do canal \(PalcoAtmos.bed[c].nome) não cobre o programa inteiro")
                }
                conferirPosicao(b, objeto: false, rotulo: PalcoAtmos.bed[c].nome, relatorio: &r)
            }
        }
        var blocosDosObjetos: [[BlocoDoObjeto]] = []
        for canal in objetosFormato {
            let nome = atributo(canal, "audioChannelFormatName") ?? "?"
            conferirID(atributo(canal, "audioChannelFormatID"))
            if atributo(canal, "typeLabel") != "0003" { r.problemas.append("o canal \(nome) não tem typeLabel 0003") }
            var lista: [BlocoDoObjeto] = []
            var esperado = 0
            for (k, b) in filhos(canal, "audioBlockFormat").enumerated() {
                conferirID(atributo(b, "audioBlockFormatID"))
                guard let rtime = atributo(b, "rtime").flatMap(TempoADM.ler), let dur = atributo(b, "duration").flatMap(TempoADM.ler) else {
                    r.problemas.append("um bloco de \(nome) tem rtime ou duration fora do formato HH:MM:SS.fffff")
                    continue
                }
                if rtime != esperado { r.problemas.append("o bloco \(k + 1) de \(nome) começa em \(TempoADM.texto(rtime)), e não em \(TempoADM.texto(esperado)) (vão ou sobreposição)") }
                if dur <= 0 { r.problemas.append("o bloco \(k + 1) de \(nome) tem duração nula") }
                esperado = rtime + dur
                let p = conferirPosicao(b, objeto: true, rotulo: "\(nome), bloco \(k + 1)", relatorio: &r)
                var interpolacao = 0
                let saltos = filhos(b, "jumpPosition")
                if saltos.count != 1 || saltos.first?.stringValue != "1" {
                    r.problemas.append("o bloco \(k + 1) de \(nome) não tem jumpPosition 1")
                } else if let il = atributo(saltos[0], "interpolationLength").flatMap(TempoADM.lerSegundos) {
                    if il > dur { r.problemas.append("a interpolação do bloco \(k + 1) de \(nome) passa da duração dele") }
                    if k == 0 && il != 0 { r.problemas.append("o primeiro bloco de \(nome) não salta direto (interpolationLength ≠ 0)") }
                    interpolacao = il
                } else {
                    r.problemas.append("o interpolationLength do bloco \(k + 1) de \(nome) está fora do formato S.fffff")
                }
                func amostra(_ u: Int) -> Int { Int((Double(u) * Double(PalcoAtmos.taxa) / Double(TempoADM.unidadesPorSegundo)).rounded()) }
                lista.append(BlocoDoObjeto(inicio: amostra(rtime), fim: amostra(rtime + dur), posicao: p, interpolacao: amostra(interpolacao)))
            }
            if esperado != fim { r.problemas.append("os blocos de \(nome) terminam em \(TempoADM.texto(esperado)), e não em \(duracao)") }
            blocosDosObjetos.append(lista)
        }
        r.blocos = blocosDosObjetos

        // fluxos, formatos de trilha e trilhas: 1:1 com o chna
        for f in todos("audioStreamFormat") { conferirID(atributo(f, "audioStreamFormatID")) }
        for f in todos("audioTrackFormat") { conferirID(atributo(f, "audioTrackFormatID")) }
        let trilhas = todos("audioTrackUID")
        if trilhas.count != PalcoAtmos.totalDeCanais { r.problemas.append("o axml tem \(trilhas.count) audioTrackUID, e não 22") }
        let idsDePacote = Set(pacotes.compactMap { atributo($0, "audioPackFormatID") })
        let idsDeTrilha = Set(todos("audioTrackFormat").compactMap { atributo($0, "audioTrackFormatID") })
        for (i, t) in trilhas.enumerated() {
            let uid = atributo(t, "UID") ?? "?"
            conferirID(uid)
            if atributo(t, "sampleRate") != "\(PalcoAtmos.taxa)" || atributo(t, "bitDepth") != "\(PalcoAtmos.bitsPorAmostra)" {
                r.problemas.append("a trilha \(uid) não diz 48000 Hz e 24 bits")
            }
            let trilha = refs(t, "audioTrackFormatIDRef").first ?? "", pacote = refs(t, "audioPackFormatIDRef").first ?? ""
            if !idsDeTrilha.contains(trilha) || !idsDePacote.contains(pacote) { r.problemas.append("a trilha \(uid) aponta um formato ou pacote que não existe") }
            if i < chna.count, chna[i].uid != uid || chna[i].trilha != trilha || chna[i].pacote != pacote {
                r.problemas.append("a trilha \(i + 1) do chna (\(chna[i])) não bate com o axml (\(uid), \(trilha), \(pacote))")
            }
        }
        let referenciadas = objetos.flatMap { refs($0, "audioTrackUIDRef") }
        if referenciadas.sorted() != trilhas.compactMap({ atributo($0, "UID") }).sorted() {
            r.problemas.append("as trilhas referenciadas pelos objetos não são as 22 do axml, uma vez cada")
        }
    }

    /// Confere o bloco (só cartesianas, nas faixas; nos objetos, o tamanho cúbico e o diffuse) e devolve a posição.
    @discardableResult
    private static func conferirPosicao(_ b: XMLElement, objeto: Bool, rotulo: String, relatorio r: inout RelatorioDoADMBWF) -> PosicaoNoPalco {
        func filhos(_ nome: String) -> [XMLElement] { b.children?.compactMap { $0 as? XMLElement }.filter { $0.localName == nome } ?? [] }
        if filhos("cartesian").first?.stringValue != "1" { r.problemas.append("\(rotulo): sem <cartesian>1</cartesian>") }
        var coordenadas: [String: Double] = [:]
        for p in filhos("position") {
            let eixo = p.attribute(forName: "coordinate")?.stringValue ?? "?"
            guard ["X", "Y", "Z"].contains(eixo) else {
                r.problemas.append("\(rotulo): coordenada \(eixo) (só X, Y e Z cartesianas)")
                continue
            }
            coordenadas[eixo] = Double(p.stringValue ?? "")
        }
        guard let x = coordenadas["X"], let y = coordenadas["Y"], let z = coordenadas["Z"] else {
            r.problemas.append("\(rotulo): falta X, Y ou Z")
            return PosicaoNoPalco(x: 0, y: 0, z: 0)
        }
        if !(-1...1).contains(x) || !(-1...1).contains(y) || !(0...1).contains(z) { r.problemas.append("\(rotulo): posição (\(x), \(y), \(z)) fora das faixas") }
        guard objeto else { return PosicaoNoPalco(x: x, y: y, z: z) }
        let medidas = ["width", "depth", "height"].map { filhos($0).first?.stringValue.flatMap(Double.init) }
        if medidas.contains(where: { $0 == nil }) || Set(medidas.compactMap { $0 }).count != 1 {
            r.problemas.append("\(rotulo): width, depth e height não são iguais")
        }
        let tamanho = medidas.first.flatMap { $0 } ?? 0
        if !(0...1).contains(tamanho) { r.problemas.append("\(rotulo): tamanho \(tamanho) fora de [0, 1]") }
        if !["0", "1"].contains(filhos("diffuse").first?.stringValue ?? "") { r.problemas.append("\(rotulo): diffuse não é 0 nem 1") }
        return PosicaoNoPalco(x: x, y: y, z: z, tamanho: tamanho)
    }

    // MARK: Bytes

    private static func texto(_ d: Data, _ de: Int, _ n: Int) -> String {
        String(decoding: d[(d.startIndex + de)..<(d.startIndex + de + n)], as: UTF8.self)
    }

    private static func inteiro<T: FixedWidthInteger>(_ d: Data, _ de: Int, _ tipo: T.Type) -> T {
        var valor: T = 0
        for i in 0..<MemoryLayout<T>.size { valor |= T(d[d.startIndex + de + i]) << (8 * i) }
        return valor
    }
}
