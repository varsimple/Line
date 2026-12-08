import SwiftUI
import Charts

@MainActor final class ListeningStatistics: ObservableObject {
    @Published private(set) var totals = ListeningTotals()
    private var dirtySeconds = 0.0
    private var unpublishedSeconds = 0.0
    private var accumulated = ListeningTotals()
    private let writer = DispatchQueue(label: "Line.statistics", qos: .utility)
    private let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("listening.json")
    init() {
        if let data = try? Data(contentsOf: url), let saved = try? JSONDecoder().decode(ListeningTotals.self, from: data) { totals = saved; accumulated = saved }
    }
    func record(_ track: Track, seconds: Double, qualified: Bool) {
        // Stats publish at a low rate: the player and lists do not observe this object.
        accumulated.record(track, seconds: seconds, qualified: qualified)
        dirtySeconds += seconds; unpublishedSeconds += seconds
        if unpublishedSeconds >= 5 || qualified { totals = accumulated; unpublishedSeconds = 0 }
        if dirtySeconds >= 30 { flush() }
    }
    func flush() {
        guard dirtySeconds > 0 else { return }
        dirtySeconds = 0; unpublishedSeconds = 0; totals = accumulated
        let snapshot = accumulated, destination = url
        writer.async { if let data = try? JSONEncoder().encode(snapshot) { try? data.write(to: destination, options: .atomic) } }
    }
}

private struct OverviewSnapshot: Codable {
    var owner: String
    var updated: Date
    var page: VKPage
    var pending: [VKContinuation]
}
@MainActor final class OverviewState: ObservableObject {
    @Published private(set) var page = VKPage()
    @Published private(set) var loading = false
    @Published private(set) var loadingMore = false
    @Published private(set) var message: String?
    @Published private(set) var moreError: String?
    @Published private(set) var pendingPages: [VKContinuation] = []
    private var seen: Set<String> = []
    private var owner = ""
    private var updated = Date.distantPast
    private var generation = UUID()
    private let writer = DispatchQueue(label: "Line.overview", qos: .utility)
    private var cacheURL: URL { FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("overview.json") }
    func load(client: VKClient, force: Bool = false) async {
        let account = client.userID
        guard !account.isEmpty else { return }
        if owner != account {
            generation = UUID(); owner = account; page = VKPage(); updated = .distantPast; pendingPages = []; seen = []
            loading = false; loadingMore = false; message = nil; moreError = nil
            if let data = try? Data(contentsOf: cacheURL), let snapshot = try? JSONDecoder().decode(OverviewSnapshot.self, from: data), snapshot.owner == account {
                page = snapshot.page; pendingPages = snapshot.pending; updated = snapshot.updated
            }
        }
        guard !loading, force || Date().timeIntervalSince(updated) > 15 * 60 else { return }
        let token = UUID(); generation = token; loading = true; message = nil
        defer { if generation == token { loading = false } }
        do {
            var results: [VKPage] = []
            var failure: Error?
            for section in ["general", "explore"] {
                do { results.append(try await client.catalog(section)) }
                catch { try Task.checkCancellation(); failure = error }
            }
            guard !results.isEmpty else { throw failure ?? VKFailure.format }
            guard token == generation, !Task.isCancelled else { return }
            var merged = page
            var cursors: [VKContinuation] = []
            for result in results {
                merge(result, into: &merged)
                if let next = result.continuation, !cursors.contains(next) { cursors.append(next) }
            }
            merged.continuation = nil
            withAnimation(.easeInOut(duration: 0.3)) { page = merged }
            pendingPages = cursors; seen = []; updated = Date(); persist()
        } catch { if token == generation, !Task.isCancelled { message = error.localizedDescription } }
    }
    func more(client: VKClient) async {
        guard !loading, !loadingMore, let cursor = pendingPages.first else { return }
        if seen.contains(cursor.key) { pendingPages.removeFirst(); return }
        let token = generation; loadingMore = true; moreError = nil
        defer { if token == generation { loadingMore = false } }
        do {
            let result = try await client.continuePage(cursor)
            guard token == generation, !Task.isCancelled else { return }
            seen.insert(cursor.key); pendingPages.removeFirst()
            if let next = result.continuation, !seen.contains(next.key), !pendingPages.contains(next) { pendingPages.append(next) }
            var merged = page; merge(result, into: &merged)
            withAnimation(.easeInOut(duration: 0.3)) { page = merged }
            persist()
        } catch { if token == generation, !Task.isCancelled { moreError = error.localizedDescription } }
    }
    private func merge(_ incoming: VKPage, into result: inout VKPage) { result.refreshOverview(incoming) }
    private func persist() {
        var clean = page
        // Playback resolves signed media links on demand, never from a cached feed.
        func sanitized(_ tracks: [Track]) -> [Track] { tracks.map { var track = $0; track.sourceURL = nil; return track } }
        clean.tracks = sanitized(clean.tracks)
        for index in clean.blocks.indices { clean.blocks[index].tracks = sanitized(clean.blocks[index].tracks) }
        let snapshot = OverviewSnapshot(owner: owner, updated: updated, page: clean, pending: pendingPages), url = cacheURL
        writer.async { if let data = try? JSONEncoder().encode(snapshot) { try? data.write(to: url, options: .atomic) } }
    }
}

