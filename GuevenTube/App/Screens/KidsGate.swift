import SwiftUI

/// Kindermodus für Zeilen und Menüs (Teilen, Laden, Fernseher): ohne `environmentObject`, weil diese auch in Blättern ohne `KidsModel` liegen.
/// Geändert wird der Modus nur in `SettingsView`, die den Wert hier sofort nachzieht.
@MainActor
final class KidsGate: ObservableObject {
    static let shared = KidsGate()
    @Published var active = false
    private init() { Task { active = await AppEnvironment.shared.settings.current().kidsMode } }
}
