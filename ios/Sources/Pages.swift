import SwiftUI
import PhotosUI

// MARK: browse and search

struct SearchPill: View {
    @EnvironmentObject private var nav: Nav
    var body: some View {
        Button { nav.push(Screen.search) } label: {
            HStack(spacing: 12) {
                Image(systemName: "magnifyingglass")
                Text("Songs, artists, albums")
                Spacer()
            }
            .font(.text(16)).foregroundStyle(Ink.sub).padding(.horizontal, 18).frame(height: 50).smoked(25)
        }
        .buttonStyle(Press())
    }
}

struct BrowseView: View {
    private let columns = [GridItem(.flexible(), spacing: 12), GridItem(.flexible())]

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 0) {
                Text("Browse").font(.display(34)).foregroundStyle(Ink.text).padding(.horizontal, 22).padding(.top, 14)
                SearchPill().padding(.horizontal, 22).padding(.top, 14)
                SectionTitle(text: "Moods and genres")
                Loading(key: "genres", work: { try await Catalog.shared.genres() }) { genres in
                    LazyVGrid(columns: columns, spacing: 12) {
                        ForEach(genres) { g in
                            NavigationLink(value: g.ref) { plate(g) }.buttonStyle(Press())
                        }
                    }
                    .padding(.horizontal, 22)
                }
            }
            .padding(.bottom, Dock.room)
        }
    }

    private func plate(_ g: Genre) -> some View {
        Color.clear.frame(height: 106)
            .overlay(Cover(address: g.picture))
            .overlay(LinearGradient(colors: [.clear, .black.opacity(0.75)], startPoint: .center, endPoint: .bottom))
            .overlay(alignment: .bottomLeading) { Text(g.name).font(.display(18)).foregroundStyle(.white).lineLimit(2).multilineTextAlignment(.leading).padding(12) }
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

struct SearchView: View {
    @EnvironmentObject private var player: Player
    @EnvironmentObject private var library: Library
    @State private var query = ""
    @State private var result: SearchResult?
    @State private var more: [Track] = []
    @State private var trouble: String?
    @FocusState private var typing: Bool

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 0) {
                if query.trimmingCharacters(in: .whitespaces).isEmpty { past }
                else if let trouble { Trouble(text: trouble) { Task { await run() } } }
                else if let r = result { found(r) }
                else { ProgressView().tint(Ink.text).frame(maxWidth: .infinity).padding(60) }
            }
            .padding(.bottom, Dock.room)
        }
        .scrollDismissesKeyboard(.immediately)
        .page()
        .toolbar {
            ToolbarItem(placement: .principal) {
                HStack {
                    TextField("Songs, artists, albums", text: $query).focused($typing).submitLabel(.search).autocorrectionDisabled()
                        .onSubmit { library.searched(query) }
                    if !query.isEmpty {
                        Button { query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Ink.sub) }.accessibilityLabel("Clear")
                    }
                }
                .frame(maxWidth: .infinity)
            }
        }
        .onAppear { if query.isEmpty { typing = true } }
        .task(id: query) {
            result = nil
            more = []
            trouble = nil
            try? await Task.sleep(nanoseconds: 350_000_000)
            if !Task.isCancelled { await run() }
        }
    }

    private func run() async {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return }
        trouble = nil
        do { result = try await Catalog.shared.search(q) } catch {
            if !Task.isCancelled { trouble = error.localizedDescription }
        }
        // songs only YouTube Music has (remixes, local hits, uploads the catalogue lacks)
        let found = await YouTube.shared.searchSongs(q)
        if Task.isCancelled { return }
        let have = Set((result?.tracks ?? []).map { "\($0.mainArtist.lowercased())|\($0.title.lowercased())" })
        more = found.filter { !have.contains("\($0.mainArtist.lowercased())|\($0.title.lowercased())") }
    }

    @ViewBuilder private var past: some View {
        if !library.searches.isEmpty {
            HStack {
                Text("Recent searches").font(.display(22)).foregroundStyle(Ink.text)
                Spacer()
                Button("Clear") { library.clearSearches() }.font(.text(13)).foregroundStyle(Ink.sub)
            }
            .padding(22)
            ForEach(library.searches, id: \.self) { s in
                Button { query = s } label: {
                    Label(s, systemImage: "clock").foregroundStyle(Ink.text).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 22).padding(.vertical, 12)
                }
                .buttonStyle(Press())
            }
        }
    }

    @ViewBuilder private func found(_ r: SearchResult) -> some View {
        if r.isEmpty {
            Text("Nothing found for “\(query)”").foregroundStyle(Ink.sub).frame(maxWidth: .infinity).padding(60)
        } else {
            if !r.tracks.isEmpty {
                SectionTitle(text: "Songs")
                ForEach(r.tracks.prefix(8)) { t in
                    SongRow(track: t) {
                        library.searched(query)
                        player.playAlone(t)
                    }
                }
            }
            if !more.isEmpty {
                SectionTitle(text: "On YouTube Music")
                ForEach(more.prefix(6)) { t in
                    SongRow(track: t) {
                        library.searched(query)
                        player.playAlone(t)
                    }
                }
            }
            Shelf(title: "Artists", refs: r.artists.map(\.ref))
            Shelf(title: "Albums", refs: r.albums.map(\.ref))
            Shelf(title: "Playlists", refs: r.playlists.map(\.ref))
        }
    }
}

