import Foundation

// A validação do plano. Opera sobre o JSON cru (do LLM ou de um arquivo editado à mão), nunca sobre o `Plano` decodificado, para que um
// plano malformado vire uma lista de erros legíveis em vez de uma exceção. É total (nenhum JSON a derruba), não tem efeitos colaterais, e as
// mensagens embutem a forma literal dos valores (`(recebi 'oito')`, `None`, `True`, `8.0`) e os formatos `:.1f`, `:.0f` e `:.0%`.

public struct ResultadoValidacao: Sendable, Equatable {
    public var erros: [String] = []
    public var avisos: [String] = []
    public var ok: Bool { erros.isEmpty }
    public init(erros: [String] = [], avisos: [String] = []) {
        self.erros = erros
        self.avisos = avisos
    }
}

/// Os limites e as listas da validação.
public enum LimitesDoPlano {
    public static let modosDeVocal = ["normal", "loop", "stutter", "nenhum"]
    public static let efeitos = ["filtro_abrindo", "filtro_fechando", "riser", "virada", "pausa_antes_do_drop", "reverb_no_vocal", "sirene", "rolo_de_caixa", "impacto"]
    public static let timbresDoBaixo = ["sintetizado", "808", "slap"]
    public static let instrumentos = ["supersaw", "pluck", "piano", "orgao"]
    public static let papeis = ["acordes", "arpejo", "melodia"]
    public static let voicings = ["triade", "5", "7"]
    public static let kits = ["house", "funk"]
    public static let kitsDaPaleta2 = ["rock"]
    public static let faixaDoVolume = (minimo: 0.2, maximo: 1.5)
    /// Além disso o vocal esticado soa artificial.
    public static let razaoDoBPM = (minimo: 0.8, maximo: 1.25)
    public static let razaoConfortavelDoBPM = (minimo: 0.9, maximo: 1.12)
    public static let maximoDeCompassos = 160
    public static let transposicaoMaxima = 3
    public static let stemsDeHarmonia: Set<String> = ["harmonia", "other", "instrumental"]

    /// A paleta 2 (`F-PALETA-2`, tarefa 46.8): os valores novos de cada enum, que só valem com a flag (D23). As listas de cima ficam como estão,
    /// e as mensagens de sempre também; com a flag, a validação, o schema e a partitura somam estas a elas.
    public static let flagDaPaleta2: FlagDoMotor.ID = "F-PALETA-2"
    public static let flagDosSons: FlagDoMotor.ID = "F-SONS-DO-CATALOGO"
    public static let instrumentosDaPaleta2 = ["pad", "stab", "lead", "acid", "sino", "guitarra"]
    public static let timbresDoBaixoDaPaleta2 = ["reese", "baixo_eletrico"]
    public static let efeitosDaPaleta2 = ["downlifter", "prato_reverso", "parada_de_fita", "eco_no_vocal", "gate_ritmico"]

    public static func kitsDisponiveis(flags: Set<FlagDoMotor.ID>) -> [String] {
        flags.contains(flagDaPaleta2) ? kits + kitsDaPaleta2 : kits
    }
    public static func instrumentos(flags: Set<FlagDoMotor.ID>) -> [String] {
        flags.contains(flagDaPaleta2) ? instrumentos + instrumentosDaPaleta2 : instrumentos
    }
    public static func timbresDoBaixo(flags: Set<FlagDoMotor.ID>) -> [String] {
        flags.contains(flagDaPaleta2) ? timbresDoBaixo + timbresDoBaixoDaPaleta2 : timbresDoBaixo
    }
    public static func efeitos(flags: Set<FlagDoMotor.ID>) -> [String] { flags.contains(flagDaPaleta2) ? efeitos + efeitosDaPaleta2 : efeitos }
}

/// Contexto opcional do Catálogo de Sons usado por `validarPlano` quando `F-SONS-DO-CATALOGO` está ligada (Requisitos 10.4–10.8, 13.5).
public struct ContextoDeValidacaoDeSons: Sendable {
    public let retrato: RetratoDoCatalogo
    public let trava: TravaDeSons?

    public init(retrato: RetratoDoCatalogo, trava: TravaDeSons? = nil) {
        self.retrato = retrato
        self.trava = trava
    }
}

/// `flags` são as do job: só com a `F-PALETA-2` os valores da paleta 2 valem (tarefa 46.8). Sem flags, a validação de sempre, que os recusa com
/// uma mensagem que diz a flag.
public func validarPlano(_ dados: JSONValor, analise: Analise, stems: Set<String>?, flags: Set<FlagDoMotor.ID> = [],
                         sons: ContextoDeValidacaoDeSons? = nil) -> ResultadoValidacao {
    validarPlano(dados, analise: analise, stems: stems, camposDoFormato2: CampoDoFormato2.catalogo, flags: flags, sons: sons)
}

/// O mesmo, com os campos do formato 2 dados (os testes usam um catálogo sintético, porque o de verdade nasce vazio).
func validarPlano(_ dados: JSONValor, analise: Analise, stems: Set<String>?, camposDoFormato2: [CampoDoFormato2],
                  flags: Set<FlagDoMotor.ID> = [], sons: ContextoDeValidacaoDeSons? = nil) -> ResultadoValidacao {
    var v = Validador(analise: analise, stems: stems, camposDoFormato2: camposDoFormato2, flags: flags, sons: sons)
    v.validar(dados)
    return v.resultado
}

private struct Validador {
    let analise: Analise
    let stems: Set<String>?
    /// Formato 2 (tarefa 33.5, padrão desde a R9): um plano sem `formato` já é do formato 2, e os planos de antes, sem nenhum destes campos,
    /// validam como antes.
    let camposDoFormato2: [CampoDoFormato2]
    /// A `F-PALETA-2` está entre as flags do job (tarefa 46.8)
    let paleta2: Bool
    let sonsAtivo: Bool
    let sons: ContextoDeValidacaoDeSons?
    var resultado = ResultadoValidacao()

    init(analise: Analise, stems: Set<String>?, camposDoFormato2: [CampoDoFormato2], flags: Set<FlagDoMotor.ID>,
         sons: ContextoDeValidacaoDeSons? = nil) {
        self.analise = analise
        self.stems = stems
        self.camposDoFormato2 = camposDoFormato2
        paleta2 = flags.contains(LimitesDoPlano.flagDaPaleta2)
        sonsAtivo = flags.contains(LimitesDoPlano.flagDosSons)
        self.sons = sons
    }

