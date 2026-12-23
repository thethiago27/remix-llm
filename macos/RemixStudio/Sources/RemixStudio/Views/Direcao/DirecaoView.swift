import RemixCore
import SwiftUI

/// Preparo ▸ Direção: os estilos prontos (preenchem pedido, estilo e BPM), o pedido principal e o prompt extra.
struct SecaoDaDirecao: View {
    @Environment(EstudioStore.self) private var estudio

    var body: some View {
        @Bindable var estudio = estudio
        Section {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: Tema.micro)], alignment: .leading, spacing: Tema.micro) {
                ForEach(ChipDeDirecao.todos) { chip in
                    // o estilo que está valendo fica marcado; editar o pedido tira a marca (item 4.3 do mapeamento de 22/12)
                    let ativo = chip.ativo(em: estudio.opcoes)
                    Toggle(isOn: Binding(get: { ativo }, set: { _ in chip.aplicar(em: &estudio.opcoes) })) {
                        Text(chip.rotulo).lineLimit(1).frame(maxWidth: .infinity)
                    }
                    .toggleStyle(.button).controlSize(.small)
                    .help(chip.pedido)
                    .accessibilityValue(ativo ? "escolhido" : "")
                }
            }
            TextField("Pedido", text: $estudio.opcoes.pedido, prompt: Text("Descreva o remix: estilo, clima, energia"), axis: .vertical)
                .lineLimit(3...8)
            TextField("Prompt extra", text: $estudio.opcoes.promptExtra, prompt: Text("Opcional"), axis: .vertical)
                .lineLimit(1...4)
        } header: {
            Text("Direção")
        } footer: {
            Ajuda(ChipDeDirecao.todos.first { $0.ativo(em: estudio.opcoes) }.map { "\($0.rotulo) a \(Int($0.bpm)) BPM. Editar o pedido tira a marca do estilo." }
                  ?? "Os estilos preenchem o pedido, o estilo e o BPM; depois é só ajustar o texto.")
        }
    }
}

/// Preparo ▸ Planejador: quem escreve o plano (Automático, Gemini, Gemini v2, Claude, Meta ou Regras), o estilo e o BPM nas regras, e o modelo
/// e os níveis aceitos no Gemini.
struct SecaoDoPlanejador: View {
    @Environment(EstudioStore.self) private var estudio
    @Environment(ChavesDosProvedores.self) private var chaves
    @State private var temChave = true
    @State private var temChaveMeta = true
    @State private var outroModelo = ""
    /// O modelo, o ID e o raciocínio ficam recolhidos: na coluna do preparo, quem escreve o plano basta (item 4.4 do mapeamento de 22/12).
    @AppStorage("preparo.detalhesDoModelo") private var mostrarDetalhes = false

