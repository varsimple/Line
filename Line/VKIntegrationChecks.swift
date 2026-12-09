#if DEBUG
import Foundation
import AVFoundation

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

#if DEBUG
// Exercises the exact AVPlayerItem ownership path that caused the wave crash.
@MainActor enum PlaybackIntegrationChecks {
    static func run() async {
        let root = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let reportURL = root.appendingPathComponent("playback-checks.json")
        let audioURL = FileManager.default.temporaryDirectory.appendingPathComponent("playback-check.wav")
        var report: [String: Any] = ["finished": false, "switches": 0]
        func save() {
            if let data = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]) {
                try? data.write(to: reportURL, options: .atomic)
            }
        }
        save()
        defer { try? FileManager.default.removeItem(at: audioURL) }
        do {
            let format = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 1)!
            let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4410)!
            buffer.frameLength = 4410
            buffer.floatChannelData![0].initialize(repeating: 0, count: 4410)
            do {
                let file = try AVAudioFile(forWriting: audioURL, settings: format.settings)
                try file.write(from: buffer)
            }
            let output = AVPlayer(); output.isMuted = true
            for index in 0..<40 {
                let source = AVPlayerItem(url: audioURL)
                let prepared = BufferedTrack(item: source)
                // Alternate immediate skips and skips after the warm player becomes ready.
                if index % 2 == 0 {
                    for _ in 0..<100 {
                        if prepared.player.status != .unknown { break }
                        try await Task.sleep(nanoseconds: 10_000_000)
                    }
                }
                let item = prepared.makePlaybackItem()
                guard item !== source else { throw CocoaError(.validationMissingMandatoryProperty) }
                output.replaceCurrentItem(with: item)
                try await Task.sleep(nanoseconds: 10_000_000)
                // Repeated consumption must create another independently owned item.
                let second = prepared.makePlaybackItem()
                guard second !== item, second !== source else { throw CocoaError(.validationMissingMandatoryProperty) }
                output.replaceCurrentItem(with: second)
                output.replaceCurrentItem(with: nil)
                report["switches"] = index + 1; save()
            }
            report["finished"] = true
        } catch { report["error"] = error.localizedDescription }
        save()
    }
}
#endif

#if DEBUG
@MainActor enum MusicFeatureIntegrationChecks {
    static func run(_ vk: VKClient) async {
        let destination = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("music-features-checks.json")
        var report: [String: Any] = ["finished": false]
        func save() { if let data = try? JSONSerialization.data(withJSONObject: report, options: [.sortedKeys, .prettyPrinted]) { try? data.write(to: destination, options: .atomic) } }
        save()
        do {
            let playlists = try await vk.searchPlaylists("phonk")
            report["playlistCount"] = playlists.albums.count
            report["playlistOwners"] = Set(playlists.albums.map(\.ownerID)).count
            report["playlistHasMore"] = playlists.continuation != nil
            save()
            if let cursor = playlists.continuation {
                let more = try await vk.continuePage(cursor)
                report["playlistNextCount"] = more.albums.count
                report["playlistNewCount"] = Set(more.albums.map(\.id)).subtracting(Set(playlists.albums.map(\.id))).count
                save()
            }
            if let playlist = playlists.albums.first {
                let tracks = try await vk.albumPage(playlist)
                report["playlistTrackCount"] = tracks.tracks.count
                report["playlistTracksHaveMore"] = tracks.continuation != nil
                save()
            }
            let genre = try await vk.genrePage("phonk")
            report["genreTracks"] = genre.tracks.count; report["genrePlaylists"] = genre.albums.count; save()
            let first = try await vk.waveTracks()
            let second = try await vk.waveTracks(append: true)
            report["waveBatchCount"] = first.count; report["waveNextBatchCount"] = second.count
            report["waveUniqueRecordings"] = Set((first + second).map(\.recordingKey)).count; save()
            if let seed = first.first?.vkID {
                let similar = try await vk.recommendations(seed: seed, offset: 0)
                report["similarBatchCount"] = similar.count
                report["similarUniqueRecordings"] = Set(similar.map(\.recordingKey)).count; save()
            }
            report["finished"] = true
        } catch { report["error"] = error.localizedDescription }
        save()
    }
}
#endif