    /// O valor é da paleta 2 e a flag não está ligada: a mensagem diz a flag, em vez da lista de sempre.
    func semAFlag(_ valor: JSONValor?, _ daPaleta2: [String]) -> String? {
        guard !paleta2, case .texto(let t)? = valor, daPaleta2.contains(t) else { return nil }
        return t
    }

    mutating func erro(_ mensagem: String) { resultado.erros.append(mensagem) }
    mutating func aviso(_ mensagem: String) { resultado.avisos.append(mensagem) }

    // MARK: Plano

    mutating func validar(_ dados: JSONValor) {
        guard case .objeto(let plano) = dados else {
            erro("O plano precisa ser um objeto JSON.")
            return
        }
        if let formato = plano["formato"], formato != .inteiro(2) {
            erro("formato deve ser o inteiro 2 (recebi \(reprDoValor(formato))); sem 'formato', o plano já é do formato 2.")
        }
        validarBPM(plano["bpm"])

        let kit = plano["kit"] ?? .texto("house")
        if let valor = semAFlag(kit, LimitesDoPlano.kitsDaPaleta2) {
            erro("kit '\(valor)' só vale com a flag \(LimitesDoPlano.flagDaPaleta2).")
        } else {
            let kits = paleta2 ? LimitesDoPlano.kits + LimitesDoPlano.kitsDaPaleta2 : LimitesDoPlano.kits
            if !Self.pertence(kit, kits) { erro("kit deve ser um de \(kits.joined(separator: ", ")).") }
        }
        if let tom = plano["tom"], tom != .nulo {
            var valido = false
            if case .objeto(let t) = tom, classeDaNota(t["tonica"]) != nil, Self.pertence(t["modo"], ["maior", "menor"]) { valido = true }
            if !valido { erro(#"tom deve ser {"tonica": "Dó" | "Dó#" | "Réb" | ..., "modo": "maior" | "menor"}."#) }
        }
        let swing = plano["swing"] ?? .real(0)
        if !(swing.ehNumeroFinito && Self.dentro(swing, 0, 0.4)) { erro("swing deve ser um número entre 0 (reto) e 0.4.") }

        let transpor = plano["transpor_semitons"] ?? .inteiro(0)
        if !Self.inteiroEntre(transpor, -LimitesDoPlano.transposicaoMaxima, LimitesDoPlano.transposicaoMaxima) {
            erro("transpor_semitons deve ser inteiro entre -\(LimitesDoPlano.transposicaoMaxima) e \(LimitesDoPlano.transposicaoMaxima).")
        }
        // os campos do formato 2 da raiz (47.9), como os das seções: nulo é como ausente, e valem sem a flag, que o motor ignora com o aviso
        for campo in camposDoFormato2 where campo.nivel == .raiz {
            guard let valor = plano[campo.nome], valor != .nulo else { continue }
            for mensagem in campo.validar(valor, plano, "") { erro(mensagem) }
        }
        // o condicionamento espacial do master Atmos (48.2): campo nativo, sem flag; nulo é como ausente
        for mensagem in Self.errosDoEspacial(plano["espacial"]) { erro(mensagem) }

        guard case .lista(let secoes)? = plano["secoes"], !secoes.isEmpty else {
            erro("O plano precisa de uma lista 'secoes' não vazia.")
            return
        }
        var total = 0
        for (i, secao) in secoes.enumerated() { total += validarSecao(i + 1, secao) }
        if sonsAtivo, let sons {
            validarSonsComRetrato(plano: plano, secoes: secoes, sons: sons)
        }
        if total > LimitesDoPlano.maximoDeCompassos { erro("O remix tem \(total) compassos; o máximo é \(LimitesDoPlano.maximoDeCompassos).") }
        let algumaUsaVocal = secoes.contains { s in
            guard case .objeto(let o) = s else { return false }
            return (o["vocal"] ?? .texto("nenhum")) != .texto("nenhum")
        }
        if !algumaUsaVocal { aviso("Nenhuma seção usa o vocal original; o remix não vai lembrar a música.") }
    }

    mutating func validarBPM(_ bpm: JSONValor?) {
        guard let bpm, bpm.ehNumeroFinito, let valor = bpm.comoNumero else {
            erro("bpm precisa ser um número.")
            return
        }
        let original = analise.bpm
        let minimo = original * LimitesDoPlano.razaoDoBPM.minimo, maximo = original * LimitesDoPlano.razaoDoBPM.maximo
        if !(minimo <= valor && valor <= maximo) {
            erro("bpm \(bpm.textoDoValor) está longe demais do original (\(formatarComCasas(original, casas: 1))); use entre \(formatarComCasas(minimo, casas: 0)) e \(formatarComCasas(maximo, casas: 0)).")
        } else {
            let razao = valor / original
            if !(LimitesDoPlano.razaoConfortavelDoBPM.minimo <= razao && razao <= LimitesDoPlano.razaoConfortavelDoBPM.maximo) {
                aviso("Esticar de \(formatarComCasas(original, casas: 1)) para \(bpm.textoDoValor) BPM pode deixar o vocal com artefatos.")
            }
        }
    }

    // MARK: Seção

    /// Devolve os compassos da seção (0 se o campo for inválido), para o total.
    mutating func validarSecao(_ i: Int, _ item: JSONValor) -> Int {
        var prefixo = "Seção \(i)"
        guard case .objeto(let s) = item else {
            erro("\(prefixo) precisa ser um objeto.")
            return 0
        }
        if case .texto(let nome)? = s["nome"], !nome.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            prefixo = "Seção \(i) (\(nome))"
        } else {
            erro("\(prefixo): 'nome' deve ser uma string não vazia.")
            prefixo = "Seção \(i) (sem nome)"
        }

        var compassos = 0
        let bruto = s["compassos"]
        if case .inteiro(let c)? = bruto, (4...32).contains(c), c % 4 == 0 {
            compassos = Int(c)
        } else {
            erro("\(prefixo): 'compassos' deve ser múltiplo de 4 entre 4 e 32 (recebi \(bruto.map(reprDoValor) ?? "None")).")
        }

        let vocal = s["vocal"] ?? .texto("nenhum")
        if !Self.pertence(vocal, LimitesDoPlano.modosDeVocal) {
            erro("\(prefixo): vocal '\(vocal.textoDoValor)' inválido; use um de \(LimitesDoPlano.modosDeVocal.joined(separator: ", ")).")
        }
        let vocalPresente = vocal != .texto("nenhum")

        let usaBateriaOriginal = s["bateria_original"]?.ehVerdadeiro ?? false
        let usaHarmoniaOriginal = s["harmonia_original"]?.ehVerdadeiro ?? false
        if let stems {
            if usaBateriaOriginal && !stems.contains("drums") {
                erro("\(prefixo): usa bateria_original, mas não há drums.wav disponível (o separador UVR não separa bateria).")
            }
            if usaHarmoniaOriginal && LimitesDoPlano.stemsDeHarmonia.isDisjoint(with: stems) {
                erro("\(prefixo): usa harmonia_original, mas não há other.wav, harmonia.wav nem instrumental.wav disponível.")
            }
        }

        let fonteBruta = s["fonte"].flatMap { $0.ehVerdadeiro ? $0 : nil }  // `s.get("fonte") or ""`
        var fonte: Secao?
        if case .texto(let id)? = fonteBruta { fonte = analise.secao(id) }
        let precisaFonte = vocalPresente || usaBateriaOriginal || usaHarmoniaOriginal
        if let fonteBruta, fonte == nil {
            erro("\(prefixo): fonte '\(fonteBruta.textoDoValor)' não existe; as seções da original são \(analise.secoes.map(\.id).joined(separator: ", ")).")
        } else if precisaFonte && fonte == nil {
            erro("\(prefixo): usa vocal, bateria ou harmonia da original, então precisa de uma 'fonte'.")
        } else if let fonte, vocalPresente, fonte.vocal < 0.3 {
            aviso("\(prefixo): a fonte \(fonte.id) quase não tem vocal (\(formatarPercentual(fonte.vocal)) dos compassos).")
        }

        if vocal == .texto("loop") {
            let loop = s["loop_compassos"] ?? .inteiro(2)
            var cabe = false
            if case .inteiro(let l) = loop, [1, 2, 4].contains(l) { cabe = fonte == nil || l <= Int64(fonte!.compassos) }
            if !cabe { erro("\(prefixo): loop_compassos deve ser 1, 2 ou 4 e caber na fonte.") }
        }

        for nome in ["kick", "clap", "hat", "perc"] { validarPadrao(prefixo, nome, s[nome] ?? .texto("")) }

        // baixo
        var temBaixo = false
        let baixoBruto = s["baixo"] ?? .nulo
        let baixo: ObjetoJSON? = if case .objeto(let o) = baixoBruto { o } else if baixoBruto == .nulo { ObjetoJSON() } else { nil }
        if let baixo {
            validarPadrao(prefixo, "baixo.padrao", baixo["padrao"] ?? .texto(""))
            if baixo["seguir_original"]?.ehVerdadeiro == true && fonte == nil {
                erro("\(prefixo): baixo.seguir_original precisa de uma 'fonte' para saber quais compassos seguir.")
            }
            let timbres = paleta2 ? LimitesDoPlano.timbresDoBaixo + LimitesDoPlano.timbresDoBaixoDaPaleta2 : LimitesDoPlano.timbresDoBaixo
            if let valor = semAFlag(baixo["timbre"], LimitesDoPlano.timbresDoBaixoDaPaleta2) {
                erro("\(prefixo): baixo.timbre '\(valor)' só vale com a flag \(LimitesDoPlano.flagDaPaleta2).")
            } else if !Self.pertence(baixo["timbre"] ?? .texto("sintetizado"), timbres) {
                erro("\(prefixo): baixo.timbre deve ser um de \(timbres.joined(separator: ", ")).")
            }
            validarVolume(prefixo, "baixo.volume", baixo["volume"] ?? .real(1))
            if !Self.listaDeInteiros(baixo["graus"] ?? .lista([.inteiro(1)]), tamanho: 1...8, valores: 1...7) {
                erro("\(prefixo): baixo.graus deve ser uma lista de 1 a 8 inteiros entre 1 e 7.")
            }
            temBaixo = baixo["padrao"]?.ehVerdadeiro ?? false
        } else {
            erro("\(prefixo): 'baixo' deve ser um objeto com 'padrao' e 'graus'.")
        }

        // chops
        var temChops = false
        if let chopsBruto = s["chops"], chopsBruto != .nulo {
            if case .objeto(let chops) = chopsBruto {
                let padraoDoChop = chops["padrao"] ?? .texto("")
                validarPadrao(prefixo, "chops.padrao", padraoDoChop)
                validarVolume(prefixo, "chops.volume", chops["volume"] ?? .real(1))
                if case .texto(let t) = padraoDoChop { temChops = !t.isEmpty }
                if !Self.listaDeInteiros(chops["graus"] ?? .lista([.inteiro(1)]), tamanho: 1...32, valores: 1...14) {
                    erro("\(prefixo): chops.graus deve ser uma lista de 1 a 32 inteiros entre 1 e 14.")
                }
                // `chops.get("fonte") or (fonte_id if isinstance(fonte_id, str) else "")`
                var idDaFonteDoChop: JSONValor? = chops["fonte"].flatMap { $0.ehVerdadeiro ? $0 : nil }
                if idDaFonteDoChop == nil, case .texto? = fonteBruta { idDaFonteDoChop = fonteBruta }
                var fonteDoChop: Secao?
                if case .texto(let id)? = idDaFonteDoChop { fonteDoChop = analise.secao(id) }
                if let fonteDoChop {
                    if temChops && fonteDoChop.vocal < 0.3 {
                        aviso("\(prefixo): a fonte \(fonteDoChop.id) dos chops quase não tem vocal (\(formatarPercentual(fonteDoChop.vocal)) dos compassos).")
                    }
                } else {
                    erro("\(prefixo): chops precisam de uma seção com vocal para tirar as sílabas ('fonte').")
                }
            } else {
                erro("\(prefixo): 'chops' deve ser um objeto com 'padrao' e 'graus'.")
            }
        }

        // sintes
        var sintes: [JSONValor] = []
        if case .lista(let l) = s["sintes"] ?? .lista([]) { sintes = l } else { erro("\(prefixo): 'sintes' deve ser uma lista de camadas.") }
        for (j, camada) in sintes.enumerated() { validarSinte("\(prefixo), sinte \(j + 1)", camada, fonte: fonte) }

        // fx
        var fxValido: [JSONValor] = []
        let efeitos = paleta2 ? LimitesDoPlano.efeitos + LimitesDoPlano.efeitosDaPaleta2 : LimitesDoPlano.efeitos
        if case .lista(let l) = s["fx"] ?? .lista([]), l.allSatisfy({ Self.pertence($0, efeitos) }) {
            fxValido = l
            if paleta2, l.contains(.texto("parada_de_fita")), l.contains(.texto("pausa_antes_do_drop")) {
                erro("\(prefixo): parada_de_fita e pausa_antes_do_drop na mesma seção; use um só.")
            }
        } else if case .lista(let l) = s["fx"] ?? .lista([]),
                  l.allSatisfy({ Self.pertence($0, efeitos) || semAFlag($0, LimitesDoPlano.efeitosDaPaleta2) != nil }) {
            for item in l {
                if let valor = semAFlag(item, LimitesDoPlano.efeitosDaPaleta2) { erro("\(prefixo): fx '\(valor)' só vale com a flag \(LimitesDoPlano.flagDaPaleta2).") }
            }
        } else {
            erro("\(prefixo): fx deve ser uma lista com itens de \(efeitos.joined(separator: ", ")).")
        }

        // campos do formato 2: nulo é como ausente, e uma chave fora do catálogo segue ignorada
        for campo in camposDoFormato2 where campo.nivel == .secao {
            guard let valor = s[campo.nome], valor != .nulo else { continue }
            for mensagem in campo.validar(valor, s, prefixo) { erro(mensagem) }
        }
        for mensagem in Self.errosDoEspacial(s["espacial"]) { erro("\(prefixo): \(mensagem)") }
        let temBateriaPecas = (s["bateria_pecas"] ?? .nulo) != .nulo
        if temBateriaPecas {
            if fonte == nil {
                erro("\(prefixo): bateria_pecas precisa de uma 'fonte' (qual seção da original usar).")
            }
            if usaBateriaOriginal {
                aviso("\(prefixo): bateria_pecas prevalece sobre bateria_original quando a flag F-BATERIA-PECAS está ativa.")
            }
        }

        let algumPadrao = ["kick", "clap", "hat", "perc"].contains { s[$0]?.ehVerdadeiro ?? false }
        let temBase = algumPadrao || usaBateriaOriginal || temBateriaPecas || temChops || !sintes.isEmpty || usaHarmoniaOriginal || temBaixo
        if vocalPresente && !temBase && !fxValido.contains(.texto("reverb_no_vocal")) {
            aviso("\(prefixo): vocal separado sem nada por baixo deixa os artefatos da separação expostos.")
        }
        return compassos
    }

    mutating func validarSinte(_ prefixo: String, _ item: JSONValor, fonte: Secao?) {
        guard case .objeto(let camada) = item else {
            erro("\(prefixo): cada camada de sinte é um objeto.")
            return
        }
        let instrumentos = paleta2 ? LimitesDoPlano.instrumentos + LimitesDoPlano.instrumentosDaPaleta2 : LimitesDoPlano.instrumentos
        if let valor = semAFlag(camada["instrumento"], LimitesDoPlano.instrumentosDaPaleta2) {
            erro("\(prefixo): instrumento '\(valor)' só vale com a flag \(LimitesDoPlano.flagDaPaleta2).")
        } else if !Self.pertence(camada["instrumento"], instrumentos) {
            erro("\(prefixo): instrumento deve ser um de \(instrumentos.joined(separator: ", ")).")
        }
        let papel = camada["papel"] ?? .texto("acordes")
        if !Self.pertence(papel, LimitesDoPlano.papeis) { erro("\(prefixo): papel deve ser um de \(LimitesDoPlano.papeis.joined(separator: ", ")).") }
        validarPadrao(prefixo, "padrao", camada["padrao"] ?? .texto(""))
        if !(camada["padrao"]?.ehVerdadeiro ?? false) { erro("\(prefixo): precisa de um 'padrao' dizendo quando tocar.") }
        if !Self.pertence(camada["voicing"] ?? .texto("triade"), LimitesDoPlano.voicings) {
            erro("\(prefixo): voicing deve ser um de \(LimitesDoPlano.voicings.joined(separator: ", ")).")
        }
        validarVolume(prefixo, "volume", camada["volume"] ?? .real(1))
        if !Self.inteiroEntre(camada["oitava"] ?? .inteiro(0), -2, 2) { erro("\(prefixo): oitava deve ser um inteiro entre -2 e 2.") }
        let graus = camada["graus"] ?? .lista([])
        var grausValidos = false
        if case .lista(let l) = graus, l.count <= 32, l.allSatisfy({ Self.inteiroEntre($0, 1, 14) }) { grausValidos = true }
        if !grausValidos { erro("\(prefixo): graus deve ser uma lista de até 32 inteiros entre 1 e 14.") }
        let segue = (camada["seguir_original"] ?? .booleano(true)).ehVerdadeiro && fonte != nil
        let semGraus = !graus.ehVerdadeiro
        if papel == .texto("melodia") && semGraus { erro("\(prefixo): uma melodia precisa de 'graus' (a nota de cada batida).") }
        if (papel == .texto("acordes") || papel == .texto("arpejo")) && !segue && semGraus {
            erro("\(prefixo): sem fonte para seguir os acordes da original, diga os acordes em 'graus' (um por compasso).")
        }
    }

    mutating func validarPadrao(_ prefixo: String, _ nome: String, _ padrao: JSONValor) {
        if !Self.padraoValido(padrao) { erro("\(prefixo): '\(nome)' deve ter 16 ou 32 caracteres entre x, o e . (ou ser \"\").") }
    }

    mutating func validarVolume(_ prefixo: String, _ nome: String, _ volume: JSONValor) {
        let faixa = LimitesDoPlano.faixaDoVolume
        if !(volume.ehNumeroFinito && Self.dentro(volume, faixa.minimo, faixa.maximo)) {
            erro("\(prefixo): '\(nome)' deve ser um número entre \(reprDoValor(faixa.minimo)) e \(reprDoValor(faixa.maximo)).")
        }
    }

    /// `espacial` (48.2), na raiz ou numa seção: um objeto só com `abertura`, `movimento` e `altura`, cada um número de 0 a 1 (nulo é como
    /// ausente, e o objeto vazio vale). As mensagens não têm o prefixo da seção.
    static func errosDoEspacial(_ valor: JSONValor?) -> [String] {
        guard let valor, valor != .nulo else { return [] }
        guard case .objeto(let espacial) = valor else { return ["espacial deve ser um objeto com 'abertura', 'movimento' e 'altura'."] }
        var erros: [String] = []
        let desconhecidas = espacial.chaves.filter { !EspacialDoPlano.chaves.contains($0) }
        if !desconhecidas.isEmpty {
            erros.append("espacial só aceita 'abertura', 'movimento' e 'altura' (recebi \(desconhecidas.map { "'\($0)'" }.joined(separator: ", "))).")
        }
        for chave in EspacialDoPlano.chaves {
            if let numero = espacial[chave], numero != .nulo, !(numero.ehNumeroFinito && dentro(numero, 0, 1)) {
                erros.append("espacial.\(chave) deve ser um número entre 0 e 1.")
            }
        }
        return erros
    }

    // MARK: Predicados

    /// `valor in (a, b, c)` para uma tupla de strings: só um texto igual pertence.
    static func pertence(_ valor: JSONValor?, _ opcoes: [String]) -> Bool {
        if case .texto(let t)? = valor { return opcoes.contains(t) }
        return false
    }

    static func dentro(_ valor: JSONValor, _ minimo: Double, _ maximo: Double) -> Bool {
        guard let x = valor.comoNumero else { return false }
        return minimo <= x && x <= maximo
    }

    /// `_eh_int(v) and minimo <= v <= maximo`.
    static func inteiroEntre(_ valor: JSONValor, _ minimo: Int, _ maximo: Int) -> Bool {
        if case .inteiro(let i) = valor { return Int64(minimo) <= i && i <= Int64(maximo) }
        return false
    }

    /// `isinstance(v, list) and tamanho.contains(len(v)) and all(_eh_int(g) and valores.contains(g))`.
    static func listaDeInteiros(_ valor: JSONValor, tamanho: ClosedRange<Int>, valores: ClosedRange<Int>) -> Bool {
        guard case .lista(let l) = valor, tamanho.contains(l.count) else { return false }
        return l.allSatisfy { inteiroEntre($0, valores.lowerBound, valores.upperBound) }
    }

    /// `re.match(r"^([xo.]{16}|[xo.]{32})?$", padrao)`: 16 ou 32 caracteres de `x`, `o` e `.`, ou vazio. O `$` também casa antes de um `\n` final.
    static func padraoValido(_ valor: JSONValor) -> Bool {
        guard case .texto(let t) = valor else { return false }
        var escalares = Array(t.unicodeScalars)
        if escalares.last == "\n" { escalares.removeLast() }
        guard escalares.isEmpty || escalares.count == 16 || escalares.count == 32 else { return false }
        return escalares.allSatisfy { $0 == "x" || $0 == "o" || $0 == "." }
    }
}

// MARK: - Campos do formato 2

extension CampoDoFormato2 {
    /// `secoes[].breque` (Modelo 9, Requisito 37.3, tarefa 34.12), que só a F-BREQUE-COM-CAUDA honra.
    /// `tempos` é 1, 2 ou 4 e `cauda` é booleano, os dois opcionais (sem eles, 1 tempo e com cauda). Uma chave fora dessas duas é erro, como no
    /// `grave`, e `breque` com `pausa_antes_do_drop` na mesma seção também: o equivalente da pausa é `{"tempos": 1, "cauda": false}`.
    public static let breque = CampoDoFormato2(nome: "breque", flag: "F-BREQUE-COM-CAUDA") { valor, secao, prefixo in
        guard case .objeto(let breque) = valor else { return ["\(prefixo): breque deve ser um objeto com 'tempos' e 'cauda'."] }
        var erros: [String] = []
        let desconhecidas = breque.chaves.filter { $0 != "tempos" && $0 != "cauda" }
        if !desconhecidas.isEmpty {
            erros.append("\(prefixo): breque só aceita 'tempos' e 'cauda' (recebi \(desconhecidas.map { "'\($0)'" }.joined(separator: ", "))).")
        }
        if let tempos = breque["tempos"], tempos != .nulo, ![JSONValor.inteiro(1), .inteiro(2), .inteiro(4)].contains(tempos) {
            erros.append("\(prefixo): breque.tempos deve ser 1, 2 ou 4.")
        }
        if let cauda = breque["cauda"], cauda != .nulo {
            if case .booleano = cauda {} else { erros.append("\(prefixo): breque.cauda deve ser true ou false.") }
        }
        if case .lista(let fx)? = secao["fx"], fx.contains(.texto("pausa_antes_do_drop")) {
            erros.append("\(prefixo): breque e pausa_antes_do_drop na mesma seção; use um só.")
        }
        // a parada de fita da paleta 2 (F-PALETA-2, tarefa 46.8) também age no último tempo da seção
        if case .lista(let fx)? = secao["fx"], fx.contains(.texto("parada_de_fita")) {
            erros.append("\(prefixo): breque e parada_de_fita na mesma seção; use um só.")
        }
        return erros
    }

