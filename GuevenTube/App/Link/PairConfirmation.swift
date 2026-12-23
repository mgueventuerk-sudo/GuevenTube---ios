import SwiftUI
import UIKit

/// Rückfrage auf dem iPhone, ob der Vergleichscode mit dem Fernseher übereinstimmt. Eigenes Fenster statt Blatt/Alert: So erscheint
/// sie auf jedem Weg (auch beim Link `gueventube://pair` ohne geöffnete Fernbedienung) und wird von keinem Blatt-Schließen verschluckt.
@MainActor
final class PairConfirmation {
    private var window: UIWindow?
    private var continuation: CheckedContinuation<Bool, Never>?

    /// `true` nur, wenn der Nutzer bestätigt. Ohne Fensterszene oder nach `answer(false)`: `false`.
    func ask(name: String, code: String) async -> Bool {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let scene = scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first else { return false }
        return await withCheckedContinuation { c in
            continuation = c
            let host = UIHostingController(rootView: PairConfirmationView(name: name, code: code) { [weak self] ok in self?.answer(ok) })
            host.view.backgroundColor = UIColor.black.withAlphaComponent(0.5)
            host.view.accessibilityViewIsModal = true
            let w = UIWindow(windowScene: scene)
            w.windowLevel = .alert
            w.rootViewController = host
            w.makeKeyAndVisible()
            window = w
        }
    }

    func answer(_ ok: Bool) {
        window?.isHidden = true
        window = nil
        continuation?.resume(returning: ok)
        continuation = nil
    }
}

private struct PairConfirmationView: View {
    let name: String
    let code: String
    let onAnswer: (Bool) -> Void

    var body: some View {
        VStack(spacing: 16) {
            Text("Mit „\(name)“ koppeln?").font(.headline).multilineTextAlignment(.center)
            Text(code).font(.system(size: 34, weight: .bold, design: .monospaced))
            Text("Nur bestätigen, wenn der Fernseher denselben Code zeigt. Danach wird dein Verlauf mit ihm abgeglichen.")
                .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
            Button("Code stimmt überein") { onAnswer(true) }.buttonStyle(.borderedProminent)
            Button("Abbrechen", role: .cancel) { onAnswer(false) }
        }
        .padding(24)
        .frame(maxWidth: 340)
        .background(Color(.systemBackground), in: RoundedRectangle(cornerRadius: 20))
        .padding()
    }
}
