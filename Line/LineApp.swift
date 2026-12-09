import SwiftUI
import AVFoundation
import MediaPlayer
import UniformTypeIdentifiers

// A preroll is legal only after AVPlayer has become ready.
@MainActor final class BufferedTrack {
    let player: AVPlayer
    private let asset: AVAsset
    private var observation: NSKeyValueObservation?
    init(item: AVPlayerItem) {
        asset = item.asset
        player = AVPlayer(playerItem: item)
        player.isMuted = true
        observation = player.observe(\.status, options: [.initial, .new]) { [weak self] player, _ in
            guard player.status == .readyToPlay else { return }
            Task { @MainActor in
                guard let self, self.player.currentItem != nil else { return }
                self.observation = nil
                self.player.preroll(atRate: 1) { _ in }
            }
        }
    }
    // Detaching an item is asynchronous inside AVFoundation. Never attach that
    // same item to another player, even after replaceCurrentItem(with: nil).
    func makePlaybackItem() -> AVPlayerItem {
        observation = nil
        player.cancelPendingPrerolls()
        player.replaceCurrentItem(with: nil)
        return AVPlayerItem(asset: asset)
    }
}

@MainActor final class MusicStore: ObservableObject {
    @Published var library = Library() { didSet { localTrackIndex = Dictionary(library.tracks.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last }) } }
    private var localTrackIndex: [UUID: Track] = [:]
    private var catalogIndex: [UUID: Track] = [:]
    @Published var current: Track?
    @Published var playing = false
    let progress = PlaybackProgress()
    var position: Double { get { progress.position } set { progress.position = newValue } }
    var duration: Double { get { progress.duration } set { progress.duration = newValue } }
    @Published var shuffle = false { didSet { if shuffle { shuffleCycle.reset(queue, current: current?.id) }; prefetchUpcoming() } }
    var shuffleCycle = ShuffleCycle()
    var playbackHistory: [UUID] = []
    @Published var unavailable: Set<String> = []
    var waveHistory = DiscoveryHistory()
    var waveOffset = 0
    var waveAppend = false
    var waveLibraryOnly = false
    var similarHistory = DiscoveryHistory()
    let vkLibrary = VKLibrarySync()
    var automaticFailures = 0
    let statistics = ListeningStatistics()
    let equalizer = EqualizerSettings()
    private var listeningTick = ProcessInfo.processInfo.systemUptime
    private var sessionSeconds = 0.0
    private var sessionQualified = false
    @Published var repeatAll = false
    @Published private var displayedError: String?
    var error: String? {
        get { displayedError }
        set { displayedError = newValue?.contains("(код 10)") == true || newValue == VKFailure.verificationRequired.localizedDescription ? nil : newValue }
    }
    @Published var importing = false
    @Published var queue: [UUID] = [] { didSet { shuffleCycle.update(queue) } }
    var catalogTracks: [Track] = [] { didSet { catalogIndex = Dictionary(catalogTracks.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last }) } }
    var prefetchTask: Task<Void, Never>?
    var prepared: [UUID: (Track, BufferedTrack)] = [:]
    var waveFillTask: Task<Void, Never>?
    var waveRetryTask: Task<Void, Never>?
    var waveRetryCount = 0
    @Published var waveStatus: String?
    var verificationPlaybackTrackID: UUID?
    @Published var resolvingTrackID: UUID?
    @Published var waveTitle: String?
    @Published var startingWave = false
    let hls = HLSDownloads.shared
    var vk: VKClient?
    var waveSeed: String?
    var waveGeneration = UUID()
    var loadingWave = false
    var playbackTask: Task<Void, Never>?
    var metadataTask: Task<Void, Never>?
    var lyricsTask: Task<Void, Never>?
    @Published private(set) var lyricsAvailableTrackID: UUID?
    var playbackGeneration = UUID()
    var waveTask: Task<Void, Never>?
    var advancePending = false
    var wavePausedForError = false
    func knownTrack(_ id: UUID) -> Track? { localTrackIndex[id] ?? catalogIndex[id] }
    func localURL(_ track: Track) -> URL? {
        if let path = track.localAssetPath {
            let url = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(path)
            if FileManager.default.fileExists(atPath: url.path) { return url }
        }
        guard !track.filename.isEmpty else { return nil }
        let url = root.appendingPathComponent(track.filename)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }
    @Published var downloading: Set<UUID> = []
    @Published var downloadErrors: Set<UUID> = []
    private var downloads: [UUID: Task<Void, Never>] = [:]
    private var pendingDownloads: [UUID] = []
    var playlists: [Playlist] {
        [Playlist(id: Playlist.favoritesID, name: "Избранное", tracks: library.orderedFavorites.map(\.id))] + library.playlists
    }
    func isDownloaded(_ track: Track) -> Bool {
        localURL(knownTrack(track.id) ?? track) != nil
    }
    private let player = AVPlayer()
    private var observer: Any?
    private var itemObservation: NSKeyValueObservation?
    private var playbackObservation: NSKeyValueObservation?
    private var endObserver: NSObjectProtocol?
    private var interruptionObserver: NSObjectProtocol?
    private var routeObserver: NSObjectProtocol?
    private var root: URL { FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0] }
    private var indexURL: URL { root.appendingPathComponent("library.json") }
    init() {
        if let data = try? Data(contentsOf: indexURL), let saved = try? JSONDecoder().decode(Library.self, from: data) { library = saved }
        localTrackIndex = Dictionary(library.tracks.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
        if let data = try? Data(contentsOf: root.appendingPathComponent("discovery-history.json")), let history = try? JSONDecoder().decode(DiscoveryHistory.self, from: data) { waveHistory = history }
        if let data = try? Data(contentsOf: root.appendingPathComponent("unavailable.json")), let entries = try? JSONDecoder().decode([String: Date].self, from: data) {
            unavailable = Set(entries.keys)
        }
        do { try AVAudioSession.sharedInstance().setCategory(.playback, mode: .default) } catch { self.error = error.localizedDescription }
        observer = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.5, preferredTimescale: 600), queue: .main) { [weak self] time in
            Task { @MainActor in
                guard let self else { return }
                let now = ProcessInfo.processInfo.systemUptime
                let elapsed = now - self.listeningTick; self.listeningTick = now
                if self.player.timeControlStatus == .playing, let track = self.current, elapsed > 0, elapsed <= 3 {
                    self.automaticFailures = 0
                    self.sessionSeconds += elapsed
                    let qualified = !self.sessionQualified && self.sessionSeconds >= min(30, max(track.duration * 0.5, 1))
                    if qualified { self.sessionQualified = true }
                    self.statistics.record(track, seconds: elapsed, qualified: qualified)
                }
                self.position = time.seconds.isFinite ? time.seconds : 0
                let ranges = self.player.currentItem?.loadedTimeRanges.compactMap { $0.timeRangeValue } ?? []
                self.progress.buffered = ranges.filter { $0.start.seconds <= self.position + 0.5 }.map { CMTimeRangeGetEnd($0).seconds }.filter(\.isFinite).max() ?? 0
                self.progress.buffering = self.player.timeControlStatus == .waitingToPlayAtSpecifiedRate
                if self.waveTitle != nil, self.duration - self.position < 18 { self.fillWave() }
            }
        }
        playbackObservation = player.observe(\.timeControlStatus, options: [.initial, .new]) { [weak self] player, _ in
            let waiting = player.timeControlStatus == .waitingToPlayAtSpecifiedRate
            Task { @MainActor in self?.progress.buffering = waiting }
        }
        endObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: nil, queue: .main) { [weak self] note in
            Task { @MainActor in
                guard let self, note.object as? AVPlayerItem === self.player.currentItem else { return }
                self.next(automatic: true)
            }
        }
        interruptionObserver = NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
            let type = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            Task { @MainActor in if type == AVAudioSession.InterruptionType.began.rawValue { self?.pause() } }
        }
        routeObserver = NotificationCenter.default.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] note in
            let reason = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
            Task { @MainActor in if reason == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue { self?.pause() } }
        }
        let commands = MPRemoteCommandCenter.shared()
        commands.playCommand.addTarget { [weak self] _ in Task { @MainActor in self?.resume() }; return .success }
        commands.pauseCommand.addTarget { [weak self] _ in Task { @MainActor in self?.pause() }; return .success }
        commands.nextTrackCommand.addTarget { [weak self] _ in Task { @MainActor in self?.next() }; return .success }
        commands.previousTrackCommand.addTarget { [weak self] _ in Task { @MainActor in self?.previous() }; return .success }
        commands.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let event = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            Task { @MainActor in self?.seek(event.positionTime) }; return .success
        }
    }
    func save() {
        do { try JSONEncoder().encode(library).write(to: indexURL, options: .atomic) }
        catch { self.error = error.localizedDescription }
    }
    func importFiles(_ urls: [URL]) async {
        importing = true
        defer { importing = false }
        for url in urls {
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            let filename = UUID().uuidString + "." + url.pathExtension
            let destination = root.appendingPathComponent(filename)
            do {
                try FileManager.default.copyItem(at: url, to: destination)
                let asset = AVURLAsset(url: destination)
                let time = try await asset.load(.duration)
                guard time.seconds.isFinite, time.seconds > 0 else { throw CocoaError(.fileReadCorruptFile) }
                var title = url.deletingPathExtension().lastPathComponent
                var artist = "Неизвестный исполнитель"
                if let metadata = try? await asset.load(.commonMetadata) {
                    for item in metadata {
                        if item.commonKey == .commonKeyTitle, let value = try? await item.load(.stringValue) { title = value }
                        if item.commonKey == .commonKeyArtist, let value = try? await item.load(.stringValue) { artist = value }
                    }
                }
                library.tracks.append(Track(title: title, artist: artist, filename: filename, duration: time.seconds))
                save()
            } catch {
                try? FileManager.default.removeItem(at: destination)
                self.error = "Не удалось импортировать «\(url.lastPathComponent)»: \(error.localizedDescription)"
            }
        }
    }
    func isUnavailable(_ track: Track) -> Bool { unavailable.contains(track.playbackKey) && localURL(knownTrack(track.id) ?? track) == nil }
    func markUnavailable(_ track: Track) {
        unavailable.insert(track.playbackKey)
        var entries = (try? Data(contentsOf: root.appendingPathComponent("unavailable.json"))).flatMap { try? JSONDecoder().decode([String: Date].self, from: $0) } ?? [:]
        entries[track.playbackKey] = Date()
        if let data = try? JSONEncoder().encode(entries) { try? data.write(to: root.appendingPathComponent("unavailable.json"), options: .atomic) }
    }
    func clearUnavailable(_ track: Track) {
        guard unavailable.remove(track.playbackKey) != nil else { return }
        var entries = (try? Data(contentsOf: root.appendingPathComponent("unavailable.json"))).flatMap { try? JSONDecoder().decode([String: Date].self, from: $0) } ?? [:]
        entries.removeValue(forKey: track.playbackKey)
        if let data = try? JSONEncoder().encode(entries) { try? data.write(to: root.appendingPathComponent("unavailable.json"), options: .atomic) }
    }
    func prepareLyrics(_ track: Track, generation: UUID) {
        lyricsTask?.cancel(); lyricsAvailableTrackID = nil
        guard track.offersLyrics, let vk else { return }
        lyricsTask = Task { [weak self] in
            guard let text = try? await vk.lyrics(track), !text.isEmpty, !Task.isCancelled,
                  let self, self.playbackGeneration == generation, self.current?.id == track.id else { return }
            self.lyricsAvailableTrackID = track.id
        }
    }
    func playbackFailed(_ track: Track, error: Error, httpStatus: Int? = nil) {
        let permanent = PlaybackFailurePolicy.unavailable(error, httpStatus: httpStatus)
        guard permanent else { pause(); self.error = error.localizedDescription; return }
        player.pause(); playing = false
        markUnavailable(track); automaticFailures += 1
        guard automaticFailures <= 10 else { pause(); self.error = "ВК не отдаёт несколько треков подряд. Попробуй другую подборку."; return }
        current = track; next(automatic: true)
    }
    func play(_ track: Track, in tracks: [Track]? = nil, rememberHistory: Bool = true, retryUnavailable: Bool = false) {
        guard retryUnavailable || !isUnavailable(track) else { return }
        verificationPlaybackTrackID = nil
        statistics.flush()
        if tracks != nil { automaticFailures = 0; playbackHistory = [] }
        if let tracks {
            waveGeneration = UUID(); waveRetryTask?.cancel(); waveRetryTask = nil; waveStatus = nil; waveTitle = nil; waveSeed = nil; waveTask?.cancel(); waveFillTask?.cancel(); loadingWave = false; startingWave = false
            var seen = Set<UUID>(); queue = register(tracks).map(\.id).filter { seen.insert($0).inserted }

        }
        let canonical = register([track])[0]
        if !queue.contains(canonical.id) { queue = [canonical.id] }
        if tracks != nil { shuffleCycle.reset(queue, current: canonical.id) }
        let generation = UUID(); playbackGeneration = generation
        lyricsTask?.cancel(); lyricsAvailableTrackID = nil
        playbackTask?.cancel(); resolvingTrackID = canonical.id
        playbackTask = Task { [self] in
            defer { if playbackGeneration == generation { resolvingTrackID = nil } }
            do {
                var ready = knownTrack(canonical.id) ?? canonical
                let candidate = prepared.removeValue(forKey: canonical.id)
                let cached = candidate?.1.player.currentItem?.status == .failed ? nil : candidate
                if let cached {
                    ready = cached.0
                    ready.favorite = canonical.favorite; ready.filename = canonical.filename
                    ready.localAssetPath = canonical.localAssetPath; ready.artworkFilename = canonical.artworkFilename
                }
                if cached == nil, localURL(ready) == nil, ready.vkID != nil {
                    guard let vk else { throw VKFailure.login }
                    ready = try await vk.resolved(ready)
                    ready = register([ready])[0]
                }
                try Task.checkCancellation()
                guard let url = localURL(ready) ?? ready.sourceURL else { throw VKFailure.trackUnavailable }
                if rememberHistory, let previous = current, previous.id != ready.id { playbackHistory.append(previous.id); if playbackHistory.count > 200 { playbackHistory.removeFirst() } }
                current = ready; position = 0; duration = ready.duration; progress.buffered = 0
                sessionSeconds = 0; sessionQualified = false; listeningTick = ProcessInfo.processInfo.systemUptime
                if waveTitle != nil {
                    if waveSeed != nil || waveLibraryOnly { similarHistory.insert(ready) } else { waveHistory.insert(ready) }
                }
                if let data = try? JSONEncoder().encode(waveHistory) { try? data.write(to: root.appendingPathComponent("discovery-history.json"), options: .atomic) }
                let item: AVPlayerItem
                if let warmedItem = cached?.1.makePlaybackItem() {
                    item = warmedItem
                } else { item = AVPlayerItem(url: url) }
                await equalizer.attach(to: item)
                guard !Task.isCancelled, playbackGeneration == generation else { return }
                item.preferredForwardBufferDuration = 30
                installPlaybackItem(item, track: ready, generation: generation, retryUnavailable: retryUnavailable)
                prefetchUpcoming(); fillWave(); prepareLyrics(ready, generation: generation)
                metadataTask?.cancel()
                if localURL(ready) != nil, ready.vkID != nil,
                   ready.metadataCheckedAt.map({ Date().timeIntervalSince($0) > 7 * 86400 }) ?? true, let vk {
                    let original = ready
                    metadataTask = Task { [weak self] in
                        guard let fresh = try? await vk.metadata(original), !Task.isCancelled, let self, self.playbackGeneration == generation else { return }
                        let saved = self.register([fresh])[0]
                        if self.current?.id == saved.id { self.current = saved; self.save(); self.prepareLyrics(saved, generation: generation) }
                    }
                }
            } catch is CancellationError {} catch {
                if !Task.isCancelled, playbackGeneration == generation {
                    if let failure = error as? VKFailure, case .verificationRequired = failure {
                        pause(); verificationPlaybackTrackID = canonical.id
                    } else { playbackFailed(canonical, error: error) }
                }
            }
        }
    }
    private func installPlaybackItem(_ item: AVPlayerItem, track: Track, generation: UUID, retryUnavailable: Bool) {
        itemObservation = item.observe(\.status, options: [.initial, .new]) { [weak self] item, _ in
            let status = item.status
            guard status == .failed || status == .readyToPlay else { return }
            Task { @MainActor in
                guard let self, self.player.currentItem === item, self.playbackGeneration == generation else { return }
                if status == .readyToPlay { self.clearUnavailable(track) }
                else if item.audioMix != nil {
                    // A processing failure must not mark the recording unavailable.
                    // A fresh item also resets AVFoundation's failed pipeline.
                    let fallback = AVPlayerItem(asset: item.asset)
                    fallback.preferredForwardBufferDuration = item.preferredForwardBufferDuration
                    self.equalizer.recoverPlayback(with: fallback)
                    self.installPlaybackItem(fallback, track: track, generation: generation, retryUnavailable: retryUnavailable)
                } else {
                    self.playbackFailed(track, error: item.error ?? VKFailure.trackUnavailable, httpStatus: item.errorLog()?.events.last?.errorStatusCode)
                }
            }
        }
        player.replaceCurrentItem(with: item)
        resume(retryingUnavailable: retryUnavailable)
    }
    // Only two upcoming items retain media buffers; changing queues cancels stale work.
    func prefetchUpcoming() {
        prefetchTask?.cancel()
        guard let current, let index = queue.firstIndex(of: current.id) else { prepared.removeAll(); return }
        let excluded = Set(queue.filter { knownTrack($0).map(isUnavailable) ?? true })
        let ids = shuffle ? shuffleCycle.upcoming(excluded: excluded) : Array(queue.dropFirst(index + 1).filter { !excluded.contains($0) }.prefix(2))
        prepared = prepared.filter { ids.contains($0.key) }
        prefetchTask = Task {
            for id in ids {
                guard !Task.isCancelled else { return }
                guard prepared[id] == nil, var track = knownTrack(id) else { continue }
                do {
                    if localURL(track) == nil, track.vkID != nil, let vk { track = try await vk.resolved(track) }
                    try Task.checkCancellation()
                    guard let url = localURL(track) ?? track.sourceURL else { continue }
                    let item = AVPlayerItem(url: url); item.preferredForwardBufferDuration = 20
                    prepared[id] = (track, BufferedTrack(item: item))
                } catch { /* Playback retries resolution if speculative preparation fails. */ }
            }
        }
        // Keep recent wave history without retaining an endless listening session.
        if waveTitle != nil, index > 20 { queue.removeFirst(index - 20) }
    }
    func resume(retryingUnavailable: Bool = false) {
        guard let current else { return }
        if isUnavailable(current), !retryingUnavailable { play(current, retryUnavailable: true); return }
        do { try AVAudioSession.sharedInstance().setActive(true); listeningTick = ProcessInfo.processInfo.systemUptime; player.play(); playing = true; updateNowPlaying() }
        catch { self.error = error.localizedDescription }
    }
    func pause() { verificationPlaybackTrackID = nil; player.pause(); playing = false; statistics.flush(); updateNowPlaying() }
    func toggle() { playing ? pause() : resume() }
    func seek(_ seconds: Double) { position = seconds; player.seek(to: CMTime(seconds: seconds, preferredTimescale: 600)); updateNowPlaying() }
    func next(automatic: Bool = false) {
        if !automatic { waveRetryTask?.cancel(); waveRetryTask = nil; waveRetryCount = 0; wavePausedForError = false; automaticFailures = 0 }
        guard let current, !queue.isEmpty else { return }
        let anchor = resolvingTrackID ?? current.id
        let excluded = Set(queue.filter { knownTrack($0).map(isUnavailable) ?? true })
        if shuffle {
            if let id = shuffleCycle.next(current: anchor, repeating: repeatAll && waveTitle == nil, excluded: excluded), let track = knownTrack(id) { play(track); return }
        } else {
            let index = queue.firstIndex(of: anchor) ?? -1
            if let id = queue.dropFirst(index + 1).first(where: { !excluded.contains($0) }), let track = knownTrack(id) { play(track); return }
            if repeatAll, waveTitle == nil, let id = queue.first(where: { !excluded.contains($0) }), let track = knownTrack(id) { play(track); return }
        }
        if waveTitle != nil { advancePending = true; fillWave() }
        else { pause(); if !automatic { seek(0) } }
    }
    func previous() {
        if position > 3 { seek(0); return }
        if shuffle {
            while let id = playbackHistory.popLast() {
                if let track = knownTrack(id), !isUnavailable(track) { play(track, rememberHistory: false); return }
            }
            seek(0); return
        }
        guard let current, let index = queue.firstIndex(of: current.id), index > 0,
              let id = queue.prefix(index).last(where: { knownTrack($0).map { !isUnavailable($0) } ?? false }), let track = knownTrack(id) else { seek(0); return }
        play(track)
    }
    func favorite(_ track: Track) {
        setFavorite(track, value: !(knownTrack(track.id)?.favorite ?? track.favorite))
    }
    func setFavorite(_ track: Track, value: Bool) {
        guard !vkLibrary.cleaning else { error = "Сначала останови очистку музыки ВК"; return }
        let canonical = register([track])[0]
        if !library.tracks.contains(where: { $0.id == canonical.id }) { library.tracks.append(canonical) }
        guard let index = library.tracks.firstIndex(where: { $0.id == canonical.id }) else { return }
        let previousOrder = library.orderedFavorites.map(\.id)
        let wasFavorite = library.tracks[index].favorite
        library.tracks[index].favorite = value
        if value && !wasFavorite { library.favoriteOrder = [canonical.id] + previousOrder.filter { $0 != canonical.id } }
        if !value { library.favoriteOrder = previousOrder.filter { $0 != canonical.id } }
        if current?.id == canonical.id { current = library.tracks[index] }
        save()
        if value { download(library.tracks[index]) }
        if let vk { vkLibrary.setFavorite(canonical, value: value, client: vk) }
    }
    func download(_ track: Track) {
        let track = register([track])[0]
        guard !isDownloaded(track), !downloading.contains(track.id), !hls.active.contains(track.id) else { return }
        if !library.tracks.contains(where: { $0.id == track.id }) { library.tracks.append(track); save() }
        downloading.insert(track.id); downloadErrors.remove(track.id)
        pendingDownloads.append(track.id)
        startNextDownload()
    }
    func startNextDownload() {
        guard vk?.verification == nil, downloads.count + hls.active.count < 2, !pendingDownloads.isEmpty else { return }
        let id = pendingDownloads.removeFirst()
        guard let track = library.tracks.first(where: { $0.id == id }) else { downloading.remove(id); startNextDownload(); return }
        downloads[track.id] = Task {
            defer { downloading.remove(track.id); downloads[track.id] = nil; startNextDownload() }
            do {
                var fresh = track
                if track.vkID != nil {
                    guard let vk else { throw VKFailure.login }
                    fresh = try await vk.resolved(track); _ = register([fresh])
                }
                guard let url = fresh.sourceURL else { throw VKFailure.unavailable("Нет ссылки для скачивания") }
                if url.pathExtension.lowercased() == "m3u8" {
                    try Task.checkCancellation()
                    hls.start(trackID: track.id, url: url)
                    return
                }
                let (temporary, response) = try await URLSession.shared.download(from: url)
                defer { try? FileManager.default.removeItem(at: temporary) }
                if let response = response as? HTTPURLResponse, !(200...299).contains(response.statusCode) { throw URLError(.badServerResponse) }
                let mime = response.mimeType ?? ""
                if mime.contains("mpegurl") { hls.start(trackID: track.id, url: url); return }
                let ext = response.suggestedFilename.map { URL(fileURLWithPath: $0).pathExtension } ?? url.pathExtension
                let filename = track.id.uuidString + "." + (ext.isEmpty ? "audio" : ext)
                let destination = root.appendingPathComponent(filename)
                try Task.checkCancellation()
                guard library.tracks.contains(where: { $0.id == track.id }) else { return }
                try FileManager.default.moveItem(at: temporary, to: destination)
                do {
                    let duration = try await AVURLAsset(url: destination).load(.duration).seconds
                    guard duration.isFinite, duration > 0 else { throw CocoaError(.fileReadCorruptFile) }
                    try Task.checkCancellation()
                    guard let index = library.tracks.firstIndex(where: { $0.id == track.id }) else { try? FileManager.default.removeItem(at: destination); return }
                    library.tracks[index].filename = filename; library.tracks[index].duration = duration
                    save(); await saveArtwork(track.id)
                } catch { try? FileManager.default.removeItem(at: destination); throw error }
            } catch is CancellationError {} catch {
                guard library.tracks.contains(where: { $0.id == track.id }), !Task.isCancelled else { return }
                downloadErrors.insert(track.id)
                let needsVerification: Bool
                if let failure = error as? VKFailure, case .verificationRequired = failure { needsVerification = true } else { needsVerification = false }
                if !needsVerification && !WaveRecoveryPolicy.transient(error) { self.error = "Не удалось скачать «\(track.title)»: \(error.localizedDescription)" }
            }
        }
        startNextDownload()
    }
    func moveFavorite(_ id: UUID, to target: UUID) {
        let previous = library.orderedFavorites.map(\.id)
        library.moveFavorite(id, to: target)
        if queue.count == previous.count && Set(queue) == Set(previous) { queue = library.orderedFavorites.map(\.id) }
        save()
    }
    func createPlaylist(_ name: String) {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        guard clean.localizedCaseInsensitiveCompare("Избранное") != .orderedSame else { error = "Плейлист «Избранное» уже есть"; return }
        library.playlists.append(Playlist(name: clean)); save()
    }
    func add(_ track: Track, to playlist: Playlist) {
        if playlist.isFavorites { setFavorite(track, value: true); return }
        if !library.tracks.contains(where: { $0.id == track.id }) { library.tracks.append(register([track])[0]); download(track) }
        guard let index = library.playlists.firstIndex(where: { $0.id == playlist.id }), !library.playlists[index].tracks.contains(track.id) else { return }
        library.playlists[index].tracks.append(track.id); save()
    }
    func remove(_ track: Track, from playlist: Playlist) {
        if playlist.isFavorites { setFavorite(track, value: false); return }
        guard let index = library.playlists.firstIndex(where: { $0.id == playlist.id }) else { return }
        library.playlists[index].tracks.removeAll { $0 == track.id }; save()
    }
    func delete(_ track: Track, persistChanges: Bool = true) {
        pendingDownloads.removeAll { $0 == track.id }; downloading.remove(track.id)
        downloads[track.id]?.cancel(); hls.cancel(track.id); downloadErrors.remove(track.id)
        if let path = track.localAssetPath { try? FileManager.default.removeItem(at: URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(path)) }
        if let artwork = track.artworkFilename { try? FileManager.default.removeItem(at: root.appendingPathComponent(artwork)) }
        if current?.id == track.id { pause(); player.replaceCurrentItem(with: nil); current = nil; MPNowPlayingInfoCenter.default().nowPlayingInfo = nil }
        library.tracks.removeAll { $0.id == track.id }; queue.removeAll { $0 == track.id }
        for index in library.playlists.indices { library.playlists[index].tracks.removeAll { $0 == track.id } }
        if !track.filename.isEmpty { try? FileManager.default.removeItem(at: root.appendingPathComponent(track.filename)) }; if persistChanges { save() }
    }
    func updateNowPlaying() {
        guard let current else { return }
        var info: [String: Any] = [MPMediaItemPropertyTitle: current.title, MPMediaItemPropertyArtist: current.artist, MPMediaItemPropertyPlaybackDuration: duration, MPNowPlayingInfoPropertyElapsedPlaybackTime: position, MPNowPlayingInfoPropertyPlaybackRate: playing ? 1.0 : 0.0]
        if let filename = current.artworkFilename, let image = UIImage(contentsOfFile: root.appendingPathComponent(filename).path) {
            info[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }
}

let accent = Color(red: 0.76, green: 0.98, blue: 0.39)
let appBackground = Color(red: 0.055, green: 0.065, blue: 0.075)
func timestamp(_ value: Double) -> String { let seconds = Int(max(0, value.isFinite ? value : 0)); return String(format: "%d:%02d", seconds / 60, seconds % 60) }

@main struct LineApp: App {
    @UIApplicationDelegateAdaptor(LineDelegate.self) private var delegate
    @StateObject private var store = MusicStore()
    @StateObject private var vk = VKClient()
    @Environment(\.scenePhase) private var scenePhase
    var body: some Scene { WindowGroup { RootView().environmentObject(store).environmentObject(vk).environmentObject(vk.overview).task {
        store.connect(vk)
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("--verify-mix-stream") { await MixStreamChecks.run(vk) }
        if ProcessInfo.processInfo.arguments.contains("--verify-mix-continuation") { await MixContinuationChecks.run(vk) }
        if ProcessInfo.processInfo.arguments.contains("--verify-favorite-sync") { await FavoriteSyncIntegrationChecks.run(vk) }
        if ProcessInfo.processInfo.arguments.contains("--verify-discovery-v3") { await DiscoveryV3Checks.run(vk) }
        if ProcessInfo.processInfo.arguments.contains("--verify-vk") { await VKIntegrationChecks.run(vk) }
        if ProcessInfo.processInfo.arguments.contains("--verify-equalizer") { await EqualizerIntegrationChecks.run(store, vk: vk) }
        if ProcessInfo.processInfo.arguments.contains("--verify-playback") { await PlaybackIntegrationChecks.run() }
        if ProcessInfo.processInfo.arguments.contains("--verify-music-features") { await MusicFeatureIntegrationChecks.run(vk) }
        if ProcessInfo.processInfo.arguments.contains("--verify-search-refresh") { await SearchRefreshIntegrationChecks.run(vk) }
        #endif
    }.onChange(of: vk.connected) { _, connected in if connected { store.vkLibrary.resume(vk) } }.onChange(of: scenePhase) { _, phase in if phase != .active { store.statistics.flush() } else { store.vkLibrary.resume(vk) } }.preferredColorScheme(.dark).tint(accent) } }
}

struct Cover: View {
    var size: CGFloat
    var symbol = "waveform"
    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.16).fill(LinearGradient(colors: [accent.opacity(0.75), Color(red: 0.12, green: 0.28, blue: 0.22), .black], startPoint: .topLeading, endPoint: .bottomTrailing))
            .overlay(Image(systemName: symbol).font(.system(size: size * 0.34, weight: .light)).foregroundStyle(accent)).frame(width: size, height: size)
    }
}
struct RootView: View {
    @EnvironmentObject var vk: VKClient
    @EnvironmentObject var store: MusicStore
    @State private var tab = 0
    @State private var tabRoots = [0, 0, 0]
    @State private var importer = false
    @State private var player = false
    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                LibraryView(importer: $importer).id(tabRoots[0]).opacity(tab == 0 ? 1 : 0).allowsHitTesting(tab == 0).accessibilityHidden(tab != 0)
                DiscoverView(active: tab == 1).environment(\.showsFavoriteIndicators, true).id(tabRoots[1]).opacity(tab == 1 ? 1 : 0).allowsHitTesting(tab == 1).accessibilityHidden(tab != 1)
                PlaylistsView().id(tabRoots[2]).opacity(tab == 2 ? 1 : 0).allowsHitTesting(tab == 2).accessibilityHidden(tab != 2)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            VStack(spacing: 0) {
                if let track = store.current {
                    HStack(spacing: 12) {
                        Button { player = true } label: {
                            HStack(spacing: 12) {
                                TrackArtwork(track: track, size: 42)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(track.title).font(.subheadline.weight(.semibold)).foregroundStyle(.white).lineLimit(1)
                                    Text(track.artist).font(.caption).foregroundStyle(.white.opacity(0.5)).lineLimit(1)
                                }
                                Spacer(minLength: 0)
                            }.contentShape(Rectangle())
                        }.buttonStyle(.plain).accessibilityLabel("Открыть плеер")
                        Button { store.toggle() } label: {
                            Image(systemName: store.playing ? "pause.fill" : "play.fill")
                                .font(.system(size: 21, weight: .semibold)).foregroundStyle(.white).frame(width: 48, height: 48)
                        }.buttonStyle(.plain).accessibilityLabel(store.playing ? "Пауза" : "Воспроизвести")
                        Button { store.next() } label: {
                            Image(systemName: "forward.fill").font(.system(size: 19)).foregroundStyle(.white).frame(width: 44, height: 48)
                        }.buttonStyle(.plain).accessibilityLabel("Следующий трек")
                    }.padding(.horizontal, 12).padding(.vertical, 8)
                    .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 18))
                    .overlay(alignment: .bottom) {
                        MiniPlaybackProgress(progress: store.progress).padding(.horizontal, 16)
                    }
                    .padding(.horizontal, 12).padding(.bottom, 8)
                }
                HStack(spacing: 0) {
                    navigationButton("Музыка", icon: "music.note", selection: 0)
                    navigationButton("Обзор", icon: "sparkles", selection: 1)
                    navigationButton("Плейлисты", icon: "rectangle.stack", selection: 2)
                }.padding(.top, 4)
            }.background(appBackground)
        }.background(appBackground)
        .sheet(isPresented: Binding(get: { vk.verificationPresented && !player }, set: { vk.verificationPresented = $0 })) { VKVerificationView().environmentObject(vk) }
        .sheet(isPresented: $player) { PlayerView() }
        .fileImporter(isPresented: $importer, allowedContentTypes: [.audio], allowsMultipleSelection: true) { result in
            switch result { case .success(let urls): Task { await store.importFiles(urls) }; case .failure(let error): store.error = error.localizedDescription }
        }
        .alert("Не получилось", isPresented: Binding(get: { store.error != nil }, set: { if !$0 { store.error = nil } })) { Button("Понятно") { store.error = nil } } message: { Text(store.error ?? "") }
        .overlay { if store.importing { ProgressView("Добавляем музыку…").padding(24).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20)) } }
    }
    private func navigationButton(_ title: String, icon: String, selection: Int) -> some View {
        Button { tabRoots[selection] &+= 1; tab = selection } label: {
            VStack(spacing: 5) {
                Image(systemName: icon).font(.system(size: 20, weight: .medium))
                Text(title).font(.system(size: 10, weight: .medium))
            }.foregroundStyle(tab == selection ? accent : .white.opacity(0.45))
                .frame(maxWidth: .infinity).frame(height: 52).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(tab == selection ? .isSelected : [])
    }
}
private struct FavoriteIndicatorKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    var showsFavoriteIndicators: Bool {
        get { self[FavoriteIndicatorKey.self] }
        set { self[FavoriteIndicatorKey.self] = newValue }
    }
}
struct TrackRow: View {
    @EnvironmentObject var store: MusicStore
    @Environment(\.showsFavoriteIndicators) private var showsFavoriteIndicators
    let track: Track
    @State private var destination: VKDestination?
    var context: [Track]
    var playlist: Playlist? = nil
    var reorder = false
    var onReorder: ((UUID, CGFloat, UIGestureRecognizer.State) -> Void)?
    init(track: Track, context: [Track], playlist: Playlist? = nil, reorder: Bool = false, onReorder: ((UUID, CGFloat, UIGestureRecognizer.State) -> Void)? = nil) {
        self.track = track; self.context = context; self.playlist = playlist; self.reorder = reorder; self.onReorder = onReorder
    }
    private var favorite: Bool { store.knownTrack(track.id)?.favorite ?? track.favorite }
    var body: some View {
        HStack(spacing: 12) {
            Button { store.play(track, in: context, retryUnavailable: true) } label: {
                HStack(spacing: 12) { TrackArtwork(track: track, size: 52); VStack(alignment: .leading, spacing: 5) { Text(track.title).font(.subheadline.weight(.semibold)).foregroundStyle(store.current?.id == track.id ? accent : .white).lineLimit(1); Text(track.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1) }; Spacer(); Text(timestamp(track.duration)).font(.caption.monospacedDigit()).foregroundStyle(.secondary) }.contentShape(Rectangle())
            }.buttonStyle(.plain).opacity(store.isUnavailable(track) ? 0.5 : 1)
                .accessibilityHint(store.isUnavailable(track) ? "Недоступен. Нажми, чтобы попробовать снова" : "Воспроизвести")
            if (store.downloading.contains(track.id) || store.hls.active.contains(track.id)) { ProgressView().controlSize(.small).accessibilityLabel("Скачивается") }
            else if store.downloadErrors.contains(track.id) { Image(systemName: "exclamationmark.arrow.circlepath").foregroundStyle(.orange).accessibilityLabel("Ошибка загрузки") }
            else if store.isDownloaded(track) { Image(systemName: "arrow.down.circle.fill").font(.caption).foregroundStyle(.secondary).accessibilityLabel("На устройстве") }
            if showsFavoriteIndicators && favorite { Image(systemName: "heart.fill").font(.system(size: 12, weight: .semibold)).foregroundStyle(accent).frame(width: 14).accessibilityLabel("В избранном") }
            TrackMenuButton(menu: actionsMenu, dragID: reorder ? track.id : nil, onReorder: onReorder)
                .frame(width: 36, height: 48).accessibilityLabel("Действия с треком")

        }.sheet(item: $destination) { VKDestinationSheet(destination: $0) }
    }
    private var actionsMenu: UIMenu {
        var actions: [UIMenuElement] = []
        func action(_ title: String, _ symbol: String, destructive: Bool = false, handler: @escaping () -> Void) -> UIAction {
            UIAction(title: title, image: UIImage(systemName: symbol), attributes: destructive ? .destructive : []) { _ in handler() }
        }
        if reorder, let index = context.firstIndex(where: { $0.id == track.id }) {
            if index > 0 { actions.append(action("Выше", "arrow.up") { store.moveFavorite(track.id, to: context[index - 1].id) }) }
            if index + 1 < context.count { actions.append(action("Ниже", "arrow.down") { store.moveFavorite(track.id, to: context[index + 1].id) }) }
        }
        actions.append(action("Микс по треку", "waveform") { store.startWave(from: track) })
        if let album = track.album { actions.append(action("Альбом", "square.stack") { destination = .album(album) }) }
        for artist in track.artists ?? [] { actions.append(action(artist.name, "person") { destination = .artist(artist) }) }
        if !store.isDownloaded(track), !store.downloading.contains(track.id), !store.hls.active.contains(track.id) {
            actions.append(action("Скачать", "arrow.down.circle") { store.download(track) })
        }
        if store.downloadErrors.contains(track.id) { actions.append(action("Повторить загрузку", "arrow.clockwise") { store.download(track) }) }
        actions.append(action(favorite ? "Убрать из избранного" : "В избранное", favorite ? "heart.slash" : "heart") { store.favorite(track) })
        actions.append(UIMenu(title: "В плейлист", image: UIImage(systemName: "text.badge.plus"), children: store.playlists.map { list in action(list.name, "music.note.list") { store.add(track, to: list) } }))
        if let playlist { actions.append(action("Убрать из плейлиста", "minus.circle", destructive: true) { store.remove(track, from: playlist) }) }
        if store.library.tracks.contains(where: { $0.id == track.id }) { actions.append(action("Удалить из приложения", "trash", destructive: true) { store.delete(track) }) }
        return UIMenu(children: actions)
    }

}
struct LibraryView: View {
    @EnvironmentObject var store: MusicStore
    @Binding var importer: Bool
    @State private var favorites = true
    var tracks: [Track] { favorites ? store.library.orderedFavorites : store.library.tracks }
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    Picker("Коллекция", selection: $favorites) { Text("Избранное").tag(true); Text("Все треки").tag(false) }.pickerStyle(.segmented)
                    if tracks.isEmpty {
                        ContentUnavailableView("Нет треков", systemImage: "music.note")
                        Button("Добавить музыку") { importer = true }.buttonStyle(.borderedProminent).foregroundStyle(.black)
                    } else if favorites { FavoriteTrackList(tracks: tracks) }
                    else { LazyVStack(spacing: 16) { ForEach(tracks) { TrackRow(track: $0, context: tracks) } } }
                }.padding(20)
            }.background(appBackground).navigationTitle("Музыка").toolbar {
                NavigationLink { ListeningProfileView(statistics: store.statistics) } label: { Image(systemName: "person.crop.circle") }.accessibilityLabel("Профиль и статистика")
                SearchButton(scope: .local)
                Button { importer = true } label: { Image(systemName: "plus") }
            }
        }
    }
}
struct PlaylistsView: View {
    @EnvironmentObject var store: MusicStore
    @State private var creating = false
    @State private var name = ""
    var body: some View {
        NavigationStack {
            ScrollView {

                LazyVStack(spacing: 16) {
                    ForEach(store.playlists) { playlist in
                        NavigationLink { PlaylistView(id: playlist.id) } label: { HStack(spacing: 16) { Cover(size: 76, symbol: playlist.isFavorites ? "heart.fill" : "music.note.list"); VStack(alignment: .leading, spacing: 7) { Text(playlist.name).font(.headline).foregroundStyle(.white); Text("Треков: \(playlist.tracks.count)").font(.caption).foregroundStyle(.secondary) }; Spacer(); Image(systemName: "chevron.right").foregroundStyle(.secondary) }.padding(12).background(.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 24)) }
                        .contextMenu { if !playlist.isFavorites { Button("Удалить плейлист", role: .destructive) { store.library.playlists.removeAll { $0.id == playlist.id }; store.save() } } }
                    }
                }.padding(20)
            }.background(appBackground).navigationTitle("Плейлисты").toolbar { SearchButton(scope: .local); Button { creating = true } label: { Image(systemName: "plus") } }
            .alert("Новый плейлист", isPresented: $creating) { TextField("Название", text: $name); Button("Создать") { store.createPlaylist(name); name = "" }; Button("Отмена", role: .cancel) { name = "" } }
        }
    }
}
struct PlaylistView: View {
    @EnvironmentObject var store: MusicStore
    let id: UUID
    @State private var selecting = false
    @State private var renaming = false
    @State private var name = ""
    var playlist: Playlist? { store.playlists.first { $0.id == id } }
    var tracks: [Track] { (playlist?.tracks ?? []).compactMap { id in store.library.tracks.first { $0.id == id } } }
    var body: some View {
        ScrollView {
            VStack(spacing: 24) {
                Cover(size: 200, symbol: playlist?.isFavorites == true ? "heart.fill" : "music.note.list").padding(.top, 20)
                Text(playlist?.name ?? "Плейлист").font(.title.bold())
                HStack { Button { if let track = tracks.first { store.play(track, in: tracks) } } label: { Label("Слушать", systemImage: "play.fill") }.buttonStyle(.borderedProminent).foregroundStyle(.black).disabled(tracks.isEmpty); Button { selecting = true } label: { Label("Добавить", systemImage: "plus") }.buttonStyle(.bordered) }

                if playlist?.isFavorites == true { FavoriteTrackList(tracks: tracks) }
                else { LazyVStack(spacing: 16) { ForEach(tracks) { track in TrackRow(track: track, context: tracks, playlist: playlist) } } }
            }.padding(20)
        }.background(appBackground).toolbar { SearchButton(scope: .local); if playlist?.isFavorites == false { Button("Переименовать") { name = playlist?.name ?? ""; renaming = true } } }
        .alert("Название плейлиста", isPresented: $renaming) { TextField("Название", text: $name); Button("Сохранить") { if let index = store.library.playlists.firstIndex(where: { $0.id == id }), !name.trimmingCharacters(in: .whitespaces).isEmpty { store.library.playlists[index].name = name; store.save() } }; Button("Отмена", role: .cancel) {} }
        .sheet(isPresented: $selecting) {
            NavigationStack {
                List(store.library.tracks) { track in Button { if let playlist { store.add(track, to: playlist) } } label: { HStack { Text(track.title).foregroundStyle(.primary); Spacer(); Image(systemName: playlist?.tracks.contains(track.id) == true ? "checkmark.circle.fill" : "plus.circle") } } }
                .overlay { if store.library.tracks.isEmpty { ContentUnavailableView("Нет треков", systemImage: "music.note") } }
                .navigationTitle("Добавить треки").toolbar { Button("Готово") { selecting = false } }
            }
        }
    }
}
struct PlayerView: View {
    @EnvironmentObject var vk: VKClient
    @EnvironmentObject var store: MusicStore
    @Environment(\.dismiss) var dismiss
    @State private var showQueue = false
    @State private var search = false
    @State private var destination: VKDestination?
    @State private var lyricsTrack: Track?
    @State private var showEqualizer = false
    var body: some View {
        GeometryReader { geometry in
            VStack(spacing: 0) {
                HStack {
                    Button { dismiss() } label: { Image(systemName: "chevron.down").frame(width: 48, height: 48) }.accessibilityLabel("Свернуть плеер")
                    Spacer()
                    Button { showEqualizer = true } label: { Image(systemName: "slider.vertical.3").frame(width: 44, height: 48) }.accessibilityLabel("Эквалайзер")
                    Button { search = true } label: { Image(systemName: "magnifyingglass").frame(width: 44, height: 48) }.accessibilityLabel("Поиск")
                    Menu {
                        Button { showEqualizer = true } label: { Label("Эквалайзер", systemImage: "slider.vertical.3") }
                        Button { showQueue = true } label: { Label("Очередь", systemImage: "list.bullet") }
                        if let track = store.current {
                            if store.lyricsAvailableTrackID == track.id { Button { lyricsTrack = track } label: { Label("Текст песни", systemImage: "text.alignleft") } }
                            Button { store.startWave(from: track) } label: { Label("Микс по треку", systemImage: "waveform") }
                            if let album = track.album { Button { destination = .album(album) } label: { Label("Альбом", systemImage: "square.stack") } }
                            ForEach(track.artists ?? []) { artist in Button(artist.name) { destination = .artist(artist) } }
                            if !store.isDownloaded(track) { Button { store.download(track) } label: { Label("Скачать", systemImage: "arrow.down.circle") } }
                        }
                    } label: { Image(systemName: "ellipsis").frame(width: 48, height: 48) }.accessibilityLabel("Действия с треком")
                }.foregroundStyle(.white.opacity(0.7)).buttonStyle(.plain)
                Spacer(minLength: 12)
                if let track = store.current { TrackArtwork(track: track, size: max(100, min(geometry.size.width - 56, geometry.size.height * 0.43))) }
                else { Cover(size: 160) }
                Spacer(minLength: 24)
                if let track = store.current {
                    HStack(spacing: 16) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(track.title).font(.title2.bold()).foregroundStyle(.white).lineLimit(2)
                            Text(track.artist).font(.subheadline).foregroundStyle(.white.opacity(0.5)).lineLimit(1)
                        }
                        Spacer(minLength: 0)
                        Button { store.favorite(track) } label: {
                            Image(systemName: track.favorite ? "heart.fill" : "heart").font(.title3).foregroundStyle(track.favorite ? accent : .white).frame(width: 44, height: 44)
                        }.accessibilityLabel("Избранное")
                    }
                    PlayerProgressView(progress: store.progress, seek: store.seek).padding(.top, 16)
                    if let status = store.waveStatus {
                        Button { store.retryWave() } label: { Label(status, systemImage: "arrow.clockwise").font(.caption).foregroundStyle(.white.opacity(0.65)) }
                            .buttonStyle(.plain).padding(.top, 8).accessibilityHint("Повторить загрузку волны")
                    }
                    HStack(spacing: 0) {
                        Button { store.shuffle.toggle() } label: { Image(systemName: "shuffle").foregroundStyle(store.shuffle ? accent : .white.opacity(0.4)).frame(width: 44, height: 52) }.accessibilityLabel("Перемешать").accessibilityValue(store.shuffle ? "Включено" : "Выключено")
                        Spacer(minLength: 0)
                        Button { store.previous() } label: { Image(systemName: "backward.fill").font(.system(size: 26)).foregroundStyle(.white).frame(width: 48, height: 52) }.accessibilityLabel("Предыдущий трек")
                        Spacer(minLength: 0)
                        Button { store.toggle() } label: {
                            Image(systemName: store.playing ? "pause.fill" : "play.fill").font(.system(size: 28, weight: .semibold)).foregroundStyle(.black)
                                .frame(width: 76, height: 76).background(accent, in: Circle())
                        }.accessibilityLabel(store.playing ? "Пауза" : "Воспроизвести")
                        Spacer(minLength: 0)
                        Button { store.next() } label: { Image(systemName: "forward.fill").font(.system(size: 26)).foregroundStyle(.white).frame(width: 48, height: 52) }.accessibilityLabel("Следующий трек")
                        Spacer(minLength: 0)
                        Button { store.repeatAll.toggle() } label: { Image(systemName: "repeat").foregroundStyle(store.repeatAll ? accent : .white.opacity(0.4)).frame(width: 44, height: 52) }.accessibilityLabel("Повтор").accessibilityValue(store.repeatAll ? "Включено" : "Выключено")
                    }.buttonStyle(.plain).padding(.top, 24)
                    if store.lyricsAvailableTrackID == track.id {
                        Button { lyricsTrack = track } label: {
                            Image(systemName: "quote.bubble").font(.system(size: 20, weight: .medium))
                                .foregroundStyle(.white.opacity(0.65)).frame(width: 44, height: 32)
                        }.buttonStyle(.plain).frame(maxWidth: .infinity).padding(.top, 12).accessibilityLabel("Текст песни")
                    }
                }
                Spacer(minLength: 24)
            }.padding(.horizontal, 24).padding(.bottom, 20)
                .frame(maxWidth: .infinity, maxHeight: .infinity).background(appBackground)
        }
        .sheet(isPresented: Binding(get: { vk.verificationPresented && !showEqualizer && lyricsTrack == nil && destination == nil && !search && !showQueue }, set: { vk.verificationPresented = $0 })) { VKVerificationView().environmentObject(vk) }
        .sheet(isPresented: $showEqualizer) { EqualizerView(settings: store.equalizer) }
        .sheet(item: $lyricsTrack) { LyricsView(track: $0) }
        .sheet(item: $destination) { VKDestinationSheet(destination: $0) }
        .sheet(isPresented: $search) { SearchSheet() }
        .sheet(isPresented: $showQueue) {
            NavigationStack { let tracks = store.queue.compactMap { store.knownTrack($0) }; List { ForEach(tracks) { track in TrackRow(track: track, context: tracks) } }.navigationTitle(store.waveTitle ?? "Очередь").toolbar { SearchButton(); Button("Готово") { showQueue = false } } }
        }
    }
}