// MARK: library

struct LibraryView: View {
    @EnvironmentObject private var library: Library
    @EnvironmentObject private var nav: Nav
    @State private var show = "All"
    @State private var byName = false

    private func sorted(_ refs: [Ref]) -> [Ref] { byName ? refs.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending } : refs }
    private var savedShown: [Ref] {
        sorted(library.saved.filter { r in
            switch show {
            case "Albums": return r.kind == .album
            case "Artists": return r.kind == .artist
            case "Playlists": return r.kind == .playlist || r.kind == .mix
            default: return true
            }
        })
    }

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text("Library").font(.display(34)).foregroundStyle(Ink.text)
                    Spacer()
                    Button("+ Create") { nav.naming = .create([]) }.font(.text(15, .medium)).foregroundStyle(Ink.text)
                    Button { nav.push(Screen.settings) } label: { Image(systemName: "gearshape").font(.system(size: 19)).foregroundStyle(Ink.text).frame(width: 44, height: 44) }
                        .accessibilityLabel("Settings")
                }
                .padding(.horizontal, 22).padding(.top, 14).padding(.bottom, 12)
                HStack(spacing: 0) {
                    Choices(options: ["All", "Playlists", "Albums", "Artists"], picked: $show)
                    Button { byName.toggle() } label: { Label(byName ? "A–Z" : "Recent", systemImage: "arrow.up.arrow.down").font(.text(12)).foregroundStyle(Ink.sub).padding(.trailing, 22) }
                }
                .padding(.bottom, 8)
                if show == "All" || show == "Playlists" {
                    row(.liked, songs(library.liked.count))
                    row(.downloads, songs(library.downloads.count))
                    ForEach(sorted(library.playlists.map(\.ref))) { r in
                        if let p = library.playlists.first(where: { $0.id == r.key }) {
                            row(r, songs(p.tracks.count)).contextMenu {
                                Button { nav.naming = .rename(p) } label: { Label("Rename", systemImage: "pencil") }
                                Button { sharePlaylist(p, nav) } label: { Label("Share with friends", systemImage: "person.2") }
                                Button(role: .destructive) { library.delete(p.id) } label: { Label("Delete playlist", systemImage: "trash") }
                            }
                        }
                    }
                }
                ForEach(savedShown) { r in
                    row(r, r.kind == .artist ? "Artist" : r.subtitle).contextMenu {
                        Button(role: .destructive) { library.toggleSaved(r) } label: { Label(r.kind == .artist ? "Unfollow" : "Remove from library", systemImage: "minus.circle") }
                    }
                }
                if savedShown.isEmpty && (show == "Albums" || show == "Artists") {
                    Text(show == "Albums" ? "Tap the heart on an album to keep it here." : "Follow an artist to keep them here.").font(.text(14)).foregroundStyle(Ink.sub).padding(30)
                }
                if show == "All" { Shelf(title: "Recently played", refs: library.recent.filter { ![.user, .liked, .downloads].contains($0.kind) }) }
            }
            .padding(.bottom, Dock.room)
        }
    }

    private func songs(_ n: Int) -> String { "\(n) \(n == 1 ? "song" : "songs")" }

    private func row(_ r: Ref, _ line: String) -> some View {
        NavigationLink(value: r) {
            HStack(spacing: 14) {
                RefArt(ref: r).frame(width: 62, height: 62).clipShape(RoundedRectangle(cornerRadius: r.kind == .artist ? 31 : Ink.corner(8)))
                VStack(alignment: .leading, spacing: 3) {
                    Text(r.title).font(.text(16, .medium)).foregroundStyle(Ink.text).lineLimit(1)
                    Text(line).font(.text(12)).foregroundStyle(Ink.sub).lineLimit(1)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.system(size: 13)).foregroundStyle(Ink.sub)
            }
            .padding(.horizontal, 22).padding(.vertical, 8)
        }
        .buttonStyle(Press())
    }
}

