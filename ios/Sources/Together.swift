import SwiftUI

/// Listen Together: a room with a 6-letter code. The host plays music as usual; everyone else hears the same song at
/// the same spot, and there's a chat. Rooms live on the ZYRUNE website (/api/together); everyone signs in with Discord.
@MainActor
final class Together: ObservableObject {
    static let shared = Together()

    struct Person: Identifiable, Hashable { let id, name, avatar: String }
    struct Message: Identifiable { let id, who, name, avatar, text: String; let at: Double }
    struct Now { let track: Track; let pos: Double; let playing: Bool; let at: Double }
    struct Room { let code: String; let host: Person; let members: [Person]; let now: Now? }

    @Published private(set) var room: Room?
    @Published private(set) var chat: [Message] = []
    @Published var error: String?
    @Published private(set) var busy = false

    private var loop: Task<Void, Never>?
    private var since: Double = 0
    private var skew: Double = 0
    private var sent = ""

    var hosting: Bool { room != nil && room?.host.id == Social.shared.me?.id }

    private func call(_ op: String, _ extra: [String: Any] = [:]) async -> J? {
        do {
            let o = try await Social.shared.together(extra.merging(["op": op]) { a, _ in a })
            error = nil
            return o
        } catch {
            self.error = error.localizedDescription
            return nil
        }
    }

    func create() { start("room.create", [:]) }
    func join(_ code: String) { start("room.join", ["code": code.uppercased()]) }

    private func start(_ op: String, _ extra: [String: Any]) {
        guard !busy else { return }
        busy = true
        Task {
            let o = await call(op, extra)
            busy = false
            guard let o else { return }
            since = 0
            chat = []
            take(o)
            run()
        }
    }

    func leave() {
        guard let code = room?.code else { return }
        loop?.cancel()
        room = nil
        chat = []
        Task { _ = await call("room.leave", ["code": code]) }
    }

    func say(_ text: String) {
        guard let code = room?.code, !text.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        Task { if let o = await call("room.chat", ["code": code, "text": String(text.prefix(300)), "since": since]) { take(o) } }
    }

    private func run() {
        loop?.cancel()
        loop = Task {
            while !Task.isCancelled, let code = room?.code {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                let p = Player.shared
                var o: J?
                if hosting {
                    let key = "\(p.current?.id ?? "")|\(p.playing)|\(Int(p.clock.position / 5))"
                    if key != sent {
                        var body: [String: Any] = ["code": code, "since": since, "playing": p.playing, "pos": Int(p.clock.position * 1000)]
                        if let t = p.current { body["track"] = Together.json(t) }
                        o = await call("room.play", body)
                        if o != nil { sent = key }
                    } else { o = await call("room.get", ["code": code, "since": since]) }
                } else { o = await call("room.get", ["code": code, "since": since]) }
                guard let o else {
                    if error == "No room with that code" { room = nil; error = "The room has ended" }
                    continue
                }
                take(o)
                if !hosting { follow() }
            }
        }
    }

    static func json(_ t: Track) -> [String: Any] {
        ["id": t.id, "title": t.title, "artist": t.artist, "artistId": t.artistId, "album": t.album, "albumId": t.albumId,
         "cover": t.cover, "coverSmall": t.coverSmall, "duration": t.duration, "explicit": t.explicit]
    }

