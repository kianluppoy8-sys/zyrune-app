import SwiftUI
import AuthenticationServices
import CryptoKit
import Security

/// Your Discord account in ZYRUNE, as in the PC app: sign in with Discord, and your top songs, artists
/// and albums go to a ZYRUNE community server (desktop/social/server.js), where friends who also use
/// ZYRUNE see each other. Nothing is sent until you connect; Discord only lets ZYRUNE read your name and picture.
@MainActor
final class Social: ObservableObject {
    static let shared = Social()
    /// The same Discord application as ZYRUNE for PC (desktop/app/lib/discord.js).
    static let clientId = "1583628358862897335"
    /// The address Discord sends phone apps back to; it doesn't accept other app addresses.
    static let scheme = "discord-\(clientId)"
    static let redirect = "\(scheme):/authorize/callback"

    struct Profile: Codable, Equatable { var id: String; var username: String; var name: String; var avatar: String }
    struct Friend: Identifiable { var id: String; var username: String; var name: String; var avatar: String; var stats: [String: Any]? }

    @Published private(set) var me: Profile?
    /// Where everyone's top lists are kept: the ZYRUNE website. Fixed, so nobody has to set anything up.
    let server = "https://zyrune-website.vercel.app/api"
    private var auto: Task<Void, Never>?
    private var token: String?
    private var session: ASWebAuthenticationSession?
    private let anchor = SignInAnchor()

    private init() {
        let d = UserDefaults.standard
        if let t = d.string(forKey: "discord.token"), d.double(forKey: "discord.expires") > Date().timeIntervalSince1970,
           let data = d.data(forKey: "discord.profile"), let p = try? JSONDecoder().decode(Profile.self, from: data) {
            token = t
            me = p
        }
    }

