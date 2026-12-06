import SwiftUI

// Destinations keep source IDs, not expiring media URLs.
enum VKDestination: Identifiable {
    case chart
    case album(VKAlbum)
    case artist(VKArtist)
    case section(String, String)
    case block(VKCatalogBlock)
    var id: String {
        switch self { case .chart: return "chart"; case .album(let album): return "album:" + album.id; case .artist(let artist): return "artist:" + artist.id; case .section(let id, _): return "section:" + id; case .block(let block): return "block:" + block.id }
    }
    var title: String {
        switch self { case .chart: return "Чарт ВК"; case .album(let album): return album.title; case .artist(let artist): return artist.name; case .section(_, let title): return title; case .block(let block): return block.title }
    }
}
struct TrackArtwork: View {
    var track: Track
    var size: CGFloat
    private var localImage: UIImage? {
        guard let filename = track.artworkFilename else { return nil }
        return UIImage(contentsOfFile: FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent(filename).path)
    }
    var body: some View {
        Group {
            if let localImage { Image(uiImage: localImage).resizable().scaledToFill() }
            else { AsyncImage(url: track.artworkURL) { image in image.resizable().scaledToFill() } placeholder: { Cover(size: size) } }
        }.frame(width: size, height: size).clipped().clipShape(RoundedRectangle(cornerRadius: size * 0.12)).accessibilityHidden(true)
    }
}
struct RemoteArtwork: View {
    var url: URL?
    var size: CGFloat
    var symbol = "music.note.list"
    var body: some View {
        AsyncImage(url: url) { image in image.resizable().scaledToFill() } placeholder: { Cover(size: size, symbol: symbol) }
            .frame(width: size, height: size).clipped().clipShape(RoundedRectangle(cornerRadius: size * 0.12))
    }
}
struct DiscoverView: View {
    @EnvironmentObject var vk: VKClient
    @EnvironmentObject var store: MusicStore
    @State private var login = false
    @State private var page = VKPage()
    @State private var loading = false
    @State private var message: String?
    @State private var generation = UUID()
    @State private var loadingMore = false
    @State private var moreError: String?
    @State private var seenPages: Set<String> = []
    @State private var pendingPages: [VKContinuation] = []
    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 24) {
                    if !vk.connected {
                        VStack(spacing: 24) {
                            Image(systemName: "waveform").font(.system(size: 48, weight: .light)).foregroundStyle(accent)
                            Button("Подключить ВК") { login = true }.buttonStyle(.borderedProminent).foregroundStyle(.black)
                        }.frame(maxWidth: .infinity).padding(.top, 100)
                    } else {
                        HStack(spacing: 12) {
                            Button { store.startWave() } label: {
                                HStack { Image(systemName: "waveform"); Text("Моя волна"); Spacer(); if store.startingWave { ProgressView().tint(.black) } else { Image(systemName: "play.fill") } }
                                    .font(.headline).foregroundStyle(.black).padding(20).background(accent, in: RoundedRectangle(cornerRadius: 20))
                            }.disabled(store.startingWave)
                            NavigationLink { VKCollectionView(destination: .chart) } label: { Image(systemName: "chart.bar.fill").font(.title2).foregroundStyle(.white).frame(width: 64, height: 64).background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 20)) }.accessibilityLabel("Чарт ВК")
                        }
                        if loading { ProgressView().frame(maxWidth: .infinity).padding(30) }
                        if let message {
                            VStack(spacing: 12) { Text(message).font(.subheadline).foregroundStyle(.secondary); Button("Повторить") { Task { await load() } } }.frame(maxWidth: .infinity).padding(.vertical, 30)
                        }
                        VKOverviewContent(page: page)
                        if !pendingPages.isEmpty {
                            if let moreError { Text(moreError).font(.caption).foregroundStyle(.secondary) }
                            Button { Task { await loadMore() } } label: {
                                HStack { if loadingMore { ProgressView() }; Text(moreError == nil ? "Ещё разделы" : "Повторить") }.frame(maxWidth: .infinity).padding(.vertical, 12)
                            }.disabled(loadingMore)
                        }
                    }
                }.padding(20)
            }.background(appBackground).navigationTitle("Обзор")
                .toolbar {
                    SearchButton()
                    if vk.connected { Button { login = true } label: { Image(systemName: "person.crop.circle.badge.checkmark") }.accessibilityLabel("Аккаунт ВК") }
                }
                .task(id: vk.connected) { if vk.connected && page.blocks.isEmpty && page.albums.isEmpty { await load() } }
                .refreshable { if vk.connected { await load() } }
        }.sheet(isPresented: $login) { VKLoginView() }
    }
    private func load() async {
        let token = UUID(); generation = token; loading = true; loadingMore = false; moreError = nil; seenPages = []; pendingPages = []; message = nil
        defer { if generation == token { loading = false } }
        do {
            async let general = vk.catalog()
            async let explore = vk.catalog("explore")
            var results: [VKPage] = []
            var failure: Error?
            do { results.append(try await general) } catch { failure = error }
            do { results.append(try await explore) } catch { failure = error }
            if results.isEmpty { throw failure ?? VKFailure.format }
            guard generation == token, !Task.isCancelled else { return }
            var merged = VKPage()
            for result in results {
                // Overview owns metadata/previews only. Tracks enter the player store after opening a card.
                merged.append(result)
                if let continuation = result.continuation, !pendingPages.contains(continuation) { pendingPages.append(continuation) }
            }
            merged.continuation = nil
            page = merged
        } catch { if generation == token, !Task.isCancelled { message = error.localizedDescription } }
    }
    private func loadMore() async {
        guard !loading, !loadingMore, let continuation = pendingPages.first else { return }
        if seenPages.contains(continuation.key) { pendingPages.removeFirst(); return }
        let token = generation; loadingMore = true; moreError = nil
        defer { if generation == token { loadingMore = false } }
        do {
            let result = try await vk.continuePage(continuation)
            guard generation == token, !Task.isCancelled else { return }
            seenPages.insert(continuation.key); pendingPages.removeFirst()
            if let next = result.continuation, !seenPages.contains(next.key), !pendingPages.contains(next) { pendingPages.append(next) }
            page.append(result); page.continuation = nil
        } catch { if generation == token, !Task.isCancelled { moreError = error.localizedDescription } }
    }
}
struct VKAlbumGrid: View {
    let albums: [VKAlbum]
    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 145), spacing: 16)], alignment: .leading, spacing: 22) {
            ForEach(albums) { album in
                NavigationLink { VKCollectionView(destination: .album(album)) } label: {
                    VStack(alignment: .leading, spacing: 9) {
                        GeometryReader { proxy in RemoteArtwork(url: album.artworkURL, size: proxy.size.width) }.aspectRatio(1, contentMode: .fit)
                        Text(album.title).font(.subheadline.weight(.medium)).foregroundStyle(.white).lineLimit(2)
                        if !album.artists.isEmpty { Text(album.artists.map(\.name).joined(separator: ", ")).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                    }
                }.buttonStyle(.plain)
            }
        }
    }
}
struct VKArtistList: View {
    let artists: [VKArtist]
    var body: some View {
        LazyVStack(spacing: 16) { ForEach(artists) { artist in
            NavigationLink { VKCollectionView(destination: .artist(artist)) } label: {
                HStack(spacing: 16) { RemoteArtwork(url: artist.artworkURL, size: 52, symbol: "person.fill").clipShape(Circle()); Text(artist.name).foregroundStyle(.white); Spacer(); Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary) }
            }.buttonStyle(.plain)
        } }
    }
}
struct VKCatalogContent: View {
    let page: VKPage
    var ranked = false
    var body: some View {
        LazyVStack(alignment: .leading, spacing: 24) {
            if !page.albums.isEmpty { VKAlbumGrid(albums: page.albums) }
            if !page.tracks.isEmpty {
                if !page.albums.isEmpty { Text("Треки").font(.title3.bold()) }
                LazyVStack(spacing: 16) {
                    ForEach(Array(page.tracks.enumerated()), id: \.element.id) { index, track in
                        HStack(spacing: 10) {
                            if ranked { Text(String(index + 1)).font(.caption.monospacedDigit()).foregroundStyle(.secondary).frame(width: 20) }
                            TrackRow(track: track, context: page.tracks)
                        }
                    }
                }
            }
        }
    }
}
struct VKCollectionView: View {
    let destination: VKDestination
    @EnvironmentObject var vk: VKClient
    @EnvironmentObject var store: MusicStore
    @State private var page = VKPage()
    @State private var loading = false
    @State private var message: String?
    @State private var seenCursors: Set<String> = []
    @State private var artistTab = 0
    @State private var loadGeneration = UUID()
    @State private var moreError: String?
    private var ranked: Bool { if case .chart = destination { return true }; return false }
    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 24) {
                if case .artist = destination {
                    Picker("Исполнитель", selection: $artistTab) { Text("Треки").tag(0); Text("Альбомы").tag(1) }.pickerStyle(.segmented)
                }
                if case .album(let original) = destination {
                    let album = page.release ?? original
                    VStack(spacing: 16) {
                        RemoteArtwork(url: album.artworkURL, size: 220)
                        if let year = album.year { Text(String(year)).font(.caption).foregroundStyle(.secondary) }
                        ForEach(album.artists) { artist in NavigationLink(artist.name) { VKCollectionView(destination: .artist(artist)) } }
                        HStack {
                            Button { if let first = page.tracks.first { store.play(first, in: page.tracks) } } label: { Label("Слушать", systemImage: "play.fill") }.buttonStyle(.borderedProminent).foregroundStyle(.black).disabled(page.tracks.isEmpty)
                            Button { for track in page.tracks { store.download(track) } } label: { Image(systemName: "arrow.down.circle") }.buttonStyle(.bordered).disabled(page.tracks.isEmpty).accessibilityLabel("Скачать загруженные треки альбома")
                        }
                    }.frame(maxWidth: .infinity)
                }
                if loading && page.tracks.isEmpty && page.albums.isEmpty { ProgressView().frame(maxWidth: .infinity).padding(20) }
                if let message { VStack(spacing: 12) { Text(message).font(.subheadline).foregroundStyle(.secondary); Button("Повторить") { Task { await load() } } }.frame(maxWidth: .infinity) }
                if case .artist = destination {
                    if artistTab == 0 { VKCatalogContent(page: VKPage(tracks: page.tracks)) }
                    else { VKAlbumGrid(albums: page.albums) }
                } else { VKCatalogContent(page: page, ranked: ranked) }
                if !loading && message == nil && page.tracks.isEmpty && page.albums.isEmpty { ContentUnavailableView("Пока пусто", systemImage: "music.note") }
                PaginationFooter(continuation: page.continuation, loading: loading, error: moreError) { await load(more: true) }
            }.padding(20)
        }.background(appBackground).navigationTitle(page.release?.title ?? destination.title).navigationBarTitleDisplayMode(.inline).toolbar { SearchButton() }.task(id: destination.id + ":" + String(artistTab)) { await load() }
    }
    private func load(more: Bool = false) async {
        if more && loading { return }
        let token = more ? loadGeneration : UUID()
        if !more { loadGeneration = token; page = VKPage(); seenCursors = [] }
        let continuation = more ? page.continuation : nil
        if more && continuation == nil { return }
        if let continuation, seenCursors.contains(continuation.key) { page.continuation = nil; return }
        loading = true; message = nil; moreError = nil
        defer { if loadGeneration == token { loading = false } }
        do {
            var result: VKPage
            if let continuation { result = try await vk.continuePage(continuation) }
            else {
                switch destination {
                case .chart: result = try await vk.chart()
                case .album(let album): result = try await vk.albumPage(album)
                case .artist(let artist): result = try await vk.artistPage(artist, releases: artistTab == 1)
                case .section(let id, _): result = try await vk.catalogSection(id)
                case .block(let block):
                    if let sectionID = block.sectionID { result = try await vk.catalogSection(sectionID) }
                    else { result = VKPage(tracks: block.tracks, albums: block.albums, artists: block.artists) }
                }
            }
            try Task.checkCancellation()
            guard loadGeneration == token else { return }
            result.tracks = store.register(result.tracks)
            if let continuation {
                seenCursors.insert(continuation.key); page.append(result)
                if let next = page.continuation, seenCursors.contains(next.key) { page.continuation = nil }
            } else { page = result; seenCursors = [] }
        } catch {
            guard !Task.isCancelled, loadGeneration == token else { return }
            if more { moreError = error.localizedDescription; return }
            let local: [Track]
            switch destination {
            case .album(let album): local = store.library.tracks.filter { $0.album?.id == album.id }
            case .artist(let artist): local = store.library.tracks.filter { $0.artists?.contains(where: { $0.id == artist.id }) == true }
            default: local = []
            }
            if !local.isEmpty { page = VKPage(tracks: local) } else { message = error.localizedDescription }
        }
    }

}

struct VKDestinationSheet: View {
    var destination: VKDestination
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            VKCollectionView(destination: destination)
                .toolbar { ToolbarItem(placement: .topBarLeading) { Button("Закрыть") { dismiss() } } }
        }
    }
}

struct PaginationFooter: View {
    var continuation: VKContinuation?
    var loading: Bool
    var error: String?
    var load: () async -> Void
    var body: some View {
        Group {
            if let error {
                VStack(spacing: 10) {
                    Text(error).font(.caption).foregroundStyle(.secondary)
                    Button("Повторить загрузку") { Task { await load() } }
                }.frame(maxWidth: .infinity).padding(.vertical, 16)
            } else if let continuation {
                ProgressView().frame(maxWidth: .infinity).frame(height: 56)
                    .task(id: continuation.key) { await load() }
            }
        }
    }
}