enum SkeletonKind { case overview, tracks, artists, albums }
struct ContentSkeleton: View {
    var kind: SkeletonKind = .overview
    var compact = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shimmer = false
    var body: some View {
        shapes.opacity(0.07).overlay {
            if !reduceMotion {
                GeometryReader { proxy in
                    LinearGradient(colors: [.clear, .white.opacity(0.15), .clear], startPoint: .leading, endPoint: .trailing)
                        .frame(width: proxy.size.width * 0.6).rotationEffect(.degrees(15))
                        .offset(x: shimmer ? proxy.size.width * 1.4 : -proxy.size.width)
                }.mask(shapes).allowsHitTesting(false)
            }
        }.onAppear { if !reduceMotion { withAnimation(.linear(duration: 1.4).repeatForever(autoreverses: false)) { shimmer = true } } }
            .accessibilityElement(children: .ignore).accessibilityLabel("Загружаем музыку")
    }
    @ViewBuilder private var shapes: some View {
        switch kind {
        case .tracks, .artists:
            VStack(alignment: .leading, spacing: 16) {
                ForEach(0..<(compact ? 2 : 7), id: \.self) { index in
                    HStack(spacing: 12) {
                        RoundedRectangle(cornerRadius: kind == .artists ? 26 : 7).fill(.white).frame(width: 52, height: 52)
                        VStack(alignment: .leading, spacing: 9) {
                            tile(width: index % 2 == 0 ? 160 : 125, height: 13)
                            if kind == .tracks { tile(width: 95, height: 10) }
                        }
                        Spacer(minLength: 6)
                        if kind == .tracks { tile(width: 25, height: 9); tile(width: 20, height: 5) }
                        else { tile(width: 8, height: 12) }
                    }
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        case .albums:
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 145), spacing: 16)], spacing: 22) {
                ForEach(0..<(compact ? 2 : 6), id: \.self) { _ in
                    VStack(alignment: .leading, spacing: 9) {
                        RoundedRectangle(cornerRadius: 18).fill(.white).aspectRatio(1, contentMode: .fit)
                        tile(width: 120, height: 13); tile(width: 85, height: 10)
                    }
                }
            }
        case .overview:
            VStack(alignment: .leading, spacing: 24) {
                HStack(spacing: 12) { tile(width: 150, height: 150); tile(width: 150, height: 150) }
                ForEach(0..<2, id: \.self) { _ in
                    VStack(alignment: .leading, spacing: 16) {
                        tile(width: 155, height: 19)
                        HStack(spacing: 16) { tile(width: 76, height: 76); tile(width: 145, height: 15); Spacer(minLength: 0) }.padding(12)
                    }
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }
    private func tile(width: CGFloat, height: CGFloat) -> some View { RoundedRectangle(cornerRadius: min(height * 0.25, 20)).fill(.white).frame(width: width, height: height) }
}
