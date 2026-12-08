import SwiftUI

struct LibraryManagementView: View {
    @EnvironmentObject var store: MusicStore
    @EnvironmentObject var vk: VKClient
    @ObservedObject var sync: VKLibrarySync
    @State private var confirmLocal = false
    @State private var confirmVK = false
    @State private var clearingLocal = false
    @State private var removedLocal = 0
    @State private var localTotal = 0
    @State private var localTask: Task<Void, Never>?
    var body: some View {
        List {
            Section("Сердечки и ВК") {
                Text("Новые сердечки добавляют песни в твою музыку ВК. Снятие сердечка удаляет связанную копию из ВК. Локальные файлы не отправляются.").font(.footnote)
                LabeledContent("В очереди", value: String(sync.pending))
                if sync.working { ProgressView("Синхронизация…") }
                Button("Повторить синхронизацию") { sync.resume(vk) }.disabled(sync.cleaning)
                Button("Отправить текущие любимые в ВК") { sync.syncExisting(store.library.tracks, client: vk) }.disabled(sync.cleaning)
                if let message = sync.message { Text(message).font(.footnote).foregroundStyle(.secondary) }
            }
            Section("Библиотека Line") {
                Text("Удаляет треки и скачанные файлы с этого iPhone, очищает состав местных плейлистов. Музыка ВК и статистика останутся.").font(.footnote)
                if clearingLocal {
                    ProgressView(value: Double(removedLocal), total: Double(max(1, localTotal)))
                    Text("Удалено \(removedLocal) из \(localTotal)")
                    Button("Остановить") { localTask?.cancel() }
                } else {
                    Button("Удалить все треки из Line", role: .destructive) { confirmLocal = true }.disabled(store.library.tracks.isEmpty || sync.cleaning)
                }
            }
            Section("Музыка в аккаунте ВК") {
                Text("Отдельная операция: удаляет песни из «Моей музыки» ВК. История рекомендаций не обнуляется. Уже удалённые песни при остановке не восстанавливаются.").font(.footnote)
                if sync.loadingPreview { ProgressView("Считаем треки ВК…") }
                if sync.cleaning {
                    ProgressView(value: Double(sync.cleaned), total: Double(max(1, sync.cleanupTotal)))
                    Text("Удалено \(sync.cleaned) из \(sync.cleanupTotal)")
                    Button("Остановить очистку ВК") { sync.stopCleanup() }
                } else {
                    Button("Посмотреть количество треков ВК") { Task { await sync.loadPreview(vk) } }.disabled(sync.loadingPreview || clearingLocal)
                    if sync.previewLoaded && sync.preview.isEmpty { Text("В твоей музыке ВК нет треков").foregroundStyle(.secondary) }
                    if !sync.preview.isEmpty {
                        Text("Будет удалено: \(sync.preview.count) треков")
                        ForEach(sync.preview.prefix(3)) { track in Text(track.artist + " — " + track.title).font(.caption).lineLimit(1) }
                        Button("Удалить эти треки из ВК", role: .destructive) { confirmVK = true }.disabled(sync.working || clearingLocal)
                    }
                }
            }
        }.navigationTitle("Музыка и синхронизация")
            .confirmationDialog("Удалить все \(store.library.tracks.count) треков из Line и скачанные файлы?", isPresented: $confirmLocal, titleVisibility: .visible) {
                Button("Удалить из Line", role: .destructive) { clearLocal() }
            }
            .confirmationDialog("Удалить \(sync.preview.count) треков из аккаунта ВК? Это изменит твою музыку во всех приложениях ВК.", isPresented: $confirmVK, titleVisibility: .visible) {
                Button("Удалить из аккаунта ВК", role: .destructive) { sync.cleanVK(vk) }
            }
            .task { sync.resume(vk) }
            .onDisappear { localTask?.cancel() }
    }
    private func clearLocal() {
        let snapshot = store.library.tracks
        localTotal = snapshot.count; removedLocal = 0; clearingLocal = true
        store.pause()
        store.playbackTask?.cancel(); store.playbackGeneration = UUID(); store.lyricsTask?.cancel()
        store.waveGeneration = UUID(); store.waveTask?.cancel(); store.waveFillTask?.cancel(); store.prefetchTask?.cancel()
        store.waveTitle = nil; store.queue = []; store.prepared.removeAll()
        localTask = Task { @MainActor in
            defer { store.save(); clearingLocal = false }
            for track in snapshot {
                guard !Task.isCancelled else { return }
                store.delete(track, persistChanges: false); removedLocal += 1
                if removedLocal % 25 == 0 { store.save() }
                // Yield between files so scrolling and Stop remain responsive.
                try? await Task.sleep(nanoseconds: 20_000_000)
            }
            store.waveHistory = DiscoveryHistory(); store.similarHistory = DiscoveryHistory()
            let root = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            try? FileManager.default.removeItem(at: root.appendingPathComponent("discovery-history.json"))
        }
    }
}
