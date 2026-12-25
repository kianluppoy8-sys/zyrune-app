import Foundation

/// Swaps playlists and favorites with ZYRUNE on a PC over Wi-Fi. The PC's QR code, read by the iPhone's
/// Camera, opens "zyrune://pair?a=<ip>:<port>&k=<key>": the iPhone fetches the PC's library, adds what
/// it hasn't got, then sends its own. Nothing is removed on either side, and only home-network addresses are used.
enum Transfer {
    struct Pairing {
        let base: URL
        let key: String
    }

    static func parse(_ url: URL) -> Pairing? {
        guard url.scheme == "zyrune", url.host == "pair",
              let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems else { return nil }
        let a = items.first { $0.name == "a" }?.value ?? ""
        let k = items.first { $0.name == "k" }?.value ?? ""
        let parts = a.split(separator: ":").map(String.init)
        guard parts.count == 2, let port = Int(parts[1]), (1...65535).contains(port), home(parts[0]) else { return nil }
        guard k.count == 32, k.allSatisfy({ $0.isHexDigit && !$0.isUppercase }) else { return nil }
        guard let base = URL(string: "http://\(parts[0]):\(port)/zyrune/library") else { return nil }
        return Pairing(base: base, key: k)
    }

    /// 10.x, 172.16–31.x or 192.168.x: a home network, never the internet.
    private static func home(_ ip: String) -> Bool {
        let n = ip.split(separator: ".").compactMap { Int($0) }
        guard n.count == 4, n.allSatisfy({ (0...255).contains($0) }) else { return false }
        return n[0] == 10 || (n[0] == 192 && n[1] == 168) || (n[0] == 172 && (16...31).contains(n[1]))
    }

    private static func track(_ o: [String: Any]) -> Track? {
        guard let id = o["id"] as? String, id.range(of: #"^(dz|sp|tx|yt):[\w.-]{1,80}$"#, options: .regularExpression) != nil,
              let title = o["title"] as? String, !title.isEmpty else { return nil }
        func text(_ k: String) -> String { String((o[k] as? String ?? "").prefix(300)) }
        func pic(_ k: String) -> String { let s = text(k); return s.hasPrefix("https://") ? s : "" }
        func number(_ k: String) -> Int { (o[k] as? NSNumber)?.intValue ?? 0 }
        return Track(id: id, title: String(title.prefix(300)), artist: text("artist"), artistId: number("artistId"), album: text("album"),
                     albumId: number("albumId"), cover: pic("cover"), coverSmall: pic("coverSmall"), duration: max(0, number("duration")),
                     explicit: (o["explicit"] as? Bool) ?? false)
    }

    private static func tracks(_ value: Any?) -> [Track] {
        let list: [[String: Any]] = (value as? [[String: Any]]) ?? []
        return list.prefix(10000).compactMap { track($0) }
    }

    private static func json(_ t: Track) -> [String: Any] {
        ["id": t.id, "title": t.title, "artist": t.artist, "artistId": t.artistId, "album": t.album, "albumId": t.albumId,
         "cover": t.cover, "coverSmall": t.coverSmall, "duration": t.duration, "explicit": t.explicit]
    }

    /// This iPhone's favorites and playlists, as the apps share them.
    @MainActor
    static func mine() -> [String: Any] {
        let lib = Library.shared
        return [
            "app": "zyrune", "v": 1, "from": "iPhone",
            "liked": lib.liked.map(json),
            "playlists": lib.playlists.map { ["name": $0.name, "tracks": $0.tracks.map(json)] as [String: Any] },
        ]
    }

    /// Adds a shared library (a PC's, or the Discord backup) to this one. Returns what came in.
    @MainActor
    static func take(_ came: [String: Any]) -> (songs: Int, playlists: Int) {
        let raw: [[String: Any]] = (came["playlists"] as? [[String: Any]]) ?? []
        var lists: [(String, [Track])] = []
        for p in raw.prefix(500) {
            let name: String = p["name"] as? String ?? ""
            lists.append((String(name.prefix(100)), tracks(p["tracks"])))
        }
        return Library.shared.mergeIn(liked: tracks(came["liked"]), lists: lists)
    }

    /// What the PC sent, added to the library; then the iPhone's own goes back. Returns what came in.
    @MainActor
    static func run(_ p: Pairing) async throws -> (songs: Int, playlists: Int) {
        var get = URLRequest(url: p.base, timeoutInterval: 20)
        get.setValue(p.key, forHTTPHeaderField: "X-Zyrune-Key")
        let (data, answer) = try await URLSession.shared.data(for: get)
        let code = (answer as? HTTPURLResponse)?.statusCode ?? 0
        if code == 404 { throw AppError("That code has expired. Open “Your phone” on the PC again") }
        guard (200..<300).contains(code), let came = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              came["app"] as? String == "zyrune" else { throw AppError("That code isn't from ZYRUNE") }
        let raw: [[String: Any]] = (came["playlists"] as? [[String: Any]]) ?? []
        var lists: [(String, [Track])] = []
        for p in raw.prefix(500) {
            let name: String = p["name"] as? String ?? ""
            lists.append((String(name.prefix(100)), tracks(p["tracks"])))
        }
        let got = Library.shared.mergeIn(liked: tracks(came["liked"]), lists: lists)

        let lib = Library.shared
        let mine: [String: Any] = [
            "app": "zyrune", "v": 1, "from": "iPhone",
            "liked": lib.liked.map(json),
            "playlists": lib.playlists.map { ["name": $0.name, "tracks": $0.tracks.map(json)] as [String: Any] },
        ]
        var post = URLRequest(url: p.base, timeoutInterval: 30)
        post.httpMethod = "POST"
        post.setValue(p.key, forHTTPHeaderField: "X-Zyrune-Key")
        post.setValue("iPhone", forHTTPHeaderField: "X-Zyrune-Device")
        post.setValue("application/json", forHTTPHeaderField: "Content-Type")
        post.httpBody = try JSONSerialization.data(withJSONObject: mine)
        let (_, sent) = try await URLSession.shared.data(for: post)
        guard ((sent as? HTTPURLResponse)?.statusCode ?? 0) < 300 else { throw AppError("Your PC didn't take the playlists") }
        return got
    }

    /// From the QR code to a message on screen.
    @MainActor
    static func open(_ url: URL) {
        guard let p = parse(url) else {
            Library.shared.notice = "That code isn't from ZYRUNE for PC"
            return
        }
        Library.shared.notice = "Copying with your PC…"
        Task { @MainActor in
            do {
                let got = try await run(p)
                if got.songs == 0 {
                    Library.shared.notice = "All set. Your iPhone already had everything, and your PC got yours"
                } else {
                    let lists = got.playlists > 0 ? "\(got.playlists) playlist\(got.playlists == 1 ? "" : "s") and " : ""
                    Library.shared.notice = "Got \(lists)\(got.songs) song\(got.songs == 1 ? "" : "s") from your PC, and sent yours"
                }
            } catch let e as AppError {
                Library.shared.notice = e.message
            } catch {
                Library.shared.notice = "Couldn't reach your PC. Same Wi-Fi, with “Your phone” open in ZYRUNE?"
            }
        }
    }
}