    /// `secoes[].groove` (tarefa 47.1, design de 09/12/2026, Frente B), que só a F-GROOVE-SIMBOLICO honra: `variacao` e `humanizar` de 0 a 1,
    /// `fills` nenhum, sutil ou frase, e `transicoes_baixo` true ou false; cada chave ausente ou nula fica no padrão do motor (0,5, frase, 0,35
    /// e true). Como os outros campos do formato 2, vale sem a flag, e o motor o ignora com o aviso.
    public static let groove = CampoDoFormato2(nome: "groove", flag: "F-GROOVE-SIMBOLICO") { valor, _, prefixo in
        guard case .objeto(let groove) = valor else {
            return ["\(prefixo): groove deve ser um objeto com 'variacao', 'fills', 'humanizar' e 'transicoes_baixo'."]
        }
        var erros: [String] = []
        let chaves = ["variacao", "fills", "humanizar", "transicoes_baixo"]
        let desconhecidas = groove.chaves.filter { !chaves.contains($0) }
        if !desconhecidas.isEmpty {
            erros.append("\(prefixo): groove só aceita 'variacao', 'fills', 'humanizar' e 'transicoes_baixo' (recebi \(desconhecidas.map { "'\($0)'" }.joined(separator: ", "))).")
        }
        for chave in ["variacao", "humanizar"] {
            if let numero = groove[chave], numero != .nulo, !(numero.ehNumeroFinito && Validador.dentro(numero, 0, 1)) {
                erros.append("\(prefixo): groove.\(chave) deve ser um número entre 0 e 1.")
            }
        }
        if let fills = groove["fills"], fills != .nulo, !Validador.pertence(fills, ["nenhum", "sutil", "frase"]) {
            erros.append("\(prefixo): groove.fills deve ser um de nenhum, sutil, frase.")
        }
        if let transicoes = groove["transicoes_baixo"], transicoes != .nulo {
            if case .booleano = transicoes {} else { erros.append("\(prefixo): groove.transicoes_baixo deve ser true ou false.") }
        }
        return erros
    }

