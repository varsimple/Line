import SwiftUI

@MainActor protocol VKLibraryService: AnyObject {
    var userID: String { get }
    func myMusicSnapshot() async throws -> [Track]
    func findInMyMusic(_ id: String) async throws -> String?
    func addToMyMusic(_ id: String) async throws -> String
    func deleteFromMyMusic(_ id: String) async throws
}

// Stored per account; desired state survives relaunch and coalesces rapid heart taps.
struct VKFavoriteJob: Codable, Equatable {
    var audioID: String
    var liked: Bool
    var revision = UUID()
}
struct VKFavoriteState: Codable {
    var jobs: [String: VKFavoriteJob] = [:]
    var copies: [String: String] = [:]
}

@MainActor final class VKLibrarySync: ObservableObject {
    @Published private(set) var pending = 0
    @Published private(set) var working = false
    @Published private(set) var message: String?
    @Published private(set) var cleaning = false
    @Published private(set) var cleaned = 0
    @Published private(set) var cleanupTotal = 0
    @Published private(set) var preview: [Track] = []
    @Published private(set) var loadingPreview = false
    @Published private(set) var previewLoaded = false
    private var state = VKFavoriteState()
    private var account = ""
    private var worker: Task<Void, Never>?
    private var cleanupResumeRequested = false
    private var cleanupTask: Task<Void, Never>?
    private var retry: Task<Void, Never>?
    private let directory: URL
    init(directory: URL = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]) { self.directory = directory }
    private var file: URL { directory.appendingPathComponent("vk-favorites-\(account).json") }
    private func persist() {
        pending = state.jobs.count
        do { try JSONEncoder().encode(state).write(to: file, options: .atomic) }
        catch { message = "Не удалось сохранить очередь синхронизации: \(error.localizedDescription)" }
    }
    private func select(_ client: any VKLibraryService) -> Bool {
        guard !client.userID.isEmpty else { message = "Войди в ВК, чтобы синхронизировать сердечки"; return false }
        if account != client.userID {
            worker?.cancel(); retry?.cancel(); cleanupTask?.cancel()
            worker = nil; working = false; cleanupResumeRequested = false; cleaning = false; preview = []; previewLoaded = false
            account = client.userID
            state = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(VKFavoriteState.self, from: $0) } ?? VKFavoriteState()
            pending = state.jobs.count
        }
        return true
    }
    func setFavorite(_ track: Track, value: Bool, client: any VKLibraryService) {
        guard let id = track.vkID, select(client) else { return }
        guard !cleaning else { message = "Дождись завершения очистки ВК или останови её"; return }
        state.jobs[id] = VKFavoriteJob(audioID: id, liked: value)
        persist(); resume(client)
    }
    func resume(_ client: any VKLibraryService) {
        guard select(client), worker == nil, !cleaning else { return }
        if cleanupResumeRequested { cleanupResumeRequested = false; cleanVK(client, continuing: true); return }
        guard !state.jobs.isEmpty else { return }
        retry?.cancel(); message = nil; working = true
        let owner = account
        worker = Task {
            defer { if account == owner { worker = nil; working = false } }
            var failed = Set<String>()
            while let job = state.jobs.values.filter({ !failed.contains($0.audioID) }).sorted(by: { $0.audioID < $1.audioID }).first {
                do {
                    try Task.checkCancellation()
                    guard client.userID == owner else { return }
                    if job.liked {
                        if state.copies[job.audioID] == nil {
                            let copy = try await client.addToMyMusic(job.audioID)
                            guard account == owner else { return }
                            state.copies[job.audioID] = copy
                        }
                    } else {
                        let copy: String?
                        if let saved = state.copies[job.audioID] { copy = saved }
                        else { copy = try await client.findInMyMusic(job.audioID) }
                        if let copy {
                            try await client.deleteFromMyMusic(copy)
                            guard account == owner else { return }
                            state.copies[job.audioID] = nil
                        }
                    }
                    if state.jobs[job.audioID]?.revision == job.revision { state.jobs[job.audioID] = nil }
                    persist()
                } catch is CancellationError { return }
                catch {
                    if let failure = error as? VKFailure, case .verificationRequired = failure {
                        message = failure.localizedDescription; return
                    }
                    if let failure = error as? VKRequestFailure, [6,9].contains(failure.code) {
                        message = "ВК ограничил запросы. Любимые треки сохранены, продолжим через минуту."
                        retry = Task { try? await Task.sleep(nanoseconds: 60_000_000_000); guard !Task.isCancelled else { return }; resume(client) }
                        return
                    }
                    message = "Сердечки сохранены в Line. ВК: \(error.localizedDescription). Повторим позже."
                    failed.insert(job.audioID)
                }
            }
            if !state.jobs.isEmpty {
                retry = Task { try? await Task.sleep(nanoseconds: 60_000_000_000); guard !Task.isCancelled else { return }; resume(client) }
            }
        }
    }
    func syncExisting(_ tracks: [Track], client: any VKLibraryService) {
        guard select(client), !cleaning else { return }
        for track in tracks where track.favorite {
            if let id = track.vkID, state.copies[id] == nil { state.jobs[id] = VKFavoriteJob(audioID: id, liked: true) }
        }
        persist(); resume(client)
    }
    func loadPreview(_ client: any VKLibraryService) async {
        guard select(client), !cleaning, !loadingPreview else { return }
        let owner = account
        loadingPreview = true; previewLoaded = false; message = nil; preview = []
        defer { if account == owner { loadingPreview = false } }
        do {
            let tracks = try await client.myMusicSnapshot()
            guard client.userID == owner, account == owner else { return }
            preview = tracks; previewLoaded = true
        } catch { message = error.localizedDescription }
    }
    func cleanVK(_ client: any VKLibraryService, continuing: Bool = false) {
        guard select(client), !cleaning, worker == nil, !preview.isEmpty else { return }
        let snapshot = preview, owner = account
        if !continuing { cleaned = 0; cleanupTotal = snapshot.count }
        cleanupResumeRequested = false; cleaning = true; message = nil
        cleanupTask = Task {
            defer { if account == owner { cleaning = false } }
            for track in snapshot {
                do {
                    try Task.checkCancellation()
                    guard client.userID == owner, account == owner else { return }
                    guard let id = track.vkID else { continue }
                    try await client.deleteFromMyMusic(id)
                    guard client.userID == owner, account == owner else { return }
                    cleaned += 1
                    preview.removeAll { $0.vkID == id }
                    state.copies = state.copies.filter { $0.value != id }
                    // Do not immediately restore the music being cleared.
                    state.jobs = state.jobs.filter { $0.key != id && !($0.value.liked) }
                    persist()
                } catch is CancellationError { return }
                catch {
                    if let failure = error as? VKFailure, case .verificationRequired = failure { cleanupResumeRequested = true }
                    message = "Очистка остановлена: \(error.localizedDescription). Удалено \(cleaned) из \(cleanupTotal)."; return }
            }
            message = "Музыка ВК очищена. История рекомендаций ВК при этом не сбрасывается."
        }
    }
    func stopCleanup() { cleanupResumeRequested = false; cleanupTask?.cancel() }
}
