import SwiftUI

/// O vocabulário visual do app: "macOS puro" (decisão do usuário em 20/12/2026). Sem identidade própria: cores, tipo e controles do sistema,
/// claro e escuro e acessibilidade de graça. Este arquivo só nomeia o que se repete: a escala de espaço (grade de 4 pt), os papéis de tipo, as
/// cores de estado e os poucos componentes comuns às telas do Remix e do Set. Régua de acabamento: Logic Pro, Música, o inspetor do Xcode.
enum Tema {
    // MARK: Espaço (grade de 4 pt)

    static let micro: CGFloat = 4
    static let espacoPequeno: CGFloat = 8
    static let espaco: CGFloat = 12
    static let medio: CGFloat = 16
    static let margem: CGFloat = 20
    static let grande: CGFloat = 28
    static let raio: CGFloat = 6

    // MARK: Tipo (estilos de texto do sistema; dígitos monoespaçados só em dados)

    /// Nome do projeto ou da faixa no topo de uma área de trabalho.
    static let titulo = Font.title2.weight(.semibold)
    /// Cabeçalho de seção dentro de uma área ou do inspetor.
    static let secao = Font.headline
    /// Texto de apoio, metadados e ajuda abaixo de um controle.
    static let legenda = Font.caption
    /// Valores medidos (BPM, LUFS, tempo, compassos) no corpo do texto.
    static let numero = Font.body.monospacedDigit()
    /// Valores medidos em tabelas, réguas e legendas.
    static let numeroPequeno = Font.caption.monospacedDigit()
    /// Valor em destaque numa métrica (cabeçalho da faixa, transporte).
    static let numeroDestaque = Font.title3.monospacedDigit().weight(.medium)
    /// Código, JSON e logs.
    static let codigo = Font.system(.caption, design: .monospaced)

    // MARK: Cores de estado (só onde carregam significado)

    static let ok = Color.green
    static let atencao = Color.orange
    static let erro = Color.red
    /// As duas faixas de uma transição e os dois decks do console.
    static let faixaA = Color(nsColor: .systemTeal)
    static let faixaB = Color(nsColor: .systemOrange)

    // MARK: Larguras

    /// A coluna de preparo (remix e set) tem largura fixa: o formulário fica no mesmo lugar em toda visão.
    static let colunaDePreparo: CGFloat = 360
    static let inspetor: (min: CGFloat, ideal: CGFloat, max: CGFloat) = (300, 360, 560)

    /// A paleta do escuro fixo do editor (design, "Tema"): fundos cinza de #1d1d1d a #2c2c2c, acento azul #2d8ceb e cantos de 3 pt, como a Adobe.
    enum Escuro {
        static let fundo = cinza(0x1d)
        static let painel = cinza(0x24)
        static let elevado = cinza(0x2c)
        static let acento = Color(red: 0x2d / 255, green: 0x8c / 255, blue: 0xeb / 255)
        static let raio: CGFloat = 3

        private static func cinza(_ nivel: Double) -> Color { Color(red: nivel / 255, green: nivel / 255, blue: nivel / 255) }
    }
}

/// O tema do editor (Requisito 14): seguir o sistema, como hoje, ou o escuro fixo. A escolha fica no `UserDefaults`, na chave `editor.tema`,
/// e no item Visualização ▸ Tema.
enum TemaDoEditor: String, CaseIterable, Identifiable {
    case sistema
    case escuroFixo

    static let chave = "editor.tema"

    var id: String { rawValue }

    var nome: String {
        switch self {
        case .sistema: "Seguir o sistema"
        case .escuroFixo: "Escuro fixo"
        }
    }

    /// O esquema que a área de trabalho pede à janela (R1-I6); `nil` segue o sistema.
    var esquema: ColorScheme? { self == .escuroFixo ? .dark : nil }
    /// Os fundos do editor; `nil` deixa os do sistema.
    var fundo: Color? { self == .escuroFixo ? Tema.Escuro.fundo : nil }
    var painel: Color? { self == .escuroFixo ? Tema.Escuro.painel : nil }
    var elevado: Color? { self == .escuroFixo ? Tema.Escuro.elevado : nil }
    var acento: Color { self == .escuroFixo ? Tema.Escuro.acento : .accentColor }
    var raio: CGFloat { self == .escuroFixo ? Tema.Escuro.raio : 4 }
}

