import SwiftUI
import AVFoundation

@main
struct GuevenTubeTVApp: App {
    init() {
        URLCache.shared = URLCache(memoryCapacity: 64 << 20, diskCapacity: 256 << 20)
        // Vor allem anderen: nach einer Neuinstallation den (überlebenden) Schlüsselbund leeren.
        FreshInstall.wipeKeychainIfNeeded()
        try? AVAudioSession.sharedInstance().setCategory(.playback)
    }
    var body: some Scene { WindowGroup { TVRootView() } }
}
