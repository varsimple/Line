import SwiftUI
import AVFoundation
import MediaToolbox

struct EqualizerPreset: Identifiable {
    var id: String
    var gains: [Float]
    static let all: [Self] = [
        .init(id: "Без изменений", gains: [0,0,0,0,0,0,0,0,0,0]),
        .init(id: "Усиление баса", gains: [5,5,4,2,0,0,0,0,0,0]),
        .init(id: "Бас и высокие", gains: [5,5,4,2,0,-1,0,2,4,5]),
        .init(id: "Глубокий бас", gains: [6,5,2,0,-1,-1,0,0,1,1]),
        .init(id: "Вокал", gains: [-3,-2,-1,0,2,4,4,2,0,-1]),
        .init(id: "Поп", gains: [-1,1,3,3,1,0,-1,-1,1,2]),
        .init(id: "Рок", gains: [4,3,1,-1,-2,0,2,4,4,3]),
        .init(id: "Электроника", gains: [5,4,1,0,-2,0,1,3,4,4]),
        .init(id: "Хип-хоп", gains: [5,4,2,1,-1,-1,1,2,3,2]),
        .init(id: "Танцевальная", gains: [4,5,3,0,-1,0,2,3,3,2]),
        .init(id: "Джаз", gains: [2,2,1,2,-1,-1,0,1,2,3]),
        .init(id: "Классика", gains: [3,2,1,0,-1,-1,0,1,2,3]),
        .init(id: "Акустика", gains: [2,2,1,2,2,2,3,2,1,1]),
        .init(id: "Мягкое звучание", gains: [1,2,1,0,0,-1,-2,-3,-4,-4])
    ]
}
private struct EqualizerSaved: Codable {
    var enabled: Bool
    var gains: [Float]
    var preamp: Float
    var preset: String
}
@MainActor final class EqualizerSettings: ObservableObject {
    @Published var enabled = false { didSet { apply() } }
    @Published private(set) var gains: [Float] = Array(repeating: 0, count: 10)
    @Published var preamp: Float = 0 { didSet { apply() } }
    @Published private(set) var preset = "Без изменений"
    @Published private(set) var attachmentMessage: String?
    private let dsp = LINEEqualizerDSP()
    private var saveTask: Task<Void, Never>?
    private var attachmentTask: Task<Void, Never>?
    private weak var currentItem: AVPlayerItem?
    private var appliedEnabled = false
    private static let key = "Line.equalizer.v1"
    static let frequencies = ["31", "63", "125", "250", "500", "1k", "2k", "4k", "8k", "16k"]
    private let persistSettings: Bool
    init(persistSettings: Bool = true) {
        self.persistSettings = persistSettings
        if persistSettings, let data = UserDefaults.standard.data(forKey: Self.key), let saved = try? JSONDecoder().decode(EqualizerSaved.self, from: data), saved.gains.count == 10 {
            gains = saved.gains.map { $0.isFinite ? min(12,max(-12,$0)) : 0 }
            preamp = saved.preamp.isFinite ? min(12,max(-12,saved.preamp)) : 0
            preset = saved.preset; enabled = saved.enabled
        }
        apply()
    }
    func choose(_ preset: EqualizerPreset) {
        self.preset = preset.id; gains = preset.gains; enabled = true
        apply()
    }
    func setBand(_ index: Int, gain: Float) {
        guard gains.indices.contains(index) else { return }
        gains[index] = min(12,max(-12,gain)); preset = "Свои настройки"
        apply()
    }
    func reset() { gains = Array(repeating: 0, count: 10); preamp = 0; preset = "Без изменений"; apply() }
    private func apply() {
        dsp.configure(enabled: enabled, gains: gains.map { NSNumber(value: $0) }, preamp: preamp)
        if appliedEnabled != enabled {
            appliedEnabled = enabled
            attachmentTask?.cancel()
            if let item = currentItem {
                if enabled {
                    attachmentTask = Task {
                        guard !Task.isCancelled, self.currentItem === item, self.enabled else { return }
                        await self.attach(to: item)
                    }
                }
                else { item.audioMix = nil; attachmentMessage = nil }
            }
        }
        guard persistSettings else { return }
        saveTask?.cancel()
        let saved = EqualizerSaved(enabled: enabled, gains: gains, preamp: preamp, preset: preset)
        saveTask = Task {
            do { try await Task.sleep(nanoseconds: 200_000_000) } catch { return }
            if let data = try? JSONEncoder().encode(saved) { UserDefaults.standard.set(data, forKey: Self.key) }
        }
    }
    func recoverPlayback(with item: AVPlayerItem) {
        attachmentTask?.cancel()
        currentItem = item
        item.audioMix = nil
        attachmentMessage = "Этот трек воспроизводится без эквалайзера: обработка звука недоступна."
    }
    func attach(to item: AVPlayerItem) async {
        currentItem = item
        attachmentMessage = nil
        guard enabled else { item.audioMix = nil; return }
        var inputs: [AVMutableAudioMixInputParameters] = []
        if #available(iOS 27.0, *) {
            guard let tap = dsp.makeTap() else { attachmentMessage = "Не удалось включить обработку звука для этого трека"; return }
            let input = AVMutableAudioMixInputParameters()
            input.trackID = 0 // AVAudioMixInputParametersTrackMixID: post-mix HLS and file audio.
            input.audioTapProcessor = tap; inputs = [input]
        } else {
            guard let url = (item.asset as? AVURLAsset)?.url,
                  url.isFileURL, url.pathExtension.lowercased() != "m3u8", url.pathExtension.lowercased() != "movpkg" else {
                attachmentMessage = "Для эквалайзера на потоках ВК нужна iOS 27 или новее"; return
            }
            guard let tracks = try? await item.asset.loadTracks(withMediaType: .audio) else { return }
            for track in tracks {
                guard let tap = dsp.makeTap() else { continue }
                let input = AVMutableAudioMixInputParameters(track: track)
                input.audioTapProcessor = tap; inputs.append(input)
            }
        }
        guard !inputs.isEmpty, enabled, currentItem === item, !Task.isCancelled else { return }
        let mix = AVMutableAudioMix(); mix.inputParameters = inputs
        item.audioMix = mix
    }
}

