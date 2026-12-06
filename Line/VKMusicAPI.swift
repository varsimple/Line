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
    func search(_ query: String) async throws -> VKPage {
        var catalog: VKPage?
        do { catalog = try VKCatalogParser.page(await request("catalog.getAudioSearch", ["query": query, "need_blocks": "1", "extended": "1"])) }
        catch { try Task.checkCancellation() }
        do {
            var page = try await searchTracks(query, offset: 0)
            if let catalog {
                page.albums = catalog.albums
                var ids = Set(page.artists.map(\.id))
                page.artists += catalog.artists.filter { ids.insert($0.id).inserted }
            }
            return page
        } catch {
            try Task.checkCancellation()
            if let catalog, !catalog.tracks.isEmpty || !catalog.albums.isEmpty || !catalog.artists.isEmpty { return catalog }
            throw error
        }
    }
    private func searchTracks(_ query: String, offset: Int, artist: VKArtist? = nil) async throws -> VKPage {
        var parameters = ["q": query, "count": "100", "offset": String(offset), "sort": "2", "auto_complete": "1"]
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
        }
    }
    func waveTrack(seed: String? = nil) async throws -> Track {
        var params = ["mix_id": seed == nil ? "common" : "track_mix", "count": "1"]
        if let seed { params["entity_id"] = seed }
        guard let track = VKCatalogParser.tracks(try await request("audio.getStreamMixAudios", params)).first else { throw VKFailure.unavailable("ВК пока не вернул треки для волны") }
        return track
    }
    func resolved(_ track: Track) async throws -> Track {
        guard let id = track.vkID else { return track }
        var audioID = id
        if let key = track.accessKey, !key.isEmpty { audioID += "_" + key }
        let response = try await request("audio.getById", ["audios": audioID])
        guard var fresh = VKCatalogParser.tracks(response).first, fresh.sourceURL != nil else {
            throw VKFailure.unavailable("ВК не предоставил поток для «\(track.title)»")
        }
        fresh.id = track.id; fresh.favorite = track.favorite; fresh.filename = track.filename
        fresh.localAssetPath = track.localAssetPath; fresh.artworkFilename = track.artworkFilename
        if fresh.album == nil { fresh.album = track.album }
        if let album = fresh.album, album.title.lowercased() == "unnamed" {
            do { fresh.album = try await albumDetails(album) } catch { try Task.checkCancellation() }
        }
        if fresh.artworkURL == nil { fresh.artworkURL = track.artworkURL }
        return fresh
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
        if full.artworkURL == nil { full.artworkURL = album.artworkURL }
        if full.artists.isEmpty { full.artists = album.artists }
        if full.accessKey == nil { full.accessKey = album.accessKey }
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
