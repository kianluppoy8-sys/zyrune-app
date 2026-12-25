import SwiftUI

/// "Your Orbit": what you listened to each month, kept on the iPhone as totals per month (no list of
/// every play). A song counts as played after 30 seconds, as in the PC and Android apps.
@MainActor
final class Orbit: ObservableObject {
    static let shared = Orbit()
    static let countsAfter: Double = 30

    struct Song: Codable { var track: Track; var seconds: Double = 0; var plays = 0 }
    struct Star: Codable { var name: String; var id: Int; var cover: String; var seconds: Double = 0; var plays = 0 }
    struct Month: Codable { var seconds: Double = 0; var plays = 0; var songs: [String: Song] = [:]; var artists: [String: Star] = [:] }

    struct Album { var title: String; var artist: String; var cover: String; var seconds: Double = 0; var plays = 0 }
    /// Every month together, by time listened: what your profile shows and shares.
    struct AllTime { var seconds: Double = 0; var songs: [Song] = []; var artists: [Star] = []; var albums: [Album] = [] }

    struct Summary {
        let key: String, name: String, minutes: Int, plays: Int
        let songs: [Song], artists: [Star], songCount: Int, artistCount: Int
    }

    private var months: [String: Month] = [:]
    private let file = Files.support.appendingPathComponent("orbit.json")
    private var id = ""
    private var last: Double = -1
    private var heard: Double = 0
    private var counted = false
    private var changed = Date.distantFuture

    private init() {
        if let d = try? Data(contentsOf: file), let m = try? JSONDecoder().decode([String: Month].self, from: d) { months = m }
    }

    static func key(_ date: Date = Date()) -> String {
        let c = Calendar.current.dateComponents([.year, .month], from: date)
        return String(format: "%04d-%02d", c.year ?? 2000, c.month ?? 1)
    }

    static func name(_ key: String) -> String {
        let parts = key.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 2, let date = Calendar.current.date(from: DateComponents(year: parts[0], month: parts[1], day: 1)) else { return key }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US")
        f.dateFormat = "LLLL yyyy"
        return f.string(from: date)
    }

    /// Called while the song moves, with where it is.
    func tick(_ t: Track?, at position: Double) {
        guard let t else { return }
        if t.id != id || (position < 2 && last > 20) {
            id = t.id
            heard = 0
            counted = false
            last = -1
        }
        let step = position - last
        last = position
        guard step > 0, step < 1.5 else { return }
        let k = Orbit.key()
        var m = months[k] ?? Month()
        let artist = t.mainArtist.isEmpty ? "Unknown artist" : t.mainArtist
        m.seconds += step
        m.songs[t.id, default: Song(track: t)].seconds += step
        m.artists[artist, default: Star(name: artist, id: t.artistId, cover: t.cover)].seconds += step
        heard += step
        var now = false
        if !counted && heard >= Orbit.countsAfter {
            counted = true
            now = true
            m.plays += 1
            m.songs[t.id]?.plays += 1
            m.artists[artist]?.plays += 1
        }
        if m.songs.count > 500 {
            let keep = Set(m.songs.values.sorted { $0.seconds > $1.seconds }.prefix(400).map(\.track.id))
            m.songs = m.songs.filter { keep.contains($0.key) }
        }
        months[k] = m
        if changed == .distantFuture { changed = Date() }
        if now || Date().timeIntervalSince(changed) > 30 { save() }
    }

    func save() {
        changed = .distantFuture
        if let d = try? JSONEncoder().encode(months) { try? d.write(to: file, options: .atomic) }
    }

    var keys: [String] { months.filter { $0.value.seconds > 0 }.keys.sorted(by: >) }

