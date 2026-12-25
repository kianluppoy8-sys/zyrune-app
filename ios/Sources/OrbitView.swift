import SwiftUI
import UIKit

/// One circle in the orbit: a song, or an artist from the playlist that's playing.
private struct Moon: Identifiable {
    let id: String
    let label: String
    let track: Track
    let artist: Bool
    let act: () -> Void
}

/// Home: the song that's playing in the middle, songs you might want next circling it, and
/// everything else one scroll below.
struct OrbitView: View {
    enum Pool: String { case now, you, near, saved, trending }

    @EnvironmentObject private var player: Player
    @EnvironmentObject private var library: Library
    @EnvironmentObject private var whereabouts: Whereabouts
    @EnvironmentObject private var nav: Nav
    @EnvironmentObject private var mood: Mood

    @State private var pool: Pool = Library.shared.played.isEmpty ? .trending : .you
    @State private var picks: [Pool: Picks] = [:]
    @State private var trouble: [Pool: String] = [:]
    @State private var attempt = 0
    @State private var feed: HomeFeed?
    @State private var moved = false        // the page has been scrolled at all

    var body: some View {
        GeometryReader { geo in
            ScrollViewReader { scroll in
                ScrollView(showsIndicators: false) {
                    VStack(spacing: 0) {
                        sky(compact: geo.size.height < 680).frame(height: geo.size.height - 78).id("top")
                        // at rest this sits behind the bar, so it only shows itself once you scroll
                        VStack(spacing: 0) { below }
                            .padding(.bottom, Dock.room)
                            .opacity(moved ? 1 : 0)
                            .animation(.easeOut(duration: 0.25), value: moved)
                    }
                    .background(watch(geo.size.height * 0.42))
                }
                .coordinateSpace(name: "home")
                .onChange(of: nav.toTop) { _ in withAnimation { scroll.scrollTo("top", anchor: .top) } }
            }
        }
        .task(id: loadKey) { await load() }
        .task { feed = try? await Catalog.shared.feed() }
        .onChange(of: player.source) { s in
            // playing from Orbit's own picks keeps them in view; a playlist takes over
            if let s, s.kind != .picks, !(active == .saved && s.kind == .liked) { pool = .now }
        }
    }

    /// Tells the bar below when the song in the middle has scrolled away.
    private func watch(_ far: CGFloat) -> some View {
        GeometryReader { g in
            let top: CGFloat = g.frame(in: .named("home")).minY
            let gone: Bool = top < -far
            let begun: Bool = top < -12
            Color.clear
                .onAppear {
                    nav.homeScrolled = gone
                    moved = begun
                }
                .onChange(of: begun) { v in moved = v }
                .onChange(of: gone) { v in nav.homeScrolled = v }
        }
    }

    // MARK: the orbit

    private var active: Pool { pool == .now && player.source == nil ? .you : pool }
    private var byArtist: Bool { player.upNext.unique { $0.mainArtist.lowercased() }.count > 1 }

    private var why: String {
        switch active {
        case .now:
            let name = player.source?.title ?? "your music"
            if player.upNext.isEmpty { return "That's the last song in \(name)" }
            return byArtist ? "Artists in \(name) · tap to play, hold to open" : "Up next from \(name)"
        case .saved: return library.liked.isEmpty ? "Tap the heart on a song and it'll circle here" : "Songs you saved"
        case .near where !whereabouts.on: return "Tap to turn on location. It's only checked while ZYRUNE is open."
        case .near where whereabouts.denied: return "Location is blocked. You can allow it in Settings › ZYRUNE."
        case .near where whereabouts.place == nil: return "Finding where you are…"
        case .you where library.played.isEmpty: return "Play a few songs and your picks will show up here"
        default:
            if let t = trouble[active] { return t + " Tap to retry." }
            return picks[active]?.why ?? "Finding songs…"
        }
    }

