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
    var genreID: Int? = nil
    var genreName: String? = nil
    var lyricsID: Int64? = nil
    var hasLyrics: Bool? = nil
    var metadataCheckedAt: Date? = nil
    var offersLyrics: Bool { (lyricsID ?? 0) > 0 || hasLyrics == true }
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
    var playCount: Int? = nil
    var followerCount: Int? = nil
    var official: Bool? = nil
    var artists: [VKArtist] = []
    var kindLabel: String { isAlbum == true ? "Альбом" : isAlbum == false ? "Плейлист" : "Подборка" }
}
struct VKCatalogBlock: Identifiable, Codable {
    var id: String
    var title: String
    var tracks: [Track] = []
    var albums: [VKAlbum] = []
    var artists: [VKArtist] = []
    var sectionID: String? = nil
    var chart = false
}
struct VKCatalogLink: Identifiable, Codable {
    var id: String
    var title: String
    var url: String
    var sectionID: String?
}
enum VKContinuation: Equatable, Codable {
    case catalog(String, String)
    case search(String, Int)
    case artist(VKArtist, Int)
    case album(VKAlbum, Int)
    case playlists(String, Int)
    case releases(String, Int)
    case genres([String], Int)
    case genreCollections([String], Bool, [Int], Int)
    case genre(String, Int)
    var key: String {
        switch self {
        case .catalog(let section, let cursor): return "catalog:" + section + ":" + cursor
        case .search(let query, let offset): return "search:" + query + ":" + String(offset)
        case .artist(let artist, let offset): return "artist:" + artist.id + ":" + String(offset)
        case .releases(let query, let offset): return "releases:" + query + ":" + String(offset)
        case .genreCollections(let genres, let albums, let offsets, let turn): return "genre-collections:" + genres.joined(separator: "|") + ":" + String(albums) + ":" + offsets.map(String.init).joined(separator: ",") + ":" + String(turn)
        case .genres(let genres, let position): return "genres:" + genres.joined(separator: "|") + ":" + String(position)
        case .playlists(let query, let offset): return "playlists:" + query + ":" + String(offset)
        case .genre(let query, let offset): return "genre:" + query + ":" + String(offset)
        case .album(let album, let offset): return "album:" + album.id + ":" + String(offset)
        }
    }
}
struct VKPage: Codable {
    var sectionID: String = ""
    var next: String = ""
    var tracks: [Track] = []
    var albums: [VKAlbum] = []
    var artists: [VKArtist] = []
    var blocks: [VKCatalogBlock] = []
    var links: [VKCatalogLink] = []
    var continuation: VKContinuation? = nil
    var release: VKAlbum? = nil
    var sourceDescription: String? = nil
    mutating func append(_ page: VKPage) {
        if let source = page.sourceDescription, sourceDescription?.contains(source) != true {
            let existing = sourceDescription.map { [$0] } ?? []
            sourceDescription = (existing + [source]).joined(separator: " · ")
        }
        let genreTracks = sourceDescription != nil || page.sourceDescription != nil
        var trackIDs = Set(tracks.map { genreTracks ? $0.recordingKey : ($0.vkID ?? $0.id.uuidString) })
        tracks += page.tracks.filter { trackIDs.insert(genreTracks ? $0.recordingKey : ($0.vkID ?? $0.id.uuidString)).inserted }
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
    case login, format, unavailable(String), noMatch, trackUnavailable, verificationRequired
    var errorDescription: String? {
        switch self {
        case .verificationRequired: return "ВК просит подтвердить, что ты не робот. Открой проверку ВК, затем загрузки и синхронизация продолжатся."
        case .login: return "Нужно войти в ВК"
        case .format: return "ВК вернул незнакомый формат данных"
        case .unavailable(let message): return message
        case .trackUnavailable: return "Трек недоступен для воспроизведения"
        case .noMatch: return "Не удалось найти этот трек в ВК"
        }
    }
}

// A shuffled bag: each ID is drawn once. Appends do not replay consumed tracks.
struct ShuffleCycle {
    private(set) var remaining: [UUID] = []
    private var members: Set<UUID> = []
    private var consumed: Set<UUID> = []
    mutating func reset(_ ids: [UUID], current: UUID?) {
        members = Set(ids); consumed = Set([current].compactMap { $0 })
        remaining = Array(members.subtracting(consumed)).shuffled()
    }
    mutating func update(_ ids: [UUID]) {
        let incoming = Set(ids)
        remaining.removeAll { !incoming.contains($0) }
        remaining += Array(incoming.subtracting(members).subtracting(consumed)).shuffled()
        consumed.formIntersection(incoming); members = incoming
    }
    mutating func next(current: UUID?, repeating: Bool, excluded: Set<UUID>) -> UUID? {
        while let id = remaining.popLast() {
            guard !excluded.contains(id), id != current else { consumed.insert(id); continue }
            consumed.insert(id); return id
        }
        guard repeating else { return nil }
        let eligible = members.subtracting(excluded)
        guard eligible.count > 1 else { return nil }
        consumed = []; remaining = Array(eligible).shuffled()
        // Include every member in the new cycle, but never start with the last song.
        if remaining.last == current { remaining.swapAt(0, remaining.count - 1) }
        let id = remaining.removeLast(); consumed.insert(id); return id
    }
    func upcoming(excluded: Set<UUID>) -> [UUID] { Array(remaining.reversed().lazy.filter { !excluded.contains($0) }.prefix(2)) }
}

extension Track {
    var playbackKey: String { vkID ?? id.uuidString }
    // VK can return the same recording with a different owner/audio ID.
    var recordingKey: String {
        let title = title.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
        let artist = artist.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
        return artist.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ") + "|" + title.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }
}

struct DiscoveryHistory: Codable {
    private(set) var ids: [String] = []
    private(set) var recordings: [String] = []
    private var idSet: Set<String> { Set(ids) }
    func contains(_ track: Track) -> Bool { idSet.contains(track.playbackKey) || recordings.contains(track.recordingKey) }
    mutating func insert(_ track: Track) {
        guard !contains(track) else { return }
        ids.append(track.playbackKey); recordings.append(track.recordingKey)
        if ids.count > 500 { ids.removeFirst(ids.count - 500) }
        if recordings.count > 500 { recordings.removeFirst(recordings.count - 500) }
    }
}

struct ListeningEntry: Codable, Identifiable {
    var id: String
    var title: String
    var artist: String
    var seconds: Double = 0
    var plays: Int = 0
    var lastPlayed: Date = Date()
    var genre: String? = nil
}
struct ListeningTotals: Codable {
    var started: Date = Date()
    var seconds: Double = 0
    var plays = 0
    var tracks: [String: ListeningEntry] = [:]
    var days: [String: Double] = [:]
    var dailyTracks: [String: [String: ListeningEntry]]? = nil
    var dayPlays: [String: Int]? = nil
    mutating func record(_ track: Track, seconds delta: Double, qualified: Bool, now: Date = Date()) {
        guard delta.isFinite, delta > 0, delta <= 3 else { return }
        seconds += delta
        let components = Calendar.current.dateComponents([.year, .month, .day], from: now)
        let day = String(format: "%04d-%02d-%02d", components.year ?? 0, components.month ?? 0, components.day ?? 0)
        days[day, default: 0] += delta
        var entry = tracks[track.playbackKey] ?? ListeningEntry(id: track.playbackKey, title: track.title, artist: track.artist)
        entry.title = track.title; entry.artist = track.artist; entry.seconds += delta; entry.lastPlayed = now
        if let genre = track.genreName ?? track.genreID.flatMap(MusicGenres.name) { entry.genre = genre }
        if qualified { plays += 1; entry.plays += 1 }
        tracks[entry.id] = entry
        if dailyTracks == nil { dailyTracks = [:] }
        var today = dailyTracks?[day]?[entry.id] ?? ListeningEntry(id: entry.id, title: track.title, artist: track.artist)
        today.title = track.title; today.artist = track.artist; today.seconds += delta; today.lastPlayed = now; today.genre = entry.genre
        if qualified { today.plays += 1 }
        dailyTracks?[day, default: [:]][entry.id] = today
        if qualified { if dayPlays == nil { dayPlays = [:] }; dayPlays?[day, default: 0] += 1 }
    }
}

extension VKPage {
    mutating func refreshOverview(_ incoming: VKPage) {
        for var block in incoming.blocks {
            if let index = blocks.firstIndex(where: { $0.id == block.id || (!block.title.isEmpty && $0.title == block.title) }) {
                block.id = blocks[index].id; blocks[index] = block
            } else { blocks.append(block) }
        }
        func updated<T: Identifiable>(_ old: [T], _ new: [T], limit: Int) -> [T] where T.ID: Hashable {
            var positions: [T.ID: Int] = [:]; var result: [T] = []
            for item in old + new {
                if let index = positions[item.id] { result[index] = item }
                else { positions[item.id] = result.count; result.append(item) }
            }
            return Array(result.prefix(limit))
        }
        albums = updated(albums, incoming.albums, limit: 300)
        artists = updated(artists, incoming.artists, limit: 200)
        links = updated(links, incoming.links, limit: 100)
        // Previews stay in blocks; flattening all feed audio is unnecessary.
        var ids = Set<String>(); tracks = Array((incoming.tracks + tracks).filter { ids.insert($0.playbackKey).inserted }.prefix(300))
        if blocks.count > 60 { blocks.removeFirst(blocks.count - 60) }
        continuation = nil
    }
}

enum MusicGenres {
    static let official: [Int: String] = [1: "Rock", 2: "Pop", 3: "Rap & Hip-Hop", 4: "Easy Listening", 5: "House & Dance", 6: "Instrumental", 7: "Metal", 8: "Dubstep", 10: "Drum & Bass", 11: "Trance", 12: "Chanson", 13: "Ethnic", 14: "Acoustic & Vocal", 15: "Reggae", 16: "Classical", 17: "Indie Pop", 18: "Other", 19: "Speech", 21: "Alternative", 22: "Electropop & Disco", 1001: "Jazz & Blues"]
    static func name(_ id: Int) -> String? { official[id] }
}
struct ListeningBucket: Identifiable {
    var start: Date
    var end: Date
    var seconds: Double
    var id: Date { start }
}
struct ListeningReport {
    var seconds: Double = 0
    var plays = 0
    var entries: [ListeningEntry] = []
    var buckets: [ListeningBucket] = []
    var partialDetails = false
    var genres: [(name: String, seconds: Double)] {
        var values: [String: Double] = [:]
        for entry in entries { if let genre = entry.genre { values[genre, default: 0] += entry.seconds } }
        return values.map { (name: $0.key, seconds: $0.value) }.sorted { $0.seconds > $1.seconds }
    }
    static func dayKey(_ date: Date, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }
    static func make(_ totals: ListeningTotals, start: Date, end: Date, calendar: Calendar = .current) -> ListeningReport {
        let lower = calendar.startOfDay(for: min(start, end)), upperDay = calendar.startOfDay(for: max(start, end))
        let upper = calendar.date(byAdding: .day, value: 1, to: upperDay) ?? upperDay
        let span = calendar.dateComponents([.day], from: lower, to: upper).day ?? 1
        let component: Calendar.Component = span > 180 ? .month : span > 62 ? .weekOfYear : .day
        var report = ListeningReport(), merged: [String: ListeningEntry] = [:]
        var date = lower
        while date < upper {
            let nominalEnd = calendar.dateInterval(of: component, for: date)?.end ?? calendar.date(byAdding: .day, value: 1, to: date)!
            let bucketEnd = min(nominalEnd, upper)
            var bucket = ListeningBucket(start: date, end: bucketEnd, seconds: 0)
            var day = date
            while day < bucketEnd {
                let key = dayKey(day, calendar: calendar)
                let seconds = totals.days[key] ?? 0
                bucket.seconds += seconds; report.seconds += seconds; report.plays += totals.dayPlays?[key] ?? 0
                let details = totals.dailyTracks?[key] ?? [:]
                if seconds > 0 && details.values.reduce(0, { $0 + $1.seconds }) + 1 < seconds { report.partialDetails = true }
                for entry in details.values {
                    if var old = merged[entry.id] {
                        old.seconds += entry.seconds; old.plays += entry.plays; old.lastPlayed = max(old.lastPlayed, entry.lastPlayed)
                        if let genre = entry.genre { old.genre = genre }
                        merged[entry.id] = old
                    } else { merged[entry.id] = entry }
                }
                day = calendar.date(byAdding: .day, value: 1, to: day)!
            }
            report.buckets.append(bucket); date = bucketEnd
        }
        // Older versions have daily time but only lifetime song/artist aggregates.
        if lower <= calendar.startOfDay(for: totals.started), upper > Date() {
            report.entries = Array(totals.tracks.values); report.plays = totals.plays; report.partialDetails = false
        } else { report.entries = Array(merged.values) }
        report.entries.sort { $0.seconds > $1.seconds }
        return report
    }
}

struct ChartSnapshot: Codable {
    var owner: String
    var updated: Date
    var page: VKPage
    static func sanitized(_ page: VKPage) -> VKPage {
        var result = page
        result.tracks = page.tracks.map { var track = $0; track.sourceURL = nil; return track }
        return result
    }
    static func matches(_ first: VKPage, _ second: VKPage) -> Bool {
        // UUIDs and expiring media URLs are not chart changes.
        guard first.tracks.count == second.tracks.count else { return false }
        return zip(first.tracks, second.tracks).allSatisfy { a, b in
            a.playbackKey == b.playbackKey && a.title == b.title && a.artist == b.artist && a.duration == b.duration && a.artworkURL == b.artworkURL
        } && first.continuation == second.continuation
    }
}

struct GenrePreferences: Codable {
    var counts: [String: Int] = [:]
    var lastUsed: [String: Date] = [:]
    mutating func record(_ genres: [String], now: Date = Date()) {
        for genre in Set(genres) where !genre.isEmpty {
            counts[genre, default: 0] += 1; lastUsed[genre] = now
        }
    }
    var frequent: [String] {
        Array(counts.keys.sorted { first, second in
            if counts[first] != counts[second] { return (counts[first] ?? 0) > (counts[second] ?? 0) }
            if lastUsed[first] != lastUsed[second] { return (lastUsed[first] ?? .distantPast) > (lastUsed[second] ?? .distantPast) }
            return first.localizedStandardCompare(second) == .orderedAscending
        }.prefix(5))
    }
}

// Collection popularity does not imply a globally ranked list of genre tracks.
enum GenreCollectionPolicy {
    static func normalize(_ text: String) -> String {
        text.lowercased().folding(options: [.diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .components(separatedBy: CharacterSet.alphanumerics.inverted).joined()
    }
    static func select(_ albums: [VKAlbum], genre: String) -> VKAlbum? {
        let query = normalize(genre)
        guard !query.isEmpty else { return nil }
        let aliases: [String: [String]] = ["phonk": ["фонк"], "hiphop": ["хипхоп"], "rap": ["рэп"], "rock": ["рок"], "pop": ["попмузыка"], "jazz": ["джаз"], "classical": ["классика"], "house": ["хаус"], "techno": ["техно"], "trance": ["транс"], "metal": ["метал"], "drumandbass": ["drumandbass", "drumnbass", "dnb", "драмнбейс"]]
        let names = [query] + (aliases[query] ?? [])
        return albums.enumerated().filter { _, album in
            album.isAlbum != true && names.contains(where: { normalize(album.title).contains($0) })
        }.sorted { lhs, rhs in
            let a = lhs.element, b = rhs.element
            if (a.official == true) != (b.official == true) { return a.official == true }
            if (a.playCount ?? 0) != (b.playCount ?? 0) { return (a.playCount ?? 0) > (b.playCount ?? 0) }
            if (a.followerCount ?? 0) != (b.followerCount ?? 0) { return (a.followerCount ?? 0) > (b.followerCount ?? 0) }
            return lhs.offset < rhs.offset
        }.first?.element
    }
}

// append is a boolean continuation flag, not a page number. VK returns code 10
// for values 2+ with the web token used by Line.
enum VKMixRequest {
    static func parameters(seed: String?, continuing: Bool, libraryOnly: Bool) -> [String: String] {
        var result = ["mix_id": seed == nil ? (libraryOnly ? "my_music" : "common") : "track_mix", "count": "30", "append": continuing ? "1" : "0"]
        if let seed { result["entity_id"] = seed }
        return result
    }
}

struct VKVerification: Identifiable {
    let id = UUID()
    var requiresToken = false
    var sid: String?
    var image: URL?
    var redirect: URL?
    var remixstlid: String?
    static func trusted(_ url: URL) -> Bool {
        guard url.scheme == "https", let host = url.host?.lowercased() else { return false }
        return ["vk.com", "vk.ru", "vk.id"].contains { host == $0 || host.hasSuffix("." + $0) }
    }

    static func resultToken(_ value: Any, depth: Int = 0) -> String? {
        guard depth < 5 else { return nil }
        if let string = value as? String {
            if let data = string.data(using: .utf8), let json = try? JSONSerialization.jsonObject(with: data) {
                return resultToken(json, depth: depth + 1)
            }
            return string.count > 10 ? string : nil
        }
        guard let object = value as? [String: Any] else { return nil }
        for key in ["success_token", "successToken", "token", "params", "data", "response"] {
            if let value = object[key], let token = resultToken(value, depth: depth + 1) { return token }
        }
        return nil
    }
    init(error: [String: Any]) {
        requiresToken = (error["error_code"] as? Int == 14) && error["redirect_uri"] != nil
        sid = error["captcha_sid"].map { String(describing: $0) }
        remixstlid = error["remixstlid"].map { String(describing: $0) }
        image = (error["captcha_img"] as? String).flatMap(URL.init(string:)).flatMap { Self.trusted($0) ? $0 : nil }
        redirect = (error["redirect_uri"] as? String).flatMap(URL.init(string:)).flatMap { Self.trusted($0) ? $0 : nil }
    }
}