    /// `saturacao`, na raiz do plano (tarefa 47.9, design de 09/12/2026, Frente E3; estendido em 13/12/2026 com `bypass_below_hz`), que só a
    /// F-SAT-NEURAL honra: `perfil` calor, fita ou clube, `drive` de 0 a 1, `buses` uma lista não vazia, sem repetição, de bateria, baixo e
    /// master, e opcionalmente `bypass_below_hz` (0 ou 30 a 250 Hz); cada chave ausente ou nula fica no padrão do motor (fita, 0,35, bateria e
    /// master, bypass_below_hz 0). As mensagens acompanham `render/flags/sat_neural.cpp`, sem o prefixo de seção.
    public static let saturacao = CampoDoFormato2(nome: "saturacao", flag: "F-SAT-NEURAL", nivel: .raiz) { valor, _, _ in
        guard case .objeto(let saturacao) = valor else {
            return ["saturacao deve ser um objeto com 'perfil', 'drive', 'buses' e opcionalmente 'bypass_below_hz'."]
        }
        var erros: [String] = []
        let desconhecidas = saturacao.chaves.filter { !["perfil", "drive", "buses", "bypass_below_hz"].contains($0) }
        if !desconhecidas.isEmpty {
            erros.append("saturacao só aceita 'perfil', 'drive', 'buses' e 'bypass_below_hz' (recebi \(desconhecidas.map { "'\($0)'" }.joined(separator: ", "))).")
        }
        if let perfil = saturacao["perfil"], perfil != .nulo, !Validador.pertence(perfil, ["calor", "fita", "clube"]) {
            erros.append("saturacao.perfil deve ser um de calor, fita, clube.")
        }
        if let drive = saturacao["drive"], drive != .nulo, !(drive.ehNumeroFinito && Validador.dentro(drive, 0, 1)) {
            erros.append("saturacao.drive deve ser um número entre 0 e 1.")
        }
        if let buses = saturacao["buses"], buses != .nulo {
            var vistos: [String] = []
            var valido = false
            if case .lista(let itens) = buses, !itens.isEmpty {
                valido = true
                for item in itens {
                    guard case .texto(let bus) = item, ["bateria", "baixo", "master"].contains(bus), !vistos.contains(bus) else { valido = false; break }
                    vistos.append(bus)
                }
            }
            if !valido { erros.append("saturacao.buses deve ser uma lista não vazia, sem repetição, de bateria, baixo e master.") }
        }
        if let bypass = saturacao["bypass_below_hz"], bypass != .nulo {
            let valido = bypass.ehNumeroFinito && ((bypass.comoNumero == 0) || Validador.dentro(bypass, 30, 250))
            if !valido { erros.append("saturacao.bypass_below_hz deve ser 0 ou um número entre 30 e 250.") }
        }
        return erros
    }

