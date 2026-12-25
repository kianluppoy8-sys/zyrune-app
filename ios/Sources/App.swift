import SwiftUI

@main
struct ZyruneApp: App {
    var body: some Scene {
        WindowGroup {
            Root()
                .environmentObject(Player.shared)
                .environmentObject(Player.shared.clock)
                .environmentObject(Library.shared)
                .environmentObject(Mood.shared)
                .environmentObject(Whereabouts.shared)
                .environmentObject(Nav.shared)
                .environmentObject(ThemeStore.shared)
                .environmentObject(SoundStore.shared)
        }
    }
}

enum Tab: String, CaseIterable {
    case home = "Home", browse = "Browse", library = "Library"
    var symbol: String {
        switch self {
        case .home: return "house.fill"
        case .browse: return "music.note"
        case .library: return "books.vertical.fill"
        }
    }
}

/// Pages that aren't music.
enum Screen: Hashable { case search, recents, themes, settings, about, importer, orbit, addSongs(String), profile(String), together, shared(String) }

/// Where you are in the app: each tab keeps its own trail.
@MainActor
final class Nav: ObservableObject {
    static let shared = Nav()
    enum Sheet: String, Identifiable { case player, lyrics, queue; var id: String { rawValue } }
    enum Naming { case create([Track]), rename(UserPlaylist) }

    @Published var tab = Tab.home
    @Published var home = NavigationPath()
    @Published var browse = NavigationPath()
    @Published var library = NavigationPath()
    @Published var showPlayer = false
    @Published var playerPage = Sheet.player
    @Published var naming: Naming?
    @Published var toTop = 0
    @Published var homeScrolled = false     // the song in the middle of Home is out of sight

    func push(_ v: some Hashable) {
        showPlayer = false
        switch tab {
        case .home: home.append(v)
        case .browse: browse.append(v)
        case .library: library.append(v)
        }
    }

    func open(_ r: Ref) { push(r) }

    /// The song knows its main artist's id; anyone else (and imported songs) is looked up by name.
    func openArtist(_ name: String, of t: Track) {
        if t.artistId != 0 && name == t.mainArtist { return open(Ref(kind: .artist, key: String(t.artistId), title: name)) }
        Task {
            if let a = await Catalog.shared.findArtist(name) { open(a.ref) } else { Library.shared.notice = "Couldn't find \(name)" }
        }
    }

    func select(_ t: Tab) {
        guard t == tab else { return tab = t }
        toTop += 1
        switch t {
        case .home: home = NavigationPath()
        case .browse: browse = NavigationPath()
        case .library: library = NavigationPath()
        }
    }

    func openPlayer(_ page: Sheet = .player) {
        playerPage = page
        showPlayer = true
    }
}

struct Root: View {
    @EnvironmentObject private var nav: Nav
    @EnvironmentObject private var player: Player
    @EnvironmentObject private var library: Library
    @EnvironmentObject private var mood: Mood
    @EnvironmentObject private var whereabouts: Whereabouts
    @EnvironmentObject private var themes: ThemeStore
    @Environment(\.scenePhase) private var phase
    @State private var name = ""
    @State private var fresh: String?

    private var trails: some View {
        ZStack {
            trail(.home, $nav.home, OrbitView()).opacity(nav.tab == .home ? 1 : 0).allowsHitTesting(nav.tab == .home)
            trail(.browse, $nav.browse, BrowseView()).opacity(nav.tab == .browse ? 1 : 0).allowsHitTesting(nav.tab == .browse)
            trail(.library, $nav.library, LibraryView()).opacity(nav.tab == .library ? 1 : 0).allowsHitTesting(nav.tab == .library)
        }
    }

    var body: some View {
        GeometryReader { g in
            if deskWide(g.size) {
                ZStack {
                    Theme.now.sky[1].ignoresSafeArea()
                    DeskLayout(pages: trails)
                }
            } else {
                phone
            }
        }
        .modifier(RootChrome(name: $name, fresh: $fresh, save: saveName, title: namingTitle))
    }