struct RecentsView: View {
    @EnvironmentObject private var library: Library
    var body: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 148), spacing: 16)], spacing: 22) { ForEach(library.recent) { Card(ref: $0) } }.padding(22)
            if library.recent.isEmpty { Text("What you play will show up here.").foregroundStyle(Ink.sub).padding(40) }
        }
        .safeAreaInset(edge: .bottom) { Color.clear.frame(height: Dock.room) }
        .page().navigationTitle("Recents")
    }
}

struct AboutView: View {
    var body: some View {
        VStack(spacing: 14) {
            Image("Logo").resizable().frame(width: 110, height: 110)
            Text("ZYRUNE").font(.display(30)).foregroundStyle(Ink.text)
            Text("Version \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0")")
            Text("Catalogue by Deezer. Audio from YouTube. Lyrics from LRCLIB.\n\nYour favorites, playlists and history stay on this iPhone, and are backed up to your Discord account if you connect one.").multilineTextAlignment(.center)
            VStack(spacing: 4) {
                Text("Made by").font(.text(13, .semibold)).foregroundStyle(Ink.text)
                Text("Zh3n · Lead developer")
                Text("iyxei · Developer")
                Text("wayne · Developer")
            }
            .padding(.top, 10)
        }
        .font(.text(14)).foregroundStyle(Ink.sub).padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity).page()
    }
}

// MARK: collections

/// Any page you can open from a card.
struct RefPage: View {
    let ref: Ref
    @EnvironmentObject private var library: Library