    /// As 5 salas do tanque FDN (`F-REVERB-ESTUDIO`) aceitas em `plano.reverb.sala`.
    public static let salasDeReverb = ["vocal_hall", "chamber", "room", "dense_room", "airy"]

    /// `reverb`, na raiz do plano (design de 13/12/2026), que só a `F-REVERB-ESTUDIO` honra: `sala` (`vocal_hall`, `chamber`, `room`,
    /// `dense_room` ou `airy`), `pre_delay_ms` (0 a 80) e `mono_maker_hz` (0 ou 40 a 250); todos opcionais.
    public static let reverb = CampoDoFormato2(nome: "reverb", flag: "F-REVERB-ESTUDIO", nivel: .raiz) { valor, _, _ in
        guard case .objeto(let rev) = valor else {
            return ["reverb deve ser um objeto com 'sala', 'pre_delay_ms' e/ou 'mono_maker_hz'."]
        }
        var erros: [String] = []
        let desconhecidas = rev.chaves.filter { !["sala", "pre_delay_ms", "mono_maker_hz"].contains($0) }
        if !desconhecidas.isEmpty {
            erros.append("reverb só aceita 'sala', 'pre_delay_ms' e 'mono_maker_hz' (recebi \(desconhecidas.map { "'\($0)'" }.joined(separator: ", "))).")
        }
        if let sala = rev["sala"], sala != .nulo, !Validador.pertence(sala, salasDeReverb) {
            erros.append("reverb.sala deve ser um de \(salasDeReverb.joined(separator: ", ")).")
        }
        if let preDelay = rev["pre_delay_ms"], preDelay != .nulo, !(preDelay.ehNumeroFinito && Validador.dentro(preDelay, 0, 80)) {
            erros.append("reverb.pre_delay_ms deve ser um número entre 0 e 80.")
        }
        if let monoMaker = rev["mono_maker_hz"], monoMaker != .nulo {
            let valido = monoMaker.ehNumeroFinito && ((monoMaker.comoNumero == 0) || Validador.dentro(monoMaker, 40, 250))
            if !valido { erros.append("reverb.mono_maker_hz deve ser 0 ou um número entre 40 e 250.") }
        }
        return erros
    }

