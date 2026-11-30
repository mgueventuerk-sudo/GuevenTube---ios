import SwiftUI

@main
struct GuevenTubeTVApp: App {
    init() {
        // Vor allem anderen: nach einer Neuinstallation den (überlebenden) Schlüsselbund leeren.
        FreshInstall.wipeKeychainIfNeeded()
    }
    var body: some Scene { WindowGroup { TVRootView() } }
}