    private var phone: some View {
        ZStack(alignment: .bottom) {
            Theme.now.sky[1].ignoresSafeArea()
            trails
            VStack(spacing: 10) {
                if let n = library.notice {
                    Text(n).font(.text(14, .semibold)).foregroundStyle(Ink.solid).lineLimit(2)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(14)
                        .background(Ink.text, in: RoundedRectangle(cornerRadius: 12))
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                        .task(id: n) {
                            try? await Task.sleep(nanoseconds: 2_400_000_000)
                            if !Task.isCancelled { library.notice = nil }
                        }
                }
                Dock()
            }
            .padding(.horizontal, 12).padding(.bottom, 4)
            .animation(.easeOut(duration: 0.25), value: library.notice)
        }
    }

    private var namingTitle: String {
        if case .rename = nav.naming { return "Rename playlist" }
        return "Name your playlist"
    }

    private func saveName() {
        switch nav.naming {
        case .create(let tracks): library.create(name, with: tracks)
        case .rename(let p): library.rename(p.id, name)
        case nil: break
        }
        name = ""
        nav.naming = nil
    }

    private func trail(_ tab: Tab, _ path: Binding<NavigationPath>, _ first: some View) -> some View {
        NavigationStack(path: path) {
            first
                .background(Wash())
                .toolbar(.hidden, for: .navigationBar)
                .navigationDestination(for: Ref.self) { RefPage(ref: $0) }
                .navigationDestination(for: Screen.self) { s in
                    switch s {
                    case .search: SearchView()
                    case .recents: RecentsView()
                    case .themes: ThemesView()
                    case .settings: SettingsView()
                    case .importer: ImportView()
                    case .addSongs(let id): AddSongsView(playlist: id)
                    case .about: AboutView()
                    case .orbit: OrbitRecapView()
                    case .profile(let id): ProfileView(friendId: id)
                    case .together: TogetherView()
                    case .shared(let id): if id.isEmpty { SharedListView() } else { SharedPlaylistView(id: id) }
                    }
                }
        }
        .environment(\.ownerTab, tab)
    }
}

/// What Root does around either layout: theme, sheets, alerts, links and start-up work.
private struct RootChrome: ViewModifier {
    @EnvironmentObject private var nav: Nav
    @EnvironmentObject private var player: Player
    @EnvironmentObject private var mood: Mood
    @EnvironmentObject private var whereabouts: Whereabouts
    @EnvironmentObject private var themes: ThemeStore
    @Environment(\.scenePhase) private var phase
    @Binding var name: String
    @Binding var fresh: String?
    let save: () -> Void
    let title: String

    func body(content: Content) -> some View {
        content
        .id(themes.version)     // a new theme draws everything again
        .ignoresSafeArea(.keyboard)
        .font(.text(17)).fontDesign(Theme.now.body.whole)
        .tint(Ink.text)
        .preferredColorScheme(Theme.now.light ? .light : .dark)
        .fullScreenCover(isPresented: $nav.showPlayer) { PlayerView().font(.text(17)).fontDesign(Theme.now.body.whole) }
        .alert(title, isPresented: Binding(get: { nav.naming != nil }, set: { if !$0 { nav.naming = nil } })) {
            TextField("Name", text: $name)
            Button("Cancel", role: .cancel) { name = "" }
            Button("Save") { save() }
        }
        .onAppear {
            #if DEBUG
            // for the build's screenshots: -page settings, -tab library, -theme neon
            let d = UserDefaults.standard
            if let id = d.string(forKey: "theme"), let t = Theme.all.first(where: { $0.id == id }) { themes.use(t) }
            if let t = d.string(forKey: "tab").flatMap({ Tab(rawValue: $0.capitalized) }) { nav.tab = t }
            // -discordtest 1: opens Discord's SDK at once, so the build can see that it loads
            if d.bool(forKey: "discordtest") { print("[discord] SDK opens: \(zy_discord_available() == 1)") }
            // -orientation landscape: an iPad turned sideways
            if d.string(forKey: "orientation") == "landscape",
               let scene = UIApplication.shared.connectedScenes.first(where: { $0 is UIWindowScene }) as? UIWindowScene {
                scene.requestGeometryUpdate(.iOS(interfaceOrientations: .landscapeRight))
            }
            switch d.string(forKey: "page") {
            case "artist": nav.open(Ref(kind: .artist, key: "27", title: "Daft Punk"))
            case "themes": nav.push(Screen.themes)
            case "settings": nav.push(Screen.settings)
            case "importer": nav.push(Screen.importer)
            default: break
            }
            #endif
        }
        .onChange(of: phase) { p in p == .active ? whereabouts.start() : whereabouts.stop() }
        .task { Social.shared.startAuto() }
        .task(id: Social.shared.me?.id ?? "") { if Social.shared.me != nil { try? await Together.shared.loadMine() } }
        .task { fresh = await Update.check() }
        .alert("ZYRUNE \(fresh ?? "") is out", isPresented: Binding(get: { fresh != nil }, set: { if !$0 { fresh = nil } })) {
            Button("Later", role: .cancel) {}
            Button("How to install") { UIApplication.shared.open(Update.page) }
        } message: {
            Text("Install the new ZYRUNE.ipa with Sideloadly or AltStore, as before. Your playlists stay.")
        }
        .onOpenURL { url in
            // an invite to a shared playlist: zyrune://join?code=…
            if url.host == "join" {
                Together.pendingCode = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "code" }?.value ?? ""
                nav.push(Screen.shared(""))
            } else if url.host != "discord" && url.host != "lastfm" { Transfer.open(url) }   // those sign-ins come back through their own sheets
        }
        .task(id: player.current?.cover) { await mood.follow(player.current) }
    }
}