    /// Os perfis espectrais da `F-MASTER-ESTUDIO` v2 em `plano.master`.
    public static let perfisDeMaster = ["house", "rave", "brazilian_bass", "piano_house", "funk", "garage", "transparente"]

    /// `master`, na raiz do plano, que só a F-MASTER-ESTUDIO honra: `perfil` (um de 7 estilos), `largura` de 0 a 1 e `cola` de 0 a 1; todos
    /// opcionais (chaves ausentes ou nulas herdam o padrão do perfil ou do `kit`). As mensagens batem com `render/flags/master_estudio.cpp`.
    public static let master = CampoDoFormato2(nome: "master", flag: "F-MASTER-ESTUDIO", nivel: .raiz) { valor, _, _ in
        guard case .objeto(let master) = valor else { return ["master deve ser um objeto com 'perfil', 'largura' e 'cola'."] }
        var erros: [String] = []
        let desconhecidas = master.chaves.filter { !["perfil", "largura", "cola"].contains($0) }
        if !desconhecidas.isEmpty {
            erros.append("master só aceita 'perfil', 'largura' e 'cola' (recebi \(desconhecidas.map { "'\($0)'" }.joined(separator: ", "))).")
        }
        if let perfil = master["perfil"], perfil != .nulo, !Validador.pertence(perfil, perfisDeMaster) {
            erros.append("master.perfil deve ser um de \(perfisDeMaster.joined(separator: ", ")).")
        }
        for chave in ["largura", "cola"] {
            if let numero = master[chave], numero != .nulo, !(numero.ehNumeroFinito && Validador.dentro(numero, 0, 1)) {
                erros.append("master.\(chave) deve ser um número entre 0 e 1.")
            }
        }
        return erros
    }