    /// Opens Discord's sign-in sheet; returns a line for the notice.
    func connect() async -> String {
        // PKCE: Discord hands back a one-time code, swapped here for a sign-in with this secret. No client secret.
        let state = UUID().uuidString.replacingOccurrences(of: "-", with: "")
        var bytes = [UInt8](repeating: 0, count: 48)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        let verifier = Social.base64url(Data(bytes))
        let challenge = Social.base64url(Data(SHA256.hash(data: Data(verifier.utf8))))
        var c = URLComponents(string: "https://discord.com/oauth2/authorize")!
        c.queryItems = [
            URLQueryItem(name: "client_id", value: Social.clientId),
            URLQueryItem(name: "redirect_uri", value: Social.redirect),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "scope", value: "identify openid sdk.social_layer_presence"),
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "code_challenge", value: challenge),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "prompt", value: "consent"),
        ]
        guard let url = c.url else { return "Couldn't open Discord" }
        let back: URL? = await withCheckedContinuation { (done: CheckedContinuation<URL?, Never>) in
            let s = ASWebAuthenticationSession(url: url, callbackURLScheme: Social.scheme) { answer, _ in done.resume(returning: answer) }
            s.presentationContextProvider = anchor
            session = s
            if !s.start() { done.resume(returning: nil) }
        }
        session = nil
        guard let back else { return "Discord sign-in was cancelled" }
        let p: [String: String] = Social.fields(back.query ?? back.fragment ?? "")
        if let error = p["error"] { return error == "access_denied" ? "Discord sign-in was cancelled" : "Discord said: \(error)" }
        guard let code = p["code"], !code.isEmpty else { return "Discord sent no sign-in" }
        guard p["state"] == state else { return "That Discord sign-in didn't come from this app" }
        guard let signIn = await Social.exchange(code, verifier) else { return "Couldn't reach Discord. Try again" }
        let (got, seconds) = signIn
        guard let profile = try? await Social.fetchMe(got) else { return "Couldn't reach Discord. Try again" }
        let d = UserDefaults.standard
        d.set(got, forKey: "discord.token")
        d.set(Date().timeIntervalSince1970 + seconds, forKey: "discord.expires")
        d.set(try? JSONEncoder().encode(profile), forKey: "discord.profile")
        token = got
        me = profile
        DiscordPresence.shared.signIn(presenceToken)
        _ = await sync()
        await backupSync()
        return "Connected as @\(profile.username)"
    }

    func disconnect() {
        token = nil
        me = nil
        DiscordPresence.shared.signIn(nil)
        let d = UserDefaults.standard
        for k in ["discord.token", "discord.expires", "discord.profile", "discord.scope"] { d.removeObject(forKey: k) }
    }

    /// The sign-in, when it may also show what you play on Discord (connected since phone status came).
    var presenceToken: String? {
        (UserDefaults.standard.string(forKey: "discord.scope") ?? "").contains("sdk.social_layer") ? token : nil
    }

    /// Connected before phone status came: connect again once to show what you play.
    var needsReconnect: Bool { token != nil && presenceToken == nil }

    /// Syncs now, and again every ten minutes while ZYRUNE is open. Nothing is sent until Discord is connected.
    func startAuto() {
        guard auto == nil else { return }
        DiscordPresence.shared.signIn(presenceToken)
        auto = Task { [weak self] in
            while !Task.isCancelled {
                if let self, self.me != nil { _ = await self.sync(); await self.backupSync() }
                try? await Task.sleep(nanoseconds: 600_000_000_000)
            }
        }
    }

    /// Your playlists with your Discord account. The first time on this iPhone, what's kept is added here (nothing
    /// is removed); after that, this iPhone's playlists are added to what's kept, when they changed.
    func backupSync() async {
        guard let token, let id = me?.id else { return }
        let d = UserDefaults.standard
        if d.string(forKey: "backup.restored") != id {
            guard let answer = await call("/backup", token, nil),
                  let o = (try? JSONSerialization.jsonObject(with: answer)) as? [String: Any] else { return }   // try again later
            if let kept = o["backup"] as? [String: Any], kept["app"] as? String == "zyrune" {
                let got = Transfer.take(kept)
                let parts = [got.playlists > 0 ? "\(got.playlists) playlist\(got.playlists == 1 ? "" : "s")" : nil,
                             got.songs > 0 ? "\(got.songs) song\(got.songs == 1 ? "" : "s")" : nil].compactMap { $0 }
                if !parts.isEmpty { Library.shared.notice = "Got \(parts.joined(separator: " and ")) from your Discord backup" }
            }
            d.set(id, forKey: "backup.restored")
            d.removeObject(forKey: "backup.sent")
        }
        guard let body = try? JSONSerialization.data(withJSONObject: Transfer.mine(), options: [.sortedKeys]) else { return }
        let sum = SHA256.hash(data: body).map { String(format: "%02x", $0) }.joined()
        if d.string(forKey: "backup.sent") == sum { return }
        if await call("/backup", token, body) != nil { d.set(sum, forKey: "backup.sent") }
    }

    /// Sends your top lists to the community server. True when it took them.
    func sync() async -> Bool {
        guard let token, !server.isEmpty else { return false }
        let body: [String: Any] = ["stats": stats()]
        guard let data = try? JSONSerialization.data(withJSONObject: body) else { return false }
        return await call("/sync", token, data) != nil
    }

    /// Everyone else on the community server.
    func friends() async -> [Friend] {
        guard let token, !server.isEmpty, let data = await call("/friends", token, nil),
              let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let list = o["friends"] as? [[String: Any]] else { return [] }
        return list.map { f in
            Friend(id: f["id"] as? String ?? "", username: f["username"] as? String ?? "", name: f["name"] as? String ?? "",
                   avatar: f["avatar"] as? String ?? "", stats: f["stats"] as? [String: Any])
        }
    }

    /// The same shape the PC app sends: top songs, artists and albums with time listened.
    func stats() -> [String: Any] {
        let all: Orbit.AllTime = Orbit.shared.allTime(top: 25)
        let songs: [[String: Any]] = all.songs.map { s in
            let t: Track = s.track
            return ["id": t.id, "title": t.title, "artist": t.artist, "artistId": t.artistId, "album": t.album, "cover": t.cover,
                    "coverSmall": t.coverSmall, "duration": t.duration, "ms": Int(s.seconds * 1000), "plays": s.plays]
        }
        let artists: [[String: Any]] = all.artists.map { a in ["name": a.name, "id": a.id, "cover": a.cover, "ms": Int(a.seconds * 1000), "plays": a.plays] }
        let albums: [[String: Any]] = all.albums.map { a in ["title": a.title, "artist": a.artist, "cover": a.cover, "ms": Int(a.seconds * 1000), "plays": a.plays] }
        return ["songs": songs, "artists": artists, "albums": albums]
    }

    /// Listen Together and shared playlists (/together). Throws the server's own message ("No room with that code").
    func together(_ body: [String: Any]) async throws -> J {
        guard let token else { throw AppError("Connect Discord first") }
        var r = URLRequest(url: URL(string: server + "/together")!, timeoutInterval: 12)
        r.httpMethod = "POST"
        r.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.httpBody = try JSONSerialization.data(withJSONObject: body)
        guard let (data, answer) = try? await URLSession.shared.data(for: r) else { throw AppError("No connection to the ZYRUNE server") }
        let o = (try? J(data: data)) ?? J(nil)
        guard ((answer as? HTTPURLResponse)?.statusCode ?? 0) / 100 == 2 else {
            throw AppError(o["error"].string.isEmpty ? "The ZYRUNE server is out of reach" : o["error"].string)
        }
        return o
    }

    private func call(_ path: String, _ token: String, _ body: Data?) async -> Data? {
        guard let url = URL(string: server + path) else { return nil }
        var r = URLRequest(url: url, timeoutInterval: 10)
        r.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        if let body {
            r.httpMethod = "POST"
            r.setValue("application/json", forHTTPHeaderField: "Content-Type")
            r.httpBody = body
        }
        guard let (data, response) = try? await URLSession.shared.data(for: r),
              let code = (response as? HTTPURLResponse)?.statusCode, (200..<300).contains(code) else { return nil }
        return data
    }

    private static func base64url(_ d: Data) -> String {
        d.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }

    /// The one-time code and its secret, swapped for a sign-in: (token, seconds it lasts).
    private static func exchange(_ code: String, _ verifier: String) async -> (String, Double)? {
        var r = URLRequest(url: URL(string: "https://discord.com/api/v10/oauth2/token")!, timeoutInterval: 15)
        r.httpMethod = "POST"
        r.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        var form = URLComponents()
        form.queryItems = [
            URLQueryItem(name: "client_id", value: clientId), URLQueryItem(name: "grant_type", value: "authorization_code"),
            URLQueryItem(name: "code", value: code), URLQueryItem(name: "redirect_uri", value: redirect), URLQueryItem(name: "code_verifier", value: verifier),
        ]
        r.httpBody = form.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B").data(using: .utf8)
        guard let (data, response) = try? await URLSession.shared.data(for: r),
              ((response as? HTTPURLResponse)?.statusCode ?? 0) == 200,
              let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let token = o["access_token"] as? String else { return nil }
        UserDefaults.standard.set(o["scope"] as? String ?? "", forKey: "discord.scope")
        return (token, (o["expires_in"] as? NSNumber)?.doubleValue ?? 604800)
    }

    private static func fetchMe(_ token: String) async throws -> Profile {
        var r = URLRequest(url: URL(string: "https://discord.com/api/v10/users/@me")!, timeoutInterval: 15)
        r.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let (data, response) = try await URLSession.shared.data(for: r)
        guard let code = (response as? HTTPURLResponse)?.statusCode, (200..<300).contains(code),
              let u = (try JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let id = u["id"] as? String, let username = u["username"] as? String else { throw AppError("Discord didn't answer") }
        let avatar: String
        if let hash = u["avatar"] as? String, !hash.isEmpty {
            avatar = "https://cdn.discordapp.com/avatars/\(id)/\(hash).png?size=128"
        } else {
            let n: UInt64 = ((UInt64(id) ?? 0) >> 22) % 6
            avatar = "https://cdn.discordapp.com/embed/avatars/\(n).png"
        }
        let name: String = (u["global_name"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? username
        return Profile(id: id, username: username, name: name, avatar: avatar)
    }

    private static func fields(_ s: String) -> [String: String] {
        var out: [String: String] = [:]
        for part in s.split(separator: "&") {
            let kv = part.split(separator: "=", maxSplits: 1).map(String.init)
            if kv.count == 2 { out[kv[0].removingPercentEncoding ?? kv[0]] = kv[1].removingPercentEncoding ?? kv[1] }
        }
        return out
    }
}

/// Where the Discord sign-in sheet is shown.
final class SignInAnchor: NSObject, ASWebAuthenticationPresentationContextProviding {
    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        return scenes.flatMap { $0.windows }.first { $0.isKeyWindow } ?? ASPresentationAnchor()
    }
}

/// Time listened, short: "3.4 hrs" or "25 min".
func hoursListened(_ seconds: Double) -> String {
    if seconds >= 3600 { return String(format: "%.1f hrs", seconds / 3600) }
    return "\(max(1, Int(seconds / 60))) min"
}

/// Your profile, as on the PC: Discord, your top lists of all time, and friends on the community server.
struct ProfileView: View {
    let friendId: String
    @EnvironmentObject private var player: Player
    @EnvironmentObject private var nav: Nav
    @EnvironmentObject private var mood: Mood
    @ObservedObject private var social = Social.shared
    @State private var friends: [Social.Friend]?
    @State private var busy = false

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 0) {
                if friendId.isEmpty {
                    mine
                } else if let f = friends?.first(where: { $0.id == friendId }) {
                    SimilarTasteView(friend: f)
                } else if friends == nil {
                    ProgressView().frame(maxWidth: .infinity).padding(40)
                } else {
                    note("This friend hasn't synced to ZYRUNE yet.")
                }
            }
            .padding(.bottom, Dock.room)
        }
        .buttonStyle(Press())
        .page()
        .task(id: social.me?.id ?? "") { await load() }
    }

    private func load() async {
        friends = nil
        if social.me == nil { friends = []; return }
        friends = await social.friends()
    }

    private func say(_ text: String) { Library.shared.notice = text }

    @ViewBuilder
    private var mine: some View {
        let all: Orbit.AllTime = Orbit.shared.allTime(top: 5)
        HStack(spacing: 16) {
            if let me = social.me {
                Cover(address: me.avatar, icon: "person.fill").frame(width: 84, height: 84).clipShape(Circle())
            } else {
                Image(systemName: "person.fill").font(.system(size: 36)).foregroundStyle(.white)
                    .frame(width: 84, height: 84).background(Color(red: 0.345, green: 0.396, blue: 0.949), in: Circle())
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(social.me.map { "@\($0.username)" } ?? "Not connected").font(.display(26)).foregroundStyle(Ink.text).lineLimit(1)
                Text(all.seconds > 0 ? "\(hoursListened(all.seconds)) listened on this iPhone" : "Play a few songs and your top lists show up here")
                    .font(.text(13)).foregroundStyle(Ink.sub)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 22).padding(.top, 14)
        HStack(spacing: 10) {
            if social.me == nil {
                pill("Connect Discord", main: true) {
                    Task { say(await social.connect()) }
                }
            } else {
                pill("Disconnect", main: false) {
                    social.disconnect()
                    say("Discord disconnected")
                }
            }
        }
        .padding(.horizontal, 22).padding(.top, 16)
        if social.me == nil {
            note("Connect your Discord account to back up your playlists and favorites, and share your top songs with friends who use ZYRUNE. Everything syncs by itself. Only your Discord name and picture are read.")
        }

        title("Top songs")
        if all.songs.isEmpty { note("No listening time recorded yet.") }
        ForEach(Array(all.songs.enumerated()), id: \.offset) { i, s in
            Button { player.play(all.songs.map(\.track), at: i, from: Ref(kind: .picks, key: "profile", title: "Top songs")) } label: {
                line(i, s.track.thumb, s.track.title, s.track.artist, hoursListened(s.seconds), "music.note", round: false)
            }
        }
        title("Top artists")
        if all.artists.isEmpty { note("Nothing yet.") }
        ForEach(Array(all.artists.enumerated()), id: \.offset) { i, a in
            Button { if a.id != 0 { nav.open(Ref(kind: .artist, key: String(a.id), title: a.name)) } } label: {
                line(i, a.cover, a.name, "Artist", hoursListened(a.seconds), "person.fill", round: true)
            }
        }
        title("Top albums")
        if all.albums.isEmpty { note("Nothing yet.") }
        ForEach(Array(all.albums.enumerated()), id: \.offset) { i, a in
            line(i, a.cover, a.title, a.artist, hoursListened(a.seconds), "square.stack", round: false)
        }

        title("People you may know who listen to ZYRUNE")
        if social.me == nil {
            note("Connect Discord to find friends on ZYRUNE.")
        } else if let friends {
            if friends.isEmpty { note("No friends here yet. Friends show up here once they connect Discord in ZYRUNE.") }
            ForEach(Array(friends.enumerated()), id: \.offset) { i, f in
                Button { nav.push(Screen.profile(f.id)) } label: {
                    line(i, f.avatar, "@\(f.username)", f.name.isEmpty || f.name == f.username ? "Listening on ZYRUNE" : f.name, nil, "person.fill", round: true)
                }
            }
        } else {
            ProgressView().frame(maxWidth: .infinity).padding(20)
        }

    }

    private func pill(_ text: String, main: Bool, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            Text(text).font(.text(15, .semibold)).foregroundStyle(main ? Theme.now.ink : Ink.text)
                .padding(.horizontal, 20).frame(height: 44)
                .background(main ? mood.accent : Ink.text.opacity(0.1), in: Capsule())
        }
    }
}

