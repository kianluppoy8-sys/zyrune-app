import SwiftUI
import UniformTypeIdentifiers

// MARK: import from Spotify

struct ImportView: View {
    @EnvironmentObject private var library: Library
    @EnvironmentObject private var player: Player
    @EnvironmentObject private var nav: Nav
    @EnvironmentObject private var mood: Mood
    @State private var link = ""
    @State private var found: Spotify.Found?
    @State private var trouble: String?
    @State private var busy = false
    @State private var done = 0
    @State private var choosing = false

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 18) {
                Text("Import").font(.display(34)).foregroundStyle(Ink.text)
                Text("In Spotify, tap Share › Copy link on a public playlist, album or song, and paste it here.").font(.text(14)).foregroundStyle(Ink.sub)
                HStack {
                    TextField("Paste a Spotify link", text: $link).textInputAutocapitalization(.never).autocorrectionDisabled().submitLabel(.go).onSubmit(look)
                    PasteButton(payloadType: String.self) { s in
                        Task { @MainActor in
                            let text = s.joined(separator: "\n")
                            // a long list is read at once and never put in the text field, which would choke on it
                            if SongList.links(text).count > 1 || text.components(separatedBy: .newlines).count > 2 { read(text, nil) } else {
                                link = text
                                look()
                            }
                        }
                    }
                    .labelStyle(.iconOnly)
                }
                .padding(.horizontal, 16).frame(height: 54).smoked(18)
                if let trouble { Text(trouble).font(.text(14)).foregroundStyle(.red) }
                if let found { result(found) } else if busy { ProgressView().tint(Ink.text).frame(maxWidth: .infinity).padding(30) } else {
                    wide("Look it up", act: look).disabled(link.isEmpty).opacity(link.isEmpty ? 0.5 : 1)
                }
                if !busy { big }
            }
            .padding(.horizontal, 22).padding(.bottom, Dock.room)
        }
        .page()
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.commaSeparatedText, .plainText, .text, .data]) { r in
            guard case .success(let url) = r else { return }
            let allowed = url.startAccessingSecurityScopedResource()
            defer { if allowed { url.stopAccessingSecurityScopedResource() } }
            guard let d = try? Data(contentsOf: url) else {
                trouble = "Couldn't open that file"
                return
            }
            read(String(decoding: d, as: UTF8.self), url.deletingPathExtension().lastPathComponent.replacingOccurrences(of: "_", with: " "))
        }
    }

    private var big: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("More than 100 songs?").font(.display(22)).foregroundStyle(Ink.text)
            Text("Spotify only gives the first 100 through a link. For the whole playlist, open it in Spotify on a computer, press Ctrl+A then Ctrl+C, and paste that list here.")
                .font(.text(14)).foregroundStyle(Ink.sub)
            Text("You can also paste several links at once, or choose a CSV or text file with your songs.").font(.text(14)).foregroundStyle(Ink.sub)
            wide("Choose a file") { choosing = true }
        }
        .padding(.top, 16)
    }

    private func result(_ f: Spotify.Found) -> some View {
        VStack(spacing: 14) {
            Cover(address: f.image).frame(width: 190, height: 190).clipShape(RoundedRectangle(cornerRadius: Ink.corner(10)))
            Text(f.name).font(.display(24)).foregroundStyle(Ink.text).multilineTextAlignment(.center)
            Text("\(f.songs.count) \(f.songs.count == 1 ? "song" : "songs")").font(.text(13)).foregroundStyle(Ink.sub)
            if busy {
                ProgressView(value: Double(done), total: Double(max(1, f.songs.count))).tint(mood.accent)
                Text("Matching songs… \(done) of \(f.songs.count)").font(.text(13)).foregroundStyle(Ink.sub)
                if f.songs.count > 60 && f.songs.contains(where: { $0.title.isEmpty }) { Text("This takes a while. Keep ZYRUNE open.").font(.text(13)).foregroundStyle(Ink.sub) }
            } else if f.songs.count == 1 {
                wide("Play it") { bring(f) { player.playAlone($0[0]) } }
            } else {
                if f.kind == "playlist" && f.songs.count >= 100 {
                    Text("These are the first 100 songs. If the playlist has more, see below.")
                        .font(.text(13)).foregroundStyle(Ink.sub).multilineTextAlignment(.center)
                }
                wide("Add to my playlists") { bring(f) { save(f, $0) } }
                wide("Add and download") { bring(f) { save(f, $0); library.downloadAll($0) } }
            }
        }
        .frame(maxWidth: .infinity).padding(.top, 10)
    }

    private func wide(_ label: String, act: @escaping () -> Void) -> some View {
        Button(action: act) { Text(label).font(.text(16, .semibold)).foregroundStyle(Ink.text).frame(maxWidth: .infinity).frame(height: 52).smoked(26) }.buttonStyle(Press())
    }

    private func look() {
        guard !link.isEmpty else { return }
        read(link, nil)
    }

    private func read(_ text: String, _ name: String?) {
        guard !busy else { return }
        busy = true
        trouble = nil
        found = nil
        Task {
            do { found = try await Spotify.read(text, name: name) } catch { trouble = error.localizedDescription }
            busy = false
        }
    }

    private func bring(_ f: Spotify.Found, _ then: @escaping ([Track]) -> Void) {
        busy = true
        done = 0
        UIApplication.shared.isIdleTimerDisabled = true     // a long list shouldn't stop because the screen went off
        Task {
            var out: [Track] = []
            for s in f.songs {
                if let t = await Spotify.match(s, cover: f.image) { out.append(t) }
                done += 1
            }
            UIApplication.shared.isIdleTimerDisabled = false
            busy = false
            let tracks = out.unique(\.id)
            if tracks.isEmpty { trouble = "None of those songs could be found" } else { then(tracks) }
        }
    }

    private func save(_ f: Spotify.Found, _ tracks: [Track]) {
        library.create(f.name, with: tracks)
        let lost = f.songs.count - tracks.count
        library.notice = lost > 0 ? "Added \(tracks.count) songs. \(lost) were repeats or couldn't be found" : "Added \(f.name) to your library"
        found = nil
        link = ""
        if let p = library.playlists.first { nav.open(p.ref) }
    }
}

