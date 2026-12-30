import Foundation
import Combine
import Network

/// Netzstatus: beim Start ohne Netz öffnet die App die Mediathek (Downloads sind offline nutzbar).
@MainActor
final class NetworkMonitor: ObservableObject {
    static let shared = NetworkMonitor()
    @Published private(set) var isOffline = false
    /// Datensparmodus (iOS „Weniger Daten“) aktiv: Wiedergabe begrenzt die Auflösung.
    @Published private(set) var isConstrained = false
    /// Mobilfunk oder persönlicher Hotspot: eigene Qualitätsgrenze.
    @Published private(set) var isExpensive = false
    /// Erster gemeldeter Zustand (nur einmal gesetzt).
    @Published private(set) var firstStatusOffline: Bool?
    private let monitor = NWPathMonitor()

    private init() {
        monitor.pathUpdateHandler = { [weak self] path in
            let offline = path.status != .satisfied
            let constrained = path.isConstrained
            let expensive = path.isExpensive
            Task { @MainActor in
                guard let self else { return }
                self.isOffline = offline
                self.isConstrained = constrained
                self.isExpensive = expensive
                if self.firstStatusOffline == nil { self.firstStatusOffline = offline }
            }
        }
        monitor.start(queue: DispatchQueue(label: "gueventube.network"))
    }
}
