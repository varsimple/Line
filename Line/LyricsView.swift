import SwiftUI

struct LyricsView: View {
    var track: Track
    @EnvironmentObject private var client: VKClient
    @Environment(\.dismiss) private var dismiss
    @State private var text: String?
    @State private var error: String?
    @State private var loading = false
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    VStack(alignment: .leading, spacing: 6) { Text(track.title).font(.title2.bold()); Text(track.artist).foregroundStyle(.secondary) }
                    if loading {
                        VStack(alignment: .leading, spacing: 15) {
                            ForEach(0..<10, id: \.self) { index in RoundedRectangle(cornerRadius: 5).fill(.white.opacity(index % 2 == 0 ? 0.1 : 0.06)).frame(maxWidth: index % 2 == 0 ? .infinity : 220).frame(height: 14) }
                        }.redacted(reason: .placeholder).accessibilityLabel("Загружаем текст")
                    }
                    if let text { Text(text).font(.system(size: 21, weight: .medium)).lineSpacing(10).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }
                    if let error { Text(error).font(.subheadline).foregroundStyle(.secondary); Button("Повторить") { Task { await load() } } }
                }.padding(24)
            }.background(appBackground).navigationTitle("Текст песни").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Готово") { dismiss() } } }.task(id: track.playbackKey) { await load() }
        }
    }
    private func load() async {
        guard !loading else { return }; loading = true; error = nil
        defer { loading = false }
        do { let value = try await client.lyrics(track); try Task.checkCancellation(); text = value }
        catch { if !Task.isCancelled { self.error = error.localizedDescription } }
    }
}
