import SwiftUI
import GuevenCore

/// Vollbild-Sperre des Kindermodus; mit der Profil-PIN für 30 Minuten aufhebbar.
struct KidsBlockView: View {
    @EnvironmentObject private var kids: KidsModel
    let reason: String
    @State private var pin = ""
    @State private var error: String?

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "moon.zzz.fill").font(.system(size: 56)).accessibilityHidden(true)
            Text(reason).multilineTextAlignment(.center).font(.headline)
            SecureField("PIN", text: $pin).keyboardType(.numberPad).roundedInputField().frame(maxWidth: 200)
            if let error { Text(error).font(.subheadline).foregroundStyle(GT.secondaryText).font(.footnote) }
            Button("Entsperren") {
                Task { error = await kids.unlock(pin: pin); pin = "" }
            }.buttonStyle(.borderedProminent).disabled(pin.count < 4)
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.background)
        .accessibilityAddTraits(.isModal)
    }
}
