import Foundation

// Modelo 5 do design (projeto em disco) e regras de validação de caminhos.
// Os projetos ficam em `~/Library/Application Support/RemixStudio/Projetos/<uuid>/projeto.json`.
// Este arquivo é intencionalmente independente de `Sources/RemixCore/API/`.

/// Erros de persistência de projetos e arquivos (Error Scenario 10 e Requisito 32).
public enum ErroDePersistencia: Error, Equatable, Sendable, LocalizedError {
    case gravacao(arquivo: String, motivo: String)
    case leitura(arquivo: String, motivo: String)
    case naoEncontrado(UUID)
    case caminhoInvalido(campo: String, caminho: String)
    case versaoDeFormatoNaoSuportada(Int)

    public var errorDescription: String? {
        switch self {
        case .gravacao(let arquivo, let motivo):
            "Não foi possível gravar '\(arquivo)': \(motivo)."
        case .leitura(let arquivo, let motivo):
            "Não foi possível ler '\(arquivo)': \(motivo)."
        case .naoEncontrado(let id):
            "O projeto \(id.uuidString) não foi encontrado."
        case .caminhoInvalido(let campo, let caminho):
            "Caminho inválido em '\(campo)': '\(caminho)'."
        case .versaoDeFormatoNaoSuportada(let versao):
            "Versão de formato de projeto não suportada: \(versao)."
        }
    }
}

/// Origem de uma versão do plano salva em `planos/0001-<origem>.json`.
public enum OrigemDoPlano: String, Codable, Hashable, Sendable, CaseIterable {
    case regras
    case gemini
    case geminiV2 = "gemini-v2"
    /// O planejador v2 com o Claude pelo Claude Code (tarefa 45).
    case claudeCode = "claude-code"
    /// O planejador v2 com o GPT pelo Codex.
    case codex
    /// O planejador v2 com a Meta Model API (Muse Wonder + Muse Ember).
    case meta
    case revisao
    case reparo
    case edicao
    case importado
}

/// Referência à música copiada para `fonte/` do projeto.
public struct MusicaDoProjeto: Codable, Hashable, Sendable {
    /// Caminho relativo à pasta do projeto (ex.: `"fonte/musica.mp3"`).
    public var arquivo: String
    /// Caminho original escolhido pelo usuário; apenas informativo (pode ser absoluto).
    public var original: String?
    /// Chave de cache calculada por `chaveDaMusica`.
    public var chave: String

    public init(arquivo: String, original: String? = nil, chave: String) {
        self.arquivo = arquivo
        self.original = original
        self.chave = chave
    }

    enum CodingKeys: String, CodingKey {
        case arquivo, original, chave
    }
}

/// Opções persistidas do projeto (Modelo 5).
public struct OpcoesDoProjeto: Codable, Hashable, Sendable {
    public var planejador: String
    public var modelo: String?
    public var nivel: String?
    public var estilo: String
    public var bpmAlvo: Int?
    public var pedido: String
    public var promptExtra: String
    public var secoes: String
    public var revisar: Bool
    public var exportarMidi: Bool
    public var exportarStems: Bool
    /// O master Dolby Atmos (ADM BWF) no render (tarefa 48.8); `nil` nos projetos de antes, e gravado só quando ligado, para os
    /// `projeto.json` antigos continuarem iguais byte a byte.
    public var exportarAtmos: Bool?
    public var recalcularAnalise: Bool
    public var separador: String
    /// As flags do motor escolhidas (tarefa 33.2); `nil` nos projetos de antes da Q2, que abrem sem flags. O "perfil" que a R8 gravava aqui
    /// saiu na R9 (o motor tem um perfil só): o decodificador ignora a chave nos projetos que a têm.
    public var flags: [String]?
    /// O idioma preferido da letra (BCP-47), feature da Letra; `nil` = automático, e `nil` nos projetos de antes, para o `projeto.json` antigo
    /// continuar igual byte a byte (o Optional sintetizado omite a chave quando é `nil`). A Letra Colada em si fica fora, no `letra.txt`.
    public var idiomaDaLetra: String?

