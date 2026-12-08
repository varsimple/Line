import SwiftUI

@MainActor final class ChartCache: ObservableObject {
    @Published private(set) var page = VKPage()
    @Published private(set) var loading = false
    @Published private(set) var moreLoading = false
    @Published private(set) var error: String?
    private var owner = ""
    private var updated = Date.distantPast
    private var generation = UUID()
    private var seen: Set<String> = []
    private let writer = DispatchQueue(label: "Line.chart", qos: .utility)
    private var url: URL { FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("chart.json") }
    func load(_ client: VKClient, store: MusicStore, force: Bool = false) async {
        guard !client.userID.isEmpty else { return }
        if owner != client.userID {
            owner = client.userID; updated = .distantPast; page = VKPage(); loading = false; generation = UUID(); seen = []
            if let data = try? Data(contentsOf: url), let saved = try? JSONDecoder().decode(ChartSnapshot.self, from: data), saved.owner == owner {
                page = saved.page; page.tracks = store.register(page.tracks); updated = saved.updated
            }
        }
        guard !loading, force || Date().timeIntervalSince(updated) >= 15 * 60 else { return }
        let token = UUID(); generation = token; loading = true; error = nil
        defer { if token == generation { loading = false } }
        do {
            var incoming = try await client.chart()
            try Task.checkCancellation(); guard token == generation else { return }
            incoming.tracks = store.register(incoming.tracks)
            if !ChartSnapshot.matches(page, incoming) { withAnimation(.easeInOut(duration: 0.25)) { page = incoming } }
            updated = Date(); seen = []; persist()
        } catch { if token == generation, !Task.isCancelled { self.error = error.localizedDescription } }
    }
    func more(_ client: VKClient, store: MusicStore) async {
        guard !loading, !moreLoading, let cursor = page.continuation, !seen.contains(cursor.key) else { return }
        let token = generation; moreLoading = true; error = nil
        defer { if token == generation { moreLoading = false } }
        do {
            var incoming = try await client.continuePage(cursor)
            try Task.checkCancellation(); guard token == generation else { return }
            incoming.tracks = store.register(incoming.tracks); seen.insert(cursor.key)
            page.append(incoming)
            if let next = page.continuation, seen.contains(next.key) { page.continuation = nil }
            persist()
        } catch { if token == generation, !Task.isCancelled { self.error = error.localizedDescription } }
    }
    private func persist() {
        let snapshot = ChartSnapshot(owner: owner, updated: updated, page: ChartSnapshot.sanitized(page)), destination = url
        writer.async { if let data = try? JSONEncoder().encode(snapshot) { try? data.write(to: destination, options: .atomic) } }
    }
}
struct ChartView: View {
    @EnvironmentObject private var client: VKClient
    @EnvironmentObject private var store: MusicStore
    var body: some View { ChartContent(cache: client.chartCache) }
}
private struct ChartContent: View {
    @ObservedObject var cache: ChartCache
    @EnvironmentObject private var client: VKClient
    @EnvironmentObject private var store: MusicStore
    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 20) {
                if cache.loading && cache.page.tracks.isEmpty { ContentSkeleton(kind: .tracks) }
                if let error = cache.error {
                    Text(error).font(.footnote).foregroundStyle(.secondary)
                    Button("Повторить") { Task { await cache.load(client, store: store, force: true) } }
                }
                VKCatalogContent(page: cache.page, ranked: true)
                PaginationFooter(continuation: cache.page.continuation, loading: cache.moreLoading, error: nil, kind: .tracks) { await cache.more(client, store: store) }
            }.padding(20)
        }.background(appBackground).navigationTitle("Чарт ВК").navigationBarTitleDisplayMode(.inline).toolbar { SearchButton() }
            .task { await cache.load(client, store: store) }
            .refreshable { await cache.load(client, store: store, force: true) }
    }
}