    private var songs: [Track] {
        switch active {
        case .now: return player.upNext
        case .saved: return library.liked
        default: return picks[active]?.tracks ?? []
        }
    }

    private var moons: [Moon] {
        if active == .now {
            let rest = Array(player.queue.enumerated().dropFirst(player.index + 1))
            let pick = byArtist ? rest.unique { $0.element.mainArtist.lowercased() } : rest.unique { $0.element.id }
            return pick.prefix(6).map { i, t in
                Moon(id: t.id, label: byArtist ? t.mainArtist : t.title, track: t, artist: byArtist) { player.jump(to: i) }
            }
        }
        let all = songs, ref = Ref(kind: .picks, key: active.rawValue, title: "your picks")
        return all.unique(\.id).filter { $0.id != player.current?.id }.prefix(6).map { t in
            Moon(id: t.id, label: t.title, track: t, artist: false) {
                player.play(all, at: all.firstIndex { $0.id == t.id } ?? 0, from: active == .saved ? .liked : ref)
            }
        }
    }

    private func find(_ height: CGFloat) -> some View {
        Button { nav.push(Screen.search) } label: {
            Label("find music", systemImage: "magnifyingglass").font(.text(15)).foregroundStyle(Ink.sub)
                .frame(maxWidth: .infinity).frame(height: height).smoked(24, shine: true)
        }
        .buttonStyle(Press())
    }

