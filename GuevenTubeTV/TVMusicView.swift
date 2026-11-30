import SwiftUI
import GuevenCore

struct TVMusicView: View {
    @EnvironmentObject var music: MusicModel
    @EnvironmentObject var app: AppModel

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 28) {
                    if let e = music.error { Text(e).foregroundStyle(.secondary) }
                    ForEach(Array(music.sections.enumerated()), id: \.offset) { _, section in
                        sectionView(section)
                    }
                }
                .tvPage().padding(.vertical, 30)
            }
            .overlay { if music.loading && music.sections.isEmpty { ProgressView() } }
            .navigationDestination(for: MusicCollection.self) { TVMusicDetailView(collection: $0) }
            .task { if music.sections.isEmpty { await music.loadHome() } }
        }
    }

    @ViewBuilder private func sectionView(_ section: MusicSection) -> some View {
        let songs = section.items.compactMap { item -> MusicSong? in if case .song(let s) = item { return s }; return nil }
        let collections = section.items.compactMap { item -> MusicCollection? in if case .collection(let c) = item { return c }; return nil }
        if !section.title.isEmpty { Text(section.title).font(.title3.weight(.semibold)) }
        if !collections.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 36) {
                    ForEach(collections, id: \.browseId) { c in
                        NavigationLink(value: c) {
                            VStack(alignment: .leading, spacing: 8) {
                                AsyncImage(url: URL(string: c.thumbnailUrl ?? "")) { phase in
                                    if case .success(let image) = phase { image.resizable().aspectRatio(contentMode: .fill) } else { GT.surface }
                                }
                                .frame(width: 260, height: 260).clipped()
                                Text(c.title).font(.callout.weight(.semibold)).lineLimit(1).frame(width: 260, alignment: .leading)
                            }
                        }
                        .buttonStyle(.card)
                    }
                }
                .padding(.vertical, 30)
            }
        }
        ForEach(Array(songs.enumerated()), id: \.offset) { i, s in
            TVSongRow(song: s) { music.play(songs, index: i) }
        }
    }
}

struct TVMusicDetailView: View {
    @EnvironmentObject var music: MusicModel
    let collection: MusicCollection
    @State private var detail: MusicDetail?
    @State private var error: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Text(detail?.title.isEmpty == false ? detail!.title : collection.title).font(.title2.bold())
                if let error { Text(error).foregroundStyle(.secondary) }
                if let d = detail, !d.tracks.isEmpty {
                    Button { music.play(d.tracks, index: 0) } label: { Label("Alle abspielen", systemImage: "play.fill").padding(10) }
                    ForEach(Array(d.tracks.enumerated()), id: \.offset) { i, s in
                        TVSongRow(song: s) { music.play(d.tracks, index: i) }
                    }
                } else if detail == nil && error == nil { ProgressView() }
            }
            .tvPage().padding(.vertical, 30)
        }
        .task {
            do { detail = try await music.detail(collection.browseId) } catch { self.error = GTError.text(error) }
        }
    }
}
