import SwiftUI

/// Gestaltung „Nacht und Rot“: tiefes Schwarzgrau, Rot nur als Akzent, weiche Rundungen, Fokus mit Ring und Leuchten.
enum TVStyle {
    static let ink = Color(red: 0.059, green: 0.059, blue: 0.063)
    static let glass = Color.white.opacity(0.07)
    static let spring = Animation.spring(response: 0.32, dampingFraction: 0.74)
}

/// Hintergrund: Schwarzgrau mit einem sehr zarten roten Schein oben links.
struct TVBackdrop: View {
    var body: some View {
        ZStack {
            TVStyle.ink
            RadialGradient(colors: [GT.accent.opacity(0.16), .clear], center: .topLeading, startRadius: 0, endRadius: 1100)
            LinearGradient(colors: [.clear, .black.opacity(0.35)], startPoint: .center, endPoint: .bottom)
        }
        .ignoresSafeArea()
    }
}

/// Wächst beim Fokus leicht, mit Feder. Der Ring sitzt am Bild (`TVThumb`), nicht an der ganzen Karte.
struct TVCardStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        Scale(pressed: configuration.isPressed) { configuration.label }
    }
    private struct Scale<Content: View>: View {
        @Environment(\.isFocused) private var focused
        let pressed: Bool
        let content: Content
        init(pressed: Bool, @ViewBuilder content: () -> Content) { self.pressed = pressed; self.content = content() }
        var body: some View {
            content
                .scaleEffect(pressed ? 1.02 : (focused ? 1.08 : 1))
                .zIndex(focused ? 1 : 0)
                .animation(TVStyle.spring, value: focused)
        }
    }
}

/// Zeilen und Text-Kacheln: Glasfläche, beim Fokus roter Ring und Leuchten.
struct TVRowStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        Chrome(pressed: configuration.isPressed) { configuration.label }
    }
    private struct Chrome<Content: View>: View {
        @Environment(\.isFocused) private var focused
        let pressed: Bool
        let content: Content
        init(pressed: Bool, @ViewBuilder content: () -> Content) { self.pressed = pressed; self.content = content() }
        var body: some View {
            content
                .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(focused ? Color.white.opacity(0.14) : TVStyle.glass))
                .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(GT.accent, lineWidth: focused ? 4 : 0))
                .shadow(color: focused ? GT.accent.opacity(0.4) : .clear, radius: 24, y: 10)
                .scaleEffect(pressed ? 1.0 : (focused ? 1.03 : 1))
                .animation(TVStyle.spring, value: focused)
        }
    }
}

/// Vorschaubild mit weichen Ecken; beim Fokus roter Ring und Leuchten.
struct TVThumb: View {
    let url: String?
    var aspect: CGFloat = 16 / 9
    @Environment(\.isFocused) private var focused

    var body: some View {
        // Größe bestimmt allein die leere Fläche; das Bild liegt nur als Overlay darüber. Sonst bläht ein großes Cover
        // (fill) die Ansicht über ihren Rahmen auf und überdeckt den Text daneben.
        Color.clear
            .aspectRatio(aspect, contentMode: .fit)
            .overlay {
                AsyncImage(url: URL(string: url ?? "")) { phase in
                    if case .success(let image) = phase { image.resizable().aspectRatio(contentMode: .fill) }
                    else { LinearGradient(colors: [Color.white.opacity(0.10), Color.white.opacity(0.04)], startPoint: .topLeading, endPoint: .bottomTrailing) }
                }
            }
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(GT.accent, lineWidth: focused ? 4 : 0))
        .shadow(color: focused ? GT.accent.opacity(0.45) : .black.opacity(0.35), radius: focused ? 30 : 10, y: focused ? 14 : 6)
        .animation(TVStyle.spring, value: focused)
    }
}

extension View {
    /// Abschnittstitel: kräftig, hell, mit leichtem Abstand.
    func tvSection() -> some View { font(.system(size: 34, weight: .bold)).tracking(0.3).foregroundStyle(.white.opacity(0.94)) }
}

/// Runde Symbol-Taste für die Musiksteuerung: beim Fokus heller Grund, roter Ring.
struct TVIconStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        Chrome(pressed: configuration.isPressed) { configuration.label }
    }
    private struct Chrome<Content: View>: View {
        @Environment(\.isFocused) private var focused
        let pressed: Bool
        let content: Content
        init(pressed: Bool, @ViewBuilder content: () -> Content) { self.pressed = pressed; self.content = content() }
        var body: some View {
            content
                // Feste Größe für alle Symbole: breite wie „vor/zurück" ragten sonst über Kreis und Ring hinaus.
                .font(.system(size: 30, weight: .semibold))
                .frame(width: 80, height: 80)
                .background(Circle().fill(focused ? Color.white.opacity(0.18) : TVStyle.glass))
                .overlay(Circle().strokeBorder(GT.accent, lineWidth: focused ? 4 : 0))
                .scaleEffect(pressed ? 1.0 : (focused ? 1.08 : 1))
                .animation(TVStyle.spring, value: focused)
        }
    }
}

/// Zählt geöffnete Unterseiten (Detail, Playlist) je Reiter. Menü-Taste: erst diese schließen (macht das System), dann erst Start/App.
/// Je Reiter, weil ausgeblendete Reiter im Speicher bleiben: Ihre Unterseiten melden kein `onDisappear` und zählten sonst weiter mit.
@MainActor final class TVNavDepth: ObservableObject {
    static let shared = TVNavDepth()
    @Published var counts: [Int: Int] = [:]
    /// Bitte an die sichtbare Unterseite eines Reiters, sich zu schließen (Menü-Taste aus der oberen Leiste).
    @Published private(set) var popRequest = (tab: -1, serial: 0)
    func pop(_ tab: Int) { popRequest = (tab, popRequest.serial + 1) }
}

private struct TVTabIdKey: EnvironmentKey { static let defaultValue = -1 }
extension EnvironmentValues {
    /// Reiter, in dem eine Ansicht liegt (-1 = außerhalb der Reiter, z. B. Kanal-Seite).
    var tvTabId: Int {
        get { self[TVTabIdKey.self] }
        set { self[TVTabIdKey.self] = newValue }
    }
}

private struct TVSubpageModifier: ViewModifier {
    @Environment(\.tvTabId) private var tabId
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var depth = TVNavDepth.shared
    @State private var visible = false
    func body(content: Content) -> some View {
        content
            .onAppear { visible = true; TVNavDepth.shared.counts[tabId, default: 0] += 1 }
            .onDisappear { visible = false; TVNavDepth.shared.counts[tabId] = max(0, TVNavDepth.shared.counts[tabId, default: 0] - 1) }
            .onChange(of: depth.popRequest.serial) { _, _ in if visible, depth.popRequest.tab == tabId { dismiss() } }
    }
}

extension View {
    /// Als Unterseite markieren, damit das Root-Menü nicht dazwischenfunkt, solange sie offen ist.
    func tvSubpage() -> some View { modifier(TVSubpageModifier()) }
}