/// How alike you two are, and what to try from their top lists: the PC app's Similar Taste.
struct SimilarTasteView: View {
    let friend: Social.Friend
    @EnvironmentObject private var player: Player

    private struct Pick { var track: Track; var why: String; var rank: Double }

    var body: some View {
        let mine: [String: Any] = Social.shared.stats()
        let theirs: [String: Any] = friend.stats ?? [:]
        let myArtists: Set<String> = Set(SimilarTasteView.rows(mine["artists"]).map { ($0["name"] as? String ?? "").lowercased() })
        let mySongs: Set<String> = Set(SimilarTasteView.rows(mine["songs"]).map { $0["id"] as? String ?? "" })
        let myAlbums: Set<String> = Set(SimilarTasteView.rows(mine["albums"]).map { (($0["title"] as? String ?? "") + "|" + ($0["artist"] as? String ?? "")).lowercased() })
        let theirArtists: [String] = SimilarTasteView.rows(theirs["artists"]).map { $0["name"] as? String ?? "" }
        let shared: [String] = theirArtists.filter { myArtists.contains($0.lowercased()) }
        let union: Int = max(1, myArtists.union(theirArtists.map { $0.lowercased() }).count)
        let picks: [Pick] = SimilarTasteView.rows(theirs["songs"]).compactMap { s -> Pick? in
            let id: String = s["id"] as? String ?? ""
            if id.isEmpty || mySongs.contains(id) { return nil }
            let artist: String = s["artist"] as? String ?? ""
            let album: String = s["album"] as? String ?? ""
            let main: String = (artist.components(separatedBy: ", ").first ?? artist).trimmingCharacters(in: .whitespaces).lowercased()
            let sameArtist: Bool = myArtists.contains(main)
            let sameAlbum: Bool = myAlbums.contains((album + "|" + artist).lowercased())
            let n: Double = 1 + (sameArtist ? 3 : 0) + (sameAlbum ? 4 : 0)
            let track = Track(id: id, title: s["title"] as? String ?? "", artist: artist, artistId: s["artistId"] as? Int ?? 0, album: album,
                              cover: s["cover"] as? String ?? "", coverSmall: s["coverSmall"] as? String ?? "", duration: s["duration"] as? Int ?? 0)
            let ms: Double = Double(s["ms"] as? Int ?? 0)
            return Pick(track: track, why: sameAlbum ? "Same album" : sameArtist ? "Same artist" : "Popular with them", rank: n * 1e12 + ms)
        }.sorted { $0.rank > $1.rank }
        let top: [Pick] = Array(picks.prefix(8))
        let albums: [[String: Any]] = Array(SimilarTasteView.rows(theirs["albums"]).filter { a in
            !myAlbums.contains(((a["title"] as? String ?? "") + "|" + (a["artist"] as? String ?? "")).lowercased())
        }.prefix(5))

        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 16) {
                Cover(address: friend.avatar, icon: "person.fill").frame(width: 84, height: 84).clipShape(Circle())
                VStack(alignment: .leading, spacing: 4) {
                    Text("@\(friend.username)").font(.display(26)).foregroundStyle(Ink.text).lineLimit(1)
                    Text("You match \(Int(Double(shared.count) / Double(union) * 100))% of top artists").font(.text(13)).foregroundStyle(Ink.sub)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 22).padding(.top, 14)
            title("Artists you both play")
            if shared.isEmpty { note("No shared top artists yet.") } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(shared.prefix(10), id: \.self) { a in
                            Text(a).font(.text(13, .medium)).foregroundStyle(Ink.text).padding(.horizontal, 14).padding(.vertical, 9).smoked(18)
                        }
                    }
                    .padding(.horizontal, 22)
                }
            }
            title("Songs you might like")
            if top.isEmpty { note("Nothing new from their top songs yet. Play more to build overlap.") }
            ForEach(Array(top.enumerated()), id: \.offset) { i, p in
                Button { player.play(top.map(\.track), at: i, from: Ref(kind: .picks, key: "similar-\(friend.id)", title: "Similar Taste · @\(friend.username)")) } label: {
                    line(i, p.track.thumb, p.track.title, "\(p.track.artist) · \(p.why)", nil, "music.note", round: false)
                }
            }
            title("Their top albums")
            if albums.isEmpty { note("No albums to recommend yet.") }
            ForEach(Array(albums.enumerated()), id: \.offset) { i, a in
                line(i, a["cover"] as? String ?? "", a["title"] as? String ?? "", a["artist"] as? String ?? "", hoursListened(Double(a["ms"] as? Int ?? 0) / 1000), "square.stack", round: false)
            }
        }
    }

    private static func rows(_ value: Any?) -> [[String: Any]] { value as? [[String: Any]] ?? [] }
}

