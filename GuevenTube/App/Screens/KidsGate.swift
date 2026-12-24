import SwiftUI
import GuevenCore

/// Kindermodus für Zeilen und Menüs (Teilen, Laden, Fernseher): ohne `environmentObject`, weil diese auch in Blättern ohne `KidsModel` liegen.
/// Geändert wird der Modus nur in `SettingsView`, die den Wert hier sofort nachzieht.
@MainActor
final class KidsGate: ObservableObject {
    static let shared = KidsGate()
    @Published var active = false
    /// „Nur Freigegebenes“; `nil` = keine Einschränkung.
    @Published private(set) var restriction: KidsAllowlist?
    private init() {
        Task {
            for await s in await AppEnvironment.shared.settings.updates() { active = s.kidsMode; restriction = s.kidsRestriction }
        }
    }
}
