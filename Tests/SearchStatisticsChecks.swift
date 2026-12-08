import Foundation

@main struct SearchStatisticsChecks {
    static func main() throws {
        var genres = GenrePreferences()
        genres.record(["Rock", "Rock", "Phonk"])
        genres.record(["Phonk", "Jazz", "House", "Pop", "Metal", "Funk"])
        precondition(genres.frequent.count == 5 && genres.frequent.first == "Phonk" && genres.counts["Rock"] == 1)
        let savedGenres = try JSONDecoder().decode(GenrePreferences.self, from: JSONEncoder().encode(genres))
        precondition(savedGenres.frequent == genres.frequent)
        let album = try JSONSerialization.jsonObject(with: Data(#"{"id":1,"owner_id":2,"title":"Release","type":1}"#.utf8)) as! [String: Any]
        precondition(VKCatalogParser.album(album)?.isAlbum == true)
        precondition(VKCatalogParser.collectionType(["type": "playlist"]) == false)
        precondition(VKCatalogParser.collectionType(["type": "unknown"]) == nil)
        precondition(VKCatalogParser.collectionType(["is_album": true, "type": 0]) == true)
        let raw: [String: Any] = ["owner_id": 1, "id": 2, "title": "Song", "artist": "Artist", "duration": 100, "genre_id": 1, "lyrics_id": 1234567890123 as Int64]
        let track = VKCatalogParser.track(raw)!
        precondition(track.genreName == "Rock" && track.lyricsID == 1234567890123 && track.offersLyrics)
        precondition(VKCatalogParser.lyrics(["lyrics": ["timestamps": [["line": "First line"], ["line": "Second line"]]]]) == "First line\nSecond line")
        precondition(VKCatalogParser.lyrics(["text": "First<br>Second"]) == "First\nSecond")
        precondition(VKCatalogParser.lyrics(["lyrics": ["timestamps": []]]) == nil)
        let legacy = Data(#"{"started":0,"seconds":120,"plays":2,"tracks":{},"days":{}}"#.utf8)
        let restored = try JSONDecoder().decode(ListeningTotals.self, from: legacy)
        precondition(restored.seconds == 120 && restored.dailyTracks == nil)
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let day = calendar.date(from: DateComponents(year: 2026, month: 11, day: 1))!
        var totals = ListeningTotals(); totals.started = day
        totals.record(track, seconds: 1, qualified: true, now: day)
        let second = calendar.date(byAdding: .day, value: 10, to: day)!
        totals.record(track, seconds: 2, qualified: false, now: second)
        let first = ListeningReport.make(totals, start: day, end: day, calendar: calendar)
        precondition(first.seconds == 1 && first.plays == 1 && first.entries.count == 1 && first.genres.first?.name == "Rock")
        let latter = ListeningReport.make(totals, start: second, end: second, calendar: calendar)
        precondition(latter.seconds == 2 && latter.plays == 0 && latter.entries.first?.seconds == 2)
        let range = ListeningReport.make(totals, start: day, end: second, calendar: calendar)
        precondition(range.seconds == 3 && range.buckets.count == 11 && range.entries.first?.seconds == 3)
        let roundTrip = try JSONDecoder().decode(ListeningTotals.self, from: JSONEncoder().encode(totals))
        precondition(roundTrip.dailyTracks?.count == 2 && roundTrip.tracks[track.playbackKey]?.genre == "Rock")
        var chart = VKPage(tracks: [track])
        var renewed = track; renewed.id = UUID(); renewed.sourceURL = URL(string: "https://example.test/renewed")
        precondition(ChartSnapshot.matches(chart, VKPage(tracks: [renewed])))
        renewed.title = "Changed"
        precondition(!ChartSnapshot.matches(chart, VKPage(tracks: [renewed])))
        chart.tracks[0].sourceURL = URL(string: "https://example.test/signed")
        precondition(ChartSnapshot.sanitized(chart).tracks[0].sourceURL == nil)
        let cursor = VKPage(continuation: .genres(["Rock", "Phonk"], 3))
        let cachedCursor = try JSONDecoder().decode(VKPage.self, from: JSONEncoder().encode(cursor))
        precondition(cachedCursor.continuation == cursor.continuation)
        print("Search/statistics checks passed: release types, metadata/lyrics, legacy migration, daily/range totals, genre totals, chart changes/cache sanitization, genre cursors")
    }
}
