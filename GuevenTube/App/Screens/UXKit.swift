import SwiftUI
import Network
import GuevenCore

/// Kurze Rückmeldungen als Banner über der Tab-Leiste (ersetzt Alerts, z. B. nach „Herunterladen“).
@MainActor
final class NoticeCenter: ObservableObject {
    static let shared = NoticeCenter()
    @Published private(set) var text: String?
    struct Action { let title: String; let run: () -> Void }
    @Published private(set) var action: Action?
    private var hide: Task<Void, Never>?

    func show(_ message: String, action: Action? = nil) {
        text = message
        self.action = action
        hide?.cancel()
        hide = Task { [weak self] in
            try? await Task.sleep(nanoseconds: action == nil ? 4_000_000_000 : 6_000_000_000)
            if !Task.isCancelled { self?.dismiss() }
        }
    }
    func dismiss() { hide?.cancel(); text = nil; action = nil }
}

struct NoticeBanner: View {
    @ObservedObject var center: NoticeCenter
    var body: some View {
        if let t = center.text {
            HStack(spacing: 10) {
                Image(systemName: center.action == nil ? "arrow.down.circle.fill" : "stop.circle").foregroundStyle(GT.accent)
                Text(t).font(.footnote).foregroundStyle(.primary).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                if let action = center.action {
                    Button(action.title) { center.dismiss(); action.run() }.font(.footnote.weight(.semibold)).frame(minHeight: GT.Metric.touch)
                }
                Button { center.dismiss() } label: { Image(systemName: "xmark").font(.footnote.weight(.bold)).frame(width: GT.Metric.touch, height: GT.Metric.touch) }
                    .accessibilityLabel("Hinweis schließen")
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
            .padding(.horizontal, 12)
            .transition(.move(edge: .bottom).combined(with: .opacity))
            .accessibilityElement(children: center.action == nil ? .combine : .contain)
        }
    }
}

extension View {
    /// Vollbild und Blätter verdecken das Banner aus `RootView`: dort ein eigenes zeigen.
    func noticeBanner() -> some View {
        overlay(alignment: .bottom) { NoticeBannerHost() }
    }
}

private struct NoticeBannerHost: View {
    @ObservedObject private var center = NoticeCenter.shared
    var body: some View { NoticeBanner(center: center).padding(.bottom, 24).animation(.default, value: center.text) }
}

final class TabRouter: ObservableObject {
    /// `-tab N` als Startargument (nur für Bildschirmfotos in der CI); ohne Argument immer Start.
    @Published var tab = UserDefaults.standard.integer(forKey: "tab")
}

/// Wischen nach unten schließt eine Mini-Leiste (Video und Musik gleich); die Leiste folgt dem Finger.
extension View {
    func swipeToClose(_ close: @escaping () -> Void) -> some View { modifier(SwipeToClose(close: close)) }
}

private struct SwipeToClose: ViewModifier {
    let close: () -> Void
    @GestureState private var drag: CGFloat = 0

    func body(content: Content) -> some View {
        content
            .offset(y: drag).opacity(1 - Double(drag) / 240)
            .simultaneousGesture(DragGesture(minimumDistance: 20)
                .updating($drag) { g, state, _ in
                    if g.translation.height > 0, abs(g.translation.width) < 60 { state = min(g.translation.height, 120) }
                }
                .onEnded { g in
                    if g.translation.height > 70, abs(g.translation.width) < 60 { close() }
                })
    }
}

/// „⋯“ für Zeilen, die sonst nur per langem Drücken Aktionen haben.
struct MoreIcon: View {
    var body: some View {
        Image(systemName: "ellipsis").font(.body.weight(.semibold)).foregroundStyle(GT.secondaryText)
            .frame(width: GT.Metric.touch, height: GT.Metric.touch).contentShape(Rectangle())
            .accessibilityLabel("Weitere Aktionen")
    }
}

/// Große Kachel für die Mediathek.
struct LibraryTile: View {
    let title: String
    let icon: String
    @Environment(\.dynamicTypeSize) private var typeSize
    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: icon).font(.title2).foregroundStyle(GT.accent)
            Text(title).font(.footnote.weight(.semibold)).foregroundStyle(.primary).lineLimit(typeSize.isAccessibilitySize ? 2 : 1).minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, minHeight: 84)
        .glassSurface(RoundedRectangle(cornerRadius: GT.Metric.cornerCard, style: .continuous))
        .contentShape(Rectangle())
    }
}