#if DEBUG
@MainActor enum SearchRefreshIntegrationChecks {
    static func run(_ client: VKClient) async {
        let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("search-refresh-checks.json")
        var report: [String: Any] = ["finished": false]
        func save() { if let data = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]) { try? data.write(to: url, options: .atomic) } }
        save()
        do {
            let albums = try await client.searchAlbums("The Weeknd")
            report["albumCount"] = albums.albums.count
            report["albumsAllReleases"] = albums.albums.allSatisfy { $0.isAlbum == true }
            report["albumsHaveMore"] = albums.continuation != nil; save()
            if let next = albums.continuation {
                let more = try await client.continuePage(next)
                report["albumsSecondPage"] = more.albums.count
                report["albumsSecondAllReleases"] = more.albums.allSatisfy { $0.isAlbum == true }; save()
            }
            let playlists = try await client.searchPlaylists("The Weeknd")
            report["playlistCount"] = playlists.albums.count
            report["playlistsAllCollections"] = playlists.albums.allSatisfy { $0.isAlbum == false }
            report["releasePlaylistOverlap"] = Set(albums.albums.map(\.id)).intersection(Set(playlists.albums.map(\.id))).count; save()
            let tracks = try await client.search("The Weeknd")
            report["popularSearchTracks"] = tracks.tracks.count
            report["trackGenresProvided"] = tracks.tracks.filter { $0.genreName != nil }.count
            report["tracksOfferLyrics"] = tracks.tracks.filter(\.offersLyrics).count; save()
            if let candidate = tracks.tracks.first(where: \.offersLyrics) {
                do { let text = try await client.lyrics(candidate); report["lyricsLoaded"] = !text.isEmpty }
                catch { report["lyricsError"] = error.localizedDescription }
                save()
            }
            let chart = try await client.chart()
            report["chartCount"] = chart.tracks.count
            report["chartHasHundredth"] = chart.tracks.count >= 100; save()
            report["finished"] = true
        } catch { report["error"] = error.localizedDescription }
        save()
    }
}
#endif

#if DEBUG
@MainActor enum DiscoveryV3Checks {
    static func run(_ client: VKClient) async {
        let file = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("discovery-v3-checks.json")
        var report: [String: Any] = ["finished": false]
        func save() { if let data = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]) { try? data.write(to: file) } }
        save()
        do {
            let first = try await client.waveTracks()
            let next = try await client.waveTracks(append: true)
            report["personalBatches"] = [first.count, next.count]; save()
            let libraryMix = try await client.waveTracks(libraryOnly: true)
            report["myMusicMix"] = libraryMix.count
            let own = try await client.myMusicSnapshot()
            report["ownCount"] = own.count
            report["ownIDsMatchAccount"] = own.allSatisfy { $0.vkID?.hasPrefix(client.userID + "_") == true }; save()
            for genre in ["Phonk", "Rock"] {
                do {
                    let page = try await client.genrePage(genre)
                    report["genre-" + genre] = ["count": page.tracks.count, "source": page.sourceDescription ?? "", "hasMore": page.continuation != nil, "titles": page.tracks.prefix(5).map { $0.artist + " — " + $0.title }]
                    if let cursor = page.continuation {
                        let more = try await client.continuePage(cursor)
                        report["genre-next-" + genre] = ["count": more.tracks.count, "newRecordings": Set(more.tracks.map(\.recordingKey)).subtracting(Set(page.tracks.map(\.recordingKey))).count]
                    }
                } catch { report["genre-" + genre] = error.localizedDescription }; save()
            }
            if let seed = first.first?.vkID {
                let mix = try await client.waveTracks(seed: seed)
                report["nativeTrackMix"] = mix.count
            }
            report["finished"] = true
        } catch { report["error"] = error.localizedDescription }
        save()
    }
}
#endif

#if DEBUG
@MainActor enum FavoriteSyncIntegrationChecks {
    static func run(_ client: VKClient) async {
        let root = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let file = root.appendingPathComponent("favorite-sync-checks.json")
        var report: [String: Any] = ["finished": false]
        do {
            let library = try JSONDecoder().decode(Library.self, from: Data(contentsOf: root.appendingPathComponent("library.json")))
            guard let track = library.tracks.first(where: { $0.favorite && $0.vkID != nil }) else { return }
            let sync = VKLibrarySync()
            sync.setFavorite(track, value: true, client: client)
            for _ in 0..<1200 {
                if !sync.working { break }
                try await Task.sleep(nanoseconds: 100_000_000)
            }
            report["pending"] = sync.pending
            report["message"] = sync.message
            let copy = try await client.findInMyMusic(track.vkID!)
            report["favoritePresentInVK"] = copy != nil
            report["copyBelongsToAccount"] = copy?.hasPrefix(client.userID + "_") == true
            report["finished"] = true
        } catch { report["error"] = error.localizedDescription }
        if let data = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]) { try? data.write(to: file) }
    }
}
#endif

#if DEBUG
@MainActor enum MixContinuationChecks {
    static func run(_ client: VKClient) async {
        let file = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("mix-continuation-checks.json")
        var report: [String: Any] = ["finished": false]
        func save() { if let data = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]) { try? data.write(to: file) } }
        save()
        for mix in ["common", "my_music"] {
            var seen = Set<String>()
            for (step, append) in (["0", "1", "2", "3", nil, "1", "1"] as [String?]).enumerated() {
                var params = ["mix_id": mix, "count": "30"]
                if let append { params["append"] = append }
                let key = mix + "-" + String(step) + "-" + (append ?? "omitted")
                do {
                    let tracks = VKCatalogParser.tracks(try await client.request("audio.getStreamMixAudios", params))
                    let fresh = tracks.filter { seen.insert($0.recordingKey).inserted }
                    report[key] = ["count": tracks.count, "newRecordings": fresh.count]
                } catch { report[key] = error.localizedDescription }
                save()
            }
        }
        report["finished"] = true; save()
    }
}
#endif