// MARK: filling and arranging a playlist

/// Search for songs, or take the suggestions, and add them with one tap each.
struct AddSongsView: View {
    let playlist: String
    @EnvironmentObject private var library: Library
    @EnvironmentObject private var mood: Mood
    @State private var query = ""
    @State private var found: [Track] = []
    @State private var busy = false

    private var target: UserPlaylist? { library.playlists.first { $0.id == playlist } }

    var body: some View {
        ScrollView(showsIndicators: false) {
            LazyVStack(alignment: .leading, spacing: 0) {
                Text("Add to \(target?.name ?? "playlist")").font(.display(28)).foregroundStyle(Ink.text).padding(.horizontal, 22)
                HStack(spacing: 12) {
                    Image(systemName: "magnifyingglass").foregroundStyle(Ink.sub)
                    TextField("Search songs", text: $query).autocorrectionDisabled()
                }
                .padding(.horizontal, 18).frame(height: 50).smoked(25).padding(.horizontal, 22).padding(.vertical, 14)
                if busy && found.isEmpty { ProgressView().tint(Ink.text).frame(maxWidth: .infinity).padding(40) }
                ForEach(found) { t in row(t) }
            }
            .padding(.bottom, Dock.room)
        }
        .scrollDismissesKeyboard(.immediately)
        .page()
        .task(id: query) { await load() }
    }

    private func row(_ t: Track) -> some View {
        let has = target?.tracks.contains { $0.id == t.id } ?? false
        return HStack(spacing: 14) {
            Cover(address: t.thumb).frame(width: 48, height: 48).clipShape(RoundedRectangle(cornerRadius: Ink.corner(5)))
            VStack(alignment: .leading, spacing: 3) {
                Text(t.title).font(.text(15, .medium)).foregroundStyle(Ink.text).lineLimit(1)
                Text(t.artist).font(.text(12)).foregroundStyle(Ink.sub).lineLimit(1)
            }
            Spacer(minLength: 0)
            Button { has ? library.remove(t, from: playlist) : library.add(t, to: playlist) } label: {
                Image(systemName: has ? "checkmark.circle.fill" : "plus.circle").font(.system(size: 24)).foregroundStyle(has ? mood.accent : Ink.text).frame(width: 46, height: 46)
            }
            .buttonStyle(Press()).accessibilityLabel(has ? "Remove \(t.title)" : "Add \(t.title)")
        }
        .padding(.leading, 22).padding(.trailing, 12).padding(.vertical, 5)
    }

    private func load() async {
        let q = query.trimmingCharacters(in: .whitespaces)
        busy = true
        if !q.isEmpty { try? await Task.sleep(nanoseconds: 350_000_000) }
        if Task.isCancelled { return }
        if !q.isEmpty {
            found = (try? await Catalog.shared.search(q).tracks) ?? []
        } else if let seed = target?.tracks.filter({ $0.artistId != 0 }).randomElement(), let more = try? await Catalog.shared.artistRadio(seed.artistId) {
            found = more
        } else {
            found = (try? await Catalog.shared.chartTracks()) ?? []
        }
        busy = false
    }
}

/// Drag songs into order, or take them out.
struct ArrangeView: View {
    let playlist: String
    @EnvironmentObject private var library: Library
    @Environment(\.dismiss) private var dismiss
    @State private var tracks: [Track] = []