    public init(
        planejador: String = "automatico",
        modelo: String? = "gemini-4-hydrogen",
        nivel: String? = "high",
        estilo: String = "house",
        bpmAlvo: Int? = 124,
        pedido: String = "remix house, 124 BPM, drop forte no refrão",
        promptExtra: String = "",
        secoes: String = "",
        revisar: Bool = false,
        exportarMidi: Bool = true,
        exportarStems: Bool = false,
        exportarAtmos: Bool? = nil,
        recalcularAnalise: Bool = false,
        separador: String = "htdemucs-cpp",
        flags: [String]? = nil,
        idiomaDaLetra: String? = nil
    ) {
        self.planejador = planejador
        self.modelo = modelo
        self.nivel = nivel
        self.estilo = estilo
        self.bpmAlvo = bpmAlvo
        self.pedido = pedido
        self.promptExtra = promptExtra
        self.secoes = secoes
        self.revisar = revisar
        self.exportarMidi = exportarMidi
        self.exportarStems = exportarStems
        self.exportarAtmos = exportarAtmos
        self.recalcularAnalise = recalcularAnalise
        self.separador = separador
        self.flags = flags
        self.idiomaDaLetra = idiomaDaLetra
    }

    enum CodingKeys: String, CodingKey {
        case planejador
        case modelo
        case nivel
        case estilo
        case bpmAlvo = "bpm_alvo"
        case pedido
        case promptExtra = "prompt_extra"
        case secoes
        case revisar
        case exportarMidi = "exportar_midi"
        case exportarStems = "exportar_stems"
        case exportarAtmos = "exportar_atmos"
        case recalcularAnalise = "recalcular_analise"
        case separador
        case flags
        case idiomaDaLetra = "idioma_da_letra"
    }
}

/// Registro imutável de uma skill carregada durante a geração de uma versão do plano.
public struct SkillRegistrada: Codable, Hashable, Sendable {
    public var nome: String
    public var versao: String
    public var hash: String

    public init(nome: String, versao: String, hash: String) {
        self.nome = nome
        self.versao = versao
        self.hash = hash
    }

    enum CodingKeys: String, CodingKey {
        case nome, versao, hash
    }
}

/// Metadados de uma versão salva em `planos/NNNN-<origem>.json`.
public struct VersaoDoPlano: Codable, Hashable, Sendable {
    public var numero: Int
    /// Caminho relativo à pasta do projeto (ex.: `"planos/0001-gemini.json"`).
    public var arquivo: String
    public var origem: OrigemDoPlano
    public var planejador: String?
    public var transporte: String?
    public var modelo: String?
    public var skills: [SkillRegistrada]
    /// As flags efetivas do job que criou a versão (tarefa 33.2). O "perfil" que a R8 gravava saiu na R9; as versões que o têm abrem igual.
    public var flagsEfetivas: [String]
    /// Nas versões com origem "reparo" (tarefa 33.7): o portão e a edição de cada reparo, em caminho JSON.
    public var reparos: [ReparoAplicado]
    /// A partitura da versão (tarefa 46.2), ao lado do plano: `planos/NNNN-<origem>.partitura.json`. Nula nas versões de antes da 46 e nas de
    /// um plano que não decodifica; nelas, `carregarPartitura` deriva a partitura do plano na hora.
    public var partitura: String?
    /// A Letra que o planejador viu nesta versão (feature da Letra, R10.8): origem, idioma, transcritor, nº de palavras e SHA-256 do texto. `nil`
    /// (e chave ausente no JSON) nas versões sem letra, então as versões de antes da feature abrem byte a byte iguais.
    public var letra: ResumoDaLetraNaVersao?
    /// A Trava de Sons desta versão (`F-SONS-DO-CATALOGO`, Requisito 13.2). `nil` (e chave ausente no JSON) nas versões sem trava.
    public var trava: TravaDeSons?
    public var criadoEm: Date

    public init(
        numero: Int,
        arquivo: String,
        origem: OrigemDoPlano,
        planejador: String? = nil,
        transporte: String? = nil,
        modelo: String? = nil,
        skills: [SkillRegistrada] = [],
        flagsEfetivas: [String] = [],
        reparos: [ReparoAplicado] = [],
        partitura: String? = nil,
        letra: ResumoDaLetraNaVersao? = nil,
        trava: TravaDeSons? = nil,
        criadoEm: Date
    ) {
        self.numero = numero
        self.arquivo = arquivo
        self.origem = origem
        self.planejador = planejador
        self.transporte = transporte
        self.modelo = modelo
        self.skills = skills
        self.flagsEfetivas = flagsEfetivas
        self.reparos = reparos
        self.partitura = partitura
        self.letra = letra
        self.trava = trava
        self.criadoEm = criadoEm
    }

