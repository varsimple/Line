import Foundation

@MainActor final class FakeMusic: VKLibraryService {
    var userID = "42"
    var copies: [String: String] = [:]
    var additions = 0
    var deletions: [String] = []
    var fail = false
    var snapshot: [Track] = []
    func myMusicSnapshot() async throws -> [Track] { snapshot }
    func findInMyMusic(_ id: String) async throws -> String? { copies[id] }
    func addToMyMusic(_ id: String) async throws -> String {
        try await Task.sleep(nanoseconds: 10_000_000)
        if fail { throw URLError(.notConnectedToInternet) }
        additions += 1
        let copy = userID + "_" + String(additions)
        copies[id] = copy
        return copy
    }
    func deleteFromMyMusic(_ id: String) async throws {
        try await Task.sleep(nanoseconds: 10_000_000)
        if fail { throw URLError(.notConnectedToInternet) }
        deletions.append(id); copies = copies.filter { $0.value != id }
    }
}
@main struct Checks {
    @MainActor static func wait(_ sync: VKLibrarySync) async {
        for _ in 0..<1000 {
            if !sync.working && !sync.cleaning { return }
            try? await Task.sleep(nanoseconds: 2_000_000)
        }
        fatalError("worker did not finish")
    }
    @MainActor static func main() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let service = FakeMusic(), sync = VKLibrarySync(directory: root)
        var track = Track(title: "Song", artist: "Artist", filename: "", duration: 100, vkID: "-10_20")
        sync.setFavorite(track, value: true, client: service)
        try await Task.sleep(nanoseconds: 2_000_000)
        sync.setFavorite(track, value: false, client: service)
        await wait(sync)
        precondition(sync.pending == 0 && service.additions == 1 && service.deletions == ["42_1"], "rapid unlike must delete the returned own copy")
        service.fail = true
        sync.setFavorite(track, value: true, client: service); await wait(sync)
        precondition(sync.pending == 1 && sync.message != nil)
        let restored = VKLibrarySync(directory: root)
        service.fail = false; restored.resume(service); await wait(restored)
        precondition(restored.pending == 0 && service.additions == 2, "pending likes must survive relaunch")
        restored.setFavorite(track, value: true, client: service); await wait(restored)
        precondition(service.additions == 2, "confirmed likes must not be added twice")
        service.userID = "99"; restored.resume(service)
        precondition(restored.pending == 0, "queues must be isolated by account")
        service.snapshot = (1...3).map { Track(title: "Song", artist: "Artist", filename: "", duration: 100, vkID: "99_\($0)") }
        await restored.loadPreview(service)
        precondition(service.deletions.count == 1 && restored.preview.count == 3, "preview must not delete")
        restored.cleanVK(service); await wait(restored)
        precondition(restored.cleaned == 3 && restored.preview.isEmpty)
        service.snapshot = (4...8).map { Track(title: "Song", artist: "Artist", filename: "", duration: 100, vkID: "99_\($0)") }
        await restored.loadPreview(service); restored.cleanVK(service)
        try await Task.sleep(nanoseconds: 15_000_000); restored.stopCleanup(); await wait(restored)
        precondition(restored.cleaned < 5 && !restored.preview.isEmpty, "stop must retain unfinished tracks")
        track.favorite = true
        print("VK library sync checks passed: coalescing, own copy IDs, persistence, retry, account isolation, preview, cleanup and cancellation")
    }
}