    static func track(_ j: J) -> Track? {
        let id = j["id"].string, title = j["title"].string
        guard id.range(of: #"^(dz|sp|tx|yt):[\w.-]{1,80}$"#, options: .regularExpression) != nil, !title.isEmpty else { return nil }
        func pic(_ s: String) -> String { s.hasPrefix("https://") ? s : "" }
        return Track(id: id, title: title, artist: j["artist"].string, artistId: j["artistId"].int, album: j["album"].string, albumId: j["albumId"].int,
                     cover: pic(j["cover"].string), coverSmall: pic(j["coverSmall"].string), duration: j["duration"].int, explicit: j["explicit"].bool)
    }

    private func person(_ j: J) -> Person { Person(id: j["id"].string, name: j["name"].string, avatar: j["avatar"].string) }

    private func take(_ o: J) {
        let r = o["room"]
        guard r.exists else { return }
        skew = o["now"].double / 1000 - Date().timeIntervalSince1970
        let n = r["now"]
        let now = Together.track(n["track"]).map { Now(track: $0, pos: n["pos"].double / 1000, playing: n["playing"].bool, at: n["at"].double / 1000) }
        room = Room(code: r["code"].string, host: person(r["host"]), members: r["members"].array.map(person), now: now)
        let have = Set(chat.map(\.id))
        let fresh = r["chat"].array.map { Message(id: $0["id"].string, who: $0["who"].string, name: $0["name"].string, avatar: $0["avatar"].string, text: $0["text"].string, at: $0["at"].double) }
        chat = Array((chat + fresh.filter { !have.contains($0.id) }).suffix(100))
        since = max(since, r["lastChat"].double)
    }

    /// A listener plays what the host plays, at the same spot (within a few seconds).
    private func follow() {
        guard let n = room?.now else { return }
        let p = Player.shared
        let target = n.playing ? n.pos + (Date().timeIntervalSince1970 + skew - n.at) : n.pos
        if p.current?.id != n.track.id {
            p.play([n.track], from: nil)
            Task {
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                p.seek(to: target + 1.5)
            }
            return
        }
        if n.playing && !p.playing { p.resume() }
        if !n.playing && p.playing { p.pause() }
        if n.playing, abs(p.clock.position - target) > 3 { p.seek(to: target) }
    }

    // MARK: shared playlists

    struct Entry: Identifiable { let track: Track; let by: String; var id: String { track.id } }
    struct Shared: Identifiable {
        let id, title, role: String
        let owner: Person
        let people: [Person]
        let entries: [Entry]
        let count: Int
        let cover: String
        let editorCode, viewerCode: String?
        var canEdit: Bool { role == "owner" || role == "editor" }
    }

    @Published private(set) var lists: [Shared] = []

    private func shared(_ o: J) -> Shared {
        let entries = o["tracks"].array.compactMap { e in Together.track(e["t"]).map { Entry(track: $0, by: e["by"]["name"].string) } }
        let inv = o["invites"]
        return Shared(id: o["id"].string, title: o["title"].string, role: o["role"].string, owner: person(o["owner"]), people: o["people"].array.map(person),
                      entries: entries, count: o["count"].exists ? o["count"].int : entries.count,
                      cover: o["cover"].string.isEmpty ? (entries.first?.track.cover ?? "") : o["cover"].string,
                      editorCode: inv["editor"].exists ? inv["editor"].string : nil, viewerCode: inv["viewer"].exists ? inv["viewer"].string : nil)
    }

    func loadMine() async throws { lists = try await Social.shared.together(["op": "list.mine"])["lists"].array.map(shared) }

    func list(_ body: [String: Any]) async throws -> Shared { shared(try await Social.shared.together(body)["list"]) }
    func open(_ id: String) async throws -> Shared { try await list(["op": "list.get", "id": id]) }
    func joinList(_ code: String) async throws -> Shared { try await list(["op": "list.join", "code": code.uppercased()]) }
    func add(_ id: String, _ tracks: [Track]) async throws -> Shared { try await list(["op": "list.add", "id": id, "tracks": tracks.prefix(500).map(Together.json)]) }
    func remove(_ id: String, _ trackId: String) async throws -> Shared { try await list(["op": "list.remove", "id": id, "trackId": trackId]) }
    func share(_ title: String, _ tracks: [Track]) async throws -> Shared { try await list(["op": "list.create", "title": title, "tracks": tracks.prefix(500).map(Together.json)]) }
    func leaveList(_ id: String) async throws { _ = try await Social.shared.together(["op": "list.leave", "id": id]) }
    func delete(_ id: String) async throws { _ = try await Social.shared.together(["op": "list.delete", "id": id]) }
}

// MARK: views

private struct NeedsDiscord: View {
    let what: String
    @EnvironmentObject private var nav: Nav
    var body: some View {
        VStack(spacing: 12) {
            Text("Connect Discord first").font(.display(24)).foregroundStyle(Ink.text)
            Text("\(what) uses your Discord account, so friends know it's you.").font(.text(14)).foregroundStyle(Ink.sub).multilineTextAlignment(.center)
            Button("Your profile") { nav.push(Screen.profile("")) }.font(.text(15, .semibold)).foregroundStyle(Ink.solid)
                .padding(.horizontal, 22).frame(height: 44).background(Ink.text, in: Capsule())
        }
        .padding(40).frame(maxWidth: .infinity)
    }
}

private struct Pill: View {
    let label: String
    var main = false
    let act: () -> Void
    var body: some View {
        Button(action: act) {
            Text(label).font(.text(14, .semibold)).foregroundStyle(main ? Ink.solid : Ink.text)
                .padding(.horizontal, 18).frame(height: 38)
                .background(main ? AnyShapeStyle(Ink.text) : AnyShapeStyle(Ink.text.opacity(0.1)), in: Capsule())
        }
        .buttonStyle(Press())
    }
}

struct TogetherView: View {
    @ObservedObject private var tg = Together.shared
    @ObservedObject private var social = Social.shared
    @State private var code = ""
    @State private var text = ""

