import AudioToolbox
import Foundation

/// Programa General MIDI dentro de um SoundBank (`.sf2` ou `.dls`).
public struct ProgramaSoundBank: Sendable, Equatable {
    public let url: URL
    public let nomeDoBanco: String
    public let nomeDoPrograma: String
    public let program: UInt8
    public let bankMSB: UInt8
    public let bankLSB: UInt8
    public let ganhoDB: Float

    public init(url: URL, nomeDoBanco: String, nomeDoPrograma: String, program: UInt8,
                bankMSB: UInt8, bankLSB: UInt8 = 0, ganhoDB: Float = 0) {
        self.url = url
        self.nomeDoBanco = nomeDoBanco
        self.nomeDoPrograma = nomeDoPrograma
        self.program = program
        self.bankMSB = bankMSB
        self.bankLSB = bankLSB
        self.ganhoDB = ganhoDB
    }
}

/// Especificação de uma peça de bateria via GM Percussion quando não há one-shot `.caf`/`.aif`/`.wav`.
public struct NotaPercussaoGM: Sendable, Equatable {
    public let url: URL
    public let nomeDoBanco: String
    public let program: UInt8
    public let notaMIDI: UInt8
    public let rotulo: String
}

/// Catálogo do Banco Livre distribuível (sem ativos proprietários da Apple):
/// 1. SoundFont `.sf2` livre opcional colocado em `~/Library/Application Support/RemixStudio/Timbres/` ou `~/Library/Audio/Sounds/Banks/`.
/// 2. One-shots `.wav` livres opcionais em `~/Library/Application Support/RemixStudio/Timbres/kits/<house|funk|rock>/{kick,clap,hat,perc}.wav`.
/// 3. Fallback nativo zero-download presente no macOS: `gs_instruments.dls` (via `AVAudioUnitSampler`).
public struct BancoLivre: Sendable {
    public static let pastaPadrao: URL = {
        let suporte = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        return suporte.appendingPathComponent("RemixStudio/Timbres", isDirectory: true)
    }()

    public static let soundBankNativoMacOS = URL(
        fileURLWithPath: "/System/Library/Components/CoreAudio.component/Contents/Resources/gs_instruments.dls"
    )

    public let pastaBase: URL
    public let pastasExtrasSoundFonts: [URL]
    public let soundBankFallback: URL?

    public init(pastaBase: URL = BancoLivre.pastaPadrao,
                pastasExtrasSoundFonts: [URL] = [
                    FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Audio/Sounds/Banks", isDirectory: true),
                    URL(fileURLWithPath: "/Library/Audio/Sounds/Banks", isDirectory: true),
                ],
                soundBankFallback: URL? = BancoLivre.soundBankNativoMacOS) {
        self.pastaBase = pastaBase
        self.pastasExtrasSoundFonts = pastasExtrasSoundFonts
        self.soundBankFallback = soundBankFallback
    }

    /// SoundBank ativo (`.sf2` livre customizado, ou `gs_instruments.dls` nativo do macOS).
    public func soundBankAtivo() -> (url: URL, nome: String)? {
        let fm = FileManager.default
        for pasta in [pastaBase] + pastasExtrasSoundFonts {
            guard let itens = try? fm.contentsOfDirectory(at: pasta, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else {
                continue
            }
            let sf2s = itens
                .filter { ["sf2", "dls"].contains($0.pathExtension.lowercased()) }
                .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
            if let primeiro = sf2s.first {
                return (primeiro, primeiro.deletingPathExtension().lastPathComponent)
            }
        }
        if let fallback = soundBankFallback, fm.fileExists(atPath: fallback.path) {
            return (fallback, "GM macOS")
        }
        return nil
    }

    /// Resolve o one-shot `.wav`/`.aif`/`.caf` livre para um slot (`kick`, `clap`, `hat`, `perc`) do kit.
    public func sampleDeBateria(kit: String, slot: String) -> URL? {
        let fm = FileManager.default
        let pastaKit = pastaBase.appendingPathComponent("kits/\(kit.lowercased())", isDirectory: true)
        for ext in ["wav", "aif", "aiff", "caf"] {
            let url = pastaKit.appendingPathComponent("\(slot).\(ext)")
            if fm.fileExists(atPath: url.path) { return url }
        }
        return nil
    }

    /// Resolve o programa General MIDI de um instrumento ou baixo.
    /// Timbres característicos de síntese (`supersaw`, `acid`, `808`, `reese`, `sintetizado`) retornam `nil`
    /// para preservar a síntese C++20 especializada do motor.
    public func programa(para nomeInstrumento: String) -> ProgramaSoundBank? {
        guard let banco = soundBankAtivo() else { return nil }
        let melodicMSB = UInt8(kAUSampler_DefaultMelodicBankMSB)
        let mapa: (program: UInt8, nome: String, ganhoDB: Float)?
        switch nomeInstrumento.lowercased() {
        case "piano":          mapa = (0, "GM Grand Piano", 2.0)
        case "orgao":          mapa = (16, "GM Drawbar Organ", 0.0)
        case "guitarra":       mapa = (27, "GM Clean Guitar", 1.5)
        case "pad":            mapa = (89, "GM Warm Pad", -1.5)
        case "sino":           mapa = (11, "GM Vibraphone", 1.0)
        case "stab":           mapa = (62, "GM Synth Brass", -1.0)
        case "lead":           mapa = (81, "GM Saw Lead", -2.0)
        case "pluck":          mapa = (46, "GM Harp", 2.0)
        case "baixo_eletrico": mapa = (33, "GM Finger Bass", 2.5)
        case "slap":           mapa = (36, "GM Slap Bass", 2.0)
        case "supersaw", "acid", "808", "reese", "sintetizado":
            return nil
        default:
            return nil
        }
        guard let m = mapa else { return nil }
        return ProgramaSoundBank(url: banco.url, nomeDoBanco: banco.nome, nomeDoPrograma: m.nome,
                                 program: m.program, bankMSB: melodicMSB, bankLSB: 0, ganhoDB: m.ganhoDB)
    }

    /// Resolve a nota de percussão GM (`kick`, `clap`, `hat`, `perc`) para um kit quando não há arquivo solto.
    public func percussaoGM(kit: String, slot: String) -> NotaPercussaoGM? {
        guard let banco = soundBankAtivo() else { return nil }
        let (program, nomeKit, notas): (UInt8, String, [String: UInt8])
        switch kit.lowercased() {
        case "house":
            program = 24
            nomeKit = "Electronic"
            notas = ["kick": 36, "clap": 39, "hat": 42, "perc": 56]
        case "funk":
            program = 25
            nomeKit = "TR-808"
            notas = ["kick": 36, "clap": 39, "hat": 42, "perc": 56]
        case "rock":
            program = 16
            nomeKit = "Power"
            notas = ["kick": 36, "clap": 38, "hat": 42, "perc": 47]
        default:
            program = 0
            nomeKit = "Standard"
            notas = ["kick": 36, "clap": 39, "hat": 42, "perc": 56]
        }
        guard let nota = notas[slot.lowercased()] else { return nil }
        return NotaPercussaoGM(url: banco.url, nomeDoBanco: banco.nome, program: program, notaMIDI: nota,
                               rotulo: "\(banco.nome) · \(nomeKit)")
    }
}
