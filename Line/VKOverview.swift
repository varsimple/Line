import SwiftUI

struct VKOverviewContent: View {
    var page: VKPage
    private let names = ["Для вас", "Открытия", "Новинки"]
    private var personal: [VKAlbum] {
        names.compactMap { name in page.albums.first { $0.title.localizedCaseInsensitiveCompare(name) == .orderedSame } }
    }
    private var personalIDs: Set<String> { Set(personal.map(\.id)) }
    private var groups: [VKCatalogBlock] {
        page.blocks.filter { block in
            !block.chart && (!block.tracks.isEmpty || block.albums.contains { !personalIDs.contains($0.id) })
        }
    }
    var body: some View {
        LazyVStack(alignment: .leading, spacing: 30) {
            if !personal.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 12) {
                        ForEach(personal) { album in
                            NavigationLink { VKCollectionView(destination: .album(album)) } label: { PersonalMixCard(album: album) }.buttonStyle(.plain)
                        }
                    }
                }.contentMargins(.trailing, 1)
            }
            if groups.isEmpty {
                if !page.albums.isEmpty {
                    VKAlbumGrid(albums: page.albums.filter { !personalIDs.contains($0.id) })
                }
                if !page.tracks.isEmpty {
                    OverviewTrackCard(block: VKCatalogBlock(id: "overview-tracks", title: "Рекомендации", tracks: page.tracks))
                }
            } else {
                ForEach(groups) { block in
                    VStack(alignment: .leading, spacing: 16) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(block.title.isEmpty ? "Рекомендации" : block.title).font(.title3.bold())
                            Spacer()
                            if let section = block.sectionID {
                                NavigationLink { VKCollectionView(destination: .section(section, block.title)) } label: { Image(systemName: "arrow.up.right").font(.subheadline) }.accessibilityLabel("Все: " + block.title)
                            }
                        }
                        let albums = block.albums.filter { !personalIDs.contains($0.id) }
                        if !albums.isEmpty {
                            ScrollView(.horizontal, showsIndicators: false) {
                                LazyHStack(alignment: .top, spacing: 14) {
                                    ForEach(albums) { album in
                                        NavigationLink { VKCollectionView(destination: .album(album)) } label: {
                                            VStack(alignment: .leading, spacing: 9) {
                                                RemoteArtwork(url: album.artworkURL, size: 152)
                                                Text(album.title).font(.subheadline.weight(.medium)).foregroundStyle(.white).lineLimit(2)
                                                if !album.artists.isEmpty { Text(album.artists.map(\.name).joined(separator: ", ")).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                                            }.frame(width: 152, alignment: .leading)
                                        }.buttonStyle(.plain)
                                    }
                                }
                            }
                        }
                        if !block.tracks.isEmpty { OverviewTrackCard(block: block) }
                    }
                }
            }
        }
    }
}
struct PersonalMixCard: View {
    var album: VKAlbum
    private var symbol: String {
        switch album.title.lowercased() { case "для вас": return "waveform"; case "открытия": return "sparkles"; default: return "bolt.fill" }
    }
    var body: some View {
        ZStack(alignment: .bottomLeading) {
            RemoteArtwork(url: album.artworkURL, size: 150)
            LinearGradient(colors: [.clear, .black.opacity(0.75)], startPoint: .center, endPoint: .bottom)
            VStack(alignment: .leading, spacing: 10) {
                Image(systemName: symbol).font(.system(size: 24, weight: .medium))
                Text(album.title).font(.headline)
            }.foregroundStyle(.white).padding(16)
        }.frame(width: 150, height: 150).clipShape(RoundedRectangle(cornerRadius: 22))
    }
}

struct OverviewTrackCard: View {
    var block: VKCatalogBlock
    var body: some View {
        NavigationLink {
            VKCollectionView(destination: .block(block))
        } label: {
            HStack(spacing: 16) {
                RemoteArtwork(url: block.tracks.first?.artworkURL, size: 76, symbol: "waveform")
                Text(block.title.isEmpty ? "Рекомендации" : block.title).font(.headline).foregroundStyle(.white).lineLimit(2)
                Spacer(minLength: 8)
                Image(systemName: "chevron.right").font(.subheadline).foregroundStyle(.secondary)
            }.padding(12).background(.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 22))
        }.buttonStyle(.plain)
    }
}