private func title(_ text: String) -> some View {
    Text(text).font(.display(24)).foregroundStyle(Ink.text).padding(.horizontal, 22).padding(.top, 30).padding(.bottom, 10)
}

private func note(_ text: String) -> some View {
    Text(text).font(.text(13)).foregroundStyle(Ink.sub).padding(.horizontal, 22).padding(.vertical, 6)
}

private func line(_ i: Int, _ image: String, _ name: String, _ sub: String, _ end: String?, _ icon: String, round: Bool) -> some View {
    HStack(spacing: 12) {
        Text("\(i + 1)").font(.text(15, .semibold)).foregroundStyle(Ink.sub).frame(width: 26)
        Cover(address: image, icon: icon).frame(width: 48, height: 48)
            .clipShape(RoundedRectangle(cornerRadius: round ? 24 : Ink.corner(6), style: .continuous))
        VStack(alignment: .leading, spacing: 2) {
            Text(name).font(.text(15, .medium)).foregroundStyle(Ink.text).lineLimit(1)
            Text(sub).font(.text(12)).foregroundStyle(Ink.sub).lineLimit(1)
        }
        Spacer(minLength: 8)
        if let end { Text(end).font(.text(12)).foregroundStyle(Ink.sub) } else { Image(systemName: "chevron.right").font(.system(size: 12)).foregroundStyle(Ink.sub) }
    }
    .padding(.horizontal, 22).padding(.vertical, 7).contentShape(Rectangle())
}