    func allTime(top: Int) -> AllTime {
        var songs: [String: Song] = [:]
        var stars: [String: Star] = [:]
        var albums: [String: Album] = [:]
        var total: Double = 0
        for m in months.values {
            total += m.seconds
            for s in m.songs.values {
                var a: Song = songs[s.track.id] ?? Song(track: s.track)
                a.seconds += s.seconds
                a.plays += s.plays
                songs[s.track.id] = a
                let who: String = s.track.mainArtist.isEmpty ? "Unknown artist" : s.track.mainArtist
                if !s.track.album.isEmpty {
                    let key: String = who + "|" + s.track.album
                    var al: Album = albums[key] ?? Album(title: s.track.album, artist: who, cover: s.track.cover)
                    al.seconds += s.seconds
                    al.plays += s.plays
                    albums[key] = al
                }
            }
            for a in m.artists.values {
                var b: Star = stars[a.name] ?? Star(name: a.name, id: a.id, cover: a.cover)
                b.seconds += a.seconds
                b.plays += a.plays
                stars[a.name] = b
            }
        }
        let topSongs: [Song] = Array(songs.values.sorted { $0.seconds > $1.seconds }.prefix(top))
        let topStars: [Star] = Array(stars.values.sorted { $0.seconds > $1.seconds }.prefix(top))
        let topAlbums: [Album] = Array(albums.values.sorted { $0.seconds > $1.seconds }.prefix(top))
        return AllTime(seconds: total, songs: topSongs, artists: topStars, albums: topAlbums)
    }

    func summary(_ key: String) -> Summary? {
        guard let m = months[key] else { return nil }
        let songs = m.songs.values.sorted { $0.plays != $1.plays ? $0.plays > $1.plays : $0.seconds > $1.seconds }
        let stars = m.artists.values.sorted { $0.plays != $1.plays ? $0.plays > $1.plays : $0.seconds > $1.seconds }
        return Summary(key: key, name: Orbit.name(key), minutes: Int(m.seconds / 60), plays: m.plays,
                       songs: Array(songs.prefix(10)), artists: Array(stars.prefix(6)), songCount: songs.count, artistCount: stars.count)
    }
}

/// The page: a month of listening, lit by the cover of its top song.
struct OrbitRecapView: View {
    @EnvironmentObject private var player: Player
    @EnvironmentObject private var nav: Nav
    @EnvironmentObject private var mood: Mood
    @State private var key = Orbit.shared.keys.first ?? Orbit.key()

