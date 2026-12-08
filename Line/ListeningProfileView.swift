import SwiftUI
import Charts

private enum ListeningPeriod: String, CaseIterable {
    case week = "Неделя", month = "Месяц", custom = "Период"
}
struct ListeningProfileView: View {
    @EnvironmentObject var store: MusicStore
    @ObservedObject var statistics: ListeningStatistics
    @State private var period: ListeningPeriod = .week
    @State private var customStart = Calendar.current.date(byAdding: .day, value: -29, to: Date())!
    @State private var customEnd = Date()
    @State private var choosingPeriod = false
    @State private var selectedDate: Date?
    private var start: Date {
        switch period {
        case .week: return Calendar.current.date(byAdding: .day, value: -6, to: Calendar.current.startOfDay(for: Date()))!
        case .month: return Calendar.current.date(byAdding: .day, value: -29, to: Calendar.current.startOfDay(for: Date()))!
        case .custom: return customStart
        }
    }
    private var end: Date { period == .custom ? customEnd : Date() }
    private var report: ListeningReport { ListeningReport.make(statistics.totals, start: start, end: end) }
    private var artists: [(name: String, seconds: Double)] {
        var values: [String: Double] = [:]
        for entry in report.entries { values[entry.artist, default: 0] += entry.seconds }
        return values.map { (name: $0.key, seconds: $0.value) }.sorted { $0.seconds > $1.seconds }
    }
    var body: some View {
        let summary = report
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                HStack(spacing: 16) {
                    Image(systemName: "person.crop.circle.fill").font(.system(size: 56)).foregroundStyle(accent)
                    VStack(alignment: .leading, spacing: 5) {
                        Text("Твоя музыка").font(.title2.bold())
                        Text("Слушаешь с " + dateLabel(statistics.totals.started)).font(.caption).foregroundStyle(.secondary)
                    }
                }
                NavigationLink { LibraryManagementView(sync: store.vkLibrary) } label: { Label("Музыка и синхронизация ВК", systemImage: "arrow.triangle.2.circlepath") }
                Picker("Период статистики", selection: $period) { ForEach(ListeningPeriod.allCases, id: \.self) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented)
                if period == .custom {
                    Button { choosingPeriod = true } label: { Label(dateLabel(start) + " — " + dateLabel(end), systemImage: "calendar") }.font(.subheadline)
                }
                HStack(spacing: 12) {
                    metric("Время", value: listeningTime(summary.seconds), symbol: "headphones")
                    metric("Прослушивания", value: summary.partialDetails ? "—" : String(summary.plays), symbol: "play.fill")
                }
                VStack(alignment: .leading, spacing: 16) {
                    Text(period == .week ? "Последние 7 дней" : period == .month ? "Последние 30 дней" : "Выбранный период").font(.headline)
                    if let selectedDate, let bucket = summary.buckets.first(where: { $0.start <= selectedDate && selectedDate < $0.end }) {
                        HStack {
                            Text(dateLabel(bucket.start)).font(.caption).foregroundStyle(.secondary)
                            Spacer()
                            Text(listeningTime(bucket.seconds)).font(.subheadline.bold()).foregroundStyle(accent)
                        }.accessibilityLabel(dateLabel(bucket.start) + ": " + listeningTime(bucket.seconds))
                    } else { Text("Нажми на столбик, чтобы увидеть время").font(.caption).foregroundStyle(.secondary) }
                    Chart(summary.buckets) { bucket in
                        BarMark(x: .value("День", bucket.start, unit: .day), y: .value("Минуты", bucket.seconds / 60), width: .ratio(0.65))
                            .foregroundStyle(accent.opacity(selectedDate.map { bucket.start <= $0 && $0 < bucket.end } ?? true ? 1 : 0.35)).cornerRadius(4)
                            .accessibilityLabel(dateLabel(bucket.start)).accessibilityValue(listeningTime(bucket.seconds))
                    }.chartYAxisLabel("мин").chartYScale(domain: 0...max(1, (summary.buckets.map(\.seconds).max() ?? 0) / 60 * 1.15))
                        .chartXAxis { AxisMarks(values: .automatic(desiredCount: 4)) { value in AxisGridLine(); AxisTick(); AxisValueLabel(format: .dateTime.day().month(.abbreviated).locale(Locale(identifier: "ru_RU"))) } }
                        .chartOverlay { proxy in
                            GeometryReader { geometry in
                                Rectangle().fill(.clear).contentShape(Rectangle()).onTapGesture { location in
                                    guard let anchor = proxy.plotFrame else { return }
                                    let frame = geometry[anchor]
                                    guard frame.contains(location), let date: Date = proxy.value(atX: location.x - frame.minX) else { return }
                                    selectedDate = date
                                }
                            }
                        }.frame(height: 190)
                    if summary.buckets.count > 31 { Text("Длинные периоды объединены по неделям или месяцам.").font(.caption2).foregroundStyle(.secondary) }
                }.padding(18).background(.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 22))
                if summary.entries.isEmpty {
                    ContentUnavailableView("Пока нет прослушиваний", systemImage: "headphones", description: Text("Выбери другой период или включи музыку."))
                } else {
                    Text("Твои треки").font(.title3.bold())
                    ForEach(Array(summary.entries.prefix(20).enumerated()), id: \.element.id) { index, entry in
                        HStack(spacing: 14) {
                            Text(String(index + 1)).font(.headline.monospacedDigit()).foregroundStyle(accent).frame(width: 26)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(entry.title).lineLimit(1)
                                Text(entry.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                            Spacer()
                            VStack(alignment: .trailing, spacing: 4) {
                                Text(listeningTime(entry.seconds)).font(.caption)
                                if entry.plays > 0 { Text("\(entry.plays) просл.").font(.caption2) }
                            }.foregroundStyle(.secondary)
                        }
                    }
                    Text("Твои исполнители").font(.title3.bold())
                    ForEach(Array(artists.prefix(10)), id: \.name) { artist in
                        HStack { Text(artist.name).lineLimit(1); Spacer(); Text(listeningTime(artist.seconds)).font(.caption).foregroundStyle(.secondary) }
                    }
                }
                Text("Любимые жанры").font(.title3.bold())
                if summary.genres.isEmpty {
                    Text("ВК пока не передал жанры прослушанных треков. Они появятся здесь, когда будут доступны в метаданных.").font(.footnote).foregroundStyle(.secondary)
                } else {
                    ForEach(Array(summary.genres.prefix(10)), id: \.name) { genre in
                        VStack(spacing: 7) {
                            HStack { Text(genre.name).font(.subheadline); Spacer(); Text(listeningTime(genre.seconds)).font(.caption).foregroundStyle(.secondary) }
                            GeometryReader { proxy in Capsule().fill(accent.opacity(0.7)).frame(width: proxy.size.width * genre.seconds / max(summary.genres.first?.seconds ?? 1, 1)) }.frame(height: 4)
                        }
                    }
                    Text("Только жанры из метаданных ВК; треки без жанра не учитываются в этом разделе.").font(.caption).foregroundStyle(.secondary)
                }
                if summary.partialDetails { Text("Для части старых дней сохранилось только общее время. Детальные топы и счётчик за выбранный период доступны с этого обновления.").font(.footnote).foregroundStyle(.secondary) }
                Text("Статистика хранится только на устройстве. Прослушивание засчитывается после 30 секунд или половины короткого трека; паузы и перемотка не добавляют время.").font(.footnote).foregroundStyle(.secondary)
            }.padding(20)
        }.background(appBackground).navigationTitle("Профиль").navigationBarTitleDisplayMode(.inline)
            .onDisappear { statistics.flush() }.environment(\.locale, Locale(identifier: "ru_RU"))
            .onChange(of: period) { _, value in selectedDate = nil; if value == .custom { choosingPeriod = true } }
            .sheet(isPresented: $choosingPeriod) {
                NavigationStack {
                    Form {
                        DatePicker("С", selection: $customStart, in: ...customEnd, displayedComponents: .date)
                        DatePicker("По", selection: $customEnd, in: customStart...Date(), displayedComponents: .date)
                    }.navigationTitle("Период").navigationBarTitleDisplayMode(.inline)
                        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Готово") { selectedDate = nil; choosingPeriod = false } } }
                }.presentationDetents([.medium]).environment(\.locale, Locale(identifier: "ru_RU"))
            }
    }
    private func metric(_ title: String, value: String, symbol: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Image(systemName: symbol).foregroundStyle(accent)
            Text(value).font(.title2.bold()).minimumScaleFactor(0.6).lineLimit(1)
            Text(title).font(.caption).foregroundStyle(.secondary)
        }.frame(maxWidth: .infinity, alignment: .leading).padding(18).background(.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 22))
    }
    private func dateLabel(_ date: Date) -> String { date.formatted(.dateTime.day().month(.abbreviated).year().locale(Locale(identifier: "ru_RU"))) }
}
func listeningTime(_ seconds: Double) -> String {
    let value = Int(max(0, seconds)), minutes = value / 60
    if value < 60 { return "\(value) с" }
    return minutes >= 60 ? "\(minutes / 60) ч \(minutes % 60) мин" : "\(minutes) мин \(value % 60) с"
}