/// The profile pill at the top of the home screen: Connect Discord until you do, then your picture and name.
/// It always shows, so people can find it. `short` keeps just the round picture, for small screens.
struct DiscordChip: View {
    var short = false
    @EnvironmentObject private var nav: Nav
    @ObservedObject private var social = Social.shared

    var body: some View {
        Button {
            if social.me == nil { Task { Library.shared.notice = await social.connect() } }
            else { nav.push(Screen.profile("")) }
        } label: {
            HStack(spacing: 9) {
                face
                if !short {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(social.me.map { $0.name.isEmpty ? $0.username : $0.name } ?? "Connect Discord")
                            .font(.text(13, .semibold)).foregroundStyle(Ink.text).lineLimit(1)
                        Text(social.me.map { "@\($0.username)" } ?? "Show your profile")
                            .font(.text(11)).foregroundStyle(Ink.sub).lineLimit(1)
                    }
                }
            }
            .padding(.leading, 4).padding(.trailing, short ? 4 : 14)
            .frame(height: 40).frame(maxWidth: 190, alignment: .leading)
            .background(Ink.text.opacity(0.07), in: Capsule())
            .overlay(Capsule().stroke(Ink.text.opacity(0.12), lineWidth: 1))
        }
        .buttonStyle(Press())
        .accessibilityLabel(social.me == nil ? "Connect Discord" : "Your profile")
    }

    @ViewBuilder
    private var face: some View {
        if let me = social.me {
            Cover(address: me.avatar, icon: "person.fill").frame(width: 32, height: 32).clipShape(Circle())
                .overlay(Circle().stroke(Theme.now.accent.opacity(0.75), lineWidth: 2))
                .overlay(alignment: .bottomTrailing) {
                    Circle().fill(Color(red: 0.137, green: 0.647, blue: 0.353)).frame(width: 7, height: 7)
                        .padding(2).background(Color(white: 0.08), in: Circle()).offset(x: 1, y: 1)
                }
        } else {
            Image(systemName: "person.crop.circle.badge.plus").font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
                .frame(width: 32, height: 32).background(Color(red: 0.345, green: 0.396, blue: 0.949), in: Circle())
        }
    }
}