    enum CodingKeys: String, CodingKey {
        case numero
        case arquivo
        case origem
        case planejador
        case transporte
        case modelo
        case skills
        case flagsEfetivas = "flags_efetivas"
        case reparos
        case partitura
        case letra
        case trava
        case criadoEm = "criado_em"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        numero = try c.decode(Int.self, forKey: .numero)
        arquivo = try c.decode(String.self, forKey: .arquivo)
        origem = try c.decode(OrigemDoPlano.self, forKey: .origem)
        planejador = try c.decodeIfPresent(String.self, forKey: .planejador)
        transporte = try c.decodeIfPresent(String.self, forKey: .transporte)
        modelo = try c.decodeIfPresent(String.self, forKey: .modelo)
        skills = try c.decodeIfPresent([SkillRegistrada].self, forKey: .skills) ?? []
        flagsEfetivas = try c.decodeIfPresent([String].self, forKey: .flagsEfetivas) ?? []
        reparos = try c.decodeIfPresent([ReparoAplicado].self, forKey: .reparos) ?? []
        partitura = try c.decodeIfPresent(String.self, forKey: .partitura)
        letra = try c.decodeIfPresent(ResumoDaLetraNaVersao.self, forKey: .letra)
        trava = try c.decodeIfPresent(TravaDeSons.self, forKey: .trava)
        criadoEm = try c.decode(Date.self, forKey: .criadoEm)
    }
}

/// Registro de um render gerado em `renders/<job>/`.
public struct RenderDoProjeto: Codable, Hashable, Sendable {
    public var job: String
    /// Caminho relativo à pasta do projeto (ex.: `"renders/c1a2..."`).
    public var pasta: String
    public var versaoDoPlano: Int
    public var secoes: String
    /// Caminhos relativos à pasta do render (ex.: `"remix.wav"`, `"stems/vocals.wav"`).
    public var arquivos: [String]
    /// De onde veio o render: `perfilNativo` ("v2") para o motor nativo.
    public var perfil: String
    public var flagsEfetivas: [String]
    public var rotulo: String?
    /// A Trava de Sons efetiva do render (`F-SONS-DO-CATALOGO`, Requisito 13.9). `nil` (e ausente do JSON) quando não houve trava.
    public var trava: TravaDeSons?
    public var criadoEm: Date?
    /// O usuário marcou para manter (a estrela do histórico de renders): a compactação nunca tira os stems nem o Atmos deste render (itens 2.1
    /// e 3.3 do mapeamento de 22/12). `nil` (e ausente do JSON) é não marcado.
    public var manter: Bool?

    /// O motor nativo tem um perfil só desde a R9 (decisão do usuário em 01/12/2026), e os renders dele se chamam "v2".
    public static let perfilNativo = "v2"

    public init(
        job: String,
        pasta: String,
        versaoDoPlano: Int,
        secoes: String = "",
        arquivos: [String] = [],
        perfil: String = RenderDoProjeto.perfilNativo,
        flagsEfetivas: [String] = [],
        rotulo: String? = nil,
        trava: TravaDeSons? = nil,
        criadoEm: Date? = nil
    ) {
        self.job = job
        self.pasta = pasta
        self.versaoDoPlano = versaoDoPlano
        self.secoes = secoes
        self.arquivos = arquivos
        self.perfil = perfil
        self.flagsEfetivas = flagsEfetivas
        self.rotulo = rotulo
        self.trava = trava
        self.criadoEm = criadoEm
    }

