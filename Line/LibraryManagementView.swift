import SwiftUI

struct LibraryManagementView: View {
    @EnvironmentObject var store: MusicStore
    @EnvironmentObject var vk: VKClient
    @ObservedObject var sync: VKLibrarySync
    @State private var confirmVK = false
    var body: some View {
        List {
            if vk.verification != nil {
                Section { Button { vk.verificationPresented = true } label: { Label("Пройти проверку ВК и продолжить", systemImage: "person.crop.circle.badge.exclamationmark") } }
            }
            Section("Удалить музыку с моей страницы ВК") {
                Text("Удаляет все песни из раздела «Моя музыка» твоего аккаунта ВКонтакте. Скачанные файлы в Line останутся. Очистку можно остановить; история рекомендаций ВК не сбрасывается.").font(.footnote)
                if sync.loadingPreview { ProgressView("Считаем треки ВК…") }
                if sync.cleaning {
                    ProgressView(value: Double(sync.cleaned), total: Double(max(1, sync.cleanupTotal)))
                    Text("Удалено \(sync.cleaned) из \(sync.cleanupTotal)")
                    Button("Остановить очистку ВК") { sync.stopCleanup() }
                } else {
                    Button("Посмотреть количество треков ВК") { Task { await sync.loadPreview(vk) } }.disabled(sync.loadingPreview)
                    if sync.previewLoaded && sync.preview.isEmpty { Text("В твоей музыке ВК нет треков").foregroundStyle(.secondary) }
                    if !sync.preview.isEmpty {
                        Text("Будет удалено: \(sync.preview.count) треков")
                        ForEach(sync.preview.prefix(3)) { track in Text(track.artist + " — " + track.title).font(.caption).lineLimit(1) }
                    }
                    Button("Удалить все треки с моей страницы ВК", role: .destructive) { confirmVK = true }
                        .disabled(sync.working || sync.loadingPreview || sync.preview.isEmpty)
                }
            }
            Section("Сердечки и ВК") {
                Text("Новые сердечки добавляют песни в твою музыку ВК. Снятие сердечка удаляет связанную копию из ВК. Локальные файлы не отправляются.").font(.footnote)
                LabeledContent("В очереди", value: String(sync.pending))
                if sync.working { ProgressView("Синхронизация…") }
                Button("Повторить синхронизацию") { sync.resume(vk) }.disabled(sync.cleaning)
                Button("Отправить текущие любимые в ВК") { sync.syncExisting(store.library.tracks, client: vk) }.disabled(sync.cleaning)
                if let message = sync.message { Text(message).font(.footnote).foregroundStyle(.secondary) }
            }
        }.navigationTitle("Музыка и синхронизация")
            .confirmationDialog("Удалить \(sync.preview.count) треков из аккаунта ВК? Это изменит твою музыку во всех приложениях ВК.", isPresented: $confirmVK, titleVisibility: .visible) {
                Button("Удалить из аккаунта ВК", role: .destructive) { sync.cleanVK(vk) }
            }
            .task { sync.resume(vk); await sync.loadPreview(vk) }
    }
}