    var body: some View {
        Group {
            if social.me == nil {
                NeedsDiscord(what: "Listen Together")
            } else if let r = tg.room {
                inRoom(r)
            } else {
                ScrollView {
                    VStack(spacing: 14) {
                        Text("Listen with friends").font(.display(28)).foregroundStyle(Ink.text)
                        Text("Start a room and share its code. Everyone in it hears what you play, at the same moment, and you can chat.")
                            .font(.text(14)).foregroundStyle(Ink.sub).multilineTextAlignment(.center)
                        Pill(label: tg.busy ? "Starting…" : "Start a room", main: true) { tg.create() }
                        Text("or join one").font(.text(13)).foregroundStyle(Ink.sub).padding(.top, 16)
                        TextField("6-letter code", text: $code).textInputAutocapitalization(.characters).autocorrectionDisabled()
                            .font(.text(18, .semibold)).multilineTextAlignment(.center).padding(12).frame(width: 220)
                            .background(Ink.text.opacity(0.08), in: Capsule())
                            .onChange(of: code) { v in code = String(v.uppercased().filter(\.isLetter).prefix(6)) }
                        Pill(label: "Join") { if code.count == 6 { tg.join(code) } }
                        if let e = tg.error { Text(e).font(.text(13)).foregroundStyle(.red) }
                    }
                    .padding(28)
                }
            }
        }
        .safeAreaInset(edge: .bottom) { Color.clear.frame(height: Dock.room) }
        .page().navigationTitle("Listen Together")
    }

    private func inRoom(_ r: Together.Room) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 0) {
                    Text("ROOM CODE").font(.text(10, .medium)).tracking(2).foregroundStyle(Ink.sub)
                    Text(r.code).font(.display(34)).tracking(6).foregroundStyle(Ink.text)
                }
                Spacer()
                ShareLink(item: "Listen with me on ZYRUNE: open Listen Together and join room \(r.code)") {
                    Text("Invite").font(.text(14, .semibold)).foregroundStyle(Ink.text).padding(.horizontal, 16).frame(height: 36).background(Ink.text.opacity(0.1), in: Capsule())
                }
                Pill(label: tg.hosting ? "End" : "Leave") { tg.leave() }
            }
            Text(tg.hosting ? "You're the host: play anything, and everyone hears it." : "\(r.host.name) picks the music. Your player follows along.")
                .font(.text(13)).foregroundStyle(Ink.sub)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    ForEach(r.members) { p in
                        VStack(spacing: 4) {
                            Cover(address: p.avatar).frame(width: 46, height: 46).clipShape(Circle())
                            Text(p.id == r.host.id ? "\(p.name) ★" : p.name).font(.text(11)).foregroundStyle(Ink.text).lineLimit(1)
                        }
                        .frame(width: 62)
                    }
                }
            }
            if let n = r.now {
                HStack(spacing: 12) {
                    Cover(address: n.track.thumb).frame(width: 44, height: 44).clipShape(RoundedRectangle(cornerRadius: 6))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(n.track.title).font(.text(15, .semibold)).foregroundStyle(Ink.text).lineLimit(1)
                        Text((n.playing ? "Playing · " : "Paused · ") + n.track.artist).font(.text(12)).foregroundStyle(Ink.sub).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .padding(10).background(Ink.text.opacity(0.07), in: RoundedRectangle(cornerRadius: 12))
            }
            if let e = tg.error { Text(e).font(.text(12)).foregroundStyle(.red) }
            Text("Chat").font(.text(16, .bold)).foregroundStyle(Ink.text).padding(.top, 8)
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 8) {
                        if tg.chat.isEmpty { Text("No messages yet. Say hi!").font(.text(13)).foregroundStyle(Ink.sub) }
                        ForEach(tg.chat) { m in
                            HStack(alignment: .top, spacing: 10) {
                                Cover(address: m.avatar).frame(width: 28, height: 28).clipShape(Circle())
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(m.name).font(.text(12, .bold)).foregroundStyle(m.who == social.me?.id ? Theme.now.accent : Ink.text)
                                    Text(m.text).font(.text(14)).foregroundStyle(Ink.text)
                                }
                            }
                            .id(m.id)
                        }
                    }
                }
                .onChange(of: tg.chat.count) { _ in if let last = tg.chat.last { withAnimation { proxy.scrollTo(last.id, anchor: .bottom) } } }
            }
            HStack {
                TextField("Message", text: $text).font(.text(15)).padding(.horizontal, 14).frame(height: 40).background(Ink.text.opacity(0.08), in: Capsule())
                    .onSubmit { tg.say(text); text = "" }
                Pill(label: "Send", main: true) { tg.say(text); text = "" }
            }
        }
        .padding(.horizontal, 22).padding(.top, 8)
    }
}

