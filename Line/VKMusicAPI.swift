import Foundation
import WebKit

extension VKClient {
    func catalog(_ section: String = "general") async throws -> VKPage {
        let response = try await request("catalog.getAudio", ["owner_id": userID, "url": "https://vk.ru/audios\(userID)?section=\(section)", "need_blocks": "1", "extended": "1"])
        var page = try VKCatalogParser.page(response)
        if page.blocks.isEmpty, !page.sectionID.isEmpty { page = try await catalogSection(page.sectionID) }
        return page
    }
    func catalogSection(_ id: String, next: String = "") async throws -> VKPage {
        var params = ["section_id": id, "need_blocks": "1", "extended": "1"]
        if !next.isEmpty { params["start_from"] = next }
        return try VKCatalogParser.page(await request("catalog.getSection", params))
    }
    func search(_ query: String) async throws -> VKPage { try await searchTracks(query, offset: 0) }
    private func searchTracks(_ query: String, offset: Int, artist: VKArtist? = nil) async throws -> VKPage {
        var parameters = ["q": query, "count": "100", "offset": String(offset), "sort": "2", "auto_complete": "0", "search_own": "0", "extended": "1"]
        if artist != nil { parameters["performer_only"] = "1" }
        let response = try await request("audio.search", parameters)
        var tracks = VKCatalogParser.tracks(response)
        if let artist { tracks = tracks.filter { track in
            track.artist.localizedCaseInsensitiveCompare(artist.name) == .orderedSame || (track.artists ?? []).contains { $0.id == artist.id }
        } }
        var page = VKPage(tracks: tracks)
        var ids = Set<String>()
        page.artists = tracks.flatMap { $0.artists ?? [] }.filter { ids.insert($0.id).inserted }
        let raw = response as? [String: Any] ?? [:]
        let count = VKCatalogParser.records(raw["items"]).count
        let total = raw["count"] as? Int
        if count > 0 && (total.map { offset + count < $0 } ?? (count == 100)) { page.continuation = artist.map { .artist($0, offset + count) } ?? .search(query, offset + count) }
        return page
    }
    func continuePage(_ continuation: VKContinuation) async throws -> VKPage {
        switch continuation {
        case .catalog(let id, let cursor): return try await catalogSection(id, next: cursor)
        case .search(let query, let offset): return try await searchTracks(query, offset: offset)
        case .artist(let artist, let offset): return try await searchTracks(artist.name, offset: offset, artist: artist)
        case .album(let album, let offset): return try await albumPage(album, offset: offset)
        case .releases(let query, let offset): return try await searchAlbums(query, offset: offset)
        case .genreCollections(let genres, let albums, let offsets, let turn): return try await genreCollections(genres, albums: albums, offsets: offsets, turn: turn)
        case .genres(let genres, let position): return try await genrePages(genres, position: position)
        case .playlists(let query, let offset): return try await searchPlaylists(query, offset: offset)
        case .genre(let query, let offset): return try await genrePage(query, offset: offset)
        }
    }
    func waveTracks(seed: String? = nil, append: Bool = false) async throws -> [Track] {
        var params = ["mix_id": seed == nil ? "common" : "track_mix", "count": "30", "append": append ? "1" : "0"]
        if let seed { params["entity_id"] = seed }
        return VKCatalogParser.tracks(try await request("audio.getStreamMixAudios", params))
    }
    func recommendations(seed: String, offset: Int) async throws -> [Track] {
        VKCatalogParser.tracks(try await request("audio.getRecommendations", ["target_audio": seed, "count": "30", "offset": String(offset)]))
    }
    func waveTrack(seed: String? = nil) async throws -> Track {
        guard let track = try await waveTracks(seed: seed).first else { throw VKFailure.unavailable("ВК пока не вернул треки для волны") }
        return track
    }
    func searchAlbums(_ query: String, offset: Int = 0) async throws -> VKPage {
        let response = try await request("audio.searchAlbums", ["q": query, "count": "30", "offset": String(offset), "extended": "1"])
        return try collectionSearchPage(response, query: query, offset: offset, albums: true)
    }
    private func collectionSearchPage(_ response: Any, query: String, offset: Int, albums: Bool) throws -> VKPage {
        guard let raw = response as? [String: Any] else { throw VKFailure.format }
        let records = VKCatalogParser.records(raw["items"] ?? raw["playlists"] ?? raw["albums"])
        let collections = records.compactMap(VKCatalogParser.album).compactMap { original -> VKAlbum? in
            var value = original
            if albums {
                guard value.isAlbum != false else { return nil }
                value.isAlbum = true // The dedicated release endpoint provides the missing type.
            } else {
                guard value.isAlbum != true else { return nil }
                value.isAlbum = false
            }
            return value
        }
        var page = VKPage(albums: collections)
        let total = raw["count"] as? Int
        if !records.isEmpty, total.map({ offset + records.count < $0 }) ?? (records.count == 30) {
            page.continuation = albums ? .releases(query, offset + records.count) : .playlists(query, offset + records.count)
        }
        return page
    }
    func searchPlaylists(_ query: String, offset: Int = 0) async throws -> VKPage {
        let response = try await request("audio.searchPlaylists", ["q": query, "count": "30", "offset": String(offset), "extended": "1", "filters": "all"])
        return try collectionSearchPage(response, query: query, offset: offset, albums: false)
    }
    // Modern subgenres such as phonk have no reliable numeric VK genre ID.
    // Search curated/user collections by genre, alongside matching recordings.
    func genrePage(_ genre: String, offset: Int = 0, collectionLimit: Int = 2) async throws -> VKPage {
        do {
            var page = try await searchPlaylists(genre, offset: offset)
            if case .playlists(_, let next) = page.continuation { page.continuation = .genre(genre, next) }
            // Collections carry genre context even when a song's own title does not.
            for playlist in page.albums.prefix(collectionLimit) {
                do {
                    let collection = try await albumPage(playlist)
                    var ids = Set(page.tracks.map(\.playbackKey))
                    page.tracks += collection.tracks.prefix(30).filter { ids.insert($0.playbackKey).inserted }
                } catch { try Task.checkCancellation() }
            }
            if !page.albums.isEmpty { return page }
        } catch { try Task.checkCancellation() }
        var page = try await searchTracks(genre, offset: offset)
        if case .search(_, let next) = page.continuation { page.continuation = .genre(genre, next) }
        return page
    }
    func genrePages(_ input: [String], position: Int = 0) async throws -> VKPage {
        let genres = input.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        guard !genres.isEmpty else { return VKPage() }
        let count = min(genres.count, 3)
        var page = VKPage(), more = false
        var successful = false, failure: Error?
        // At most three genres per page; a large selection never starts dozens of requests.
        for slot in position..<(position + count) {
            let genre = genres[slot % genres.count], offset = slot / genres.count * 30
            do {
                let result = try await genrePage(genre, offset: offset, collectionLimit: 1)
                page.append(result); successful = true
                more = more || result.continuation != nil
            } catch { try Task.checkCancellation(); failure = error }
        }
        guard successful else { throw failure ?? VKFailure.format }
        page.continuation = more || position + count < genres.count ? .genres(genres, position + count) : nil
        page.albums = []
        var artistIDs = Set<String>(); page.artists = page.tracks.flatMap { $0.artists ?? [] }.filter { artistIDs.insert($0.id).inserted }
        return page
    }
    func genreCollections(_ genres: [String], albums: Bool, offsets initial: [Int] = [], turn: Int = 0) async throws -> VKPage {
        guard !genres.isEmpty else { return VKPage() }
        var offsets = initial.count == genres.count ? initial : Array(repeating: 0, count: genres.count)
        var page = VKPage(), checked = 0, requested = 0, index = turn % genres.count
        var succeeded = false, failure: Error?
        while checked < genres.count && requested < 3 {
            let current = index; index = (index + 1) % genres.count; checked += 1
            guard offsets[current] >= 0 else { continue }
            requested += 1
            do {
                let result = try await albums ? searchAlbums(genres[current], offset: offsets[current]) : searchPlaylists(genres[current], offset: offsets[current])
                page.append(result); succeeded = true
                switch result.continuation {
                case .releases(_, let next), .playlists(_, let next): offsets[current] = next
                default: offsets[current] = -1
                }
            } catch { try Task.checkCancellation(); failure = error }
        }
        guard succeeded || requested == 0 else { throw failure ?? VKFailure.format }
        page.continuation = offsets.contains(where: { $0 >= 0 }) ? .genreCollections(genres, albums, offsets, index) : nil
        return page
    }
    func metadata(_ track: Track) async throws -> Track {
        guard let id = track.vkID else { return track }
        var audioID = id
        if let key = track.accessKey, !key.isEmpty { audioID += "_" + key }
        let response = try await request("audio.getById", ["audios": audioID])
        guard var fresh = VKCatalogParser.tracks(response).first else { throw VKFailure.trackUnavailable }
        fresh.id = track.id; fresh.favorite = track.favorite; fresh.filename = track.filename
        fresh.localAssetPath = track.localAssetPath; fresh.artworkFilename = track.artworkFilename
        if fresh.album == nil { fresh.album = track.album }
        if fresh.artworkURL == nil { fresh.artworkURL = track.artworkURL }
        if fresh.genreID == nil { fresh.genreID = track.genreID }
        if fresh.genreName == nil { fresh.genreName = track.genreName }
        if fresh.lyricsID == nil { fresh.lyricsID = track.lyricsID }
        fresh.hasLyrics = fresh.hasLyrics ?? track.hasLyrics ?? ((fresh.lyricsID ?? 0) > 0)
        fresh.metadataCheckedAt = Date()
        return fresh
    }
    func resolved(_ track: Track) async throws -> Track {
        var fresh = try await metadata(track)
        guard fresh.sourceURL != nil else { throw VKFailure.trackUnavailable }
        if let album = fresh.album, album.title.lowercased() == "unnamed" {
            do { fresh.album = try await albumDetails(album) } catch { try Task.checkCancellation() }
        }
        return fresh
    }
    func lyrics(_ track: Track) async throws -> String {
        if let text = lyricsCache[track.playbackKey] { return text }
        var text: String?
        // Current VK clients identify lyrics by the audio; legacy entries use lyrics_id.
        if let id = track.vkID {
            do { text = VKCatalogParser.lyrics(try await request("audio.getLyrics", ["audio_id": id])) }
            catch { try Task.checkCancellation() }
        }
        if text == nil, let id = track.lyricsID, id > 0 {
            text = VKCatalogParser.lyrics(try await request("audio.getLyrics", ["lyrics_id": String(id)]))
        }
        guard let text else { throw VKFailure.unavailable("ВК не предоставил текст этой песни") }
        if lyricsCache.count >= 40 { lyricsCache.removeAll(keepingCapacity: true) }
        lyricsCache[track.playbackKey] = text
        return text
    }
    func chart() async throws -> VKPage {
        let response = try await request("catalog.getAudio", ["url": "https://vk.ru/audios\(userID)?section=explore&block=tracks_chart", "need_blocks": "1", "extended": "1"])
        let page = try VKCatalogParser.page(response)
        if let block = page.blocks.first(where: { $0.chart && !$0.tracks.isEmpty }) { var chart = page; chart.tracks = block.tracks; chart.albums = []; chart.artists = []; return chart }
        let explore = try await catalog("explore")
        for block in explore.blocks where block.chart {
            if !block.tracks.isEmpty { return VKPage(tracks: block.tracks) }
            if let sectionID = block.sectionID { return try await catalogSection(sectionID) }
            if let album = block.albums.first { return try await albumPage(album) }
        }
        if let album = explore.albums.first(where: { $0.title.lowercased().contains("чарт") || $0.title.lowercased().contains("chart") }) { return try await albumPage(album) }
        if let link = explore.links.first(where: { $0.title.lowercased().contains("чарт") || $0.title.lowercased().contains("chart") }) {
            if let sectionID = link.sectionID { return try await catalogSection(sectionID) }
            if let url = URL(string: link.url, relativeTo: URL(string: "https://vk.ru")), url.path.hasPrefix("/music/catalog/") { return try await catalogSection(url.lastPathComponent) }
        }
        throw VKFailure.unavailable("ВК не вернул чарт для этого аккаунта")
    }
    func artistPage(_ artist: VKArtist, releases: Bool = false) async throws -> VKPage {
        var page = try VKCatalogParser.page(await request("catalog.getAudioArtist", ["artist_id": artist.id, "url": "https://vk.ru/artist/\(artist.id)/\(releases ? "releases" : "top_audios")", "need_blocks": "1", "extended": "1"]))
        if page.blocks.isEmpty, !page.sectionID.isEmpty { page = try await catalogSection(page.sectionID) }
        if !releases {
            do {
                let complete = try await searchTracks(artist.name, offset: 0, artist: artist)
                page.append(complete)
            } catch { try Task.checkCancellation(); if page.tracks.isEmpty { throw error } }
        }
        return page
    }
    func albumDetails(_ album: VKAlbum) async throws -> VKAlbum {
        if let cached = albumDetailsCache[album.id] { return cached }
        var parameters = ["owner_id": album.ownerID, "playlist_id": album.playlistID]
        if let key = album.accessKey { parameters["access_key"] = key }
        guard let raw = try await request("audio.getPlaylistById", parameters) as? [String: Any], var full = VKCatalogParser.album(raw), full.id == album.id else { throw VKFailure.format }
        if full.isAlbum == nil { full.isAlbum = album.isAlbum }
        if full.artworkURL == nil { full.artworkURL = album.artworkURL }
        if full.artists.isEmpty { full.artists = album.artists }
        if full.accessKey == nil { full.accessKey = album.accessKey }
        if albumDetailsCache.count >= 128 { albumDetailsCache.removeAll(keepingCapacity: true) }
        albumDetailsCache[album.id] = full
        return full
    }
    func albumPage(_ album: VKAlbum, offset: Int = 0) async throws -> VKPage {
        var album = album
        do { album = try await albumDetails(album) } catch { try Task.checkCancellation() }
        var params = ["owner_id": album.ownerID, "album_id": album.playlistID, "count": "100", "offset": String(offset)]
        if let key = album.accessKey { params["access_key"] = key }
        let response = try await request("audio.get", params)
        var tracks = VKCatalogParser.tracks(response)
        for index in tracks.indices {
            if album.isAlbum != false { tracks[index].album = album }
            if tracks[index].artworkURL == nil { tracks[index].artworkURL = album.artworkURL }
            if tracks[index].artists?.isEmpty != false { tracks[index].artists = album.artists }
        }
        let raw = response as? [String: Any] ?? [:]
        let count = VKCatalogParser.records(raw["items"]).count
        let total = raw["count"] as? Int
        var page = VKPage(tracks: tracks)
        page.release = album
        if count > 0 && (total.map { offset + count < $0 } ?? (count == 100)) { page.continuation = .album(album, offset + count) }
        return page
    }
    func match(_ track: Track) async throws -> Track {
        if track.vkID != nil { return track }
        let page = try await search(track.artist + " " + track.title)
        let candidates = page.tracks.filter { abs($0.duration - track.duration) < 5 && $0.title.localizedCaseInsensitiveCompare(track.title) == .orderedSame && $0.artist.localizedCaseInsensitiveCompare(track.artist) == .orderedSame }
        guard candidates.count == 1, let match = candidates.first else { throw VKFailure.noMatch }
        return match
    }
}