    var body: some View {
        let id = Int(ref.key) ?? 0
        switch ref.kind {
        case .liked: SongsPage(ref: ref, info: "Songs you saved", tracks: library.liked)
        case .downloads: SongsPage(ref: ref, info: "On this iPhone", tracks: library.downloads.map(\.track))
        case .user:
            if let p = library.playlists.first(where: { $0.id == ref.key }) { SongsPage(ref: p.ref, info: "Your playlist", tracks: p.tracks, playlist: p) }
            else { Text("This playlist was deleted.").foregroundStyle(Ink.sub).frame(maxWidth: .infinity, maxHeight: .infinity).page() }
        case .album:
            remote { try await Catalog.shared.album(id) } page: { a in
                SongsPage(ref: a.ref, info: [a.kind, a.year].filter { !$0.isEmpty }.joined(separator: " • "), tracks: a.tracks, numbered: true, artist: a.artistId == 0 ? nil : Ref(kind: .artist, key: String(a.artistId), title: a.artist))
            }
        case .playlist:
            remote { try await Catalog.shared.playlist(id) } page: { p in SongsPage(ref: p.ref, info: p.creator.isEmpty ? "Playlist" : p.creator, tracks: p.tracks) }
        case .chart, .picks:
            remote { try await Catalog.shared.chartTracks(id) } page: { t in SongsPage(ref: ref, info: "The most played songs right now", tracks: t, numbered: true) }
        case .mix:
            remote { try await Catalog.shared.artistRadio(id, limit: 50) } page: { t in SongsPage(ref: ref, info: ref.subtitle, tracks: t) }
        case .artist: remote { try await Catalog.shared.artistPage(id) } page: { ArtistView(page: $0) }
        case .discography: remote { try await Catalog.shared.artistPage(id) } page: { DiscographyView(name: $0.artist.name, albums: $0.albums) }
        case .genre: remote { try await Catalog.shared.feed(id) } page: { GenreView(ref: ref, feed: $0) }
        }
    }

    private func remote<T, P: View>(_ work: @escaping () async throws -> T, @ViewBuilder page: @escaping (T) -> P) -> some View {
        Loading(key: ref.id, work: work, content: page).frame(maxWidth: .infinity, maxHeight: .infinity).page()
    }
}

struct SongsPage: View {
    let ref: Ref
    let info: String
    let tracks: [Track]
    var numbered = false
    var playlist: UserPlaylist?
    var artist: Ref?
    @State private var arranging = false
    @State private var picked: PhotosPickerItem?
    @EnvironmentObject private var player: Player
    @EnvironmentObject private var library: Library
    @EnvironmentObject private var nav: Nav

    private var mine: Bool { player.source?.id == ref.id && player.current != nil }