/// One low glass bar: the song that's playing and the tabs. At the top of Home the song is already in the
/// middle of the screen, so it only moves down here once that has scrolled away.
struct Dock: View {
    static let room: CGFloat = 150
    @EnvironmentObject private var nav: Nav
    @EnvironmentObject private var player: Player
    @EnvironmentObject private var mood: Mood

    private var mini: Bool {
        let home: Bool = nav.tab == .home && nav.home.isEmpty
        return player.current != nil && (!home || nav.homeScrolled)
    }

    var body: some View {
        VStack(spacing: 0) {
            if mini { MiniPlayer().transition(.offset(y: 14).combined(with: .opacity)) }
            HStack {
                ForEach(Tab.allCases, id: \.self) { t in
                    Button { nav.select(t) } label: {
                        VStack(spacing: 4) {
                            Image(systemName: t.symbol).font(.system(size: 19))
                            Text(t.rawValue).font(.text(11, .medium))
                            Capsule().fill(mood.accent).frame(width: 16, height: 2).opacity(nav.tab == t ? 1 : 0)
                        }
                        .foregroundStyle(nav.tab == t ? Ink.text : Ink.sub)
                        .frame(maxWidth: .infinity).frame(height: 60)
                    }
                    .buttonStyle(Press())
                }
            }
        }
        .smoked(22, shine: true)
        .animation(.spring(response: 0.4, dampingFraction: 0.85), value: mini)
    }
}

private struct MiniPlayer: View {
    @EnvironmentObject private var nav: Nav
    @EnvironmentObject private var player: Player
    @EnvironmentObject private var clock: Clock
    @EnvironmentObject private var mood: Mood

    var body: some View {
        if let t = player.current {
            VStack(spacing: 6) {
                HStack(spacing: 12) {
                    Cover(address: t.thumb).frame(width: 44, height: 44).clipShape(RoundedRectangle(cornerRadius: 6))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(t.title).font(.text(14, .semibold)).foregroundStyle(Ink.text).lineLimit(1)
                        Text(player.error ?? t.artist).font(.text(12)).foregroundStyle(player.error == nil ? Ink.sub : Color.red).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    Button { player.toggle() } label: { PlayDisc(playing: player.playing, loading: player.loading, size: 42) }.buttonStyle(Press())
                }
                GeometryReader { g in
                    Capsule().fill(Ink.text.opacity(0.14))
                    Capsule().fill(mood.accent).frame(width: g.size.width * (player.length > 0 ? min(1, clock.position / player.length) : 0))
                }
                .frame(height: 2)
            }
            .padding(.horizontal, 10).padding(.top, 10)
            .contentShape(Rectangle())
            .onTapGesture { nav.openPlayer() }
        }
    }
}