    var body: some View {
        @Bindable var estudio = estudio
        Section {
            Picker("Planejador", selection: $estudio.opcoes.planejador) {
                Text("Automático").tag(TipoDePlanejador.automatico)
                Divider()
                Text("Gemini").tag(TipoDePlanejador.gemini)
                Text("Gemini v2 (skills e ferramentas)").tag(TipoDePlanejador.geminiV2)
                Text("Claude (Claude Code)").tag(TipoDePlanejador.claudeCode)
                Text("Meta").tag(TipoDePlanejador.meta)
                Divider()
                Text("Regras (sem IA)").tag(TipoDePlanejador.regras)
            }
            switch estudio.opcoes.planejador {
            case .automatico:
                Ajuda("Usa o Gemini clássico quando há chave em Ajustes ▸ Gemini, senão as regras. O v2 só roda quando escolhido.")
            case .regras:
                Picker("Estilo", selection: $estudio.opcoes.estilo) {
                    ForEach(PlanejadorPorRegras.estilos, id: \.self) { Text($0).tag($0) }
                }
                TextField("BPM alvo", value: $estudio.opcoes.bpmAlvo, format: .number)
            case .claudeCode:
                Ajuda("Pelo seu Claude Code (assinatura), com as mesmas skills e ferramentas do Gemini v2. O modelo e o esforço ficam em "
                      + "Ajustes ▸ Qualidade.")
                    .help("Modelo \(estudio.ajustesDaQualidade.modeloClaude.rotulo), esforço "
                          + "\(estudio.ajustesDaQualidade.esforcoClaude?.rawValue ?? "padrão do modelo").")
                if let situacao = estudio.situacaoDoClaude, !situacao.pronto {
                    Aviso(texto: situacao.avisoDeCobranca ?? situacao.linhaDoLogin)
                }
            case .meta:
                Ajuda("Pela Meta, com as mesmas skills e ferramentas do v2. Os modelos de planejamento e de revisão ficam em Ajustes ▸ Meta.")
                    .help("Planejamento: \(CatalogoMeta.buscar(estudio.ajustesDaQualidade.modeloMeta)?.nome ?? estudio.ajustesDaQualidade.modeloMeta) "
                          + "(\(estudio.ajustesDaQualidade.esforcoMeta?.rawValue ?? "padrão")); revisão: "
                          + "\(CatalogoMeta.buscar(estudio.ajustesDaQualidade.modeloRevisaoMeta)?.nome ?? estudio.ajustesDaQualidade.modeloRevisaoMeta) "
                          + "(\(estudio.ajustesDaQualidade.esforcoRevisaoMeta?.rawValue ?? "padrão")).")
                if !temChaveMeta { Aviso(texto: ErroMeta.mensagemSemChave, simbolo: "key.slash") }
            case .gemini, .geminiV2:
                if estudio.opcoes.planejador == .geminiV2 {
                    Ajuda("O modelo carrega as skills de produção e roda o lint, as prévias e o verificador dentro do orçamento de Ajustes ▸ Qualidade.")
                }
                if !temChave { Aviso(texto: ErroGemini.mensagemSemChave, simbolo: "key.slash") }
                DisclosureGroup(isExpanded: $mostrarDetalhes) {
                    modelo
                    nivel
                } label: {
                    LabeledContent("Modelo e raciocínio", value: mostrarDetalhes ? "" : resumoDoModelo)
                }
            }
        } header: {
            Text("Planejador")
        }
        .task(id: estudio.opcoes.planejador) {
            // o Keychain só é lido quando o usuário escolhe o provedor correspondente
            if estudio.opcoes.planejador == .gemini || estudio.opcoes.planejador == .geminiV2 { temChave = chaves.gemini.temChave() }
            if estudio.opcoes.planejador == .meta { temChaveMeta = chaves.meta.temChave() }
            // o `claude` só é consultado (versão e login, sem gastar a cota) quando o usuário escolhe o Claude
            if estudio.opcoes.planejador == .claudeCode, estudio.situacaoDoClaude == nil { await estudio.verificarOClaude() }
        }
    }

    private var modeloEscolhido: ModeloGemini? { CatalogoGemini.buscar(estudio.opcoes.modelo ?? CatalogoGemini.idPadrao) }

    /// O modelo e o raciocínio numa linha, para o grupo recolhido.
    private var resumoDoModelo: String {
        let nome = modeloEscolhido?.nome ?? (estudio.opcoes.modelo ?? CatalogoGemini.idPadrao)
        return estudio.opcoes.nivel.map { "\(nome) · \($0.rawValue)" } ?? nome
    }

    @ViewBuilder private var modelo: some View {
        @Bindable var estudio = estudio
        Picker("Modelo", selection: Binding(
            get: { modeloEscolhido == nil ? "outro" : (estudio.opcoes.modelo ?? CatalogoGemini.idPadrao) },
            set: { novo in
                estudio.opcoes.modelo = novo == "outro" ? (outroModelo.isEmpty ? "gemini-" : outroModelo) : novo
                if let m = CatalogoGemini.buscar(novo), let n = estudio.opcoes.nivel, !m.aceita(n) { estudio.opcoes.nivel = nil }
            })) {
            ForEach(CatalogoGemini.modelos) { Text($0.nome).tag($0.id) }
            Text("Outro ID gemini-…").tag("outro")
        }
        if modeloEscolhido == nil {
            TextField("ID do modelo", text: Binding(get: { estudio.opcoes.modelo ?? "" },
                                                    set: { outroModelo = $0; estudio.opcoes.modelo = $0 }),
                      prompt: Text("gemini-…"))
        } else if let descricao = modeloEscolhido?.descricao {
            Ajuda(descricao)
        }
    }

    @ViewBuilder private var nivel: some View {
        @Bindable var estudio = estudio
        Picker("Raciocínio", selection: $estudio.opcoes.nivel) {
            Text("Padrão do modelo").tag(NivelDeRaciocinio?.none)
            ForEach(modeloEscolhido?.niveisOferecidos ?? NivelDeRaciocinio.allCases, id: \.self) { Text($0.rawValue).tag(Optional($0)) }
        }
    }
}

/// Preparo ▸ Saída: preview parcial, loop de crítica, o que exportar junto e o verificador. As flags do motor ficam no inspetor ▸ Motor.
struct SecaoDaSaida: View {
    @Environment(EstudioStore.self) private var estudio

