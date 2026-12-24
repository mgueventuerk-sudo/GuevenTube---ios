import SwiftUI
import GuevenCore

/// Eine Video-Zeile. `.card` (Start, Suche, Kanal): großes Vorschaubild über dem Text wie in der Android-App.
/// `.compact` (Mediathek, Playlists, Verlauf): kleines Bild links. Antippen spielt ab; „⋯“ (und langes Drücken) öffnen
/// überall dieselben Aktionen in derselben Reihenfolge: Fernseher, Später ansehen, Herunterladen, Kanal.
struct VideoRow: View {
    enum Style { case card, compact }

    @EnvironmentObject private var app: AppModel
    @ObservedObject private var link = LinkModel.shared
    let item: VideoItem
    var style: Style = .compact
    /// Standard: sofort abspielen. Der Kanal ersetzt das (Sheet erst schließen).
    var onPlay: (() -> Void)?
    /// Nur auf der Startseite: „Nicht interessiert“ und „Kanal ausblenden“.
    var canHide = false
    /// Aus, wo mehrere Videos in einer Listenzeile liegen oder die Liste selbst „Später ansehen“ ist.
    var swipeToSave = true
    @State private var branding: Branding = .original
    @ObservedObject private var gate = KidsGate.shared

    var body: some View {
        Group {
            switch style {
            case .card: card
            case .compact: compact
            }
        }
        .contextMenu { actions }
        .swipeActions(edge: .leading) {
            if swipeToSave { Button("Später ansehen", systemImage: "clock") { saveForLater() }.tint(.blue) }
        }
        .task(id: item.videoId) {
            // Nur mit eingeschaltetem DeArrow (Video-IDs gehen dann an den DeArrow-Dienst); Fehler → Original.
            guard await AppEnvironment.shared.settings.current().deArrowEnabled, !item.isShort else { branding = .original; return }
            branding = (try? await AppEnvironment.shared.deArrow.branding(item.videoId)) ?? .original
        }
    }

    private func saveForLater() {
        Task {
            await AppEnvironment.shared.library.addToWatchLater(item)
            NoticeCenter.shared.show("Zu „Später ansehen“ hinzugefügt")
        }
    }

    private func play() { if let onPlay { onPlay() } else { app.play(item) } }
    private var thumbnailUrl: String { branding.thumbnailUrl ?? item.thumbnailUrl }
    private var title: String { branding.title ?? item.title }
    private var meta: String { [item.channelName, item.viewCountText, item.publishedText].compactMap { $0 }.joined(separator: " · ") }

    /// Dauer bzw. „Live“ für VoiceOver (das Vorschaubild mit dem Schild ist ausgeblendet).
    private var badgeText: String { item.isLive ? "Live" : item.durationSeconds.map(Self.format) ?? "" }

    private var card: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button(action: play) { VideoThumbnail(url: thumbnailUrl, item: item, corner: GT.Metric.cornerCard) }
                .buttonStyle(.plain).accessibilityHidden(true)  // der Textblock darunter ist derselbe Knopf
            HStack(alignment: .top, spacing: 4) {
                Button(action: play) { texts(titleFont: .subheadline.weight(.semibold)) }.buttonStyle(.plain).accessibilityValue(badgeText)
                moreMenu
            }
        }
        .padding(.horizontal, GT.Metric.page).padding(.vertical, 10)
        .listRowInsets(EdgeInsets()).listRowSeparator(.hidden).listRowBackground(GT.background)
    }

    private var compact: some View {
        HStack(alignment: .top, spacing: 12) {
            Button(action: play) { VideoThumbnail(url: thumbnailUrl, item: item).frame(width: 140) }.buttonStyle(.plain).accessibilityHidden(true)
            Button(action: play) { texts(titleFont: .subheadline) }.buttonStyle(.plain).accessibilityValue(badgeText)
            moreMenu
        }
        .listRowBackground(GT.background)
    }

    private func texts(titleFont: Font) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(titleFont).foregroundStyle(.primary).multilineTextAlignment(.leading).lineLimit(2)
            if !meta.isEmpty { Text(meta).font(.caption).foregroundStyle(GT.secondaryText).multilineTextAlignment(.leading).lineLimit(2) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private var moreMenu: some View {
        Menu { actions } label: {
            Image(systemName: "ellipsis").font(.body.weight(.semibold)).foregroundStyle(GT.secondaryText)
                .frame(width: GT.Metric.touch, height: GT.Metric.touch).contentShape(Rectangle())
        }
        .accessibilityLabel("Weitere Aktionen")
    }

    @ViewBuilder private var actions: some View {
        if link.isConnected, !gate.active {
            Button("Auf Fernseher abspielen", systemImage: "tv") { link.play(item) }
            Button("Beim Fernseher einreihen", systemImage: "text.badge.plus") { link.addToQueue(item) }
        }
        Button("Später ansehen", systemImage: "clock") { saveForLater() }
        if !gate.active, let url = ShareURL.video(item.videoId) { ShareLink(item: url) { Label("Link teilen", systemImage: "square.and.arrow.up") } }
        // Kein eigenes `DownloadsModel` je Zeile: erst beim Antippen eins anlegen (es lebt, bis sein Einreihen-Task fertig ist).
        if !gate.active { DownloadQualityMenu { DownloadsModel().enqueue(item, quality: $0) } }
        if let id = item.channelId, let name = item.channelName {
            Button("Kanal „\(name)“ öffnen", systemImage: "person.crop.circle") { app.channelRoute = ChannelRef(channelId: id, name: name) }
        }
        if canHide {
            Button("Nicht interessiert", systemImage: "hand.thumbsdown") { HiddenStore.shared.change { $0.hide(item) } }
            if let name = item.channelName {
                Button("Kanal „\(name)“ ausblenden", systemImage: "eye.slash") { HiddenStore.shared.change { $0.hideChannel(of: item) } }
            }
        }
    }

    static func format(_ seconds: Int64) -> String {
        let h = seconds / 3600, m = seconds % 3600 / 60, s = seconds % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }
}
