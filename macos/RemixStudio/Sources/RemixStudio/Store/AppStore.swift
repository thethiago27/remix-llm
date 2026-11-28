import Foundation
import Observation
import RemixCore

/// O estado compartilhado do app. É o único lugar que cria o motor: as views só falam com os controladores (nenhuma view chama o motor direto).
@Observable
final class AppStore {
    let motor: MotorNativo
    let ab: ControladorAB

    init() {
        // um núcleo fica livre para a interface; o resto serve ao pool do motor
        let motor = MotorNativo(threads: max(1, ProcessInfo.processInfo.activeProcessorCount - 1), cacheDeCompassosMB: 1024)
        self.motor = motor
        // REMIX_AB_RAIZ aponta as sessões A/B para outra pasta (testes manuais, capturas de tela), sem tocar nas sessões de verdade
        let raiz = ProcessInfo.processInfo.environment["REMIX_AB_RAIZ"].map { URL(fileURLWithPath: $0, isDirectory: true) }
        self.ab = ControladorAB(armazem: raiz.map { ArmazemAB(raiz: $0) } ?? ArmazemAB(), motor: motor)
    }
}
