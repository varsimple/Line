import Foundation

@main struct CatalogChecks {
    static func main() throws {
        let old = Data("""
        {"tracks":[{"id":"11111111-1111-1111-1111-111111111111","title":"Local","artist":"Artist","filename":"local.wav","duration":24,"favorite":true}],"playlists":[]}
        """.utf8)
        let library = try JSONDecoder().decode(Library.self, from: old)
        precondition(library.tracks.first?.favorite == true)
        precondition(library.tracks.first?.vkID == nil)
        let raw: [String: Any] = ["owner_id": -12, "id": 34, "title": "Song &amp; Mix", "artist": "A & B", "duration": 201,
            "thumb": ["photo_68": "https://example.com/small.jpg", "photo_600": "https://example.com/large.jpg"],
            "main_artists": [["id": "a", "name": "A"], ["id": "b", "name": "B"]],
            "album": ["id": 56, "owner_id": -12, "title": "Album", "year": 2026]]
        let track = VKCatalogParser.track(raw)!
        precondition(track.vkID == "-12_34" && track.title == "Song & Mix")
        precondition(track.artworkURL?.lastPathComponent == "large.jpg")
        precondition(track.artists?.count == 2 && track.album?.id == "-12_56")
        precondition(VKCatalogParser.track(["id": "not-id", "owner_id": 1, "title": "Bad"]) == nil)
        var minimal = raw; minimal["main_artists"] = NSNull()
        precondition(VKCatalogParser.track(minimal)?.artists?.isEmpty == true)
        let page = try VKCatalogParser.page(["audios": [raw], "catalog": ["sections": [["id": "section", "blocks": [
            ["id": "header", "data_type": "none", "title": "Чарт ВК", "actions": [["action": ["type": "open_section"], "section_id": "chart-section"]]],
            ["id": "tracks", "data_type": "music_audios", "audios_ids": ["-12_34"]]
        ]]]]])
        precondition(page.blocks.first?.chart == true && page.blocks.first?.tracks.count == 1)
        precondition(page.blocks.first?.sectionID == "chart-section")
        let restored = try JSONDecoder().decode(Track.self, from: JSONEncoder().encode(track))
        precondition(restored.album == track.album && restored.artists == track.artists)
        var ordered = library
        var second = library.tracks[0]; second.id = UUID(); second.title = "Second"
        var third = second; third.id = UUID(); third.title = "Third"
        ordered.tracks += [second, third]
        ordered.moveFavorite(third.id, to: ordered.tracks[0].id)
        precondition(ordered.orderedFavorites.map(\.title) == ["Third", "Local", "Second"])
        ordered.moveFavorite(third.id, to: second.id)
        precondition(ordered.orderedFavorites.map(\.title) == ["Local", "Second", "Third"])
        let orderRoundTrip = try JSONDecoder().decode(Library.self, from: JSONEncoder().encode(ordered))
        precondition(orderRoundTrip.orderedFavorites.map(\.id) == ordered.orderedFavorites.map(\.id))
        ordered.favoriteOrder = [third.id, third.id, UUID()]
        precondition(ordered.orderedFavorites.map(\.title) == ["Third", "Local", "Second"])
        let cursorPage = try VKCatalogParser.page(["catalog": ["sections": [["id": "section", "nextFrom": "cursor-2", "blocks": []]]]])
        precondition(cursorPage.continuation == .catalog("section", "cursor-2"))
        var combined = page
        var duplicate = track; duplicate.id = UUID()
        var other = duplicate; other.id = UUID(); other.vkID = "-12_35"
        var next = VKPage(tracks: [duplicate, other], blocks: [VKCatalogBlock(id: "tracks", title: "Чарт ВК", tracks: [duplicate, other])])
        next.continuation = .catalog("section", "cursor-3")
        combined.append(next)
        precondition(combined.tracks.count == 2 && combined.blocks.first?.tracks.count == 2)
        precondition(combined.continuation == next.continuation)
        precondition(VKCatalogParser.album(["id": 1, "owner_id": 2, "title": "Collection", "type": 0])?.isAlbum == false)
        precondition(VKCatalogParser.album(["id": 1, "owner_id": 2, "title": "Release", "type": 1])?.isAlbum == true)
        print("Favorite ordering and pagination checks passed")
        print("Catalog checks passed: legacy library, IDs, artwork, album/artist relations, optional fields, chart mapping, persistence")
    }
}
