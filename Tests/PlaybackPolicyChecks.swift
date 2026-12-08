import Foundation

@main struct PlaybackPolicyChecks {
    static func main() throws {
        let ids = (0..<1000).map { _ in UUID() }
        var cycle = ShuffleCycle()
        cycle.reset(ids, current: ids[0])
        var played: Set<UUID> = [ids[0]]
        var last = ids[0]
        for _ in 1..<ids.count {
            let id = cycle.next(current: last, repeating: false, excluded: [])!
            precondition(played.insert(id).inserted, "shuffle repeated a track")
            last = id
        }
        precondition(played.count == ids.count)
        precondition(cycle.next(current: last, repeating: false, excluded: []) == nil)
        let next = cycle.next(current: last, repeating: true, excluded: [])!
        precondition(next != last)
        var secondCycle: Set<UUID> = [next]; last = next
        for _ in 0..<ids.count - 1 {
            let id = cycle.next(current: last, repeating: true, excluded: [])!
            precondition(secondCycle.insert(id).inserted); last = id
        }
        cycle.reset(Array(ids.prefix(3)), current: ids[0])
        let first = cycle.next(current: ids[0], repeating: false, excluded: [])!
        cycle.update(Array(ids.prefix(4)))
        var rest: Set<UUID> = []
        while let id = cycle.next(current: first, repeating: false, excluded: []) { rest.insert(id) }
        precondition(rest.count == 2 && !rest.contains(first) && !rest.contains(ids[0]) && rest.contains(ids[3]))
        cycle.reset(ids, current: ids[0])
        precondition(cycle.next(current: ids[0], repeating: true, excluded: Set(ids)) == nil)
        cycle.reset([ids[0]], current: ids[0])
        precondition(cycle.next(current: ids[0], repeating: true, excluded: []) == nil)
        cycle.reset(ids, current: ids[0]); cycle.update([])
        precondition(cycle.next(current: ids[0], repeating: true, excluded: []) == nil)

        let track = Track(title: "Song", artist: "Artist", filename: "", duration: 100, vkID: "1_2")
        var copy = track; copy.id = UUID(); copy.vkID = "9_8"; copy.title = " SONG "
        var history = DiscoveryHistory(); history.insert(track)
        precondition(history.contains(copy), "same recording with another VK ID was not deduplicated")
        for index in 0..<800 { var t = track; t.vkID = "1_\(index)"; t.title = "Song \(index)"; history.insert(t) }
        precondition(history.ids.count == 500 && history.recordings.count == 500)
        let restored = try JSONDecoder().decode(DiscoveryHistory.self, from: JSONEncoder().encode(history))
        precondition(restored.ids == history.ids)
        var totals = ListeningTotals()
        totals.record(track, seconds: 0.5, qualified: false)
        totals.record(track, seconds: 0.5, qualified: true)
        totals.record(track, seconds: 500, qualified: true)
        totals.record(track, seconds: .nan, qualified: true)
        precondition(totals.seconds == 1 && totals.plays == 1 && totals.tracks[track.playbackKey]?.plays == 1)

        var feed = VKPage(albums: [VKAlbum(ownerID: "1", playlistID: "2", title: "Old")], blocks: [VKCatalogBlock(id: "old-id", title: "For you", tracks: [track])])
        let incoming = VKPage(albums: [VKAlbum(ownerID: "1", playlistID: "2", title: "New")], blocks: [VKCatalogBlock(id: "new-id", title: "For you", tracks: [copy]), VKCatalogBlock(id: "fresh", title: "Fresh")])
        feed.refreshOverview(incoming); feed.refreshOverview(incoming)
        precondition(feed.blocks.count == 2 && feed.blocks[0].id == "old-id" && feed.blocks[0].tracks == [copy])
        precondition(feed.albums.count == 1 && feed.albums[0].title == "New")
        var page = VKPage(); page.continuation = .playlists("Phonk", 30)
        let cached = try JSONDecoder().decode(VKPage.self, from: JSONEncoder().encode(page))
        precondition(cached.continuation == page.continuation)
        print("Playback policy checks passed: 1,000-track shuffle cycles, append/removal, exclusions, recording deduplication, bounded history, listening totals, feed refresh and cursor persistence")
    }
}