    var body: some View {
        @Bindable var estudio = estudio
        let planejadorV2 = [.geminiV2, .claudeCode, .meta].contains(estudio.opcoes.planejador)
        Section {
            PreviewParcial()
            Toggle("Exportar MIDI", isOn: $estudio.opcoes.exportarMIDI)
            Toggle("Exportar stems", isOn: $estudio.opcoes.exportarStems)
            Toggle(isOn: $estudio.opcoes.exportarAtmos) {
                Text("Exportar Dolby Atmos")
                Text("ADM BWF, bed 7.1.2 e 12 objetos a −18 LUFS, para o Logic Pro")
            }
            Toggle(isOn: $estudio.opcoes.verificar) {
                Text("Verificar o render")
                Text("Confere o render inteiro nos portões, com até 2 reparos")
            }
            Toggle("Loop de crítica (LLM)", isOn: $estudio.opcoes.revisar)
                .disabled(planejadorV2)
        } header: {
            Text("Saída")
        } footer: {
            if planejadorV2 {
                Ajuda("Com Gemini v2, Claude e Meta, o verificador confere sempre o render inteiro e a revisão é a do v2; o loop de crítica não roda.")
            }
        }
    }
}

/// Inspetor ▸ Motor: cada flag do catálogo do motor com o sintoma-alvo e o estado. O motor tem um perfil só desde a R9 (decisão do usuário em
/// 01/12/2026): sem flags, o render é a linha de base do A/B de cada flag.
struct FlagsDoMotorView: View {
    @Binding var flags: Set<FlagDoMotor.ID>
    @State private var catalogo = Result { try MotorNativo.catalogoDeFlags() }

    var body: some View {
        switch catalogo {
        case .failure(let erro):
            Aviso(texto: Pipeline.descrever(erro))
        case .success(let doMotor):
            VStack(alignment: .leading, spacing: Tema.espaco) {
                if doMotor.isEmpty {
                    Ajuda("O catálogo do motor ainda não tem flags: o render sai sem correções.")
                }
                ForEach(doMotor) { flag in
                    Toggle(isOn: ligada(flag.id)) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(flag.id).font(Tema.codigo)
                            Text("Sintoma \(flag.rotuloDosSintomas) · \(flag.estado.rotulo)").font(Tema.legenda).foregroundStyle(.secondary)
                        }
                    }
                    .toggleStyle(.checkbox)
                }
                ForEach(FlagDoMotor.foraDoCatalogo(flags, catalogo: doMotor), id: \.self) { id in
                    Toggle(isOn: ligada(id)) {
                        Text("\(id): fora do catálogo do motor; desligue para renderizar").foregroundStyle(Tema.atencao)
                    }
                    .toggleStyle(.checkbox)
                }
            }
        }
    }

    private func ligada(_ id: FlagDoMotor.ID) -> Binding<Bool> {
        Binding(get: { flags.contains(id) }, set: { ligar in
            if ligar { flags.insert(id) } else { flags.remove(id) }
        })
    }
}

/// Preparo ▸ Saída ▸ Preview parcial: com um plano, as seções dele para ligar e desligar com um clique (item 4.2 do mapeamento de 22/12);
/// sem plano, o texto de antes ("build,drop" ou "2,3"). Nenhuma escolhida é a música inteira.
private struct PreviewParcial: View {
    @Environment(EstudioStore.self) private var estudio

    var body: some View {
        @Bindable var estudio = estudio
        let nomes = estudio.nomesDasSecoesDoPlano
        if nomes.isEmpty {
            TextField("Preview parcial", text: $estudio.opcoes.secoes, prompt: Text("build,drop ou 2,3"))
        } else {
            let escolhidas = SelecaoDePreview.indices(de: estudio.opcoes.secoes, nomes: nomes)
            LabeledContent("Preview parcial") {
                VStack(alignment: .trailing, spacing: Tema.micro) {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 76), spacing: Tema.micro)], alignment: .trailing, spacing: Tema.micro) {
                        ForEach(Array(nomes.enumerated()), id: \.offset) { indice, nome in
                            Toggle(isOn: Binding(get: { escolhidas.contains(indice) },
                                                 set: { _ in estudio.opcoes.secoes = SelecaoDePreview.alternar(indice, em: estudio.opcoes.secoes,
                                                                                                                   nomes: nomes) })) {
                                Text("\(indice + 1) \(nome)").lineLimit(1)
                            }
                            .toggleStyle(.button).controlSize(.small)
                            .help("Renderizar só as seções marcadas")
                        }
                    }
                    Text(escolhidas.isEmpty ? "Música inteira" : "\(escolhidas.count) de \(nomes.count) seções")
                        .font(Tema.legenda).foregroundStyle(.secondary)
                }
            }
            .onAppear {
                // um filtro antigo por nome passa a números, para casar com os botões
                let normalizado = SelecaoDePreview.texto(de: escolhidas)
                if normalizado != estudio.opcoes.secoes, !escolhidas.isEmpty || estudio.opcoes.secoes.isEmpty == false {
                    estudio.opcoes.secoes = normalizado
                }
            }
        }
    }
}
