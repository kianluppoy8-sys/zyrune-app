import Foundation

/// Reads Spotify links through the public embed pages (the player that sites embed): no account or
/// key. Playlists come with up to 100 songs that way, artists with their top 10.
enum Spotify {
    struct Song {
        let uri, title, artist: String
        let seconds: Int
    }

    struct Found {
        let kind, name, image: String
        let songs: [Song]
    }

    /// Whatever was pasted or opened: one link, several, or a written-out list of songs of any length.
    static func read(_ text: String, name: String? = nil) async throws -> Found {
        let filed = SongList.csv(text)
        if !filed.isEmpty { return Found(kind: "list", name: name ?? "Imported playlist", image: "", songs: filed) }
        let links = SongList.links(text)
        if links.count == 1 { return try await load(links[0].kind, links[0].id) }
        if links.isEmpty {
            let songs = SongList.songs(text)
            if !songs.isEmpty { return Found(kind: "list", name: name ?? "Imported playlist", image: "", songs: songs) }
            guard let (kind, id) = try await link(in: text) else { throw AppError("That isn't a Spotify link or a list of songs.") }
            return try await load(kind, id)
        }
        // playlists and albums come whole; their songs also name the same ones among the single links
        var whole: [String: Found] = [:], known: [String: Song] = [:], first: Found?
        for l in links where l.kind != "track" {
            let f = try await load(l.kind, l.id)
            whole[l.kind + l.id] = f
            if first == nil { first = f }
            for s in f.songs { known[s.uri] = s }
        }
        let songs = links.flatMap { l in whole[l.kind + l.id]?.songs ?? [known[l.id] ?? Song(uri: l.id, title: "", artist: "", seconds: 0)] }
        return Found(kind: "list", name: name ?? first?.name ?? "Imported playlist", image: first?.image ?? "", songs: songs.unique(\.uri))
    }

    @MainActor private static var lastAsked = Date.distantPast

    /// One song by its link. Spotify allows about fifty of these a minute, so they go one by one, and wait when told to.
    @MainActor static func song(_ id: String) async -> Song? {
        for attempt in 0..<6 {
            let wait = 1.1 - Date().timeIntervalSince(lastAsked)
            if wait > 0 { try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000)) }
            lastAsked = Date()
            do { return try await load("track", id).songs.first } catch {
                if Task.isCancelled { return nil }
                let why = error.localizedDescription
                if why.contains("429") { try? await Task.sleep(nanoseconds: 15_000_000_000) }
                else if attempt >= 2 || why.contains("doesn't exist") { return nil }
                else { try? await Task.sleep(nanoseconds: 2_000_000_000) }
            }
        }
        return nil
    }

    private static func load(_ kind: String, _ id: String) async throws -> Found {
        let html = String(decoding: try await page("https://open.spotify.com/embed/\(kind)/\(id)"), as: UTF8.self)
        guard let from = html.range(of: #"<script id="__NEXT_DATA__" type="application/json">"#),
              let to = html.range(of: "</script>", range: from.upperBound..<html.endIndex),
              let json = try? J(data: Data(html[from.upperBound..<to.lowerBound].utf8)) else { throw AppError("Spotify didn't send the \(kind)'s details") }
        let e = json["props"]["pageProps"]["state"]["data"]["entity"]
        guard e.exists else { throw AppError("That \(kind) isn't public, or Spotify changed its page") }
        let name = clean(e["name"].string.isEmpty ? e["title"].string : e["name"].string)
        let images = e["visualIdentity"]["image"].array.map { ($0["url"].string, $0["maxWidth"].int) } + e["coverArt"]["sources"].array.map { ($0["url"].string, $0["width"].int) }
        let image = images.filter { !$0.0.isEmpty }.max { $0.1 < $1.1 }?.0 ?? ""

        var songs: [Song] = []
        if kind == "track" {
            let who = e["artists"].array.map { clean($0["name"].string) }.filter { !$0.isEmpty }
            songs = [Song(uri: id, title: name, artist: who.isEmpty ? "Unknown artist" : who.joined(separator: ", "), seconds: e["duration"].int / 1000)]
        } else {
            for t in e["trackList"].array {
                let uri = t["uri"].string
                guard uri.hasPrefix("spotify:track:") else { continue } // podcast episodes and the like
                let who = clean(t["subtitle"].string)
                songs.append(Song(uri: uri.components(separatedBy: ":").last ?? uri, title: clean(t["title"].string), artist: who.isEmpty ? clean(e["subtitle"].string) : who, seconds: t["duration"].int / 1000))
            }
        }
        if songs.isEmpty { throw AppError("That \(kind) has no songs ZYRUNE can read") }
        return Found(kind: kind, name: kind == "artist" ? "\(name) · Top songs" : name, image: image, songs: songs)
    }

    /// The catalogue's copy of a song, or a plain one made from what Spotify says.
    /// Nil for a song Spotify won't name (removed, or not in your country).
    static func match(_ listed: Song, cover: String) async -> Track? {
        var s = listed
        if s.title.isEmpty { // a pasted link is only an id: its page says which song it is
            guard let named = await song(s.uri) else { return nil }
            s = named
        }
        let who = s.artist.components(separatedBy: ", ").first ?? s.artist, written = s.uri.hasPrefix("list:")
        if let t = await Catalog.shared.match(s.title, who, s.seconds) { return t }
        if written, let t = await Catalog.shared.match(who, s.title, s.seconds) { return t }
        return Track(id: written ? "tx:" + s.uri.dropFirst(5) : "sp:" + s.uri, title: s.title, artist: s.artist, cover: cover, coverSmall: cover, duration: s.seconds)
    }

    private static func link(in text: String) async throws -> (String, String)? {
        if let l = parse(text) { return l }
        // spotify.link short links say where they lead
        guard let r = text.range(of: #"https?://(spotify\.link|spoti\.fi)/[^\s"'<>]+"#, options: .regularExpression), let url = URL(string: String(text[r])) else { return nil }
        var ask = URLRequest(url: url, timeoutInterval: 15)
        ask.setValue(Http.desktopUA, forHTTPHeaderField: "User-Agent")
        let (data, answer) = try await URLSession.shared.data(for: ask)
        return parse(answer.url?.absoluteString ?? "") ?? parse(String(decoding: data, as: UTF8.self))
    }

    private static func parse(_ s: String) -> (String, String)? {
        let pattern = #"(?:open\.spotify\.com/(?:intl-[\w-]+/)?(?:embed/)?|spotify:)(track|album|playlist|artist)[/:]([A-Za-z0-9]{22})"#
        let ns = s as NSString
        guard let re = try? NSRegularExpression(pattern: pattern), let m = re.firstMatch(in: s, range: NSRange(location: 0, length: ns.length)) else { return nil }
        return (ns.substring(with: m.range(at: 1)), ns.substring(with: m.range(at: 2)))
    }

    private static func page(_ address: String) async throws -> Data {
        var r = URLRequest(url: URL(string: address)!, timeoutInterval: 20)
        r.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1", forHTTPHeaderField: "User-Agent")
        r.setValue("en", forHTTPHeaderField: "Accept-Language")
        let (data, answer) = try await URLSession.shared.data(for: r)
        let code = (answer as? HTTPURLResponse)?.statusCode ?? 0
        if code == 404 { throw AppError("Spotify says that doesn't exist, or it's private") }
        guard (200..<300).contains(code) else { throw AppError("Spotify answered \(code)") }
        return data
    }

    private static func clean(_ s: String) -> String { s.replacingOccurrences(of: "\u{00A0}", with: " ").trimmingCharacters(in: .whitespaces) }
}
