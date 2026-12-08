import SwiftUI

struct MusicGenreGroup: Identifiable {
    var title: String
    var genres: [String]
    var id: String { title }
    static let all: [MusicGenreGroup] = [
        .init(title: "Поп и сцена", genres: ["Pop", "Dance Pop", "Electropop", "Indie Pop", "Synthpop", "Disco", "Nu Disco", "K-Pop", "J-Pop", "C-Pop", "Europop", "Hyperpop", "Art Pop", "Chamber Pop", "Русская поп-музыка", "Эстрада", "Шансон"]),
        .init(title: "Хип-хоп и R&B", genres: ["Hip-Hop", "Rap", "Trap", "Drill", "UK Drill", "Boom Bap", "Cloud Rap", "Emo Rap", "Gangsta Rap", "Conscious Hip-Hop", "Grime", "Русский рэп", "R&B", "Soul", "Neo Soul", "Funk", "G-Funk", "Alternative R&B"]),
        .init(title: "Phonk и Funk", genres: ["Phonk", "Drift Phonk", "House Phonk", "Brazilian Phonk", "Brazilian Funk", "Memphis Rap", "Dark Phonk", "Wave Phonk", "Aggressive Phonk", "Funk Carioca", "Montagem"]),
        .init(title: "Электронная музыка", genres: ["Electronic", "House", "Deep House", "Tech House", "Progressive House", "Afro House", "Organic House", "Bass House", "Future House", "Techno", "Melodic Techno", "Minimal Techno", "Hard Techno", "Acid Techno", "Trance", "Psytrance", "Progressive Trance", "Uplifting Trance", "Dubstep", "Brostep", "Melodic Dubstep", "Drum and Bass", "Liquid Drum and Bass", "Neurofunk", "Jungle", "Breakbeat", "Breakcore", "UK Garage", "2-Step", "Bassline", "Future Bass", "Future Garage", "Hardstyle", "Hardcore", "Gabber", "Happy Hardcore", "Hard Dance", "EDM", "Big Room", "Electro", "Eurodance", "IDM", "Glitch", "Witch House", "Wave", "Vaporwave", "Synthwave", "Retrowave", "Darksynth", "Chillwave"]),
        .init(title: "Рок и альтернатива", genres: ["Rock", "Alternative Rock", "Indie Rock", "Classic Rock", "Hard Rock", "Progressive Rock", "Psychedelic Rock", "Garage Rock", "Post Rock", "Math Rock", "Art Rock", "Blues Rock", "Folk Rock", "Glam Rock", "Gothic Rock", "Southern Rock", "Surf Rock", "Русский рок", "Grunge", "Post Grunge", "Britpop", "Shoegaze", "Dream Pop", "Noise Rock", "Industrial Rock", "Alternative", "Indie", "New Wave", "Post Punk", "Darkwave", "Coldwave"]),
        .init(title: "Панк и метал", genres: ["Punk Rock", "Pop Punk", "Hardcore Punk", "Post Hardcore", "Ska Punk", "Emo", "Screamo", "Metal", "Heavy Metal", "Thrash Metal", "Death Metal", "Black Metal", "Doom Metal", "Power Metal", "Symphonic Metal", "Progressive Metal", "Gothic Metal", "Folk Metal", "Industrial Metal", "Nu Metal", "Metalcore", "Deathcore", "Djent", "Sludge Metal", "Stoner Rock", "Grindcore"]),
        .init(title: "Джаз и блюз", genres: ["Jazz", "Blues", "Jazz Blues", "Smooth Jazz", "Cool Jazz", "Bebop", "Hard Bop", "Swing", "Big Band", "Jazz Fusion", "Acid Jazz", "Nu Jazz", "Free Jazz", "Vocal Jazz", "Delta Blues", "Chicago Blues", "Electric Blues", "Rhythm and Blues", "Soul Blues", "Gospel"]),
        .init(title: "Спокойная и инструментальная", genres: ["Ambient", "Dark Ambient", "Space Ambient", "Drone", "Chillout", "Downtempo", "Trip-Hop", "Lo-Fi", "Lo-Fi Hip-Hop", "Easy Listening", "Lounge", "New Age", "Meditation", "Piano", "Instrumental", "Acoustic", "Acoustic Vocal", "Singer-Songwriter", "Neoclassical", "Post Classical", "ASMR"]),
        .init(title: "Классика и саундтреки", genres: ["Classical", "Baroque", "Romantic", "Contemporary Classical", "Chamber Music", "Opera", "Choral", "Orchestral", "Symphony", "Ballet", "Minimalism", "Soundtrack", "Film Score", "Video Game Music", "Anime", "Musical", "Epic Music"]),
        .init(title: "Музыка мира", genres: ["World Music", "Ethnic", "Folk", "Indie Folk", "Neofolk", "Country", "Americana", "Bluegrass", "Celtic", "Reggae", "Dub", "Ska", "Dancehall", "Reggaeton", "Latin", "Latin Pop", "Latin Trap", "Salsa", "Bachata", "Merengue", "Cumbia", "Bossa Nova", "Samba", "Tango", "Flamenco", "Afrobeats", "Amapiano", "Afro Pop", "Highlife", "Afrobeat", "Bollywood", "Indian Classical", "Arabic Pop", "Oriental", "Klezmer", "Русский фолк", "Народная музыка"]),
        .init(title: "Другие направления", genres: ["Experimental", "Avant-Garde", "Noise", "Industrial", "Spoken Word", "Speech", "Poetry", "Comedy", "Children's Music", "Детские песни", "Christian", "Spiritual", "Christmas", "Holiday", "Other"])
    ]
}