    /// On short screens the search bar moves up beside the logo, and everything around the orbit tightens.
    private func sky(compact: Bool) -> some View {
        let center = player.current ?? songs.first
        return VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image("Logo").resizable().frame(width: 34, height: 34)
                DiscordChip(short: compact)
                if compact { find(42) } else { Spacer() }
                Menu {
                    Button { nav.push(Screen.themes) } label: { Label("Themes", systemImage: "paintpalette") }
                    Button { nav.push(Screen.recents) } label: { Label("Recents", systemImage: "clock") }
                    Button { nav.open(.downloads) } label: { Label("Downloads", systemImage: "arrow.down.circle") }
                    Button { nav.push(Screen.together) } label: { Label("Listen Together", systemImage: "person.2.wave.2") }
                    Button { nav.push(Screen.shared("")) } label: { Label("Shared playlists", systemImage: "person.2.crop.square.stack") }
                    Button { nav.push(Screen.importer) } label: { Label("Import from Spotify", systemImage: "square.and.arrow.down") }
                    Button { nav.push(Screen.settings) } label: { Label("Settings", systemImage: "gearshape") }
                } label: {
                    VStack(alignment: .trailing, spacing: 6) {
                        Capsule().frame(width: 24, height: 1.5)
                        Capsule().frame(width: 15, height: 1.5)
                    }
                    .foregroundStyle(Ink.text).frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .accessibilityLabel("Menu")
            }
            .padding(.horizontal, 20)

            if !compact { find(48).padding(.horizontal, 20).padding(.top, 6) }

            chips.padding(.top, compact ? 4 : 10)

            Button(action: tapWhy) {
                Text(why).font(.text(12)).foregroundStyle(Ink.sub).multilineTextAlignment(.center).lineLimit(compact ? 1 : 2)
                    .frame(maxWidth: .infinity, minHeight: compact ? 18 : 34)
            }
            .padding(.horizontal, 30).padding(.top, 4)

            Ring(center: center, moons: moons, idle: songs)

            VStack(spacing: 2) {
                Text(center?.title ?? " ").font(.display(compact ? 20 : 25)).foregroundStyle(Ink.text).lineLimit(1)
                    .contentShape(Rectangle()).onTapGesture { if player.current != nil { nav.openPlayer() } }
                if let e = player.error { Text(e).font(.text(13)).foregroundStyle(.red).lineLimit(2) }
                else if let center { ArtistName(track: center, size: 13) }
            }
            .padding(.horizontal, compact ? 18 : 30).frame(minHeight: compact ? 46 : 60)

            controls.frame(height: compact ? 46 : 56).opacity(player.current == nil ? 0 : 1)
        }
    }

    private var chips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 2) {
                if player.source != nil { chip(.now, "Playing") }
                chip(.you, "For you")
                chip(.near, whereabouts.place?.label ?? "Nearby")
                chip(.saved, "Saved")
                chip(.trending, "Trending")
            }
            .padding(.horizontal, 14)
        }
    }

    private func chip(_ s: Pool, _ label: String) -> some View {
        Button { pool = s } label: {
            Text(label).font(.text(13, .medium)).foregroundStyle(active == s ? Ink.text : Ink.sub)
                .padding(.horizontal, 13).padding(.vertical, 9)
                .background(Ink.text.opacity(active == s ? 0.13 : 0), in: RoundedRectangle(cornerRadius: Ink.corner(18)))
        }
        .buttonStyle(Press())
    }

    private var controls: some View {
        HStack(spacing: 12) {
            icon("backward.end.fill", "Previous", Ink.text) { player.previous() }
            if let t = player.current {
                icon("heart.fill", library.isLiked(t) ? "Saved" : "Save", library.isLiked(t) ? mood.accent : Ink.sub) { library.toggleLike(t) }
            }
            icon("quote.bubble", "Lyrics", Ink.sub) { nav.openPlayer(.lyrics) }
            icon("forward.end.fill", "Next", Ink.text) { player.next() }
        }
    }

    private func icon(_ symbol: String, _ label: String, _ color: Color, _ act: @escaping () -> Void) -> some View {
        Button(action: act) { Image(systemName: symbol).font(.system(size: 22)).foregroundStyle(color).frame(width: 50, height: 50) }
            .buttonStyle(Press()).accessibilityLabel(label)
    }

    // MARK: loading

    private var loadKey: String {
        let artists = library.played.prefix(12).map(\.artist).unique { $0 }.joined(separator: "|")
        return "\(active.rawValue)#\(attempt)#\(active == .you ? artists : "")#\(active == .near ? whereabouts.place?.label ?? "" : "")"
    }

    private func load() async {
        let s = active
        do {
            switch s {
            case .you where !library.played.isEmpty: picks[s] = try await Suggest.forYou(library.played)
            case .near: if let p = whereabouts.place { picks[s] = try await Suggest.around(p) }
            case .trending:
                // YouTube Music's chart for this country, else the catalogue's global chart
                let here = await YouTube.shared.popular(Locale.current.region?.identifier ?? "US")
                picks[s] = here.tracks.count >= 5 ? Picks(why: here.title, tracks: here.tracks) : Picks(why: "What everyone's playing", tracks: try await Catalog.shared.chartTracks())
            default: break
            }
            trouble[s] = nil
        } catch {
            if !Task.isCancelled && picks[s] == nil { trouble[s] = error.localizedDescription }
        }
    }

    private func tapWhy() {
        if active == .near && (!whereabouts.on || whereabouts.denied) { whereabouts.turn(true) }
        else if trouble[active] != nil { attempt += 1 }
    }

    // MARK: below the orbit

    private var quick: [Ref] {
        let mine = [Ref.liked] + library.playlists.map(\.ref) + library.recent
        let more = feed?.playlists.map(\.ref) ?? []
        return Array((mine + more).unique(\.id).prefix(6))
    }

    @ViewBuilder private var below: some View {
        SectionTitle(text: "Jump back in", above: 8)
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible())], spacing: 10) {
            ForEach(quick) { r in
                NavigationLink(value: r) {
                    HStack(spacing: 10) {
                        RefArt(ref: r).frame(width: 56, height: 56).clipShape(RoundedRectangle(cornerRadius: r.kind == .artist ? 28 : 10))
                        Text(r.title).font(.text(13, .medium)).foregroundStyle(Ink.text).lineLimit(2).multilineTextAlignment(.leading)
                        Spacer(minLength: 0)
                    }
                    .smoked(10)
                }
                .buttonStyle(Press())
            }
        }
        .padding(.horizontal, 22)
        Shelf(title: "Recently played", refs: library.recent)
        if let feed {
            Shelf(title: "Playlists for you", refs: feed.playlists.map(\.ref))
            SectionTitle(text: "Trending now")
            ForEach(Array(feed.tracks.prefix(6).enumerated()), id: \.element.id) { i, t in
                SongRow(track: t, number: i + 1) { player.play(feed.tracks, at: i, from: Genre(id: 0, name: "", picture: "").chart) }
            }
            Shelf(title: "Artists", refs: feed.artists.map(\.ref))
            Shelf(title: "New albums", refs: feed.albums.map(\.ref))
            HomeMore(artists: feed.artists)
            Text("Catalogue by Deezer. Audio from YouTube. Lyrics from LRCLIB.").font(.text(11)).foregroundStyle(Ink.sub).padding(24)
        }
    }
}

