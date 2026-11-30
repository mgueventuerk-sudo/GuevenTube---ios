import SwiftUI
import CryptoKit
import ImageIO
import GuevenCore

// MARK: Listen und Bildschirme

extension View {
    /// Einheitliche Liste: ohne Trennlinien-Rahmen, Hintergrund in der App-Farbe.
    func gtList() -> some View {
        listStyle(.plain).scrollContentBackground(.hidden).background(GT.background)
    }

    /// Einheitliches „Fertig“ für Dialoge, die nur geschlossen werden: immer rechts oben (Apple-Konvention).
    /// „Abbrechen“ (verwirft etwas) steht dagegen immer links.
    func doneToolbar(_ dismiss: @escaping () -> Void) -> some View {
        toolbar { ToolbarItem(placement: .topBarTrailing) {
            Button("Fertig", action: dismiss).fontWeight(.semibold)
        } }
    }
}

// MARK: Chips (Aktionsleiste im Player, Filter)

/// Runde Schaltfläche mit Symbol und Text, immer in derselben Höhe und Reihenfolge-Optik.
struct ChipLabel: View {
    let title: String
    let systemImage: String
    var body: some View {
        Label(title, systemImage: systemImage)
            .font(.subheadline.weight(.medium))
            .lineLimit(1)
            .padding(.horizontal, 14)
            .frame(minHeight: 36)
            .background(GT.surface, in: Capsule())
            .foregroundStyle(.primary)
            .contentShape(Capsule())
    }
}

struct ChipButton: View {
    let title: String
    let systemImage: String
    let action: () -> Void
    var body: some View {
        Button(action: action) { ChipLabel(title: title, systemImage: systemImage) }
            .buttonStyle(.plain)
            .frame(minHeight: GT.Metric.touch)
    }
}

// MARK: Vorschaubild

// MARK: Vorschaubild-Cache

/// Kleine, cookie-freie Bildpipeline für Listen: Speicher- und Disk-Cache, Größenbegrenzung und Downsample auf
/// höchstens 480 px. YouTube-Vorschaubilder sind klein; unerwartet große Antworten werden verworfen.
private enum ThumbnailCache {
    private static let memory = NSCache<NSURL, UIImage>()
    private static let lock = NSLock()
    private static var inFlight: [URL: Task<UIImage?, Never>] = [:]
    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.timeoutIntervalForRequest = 8
        config.urlCache = URLCache(memoryCapacity: 8 * 1024 * 1024, diskCapacity: 64 * 1024 * 1024)
        return URLSession(configuration: config)
    }()

    static func image(for url: URL) async -> UIImage? {
        if let cached = memory.object(forKey: url as NSURL) { return cached }
        if let disk = loadDisk(url) { memory.setObject(disk, forKey: url as NSURL); return disk }
        let entry: (task: Task<UIImage?, Never>, owner: Bool) = lock.withLock {
            if let running = inFlight[url] { return (running, false) }
            let created = Task.detached(priority: .utility) { await download(url) }
            inFlight[url] = created
            return (created, true)
        }
        let image = await entry.task.value
        if entry.owner { lock.withLock { inFlight[url] = nil } }
        if let image { memory.setObject(image, forKey: url as NSURL) }
        return image
    }

    private static func download(_ url: URL) async -> UIImage? {
        guard let (data, response) = try? await session.data(from: url),
              data.count <= 5_000_000,
              (response as? HTTPURLResponse)?.mimeType?.hasPrefix("image/") == true,
              let image = downsample(data, maxPixel: 480) else { return nil }
        saveDisk(data, for: url)
        return image
    }

    private static func downsample(_ data: Data, maxPixel: Int) -> UIImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixel,
                kCGImageSourceCreateThumbnailWithTransform: true,
              ] as CFDictionary) else { return nil }
        return UIImage(cgImage: cg)
    }

    private static func file(for url: URL) -> URL? {
        guard let base = try? FileManager.default.url(for: .cachesDirectory, in: .userDomainMask, appropriateFor: nil, create: true) else { return nil }
        let dir = base.appendingPathComponent("video-thumbnails", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let key = SHA256.hash(data: Data(url.absoluteString.utf8)).map { String(format: "%02x", $0) }.joined()
        return dir.appendingPathComponent(key)
    }

    private static func loadDisk(_ url: URL) -> UIImage? {
        guard let file = file(for: url), let data = try? Data(contentsOf: file) else { return nil }
        return downsample(data, maxPixel: 480)
    }

    private static func saveDisk(_ data: Data, for url: URL) {
        guard let file = file(for: url) else { return }
        try? data.write(to: file, options: .atomic)
    }
}

private struct CachedThumbnailImage: View {
    let url: URL?
    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image { Image(uiImage: image).resizable().aspectRatio(contentMode: .fill) }
            else { GT.surface }
        }
        .task(id: url) {
            image = nil
            guard let url else { return }
            image = await ThumbnailCache.image(for: url)
        }
    }
}


struct VideoThumbnail: View {
    let url: String
    let item: VideoItem
    var corner: CGFloat = GT.Metric.cornerThumb

    var body: some View {
        Color.clear
            .aspectRatio(16 / 9, contentMode: .fit)
            .overlay {
                CachedThumbnailImage(url: URL(string: url))
            }
            .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
            .overlay(alignment: .bottomTrailing) { badge.padding(6) }
            .accessibilityHidden(true)
    }

    @ViewBuilder private var badge: some View {
        if item.isLive {
            Text("LIVE").font(.caption2.bold()).padding(.horizontal, 6).padding(.vertical, 3)
                .background(GT.live, in: RoundedRectangle(cornerRadius: 4)).foregroundStyle(.white)
        } else if let d = item.durationSeconds {
            Text(VideoRow.format(d)).font(.caption2.weight(.semibold)).monospacedDigit().padding(.horizontal, 6).padding(.vertical, 3)
                .background(.black.opacity(0.75), in: RoundedRectangle(cornerRadius: 4)).foregroundStyle(.white)
        }
    }
}
