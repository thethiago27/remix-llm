import Foundation

/// O que as regras podem perguntar sobre a música, sempre só de leitura: a harmonia, a escala, o andamento, o tamanho da seção e o ritmo a seguir.
/// Os tempos são em pulsos, contados do começo da seção.
struct ContextoMusical: Sendable {
    let bpm: Double
    /// A fração de semicolcheia que as semicolcheias ímpares atrasam, como na grade do motor.
    let suingue: Double
    let compassos: Int
    let papel: PapelDaSecao
    let tom: Tonalidade
    /// Um acorde por compasso, já no tom do remix.
    let acordes: [AcordeDoCompasso]
    let claves: ClavesDaMusica.DaSecao
    /// Quantos tempos o render cala no fim da seção (a pausa antes do drop, o breque ou a parada de fita).
    let temposMudos: Double
    /// Onde a seção está na música, para o sorteio: duas seções com a mesma fonte, papel e tamanho tocam o mesmo.
    let assinatura: String

    struct AcordeDoCompasso: Sendable, Hashable {
        var tonica: Int
        var qualidade: QualidadeDoAcorde
        /// A classe de altura do baixo; difere da tônica num acorde com baixo trocado (Lá menor com baixo em Sol).
        var baixo: Int
    }

    init(bpm: Double, suingue: Double = 0, compassos: Int, papel: PapelDaSecao, tom: Tonalidade, acordes: [AcordeDoCompasso],
         claves: ClavesDaMusica.DaSecao = .init(), temposMudos: Double = 0, assinatura: String = "") {
        self.bpm = bpm
        self.suingue = suingue
        self.compassos = max(0, compassos)
        self.papel = papel
        self.tom = tom
        self.acordes = acordes.isEmpty ? [AcordeDoCompasso(tonica: tom.tonica, qualidade: tom.modo == .maior ? .maior : .menor, baixo: tom.tonica)] : acordes
        self.claves = claves
        self.temposMudos = max(0, temposMudos)
        self.assinatura = assinatura
    }

    var fim: Int { compassos * Pulso.compasso }
    /// Onde a música para: o fim da seção menos o silêncio do render.
    var fimMusical: Int { max(0, fim - Int((temposMudos * Double(Pulso.seminima)).rounded())) }

    func acorde(noCompasso k: Int) -> AcordeDoCompasso { acordes[max(0, min(acordes.count - 1, k))] }
    func acorde(em pulso: Int) -> AcordeDoCompasso { acorde(noCompasso: pulso / Pulso.compasso) }

    /// O primeiro compasso depois de `pulso` em que o acorde muda; `nil` se ele fica até o fim da seção.
    func proximaTroca(depoisDe pulso: Int) -> (inicio: Int, acorde: AcordeDoCompasso)? {
        let atual = acorde(em: pulso)
        for k in (pulso / Pulso.compasso + 1)..<max(pulso / Pulso.compasso + 1, compassos) where acorde(noCompasso: k) != atual {
            return (k * Pulso.compasso, acorde(noCompasso: k))
        }
        return nil
    }

    func compassosAteOFim(de pulso: Int) -> Int { max(0, compassos - pulso / Pulso.compasso) }

    /// A escala do tom com as notas do acorde no lugar das vizinhas: um Mi maior em Lá menor usa Sol#, e não Sol.
    func escala(em pulso: Int) -> Escala { Escala(tom: tom, acorde: acorde(em: pulso)) }
}

/// Sete classes de altura em ordem crescente a partir da tônica do tom.
struct Escala: Sendable, Hashable {
    let classes: [Int]

    init(tom: Tonalidade, acorde: ContextoMusical.AcordeDoCompasso) {
        var graus = (tom.modo == .maior ? [0, 2, 4, 5, 7, 9, 11] : [0, 2, 3, 5, 7, 8, 10]).map { ($0 + tom.tonica) % 12 }
        for nota in acorde.notas where !graus.contains(nota) {
            // sai a vizinha de baixo (o grau sobe, como a sétima no menor harmônico) ou, se ela é a tônica ou outra nota do acorde, a de cima
            let vizinhas = [(nota + 11) % 12, (nota + 1) % 12].filter { !acorde.notas.contains($0) && graus.contains($0) }
            if let sai = vizinhas.first(where: { $0 != tom.tonica }) ?? vizinhas.first, let i = graus.firstIndex(of: sai) { graus[i] = nota }
        }
        classes = graus.sorted()
    }

    func contem(_ altura: Int) -> Bool { classes.contains(((altura % 12) + 12) % 12) }

    /// Anda `passos` graus a partir de uma altura MIDI. De uma nota de fora, o primeiro passo cai na vizinha da escala.
    func andar(de altura: Int, passos: Int) -> Int {
        var nota = altura
        for _ in 0..<abs(passos) {
            repeat { nota += passos > 0 ? 1 : -1 } while !contem(nota)
        }
        return nota
    }
}

extension ContextoMusical.AcordeDoCompasso {
    init(_ acorde: Acorde, baixo: Int? = nil) {
        let tonica = ((acorde.tonica % 12) + 12) % 12
        self.init(tonica: tonica, qualidade: acorde.qualidade, baixo: baixo.map { (($0 % 12) + 12) % 12 } ?? tonica)
    }

    /// As classes de altura do acorde, a tônica primeiro. Sem a terça conhecida, só a tônica e a quinta.
    var notas: [Int] {
        let intervalos: [Int] = switch qualidade {
        case .maior: [0, 4, 7]
        case .menor: [0, 3, 7]
        case .cinco, .indefinida: [0, 7]
        }
        return intervalos.map { (tonica + $0) % 12 }
    }
}