/// Uma seção de uma área de trabalho: cabeçalho (título e, à direita, um acessório opcional) e o conteúdo, sem caixa em volta. As seções se
/// separam por espaço e por `Divider`, como nas páginas do Música, não por cartões empilhados.
struct SecaoDaArea<Conteudo: View, Acessorio: View>: View {
    let titulo: String
    @ViewBuilder var acessorio: () -> Acessorio
    @ViewBuilder var conteudo: () -> Conteudo

    init(_ titulo: String, @ViewBuilder acessorio: @escaping () -> Acessorio, @ViewBuilder conteudo: @escaping () -> Conteudo) {
        self.titulo = titulo
        self.acessorio = acessorio
        self.conteudo = conteudo
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Tema.espaco) {
            HStack(alignment: .firstTextBaseline) {
                Text(titulo).font(Tema.secao)
                Spacer(minLength: Tema.espaco)
                acessorio()
            }
            conteudo()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

extension SecaoDaArea where Acessorio == EmptyView {
    init(_ titulo: String, @ViewBuilder conteudo: @escaping () -> Conteudo) {
        self.init(titulo, acessorio: { EmptyView() }, conteudo: conteudo)
    }
}

/// Um grupo de controles em caixa nativa (`GroupBox`), para o que é um objeto em si: um deck do console, um bloco de uma janela de ferramenta.
struct Painel<Conteudo: View>: View {
    var titulo: String?
    @ViewBuilder var conteudo: () -> Conteudo

    var body: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: Tema.espaco) { conteudo() }
                .padding(Tema.micro)
                .frame(maxWidth: .infinity, alignment: .leading)
        } label: {
            if let titulo { Text(titulo).font(Tema.secao) }
        }
    }
}

/// Um par rótulo/valor medido: o rótulo pequeno e secundário em cima, o valor com dígitos monoespaçados embaixo.
struct Metrica: View {
    let rotulo: String
    let valor: String
    var destaque = false

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(rotulo).font(Tema.legenda).foregroundStyle(.secondary)
            Text(valor).font(destaque ? Tema.numeroDestaque : Tema.numero).lineLimit(1)
        }
    }
}

/// O estado de um item (analisado, pendente, com erro) por um símbolo e uma palavra; a cor só quando o estado pede atenção.
struct Estado: View {
    enum Tipo { case ok, pendente, atencao, erro, neutro }
    let tipo: Tipo
    let texto: String

    var body: some View {
        Label(texto, systemImage: simbolo)
            .font(Tema.legenda)
            .foregroundStyle(cor)
            .labelStyle(.titleAndIcon)
    }

    private var simbolo: String {
        switch tipo {
        case .ok: "checkmark.circle.fill"
        case .pendente: "circle.dashed"
        case .atencao: "exclamationmark.triangle.fill"
        case .erro: "xmark.octagon.fill"
        case .neutro: "circle.fill"
        }
    }

    private var cor: Color {
        switch tipo {
        case .ok: Tema.ok
        case .pendente, .neutro: .secondary
        case .atencao: Tema.atencao
        case .erro: Tema.erro
        }
    }
}

/// Uma linha de ajuda abaixo de um controle: legenda secundária.
struct Ajuda: View {
    let texto: String
    init(_ texto: String) { self.texto = texto }

    var body: some View {
        Text(texto).font(Tema.legenda).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}

/// Um aviso curto com ícone (falta uma chave, falta um modelo): laranja, porque pede uma ação do usuário.
struct Aviso: View {
    let texto: String
    var simbolo = "exclamationmark.triangle.fill"

    var body: some View {
        Label(texto, systemImage: simbolo).font(Tema.legenda).foregroundStyle(Tema.atencao)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// Formatação comum de tempo e números medidos.
enum Formato {
    static func tempo(_ s: Double) -> String {
        guard s.isFinite, s >= 0 else { return "0:00" }
        let total = Int(s.rounded(.down))
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    static func numero(_ x: Double?, _ casas: Int, vazio: String = "–") -> String {
        guard let x, x.isFinite else { return vazio }
        return String(format: "%.\(casas)f", x)
    }

    static func bpm(_ x: Double?) -> String { x.map { String(format: "%.1f", $0) } ?? "–" }
}
