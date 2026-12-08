import Foundation

// Pure parser: no cookies, network requests or mutations.
enum VKCatalogParser {
    static func text(_ value: Any?) -> String {
        if let value = value as? String { return value }
        if let value = value as? NSNumber { return value.stringValue }
        return ""
    }
    static func records(_ value: Any?) -> [[String: Any]] { value as? [[String: Any]] ?? [] }
    static func clean(_ value: Any?) -> String {
        text(value).replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
            .replacingOccurrences(of: "&amp;", with: "&").replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#039;", with: "'").replacingOccurrences(of: "&lt;", with: "<").replacingOccurrences(of: "&gt;", with: ">")
    }
    static func image(_ value: Any?) -> URL? {
        if let string = value as? String, let url = URL(string: string), url.scheme == "https" { return url }
        if let list = value as? [[String: Any]] {
            return list.sorted { (a, b) in (a["width"] as? Int ?? 0) > (b["width"] as? Int ?? 0) }.compactMap { image($0["url"] ?? $0["src"]) }.first
        }
        if let record = value as? [String: Any] {
            for key in ["photo_1200", "photo_600", "photo_300", "photo_270", "photo_135", "photo_68", "url", "src", "sizes"] {
                if let url = image(record[key]) { return url }
            }
        }
        return nil
    }
    static func artist(_ raw: [String: Any]) -> VKArtist? {
        let id = text(raw["id"]), name = clean(raw["name"])
        guard !id.isEmpty, !name.isEmpty else { return nil }
        return VKArtist(id: id, name: name, artworkURL: image(raw["photo"] ?? raw["thumb"] ?? raw["images"]))
    }
    static func album(_ raw: [String: Any]) -> VKAlbum? {
        let owner = text(raw["owner_id"]), id = text(raw["id"]), title = clean(raw["title"])
        guard !owner.isEmpty, !id.isEmpty, !title.isEmpty else { return nil }
        return VKAlbum(ownerID: owner, playlistID: id, title: title, accessKey: raw["access_key"] as? String,
                       artworkURL: image(raw["photo"] ?? raw["thumb"]), year: raw["year"] as? Int, count: raw["count"] as? Int,
                       isAlbum: collectionType(raw),
                       playCount: Int(text(raw["plays"])),
                       followerCount: Int(text(raw["followers"])),
                       official: raw["is_official"] as? Bool ?? raw["verified"] as? Bool,
                       artists: records(raw["main_artists"]).compactMap(artist))
    }
    static func collectionType(_ raw: [String: Any]) -> Bool? {
        if let value = raw["is_album"] as? Bool { return value }
        switch text(raw["type"]).lowercased() {
        case "1", "album", "single", "ep": return true
        case "0", "playlist": return false
        default: return nil
        }
    }
    static func lyrics(_ response: Any) -> String? {
        guard let raw = response as? [String: Any] else { return nil }
        let content = raw["lyrics"] as? [String: Any] ?? raw
        let text: String
        if let plain = content["text"] as? String { text = plain }
        else { text = records(content["timestamps"]).compactMap { $0["line"] as? String }.joined(separator: "\n") }
        let value = clean(text.replacingOccurrences(of: "<br\\s*/?>", with: "\n", options: [.regularExpression, .caseInsensitive])).trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }
    static func track(_ raw: [String: Any]) -> Track? {
        let owner = text(raw["owner_id"]), audioID = text(raw["id"]), title = clean(raw["title"])
        guard Int64(owner) != nil, Int64(audioID) != nil, !title.isEmpty else { return nil }
        let album = (raw["album"] as? [String: Any]).flatMap(album)
        let artists = (records(raw["main_artists"]) + records(raw["featured_artists"])).compactMap(artist)
        return Track(title: title, artist: clean(raw["artist"]), filename: "", duration: (raw["duration"] as? NSNumber)?.doubleValue ?? 0,
                     sourceURL: image(raw["url"]), vkID: "\(owner)_\(audioID)", accessKey: raw["access_key"] as? String,
                     artworkURL: image(raw["thumb"]) ?? album?.artworkURL, album: album, artists: artists,
                     subtitle: raw["subtitle"] as? String, trackNumber: raw["track_number"] as? Int,
                     genreID: raw["genre_id"] as? Int,
                     genreName: (raw["genre_id"] as? Int).flatMap(MusicGenres.name) ?? ((raw["genre"] as? [String: Any])?["name"] as? String) ?? raw["genre"] as? String,
                     lyricsID: (raw["lyrics_id"] as? NSNumber)?.int64Value ?? ((raw["lyrics"] as? [String: Any])?["id"] as? NSNumber)?.int64Value,
                     hasLyrics: raw["has_lyrics"] as? Bool ?? raw["is_lyrics"] as? Bool)
    }
    static func tracks(_ response: Any) -> [Track] {
        if let list = response as? [[String: Any]] { return list.compactMap(track) }
        guard let raw = response as? [String: Any] else { return [] }
        return records(raw["items"] ?? raw["audios"]).compactMap(track)
    }
    static func page(_ response: Any) throws -> VKPage {
        guard let raw = response as? [String: Any] else { throw VKFailure.format }
        let tracks = records(raw["audios"] ?? raw["items"]).compactMap(track)
        let albums = records(raw["playlists"]).compactMap(album)
        var artists = records(raw["artists"]).compactMap(artist)
        for item in tracks { for artist in item.artists ?? [] where !artists.contains(where: { $0.id == artist.id }) { artists.append(artist) } }
        let catalog = raw["catalog"] as? [String: Any] ?? [:]
        let sections = records(catalog["sections"])
        let section = raw["section"] as? [String: Any] ?? sections.first(where: { text($0["id"]) == text(catalog["default_section"]) }) ?? sections.first ?? [:]
        var page = VKPage(sectionID: text(section["id"]), next: text(section["next_from"] ?? section["nextFrom"] ?? raw["next_from"] ?? raw["nextFrom"]), tracks: tracks, albums: albums, artists: artists)
        if !page.sectionID.isEmpty, !page.next.isEmpty { page.continuation = .catalog(page.sectionID, page.next) }
        let tracksByID = Dictionary(tracks.compactMap { track in track.vkID.map { ($0, track) } }, uniquingKeysWith: { first, _ in first })
        let albumsByID = Dictionary(albums.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        page.links = records(raw["links"]).map { link in
            VKCatalogLink(id: text(link["id"]), title: clean(link["title"]), url: text(link["url"]), sectionID: link["section_id"] as? String)
        }
        var heading = "", headingSection: String?
        for block in records(section["blocks"]) {
            let layout = block["layout"] as? [String: Any] ?? [:]
            let title = clean(block["title"] ?? layout["title"])
            if text(block["data_type"]) == "none" {
                if text(layout["name"]) != "separator" {
                    heading = title
                    headingSection = records(block["actions"]).compactMap { action in
                        let data = action["action"] as? [String: Any] ?? [:]
                        return text(data["type"]) == "open_section" ? action["section_id"] as? String : nil
                    }.first
                }
                continue
            }
            let meta = block["meta"] as? [String: Any] ?? [:]
            let showAll = meta["show_all_info"] as? [String: Any] ?? [:]
            let ids = (block["audios_ids"] as? [Any] ?? []).map { text($0) }
            let albumIDs = (block["playlists_ids"] as? [Any] ?? []).map { text($0) }
            let displayTitle = title.isEmpty ? heading : title
            let chart = (displayTitle + " " + text(block["id"]) + " " + text(layout["name"])).lowercased()
            page.blocks.append(VKCatalogBlock(id: text(block["id"]), title: displayTitle,
                tracks: ids.compactMap { tracksByID[$0] }, albums: albumIDs.compactMap { albumsByID[$0] },
                sectionID: showAll["section_id"] as? String ?? headingSection, chart: chart.contains("chart") || chart.contains("чарт")))
            heading = ""; headingSection = nil
        }
        return page
    }
}
