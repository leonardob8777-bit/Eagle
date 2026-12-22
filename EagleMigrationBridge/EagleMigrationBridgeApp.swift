import SwiftUI

/// Only app-container export runs in this bridge. The main Eagle app and its
/// application-access owners are not linked into this target.
@main
struct EagleMigrationBridgeApp: App {
    var body: some Scene {
        WindowGroup {
            NavigationStack { EagleDataTransferView(mode: .export) }
        }
    }
}
