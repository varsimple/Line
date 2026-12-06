import SwiftUI

enum SearchScope: String, CaseIterable, Identifiable {
    case vk, local
    var id: String { rawValue }
    var title: String { self == .vk ? "ВК" : "На устройстве" }
}
struct SearchButton: View {
    var scope: SearchScope = .vk
    var body: some View {
        NavigationLink { SearchView(initialScope: scope) } label: { Image(systemName: "magnifyingglass") }
            .accessibilityLabel("Поиск")
    }
}
@MainActor final class SearchState: ObservableObject {
    @Published private(set) var page = VKPage()
    @Published private(set) var loading = false
    @Published private(set) var loadingMore = false
    @Published private(set) var error: String?
    @Published private(set) var moreError: String?
    @Published private(set) var submitted = ""
    private var request: Task<Void, Never>?
    private var generation = UUID()
    private var seen: Set<String> = []
    func cancel() {
        request?.cancel(); request = nil; generation = UUID(); loading = false; loadingMore = false
    }
    func clear() {
        cancel(); submitted = ""; page = VKPage(); error = nil; moreError = nil; seen = []
    }
    func search(_ query: String, client: VKClient, store: MusicStore) {
        cancel()
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        submitted = query; page = VKPage(); error = nil; moreError = nil; seen = []
        guard !query.isEmpty else { return }
        let token = generation; loading = true
        request = Task {
            defer { if generation == token { loading = false } }
            do {
                var result = try await client.search(query)
                guard !Task.isCancelled, generation == token else { return }
                result.tracks = store.register(result.tracks); page = result
            } catch { if !Task.isCancelled, generation == token { self.error = error.localizedDescription } }
        }
    }
    func more(client: VKClient, store: MusicStore) async {
        guard !loading, !loadingMore, let cursor = page.continuation else { return }
        guard !seen.contains(cursor.key) else { page.continuation = nil; return }
        let token = generation; loadingMore = true; moreError = nil
        defer { if generation == token { loadingMore = false } }
        do {
            var result = try await client.continuePage(cursor)
            guard !Task.isCancelled, generation == token else { return }
            result.tracks = store.register(result.tracks)
            seen.insert(cursor.key); page.append(result)
            if let cursor = page.continuation, seen.contains(cursor.key) { page.continuation = nil }
        } catch { if !Task.isCancelled, generation == token { moreError = error.localizedDescription } }
    }
}
struct SearchView: View {
    @EnvironmentObject private var vk: VKClient
    @EnvironmentObject private var store: MusicStore
    @StateObject private var results = SearchState()
    @State private var scope: SearchScope
    @State private var query = ""
    @State private var category = 0
    @State private var login = false
    @State private var focusedOnce = false
    @FocusState private var focused: Bool
    init(initialScope: SearchScope = .vk) { _scope = State(initialValue: initialScope) }
    private var localTracks: [Track] {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return [] }
        return store.library.tracks.filter { "\($0.title) \($0.artist) \($0.album?.title ?? "")".localizedCaseInsensitiveContains(query) }
    }
    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 22) {
                HStack(spacing: 12) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("Трек, исполнитель или альбом", text: $query)
                        .focused($focused).submitLabel(.search).autocorrectionDisabled().textInputAutocapitalization(.never)
                        .onSubmit { submit() }
                    if !query.isEmpty {
                        Button { query = ""; results.cancel(); focused = true } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }.accessibilityLabel("Очистить поиск")
                    }
                }.padding(15).background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 16))
                Picker("Источник", selection: $scope) { ForEach(SearchScope.allCases) { Text($0.title).tag($0) } }.pickerStyle(.segmented)
                if scope == .local {
                    if !query.isEmpty && localTracks.isEmpty { ContentUnavailableView("Ничего не найдено", systemImage: "magnifyingglass") }
                    LazyVStack(spacing: 16) { ForEach(localTracks) { TrackRow(track: $0, context: localTracks) } }
                } else if !vk.connected {
                    Button("Подключить ВК") { focused = false; login = true }.buttonStyle(.borderedProminent).foregroundStyle(.black).frame(maxWidth: .infinity)
                } else if !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !results.submitted.isEmpty {
                    Picker("Результаты", selection: $category) { Text("Треки").tag(0); Text("Артисты").tag(1); Text("Альбомы").tag(2) }.pickerStyle(.segmented)
                    if results.loading { ProgressView().frame(maxWidth: .infinity).padding(24) }
                    if let error = results.error {
                        VStack(spacing: 12) { Text(error).font(.subheadline).foregroundStyle(.secondary); Button("Повторить") { submit() } }.frame(maxWidth: .infinity)
                    }
                    if category == 0 {
                        LazyVStack(spacing: 16) { ForEach(results.page.tracks) { TrackRow(track: $0, context: results.page.tracks) } }
                        if !results.loading && results.error == nil && results.page.tracks.isEmpty { ContentUnavailableView("Ничего не найдено", systemImage: "magnifyingglass") }
                    } else if category == 1 { VKArtistList(artists: results.page.artists) }
                    else { VKAlbumGrid(albums: results.page.albums) }
                    PaginationFooter(continuation: results.page.continuation, loading: results.loadingMore, error: results.moreError) { await results.more(client: vk, store: store) }
                }
            }.padding(20)
        }.scrollDismissesKeyboard(.interactively).background(appBackground).navigationTitle("Поиск").navigationBarTitleDisplayMode(.inline)
            .onAppear { if !focusedOnce { focusedOnce = true; focused = true } }
            .onDisappear { results.cancel() }
            .onChange(of: scope) { _, _ in results.cancel(); if !query.isEmpty { submit() } }
            .onChange(of: query) { _, value in if value.trimmingCharacters(in: .whitespacesAndNewlines) != results.submitted { results.clear() } }
            .onChange(of: vk.connected) { _, connected in if connected && scope == .vk && !query.isEmpty { submit() } }
            .sheet(isPresented: $login) { VKLoginView() }
    }
    private func submit() {
        focused = false; category = 0
        if scope == .vk { results.search(query, client: vk, store: store) } else { results.cancel() }
    }
}
struct SearchSheet: View {
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack { SearchView().toolbar { ToolbarItem(placement: .topBarLeading) { Button("Закрыть") { dismiss() } } } }
    }
}