    var body: some View {
        ScrollView(showsIndicators: false) {
            LazyVStack(spacing: 0) {
                art.frame(width: 250, height: 250).clipShape(RoundedRectangle(cornerRadius: 10)).shadow(color: .black.opacity(0.4), radius: 24, y: 12).padding(.top, 8)
                Text(ref.title).font(.display(32)).foregroundStyle(Ink.text).multilineTextAlignment(.center).padding(.horizontal, 22).padding(.top, 20)
                if let artist { NavigationLink(value: artist) { Text(artist.title).font(.text(16, .medium)).foregroundStyle(Ink.text).padding(.top, 8) }.buttonStyle(Press()) }
                Text("\(info) • \(tracks.count) \(tracks.count == 1 ? "song" : "songs")").font(.text(13)).foregroundStyle(Ink.sub).multilineTextAlignment(.center).padding(.horizontal, 22).padding(.top, 6)
                buttons.padding(.vertical, 14)
                if let playlist {
                    HStack(spacing: 12) {
                        pill("Add songs", "plus") { nav.push(Screen.addSongs(playlist.id)) }
                        if tracks.count > 1 { pill("Edit", "arrow.up.arrow.down") { arranging = true } }
                        PhotosPicker(selection: $picked, matching: .images) {
                            Label("Cover", systemImage: "photo").font(.text(14, .medium)).foregroundStyle(Ink.text).padding(.horizontal, 18).frame(height: 40).smoked(20)
                        }
                        .buttonStyle(Press())
                    }
                    .padding(.bottom, 12)
                }
                if tracks.isEmpty {
                    Text(ref.kind == .user ? "Find a song and choose “Add to playlist”, or tap Add songs." : "Nothing here yet.").font(.text(14)).foregroundStyle(Ink.sub).padding(30)
                }
                ForEach(Array(tracks.enumerated()), id: \.offset) { i, t in
                    SongRow(track: t, number: numbered ? i + 1 : nil, playlist: playlist?.id) { player.play(tracks, at: i, from: ref) }
                }
            }
            .padding(.bottom, Dock.room)
        }
        .page()
        .sheet(isPresented: $arranging) { if let playlist { ArrangeView(playlist: playlist.id) } }
        .onChange(of: picked) { item in
            guard let item, let id = playlist?.id else { return }
            Task {
                let data = try? await item.loadTransferable(type: Data.self)
                await MainActor.run {
                    if let data, let image = UIImage(data: data) { library.setPhoto(id, image) } else { library.notice = "That picture couldn't be opened" }
                    picked = nil
                }
            }
        }
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                if !tracks.isEmpty { Menu { more } label: { Image(systemName: "ellipsis.circle") }.accessibilityLabel("More options") }
            }
        }
    }

    @ViewBuilder private var more: some View {
        Button { player.addToQueue(tracks) } label: { Label("Add to queue", systemImage: "text.line.last.and.arrowtriangle.forward") }
        Menu {
            Button { nav.naming = .create(tracks) } label: { Label("New playlist", systemImage: "plus") }
            ForEach(library.playlists.filter { $0.id != playlist?.id }) { p in Button(p.name) { library.add(tracks, to: p.id) } }
        } label: { Label("Add all to playlist", systemImage: "text.badge.plus") }
        if let playlist {
            Button { nav.naming = .rename(playlist) } label: { Label("Rename", systemImage: "pencil") }
            Button { sharePlaylist(playlist, nav) } label: { Label("Share with friends", systemImage: "person.2") }
            if playlist.photo != nil { Button { library.setPhoto(playlist.id, nil) } label: { Label("Remove cover", systemImage: "xmark.circle") } }
            Button(role: .destructive) { library.delete(playlist.id) } label: { Label("Delete playlist", systemImage: "trash") }
        }
        if let url = ref.link { ShareLink(item: url) { Label("Share", systemImage: "square.and.arrow.up") } }
    }

    private func pill(_ label: String, _ symbol: String, _ act: @escaping () -> Void) -> some View {
        Button(action: act) { Label(label, systemImage: symbol).font(.text(14, .medium)).foregroundStyle(Ink.text).padding(.horizontal, 18).frame(height: 40).smoked(20) }.buttonStyle(Press())
    }

    /// What can be kept in the library with one tap.
    private var keepable: Bool { [.album, .playlist, .mix].contains(ref.kind) }

    @ViewBuilder private var art: some View {
        let covers = tracks.map(\.cover).filter { !$0.isEmpty }.unique { $0 }
        if let own = playlist?.photoAddress {
            Cover(address: own)
        } else if ref.kind == .user, covers.count >= 4 {
            VStack(spacing: 0) {
                ForEach([0, 2], id: \.self) { r in
                    HStack(spacing: 0) { ForEach([0, 1], id: \.self) { c in Cover(address: covers[r + c]).frame(width: 125, height: 125).clipped() } }
                }
            }
        } else if ref.image.isEmpty, let first = covers.first, ref.kind != .liked, ref.kind != .downloads {
            Cover(address: first)
        } else { RefArt(ref: ref) }
    }

    private var buttons: some View {
        HStack(spacing: 18) {
            Button { library.downloadAll(tracks) } label: { Image(systemName: "arrow.down.circle").font(.system(size: 24)).frame(width: 44, height: 44) }
                .accessibilityLabel("Download").opacity(ref.kind == .downloads ? 0 : 1).disabled(ref.kind == .downloads)
            Button {
                if mine { player.toggle() } else { player.play(tracks, at: player.shuffled ? Int.random(in: 0..<max(1, tracks.count)) : 0, from: ref) }
            } label: { PlayDisc(playing: mine && player.playing, loading: mine && player.loading, size: 66) }
            Button { player.toggleShuffle() } label: { Image(systemName: "shuffle").font(.system(size: 20)).opacity(player.shuffled ? 1 : 0.55).frame(width: 44, height: 44) }
                .accessibilityLabel(player.shuffled ? "Shuffle on" : "Shuffle off")
            if keepable {
                Button { library.toggleSaved(ref) } label: { Image(systemName: library.isSaved(ref) ? "heart.fill" : "heart").font(.system(size: 22)).frame(width: 44, height: 44) }
                    .accessibilityLabel(library.isSaved(ref) ? "Remove from library" : "Save to library")
            }
        }
        .foregroundStyle(Ink.text).buttonStyle(Press()).disabled(tracks.isEmpty && playlist == nil)
    }
}

