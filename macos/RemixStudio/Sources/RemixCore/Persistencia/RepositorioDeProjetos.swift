import Darwin
import Foundation

// Componente 8: persistência atômica de projetos em `~/Library/Application Support/RemixStudio/Projetos/<uuid>/`.

/// Contrato de persistência de projetos (Componente 8).
public protocol RepositorioDeProjetos: Sendable {
    func listar() async throws -> [Projeto]
    func criar(nome: String) async throws -> Projeto
    func carregar(_ id: Projeto.ID) async throws -> Projeto
    func salvar(_ projeto: Projeto) async throws
    func apagar(_ id: Projeto.ID) async throws
    func importarMusica(_ url: URL, em id: Projeto.ID) async throws -> Projeto
    func salvarVersaoDoPlano(
        _ plano: JSONValor,
        origem: OrigemDoPlano,
        planejador: String?,
        transporte: String?,
        modelo: String?,
        skills: [SkillRegistrada],
        flagsEfetivas: [String],
        reparos: [ReparoAplicado],
        partitura: Partitura?,
        letra: ResumoDaLetraNaVersao?,
        trava: TravaDeSons?,
        em id: Projeto.ID
    ) async throws -> VersaoDoPlano
}

public extension RepositorioDeProjetos {
    /// Sobrecarga curta do Componente 8 (sem metadados opcionais de LLM/skills, sem flags).
    func salvarVersaoDoPlano(_ plano: JSONValor, origem: OrigemDoPlano, em id: Projeto.ID) async throws -> VersaoDoPlano {
        try await salvarVersaoDoPlano(plano, origem: origem, planejador: nil, transporte: nil, modelo: nil, skills: [],
                                      flagsEfetivas: [], reparos: [], partitura: nil, letra: nil, trava: nil, em: id)
    }

    /// Sobrecarga de compatibilidade sem `trava`.
    func salvarVersaoDoPlano(
        _ plano: JSONValor,
        origem: OrigemDoPlano,
        planejador: String?,
        transporte: String?,
        modelo: String?,
        skills: [SkillRegistrada],
        flagsEfetivas: [String],
        reparos: [ReparoAplicado],
        partitura: Partitura?,
        letra: ResumoDaLetraNaVersao?,
        em id: Projeto.ID
    ) async throws -> VersaoDoPlano {
        try await salvarVersaoDoPlano(plano, origem: origem, planejador: planejador, transporte: transporte, modelo: modelo,
                                      skills: skills, flagsEfetivas: flagsEfetivas, reparos: reparos,
                                      partitura: partitura, letra: letra, trava: nil, em: id)
    }
}

