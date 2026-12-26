import Foundation

// Regras das telas do estúdio (Componente 7) que não dependem do SwiftUI, para os testes alcançarem.

/// Um chip da Direção: preenche pedido, estilo e BPM com textos prontos.
public struct ChipDeDirecao: Sendable, Equatable, Identifiable {
    public let rotulo: String
    public let estilo: String
    public let bpm: Double
    public let pedido: String
    public var id: String { rotulo }

    public init(rotulo: String, estilo: String, bpm: Double, pedido: String) {
        self.rotulo = rotulo
        self.estilo = estilo
        self.bpm = bpm
        self.pedido = pedido
    }

    public func aplicar(em opcoes: inout OpcoesDoJob) {
        opcoes.pedido = pedido
        opcoes.estilo = estilo
        opcoes.bpmAlvo = bpm
    }

    /// O estilo pronto que está valendo: o pedido, o estilo e o BPM são os dele. Editar o pedido tira a marca (item 4.3 do mapeamento de 22/12).
    public func ativo(em opcoes: OpcoesDoJob) -> Bool {
        opcoes.pedido.trimmingCharacters(in: .whitespacesAndNewlines) == pedido && opcoes.estilo == estilo && opcoes.bpmAlvo == bpm
    }

    public static let todos: [ChipDeDirecao] = [
        ChipDeDirecao(rotulo: "Brazilian Bass", estilo: "brazilian_bass", bpm: 124,
                      pedido: "Brazilian bass / slap house na linha do Alok a 124 BPM, loops de bateria e de baixo na frente, vocal chops no 1º drop e refrão cheio no 2º drop"),
        ChipDeDirecao(rotulo: "Piano House", estilo: "piano_house", bpm: 124,
                      pedido: "Piano / disco house na linha do Calvin Harris a 124 BPM, loop de piano em todas as partes, bateria disco e baixo redondo"),
        ChipDeDirecao(rotulo: "Big Room", estilo: "big_room", bpm: 128,
                      pedido: "Big room / future rave a 128 BPM, loop harmônico sozinho na intro e no break, builds longos com pausa e drops cheios"),
        ChipDeDirecao(rotulo: "Funk de Baile", estilo: "funk", bpm: 120,
                      pedido: "Funk de baile a 120 BPM com mix seca e saturada, loops de bateria e percussão na frente, grave pesado e breques picotados"),
        ChipDeDirecao(rotulo: "UK Garage", estilo: "garage", bpm: 130,
                      pedido: "UK garage 2-step a 130 BPM com loops de bateria quebrada, grave de sub e gancho novo de vocal chops na pentatônica"),
        ChipDeDirecao(rotulo: "Deep House", estilo: "house", bpm: 122,
                      pedido: "Deep house melódico a 122 BPM com loop de acordes quentes, break longo com reverb no vocal e apenas um drop bem construído"),
        ChipDeDirecao(rotulo: "Pop", estilo: "pop", bpm: 124,
                      pedido: "Pop dançante a 124 BPM com forma de canção: verso contido com a voz quase seca, loop de baixo como gancho, piano no refrão, uma novidade por vez e uma camada guardada para o último refrão"),
        ChipDeDirecao(rotulo: "Synth-pop", estilo: "synth_pop", bpm: 120,
                      pedido: "Synth-pop de inspiração anos 80 a 120 BPM, loops de baixo pulsante, sintetizador e bateria reta de máquina, e um gancho instrumental, sem voz, depois de cada refrão"),
        ChipDeDirecao(rotulo: "Punk Rock", estilo: "house", bpm: 160,
                      pedido: "Punk rock / pop-punk a 160 BPM com loops de guitarra e bateria de rock, refrão energético e dinâmica crescente até o último refrão"),
    ]
}

/// O editor do plano (Error Scenario 7): o JSON malformado aponta linha e coluna; o reprovado lista os erros de `validarPlano`.
public enum EditorDoPlano {
    public enum Verificacao: Sendable, Equatable {
        case jsonInvalido(mensagem: String, linha: Int, coluna: Int)
        case reprovado([String])
        case aprovado(JSONValor, avisos: [String])
    }

    /// `flags` são as da Saída do projeto: com a `F-PALETA-2`, a paleta 2 vale (tarefa 46.8). Com `sons`, um loop que não está no catálogo ou
    /// que estica demais neste BPM também reprova.
    public static func verificar(_ texto: String, analise: Analise, stems: Set<String>?, flags: Set<FlagDoMotor.ID> = [],
                                 sons: ContextoDeValidacaoDeSons? = nil) -> Verificacao {
        let plano: JSONValor
        do { plano = try LeitorJSON.ler(texto) } catch {
            return .jsonInvalido(mensagem: "JSON do plano inválido: \(error.motivo) (linha \(error.linha), coluna \(error.coluna))",
                                 linha: error.linha, coluna: error.coluna)
        }
        let validacao = validarPlano(plano, analise: analise, stems: stems, flags: flags, sons: sons)
        return validacao.ok ? .aprovado(plano, avisos: validacao.avisos) : .reprovado(validacao.erros)
    }

