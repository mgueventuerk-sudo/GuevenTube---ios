import UIKit
import WidgetKit
import GuevenCore

/// Schreibt die „Weiterschauen“-Liste in den App-Group-Speicher und stößt das Widget an. Apple-only, ungetestet.
enum WidgetBridge {
    static func refresh() async {
        let items = await AppEnvironment.shared.library.continueWatching(limit: WidgetSnapshot.maxEntries)
        guard let defaults = UserDefaults(suiteName: WidgetSnapshot.appGroup) else { return }
        defaults.set(WidgetSnapshot(continueWatching: items).encoded(), forKey: WidgetSnapshot.defaultsKey)
        WidgetCenter.shared.reloadTimelines(ofKind: WidgetSnapshot.widgetKind)
    }

    /// Beim Wechsel in den Hintergrund: mit Hintergrund-Auftrag, sonst friert iOS die App ein, bevor das Widget aktualisiert ist.
    @MainActor static func refreshInBackground() {
        let box = WidgetTaskBox()
        box.id = UIApplication.shared.beginBackgroundTask(withName: "GuevenTube.widget-refresh") { box.finish() }
        Task { @MainActor in await refresh(); box.finish() }
    }
}

@MainActor private final class WidgetTaskBox {
    var id: UIBackgroundTaskIdentifier = .invalid
    func finish() { if id != .invalid { UIApplication.shared.endBackgroundTask(id); id = .invalid } }
}
