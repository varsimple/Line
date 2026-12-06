import Foundation

struct Track: Identifiable, Codable, Equatable {
    var id = UUID()
    var title: String
    var artist: String
    var filename: String
    var duration: Double
    var favorite = false
    var sourceURL: URL? = nil
    var vkID: String? = nil
    var accessKey: String? = nil
    var artworkURL: URL? = nil
    var artworkFilename: String? = nil
    var localAssetPath: String? = nil
    var album: VKAlbum? = nil
    var artists: [VKArtist]? = nil
    var subtitle: String? = nil
    var trackNumber: Int? = nil
}
struct Playlist: Identifiable, Codable {
    static let favoritesID = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
    var isFavorites: Bool { id == Self.favoritesID }
    var id = UUID()
    var name: String
    var tracks: [UUID] = []
}
struct Library: Codable {
    var tracks: [Track] = []
    var playlists: [Playlist] = []
    var favoriteOrder: [UUID]? = nil
    var orderedFavorites: [Track] {
        let favorites = tracks.filter(\.favorite)
        let byID = Dictionary(favorites.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var seen = Set<UUID>()
        let ids = (favoriteOrder ?? []) + favorites.map(\.id)
        return ids.compactMap { id in guard seen.insert(id).inserted else { return nil }; return byID[id] }
    }
    mutating func moveFavorite(_ id: UUID, to target: UUID) {
        var ids = orderedFavorites.map(\.id)
        guard id != target, let from = ids.firstIndex(of: id), let to = ids.firstIndex(of: target) else { return }
        ids.remove(at: from); ids.insert(id, at: min(to, ids.count)); favoriteOrder = ids
    }
}


struct VKArtist: Identifiable, Codable, Equatable, Hashable {
    var id: String
    var name: String
    var artworkURL: URL? = nil
}
struct VKAlbum: Identifiable, Codable, Equatable, Hashable {
    var id: String { "\(ownerID)_\(playlistID)" }
    var ownerID: String
    var playlistID: String
    var title: String
    var accessKey: String? = nil
    var artworkURL: URL? = nil
    var year: Int? = nil
    var count: Int? = nil
    var isAlbum: Bool? = nil
    var artists: [VKArtist] = []
}
struct VKCatalogBlock: Identifiable {
    var id: String
    var title: String
    var tracks: [Track] = []
    var albums: [VKAlbum] = []
    var artists: [VKArtist] = []
    var sectionID: String? = nil
    var chart = false
}
struct VKCatalogLink: Identifiable {
    var id: String
    var title: String
    var url: String
    var sectionID: String?
}
enum VKContinuation: Equatable {
    case catalog(String, String)
    case search(String, Int)
    case artist(VKArtist, Int)
    case album(VKAlbum, Int)
    var key: String {
        switch self {
        case .catalog(let section, let cursor): return "catalog:" + section + ":" + cursor
        case .search(let query, let offset): return "search:" + query + ":" + String(offset)
        case .artist(let artist, let offset): return "artist:" + artist.id + ":" + String(offset)
        case .album(let album, let offset): return "album:" + album.id + ":" + String(offset)
        }
    }
}
struct VKPage {
    var sectionID: String = ""
    var next: String = ""
    var tracks: [Track] = []
    var albums: [VKAlbum] = []
    var artists: [VKArtist] = []
    var blocks: [VKCatalogBlock] = []
    var links: [VKCatalogLink] = []
    var continuation: VKContinuation? = nil
    var release: VKAlbum? = nil
    mutating func append(_ page: VKPage) {
        var trackIDs = Set(tracks.map { $0.vkID ?? $0.id.uuidString })
        tracks += page.tracks.filter { trackIDs.insert($0.vkID ?? $0.id.uuidString).inserted }
        var albumIDs = Set(albums.map(\.id))
        albums += page.albums.filter { albumIDs.insert($0.id).inserted }
        var artistIDs = Set(artists.map(\.id))
        artists += page.artists.filter { artistIDs.insert($0.id).inserted }
        var linkIDs = Set(links.map(\.id))
        links += page.links.filter { linkIDs.insert($0.id).inserted }
        for incoming in page.blocks {
            if let index = blocks.firstIndex(where: { $0.id == incoming.id }) {
                var group = VKPage(tracks: blocks[index].tracks, albums: blocks[index].albums, artists: blocks[index].artists)
                group.append(VKPage(tracks: incoming.tracks, albums: incoming.albums, artists: incoming.artists))
                blocks[index].tracks = group.tracks; blocks[index].albums = group.albums; blocks[index].artists = group.artists
                if let sectionID = incoming.sectionID { blocks[index].sectionID = sectionID }
            } else { blocks.append(incoming) }
        }
        if let release = page.release { self.release = release }
        next = page.next; continuation = page.continuation
        if !page.sectionID.isEmpty { sectionID = page.sectionID }
    }
}

enum VKFailure: LocalizedError {
    case login, format, unavailable(String), noMatch
    var errorDescription: String? {
        switch self {
        case .login: return "Нужно войти в ВК"
        case .format: return "ВК вернул незнакомый формат данных"
        case .unavailable(let message): return message
        case .noMatch: return "Не удалось найти этот трек в ВК"
        }
    }
}