    enum CodingKeys: String, CodingKey {
        case job
        case pasta
        case versaoDoPlano = "versao_do_plano"
        case secoes
        case arquivos
        case perfil
        case flagsEfetivas = "flags_efetivas"
        case rotulo
        case trava
        case criadoEm = "criado_em"
        case manter
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        job = try c.decode(String.self, forKey: .job)
        pasta = try c.decode(String.self, forKey: .pasta)
        versaoDoPlano = try c.decode(Int.self, forKey: .versaoDoPlano)
        secoes = try c.decodeIfPresent(String.self, forKey: .secoes) ?? ""
        arquivos = try c.decodeIfPresent([String].self, forKey: .arquivos) ?? []
        // "v1", dos renders de antes da R9, é o mesmo motor sem flags (Propriedade 27): abre como o perfil único, sem mudar o arquivo
        let lido = try c.decodeIfPresent(String.self, forKey: .perfil) ?? Self.perfilNativo
        perfil = lido == "v1" ? Self.perfilNativo : lido
        flagsEfetivas = try c.decodeIfPresent([String].self, forKey: .flagsEfetivas) ?? []
        rotulo = try c.decodeIfPresent(String.self, forKey: .rotulo)
        trava = try c.decodeIfPresent(TravaDeSons.self, forKey: .trava)
        criadoEm = try c.decodeIfPresent(Date.self, forKey: .criadoEm)
        manter = try c.decodeIfPresent(Bool.self, forKey: .manter)
    }
}

/// O BPM e o tom (na notação Camelot) da música de um projeto, para a lista lateral.
public struct ResumoDaMusica: Codable, Hashable, Sendable {
    public var bpm: Double
    public var camelot: String

    public init(bpm: Double, camelot: String) {
        self.bpm = bpm
        self.camelot = camelot
    }

    public init(_ analise: Analise) {
        self.init(bpm: analise.bpm, camelot: analise.tonalidade.camelot)
    }

    /// "124 BPM · 8A"
    public var rotulo: String { "\(Int(bpm.rounded())) BPM · \(camelot)" }
}

/// Projeto persistido em `projeto.json` (Modelo 5).
public struct Projeto: Codable, Hashable, Sendable, Identifiable {
    public static let versaoFormatoAtual = 1

    public var versaoFormato: Int
    public var id: UUID
    public var nome: String
    public var criadoEm: Date
    public var atualizadoEm: Date
    public var musica: MusicaDoProjeto?
    public var stemsProntos: [String]
    public var samples: [String]
    public var opcoes: OpcoesDoProjeto
    public var versoesDoPlano: [VersaoDoPlano]
    public var versaoAtual: Int?
    public var renders: [RenderDoProjeto]
    /// O BPM e o tom da música, para a lista lateral sem abrir o projeto (item 4.5 do mapeamento de 22/12). Gravado quando a análise fica
    /// pronta; `nil` (e ausente do JSON) antes disso.
    public var resumo: ResumoDaMusica?

    public init(
        versaoFormato: Int = Projeto.versaoFormatoAtual,
        id: UUID = UUID(),
        nome: String,
        criadoEm: Date,
        atualizadoEm: Date,
        musica: MusicaDoProjeto? = nil,
        stemsProntos: [String] = [],
        samples: [String] = [],
        opcoes: OpcoesDoProjeto = OpcoesDoProjeto(),
        versoesDoPlano: [VersaoDoPlano] = [],
        versaoAtual: Int? = nil,
        renders: [RenderDoProjeto] = [],
        resumo: ResumoDaMusica? = nil
    ) {
        self.versaoFormato = versaoFormato
        self.id = id
        self.nome = nome
        self.criadoEm = criadoEm
        self.atualizadoEm = atualizadoEm
        self.musica = musica
        self.stemsProntos = stemsProntos
        self.samples = samples
        self.opcoes = opcoes
        self.versoesDoPlano = versoesDoPlano
        self.versaoAtual = versaoAtual
        self.renders = renders
        self.resumo = resumo
    }

