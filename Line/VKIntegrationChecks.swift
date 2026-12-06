#if DEBUG
import Foundation

@MainActor enum VKIntegrationChecks {
    static func run(_ vk: VKClient) async {
        var report: [String: Any] = ["started": ISO8601DateFormatter().string(from: Date())]
        let destination = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("vk-checks.json")
        func save() { if let data = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]) { try? data.write(to: destination, options: .atomic) } }
        save()
        do {
            let search = try await vk.search("Французский поцелуй")
            report["searchCount"] = search.tracks.count
            report["searchHasMore"] = search.continuation != nil
            let matches = search.tracks.filter { $0.artist.uppercased().contains("NIKITA") }
            report["matches"] = matches.prefix(6).map { ["title": $0.title, "artist": $0.artist, "artists": ($0.artists ?? []).map { ["name": $0.name, "id": $0.id] }, "album": $0.album?.title ?? ""] as [String: Any] }
            save()
            guard let target = matches.first else { throw VKFailure.noMatch }
            let resolved = try await vk.resolved(target)
            if let album = resolved.album {
                let albumPage = try await vk.albumPage(album)
                report["songAlbum"] = ["title": album.title, "count": albumPage.tracks.count, "hasMore": albumPage.continuation != nil, "titles": albumPage.tracks.prefix(12).map(\.title), "owner": album.ownerID, "albumID": album.playlistID, "containsSong": albumPage.tracks.contains { $0.vkID == resolved.vkID }] as [String: Any]
            }
            if let album = resolved.album {
                var params = ["owner_id": album.ownerID, "playlist_id": album.playlistID]
                if let key = album.accessKey { params["access_key"] = key }
                if let raw = try? await vk.request("audio.getPlaylistById", params) as? [String: Any] {
                    report["albumDetails"] = ["title": VKCatalogParser.text(raw["title"]), "owner": VKCatalogParser.text(raw["owner_id"]), "id": VKCatalogParser.text(raw["id"]), "type": VKCatalogParser.text(raw["type"]), "count": VKCatalogParser.text(raw["count"])]
                }
            }
            save()
            guard let artist = (resolved.artists ?? []).first(where: { $0.name.uppercased() == "NIKITA" }) ?? resolved.artists?.first else { throw VKFailure.format }
            var tracks = try await vk.artistPage(artist)
            report["artistTracksFirst"] = tracks.tracks.count
            report["artistTracksHasMore"] = tracks.continuation != nil
            report["artistTrackExamples"] = tracks.tracks.prefix(8).map(\.title)
            save()
            if let continuation = tracks.continuation {
                let more = try await vk.continuePage(continuation)
                report["artistTracksSecond"] = more.tracks.count
                tracks.append(more)
            }
            report["artistTracksCombined"] = tracks.tracks.count
            let releases = try await vk.artistPage(artist, releases: true)
            report["artistReleasesFirst"] = releases.albums.count
            report["artistReleasesHasMore"] = releases.continuation != nil
            report["artistReleaseExamples"] = releases.albums.prefix(8).map(\.title)
            if let continuation = releases.continuation {
                let more = try await vk.continuePage(continuation)
                report["artistReleasesSecond"] = more.albums.count
            }
            report["finished"] = true
        } catch { report["error"] = error.localizedDescription }
        save()
    }
}
#endif
