import Foundation

extension VKClient: VKLibraryService {}

extension VKClient {
    func myMusicSnapshot() async throws -> [Track] {
        let owner = userID
        guard !owner.isEmpty else { throw VKFailure.login }
        var all: [Track] = [], offset = 0, seen = Set<String>()
        while true {
            try Task.checkCancellation()
            guard userID == owner else { throw VKFailure.login }
            let response = try await request("audio.get", ["owner_id": owner, "count": "200", "offset": String(offset)])
            let raw = response as? [String: Any]
            let records = VKCatalogParser.records(raw?["items"] ?? response)
            let tracks = records.compactMap { record -> Track? in
                if let track = VKCatalogParser.track(record) { return track }
                let owner = VKCatalogParser.text(record["owner_id"]), id = VKCatalogParser.text(record["id"])
                guard Int64(owner) != nil, Int64(id) != nil else { return nil }
                return Track(title: "Недоступный трек", artist: "ВК", filename: "", duration: 0, vkID: owner + "_" + id)
            }
            guard tracks.count == records.count else { throw VKFailure.format }
            let fresh = tracks.filter { seen.insert($0.playbackKey).inserted }
            all += fresh
            let total = (response as? [String: Any])?["count"] as? Int
            offset += tracks.count
            if tracks.isEmpty || fresh.isEmpty || total.map({ offset >= $0 }) == true || (total == nil && tracks.count < 200) { return all }
            guard offset < 100_000 else { throw VKFailure.unavailable("Слишком большая библиотека для одной операции") }
        }
    }
    func findInMyMusic(_ id: String) async throws -> String? {
        if id.hasPrefix(userID + "_") { return id }
        let source = VKCatalogParser.tracks(try await request("audio.getById", ["audios": id])).first
        guard let source else { throw VKFailure.unavailable("Не удалось определить трек для синхронизации") }
        if favoriteSourceCache.count >= 100 { favoriteSourceCache.removeAll() }
        favoriteSourceCache[id] = source
        let own: [Track]
        if let cache = ownMusicCache, cache.0 == userID, Date().timeIntervalSince(cache.1) < 300 { own = cache.2 }
        else { own = try await myMusicSnapshot(); ownMusicCache = (userID, Date(), own) }
        return own.first(where: { $0.recordingKey == source.recordingKey })?.vkID
    }
    func addToMyMusic(_ id: String) async throws -> String {
        let parts = id.split(separator: "_")
        guard parts.count >= 2 else { throw VKFailure.format }
        // Reconcile before adding: an interrupted response must not create duplicates.
        if let existing = try await findInMyMusic(id) { return existing }
        let result: Any
        do { result = try await request("audio.add", ["owner_id": String(parts[0]), "audio_id": String(parts[1])]) }
        catch { ownMusicCache = nil; throw error }
        if let number = result as? NSNumber, number.int64Value > 0 { return rememberCopy("\(userID)_\(number.int64Value)", source: id) }
        if let raw = result as? [String: Any], let item = VKCatalogParser.records(raw["items"]).first {
            let audio = VKCatalogParser.text(item["new_audio_id"]), owner = VKCatalogParser.text(item["new_owner_id"])
            if !audio.isEmpty, !owner.isEmpty { return rememberCopy("\(owner)_\(audio)", source: id) }
        }
        ownMusicCache = nil
        throw VKFailure.format
    }
    private func rememberCopy(_ copy: String, source: String) -> String {
        if var cache = ownMusicCache, cache.0 == userID, var track = favoriteSourceCache[source] {
            track.vkID = copy; cache.2.append(track); ownMusicCache = cache
        }
        return copy
    }
    func deleteFromMyMusic(_ id: String) async throws {
        let parts = id.split(separator: "_")
        guard parts.count == 2, String(parts[0]) == userID else { throw VKFailure.unavailable("Можно удалять только треки из твоей музыки ВК") }
        ownMusicCache = nil
        let result = try await request("audio.delete", ["owner_id": String(parts[0]), "audio_id": String(parts[1])])
        if let n = result as? NSNumber, n.intValue == 1 { return }
        if let raw = result as? [String: Any], let ids = raw["audio_ids"] as? [String], ids.contains(id) { return }
        throw VKFailure.format
    }
}