    enum CodingKeys: String, CodingKey {
        case versaoFormato = "versao_formato"
        case id
        case nome
        case criadoEm = "criado_em"
        case atualizadoEm = "atualizado_em"
        case musica
        case stemsProntos = "stems_prontos"
        case samples
        case opcoes
        case versoesDoPlano = "versoes_do_plano"
        case versaoAtual = "versao_atual"
        case renders
        case resumo
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        versaoFormato = try c.decode(Int.self, forKey: .versaoFormato)
        guard versaoFormato == Self.versaoFormatoAtual else {
            throw ErroDePersistencia.versaoDeFormatoNaoSuportada(versaoFormato)
        }
        id = try c.decode(UUID.self, forKey: .id)
        nome = try c.decode(String.self, forKey: .nome)
        criadoEm = try c.decode(Date.self, forKey: .criadoEm)
        atualizadoEm = try c.decode(Date.self, forKey: .atualizadoEm)
        musica = try c.decodeIfPresent(MusicaDoProjeto.self, forKey: .musica)
        stemsProntos = try c.decodeIfPresent([String].self, forKey: .stemsProntos) ?? []
        samples = try c.decodeIfPresent([String].self, forKey: .samples) ?? []
        opcoes = try c.decodeIfPresent(OpcoesDoProjeto.self, forKey: .opcoes) ?? OpcoesDoProjeto()
        versoesDoPlano = try c.decodeIfPresent([VersaoDoPlano].self, forKey: .versoesDoPlano) ?? []
        versaoAtual = try c.decodeIfPresent(Int.self, forKey: .versaoAtual)
        renders = try c.decodeIfPresent([RenderDoProjeto].self, forKey: .renders) ?? []
        resumo = try? c.decodeIfPresent(ResumoDaMusica.self, forKey: .resumo)
        try validarCaminhos()
    }

    /// Valida todos os caminhos relativos à pasta do projeto. Rejeita caminhos vazios, absolutos (`/`) ou com `..`
    /// em qualquer componente; `musica.original` é excluído por ser apenas informativo.
    public func validarCaminhos() throws {
        if let musica {
            try Self.validarCaminhoRelativo(musica.arquivo, campo: "musica.arquivo")
        }
        for (i, stem) in stemsProntos.enumerated() {
            try Self.validarCaminhoRelativo(stem, campo: "stems_prontos[\(i)]")
        }
        for (i, sample) in samples.enumerated() {
            try Self.validarCaminhoRelativo(sample, campo: "samples[\(i)]")
        }
        for (i, versao) in versoesDoPlano.enumerated() {
            try Self.validarCaminhoRelativo(versao.arquivo, campo: "versoes_do_plano[\(i)].arquivo")
            if let partitura = versao.partitura { try Self.validarCaminhoRelativo(partitura, campo: "versoes_do_plano[\(i)].partitura") }
            if let trava = versao.trava {
                for (j, item) in trava.itens.enumerated() {
                    if !item.caminhoRelativo.isEmpty {
                        try Self.validarCaminhoRelativo(item.caminhoRelativo, campo: "versoes_do_plano[\(i)].trava.itens[\(j)].caminho_relativo")
                    }
                }
            }
        }
        for (i, render) in renders.enumerated() {
            try Self.validarCaminhoRelativo(render.pasta, campo: "renders[\(i)].pasta")
            for (j, arquivo) in render.arquivos.enumerated() {
                try Self.validarCaminhoRelativo(arquivo, campo: "renders[\(i)].arquivos[\(j)]")
            }
            if let trava = render.trava {
                for (j, item) in trava.itens.enumerated() {
                    if !item.caminhoRelativo.isEmpty {
                        try Self.validarCaminhoRelativo(item.caminhoRelativo, campo: "renders[\(i)].trava.itens[\(j)].caminho_relativo")
                    }
                }
            }
        }
    }

    /// Verifica se um caminho é estritamente relativo e seguro dentro da pasta do projeto.
    public static func validarCaminhoRelativo(_ caminho: String, campo: String) throws {
        guard !caminho.isEmpty,
              !caminho.hasPrefix("/"),
              !caminho.hasPrefix("\\"),
              !caminho.contains("\0")
        else {
            throw ErroDePersistencia.caminhoInvalido(campo: campo, caminho: caminho)
        }

        let componentes = caminho.split(whereSeparator: { $0 == "/" || $0 == "\\" })
        guard !componentes.isEmpty,
              !componentes.contains(".."),
              !(componentes.count == 1 && componentes[0] == ".")
        else {
            throw ErroDePersistencia.caminhoInvalido(campo: campo, caminho: caminho)
        }

        // Defesa em profundidade: a resolução padronizada não pode sair da base sintética.
        let base = URL(fileURLWithPath: "/projeto", isDirectory: true)
        let resolvido = URL(fileURLWithPath: caminho, relativeTo: base).standardizedFileURL.path(percentEncoded: false)
        guard resolvido.hasPrefix("/projeto/"), resolvido.count > "/projeto/".count else {
            throw ErroDePersistencia.caminhoInvalido(campo: campo, caminho: caminho)
        }
    }
}