    /// `secoes[].grave` (Modelo 9, Requisito 37.3, tarefa 34.1), que só a F-GRAVE-DUCK honra: `dono` é kick, 808, baixo ou compartilhado (o
    /// padrão, que é o render sem a flag naquela seção), e `ducking`, de 0 a 1, só vale com um dono definido. O campo é novo, então uma chave fora
    /// dessas duas é erro, e não fica ignorada. Nulo, dentro do objeto, é como ausente.
    public static let grave = CampoDoFormato2(nome: "grave", flag: "F-GRAVE-DUCK") { valor, _, prefixo in
        guard case .objeto(let grave) = valor else { return ["\(prefixo): grave deve ser um objeto com 'dono' e, se quiser, 'ducking'."] }
        var erros: [String] = []
        let desconhecidas = grave.chaves.filter { $0 != "dono" && $0 != "ducking" }
        if !desconhecidas.isEmpty {
            erros.append("\(prefixo): grave só aceita 'dono' e 'ducking' (recebi \(desconhecidas.map { "'\($0)'" }.joined(separator: ", "))).")
        }
        let donos = ["kick", "808", "baixo", "compartilhado"]
        let dono = grave["dono"].flatMap { $0 == .nulo ? nil : $0 }
        if let dono, !Validador.pertence(dono, donos) { erros.append("\(prefixo): grave.dono deve ser um de \(donos.joined(separator: ", ")).") }
        if let ducking = grave["ducking"], ducking != .nulo {
            if !(ducking.ehNumeroFinito && Validador.dentro(ducking, 0, 1)) {
                erros.append("\(prefixo): grave.ducking deve ser um número entre 0 e 1.")
            } else if !Validador.pertence(dono, ["kick", "808", "baixo"]) {
                erros.append("\(prefixo): grave.ducking só vale com grave.dono kick, 808 ou baixo.")
            }
        }
        return erros
    }

    /// As 4 peças isoladas de bateria aceitas em `secoes[].bateria_pecas` (ordem da ABI 7).
    public static let pecasDeBateria = ["kick", "snare", "toms", "cymbals"]

    /// `secoes[].bateria_pecas` (Frente 3), que só a `F-BATERIA-PECAS` honra: lista não vazia e sem duplicatas de `kick`, `snare`, `toms` e
    /// `cymbals`. A presença física dos sub-stems (`drums_*`) não gera erro duro na validação para preservar portabilidade do plano; o motor
    /// desliga a flag com aviso caso o Drum Splitter não esteja instalado.
    public static let bateriaPecas = CampoDoFormato2(nome: "bateria_pecas", flag: "F-BATERIA-PECAS") { valor, _, prefixo in
        var vistos: [String] = []
        var valido = false
        if case .lista(let itens) = valor, !itens.isEmpty {
            valido = true
            for item in itens {
                guard case .texto(let peca) = item, pecasDeBateria.contains(peca), !vistos.contains(peca) else {
                    valido = false
                    break
                }
                vistos.append(peca)
            }
        }
        return valido ? [] : ["\(prefixo): bateria_pecas deve ser uma lista não vazia, sem repetição, de kick, snare, toms e cymbals."]
    }

    /// `secoes[].loops` (Requisito 10.1, 10.7): até 3 itens `{id, volume?, papel?}` sem repetição na seção.
    public static let loops = CampoDoFormato2(nome: "loops", flag: "F-SONS-DO-CATALOGO") { valor, _, prefixo in
        guard case .lista(let itens) = valor else {
            return ["\(prefixo): loops deve ser uma lista com até 3 itens {id, volume?, papel?}."]
        }
        if itens.count > 3 {
            return ["\(prefixo): loops aceita no máximo 3 itens por seção (recebi \(itens.count))."]
        }
        var erros: [String] = []
        var vistos: Set<String> = []
        let papeis = PapelDoLoop.allCases.map(\.rawValue)
        for (j, item) in itens.enumerated() {
            let p = "\(prefixo).loops[\(j)]"
            guard case .objeto(let obj) = item else {
                erros.append("\(p): deve ser um objeto {id, volume?, papel?}.")
                continue
            }
            let desconhecidas = obj.chaves.filter { !["id", "volume", "papel"].contains($0) }
            if !desconhecidas.isEmpty {
                erros.append("\(p): só aceita 'id', 'volume' e 'papel' (recebi \(desconhecidas.map { "'\($0)'" }.joined(separator: ", "))).")
            }
            if case .texto(let id)? = obj["id"], !id.isEmpty {
                if !vistos.insert(id).inserted {
                    erros.append("\(p).id: loop repetido na seção ('\(id)').")
                }
            } else {
                erros.append("\(p).id: deve ser um texto não vazio.")
            }
            if let vol = obj["volume"], vol != .nulo, !(vol.ehNumeroFinito && Validador.dentro(vol, 0.2, 1.5)) {
                erros.append("\(p).volume: deve ser um número entre 0.2 e 1.5.")
            }
            if let papel = obj["papel"], papel != .nulo, !Validador.pertence(papel, papeis) {
                erros.append("\(p).papel: deve ser um de \(papeis.joined(separator: ", ")).")
            }
        }
        return erros
    }

