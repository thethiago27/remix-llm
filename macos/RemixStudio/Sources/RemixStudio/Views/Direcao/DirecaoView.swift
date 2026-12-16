import RemixCore
import SwiftUI

/// Direção: os 6 chips da GUI (preenchem pedido, estilo e BPM), o pedido principal e o prompt extra.
struct DirecaoView: View {
    @Environment(EstudioStore.self) private var estudio

    var body: some View {
        @Bindable var estudio = estudio
        Cartao(titulo: "Direção") {
            FlowDeChips(chips: ChipDeDirecao.todos) { chip in chip.aplicar(em: &estudio.opcoes) }
            Text("Pedido principal").font(Tema.legenda).foregroundStyle(.secondary)
            TextEditor(text: $estudio.opcoes.pedido)
                .font(.body).frame(minHeight: 60)
                .scrollContentBackground(.hidden).background(.background.opacity(0.6), in: RoundedRectangle(cornerRadius: 6))
            TextField("Prompt extra (opcional)", text: $estudio.opcoes.promptExtra, axis: .vertical)
                .lineLimit(1...4)
        }
    }
}

private struct FlowDeChips: View {
    let chips: [ChipDeDirecao]
    let aoEscolher: (ChipDeDirecao) -> Void

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 110), spacing: Tema.espacoPequeno)], alignment: .leading, spacing: Tema.espacoPequeno) {
            ForEach(chips) { chip in
                Button(chip.rotulo) { aoEscolher(chip) }
                    .buttonStyle(.bordered).controlSize(.small)
                    .help(chip.pedido)
            }
        }
    }
}

/// Planejador: Automático, Gemini, Gemini v2 (skills e ferramentas, tarefa 40.6) ou Regras; estilo e BPM alvo nas regras; modelo e só os níveis
/// aceitos no Gemini.
struct PlanejadorView: View {
    @Environment(EstudioStore.self) private var estudio
    @Environment(ChavesDosProvedores.self) private var chaves
    @State private var temChave = true
    @State private var temChaveMeta = true
    @State private var outroModelo = ""