struct SharedListView: View {
    @ObservedObject private var tg = Together.shared
    @ObservedObject private var social = Social.shared
    @EnvironmentObject private var nav: Nav
    @State private var code = Together.pendingCode
    @State private var error: String?
    @State private var loading = true

    var body: some View {
        ScrollView {
            if social.me == nil { NeedsDiscord(what: "Shared playlists") } else {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Playlists you make with friends. Share one of yours from its menu, or join with an invite code.").font(.text(13)).foregroundStyle(Ink.sub)
                    HStack {
                        TextField("8-letter invite code", text: $code).textInputAutocapitalization(.characters).autocorrectionDisabled()
                            .font(.text(16)).padding(.horizontal, 14).frame(height: 40).background(Ink.text.opacity(0.08), in: Capsule())
                            .onChange(of: code) { v in code = String(v.uppercased().filter(\.isLetter).prefix(8)) }
                        Pill(label: "Join", main: true) { join() }
                    }
                    if let error { Text(error).font(.text(13)).foregroundStyle(.red) }
                }
                .padding(.horizontal, 22).padding(.top, 10)
                if loading && tg.lists.isEmpty { ProgressView().frame(maxWidth: .infinity).padding(30) }
                else if tg.lists.isEmpty { Text("No shared playlists yet.").font(.text(14)).foregroundStyle(Ink.sub).padding(30) }
                LazyVStack(spacing: 0) {
                    ForEach(tg.lists) { p in
                        Button { nav.push(Screen.shared(p.id)) } label: {
                            HStack(spacing: 14) {
                                Cover(address: p.cover).frame(width: 54, height: 54).clipShape(RoundedRectangle(cornerRadius: 6))
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(p.title).font(.text(15, .medium)).foregroundStyle(Ink.text).lineLimit(1)
                                    Text("\(SharedListView.role(p.role)) · by \(p.owner.name) · \(p.count) songs").font(.text(12)).foregroundStyle(Ink.sub).lineLimit(1)
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 22).padding(.vertical, 6).contentShape(Rectangle())
                        }
                        .buttonStyle(Press())
                    }
                }
                .padding(.top, 10)
            }
        }
        .safeAreaInset(edge: .bottom) { Color.clear.frame(height: Dock.room) }
        .page().navigationTitle("Shared playlists")
        .task(id: social.me?.id ?? "") {
            guard social.me != nil else { return }
            loading = true
            do { try await tg.loadMine(); error = nil } catch { self.error = error.localizedDescription }
            loading = false
            if code.count == 8 { join() }
        }
    }

    static func role(_ r: String) -> String { r == "owner" ? "Yours" : r == "editor" ? "Editor" : "Viewer" }

    private func join() {
        guard code.count == 8 else { error = "The code is 8 letters"; return }
        Task {
            do {
                let p = try await tg.joinList(code)
                Together.pendingCode = ""
                code = ""
                Library.shared.notice = "You're in \(p.title)"
                nav.push(Screen.shared(p.id))
            } catch { self.error = error.localizedDescription }
        }
    }
}

extension Together {
    /// An invite code from a zyrune://join link, waiting for the shared playlists page.
    static var pendingCode = ""
}

struct SharedPlaylistView: View {
    let id: String
    @ObservedObject private var tg = Together.shared
    @EnvironmentObject private var player: Player
    @EnvironmentObject private var nav: Nav
    @State private var list: Together.Shared?
    @State private var error: String?