    /// `timbres` na raiz do plano (Requisito 10.2): `{sintes?, baixo?, bateria?}`.
    public static let timbres = CampoDoFormato2(nome: "timbres", flag: "F-SONS-DO-CATALOGO", nivel: .raiz) { valor, _, _ in
        guard case .objeto(let obj) = valor else {
            return ["timbres deve ser um objeto com 'sintes', 'baixo' e/ou 'bateria'."]
        }
        var erros: [String] = []
        let desconhecidas = obj.chaves.filter { !["sintes", "baixo", "bateria"].contains($0) }
        if !desconhecidas.isEmpty {
            erros.append("timbres só aceita 'sintes', 'baixo' e 'bateria' (recebi \(desconhecidas.map { "'\($0)'" }.joined(separator: ", "))).")
        }
        if let sintes = obj["sintes"], sintes != .nulo {
            guard case .objeto(let so) = sintes else {
                erros.append("timbres.sintes deve ser um objeto mapeando instrumento para ID ou \"sintese\".")
                return erros
            }
            let validos = Set(Instrumento.allCases.map(\.rawValue))
            for par in so.pares {
                if !validos.contains(par.chave) {
                    erros.append("timbres.sintes.\(par.chave): instrumento desconhecido.")
                }
                guard case .texto(let id) = par.valor, !id.isEmpty else {
                    erros.append("timbres.sintes.\(par.chave): deve ser um ID de som ou \"sintese\".")
                    continue
                }
            }
        }
        if let baixo = obj["baixo"], baixo != .nulo {
            guard case .objeto(let bo) = baixo else {
                erros.append("timbres.baixo deve ser um objeto mapeando timbre do baixo para ID ou \"sintese\".")
                return erros
            }
            let validos = Set(TimbreDoBaixo.allCases.map(\.rawValue))
            for par in bo.pares {
                if !validos.contains(par.chave) {
                    erros.append("timbres.baixo.\(par.chave): timbre do baixo desconhecido.")
                }
                guard case .texto(let id) = par.valor, !id.isEmpty else {
                    erros.append("timbres.baixo.\(par.chave): deve ser um ID de som ou \"sintese\".")
                    continue
                }
            }
        }
        if let bateria = obj["bateria"], bateria != .nulo {
            guard case .texto(let id) = bateria, !id.isEmpty else {
                erros.append("timbres.bateria: deve ser um ID de kit ou \"sintese\".")
                return erros
            }
        }
        return erros
    }
}

private extension Validador {
    /// Requisitos 10.4–10.8 e 13.5: valida IDs, tipos, esticamento e papéis contra o Retrato (ou Trava).
    mutating func validarSonsComRetrato(plano: ObjetoJSON, secoes: [JSONValor], sons: ContextoDeValidacaoDeSons) {
        let bpmPlano = plano["bpm"]?.comoNumero
        let idsTrava = sons.trava?.ids ?? []

        // 1. `secoes[].loops`
        for (i, itemSecao) in secoes.enumerated() {
            guard case .objeto(let secObj) = itemSecao, case .lista(let loops)? = secObj["loops"] else { continue }
            for (j, itemLoop) in loops.enumerated() {
                guard case .objeto(let lo) = itemLoop, case .texto(let id)? = lo["id"], !id.isEmpty else { continue }
                let caminho = "secoes[\(i)].loops[\(j)].id"
                if let recurso = sons.retrato.porID[id] {
                    if recurso.tipo != .loop {
                        erro("\(caminho): '\(id)' é do tipo '\(recurso.tipo.rawValue)', mas loops aceita apenas 'loop'.")
                        continue
                    }
                    if let bpmPlano, bpmPlano.isFinite, bpmPlano > 0, let bpmOrig = recurso.bpmOriginal, bpmOrig > 0 {
                        let est = bpmPlano / bpmOrig
                        if !RanqueadorDeSons.faixaEsticamento.contains(est) {
                            let minBPM = Int((bpmOrig * RanqueadorDeSons.faixaEsticamento.lowerBound).rounded(.up))
                            let maxBPM = Int((bpmOrig * RanqueadorDeSons.faixaEsticamento.upperBound).rounded(.down))
                            erro("secoes[\(i)].loops[\(j)]: esticamento \(String(format: "%.2f", est)) para '\(id)' fora de 0.80–1.25 (use BPM entre \(minBPM) e \(maxBPM)).")
                        }
                    }
                    if case .texto(let pStr)? = lo["papel"], let papel = PapelDoLoop(rawValue: pStr) {
                        if !recurso.papeisPermitidos.contains(papel) {
                            let aceitos = recurso.papeisPermitidos.map(\.rawValue).joined(separator: ", ")
                            erro("secoes[\(i)].loops[\(j)].papel: '\(pStr)' não é permitido para '\(id)' (aceitos: \(aceitos)).")
                        }
                    }
                } else if !idsTrava.contains(id) {
                    let parecidos = CatalogoDeSons.sugerirSimilares(para: id, tipo: .loop, em: sons.retrato, limite: 3)
                    let dica = parecidos.isEmpty ? "" : " Parecidos: \(parecidos.joined(separator: ", "))."
                    erro("\(caminho): ID '\(id)' não existe no catálogo.\(dica)")
                }
            }
        }

        // 2. `timbres`
        guard case .objeto(let timbres)? = plano["timbres"] else { return }
        func validarTimbre(chave: String, id: String, aceitos: Set<TipoDeRecurso>) {
            guard id != "sintese" else { return }
            if let recurso = sons.retrato.porID[id] {
                if !aceitos.contains(recurso.tipo) {
                    let lista = aceitos.map(\.rawValue).sorted().joined(separator: ", ")
                    erro("\(chave): '\(id)' é do tipo '\(recurso.tipo.rawValue)', mas o campo aceita \(lista) ou \"sintese\".")
                }
            } else if !idsTrava.contains(id) {
                let parecidos = CatalogoDeSons.sugerirSimilares(para: id, tipos: aceitos, em: sons.retrato, limite: 3)
                let dica = parecidos.isEmpty ? "" : " Parecidos: \(parecidos.joined(separator: ", "))."
                erro("\(chave): ID '\(id)' não existe no catálogo.\(dica)")
            }
        }
        if case .objeto(let sintes)? = timbres["sintes"] {
            for par in sintes.pares {
                if case .texto(let id) = par.valor, !id.isEmpty {
                    validarTimbre(chave: "timbres.sintes.\(par.chave)", id: id, aceitos: [.inst, .gm])
                }
            }
        }
        if case .objeto(let baixo)? = timbres["baixo"] {
            for par in baixo.pares {
                if case .texto(let id) = par.valor, !id.isEmpty {
                    validarTimbre(chave: "timbres.baixo.\(par.chave)", id: id, aceitos: [.inst, .gm])
                }
            }
        }
        if case .texto(let bat)? = timbres["bateria"], !bat.isEmpty {
            validarTimbre(chave: "timbres.bateria", id: bat, aceitos: [.kit])
        }
    }
}
