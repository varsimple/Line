import SwiftUI

@MainActor final class PlaybackProgress: ObservableObject {
    @Published var position = 0.0
    @Published var duration = 0.0
    @Published var buffered = 0.0
    @Published var buffering = false
}
struct PlayerProgressView: View {
    @ObservedObject var progress: PlaybackProgress
    var seek: (Double) -> Void
    var body: some View {
        PlaybackSeekBar(position: progress.position, duration: progress.duration, buffered: progress.buffered, seek: seek)
            .overlay(alignment: .topTrailing) {
                if progress.buffering { Text("Загрузка…").font(.caption2).foregroundStyle(.secondary).offset(y: -8) }
            }
    }
}
struct MiniPlaybackProgress: View {
    @ObservedObject var progress: PlaybackProgress
    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.25)).frame(width: proxy.size.width * min(max(progress.buffered / max(progress.duration, 1), 0), 1))
                Capsule().fill(accent).frame(width: proxy.size.width * min(max(progress.position / max(progress.duration, 1), 0), 1))
            }
        }.frame(height: 2)
    }
}
struct PlaybackSeekBar: View {
    var position: Double
    var duration: Double
    var buffered: Double = 0
    var seek: (Double) -> Void
    @State private var preview: Double?
    private var limit: Double { duration.isFinite ? max(duration, 0) : 0 }
    private var value: Double { min(max(preview ?? position, 0), limit) }
    var body: some View {
        VStack(spacing: 0) {
            GeometryReader { proxy in
                let width = max(proxy.size.width - 18, 1)
                let ratio = value / max(limit, 1)
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.16)).frame(height: 4).padding(.horizontal, 9)
                    Capsule().fill(.white.opacity(0.35)).frame(width: width * min(max(buffered / max(limit, 1), 0), 1), height: 4).padding(.leading, 9)
                    Capsule().fill(accent).frame(width: width * ratio, height: 4).padding(.leading, 9)
                    Circle().fill(.white).frame(width: 18, height: 18).offset(x: width * ratio)
                }.frame(height: 44).contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0)
                        .onChanged { gesture in preview = min(max((gesture.location.x - 9) / width, 0), 1) * limit }
                        .onEnded { gesture in
                            let value = min(max((gesture.location.x - 9) / width, 0), 1) * limit
                            seek(value); preview = nil
                        })
            }.frame(height: 44)
            HStack { Text(timestamp(value)); Spacer(); Text(timestamp(limit)) }
                .font(.caption.monospacedDigit()).foregroundStyle(.white.opacity(0.4))
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Позиция воспроизведения")
        .accessibilityValue(timestamp(value) + " из " + timestamp(limit))
        .accessibilityAdjustableAction { direction in
            switch direction { case .increment: seek(min(position + 10, limit)); case .decrement: seek(max(position - 10, 0)); @unknown default: break }
        }
    }
}
