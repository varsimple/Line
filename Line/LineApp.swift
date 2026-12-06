import SwiftUI
import AVFoundation
import MediaPlayer
import UniformTypeIdentifiers

@MainActor final class MusicStore: ObservableObject {
    @Published var library = Library()
    @Published var current: Track?
    @Published var playing = false
    @Published var position = 0.0
    @Published var duration = 0.0
    @Published var shuffle = false
    @Published var repeatAll = false
    @Published var error: String?
    @Published var importing = false
    @Published var queue: [UUID] = []
    @Published var catalogTracks: [Track] = []
    @Published var resolvingTrackID: UUID?
    @Published var waveTitle: String?
    @Published var startingWave = false
    let hls = HLSDownloads.shared
    var vk: VKClient?
    var waveSeed: String?
    var waveGeneration = UUID()
    var loadingWave = false
    var playbackTask: Task<Void, Never>?
    var waveTask: Task<Void, Never>?
    var advancePending = false
    var wavePausedForError = false
    var allTracks: [Track] { library.tracks + catalogTracks.filter { remote in !library.tracks.contains { $0.id == remote.id } } }
    func knownTrack(_ id: UUID) -> Track? { allTracks.first { $0.id == id } }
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
    private var endObserver: NSObjectProtocol?
    private var interruptionObserver: NSObjectProtocol?
    private var routeObserver: NSObjectProtocol?
    private var root: URL { FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0] }
    private var indexURL: URL { root.appendingPathComponent("library.json") }
    init() {
        if let data = try? Data(contentsOf: indexURL), let saved = try? JSONDecoder().decode(Library.self, from: data) { library = saved }
        do { try AVAudioSession.sharedInstance().setCategory(.playback, mode: .default) } catch { self.error = error.localizedDescription }
        observer = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.5, preferredTimescale: 600), queue: .main) { [weak self] time in
            Task { @MainActor in
                guard let self else { return }
                self.position = time.seconds.isFinite ? time.seconds : 0
                if self.waveTitle != nil, self.duration - self.position < 18 { self.fillWave() }
            }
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
    func play(_ track: Track, in tracks: [Track]? = nil) {
        if let tracks {
            waveGeneration = UUID(); waveTitle = nil; waveTask?.cancel(); startingWave = false
            queue = register(tracks).map(\.id)
        }
        let canonical = register([track])[0]
        if !queue.contains(canonical.id) { queue = [canonical.id] }
        playbackTask?.cancel(); resolvingTrackID = canonical.id
        playbackTask = Task { [self] in
            defer { if resolvingTrackID == canonical.id { resolvingTrackID = nil } }
            do {
                var ready = knownTrack(canonical.id) ?? canonical
                if localURL(ready) == nil, ready.vkID != nil {
                    guard let vk else { throw VKFailure.login }
                    ready = try await vk.resolved(ready)
                    ready = register([ready])[0]
                }
                try Task.checkCancellation()
                guard let url = localURL(ready) ?? ready.sourceURL else { throw VKFailure.unavailable("Файл трека недоступен") }
                current = ready; position = 0; duration = ready.duration
                let item = AVPlayerItem(url: url)
                self.itemObservation = item.observe(\.status, options: [.new]) { [weak self] item, _ in
                    guard item.status == .failed else { return }
                    Task { @MainActor in
                        guard let self, self.player.currentItem === item else { return }
                        self.pause(); self.error = "Не удалось воспроизвести трек. Попробуй открыть его ещё раз."
                    }
                }
                player.replaceCurrentItem(with: item); resume()
            } catch is CancellationError {} catch {
                if !Task.isCancelled { self.error = error.localizedDescription }
            }
        }
    }
    func resume() {
        guard current != nil else { return }
        do { try AVAudioSession.sharedInstance().setActive(true); player.play(); playing = true; updateNowPlaying() }
        catch { self.error = error.localizedDescription }
    }
    func pause() { player.pause(); playing = false; updateNowPlaying() }
    func toggle() { playing ? pause() : resume() }
    func seek(_ seconds: Double) { position = seconds; player.seek(to: CMTime(seconds: seconds, preferredTimescale: 600)); updateNowPlaying() }
    func next(automatic: Bool = false) {
        if !automatic { wavePausedForError = false }
        guard let current, !queue.isEmpty else { return }
        let index = queue.firstIndex(of: current.id) ?? 0
        if shuffle, let id = queue.filter({ $0 != current.id }).randomElement(), let track = allTracks.first(where: { $0.id == id }) { play(track); return }
        if index + 1 < queue.count, let track = allTracks.first(where: { $0.id == queue[index + 1] }) { play(track) }
        else if repeatAll, let track = allTracks.first(where: { $0.id == queue[0] }) { play(track) }
        else if waveTitle != nil { advancePending = true; fillWave() }
        else { pause(); if !automatic { seek(0) } }
    }
    func previous() {
        if position > 3 { seek(0); return }
        guard let current, let index = queue.firstIndex(of: current.id), index > 0, let track = allTracks.first(where: { $0.id == queue[index - 1] }) else { seek(0); return }
        play(track)
    }
    func favorite(_ track: Track) {
        setFavorite(track, value: !(knownTrack(track.id)?.favorite ?? track.favorite))
    }
    func setFavorite(_ track: Track, value: Bool) {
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
        guard downloads.count + hls.active.count < 2, !pendingDownloads.isEmpty else { return }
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
                self.error = "Не удалось скачать «\(track.title)»: \(error.localizedDescription)"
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
    func delete(_ track: Track) {
        pendingDownloads.removeAll { $0 == track.id }; downloading.remove(track.id)
        downloads[track.id]?.cancel(); hls.cancel(track.id); downloadErrors.remove(track.id)
        if let path = track.localAssetPath { try? FileManager.default.removeItem(at: URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(path)) }
        if let artwork = track.artworkFilename { try? FileManager.default.removeItem(at: root.appendingPathComponent(artwork)) }
        if current?.id == track.id { pause(); player.replaceCurrentItem(with: nil); current = nil }
        library.tracks.removeAll { $0.id == track.id }; queue.removeAll { $0 == track.id }
        for index in library.playlists.indices { library.playlists[index].tracks.removeAll { $0 == track.id } }
        if !track.filename.isEmpty { try? FileManager.default.removeItem(at: root.appendingPathComponent(track.filename)) }; save()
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
    var body: some Scene { WindowGroup { RootView().environmentObject(store).environmentObject(vk).task {
        store.connect(vk)
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("--verify-vk") { await VKIntegrationChecks.run(vk) }
        #endif
    }.preferredColorScheme(.dark).tint(accent) } }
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
    @EnvironmentObject var store: MusicStore
    @State private var tab = 0
    @State private var importer = false
    @State private var player = false
    var body: some View {
        VStack(spacing: 0) {
            Group {
                if tab == 0 { LibraryView(importer: $importer) }
                else if tab == 1 { DiscoverView() }
                else { PlaylistsView() }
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
                        GeometryReader { proxy in
                            Capsule().fill(accent).frame(width: proxy.size.width * min(max(store.position / max(store.duration, 1), 0), 1), height: 2)
                        }.frame(height: 2).padding(.horizontal, 16)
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
        .sheet(isPresented: $player) { PlayerView() }
        .fileImporter(isPresented: $importer, allowedContentTypes: [.audio], allowsMultipleSelection: true) { result in
            switch result { case .success(let urls): Task { await store.importFiles(urls) }; case .failure(let error): store.error = error.localizedDescription }
        }
        .alert("Не получилось", isPresented: Binding(get: { store.error != nil }, set: { if !$0 { store.error = nil } })) { Button("Понятно") { store.error = nil } } message: { Text(store.error ?? "") }
        .overlay { if store.importing { ProgressView("Добавляем музыку…").padding(24).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20)) } }
    }
    private func navigationButton(_ title: String, icon: String, selection: Int) -> some View {
        Button { tab = selection } label: {
            VStack(spacing: 5) {
                Image(systemName: icon).font(.system(size: 20, weight: .medium))
                Text(title).font(.system(size: 10, weight: .medium))
            }.foregroundStyle(tab == selection ? accent : .white.opacity(0.45))
                .frame(maxWidth: .infinity).frame(height: 52).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(tab == selection ? .isSelected : [])
    }
}
struct TrackRow: View {
    @EnvironmentObject var store: MusicStore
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
            Button { store.play(track, in: context) } label: {
                HStack(spacing: 12) { TrackArtwork(track: track, size: 52); VStack(alignment: .leading, spacing: 5) { Text(track.title).font(.subheadline.weight(.semibold)).foregroundStyle(store.current?.id == track.id ? accent : .white).lineLimit(1); Text(track.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1) }; Spacer(); Text(timestamp(track.duration)).font(.caption.monospacedDigit()).foregroundStyle(.secondary) }.contentShape(Rectangle())
            }.buttonStyle(.plain)
            if (store.downloading.contains(track.id) || store.hls.active.contains(track.id)) { ProgressView().controlSize(.small).accessibilityLabel("Скачивается") }
            else if store.downloadErrors.contains(track.id) { Image(systemName: "exclamationmark.arrow.circlepath").foregroundStyle(.orange).accessibilityLabel("Ошибка загрузки") }
            else if store.isDownloaded(track) { Image(systemName: "arrow.down.circle.fill").font(.caption).foregroundStyle(.secondary).accessibilityLabel("На устройстве") }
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
        actions.append(action("Похожие", "sparkles") { store.startWave(from: track) })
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
    @EnvironmentObject var store: MusicStore
    @Environment(\.dismiss) var dismiss
    @State private var showQueue = false
    @State private var search = false
    @State private var destination: VKDestination?
    var body: some View {
        GeometryReader { geometry in
            VStack(spacing: 0) {
                HStack {
                    Button { dismiss() } label: { Image(systemName: "chevron.down").frame(width: 48, height: 48) }.accessibilityLabel("Свернуть плеер")
                    Spacer()
                    Button { search = true } label: { Image(systemName: "magnifyingglass").frame(width: 44, height: 48) }.accessibilityLabel("Поиск")
                    Menu {
                        Button { showQueue = true } label: { Label("Очередь", systemImage: "list.bullet") }
                        if let track = store.current {
                            Button { store.startWave(from: track) } label: { Label("Похожие", systemImage: "sparkles") }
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
                    PlaybackSeekBar(position: store.position, duration: store.duration, seek: store.seek).padding(.top, 16)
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
                }
                Spacer(minLength: 24)
            }.padding(.horizontal, 24).padding(.bottom, 20)
                .frame(maxWidth: .infinity, maxHeight: .infinity).background(appBackground)
        }
        .sheet(item: $destination) { VKDestinationSheet(destination: $0) }
        .sheet(isPresented: $search) { SearchSheet() }
        .sheet(isPresented: $showQueue) {
            NavigationStack { List { ForEach(store.queue, id: \.self) { id in if let track = store.knownTrack(id) { TrackRow(track: track, context: store.queue.compactMap { store.knownTrack($0) }) } } }.navigationTitle(store.waveTitle ?? "Очередь").toolbar { SearchButton(); Button("Готово") { showQueue = false } } }
        }
    }
}
