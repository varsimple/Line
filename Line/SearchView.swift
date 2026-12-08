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
enum SearchKind { case all, albums, playlists, genre }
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
    func search(_ query: String, client: VKClient, store: MusicStore, kind: SearchKind = .all, genres: [String] = []) {
        cancel()
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        submitted = query; page = VKPage(); error = nil; moreError = nil; seen = []
        guard !query.isEmpty else { return }
        let token = generation; loading = true
        request = Task {
            defer { if generation == token { loading = false } }
            do {
                var result: VKPage
                switch kind {
                case .all: result = try await client.search(query)
                case .albums: result = try await genres.isEmpty ? client.searchAlbums(query) : client.genreCollections(genres, albums: true)
                case .playlists: result = try await genres.isEmpty ? client.searchPlaylists(query) : client.genreCollections(genres, albums: false)
                case .genre: result = try await client.genrePages(genres.isEmpty ? [query] : genres)
                }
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
    @State private var selectedGenres: [String] = []
    @State private var choosingGenres = false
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
                    TextField("Трек, артист, жанр или плейлист", text: $query)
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
                } else {
                    Button { focused = false; choosingGenres = true } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "slider.horizontal.3")
                            VStack(alignment: .leading, spacing: 4) { Text("Треки по жанрам"); if !selectedGenres.isEmpty { Text(selectedGenres.joined(separator: ", ")).font(.caption).lineLimit(2) } }
                            Spacer(minLength: 8)
                            if !selectedGenres.isEmpty { Text(String(selectedGenres.count)).font(.caption.bold()).padding(6).background(accent.opacity(0.15), in: Circle()) }
                            Image(systemName: "chevron.down").font(.caption)
                        }.font(.subheadline.weight(.medium)).padding(14).background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 16))
                    }.buttonStyle(.plain).foregroundStyle(selectedGenres.isEmpty ? .white : accent)
                    if !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !results.submitted.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(Array(["Треки", "Артисты", "Альбомы", "Плейлисты"].enumerated()), id: \.offset) { index, title in
                                Button { category = index } label: { Text(title).font(.subheadline.weight(.medium)).padding(.horizontal, 13).padding(.vertical, 9).background(category == index ? accent : .white.opacity(0.07), in: Capsule()).foregroundStyle(category == index ? .black : .white) }.buttonStyle(.plain)
                            }
                        }
                    }
                    if category == 0 && selectedGenres.isEmpty && !results.submitted.isEmpty { Label("По популярности ВК", systemImage: "chart.line.downtrend.xyaxis").font(.caption).foregroundStyle(.secondary) }
                    if category == 0 && !selectedGenres.isEmpty { Label("Подборки ВК · порядок автора" + (results.page.sourceDescription.map { " · " + $0 } ?? ""), systemImage: "music.note.list").font(.caption).foregroundStyle(.secondary).lineLimit(2) }
                    if results.loading { ContentSkeleton(kind: category == 1 ? .artists : category >= 2 ? .albums : .tracks).transition(.opacity) }
                    if let error = results.error {
                        VStack(spacing: 12) { Text(error).font(.subheadline).foregroundStyle(.secondary); Button("Повторить") { submit(resetCategory: false) } }.frame(maxWidth: .infinity)
                    }
                    if category == 0 {
                        LazyVStack(spacing: 16) { ForEach(results.page.tracks) { TrackRow(track: $0, context: results.page.tracks) } }
                        if !results.loading && results.error == nil && results.page.tracks.isEmpty { ContentUnavailableView("Ничего не найдено", systemImage: "magnifyingglass") }
                    } else if category == 1 { VKArtistList(artists: results.page.artists) }
                    else {
                        VKAlbumGrid(albums: results.page.albums.filter { category == 2 ? $0.isAlbum == true : $0.isAlbum == false })
                        if !results.loading && results.error == nil && results.page.albums.isEmpty { ContentUnavailableView(category == 3 ? "Плейлисты не найдены" : "Альбомы не найдены", systemImage: "music.note.list") }
                    }
                    PaginationFooter(continuation: results.page.continuation, loading: results.loadingMore, error: results.moreError, kind: category == 1 ? .artists : category >= 2 ? .albums : .tracks) { await results.more(client: vk, store: store) }
                }
                }
            }.padding(20)
        }.scrollDismissesKeyboard(.interactively).background(appBackground).navigationTitle("Поиск").navigationBarTitleDisplayMode(.inline)
            .onAppear { if !focusedOnce { focusedOnce = true; focused = true } }
            .onDisappear { results.cancel() }
            .onChange(of: category) { old, new in
                if scope == .vk, !results.submitted.isEmpty, old >= 2 || new >= 2 { submit(resetCategory: false) }
            }
            .onChange(of: scope) { _, _ in results.cancel(); if !query.isEmpty { submit() } }
            .onChange(of: query) { _, value in if value.trimmingCharacters(in: .whitespacesAndNewlines) != results.submitted { selectedGenres = []; results.clear() } }
            .onChange(of: vk.connected) { _, connected in if connected && scope == .vk && !query.isEmpty { submit() } }
            .sheet(isPresented: $login) { VKLoginView() }
            .sheet(isPresented: $choosingGenres) { GenrePicker(selection: selectedGenres, apply: chooseGenres) }
    }
    private func chooseGenres(_ genres: [String]) {
        focused = false; selectedGenres = genres; category = 0
        query = genres.joined(separator: ", ")
        if genres.isEmpty { results.clear() }
        else { results.search(query, client: vk, store: store, kind: .genre, genres: genres) }
    }
    private func submit(resetCategory: Bool = true) {
        focused = false; if resetCategory { category = 0 }
        let kind: SearchKind = category == 3 ? .playlists : category == 2 ? .albums : !selectedGenres.isEmpty ? .genre : .all
        if scope == .vk { results.search(query, client: vk, store: store, kind: kind, genres: selectedGenres) } else { results.cancel() }
    }

}
struct SearchSheet: View {
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack { SearchView().toolbar { ToolbarItem(placement: .topBarLeading) { Button("Закрыть") { dismiss() } } } }
    }
}