/// The circles. They turn slowly while music plays, and stand still with Reduce Motion on.
private struct Ring: View {
    let center: Track?
    let moons: [Moon]
    let idle: [Track]
    @EnvironmentObject private var player: Player
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var turned = 0.0            // how far it had turned when it last stopped
    @State private var since: Date?

    var body: some View {
        GeometryReader { g in
            // every size follows from the room there is, so the circles never run into each other
            let moon: CGFloat = min(60, max(34, g.size.height * 0.17))
            let named: Bool = g.size.height >= 250
            let foot: CGFloat = named ? 18 : 0
            let half: CGFloat = (moon + foot) / 2
            let rx: CGFloat = max(60, min(300, g.size.width / 2 - 44))
            let ry: CGFloat = max(30, g.size.height / 2 - half - 2)
            let room: CGFloat = (ry - half - 12) * 2
            let core: CGFloat = max(54, min(340, min(g.size.width * 0.47, room)))
            ZStack {
                ForEach([1.0, 0.81], id: \.self) { k in
                    Ellipse().stroke(Ink.text.opacity(0.1), lineWidth: 1).frame(width: rx * 2 * k, height: ry * 2 * k)
                }
                middle(core)
                TimelineView(.animation(minimumInterval: 1 / 40, paused: since == nil)) { time in
                    let a0 = turned + (since.map { time.date.timeIntervalSince($0) } ?? 0) * 0.07
                    ZStack {
                        ForEach(Array(moons.enumerated()), id: \.element.id) { k, m in
                            let a = a0 + Double(k) / Double(max(1, moons.count)) * 2 * .pi - .pi / 2
                            MoonView(moon: m, size: moon, named: named).offset(x: cos(a) * rx, y: sin(a) * ry)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(width: g.size.width, height: g.size.height)
        }
        .onAppear { spin(player.playing && !still) }
        .onChange(of: player.playing) { p in spin(p && !still) }
    }

    private func spin(_ on: Bool) {
        if on, since == nil { since = Date() } else if !on, let s = since {
            turned += Date().timeIntervalSince(s) * 0.07
            since = nil
        }
    }

    @ViewBuilder private func middle(_ size: CGFloat) -> some View {
        if let center {
            CenterCover(track: center, size: size) {
                player.current == nil ? player.play(idle, from: Ref(kind: .picks, key: "idle", title: "your picks")) : player.toggle()
            }
        } else {
            ProgressView().tint(Ink.text)
        }
    }
}

/// The song in the middle. Its button fades away while the music plays, leaving the cover to itself;
/// a tap pauses (the cover sinks back and dims), the next one sends it off again with a ring of light.
private struct CenterCover: View {
    let track: Track
    let size: CGFloat
    let act: () -> Void
    @EnvironmentObject private var player: Player
    @EnvironmentObject private var clock: Clock
    @EnvironmentObject private var mood: Mood
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var shown = true         // the button
    @State private var rippled = true       // the ring of light has run its course
    @State private var taps = 0

    private var part: Double { player.length > 0 && player.current != nil ? min(1, clock.position / player.length) : 0 }

    var body: some View {
        let on = player.playing || player.loading
        Button {
            UIImpactFeedbackGenerator(style: .soft).impactOccurred()
            taps += 1
            act()
        } label: {
            ZStack {
                Circle().fill(mood.accent).frame(width: size * 0.92, height: size * 0.92).blur(radius: 34).opacity(on ? 0.42 : 0.12)
                Circle().stroke(mood.accent, lineWidth: 2).frame(width: size + 16, height: size + 16)
                    .scaleEffect(rippled ? 1.3 : 1).opacity(rippled ? 0 : 0.8)
                Cover(address: track.cover).frame(width: size, height: size)
                    .overlay(Color.black.opacity(on ? (shown ? 0.16 : 0) : 0.34))
                    .saturation(on ? 1 : 0.6)
                    .clipShape(Circle())
                    .scaleEffect(on ? 1 : 0.93)
                Circle().stroke(Ink.text.opacity(0.12), lineWidth: 3).frame(width: size + 16, height: size + 16)
                Circle().trim(from: 0, to: part).stroke(mood.accent, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(-90)).frame(width: size + 16, height: size + 16)
                glass(on).scaleEffect(shown ? 1 : 1.25).opacity(shown ? 1 : 0)
            }
            .animation(.spring(response: 0.5, dampingFraction: 0.72), value: on)
        }
        .buttonStyle(Press())
        .accessibilityLabel(on ? "Pause" : "Play")
        .task(id: "\(player.playing)\(player.loading)\(taps)") {
            withAnimation(.spring(response: 0.35, dampingFraction: 0.7)) { shown = true }
            guard player.playing, !player.loading else { return }
            try? await Task.sleep(nanoseconds: 1_600_000_000)
            if !Task.isCancelled { withAnimation(.easeInOut(duration: 0.7)) { shown = false } }
        }
        .onChange(of: player.playing) { p in
            guard p, !still else { return }
            rippled = false
            withAnimation(.easeOut(duration: 0.9)) { rippled = true }
        }
    }

    private func glass(_ on: Bool) -> some View {
        let d = min(66, size * 0.62)
        return ZStack {
            Circle().fill(.ultraThinMaterial).environment(\.colorScheme, .dark)
            Circle().stroke(LinearGradient(colors: [.white.opacity(0.6), .white.opacity(0.08)], startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1)
            if player.loading { ProgressView().tint(.white) } else {
                Image(systemName: on ? "pause.fill" : "play.fill").font(.system(size: d * 0.38)).foregroundStyle(.white).offset(x: on ? 0 : d * 0.03)
                    .id(on).transition(.scale(scale: 0.5).combined(with: .opacity))
            }
        }
        .frame(width: d, height: d)
    }
}

private struct MoonView: View {
    let moon: Moon
    let size: CGFloat
    let named: Bool
    @EnvironmentObject private var nav: Nav
    @State private var photo: String?

    var body: some View {
        Button(action: moon.act) {
            VStack(spacing: 4) {
                Cover(address: photo ?? moon.track.thumb).frame(width: size, height: size).clipShape(Circle())
                    .overlay(Circle().stroke(Ink.text.opacity(0.15), lineWidth: 1))
                if named { Text(moon.label).font(.text(10)).foregroundStyle(Ink.sub).lineLimit(1) }
            }
            .frame(width: 78)
        }
        .buttonStyle(Press())
        .contextMenu {
            if moon.artist { Button { nav.openArtist(moon.label, of: moon.track) } label: { Label("Open \(moon.label)", systemImage: "person.crop.circle") } }
            SongMenu(track: moon.track)
        }
        .task(id: moon.label) {
            photo = nil
            guard moon.artist else { return }
            if let a = await Catalog.shared.findArtist(moon.label), !a.pictureSmall.isEmpty { photo = a.pictureSmall }
        }
    }
}