    var body: some View {
        NavigationStack {
            List {
                ForEach(tracks) { t in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(t.title).font(.text(15, .medium)).lineLimit(1)
                        Text(t.artist).font(.text(12)).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                .onMove { tracks.move(fromOffsets: $0, toOffset: $1) }
                .onDelete { tracks.remove(atOffsets: $0) }
            }
            .environment(\.editMode, .constant(.active))
            .navigationTitle("Edit songs").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        library.arrange(playlist, tracks)
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
        }
        .tint(.accentColor)
        .onAppear { tracks = library.playlists.first { $0.id == playlist }?.tracks ?? [] }
    }
}

// MARK: an artist's releases

struct DiscographyView: View {
    let name: String
    let albums: [Album]
    @State private var kind = "All"

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 0) {
                Text(name).font(.display(30)).foregroundStyle(Ink.text).padding(.horizontal, 22)
                Choices(options: ["All", "Albums", "Singles and EPs", "Compilations"], picked: $kind).padding(.vertical, 12)
                ForEach(shown) { a in
                    NavigationLink(value: a.ref) {
                        HStack(spacing: 14) {
                            Cover(address: a.coverSmall).frame(width: 64, height: 64).clipShape(RoundedRectangle(cornerRadius: Ink.corner(6)))
                            VStack(alignment: .leading, spacing: 3) {
                                Text(a.title).font(.text(15, .medium)).foregroundStyle(Ink.text).lineLimit(2).multilineTextAlignment(.leading)
                                Text("\(a.kind) • \(a.year)").font(.text(12)).foregroundStyle(Ink.sub)
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 22).padding(.vertical, 7)
                    }
                    .buttonStyle(Press())
                }
                if shown.isEmpty { Text("Nothing here.").font(.text(14)).foregroundStyle(Ink.sub).padding(30) }
            }
            .padding(.bottom, Dock.room)
        }
    }

    private var shown: [Album] {
        albums.filter { a in
            switch kind {
            case "Albums": return a.kind == "Album"
            case "Singles and EPs": return a.kind == "Single" || a.kind == "EP"
            case "Compilations": return a.kind == "Compilation"
            default: return true
            }
        }
        .sorted { $0.year > $1.year }
    }
}

/// A row of choices, one of them picked.
struct Choices: View {
    let options: [String]
    @Binding var picked: String

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                ForEach(options, id: \.self) { o in
                    Button { picked = o } label: {
                        Text(o).font(.text(13, .medium)).foregroundStyle(picked == o ? Ink.text : Ink.sub).padding(.horizontal, 13).padding(.vertical, 9)
                            .background(Ink.text.opacity(picked == o ? 0.13 : 0), in: RoundedRectangle(cornerRadius: Ink.corner(18)))
                    }
                    .buttonStyle(Press())
                    .accessibilityAddTraits(picked == o ? .isSelected : [])
                }
            }
            .padding(.horizontal, 12)
        }
    }
}

/// An artist's name you can tap. A song by several asks which one.
struct ArtistName: View {
    let track: Track
    let size: CGFloat
    @EnvironmentObject private var nav: Nav

    var body: some View {
        let names = track.artists
        if names.count > 1 {
            Menu { ForEach(names, id: \.self) { n in Button(n) { nav.openArtist(n, of: track) } } } label: { label }
        } else {
            Button { nav.openArtist(track.mainArtist, of: track) } label: { label }.buttonStyle(Press())
        }
    }

    private var label: some View { Text(track.artist).font(.text(size)).foregroundStyle(Ink.sub).lineLimit(1).padding(.vertical, 4).contentShape(Rectangle()) }
}

// MARK: more of Home

/// Artist mixes, the best of a few genres, and the charts.
struct HomeMore: View {
    @EnvironmentObject private var library: Library
    let artists: [Artist]
    @State private var shelves: [(name: String, refs: [Ref])] = []
    private static let genres = [("Pop", 132), ("Hip-Hop", 116), ("R&B", 165), ("Dance", 113)]
    private static let charts = [Genre(id: 0, name: "Global", picture: ""), Genre(id: 132, name: "Pop", picture: ""), Genre(id: 116, name: "Hip-Hop", picture: ""),
                                 Genre(id: 152, name: "Rock", picture: ""), Genre(id: 113, name: "Dance", picture: ""), Genre(id: 165, name: "R&B", picture: ""), Genre(id: 197, name: "Latin", picture: "")]

    var body: some View {
        Shelf(title: "Mixed for you", refs: mixes)
        ForEach(shelves, id: \.name) { s in Shelf(title: "Best of \(s.name)", refs: s.refs) }
        SectionTitle(text: "Charts")
        ForEach(HomeMore.charts) { g in
            NavigationLink(value: g.chart) {
                HStack {
                    Text(g.name).font(.display(24)).foregroundStyle(Ink.text)
                    Spacer()
                    Image(systemName: "chevron.right").font(.system(size: 13)).foregroundStyle(Ink.sub)
                }
                .padding(.horizontal, 22).padding(.vertical, 10)
            }
            .buttonStyle(Press())
        }
        .task {
            guard shelves.isEmpty else { return }
            for (name, id) in HomeMore.genres {
                if let p = try? await Catalog.shared.chartPlaylists(id), !p.isEmpty { shelves.append((name, p.prefix(10).map(\.ref))) }
            }
        }
    }

    /// Artists you follow first, then whoever is popular.
    private var mixes: [Ref] {
        let mine = library.saved.filter { $0.kind == .artist }
        return Array((mine + artists.map(\.ref)).unique(\.key).prefix(8)).map { Ref(kind: .mix, key: $0.key, title: "\($0.title) Mix", subtitle: "\($0.title) and more", image: $0.image) }
    }
}
