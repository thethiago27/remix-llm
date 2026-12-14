import Foundation
import Observation
import RemixCore

/// O estado compartilhado do app. É o único lugar que cria o motor: as views só falam com os controladores (nenhuma view chama o motor direto).
@Observable
final class AppStore {
    let motor: MotorNativo

    init() {
        // um núcleo fica livre para a interface; o resto serve ao pool do motor
        let motor = MotorNativo(threads: max(1, ProcessInfo.processInfo.activeProcessorCount - 1), cacheDeCompassosMB: 1024)
        self.motor = motor
    }
}