    /// "Formatar": o mesmo JSON com indentação 2, como o `json.dumps(indent=2)` da GUI.
    public static func formatar(_ texto: String) throws -> String { EscritorJSON.escrever(try LeitorJSON.ler(texto), indentacao: 2) }
}

/// As opções do job guardadas no `projeto.json` (Modelo 5) e lidas de volta ao reabrir o projeto.
extension OpcoesDoJob {
    public init(_ salvas: OpcoesDoProjeto) {
        self.init()
        planejador = TipoDePlanejador(rawValue: salvas.planejador) ?? .automatico
        modelo = salvas.modelo
        nivel = salvas.nivel.flatMap { NivelDeRaciocinio(rawValue: $0) }
        estilo = salvas.estilo
        bpmAlvo = salvas.bpmAlvo.map(Double.init) ?? 124
        pedido = salvas.pedido
        promptExtra = salvas.promptExtra
        secoes = salvas.secoes
        revisar = salvas.revisar
        exportarMIDI = salvas.exportarMidi
        exportarStems = salvas.exportarStems
        exportarAtmos = salvas.exportarAtmos ?? false
        recalcularAnalise = salvas.recalcularAnalise
        separador = TipoDeSeparador(salvo: salvas.separador)
        flags = Set(salvas.flags ?? [])
    }

    public var paraProjeto: OpcoesDoProjeto {
        OpcoesDoProjeto(planejador: planejador.rawValue, modelo: modelo, nivel: nivel?.rawValue, estilo: estilo, bpmAlvo: Int(bpmAlvo.rounded()),
                        pedido: pedido, promptExtra: promptExtra, secoes: secoes, revisar: revisar, exportarMidi: exportarMIDI,
                        exportarStems: exportarStems, exportarAtmos: exportarAtmos ? true : nil, recalcularAnalise: recalcularAnalise,
                        separador: separador.salvo,
                        flags: flags.sorted())
    }
}

extension RelatorioCritica {
    /// Lê o `relatorio.json` gravado pelo pipeline (o `paraDict()`, já arredondado).
    public init(json: JSONValor) throws {
        guard case .objeto(let o) = json, let alvo = o["lufs_alvo"]?.comoNumero, let pico = o["pico_dbfs"]?.comoNumero,
              case .lista(let secoes)? = o["secoes"], case .lista(let problemas)? = o["problemas"] else {
            throw ErroDeModelo("relatorio.json incompleto")
        }
        func numero(_ s: ObjetoJSON, _ chave: String) -> Double? { s[chave]?.comoNumero }
        self.init(lufsIntegrado: o["lufs_integrado"]?.comoNumero, lufsAlvo: alvo, picoDBFS: pico,
                  secoes: try secoes.map { item in
                      guard case .objeto(let s) = item, case .texto(let nome)? = s["nome"] else { throw ErroDeModelo("seção do relatório sem nome") }
                      return MetricaSecao(nome: nome, compassos: Int(numero(s, "compassos") ?? 0), inicioS: numero(s, "inicio_s") ?? 0,
                                          fimS: numero(s, "fim_s") ?? 0, lufsMix: numero(s, "lufs_mix"), lufsVocal: numero(s, "lufs_vocal"),
                                          lufsBase: numero(s, "lufs_base"), diferencaVocalBaseLU: numero(s, "diferenca_vocal_base_lu"),
                                          vocalExpostoFrac: numero(s, "vocal_exposto_frac") ?? 0)
                  },
                  problemas: problemas.compactMap { if case .texto(let t) = $0 { t } else { nil } })
    }
}

extension MarcoDoRemix {
    /// Os marcos do `render.json` gravado (as mesmas chaves que o motor devolve).
    public static func lista(renderJSON json: JSONValor) -> [MarcoDoRemix] {
        guard case .objeto(let o) = json, case .lista(let marcos)? = o["marcos"] else { return [] }
        return marcos.compactMap { item in
            guard case .objeto(let m) = item, case .texto(let nome)? = m["nome"], let inicio = m["inicio_s"]?.comoNumero,
                  let compassos = m["compassos"]?.comoNumero, case .texto(let fonte)? = m["fonte"], case .texto(let vocal)? = m["vocal"] else { return nil }
            return MarcoDoRemix(nome: nome, inicioS: inicio, compassos: Int(compassos), fonte: fonte, vocal: vocal)
        }
    }
}

/// Fonte ▸ Stems prontos: `vocals.wav` é obrigatório; `drums`, `bass`, `other`, `instrumental` e `harmonia` são opcionais.
public enum StemsProntos {
    public static func verificar(_ pasta: URL) throws -> Set<String> {
        let presentes = Set(GerenciadorDeCaches.todosOsStems.filter {
            FileManager.default.fileExists(atPath: pasta.appendingPathComponent("\($0).wav").path)
        })
        guard presentes.contains("vocals") else { throw ErroDeStemsProntos(pasta: pasta) }
        return presentes
    }
}
