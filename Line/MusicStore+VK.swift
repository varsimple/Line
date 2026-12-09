import Foundation
import UIKit

extension MusicStore {
    func connect(_ client: VKClient) {
        guard vk == nil else { return }
        vk = client
        client.onVerificationCompleted = { [weak self, weak client] in
            guard let self, let client else { return }
            self.vkLibrary.resume(client)
            if let id = self.verificationPlaybackTrackID, let track = self.knownTrack(id) {
                self.verificationPlaybackTrackID = nil
                self.play(track, rememberHistory: false, retryUnavailable: true)
            }
            for track in self.library.tracks where self.downloadErrors.contains(track.id) && !self.isDownloaded(track) { self.download(track) }
            self.startNextDownload()
            if self.waveTitle != nil { self.retryWave() }
        }
        vkLibrary.resume(client)
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        for file in ["catalog.getAudio-shape.json", "catalog.getAudioArtist-shape.json", "catalog.getAudioSearch-shape.json", "catalog.getSection-shape.json"] {
            try? FileManager.default.removeItem(at: documents.appendingPathComponent(file))
        }
        hls.onChange = { [weak self] in self?.objectWillChange.send(); self?.startNextDownload() }
        hls.onFinished = { [weak self] id, path in
            guard let self, let index = library.tracks.firstIndex(where: { $0.id == id }) else {
                try? FileManager.default.removeItem(at: URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(path)); return
            }
            library.tracks[index].localAssetPath = path
            downloadErrors.remove(id); save()
            Task { await self.saveArtwork(id) }
        }
        hls.onFailure = { [weak self] id in
            guard let self, library.tracks.contains(where: { $0.id == id }) else { return }
            downloadErrors.insert(id)
            error = "Не удалось сохранить аудиопоток. Повтори загрузку через меню трека."
        }
        for track in library.tracks where isDownloaded(track) && track.artworkFilename == nil { Task { await saveArtwork(track.id) } }
        for track in library.tracks where track.favorite && !isDownloaded(track) && !hls.active.contains(track.id) { download(track) }
    }
    @discardableResult func register(_ tracks: [Track]) -> [Track] {
        var catalog = Dictionary(catalogTracks.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
        var byVK = Dictionary((library.tracks + catalogTracks).compactMap { track in track.vkID.map { ($0, track.id) } }, uniquingKeysWith: { first, _ in first })
        let local = Dictionary(library.tracks.enumerated().map { ($0.element.id, $0.offset) }, uniquingKeysWith: { first, _ in first })
        var savedTracks = library.tracks
        let result = tracks.map { input -> Track in
            var track = input
            if let vkID = input.vkID, let id = byVK[vkID] { track.id = id }
            if let index = local[track.id] {
                let saved = savedTracks[index]
                track.favorite = saved.favorite; track.filename = saved.filename
                track.localAssetPath = saved.localAssetPath; track.artworkFilename = saved.artworkFilename
                if track.album == nil { track.album = saved.album }
                if track.artworkURL == nil { track.artworkURL = saved.artworkURL }
                if track.artists?.isEmpty != false { track.artists = saved.artists }
                if track.genreID == nil { track.genreID = saved.genreID }
                if track.genreName == nil { track.genreName = saved.genreName }
                if track.lyricsID == nil { track.lyricsID = saved.lyricsID }
                if track.hasLyrics == nil { track.hasLyrics = saved.hasLyrics }
                if track.metadataCheckedAt == nil { track.metadataCheckedAt = saved.metadataCheckedAt }
                if track != saved { savedTracks[index] = track }
            } else { catalog[track.id] = track }
            if let vkID = track.vkID { byVK[vkID] = track.id }
            return track
        }
        if savedTracks != library.tracks { library.tracks = savedTracks }
        let protected = Set(queue + result.map(\.id) + [current?.id].compactMap { $0 })
        var seen = Set<UUID>()
        let ordered = (catalogTracks.map(\.id) + result.map(\.id)).reversed().filter { seen.insert($0).inserted }.reversed()
        let keep = protected.union(ordered.suffix(400))
        catalogTracks = ordered.compactMap { keep.contains($0) ? catalog[$0] : nil }
        return result
    }

    func saveArtwork(_ id: UUID) async {
        guard let track = library.tracks.first(where: { $0.id == id }), track.artworkFilename == nil, let url = track.artworkURL else { return }
        do {
            let (data, response) = try await URLSession.shared.data(from: url)
            guard (response as? HTTPURLResponse)?.statusCode == 200, let image = UIImage(data: data), let jpeg = image.jpegData(compressionQuality: 0.9), let index = library.tracks.firstIndex(where: { $0.id == id }) else { return }
            let filename = id.uuidString + ".jpg"
            let root = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            try jpeg.write(to: root.appendingPathComponent(filename), options: .atomic)
            library.tracks[index].artworkFilename = filename
            if current?.id == id { current = library.tracks[index]; updateNowPlaying() }
            save()
        } catch { /* Audio remains available; artwork can be fetched on the next launch. */ }
    }
    func discoveryBatch() async throws -> [Track] {
        guard let vk else { throw VKFailure.login }
        let generation = waveGeneration
        let candidates = try await vk.waveTracks(seed: waveSeed, append: waveAppend, libraryOnly: waveLibraryOnly)
        guard generation == waveGeneration else { throw CancellationError() }
        waveAppend = true
        func fresh(_ candidates: [Track]) -> [Track] {
            let activeQueue = startingWave ? [] : queue
            var ids = Set(activeQueue.compactMap { knownTrack($0)?.playbackKey })
            var recordings = Set(activeQueue.compactMap { knownTrack($0)?.recordingKey })
            return candidates.filter { track in
                guard !isUnavailable(track), !(waveSeed == nil && !waveLibraryOnly ? waveHistory : similarHistory).contains(track), !ids.contains(track.playbackKey), !recordings.contains(track.recordingKey) else { return false }
                ids.insert(track.playbackKey); recordings.insert(track.recordingKey); return true
            }
        }
        return fresh(candidates)
    }
    func startWave(from track: Track? = nil, libraryOnly: Bool = false) {
        guard let vk else { error = VKFailure.login.localizedDescription; return }
        let generation = UUID(); waveGeneration = generation
        waveTask?.cancel(); waveFillTask?.cancel(); waveRetryTask?.cancel(); waveRetryTask = nil; waveRetryCount = 0; waveStatus = nil; prefetchTask?.cancel(); prepared.removeAll()
        shuffle = false
        loadingWave = false; startingWave = true; wavePausedForError = false; automaticFailures = 0
        waveTask = Task {
            defer { if waveGeneration == generation { startingWave = false } }
            do {
                let seed: String?
                if let track { seed = try await vk.match(track).vkID } else { seed = nil }
                guard waveGeneration == generation, !Task.isCancelled else { return }
                waveLibraryOnly = libraryOnly; waveSeed = seed; waveOffset = 0; waveAppend = false; similarHistory = DiscoveryHistory()
                if let track { similarHistory.insert(track) }
                var tracks: [Track] = []
                // Bounded attempts: never loop forever if the service repeats a page.
                for _ in 0..<3 {
                    tracks = try await discoveryBatch()
                    if !tracks.isEmpty { break }
                }
                guard waveGeneration == generation, !Task.isCancelled else { return }
                guard !tracks.isEmpty else { throw VKFailure.unavailable("ВК пока не предложил новых треков. Попробуй другую песню или вернись позже.") }
                let canonical = register(tracks)
                waveTitle = track.map { "Микс ВК: " + $0.title } ?? (libraryOnly ? "Микс: моя музыка" : "Микс ВК: для тебя")
                queue = canonical.map(\.id); shuffleCycle.reset(queue, current: canonical.first?.id)
                advancePending = false; play(canonical[0])
            } catch is CancellationError {} catch {
                if waveGeneration == generation { self.error = error.localizedDescription }
            }
        }
    }
    func fillWave() {
        guard vk != nil, waveTitle != nil, !startingWave, !loadingWave, !wavePausedForError, waveRetryTask == nil else { return }
        let index = current.flatMap { queue.firstIndex(of: $0.id) } ?? -1
        let ahead = shuffle ? shuffleCycle.remaining.count : queue.count - index - 1
        guard ahead < 5 || advancePending else { return }
        let generation = waveGeneration
        loadingWave = true
        waveFillTask = Task {
            defer { if generation == waveGeneration { loadingWave = false } }
            do {
                var tracks: [Track] = []
                for _ in 0..<3 {
                    tracks = try await discoveryBatch()
                    if !tracks.isEmpty { break }
                }
                guard !Task.isCancelled, generation == waveGeneration else { return }
                guard !tracks.isEmpty else {
                    wavePausedForError = true; advancePending = false
                    waveStatus = "ВК пока не предложил новых треков. Нажми, чтобы повторить."
                    return
                }
                waveRetryCount = 0; waveStatus = nil
                queue += register(tracks).map(\.id)
                prefetchUpcoming()
                if advancePending { advancePending = false; next(automatic: true) }
            } catch is CancellationError {} catch {
                guard !Task.isCancelled, generation == waveGeneration else { return }
                if let failure = error as? VKFailure, case .verificationRequired = failure {
                    wavePausedForError = true; waveStatus = "Пройди проверку ВК для продолжения волны"
                } else if WaveRecoveryPolicy.transient(error) {
                    scheduleWaveRetry(generation: generation, silent: (error as? VKRequestFailure).map { !$0.http && $0.code == 10 } ?? false)
                } else {
                    self.error = error.localizedDescription; advancePending = false; wavePausedForError = true
                }
            }
        }
    }
    func retryWave() {
        guard waveTitle != nil else { return }
        waveRetryTask?.cancel(); waveRetryTask = nil
        waveRetryCount = 0; wavePausedForError = false; waveStatus = nil
        fillWave()
    }
    private func scheduleWaveRetry(generation: UUID, silent: Bool) {
        guard let delay = WaveRecoveryPolicy.delay(attempt: waveRetryCount) else {
            wavePausedForError = true
            waveStatus = silent ? nil : "ВК временно не отдаёт продолжение. Нажми, чтобы повторить."
            return
        }
        waveRetryCount += 1
        waveStatus = silent ? nil : "ВК временно недоступен. Повторяем загрузку…"
        waveRetryTask = Task { [weak self] in
            do { try await Task.sleep(nanoseconds: delay) } catch { return }
            guard let self, !Task.isCancelled, self.waveGeneration == generation else { return }
            self.waveRetryTask = nil
            self.fillWave()
        }
    }

}
