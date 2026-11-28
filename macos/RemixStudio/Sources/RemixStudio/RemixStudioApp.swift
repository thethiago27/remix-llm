import RemixCore
import SwiftUI

@main
struct RemixStudioApp: App {
    var body: some Scene {
        WindowGroup {
            Text("Remix Studio (motor ABI \(VersaoDoMotor.abi))")
                .padding(40)
        }
    }
}
