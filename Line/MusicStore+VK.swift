import Foundation
import UIKit

extension MusicStore {
    func connect(_ client: VKClient) {
        guard vk == nil else { return }
        vk = client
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
        tracks.map { input in
            guard let vkID = input.vkID else { return library.tracks.first { $0.id == input.id } ?? input }
            if let localIndex = library.tracks.firstIndex(where: { $0.vkID == vkID }) {
                let saved = library.tracks[localIndex]
                var track = input
                track.id = saved.id; track.favorite = saved.favorite; track.filename = saved.filename
                track.localAssetPath = saved.localAssetPath; track.artworkFilename = saved.artworkFilename
                if track.album == nil { track.album = saved.album }
                if track.artworkURL == nil { track.artworkURL = saved.artworkURL }
                if track.artists?.isEmpty != false { track.artists = saved.artists }
                library.tracks[localIndex] = track
                return track
            }
            var track = input
            if let index = catalogTracks.firstIndex(where: { $0.vkID == vkID }) {
                track.id = catalogTracks[index].id
                catalogTracks[index] = track
            } else { catalogTracks.append(track) }
            return track
        }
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
    func startWave(from track: Track? = nil) {
        guard let vk else { error = VKFailure.login.localizedDescription; return }
        let generation = UUID(); waveGeneration = generation
        waveTask?.cancel(); startingWave = true; wavePausedForError = false
        waveTask = Task {
            defer { if waveGeneration == generation { startingWave = false } }
            do {
                let seed: String?
                if let track { seed = try await vk.match(track).vkID } else { seed = nil }
                let first = try await vk.waveTrack(seed: seed)
                guard waveGeneration == generation, !Task.isCancelled else { return }
                waveSeed = seed; waveTitle = track.map { "Похожие: " + $0.title } ?? "Моя волна"
                let canonical = register([first])[0]; queue = [canonical.id]
                advancePending = false; play(canonical); fillWave()
            } catch is CancellationError {} catch {
                if waveGeneration == generation { self.error = error.localizedDescription }
            }
        }
    }
    func fillWave() {
        guard let vk, waveTitle != nil, !loadingWave, !wavePausedForError else { return }
        let index = current.flatMap { queue.firstIndex(of: $0.id) } ?? -1
        guard queue.count - index < 4 else { return }
        let generation = waveGeneration, seed = waveSeed
        loadingWave = true
        Task {
            defer { loadingWave = false }
            do {
                var added = 0
                for _ in 0..<4 {
                    let track = try await vk.waveTrack(seed: seed)
                    guard generation == waveGeneration else { return }
                    let canonical = register([track])[0]
                    guard !queue.contains(canonical.id) else { continue }
                    queue.append(canonical.id); added += 1
                    if added == 2 { break }
                }
                guard added > 0 else {
                    wavePausedForError = true; advancePending = false
                    error = "ВК пока не вернул новые треки. Попробуй продолжить волну позже."
                    return
                }
                if advancePending { advancePending = false; next() }
            } catch {
                if generation == waveGeneration { self.error = error.localizedDescription; advancePending = false; wavePausedForError = true }
            }
        }
    }
}