#if DEBUG
@MainActor enum MixStreamChecks {
    static func run(_ client: VKClient) async {
        let file = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("mix-stream-checks.json")
        var report: [String: Any] = ["finished": false]
        func save() { if let data = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]) { try? data.write(to: file) } }
        save()
        var seed: String?
        for mode in ["common", "my_music", "track_mix"] {
            var counts: [Int] = [], seen = Set<String>()
            do {
                for batch in 0..<12 {
                    let tracks = try await client.waveTracks(seed: mode == "track_mix" ? seed : nil, append: batch > 0, libraryOnly: mode == "my_music")
                    if seed == nil { seed = tracks.first?.vkID }
                    counts.append(tracks.count)
                    for track in tracks { seen.insert(track.recordingKey) }
                    report[mode] = ["counts": counts, "uniqueRecordings": seen.count]; save()
                    guard !tracks.isEmpty else { throw VKFailure.unavailable("Empty stream batch") }
                }
            } catch { report[mode + "-error"] = error.localizedDescription; save() }
        }
        report["finished"] = true; save()
    }
}
#endif

#if DEBUG
@MainActor enum EqualizerIntegrationChecks {
    static func run(_ store: MusicStore, vk: VKClient) async {
        let root = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let destination = root.appendingPathComponent("equalizer-checks.json")
        var results: [[String: Any]] = []
        for channels in [1, 2] {
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("eq-check-\(channels).wav")
            defer { try? FileManager.default.removeItem(at: url) }
            do {
                let format = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: AVAudioChannelCount(channels))!
                let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 44100)!
                buffer.frameLength = 44100
                for channel in 0..<channels { buffer.floatChannelData![channel].initialize(repeating: 0.01, count: 44100) }
                do { let file = try AVAudioFile(forWriting: url, settings: format.settings); try file.write(from: buffer) }
                for enabled in [false, true] {
                    let settings = EqualizerSettings(persistSettings: false)
                    settings.choose(EqualizerPreset.all.first { $0.id == "Бас и высокие" }!)
                    settings.preamp = 6
                    settings.enabled = enabled
                    let item = AVPlayerItem(url: url)
                    await settings.attach(to: item)
                    let player = AVPlayer(playerItem: item); player.isMuted = true; player.play()
                    for _ in 0..<80 {
                        if item.status == .failed || player.currentTime().seconds > 0.2 { break }
                        try await Task.sleep(nanoseconds: 50_000_000)
                    }
                    results.append(["channels": channels, "enabled": enabled, "hasMix": item.audioMix != nil, "preamp": settings.preamp, "advanced": player.currentTime().seconds > 0.2, "status": item.status.rawValue, "error": item.error.map { ($0 as NSError).code } ?? 0])
                    settings.enabled = false
                    results.append(["channels": channels, "disabledRemovesMix": item.audioMix == nil])
                    player.pause(); player.replaceCurrentItem(with: nil)
                }
            } catch { results.append(["error": error.localizedDescription]) }
        }
        var samples: [(String, URL)] = []
        if let track = store.library.tracks.first(where: { store.localURL($0) != nil }), let url = store.localURL(track) { samples.append(("downloaded", url)) }
        if let track = store.library.tracks.first(where: { $0.vkID != nil }) {
            do {
                let resolved = try await vk.resolved(track)
                if let url = resolved.sourceURL { samples.append(("stream", url)) }
            } catch { results.append(["sample": "stream", "resolutionError": (error as NSError).code]) }
        }
        for (name, url) in samples {
            for attach in [false, true] {
                let settings = EqualizerSettings(persistSettings: false); settings.enabled = true
                let item = AVPlayerItem(url: url)
                if attach { await settings.attach(to: item) }
                let player = AVPlayer(playerItem: item); player.isMuted = true; player.play()
                for _ in 0..<200 {
                    if item.status == .failed || player.currentTime().seconds > 0.2 { break }
                    try? await Task.sleep(nanoseconds: 50_000_000)
                }
                results.append(["sample": name, "attached": attach, "advanced": player.currentTime().seconds > 0.2, "status": item.status.rawValue, "error": item.error.map { ($0 as NSError).code } ?? 0])
                player.pause(); player.replaceCurrentItem(with: nil)
            }
        }
        if let data = try? JSONSerialization.data(withJSONObject: ["finished": true, "results": results], options: [.sortedKeys, .prettyPrinted]) { try? data.write(to: destination, options: .atomic) }
    }
}
#endif