struct ArtistView: View {
    let page: ArtistPage
    @EnvironmentObject private var player: Player
    @EnvironmentObject private var library: Library

    private var mix: Ref { Ref(kind: .mix, key: String(page.artist.id), title: "\(page.artist.name) Mix", subtitle: "\(page.artist.name) and more", image: page.artist.picture) }

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: 0) {
                Cover(address: page.artist.picture, icon: "person.fill").frame(width: 210, height: 210).clipShape(Circle()).padding(.top, 8)
                Text(page.artist.name).font(.display(36)).foregroundStyle(Ink.text).multilineTextAlignment(.center).padding(.top, 16)
                HStack(spacing: 14) {
                    Button { library.toggleSaved(page.artist.ref) } label: { bubble(library.isSaved(page.artist.ref) ? "Following" : "Follow") }
                    Button { player.play(page.top, from: page.artist.ref) } label: { PlayDisc(playing: false, size: 60) }.disabled(page.top.isEmpty)
                    NavigationLink(value: mix) { bubble("Mix") }
                }
                .buttonStyle(Press()).padding(.top, 14)
                if !page.top.isEmpty {
                    SectionTitle(text: "Popular")
                    ForEach(Array(page.top.prefix(8).enumerated()), id: \.element.id) { i, t in
                        SongRow(track: t, number: i + 1) { player.play(page.top, at: i, from: page.artist.ref) }
                    }
                }
                Shelf(title: "Albums", refs: page.albums.filter { $0.kind == "Album" }.map(\.ref))
                Shelf(title: "Singles and EPs", refs: page.albums.filter { $0.kind != "Album" }.map(\.ref))
                if page.albums.count > 4 {
                    NavigationLink(value: Ref(kind: .discography, key: String(page.artist.id), title: page.artist.name)) { bubble("See all releases") }.buttonStyle(Press()).padding(.top, 18)
                }
                Shelf(title: "Fans also like", refs: page.related.map(\.ref))
            }
            .padding(.bottom, Dock.room)
        }
    }

    private func bubble(_ s: String) -> some View { Text(s).font(.text(14, .semibold)).foregroundStyle(Ink.text).padding(.horizontal, 18).frame(minWidth: 96).frame(height: 42).smoked(21) }
}

struct GenreView: View {
    let ref: Ref
    let feed: HomeFeed
    @EnvironmentObject private var player: Player

    var body: some View {
        let chart = Ref(kind: .chart, key: ref.key, title: "Top \(ref.title)", subtitle: "Chart", image: ref.image)
        ScrollView(showsIndicators: false) {
            VStack(spacing: 0) {
                Text(ref.title).font(.display(38)).foregroundStyle(Ink.text).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 22)
                if !feed.tracks.isEmpty {
                    SectionTitle(text: "Top songs")
                    ForEach(Array(feed.tracks.prefix(8).enumerated()), id: \.element.id) { i, t in SongRow(track: t, number: i + 1) { player.play(feed.tracks, at: i, from: chart) } }
                    NavigationLink("See all", value: chart).font(.text(14, .medium)).foregroundStyle(Ink.sub).padding(12)
                }
                Shelf(title: "Playlists", refs: feed.playlists.map(\.ref))
                Shelf(title: "Albums", refs: feed.albums.map(\.ref))
                Shelf(title: "Artists", refs: feed.artists.map(\.ref))
            }
            .padding(.bottom, Dock.room)
        }
    }
}
