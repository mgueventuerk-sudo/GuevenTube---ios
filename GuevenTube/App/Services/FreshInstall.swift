import Foundation
import Security
import UIKit

/// Der iOS-Schlüsselbund überlebt das Löschen der App (Anmeldung, Besucher-Kennung bleiben liegen), alles andere
/// (Einstellungen, Dateien, UserDefaults) nicht. Damit eine Neuinstallation wirklich bei null beginnt, löscht die App
/// beim ersten Start nach einer Installation ihre Schlüsselbund-Einträge. Erkennungszeichen: Ein Eintrag in den
/// UserDefaults, der mit der App verschwindet. Zusätzlich liegt eine Marker-Datei im App-Container (nicht in der Keychain:
/// die überlebt das Löschen und würde die Neuinstallation verdecken). Gehen nur die UserDefaults verloren, fehlt die Datei
/// nicht: dann wird der Marker wiederhergestellt, ohne die Anmeldung zu löschen.
enum FreshInstall {
    private static let marker = "install.marker.v1"
    private static var markerFile: URL? {
        (try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true))?
            .appendingPathComponent("install.marker")
    }

    static func wipeKeychainIfNeeded(defaults: UserDefaults = .standard, markerFile: URL? = FreshInstall.markerFile) {
        guard defaults.string(forKey: marker) == nil else { return }
        // Vor dem ersten Entsperren nach einem Neustart (z. B. Start im Hintergrund) sind die UserDefaults unlesbar und der Marker
        // sähe „fehlend“ aus: dann würde die Anmeldung einer bestehenden Installation fälschlich gelöscht. Dann lieber nichts tun.
        guard Thread.isMainThread, UIApplication.shared.isProtectedDataAvailable else { return }
        if let markerFile, let id = try? String(contentsOf: markerFile, encoding: .utf8), !id.isEmpty {
            defaults.set(id, forKey: marker)
            return
        }
        // Ohne Dienstangabe: alle generischen Passwörter dieser App (Konten, Besucher-Kennung, Profilsperre, Kopplung).
        SecItemDelete([kSecClass as String: kSecClassGenericPassword] as CFDictionary)
        let id = UUID().uuidString
        if let markerFile { try? id.write(to: markerFile, atomically: true, encoding: .utf8) }
        defaults.set(id, forKey: marker)
    }
}