    private func plays(_ n: Int) -> String { "\(n) play\(n == 1 ? "" : "s")" }

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 0) {
                if let m = Orbit.shared.summary(key) { month(m) } else { empty }
            }
            .padding(.bottom, Dock.room)
        }
        .buttonStyle(Press())
        .page()
        .onAppear { Orbit.shared.save() }
    }

    private var empty: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Your Orbit").font(.display(34)).foregroundStyle(Ink.text)
            Text("Play some music. Every month, your top songs, artists and minutes show up here.").font(.text(15)).foregroundStyle(Ink.sub)
        }
        .padding(22)
    }

    @ViewBuilder
    private func month(_ m: Orbit.Summary) -> some View {
        let keys = Orbit.shared.keys
        if keys.count > 1 {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(keys.prefix(12), id: \.self) { k in
                        Button { key = k } label: {
                            Text(Orbit.name(k)).font(.text(13, .medium)).foregroundStyle(k == key ? Ink.text : Ink.sub)
                                .padding(.horizontal, 14).padding(.vertical, 9).smoked(18)
                        }
                    }
                }
                .padding(.horizontal, 22)
            }
            .padding(.top, 8)
        }
        hero(m)
        if let top = m.songs.first { champion(top, m) }
        Text("Top songs").font(.display(24)).foregroundStyle(Ink.text).padding(.horizontal, 22).padding(.top, 30).padding(.bottom, 10)
        ForEach(Array(m.songs.enumerated()), id: \.offset) { i, s in
            Button { player.play(m.songs.map(\.track), at: i, from: nil) } label: { songRow(i, s) }
        }
        Text("Top artists").font(.display(24)).foregroundStyle(Ink.text).padding(.horizontal, 22).padding(.top, 30).padding(.bottom, 12)
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)], spacing: 18) {
            ForEach(Array(m.artists.enumerated()), id: \.offset) { i, a in
                Button { if a.id != 0 { nav.open(Ref(kind: .artist, key: String(a.id), title: a.name)) } } label: { star(i, a) }
            }
        }
        .padding(.horizontal, 22)
    }

    private func hero(_ m: Orbit.Summary) -> some View {
        let shape = RoundedRectangle(cornerRadius: Ink.corner(28), style: .continuous)
        let now = key == Orbit.key()
        let hours = m.minutes >= 120 ? " That's about \(m.minutes / 60) hours." : ""
        return VStack(alignment: .leading, spacing: 0) {
            Text("YOUR ORBIT · \(m.name.uppercased())\(now ? " SO FAR" : "")").font(.text(11, .semibold)).kerning(2).foregroundStyle(.white.opacity(0.75))
            Text(m.minutes.formatted()).font(.text(76, .bold)).kerning(-3).foregroundStyle(.white).padding(.top, 14)
            Text("minutes of music").font(.text(17, .semibold)).foregroundStyle(.white)
            Text("\(plays(m.plays)) across \(m.songCount) song\(m.songCount == 1 ? "" : "s") and \(m.artistCount) artist\(m.artistCount == 1 ? "" : "s").\(hours)").font(.text(14)).foregroundStyle(.white.opacity(0.8)).padding(.top, 10)
            Button { player.play(m.songs.map(\.track), at: 0, from: Ref(kind: .picks, key: "orbit", title: "Your Orbit · \(m.name)")) } label: {
                Label("Play your top songs", systemImage: "play.fill").font(.text(15, .semibold)).foregroundStyle(.black)
                    .padding(.horizontal, 20).frame(height: 46).background(.white, in: Capsule())
            }
            .padding(.top, 20)
        }
        .padding(.horizontal, 24).padding(.vertical, 28)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            ZStack {
                Theme.now.solid
                if let c = m.songs.first?.track.cover { Cover(address: c).blur(radius: 50).scaleEffect(1.4) }
                LinearGradient(colors: [.black.opacity(0.25), .black.opacity(0.6)], startPoint: .top, endPoint: .bottom)
            }
        }
        .clipShape(shape)
        .padding(.horizontal, 22).padding(.top, 14)
    }

    private func champion(_ top: Orbit.Song, _ m: Orbit.Summary) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Your song of the month").font(.display(24)).foregroundStyle(Ink.text)
            Button { player.play(m.songs.map(\.track), at: 0, from: nil) } label: {
                HStack(spacing: 16) {
                    Cover(address: top.track.cover).frame(width: 104, height: 104).clipShape(RoundedRectangle(cornerRadius: Ink.corner(14), style: .continuous))
                    VStack(alignment: .leading, spacing: 4) {
                        Text(top.track.title).font(.display(22)).foregroundStyle(Ink.text).lineLimit(2).multilineTextAlignment(.leading)
                        Text(top.track.artist).font(.text(14)).foregroundStyle(Ink.sub).lineLimit(1)
                        Text("\(plays(top.plays)) · \(Int(top.seconds / 60)) min").font(.text(12, .semibold)).foregroundStyle(Theme.now.ink)
                            .padding(.horizontal, 10).padding(.vertical, 4).background(mood.accent, in: Capsule()).padding(.top, 6)
                    }
                    Spacer(minLength: 0)
                }
                .padding(14).smoked(22)
            }
        }
        .padding(.horizontal, 22).padding(.top, 30)
    }

    private func songRow(_ i: Int, _ s: Orbit.Song) -> some View {
        HStack(spacing: 12) {
            Text("\(i + 1)").font(.text(15, .semibold)).foregroundStyle(Ink.sub).frame(width: 26)
            Cover(address: s.track.thumb).frame(width: 48, height: 48).clipShape(RoundedRectangle(cornerRadius: Ink.corner(6)))
            VStack(alignment: .leading, spacing: 2) {
                Text(s.track.title).font(.text(15, .medium)).foregroundStyle(Ink.text).lineLimit(1)
                Text(s.track.artist).font(.text(12)).foregroundStyle(Ink.sub).lineLimit(1)
            }
            Spacer(minLength: 8)
            Text(plays(s.plays)).font(.text(12)).foregroundStyle(Ink.sub)
        }
        .padding(.horizontal, 22).padding(.vertical, 7).contentShape(Rectangle())
    }

    private func star(_ i: Int, _ a: Orbit.Star) -> some View {
        VStack(spacing: 6) {
            Cover(address: a.cover, icon: "person.fill").aspectRatio(1, contentMode: .fit).clipShape(Circle())
            Text("\(i + 1). \(a.name)").font(.text(13, .semibold)).foregroundStyle(Ink.text).lineLimit(1)
            Text(plays(a.plays)).font(.text(11)).foregroundStyle(Ink.sub)
        }
    }
}