    var body: some View {
        ScrollView {
            if let p = list {
                let tracks = p.entries.map(\.track)
                let src: Ref? = nil
                VStack(alignment: .leading, spacing: 8) {
                    Text(p.title).font(.display(30)).foregroundStyle(Ink.text)
                    Text("\(SharedListView.role(p.role)) · \(p.people.count) \(p.people.count == 1 ? "person" : "people") · \(tracks.count) songs").font(.text(13)).foregroundStyle(Ink.sub)
                    HStack(spacing: -8) { ForEach(p.people.prefix(8)) { Cover(address: $0.avatar).frame(width: 30, height: 30).clipShape(Circle()) } }
                    HStack(spacing: 8) {
                        if !tracks.isEmpty {
                            Pill(label: "Play", main: true) { player.play(tracks, from: src) }
                            Pill(label: "Save a copy") { nav.naming = .create(tracks) }
                        }
                        if p.role == "owner" {
                            Pill(label: "Delete") { Task { try? await tg.delete(p.id); Library.shared.notice = "Deleted"; nav.select(nav.tab) } }
                        } else {
                            Pill(label: "Leave") { Task { try? await tg.leaveList(p.id); Library.shared.notice = "You left \(p.title)"; nav.select(nav.tab) } }
                        }
                    }
                    .padding(.top, 6)
                    if p.role == "owner" {
                        Text("Invite").font(.text(15, .bold)).foregroundStyle(Ink.text).padding(.top, 12)
                        invite(p.editorCode, "Editors can add and remove songs", p.title)
                        invite(p.viewerCode, "Viewers can listen", p.title)
                    }
                }
                .padding(.horizontal, 22).padding(.top, 10)
                if p.entries.isEmpty {
                    Text(p.canEdit ? "Add songs from any song's menu: Add to playlist, then pick this one." : "Songs show up here when the editors add them.")
                        .font(.text(14)).foregroundStyle(Ink.sub).padding(22)
                }
                LazyVStack(spacing: 0) {
                    ForEach(Array(p.entries.enumerated()), id: \.element.id) { i, e in
                        VStack(alignment: .leading, spacing: 0) {
                            SongRow(track: e.track) { player.play(tracks, at: i, from: src) }
                                .swipeActions { if p.canEdit { Button(role: .destructive) { change { try await tg.remove(p.id, e.track.id) } } label: { Label("Remove", systemImage: "minus.circle") } } }
                            Text("Added by \(e.by)").font(.text(11)).foregroundStyle(Ink.sub).padding(.leading, 86).padding(.bottom, 4)
                        }
                        .contextMenu { if p.canEdit { Button(role: .destructive) { change { try await tg.remove(p.id, e.track.id) } } label: { Label("Remove from this playlist", systemImage: "minus.circle") } } }
                    }
                }
                .padding(.top, 10)
            } else if let error {
                Text(error).font(.text(14)).foregroundStyle(Ink.sub).padding(30)
            } else {
                ProgressView().frame(maxWidth: .infinity).padding(40)
            }
        }
        .safeAreaInset(edge: .bottom) { Color.clear.frame(height: Dock.room) }
        .page()
        .task(id: id) {
            // others may add songs: look again every 20 seconds while it's open
            while !Task.isCancelled {
                do { list = try await tg.open(id); error = nil } catch { self.error = error.localizedDescription }
                try? await Task.sleep(nanoseconds: 20_000_000_000)
            }
        }
    }

    private func change(_ act: @escaping () async throws -> Together.Shared) {
        Task {
            do { list = try await act() } catch { Library.shared.notice = error.localizedDescription }
        }
    }

    @ViewBuilder private func invite(_ code: String?, _ what: String, _ title: String) -> some View {
        if let code, !code.isEmpty {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(code).font(.text(16, .bold)).tracking(3).foregroundStyle(Ink.text)
                    Text(what).font(.text(12)).foregroundStyle(Ink.sub)
                }
                Spacer()
                ShareLink(item: "Join \"\(title)\" on ZYRUNE: zyrune://join?code=\(code) (or enter code \(code) under Shared playlists)") {
                    Text("Share").font(.text(14, .semibold)).foregroundStyle(Ink.text).padding(.horizontal, 16).frame(height: 34).background(Ink.text.opacity(0.1), in: Capsule())
                }
            }
        }
    }
}

/// Turns one of your playlists into a shared one and opens it.
@MainActor
func sharePlaylist(_ p: UserPlaylist, _ nav: Nav) {
    guard Social.shared.me != nil else {
        Library.shared.notice = "Connect Discord first to share playlists"
        nav.push(Screen.profile(""))
        return
    }
    Library.shared.notice = "Sharing \(p.name)…"
    Task {
        do {
            let s = try await Together.shared.share(p.name, p.tracks)
            try? await Together.shared.loadMine()
            nav.push(Screen.shared(s.id))
        } catch { Library.shared.notice = error.localizedDescription }
    }
}

/// Your shared playlists you can add to, in a song's "Add to playlist" menu.
struct SharedAddItems: View {
    let track: Track
    @ObservedObject private var tg = Together.shared
    var body: some View {
        let mine = tg.lists.filter(\.canEdit)
        if !mine.isEmpty {
            Divider()
            ForEach(mine) { p in
                Button("\(p.title) (shared)") {
                    Task {
                        do { _ = try await tg.add(p.id, [track]); Library.shared.notice = "Added to \(p.title)" } catch { Library.shared.notice = error.localizedDescription }
                    }
                }
            }
        }
    }
}