    var body: some View {
        @Bindable var estudio = estudio
        Cartao(titulo: "Planejador") {
            Picker("Planejador", selection: $estudio.opcoes.planejador) {
                Text("Automático").tag(TipoDePlanejador.automatico)
                Text("Gemini").tag(TipoDePlanejador.gemini)
                Text("Gemini v2").tag(TipoDePlanejador.geminiV2).help("Gemini v2 (skills e ferramentas)")
                Text("Claude").tag(TipoDePlanejador.claudeCode).help("Claude pelo seu Claude Code (assinatura)")
                Text("Meta").tag(TipoDePlanejador.meta).help("Meta Model API (Muse Wonder + Muse Ember)")
                Text("Regras").tag(TipoDePlanejador.regras)
            }
            .pickerStyle(.segmented).labelsHidden()
            switch estudio.opcoes.planejador {
            case .automatico:
                Text("Usa o Gemini clássico quando há chave em Ajustes ▸ Gemini, senão as regras. O v2 só roda quando escolhido.")
                    .font(Tema.legenda).foregroundStyle(.secondary)
            case .regras:
                Picker("Estilo", selection: $estudio.opcoes.estilo) {
                    ForEach(PlanejadorPorRegras.estilos, id: \.self) { Text($0).tag($0) }
                }
                TextField("BPM alvo", value: $estudio.opcoes.bpmAlvo, format: .number)
            case .claudeCode:
                Text("Claude pelo seu Claude Code (assinatura): as mesmas skills, ferramentas e orçamento do Gemini v2, sem áudio. "
                     + "Modelo \(estudio.ajustesDaQualidade.modeloClaude.rotulo), esforço "
                     + "\(estudio.ajustesDaQualidade.esforcoClaude?.rawValue ?? "padrão do modelo"); troque em Ajustes ▸ Qualidade ▸ Claude Code.")
                    .font(Tema.legenda).foregroundStyle(.secondary)
                if let situacao = estudio.situacaoDoClaude, !situacao.pronto {
                    Label(situacao.avisoDeCobranca ?? situacao.linhaDoLogin, systemImage: "exclamationmark.triangle")
                        .font(Tema.legenda).foregroundStyle(.orange)
                }
            case .meta:
                Text("Meta Model API (Responses, store=false): as mesmas skills, ferramentas e orçamento do v2. "
                     + "Planejamento: \(CatalogoMeta.buscar(estudio.ajustesDaQualidade.modeloMeta)?.nome ?? estudio.ajustesDaQualidade.modeloMeta) "
                     + "(\(estudio.ajustesDaQualidade.esforcoMeta?.rawValue ?? "padrão")); "
                     + "revisão pós-verificador: \(CatalogoMeta.buscar(estudio.ajustesDaQualidade.modeloRevisaoMeta)?.nome ?? estudio.ajustesDaQualidade.modeloRevisaoMeta) "
                     + "(\(estudio.ajustesDaQualidade.esforcoRevisaoMeta?.rawValue ?? "padrão")). Troque em Ajustes ▸ Meta.")
                    .font(Tema.legenda).foregroundStyle(.secondary)
                if !temChaveMeta {
                    Label(ErroMeta.mensagemSemChave, systemImage: "key.slash").font(Tema.legenda).foregroundStyle(.orange)
                }
            case .gemini, .geminiV2:
                if estudio.opcoes.planejador == .geminiV2 {
                    Text("Gemini v2 (skills e ferramentas): o modelo carrega skills de produção, roda o lint, prévias e o verificador dentro do "
                         + "orçamento de Ajustes ▸ Qualidade.")
                        .font(Tema.legenda).foregroundStyle(.secondary)
                }
                if !temChave {
                    Label(ErroGemini.mensagemSemChave, systemImage: "key.slash").font(Tema.legenda).foregroundStyle(.orange)
                }
                modelo
                nivel
            }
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
            TextField("ID do modelo (gemini-…)", text: Binding(get: { estudio.opcoes.modelo ?? "" },
                                                            set: { outroModelo = $0; estudio.opcoes.modelo = $0 }))
        } else if let descricao = modeloEscolhido?.descricao {
            Text(descricao).font(Tema.legenda).foregroundStyle(.secondary)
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

/// Saída: preview parcial, loop de crítica, exportar MIDI (ligado por padrão), exportar stems e as flags do motor.
struct SaidaView: View {
    @Environment(EstudioStore.self) private var estudio

    var body: some View {
        @Bindable var estudio = estudio
        Cartao(titulo: "Saída") {
            TextField("Preview parcial (ex.: build,drop ou 2,3)", text: $estudio.opcoes.secoes)
            Toggle("Loop de crítica (LLM)", isOn: $estudio.opcoes.revisar)
            Toggle("Exportar MIDI", isOn: $estudio.opcoes.exportarMIDI)
            Toggle("Exportar stems", isOn: $estudio.opcoes.exportarStems)
            Toggle("Exportar Dolby Atmos (ADM BWF)", isOn: $estudio.opcoes.exportarAtmos)
                .help("Grava também o atmos_adm.wav (bed 7.1.2 e 12 objetos, −18 LUFS) para o Logic Pro, com o palco do diretor espacial ou, sem ele instalado, o determinístico.")
            Toggle("Verificar o render (portões e até 2 reparos)", isOn: $estudio.opcoes.verificar)
                .help("Confere o render inteiro nos portões do verificador; um portão duro reprovado vira erro, e os suaves com limiar a validar só avisam.")
            if estudio.opcoes.planejador == .geminiV2 || estudio.opcoes.planejador == .claudeCode || estudio.opcoes.planejador == .meta {
                Text("Com Gemini v2, Claude e Meta, o verificador sempre confere o render inteiro (o preview parcial fica de fora) e a revisão é do v2; o loop de crítica não roda.")
                    .font(Tema.legenda).foregroundStyle(.secondary)
            }
            FlagsDoMotorView(flags: $estudio.opcoes.flags)
        }
    }
}

/// As flags do motor (tarefa 33.2): cada flag do catálogo com o sintoma-alvo e o estado. O motor tem um perfil só desde a R9 (decisão do
/// usuário em 01/12/2026), então não há seletor de perfil: sem flags, o render é a linha de base do A/B de cada flag.
private struct FlagsDoMotorView: View {
    @Binding var flags: Set<FlagDoMotor.ID>
    @State private var catalogo = Result { try MotorNativo.catalogoDeFlags() }

    var body: some View {
        switch catalogo {
        case .failure(let erro):
            Text(Pipeline.descrever(erro)).font(Tema.legenda).foregroundStyle(.orange)
        case .success(let doMotor):
            if doMotor.isEmpty {
                Text("O catálogo do motor ainda não tem flags: o render sai sem correções.").font(Tema.legenda).foregroundStyle(.secondary)
            }
            ForEach(doMotor) { flag in
                Toggle(isOn: ligada(flag.id)) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(flag.id)
                        Text("Sintoma \(flag.rotuloDosSintomas) · \(flag.estado.rotulo)").font(Tema.legenda).foregroundStyle(.secondary)
                    }
                }
            }
            ForEach(FlagDoMotor.foraDoCatalogo(flags, catalogo: doMotor), id: \.self) { id in
                Toggle(isOn: ligada(id)) {
                    Text("\(id): fora do catálogo do motor; desligue para renderizar").foregroundStyle(.orange)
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