/// Repositório de projetos em disco. Cada gravação escreve num arquivo temporário na mesma pasta e faz
/// `rename` atômico, removendo o temporário em caso de erro para nunca deixar arquivos pela metade.
public actor RepositorioDeProjetosEmDisco: RepositorioDeProjetos {
    public nonisolated let raiz: URL
    private let aoGravarTemporario: (@Sendable (URL) throws -> Void)?

    public static var raizPadrao: URL {
        URL.applicationSupportDirectory.appending(path: "RemixStudio/Projetos", directoryHint: .isDirectory)
    }

    /// `aoGravarTemporario` existe para testes simularem uma falha entre a escrita do temporário e o `rename`.
    public init(
        raiz: URL = RepositorioDeProjetosEmDisco.raizPadrao,
        aoGravarTemporario: (@Sendable (URL) throws -> Void)? = nil
    ) {
        self.raiz = raiz
        self.aoGravarTemporario = aoGravarTemporario
    }

    // MARK: Caminhos

    public nonisolated func pasta(de id: Projeto.ID) -> URL {
        raiz.appending(path: id.uuidString, directoryHint: .isDirectory)
    }

    public nonisolated func arquivoDoProjeto(_ id: Projeto.ID) -> URL {
        pasta(de: id).appending(path: "projeto.json")
    }

    public nonisolated func pastaDeFonte(_ id: Projeto.ID) -> URL {
        pasta(de: id).appending(path: "fonte", directoryHint: .isDirectory)
    }

    public nonisolated func pastaDeStems(_ id: Projeto.ID) -> URL {
        pasta(de: id).appending(path: "stems", directoryHint: .isDirectory)
    }

    public nonisolated func pastaDePlanos(_ id: Projeto.ID) -> URL {
        pasta(de: id).appending(path: "planos", directoryHint: .isDirectory)
    }

    /// A Letra Colada do projeto (feature da Letra, D2): fica fora do `projeto.json`, num `letra.txt` na pasta do projeto, como os stems.
    public nonisolated func arquivoDaLetra(_ id: Projeto.ID) -> URL {
        pasta(de: id).appending(path: "letra.txt")
    }

    /// O texto da Letra Colada, ou `nil` se não há arquivo (ou está ilegível).
    public nonisolated func lerLetraColada(_ id: Projeto.ID) -> String? {
        try? String(contentsOf: arquivoDaLetra(id), encoding: .utf8)
    }

    /// Grava a Letra Colada atomicamente.
    public func salvarLetraColada(_ texto: String, em id: Projeto.ID) throws {
        try gravarAtomicamente(Data(texto.utf8), em: arquivoDaLetra(id))
    }

    /// Remove o `letra.txt` do projeto, se existir.
    public func removerLetraColada(_ id: Projeto.ID) throws {
        let url = arquivoDaLetra(id)
        if FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) {
            do { try FileManager.default.removeItem(at: url) }
            catch { throw ErroDePersistencia.gravacao(arquivo: url.lastPathComponent, motivo: error.localizedDescription) }
        }
    }

    /// Resolve um caminho relativo dentro da pasta do projeto depois de validá-lo contra travessia.
    public nonisolated func resolverCaminho(_ relativo: String, campo: String = "caminho", em id: Projeto.ID) throws -> URL {
        try Projeto.validarCaminhoRelativo(relativo, campo: campo)
        return pasta(de: id).appendingPathComponent(relativo)
    }

    // MARK: JSON

    private static func codificador() -> JSONEncoder {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes]
        e.dateEncodingStrategy = .iso8601
        return e
    }

    private static func decodificador() -> JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }

    private static func agoraEmSegundos() -> Date {
        Date(timeIntervalSince1970: floor(Date().timeIntervalSince1970))
    }

    // MARK: Operações

    /// Os projetos que abrem. Um `projeto.json` corrompido ou de outro formato fica de fora (`ilegiveis()`), sem esconder os outros.
    public func listar() throws -> [Projeto] { try lerTodos().projetos }

    /// As pastas de projeto cujo `projeto.json` existe e não abre.
    public func ilegiveis() throws -> [Projeto.ID] { try lerTodos().ilegiveis }

    private func lerTodos() throws -> (projetos: [Projeto], ilegiveis: [Projeto.ID]) {
        let fm = FileManager.default
        guard fm.fileExists(atPath: raiz.path(percentEncoded: false)) else { return ([], []) }
        let entradas = try fm.contentsOfDirectory(at: raiz, includingPropertiesForKeys: [.isDirectoryKey])
        var projetos: [Projeto] = [], ilegiveis: [Projeto.ID] = []
        for entrada in entradas {
            guard let id = UUID(uuidString: entrada.lastPathComponent) else { continue }
            let arquivo = arquivoDoProjeto(id)
            guard fm.fileExists(atPath: arquivo.path(percentEncoded: false)) else { continue }
            do { projetos.append(try carregar(id)) } catch { ilegiveis.append(id) }
        }
        let ordenados = projetos.sorted {
            if $0.atualizadoEm != $1.atualizadoEm { return $0.atualizadoEm > $1.atualizadoEm }
            return $0.id.uuidString < $1.id.uuidString
        }
        return (ordenados, ilegiveis)
    }

    public func criar(nome: String) throws -> Projeto {
        let agora = Self.agoraEmSegundos()
        let projeto = Projeto(nome: nome, criadoEm: agora, atualizadoEm: agora)
        try salvar(projeto)
        return projeto
    }

    public func carregar(_ id: Projeto.ID) throws -> Projeto {
        let url = arquivoDoProjeto(id)
        guard FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) else {
            throw ErroDePersistencia.naoEncontrado(id)
        }
        let dados: Data
        do {
            dados = try Data(contentsOf: url)
        } catch {
            throw ErroDePersistencia.leitura(arquivo: url.lastPathComponent, motivo: error.localizedDescription)
        }
        do {
            var projeto = try Self.decodificador().decode(Projeto.self, from: dados)
            // A pasta identifica o projeto mesmo quando o JSON veio de outra pasta.
            projeto.id = id
            return projeto
        } catch let erro as ErroDePersistencia {
            throw erro
        } catch {
            throw ErroDePersistencia.leitura(arquivo: url.lastPathComponent, motivo: error.localizedDescription)
        }
    }

    public func salvar(_ projeto: Projeto) throws {
        guard projeto.versaoFormato == Projeto.versaoFormatoAtual else {
            throw ErroDePersistencia.versaoDeFormatoNaoSuportada(projeto.versaoFormato)
        }
        try projeto.validarCaminhos()
        let destino = arquivoDoProjeto(projeto.id)
        let dados: Data
        do {
            dados = try Self.codificador().encode(projeto)
        } catch {
            throw ErroDePersistencia.gravacao(arquivo: destino.lastPathComponent, motivo: error.localizedDescription)
        }
        try gravarAtomicamente(dados, em: destino)
    }

    /// Lê, muda e grava o projeto sem suspender no meio: a fila de jobs e as telas mexem no mesmo `projeto.json` e um `carregar` seguido
    /// de `salvar` em duas chamadas perderia a gravação que entrasse entre elas.
    @discardableResult
    public func atualizar(_ id: Projeto.ID, _ mudar: @Sendable (inout Projeto) throws -> Void) throws -> Projeto {
        var projeto = try carregar(id)
        try mudar(&projeto)
        projeto.id = id
        projeto.atualizadoEm = Self.agoraEmSegundos()
        try salvar(projeto)
        return projeto
    }

    public func apagar(_ id: Projeto.ID) throws {
        let url = pasta(de: id)
        guard FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) else {
            throw ErroDePersistencia.naoEncontrado(id)
        }
        try FileManager.default.removeItem(at: url)
    }

    // MARK: Retenção dos renders (itens 2.1 e 2.2 do mapeamento de 22/12)

    /// Os bytes que compactar os renders antigos deste projeto liberaria, mantendo completos os `manterCompletos` mais novos e os marcados.
    public func bytesCompactaveis(_ id: Projeto.ID, manterCompletos: Int) throws -> Int64 {
        let projeto = try carregar(id)
        return RetencaoDeRenders.bytesCompactaveis(RetencaoDeRenders.compactaveis(projeto.renders, manterCompletos: manterCompletos),
                                                   pastaDoProjeto: pasta(de: id))
    }

    /// Tira os stems e o Atmos dos renders antigos deste projeto e atualiza o registro deles.
    @discardableResult
    public func compactarRenders(_ id: Projeto.ID, manterCompletos: Int) throws -> ResumoDaRetencao {
        var resumo = ResumoDaRetencao()
        let pastaDoProjeto = pasta(de: id)
        let projeto = try carregar(id)
        let alvos = Set(RetencaoDeRenders.compactaveis(projeto.renders, manterCompletos: manterCompletos).map(\.job))
        guard !alvos.isEmpty else { return resumo }
        var novos = projeto.renders
        for (i, render) in novos.enumerated() where alvos.contains(render.job) {
            let (compactado, liberados) = RetencaoDeRenders.compactar(render, pastaDoProjeto: pastaDoProjeto)
            guard liberados > 0 else { continue }
            novos[i] = compactado
            resumo.rendersCompactados += 1
            resumo.bytesLiberados += liberados
        }
        guard resumo.rendersCompactados > 0 else { return resumo }
        let registros = novos
        _ = try atualizar(id) { $0.renders = registros }
        return resumo
    }

    /// `bytesCompactaveis` somado em todos os projetos (um projeto ilegível fica de fora).
    public func bytesCompactaveisEmTodos(manterCompletos: Int) -> Int64 {
        idsNaPasta().reduce(0) { $0 + ((try? bytesCompactaveis($1, manterCompletos: manterCompletos)) ?? 0) }
    }

    /// `compactarRenders` em todos os projetos (um projeto ilegível fica de fora).
    public func compactarRendersEmTodos(manterCompletos: Int) -> ResumoDaRetencao {
        var resumo = ResumoDaRetencao()
        for id in idsNaPasta() {
            guard let parcial = try? compactarRenders(id, manterCompletos: manterCompletos) else { continue }
            resumo.rendersCompactados += parcial.rendersCompactados
            resumo.bytesLiberados += parcial.bytesLiberados
        }
        return resumo
    }

    /// Marca (ou desmarca) um render para manter completo: a compactação não toca nele.
    @discardableResult
    public func marcarParaManter(_ id: Projeto.ID, job: String, _ manter: Bool) throws -> Projeto {
        try atualizar(id) { projeto in
            guard let i = projeto.renders.firstIndex(where: { $0.job == job }) else { return }
            projeto.renders[i].manter = manter ? true : nil
        }
    }

    /// Os ids das pastas de projeto na raiz.
    private func idsNaPasta() -> [Projeto.ID] {
        let itens = (try? FileManager.default.contentsOfDirectory(at: raiz, includingPropertiesForKeys: nil)) ?? []
        return itens.compactMap { UUID(uuidString: $0.lastPathComponent) }
    }

    /// Manda a pasta do projeto para o Lixo do Finder e devolve onde ela foi parar, para o Desfazer da tela (item 4.6 do mapeamento de 22/12).
    /// `apagar` continua apagando de vez (os testes e as pastas temporárias não passam pelo Lixo).
    public func moverParaOLixo(_ id: Projeto.ID) throws -> URL {
        let url = pasta(de: id)
        guard FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) else {
            throw ErroDePersistencia.naoEncontrado(id)
        }
        return try Lixo.mover(url)
    }

    /// Devolve do Lixo a pasta de um projeto mandado para lá por `moverParaOLixo`.
    public func restaurarDoLixo(_ noLixo: URL, id: Projeto.ID) throws {
        try Lixo.restaurar(noLixo, para: pasta(de: id))
    }

    /// Onde ficam os stems prontos da música anterior: fora de `stems/`, que a busca de stems lê antes dos caches.
    static let pastaDosStemsAnteriores = "stems-anteriores"

    /// Copia a música para `fonte/`. Trocar por outra (chave diferente) tira do projeto o que era da anterior: os stems prontos vão para
    /// `stems-anteriores/` e o BPM e o tom da lista somem. Se a gravação falha, a música e os stems de antes voltam ao lugar.
    public func importarMusica(_ url: URL, em id: Projeto.ID) throws -> Projeto {
        var projeto = try carregar(id)
        let nomeArquivo = url.lastPathComponent
        let caminhoRelativo = "fonte/\(nomeArquivo)"
        try Projeto.validarCaminhoRelativo(caminhoRelativo, campo: "musica.arquivo")

        let chave = try chaveDaMusica(url)
        let destino = pastaDeFonte(id).appending(path: nomeArquivo)
        let trocou = projeto.musica.map { $0.chave != chave } ?? false
        let stems = pasta(de: id).appending(path: "stems", directoryHint: .isDirectory)
        let guardados = pasta(de: id).appending(path: Self.pastaDosStemsAnteriores, directoryHint: .isDirectory)
        // a música de antes pode ter o mesmo nome da nova: fica de lado até o projeto.json estar gravado
        let fonteAnterior = pastaDeFonte(id).appending(path: ".\(nomeArquivo).\(UUID().uuidString).anterior")
        var afastados: [(lugar: URL, guardado: URL)] = []
        func afastar(_ lugar: URL, para guardado: URL) throws {
            guard FileManager.default.fileExists(atPath: lugar.path) else { return }
            do { try FileManager.default.moveItem(at: lugar, to: guardado) } catch {
                throw ErroDePersistencia.gravacao(arquivo: lugar.lastPathComponent, motivo: error.localizedDescription)
            }
            afastados.append((lugar, guardado))
        }
        // os stems já guardados de uma troca anterior só dão lugar aos novos depois de tudo gravado
        let stemsAfastados = pasta(de: id).appending(path: ".stems.\(UUID().uuidString).anterior", directoryHint: .isDirectory)
        do {
            if trocou, url.resolvingSymlinksInPath() != destino.resolvingSymlinksInPath() { try afastar(destino, para: fonteAnterior) }
            try Self.copiarAtomicamente(de: url, para: destino, aoGravarTemporario: aoGravarTemporario)
            projeto.musica = MusicaDoProjeto(
                arquivo: caminhoRelativo,
                original: url.path(percentEncoded: false),
                chave: chave
            )
            if trocou {
                try afastar(stems, para: stemsAfastados)
                projeto.stemsProntos = []
                projeto.resumo = nil
                if TipoDeSeparador(salvo: projeto.opcoes.separador) == .stemsProntos { projeto.opcoes.separador = TipoDeSeparador.demucsNativo.salvo }
            }
            projeto.atualizadoEm = Self.agoraEmSegundos()
            try salvar(projeto)
        } catch {
            for item in afastados.reversed() {
                try? FileManager.default.removeItem(at: item.lugar)
                try? FileManager.default.moveItem(at: item.guardado, to: item.lugar)
            }
            throw error
        }
        try? FileManager.default.removeItem(at: fonteAnterior)
        if FileManager.default.fileExists(atPath: stemsAfastados.path) {
            try? FileManager.default.removeItem(at: guardados)
            try? FileManager.default.moveItem(at: stemsAfastados, to: guardados)
        }
        return projeto
    }

    public func salvarVersaoDoPlano(
        _ plano: JSONValor,
        origem: OrigemDoPlano,
        planejador: String? = nil,
        transporte: String? = nil,
        modelo: String? = nil,
        skills: [SkillRegistrada] = [],
        flagsEfetivas: [String] = [],
        reparos: [ReparoAplicado] = [],
        partitura: Partitura? = nil,
        letra: ResumoDaLetraNaVersao? = nil,
        trava: TravaDeSons? = nil,
        em id: Projeto.ID
    ) throws -> VersaoDoPlano {
        var projeto = try carregar(id)
        let numero = (projeto.versoesDoPlano.map(\.numero).max() ?? 0) + 1
        let prefixo = String(numero)
        let numeroFormatado = prefixo.count < 4 ? String(repeating: "0", count: 4 - prefixo.count) + prefixo : prefixo
        let nomeArquivo = "\(numeroFormatado)-\(origem.rawValue).json"
        let caminhoRelativo = "planos/\(nomeArquivo)"
        try Projeto.validarCaminhoRelativo(caminhoRelativo, campo: "versoes_do_plano.arquivo")

        let texto = EscritorJSON.escrever(plano, indentacao: 2)
        let destinoPlano = pastaDePlanos(id).appending(path: nomeArquivo)
        try gravarAtomicamente(Data(texto.utf8), em: destinoPlano)

        // Tarefa 46.2: toda versão leva a partitura ao lado do plano; sem a do agente, a derivada do plano (se ele decodifica e tem seções)
        var caminhoDaPartitura: String?
        var destinoDaPartitura: URL?
        if let partitura = partitura ?? Self.partituraDerivada(de: plano) {
            let nome = "\(numeroFormatado)-\(origem.rawValue).partitura.json"
            let relativo = "planos/\(nome)"
            try Projeto.validarCaminhoRelativo(relativo, campo: "versoes_do_plano.partitura")
            let destino = pastaDePlanos(id).appending(path: nome)
            do {
                try gravarAtomicamente(Data(EscritorJSON.escrever(partitura.paraJSON(), indentacao: 2).utf8), em: destino)
            } catch {
                try? FileManager.default.removeItem(at: destinoPlano)
                throw error
            }
            caminhoDaPartitura = relativo
            destinoDaPartitura = destino
        }

        let agora = Self.agoraEmSegundos()
        let versao = VersaoDoPlano(
            numero: numero,
            arquivo: caminhoRelativo,
            origem: origem,
            planejador: planejador,
            transporte: transporte,
            modelo: modelo,
            skills: skills,
            flagsEfetivas: flagsEfetivas,
            reparos: reparos,
            partitura: caminhoDaPartitura,
            letra: letra,
            trava: trava,
            criadoEm: agora
        )
        projeto.versoesDoPlano.append(versao)
        projeto.versaoAtual = numero
        projeto.atualizadoEm = agora
        do {
            try salvar(projeto)
        } catch {
            try? FileManager.default.removeItem(at: destinoPlano)
            if let destinoDaPartitura { try? FileManager.default.removeItem(at: destinoDaPartitura) }
            throw error
        }
        return versao
    }

    /// A partitura que o app deriva de um plano sem agente; nula se o plano não decodifica ou não tem seções.
    static func partituraDerivada(de plano: JSONValor) -> Partitura? {
        guard let decodificado = try? Plano(json: plano), !decodificado.secoes.isEmpty else { return nil }
        return Partitura.derivar(de: decodificado)
    }

    /// A partitura de uma versão: a gravada ao lado do plano, ou, numa versão sem ela (as de antes da 46), a derivada do plano na hora.
    public func carregarPartitura(versao numero: Int, em id: Projeto.ID) throws -> Partitura {
        let projeto = try carregar(id)
        guard let versao = projeto.versoesDoPlano.first(where: { $0.numero == numero }) else {
            throw ErroDePersistencia.leitura(arquivo: "versão \(numero)", motivo: "versão não encontrada no projeto")
        }
        guard let caminho = versao.partitura else {
            guard let derivada = Self.partituraDerivada(de: try carregarPlano(versao: numero, em: id)) else {
                throw ErroDePersistencia.leitura(arquivo: versao.arquivo, motivo: "o plano não tem seções para derivar a partitura")
            }
            return derivada
        }
        let url = try resolverCaminho(caminho, campo: "versoes_do_plano.partitura", em: id)
        do {
            return try Partitura(json: LeitorJSON.ler(String(contentsOf: url, encoding: .utf8)))
        } catch {
            throw ErroDePersistencia.leitura(arquivo: url.lastPathComponent, motivo: error.localizedDescription)
        }
    }

    /// Lê o JSON de uma versão salva do plano usando `LeitorJSON`, validando o caminho relativo antes de abrir.
    public func carregarPlano(versao numero: Int, em id: Projeto.ID) throws -> JSONValor {
        let projeto = try carregar(id)
        guard let versao = projeto.versoesDoPlano.first(where: { $0.numero == numero }) else {
            throw ErroDePersistencia.leitura(arquivo: "versão \(numero)", motivo: "versão não encontrada no projeto")
        }
        let url = try resolverCaminho(versao.arquivo, campo: "versoes_do_plano.arquivo", em: id)
        do {
            let texto = try String(contentsOf: url, encoding: .utf8)
            return try LeitorJSON.ler(texto)
        } catch {
            throw ErroDePersistencia.leitura(arquivo: url.lastPathComponent, motivo: error.localizedDescription)
        }
    }

    // MARK: Gravação atômica

    private func gravarAtomicamente(_ dados: Data, em destino: URL) throws {
        try Self.substituir(destino, aoGravarTemporario: aoGravarTemporario) {
            try dados.write(to: $0)
        }
    }

    static func copiarAtomicamente(de origem: URL, para destino: URL, aoGravarTemporario: (@Sendable (URL) throws -> Void)? = nil) throws {
        try substituir(destino, aoGravarTemporario: aoGravarTemporario) {
            try FileManager.default.copyItem(at: origem, to: $0)
        }
    }

    static func substituir<T>(_ destino: URL, aoGravarTemporario: (@Sendable (URL) throws -> Void)? = nil,
                              escrever: (URL) throws -> T) throws -> T {
        let pastaDestino = destino.deletingLastPathComponent()
        let nome = destino.lastPathComponent
        do {
            try FileManager.default.createDirectory(at: pastaDestino, withIntermediateDirectories: true)
        } catch {
            throw ErroDePersistencia.gravacao(arquivo: nome, motivo: error.localizedDescription)
        }

        let temporario = pastaDestino.appending(path: ".\(nome).\(UUID().uuidString).tmp")
        do {
            let resultado = try escrever(temporario)
            try aoGravarTemporario?(destino)
            try renomearAtomicamente(origem: temporario, destino: destino)
            return resultado
        } catch let erro as ErroDePersistencia {
            try? FileManager.default.removeItem(at: temporario)
            throw erro
        } catch {
            try? FileManager.default.removeItem(at: temporario)
            throw ErroDePersistencia.gravacao(arquivo: nome, motivo: error.localizedDescription)
        }
    }

    private static func renomearAtomicamente(origem: URL, destino: URL) throws {
        let origemPath = origem.path(percentEncoded: false)
        let destinoPath = destino.path(percentEncoded: false)
        if Darwin.rename(origemPath, destinoPath) != 0 {
            let codigo = errno
            let motivo = String(cString: strerror(codigo))
            throw ErroDePersistencia.gravacao(arquivo: destino.lastPathComponent, motivo: motivo)
        }
    }
}
