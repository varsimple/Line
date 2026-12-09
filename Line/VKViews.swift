import SwiftUI
import ImageIO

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
// Decode thumbnails off the main thread and share a bounded cache across screens.
private final class ArtworkCache: @unchecked Sendable {
    static let shared = ArtworkCache()
    let images = NSCache<NSString, UIImage>()
    let session: URLSession
    init() {
        images.totalCostLimit = 32 * 1024 * 1024; images.countLimit = 250
        let configuration = URLSessionConfiguration.default
        configuration.httpMaximumConnectionsPerHost = 4
        configuration.timeoutIntervalForRequest = 20
        configuration.urlCache = URLCache(memoryCapacity: 4 * 1024 * 1024, diskCapacity: 64 * 1024 * 1024, diskPath: "artwork")
        session = URLSession(configuration: configuration)
    }
    func image(_ url: URL, pixels: Int) async -> UIImage? {
        let key = "\(url.absoluteString)#\(pixels)" as NSString
        if let image = images.object(forKey: key) { return image }
        let worker = Task.detached(priority: .utility) {
            let data: Data
            do {
                if url.isFileURL { data = try Data(contentsOf: url) }
                else {
                    let (received, response) = try await self.session.data(from: url)
                    guard (response as? HTTPURLResponse).map({ (200...299).contains($0.statusCode) }) ?? false else { return nil as UIImage? }
                    data = received
                }
                try Task.checkCancellation()
                guard let source = CGImageSourceCreateWithData(data as CFData, nil),
                      let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: pixels, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceShouldCacheImmediately: true] as CFDictionary) else { return nil }
                let image = UIImage(cgImage: cg)
                self.images.setObject(image, forKey: key, cost: cg.bytesPerRow * cg.height)
                return image
            } catch { return nil }
        }
        return await withTaskCancellationHandler(operation: { await worker.value }, onCancel: { worker.cancel() })
    }
}
private struct CachedArtwork: View {
    var url: URL?
    var size: CGFloat
    var symbol = "music.note"
    @State private var image: UIImage?
    private var pixels: Int { size <= 80 ? 180 : 1000 }
    private var identity: String { "\(url?.absoluteString ?? "")#\(pixels)" }
    var body: some View {
        Group {
            if let image { Image(uiImage: image).resizable().scaledToFill() }
            else { Cover(size: size, symbol: symbol) }
        }.frame(width: size, height: size).clipped()
            .task(id: identity) {
                image = nil
                guard let url else { return }
                let loaded = await ArtworkCache.shared.image(url, pixels: pixels)
                guard !Task.isCancelled else { return }
                image = loaded
            }
    }
}
struct TrackArtwork: View {
    var track: Track
    var size: CGFloat
    private var url: URL? {
        if let filename = track.artworkFilename {
            return FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent(filename)
        }
        return track.artworkURL
    }
    var body: some View {
        CachedArtwork(url: url, size: size).clipShape(RoundedRectangle(cornerRadius: size * 0.12)).accessibilityHidden(true)
    }
}
struct RemoteArtwork: View {
    var url: URL?
    var size: CGFloat
    var symbol = "music.note.list"
    var body: some View {
        CachedArtwork(url: url, size: size, symbol: symbol).clipShape(RoundedRectangle(cornerRadius: size * 0.12))
    }
}
struct DiscoverView: View {
    @EnvironmentObject var vk: VKClient
    @EnvironmentObject var store: MusicStore
    @State private var login = false
    @EnvironmentObject private var overview: OverviewState
    var active = true
    private var page: VKPage { overview.page }
    private var loading: Bool { overview.loading }
    private var loadingMore: Bool { overview.loadingMore }
    private var message: String? { overview.message }
    private var moreError: String? { overview.moreError }
    private var pendingPages: [VKContinuation] { overview.pendingPages }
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
                        if vk.verification != nil { Button("Пройти проверку ВК") { vk.verificationPresented = true } }
                        HStack(spacing: 12) {
                            Button { store.startWave() } label: {
                                HStack { Image(systemName: "waveform"); Text("Моя волна"); Spacer(); if store.startingWave { ProgressView().tint(.black) } else { Image(systemName: "play.fill") } }
                                    .font(.headline).foregroundStyle(.black).padding(20).background(accent, in: RoundedRectangle(cornerRadius: 20))
                            }.disabled(store.startingWave)
                            .contextMenu { Button("Микс ВК: для тебя") { store.startWave() }; Button("Микс из моей музыки ВК") { store.startWave(libraryOnly: true) } }
                            NavigationLink { VKCollectionView(destination: .chart) } label: { Image(systemName: "chart.bar.fill").font(.title2).foregroundStyle(.white).frame(width: 64, height: 64).background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 20)) }.accessibilityLabel("Чарт ВК")
                        }
                        if loading && page.blocks.isEmpty && page.albums.isEmpty { ContentSkeleton().transition(.opacity) }
                        if let message {
                            VStack(spacing: 12) { Text(message).font(.subheadline).foregroundStyle(.secondary); Button("Повторить") { Task { await load() } } }.frame(maxWidth: .infinity).padding(.vertical, 30)
                        }
                        VKOverviewContent(page: page)
                        if !pendingPages.isEmpty {
                            if let moreError { Text(moreError).font(.caption).foregroundStyle(.secondary) }
                            Button { Task { await loadMore() } } label: {
                                HStack { if loadingMore { Image(systemName: "sparkles").symbolEffect(.pulse) }; Text(moreError == nil ? "Ещё разделы" : "Повторить") }.frame(maxWidth: .infinity).padding(.vertical, 12)
                            }.disabled(loadingMore)
                        }
                    }
                }.padding(20)
            }.background(appBackground).navigationTitle("Обзор")
                .toolbar {
                    SearchButton()
                    if vk.connected { Button { login = true } label: { Image(systemName: "person.crop.circle.badge.checkmark") }.accessibilityLabel("Аккаунт ВК") }
                }
                .task(id: active && vk.connected) { if active && vk.connected { await overview.load(client: vk) } }
                .refreshable { if vk.connected { await load() } }
        }.sheet(isPresented: $login) { VKLoginView() }
    }
    private func load() async { await overview.load(client: vk, force: true) }
    private func loadMore() async { await overview.more(client: vk) }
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
                        Text(album.kindLabel + (album.count.map { " · \($0) треков" } ?? "")).font(.caption2).foregroundStyle(.secondary)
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
                            if ranked { Text(String(index + 1)).font(.caption.monospacedDigit()).foregroundStyle(.secondary).frame(width: 34, alignment: .trailing).lineLimit(1).minimumScaleFactor(0.75) }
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
    private var skeletonKind: SkeletonKind {
        if case .artist = destination { return artistTab == 1 ? .albums : .tracks }
        if case .block(let block) = destination, !block.albums.isEmpty { return .albums }
        return .tracks
    }
    var body: some View {
        Group {
            if ranked { ChartView() }
            else { collectionBody }
        }
    }
    private var collectionBody: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 24) {
                if case .artist = destination {
                    Picker("Исполнитель", selection: $artistTab) { Text("Треки").tag(0); Text("Альбомы").tag(1) }.pickerStyle(.segmented)
                }
                if case .album(let original) = destination {
                    let album = page.release ?? original
                    VStack(spacing: 16) {
                        RemoteArtwork(url: album.artworkURL, size: 220)
                        Text(album.kindLabel + (album.year.map { " · \($0)" } ?? "")).font(.caption).foregroundStyle(.secondary)
                        ForEach(album.artists) { artist in NavigationLink(artist.name) { VKCollectionView(destination: .artist(artist)) } }
                        HStack {
                            Button { if let first = page.tracks.first(where: { !store.isUnavailable($0) }) { store.play(first, in: page.tracks) } } label: { Label("Слушать", systemImage: "play.fill") }.buttonStyle(.borderedProminent).foregroundStyle(.black).disabled(page.tracks.isEmpty)
                            Button { for track in page.tracks { store.download(track) } } label: { Image(systemName: "arrow.down.circle") }.buttonStyle(.bordered).disabled(page.tracks.isEmpty).accessibilityLabel("Скачать загруженные треки альбома")
                        }
                    }.frame(maxWidth: .infinity)
                }
                if loading && page.tracks.isEmpty && page.albums.isEmpty { ContentSkeleton(kind: skeletonKind).transition(.opacity) }
                if let message { VStack(spacing: 12) { Text(message).font(.subheadline).foregroundStyle(.secondary); Button("Повторить") { Task { await load() } } }.frame(maxWidth: .infinity) }
                if case .artist = destination {
                    if artistTab == 0 { VKCatalogContent(page: VKPage(tracks: page.tracks)) }
                    else { VKAlbumGrid(albums: page.albums.filter { $0.isAlbum == true }) }
                } else { VKCatalogContent(page: page, ranked: ranked) }
                if !loading && message == nil && page.tracks.isEmpty && page.albums.isEmpty { ContentUnavailableView("Пока пусто", systemImage: "music.note") }
                PaginationFooter(continuation: page.continuation, loading: loading, error: moreError, kind: skeletonKind) { await load(more: true) }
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
    var kind: SkeletonKind = .tracks
    var load: () async -> Void
    var body: some View {
        Group {
            if let error {
                VStack(spacing: 10) {
                    Text(error).font(.caption).foregroundStyle(.secondary)
                    Button("Повторить загрузку") { Task { await load() } }
                }.frame(maxWidth: .infinity).padding(.vertical, 16)
            } else if let continuation {
                ContentSkeleton(kind: kind, compact: true).padding(.vertical, 12)
                    .task(id: continuation.key) { await load() }
            }
        }
    }
}