struct GenrePicker: View {
    var selection: [String]
    var apply: ([String]) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var draft: [String]
    @State private var search = ""
    @State private var frequent: [String] = []
    private static let preferencesKey = "Line.genrePreferences"
    init(selection: [String], apply: @escaping ([String]) -> Void) {
        self.selection = selection; self.apply = apply
        _draft = State(initialValue: selection)
        let saved = UserDefaults.standard.data(forKey: Self.preferencesKey).flatMap { try? JSONDecoder().decode(GenrePreferences.self, from: $0) } ?? GenrePreferences()
        _frequent = State(initialValue: saved.frequent)
    }
    private var groups: [MusicGenreGroup] {
        guard !search.isEmpty else { return MusicGenreGroup.all }
        return MusicGenreGroup.all.map { .init(title: $0.title, genres: $0.genres.filter { $0.localizedCaseInsensitiveContains(search) }) }.filter { !$0.genres.isEmpty }
    }
    private var custom: [String] {
        let known = Set(MusicGenreGroup.all.flatMap(\.genres))
        return draft.filter { !known.contains($0) }
    }
    var body: some View {
        NavigationStack {
            List {
                if search.isEmpty && !frequent.isEmpty { Section("Часто выбираешь") { ForEach(frequent, id: \.self) { row($0) } } }
                if !custom.isEmpty { Section("Свои жанры") { ForEach(custom, id: \.self) { row($0) } } }
                ForEach(groups) { group in Section(group.title) { ForEach(group.genres, id: \.self) { row($0) } } }
                if !search.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                   !MusicGenreGroup.all.flatMap(\.genres).contains(where: { $0.localizedCaseInsensitiveCompare(search) == .orderedSame }) {
                    Section { Button { toggle(search.trimmingCharacters(in: .whitespacesAndNewlines)); search = "" } label: { Label("Добавить «\(search)»", systemImage: "plus.circle") } }
                }
            }.scrollContentBackground(.hidden).background(appBackground)
                .searchable(text: $search, prompt: "Найти или добавить жанр")
                .navigationTitle("Жанры").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) { Button("Отмена") { dismiss() } }
                    ToolbarItem(placement: .topBarTrailing) { Button("Сбросить") { draft = [] }.disabled(draft.isEmpty) }
                }
                .safeAreaInset(edge: .bottom) {
                    Button { confirm() } label: {
                        Text(draft.isEmpty ? "Без фильтра" : "Показать · \(draft.count)")
                            .font(.headline).foregroundStyle(.black).frame(maxWidth: .infinity).padding(16).background(accent, in: Capsule())
                    }.padding().background(.ultraThinMaterial)
                }
        }.presentationDetents([.medium, .large]).presentationDragIndicator(.visible)
    }
    private func confirm() {
        var saved = UserDefaults.standard.data(forKey: Self.preferencesKey).flatMap { try? JSONDecoder().decode(GenrePreferences.self, from: $0) } ?? GenrePreferences()
        saved.record(draft)
        if let data = try? JSONEncoder().encode(saved) { UserDefaults.standard.set(data, forKey: Self.preferencesKey) }
        apply(draft); dismiss()
    }
    private func row(_ genre: String) -> some View {
        Button { toggle(genre) } label: {
            HStack { Text(genre).foregroundStyle(.primary); Spacer(); Image(systemName: draft.contains(genre) ? "checkmark.circle.fill" : "circle").foregroundStyle(draft.contains(genre) ? accent : .secondary) }
        }.accessibilityAddTraits(draft.contains(genre) ? .isSelected : [])
    }
    private func toggle(_ genre: String) {
        if let index = draft.firstIndex(of: genre) { draft.remove(at: index) }
        else if !genre.isEmpty { draft.append(genre) }
    }
}
