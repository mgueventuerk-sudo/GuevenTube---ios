import GuevenCore

extension AppModel {
    /// Spielt einen fertigen Download aus der lokalen Datei (ohne Netz), mit gespeicherter Stelle.
    func playDownload(_ record: DownloadRecord) {
        guard record.status == .done, record.kind != .subtitle, let name = record.fileLocation else { return }
        let file = DownloadManager.downloadsDirectory.appendingPathComponent(name)
        guard FileManager.default.fileExists(atPath: file.path) else {
            NoticeCenter.shared.show("Die Datei wurde nicht gefunden. Lösche den Eintrag und lade neu herunter.")
            return
        }
        let item = VideoItem(videoId: record.videoId, title: record.title, channelName: record.channelName, channelId: record.channelId,
                             thumbnailUrl: record.thumbnailUrl ?? InnerTubeParser.fallbackThumbnail(record.videoId))
        let audio = record.kind == .audio
        play(item, audioOnly: audio, local: LocalMedia(file: file, label: record.qualityLabel, audio: audio))
    }
}
