import Foundation
@main struct Checks {
    static func main() {
        let unrelated = VKAlbum(ownerID: "1", playlistID: "1", title: "Random songs", playCount: 1_000_000)
        let release = VKAlbum(ownerID: "1", playlistID: "2", title: "Phonk", isAlbum: true, playCount: 2_000_000)
        let small = VKAlbum(ownerID: "1", playlistID: "3", title: "Phonk Hits", isAlbum: false, playCount: 10)
        let popular = VKAlbum(ownerID: "1", playlistID: "4", title: "Фонк — хиты", isAlbum: false, playCount: 100_000)
        let editorial = VKAlbum(ownerID: "1", playlistID: "5", title: "Phonk essentials", isAlbum: false, playCount: 1000, official: true)
        precondition(GenreCollectionPolicy.select([unrelated, release, small, popular], genre: "phonk")?.id == popular.id)
        precondition(GenreCollectionPolicy.select([unrelated, release, small, popular, editorial], genre: "phonk")?.id == editorial.id)
        precondition(GenreCollectionPolicy.select([unrelated, release], genre: "phonk") == nil)
        precondition(GenreCollectionPolicy.select([unrelated], genre: "") == nil)
        let parsed = VKCatalogParser.album(["owner_id": 1, "id": 4, "title": "Фонк", "plays": "100000", "followers": 50, "is_official": true])!
        precondition(parsed.playCount == 100000 && parsed.followerCount == 50 && parsed.official == true)
        let page = VKPage(tracks: [], sourceDescription: "Phonk Hits")
        let restored = try! JSONDecoder().decode(VKPage.self, from: JSONEncoder().encode(page))
        precondition(restored.sourceDescription == "Phonk Hits")
        let first = Track(title: "Song", artist: "Artist", filename: "", duration: 100, vkID: "1_2")
        let copy = Track(title: "Song", artist: "Artist", filename: "", duration: 100, vkID: "3_4")
        var merged = VKPage(tracks: [first], sourceDescription: "Phonk")
        merged.append(VKPage(tracks: [copy], sourceDescription: "Phonk"))
        precondition(merged.tracks.count == 1, "genre pages must deduplicate recordings across owners")
        print("Genre selection checks passed: matching titles/aliases, collection popularity, official preference, release exclusion, source persistence")
    }
}