struct EqualizerView: View {
    @ObservedObject var settings: EqualizerSettings
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    Toggle(isOn: $settings.enabled) {
                        Label("Эквалайзер", systemImage: "slider.vertical.3").font(.title3.bold())
                    }.tint(accent)
                    VStack(alignment: .leading, spacing: 12) {
                        Text(settings.preset).font(.title2.bold())
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(EqualizerPreset.all) { preset in
                                    Button { settings.choose(preset) } label: {
                                        Text(preset.id).font(.subheadline.weight(.medium)).padding(.horizontal,14).padding(.vertical,10)
                                            .background(settings.preset == preset.id ? accent : .white.opacity(0.07), in: Capsule())
                                            .foregroundStyle(settings.preset == preset.id ? .black : .white)
                                    }.buttonStyle(.plain)
                                }
                            }
                        }
                    }
                    VStack(spacing: 14) {
                        HStack { Text("+12 дБ"); Spacer(); Text("10 полос"); Spacer(); Text("−12 дБ") }.font(.caption2).foregroundStyle(.secondary)
                        GeometryReader { geometry in
                            HStack(spacing: 0) {
                                ForEach(0..<10, id: \.self) { index in
                                    VStack(spacing: 12) {
                                        Text(String(format: "%+.0f", settings.gains[index])).font(.caption2.monospacedDigit()).foregroundStyle(settings.enabled ? accent : .secondary)
                                        Slider(value: Binding(get: { settings.gains[index] }, set: { settings.setBand(index, gain: $0) }), in: -12...12, step: 0.5)
                                            .frame(width: 160, height: 28).rotationEffect(.degrees(-90)).frame(width: geometry.size.width / 10, height: 160)
                                            .tint(accent).disabled(!settings.enabled)
                                            .accessibilityLabel(settings.frequenciesLabel(index)).accessibilityValue(String(format: "%.1f децибел", settings.gains[index]))
                                        Text(EqualizerSettings.frequencies[index]).font(.system(size: 10, weight: .medium)).foregroundStyle(.secondary)
                                    }.frame(width: geometry.size.width / 10)
                                }
                            }
                        }.frame(height: 220)
                        Text("Гц").font(.caption2).foregroundStyle(.secondary)
                    }.padding(.vertical,20).padding(.horizontal,10).background(.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 22))
                    VStack(alignment: .leading, spacing: 12) {
                        HStack { Text("Предусиление").font(.headline); Spacer(); Text(String(format: "%+.1f дБ", settings.preamp)).font(.subheadline.monospacedDigit()).foregroundStyle(.secondary) }
                        Slider(value: $settings.preamp, in: -12...12, step: 0.5).tint(accent).disabled(!settings.enabled)
                        Text("Предусиление регулирует общую громкость от −12 до +12 дБ. Автоматическая компенсация усиленных частот сохраняется.").font(.footnote).foregroundStyle(.secondary)
                    }
                    if let message = settings.attachmentMessage { Text(message).font(.footnote).foregroundStyle(.secondary) }
                    Text("Одни настройки для всех треков: скачанных, новых из ВК, волны и миксов. Выбранное звучание сохраняется после закрытия приложения.").font(.footnote).foregroundStyle(.secondary)
                    Button("Сбросить настройки") { settings.reset() }.frame(maxWidth: .infinity).padding(14).background(.white.opacity(0.06), in: Capsule())
                }.padding(20)
            }.background(appBackground).navigationTitle("Звучание").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Готово") { dismiss() } } }
        }.preferredColorScheme(.dark).tint(accent)
    }
}
extension EqualizerSettings {
    func frequenciesLabel(_ index: Int) -> String { "Частота " + Self.frequencies[index] + " герц" }
}
