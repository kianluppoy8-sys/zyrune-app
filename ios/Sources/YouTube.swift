import Foundation
import CryptoKit

/// Finds each song on YouTube Music and gets an audio address AVPlayer can play. The same requests
/// as the Android app's YouTube.kt: keep the two in step when YouTube changes something.
actor YouTube {
    static let shared = YouTube()

    struct Stream {
        let url: URL
        let seconds: Double
        let expires: Date
    }

    struct Song {
        let videoId, title, artists: String
        let duration: Int
        var album: String = ""
        var thumb: String = ""

        /// A YouTube Music song as a ZYRUNE track ("yt:<video>"): what's tapped is what plays.
        var track: Track {
            let big = thumb.replacingOccurrences(of: #"=w\d+-h\d+"#, with: "=w544-h544", options: .regularExpression)
            return Track(id: "yt:" + videoId, title: title, artist: artists, album: album, cover: big,
                         coverSmall: big.replacingOccurrences(of: "=w544-h544", with: "=w226-h226"), duration: duration)
        }
    }

    static let visionUA = "Mozilla/5.0 (Macintosh; Intel Mac OS X 15_7_3) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Safari/605.1.15"
    private static let visionVersion = "1.02"
    private static let music = "https://music.youtube.com/youtubei/v1"
    /// YouTube Music's "Songs" filter: official album tracks, not videos or covers.
    private static let songsOnly = "EgWKAQIIAWoKEAkQBRAKEAMQBA%3D%3D"

    private var visitor: String? = UserDefaults.standard.string(forKey: "yt.visitor")
    /// The visitor id whose audio addresses are known to play.
    private var proven: String?
    private var ids: [String: String] = (UserDefaults.standard.dictionary(forKey: "yt.ids3") as? [String: String]) ?? [:]
    private var streams: [String: Stream] = [:]
    private var running: [String: Task<Stream, Error>] = [:]

    /// The song's audio. Two callers asking for the same song share one lookup.
    func stream(for t: Track) async throws -> Stream {
        if let s = streams[t.id], s.expires > Date() { return s }
        if let job = running[t.id] { return try await job.value }
        let job = Task { try await self.lookUp(t) }
        running[t.id] = job
        defer { running[t.id] = nil }
        let s = try await job.value
        streams[t.id] = s
        return s
    }

    /// The player was refused an address that had looked fine: every address from this visitor id is suspect.
    func refused() {
        distrust(visitor)
        streams.removeAll()
    }

    private func lookUp(_ t: Track) async throws -> Stream {
        let id = try await videoId(t)
        do {
            return try await audio(id)
        } catch let e as Gone {
            // the remembered upload went away: find another one
            ids[t.id] = nil
            let other = try await videoId(t, avoid: id)
            if other == id { throw AppError(e.reason) }
            return try await audio(other)
        }
    }

    // MARK: search

    private func videoId(_ t: Track, avoid: String? = nil) async throws -> String {
        // a song from YouTube Music's own catalogue carries its video: nothing to look for
        if avoid == nil, t.id.hasPrefix("yt:") { return String(t.id.dropFirst(3)) }
        if avoid == nil, let id = ids[t.id] { return id }
        let query = t.mainArtist.isEmpty ? t.title : "\(t.mainArtist) \(t.title)"
        // YouTube Music's songs, asked a few ways (with the album, every artist, the title alone) before all of YouTube
        var ways: [String] = [query]
        if !t.album.isEmpty, t.album.lowercased() != t.title.lowercased() { ways.append("\(t.title) \(t.album)") }
        if !t.artist.isEmpty, t.artist != t.mainArtist { ways.append("\(t.artist) \(t.title)") }
        ways.append(t.title)
        var best: String? = nil
        var tried = Set<String>()
        for q in ways where !tried.contains(q) {
            tried.insert(q)
            let found: [Song] = (try? await search(q, filter: YouTube.songsOnly)) ?? []
            best = pick(t, found, avoid)
            if best != nil { break }
        }
        if best == nil {
            // everything on YouTube too: official videos that aren't on YouTube Music
            let web: [Song] = (try? await videos(query)) ?? []
            let music: [Song] = (try? await search(query, filter: nil)) ?? []
            best = pick(t, web + music, avoid)
        }
        guard let id = best else { throw AppError("No match found for \(t.title)") }
        ids[t.id] = id
        UserDefaults.standard.set(ids, forKey: "yt.ids3")
        return id
    }

    private func pick(_ t: Track, _ songs: [Song], _ avoid: String?) -> String? {
        let fitsAll = songs.enumerated().filter { $0.element.videoId != avoid && fits(t, $0.element) }
        // an upload by the song's own artist beats a same-title song by someone else
        let own = fitsAll.filter { sameArtist(t, $0.element) }
        let ranked = (own.isEmpty ? fitsAll : own)
            .map { (song: $0.element, score: score(t, $0.element, $0.offset)) }
        guard let top = ranked.max(by: { $0.score < $1.score }) else { return nil }
        return top.song.videoId
    }

    private func plain(_ s: String) -> String { String(s.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }) }

    private func sameTitle(_ t: Track, _ s: Song) -> Bool {
        var core = t.title.lowercased()
        if let r = core.range(of: #"\s*[(\[](feat\.|ft\.|with )[^)\]]*[)\]]"#, options: .regularExpression) { core.removeSubrange(r) }
        core = (core.components(separatedBy: " - ").first ?? core).trimmingCharacters(in: .whitespaces)
        return !core.isEmpty && s.title.lowercased().contains(core)
    }

    /// The song's artist is on the upload: in its artists, or in its title ("Song - Artist ft. Someone").
    private func sameArtist(_ t: Track, _ s: Song) -> Bool {
        let a = plain(t.mainArtist), b = plain(s.artists)
        if a.isEmpty { return false }
        return (!b.isEmpty && (b.contains(a) || a.contains(b))) || plain(s.title).contains(a)
    }

    /// Could this be the song at all? Its artist with its title; or, by someone else, exactly the same title
    /// and length (a re-upload). Another artist's song with the same words in its title is never it.
    private func fits(_ t: Track, _ s: Song) -> Bool {
        if sameArtist(t, s) { return sameTitle(t, s) }
        return plain(t.title) == plain(s.title) && t.duration > 0 && s.duration > 0 && abs(t.duration - s.duration) <= 5
    }

    /// How well a result fits the song: length first, then title and artist; covers and edits lose.
    private func score(_ t: Track, _ s: Song, _ index: Int) -> Double {
        var n = Double(max(0, 10 - index)) * 0.6
        if t.duration > 0 && s.duration > 0 {
            switch abs(t.duration - s.duration) {
            case 0...2: n += 24
            case 3...5: n += 18
            case 6...10: n += 12
            case 11...20: n += 4
            case 21...45: n -= 8
            default: n -= 25
            }
        }
        if sameTitle(t, s) { n += 10 }
        if plain(t.title) == plain(s.title) { n += 4 }
        n += sameArtist(t, s) ? 12 : -25
        // a video on someone else's channel, not the artist's own, is a re-upload
        let who = plain(t.mainArtist), channel = plain(s.artists)
        if sameTitle(t, s), !who.isEmpty, !channel.isEmpty, !channel.contains(who), !s.artists.lowercased().contains(who) { n -= 18 }
        let mine = (t.title + " " + t.album).lowercased(), theirs = s.title.lowercased()
        for w in ["live", "cover", "karaoke", "instrumental", "remix", "sped up", "slowed", "reverb", "8d", "nightcore", "acoustic", "piano", "reaction", "extended", "bass boosted", "mashup"]
        where !mine.contains(w) && theirs.range(of: "\\b\(w)\\b", options: .regularExpression) != nil { n -= 15 }
        // fan lyric and visualizer uploads often carry a different recording
        for w in ["lyrics", "lyric", "visualizer", "teaser", "snippet", "trailer", "playlist", "compilation", "tribute", "type beat"]
        where !mine.contains(w) && theirs.range(of: "\\b\(w)\\b", options: .regularExpression) != nil { n -= 55 }
        return n
    }

    private func search(_ query: String, filter: String?) async throws -> [Song] {
        var body: [String: Any] = ["context": musicContext(visitor), "query": query]
        if let filter { body["params"] = filter }
        let o = try await post(YouTube.music + "/search?prettyPrint=false", body, musicHeaders(visitor))
        if visitor == nil { remember(o["responseContext"]["visitorData"].string) }
        var rows: [J] = []
        collect(o, &rows)
        return rows.compactMap(song)
    }

    /// All of YouTube, as its website searches: videos, with their channel as the artist.
    private func videos(_ query: String) async throws -> [Song] {
        let client: [String: Any] = ["clientName": "WEB", "clientVersion": "2.20251212.01.00", "hl": "en", "gl": region]
        let body: [String: Any] = ["context": ["client": client], "query": query, "params": "EgIQAQ%3D%3D"]
        let headers = ["User-Agent": Http.desktopUA, "Origin": "https://www.youtube.com", "Referer": "https://www.youtube.com/"]
        let o = try await post("https://www.youtube.com/youtubei/v1/search?prettyPrint=false", body, headers)
        var rows: [J] = []
        collectVideos(o, &rows)
        return Array(rows.compactMap(video).prefix(12))
    }

    private func collectVideos(_ x: J, _ out: inout [J]) {
        let row = x["videoRenderer"]
        if row.exists {
            out.append(row)
            return
        }
        for a in x.array { collectVideos(a, &out) }
        for v in x.values { collectVideos(v, &out) }
    }

    private func video(_ v: J) -> Song? {
        let id = v["videoId"].string
        guard id.count == 11 else { return nil }
        let title = v["title"]["runs"].array.map { $0["text"].string }.joined()
        let owner = v["ownerText"]["runs"].array.map { $0["text"].string }.joined()
        var duration = 0
        let bits = v["lengthText"]["simpleText"].string.split(separator: ":").map { Int($0) }
        if bits.count >= 2, !bits.contains(nil) { duration = bits.compactMap { $0 }.reduce(0) { $0 * 60 + $1 } }
        return Song(videoId: id, title: title, artists: owner, duration: duration)
    }

    /// Every song row in a YouTube Music answer, wherever it sits.
    private func collect(_ x: J, _ out: inout [J]) {
        let row = x["musicResponsiveListItemRenderer"]
        if row.exists {
            out.append(row)
            return
        }
        for a in x.array { collect(a, &out) }
        // songs sit in lists, which keep YouTube's ranking; dictionaries only wrap them
        for v in x.values { collect(v, &out) }
    }

    /// A row reads "title" over "artists • album • 3:45".
    private func song(_ r: J) -> Song? {
        var id = r["playlistItemData"]["videoId"].string
        if id.isEmpty {
            id = r["overlay"]["musicItemThumbnailOverlayRenderer"]["content"]["musicPlayButtonRenderer"]["playNavigationEndpoint"]["watchEndpoint"]["videoId"].string
        }
        guard id.count == 11 else { return nil }
        let cols = r["flexColumns"].array.map {
            $0["musicResponsiveListItemFlexColumnRenderer"]["text"]["runs"].array.map { $0["text"].string }.joined()
        }
        guard let title = cols.first, !title.isEmpty else { return nil }
        var parts = (cols[safe: 1] ?? "").components(separatedBy: " • ").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        if let f = parts.first, f == "Song" || f == "Video" { parts.removeFirst() }
        var duration = 0
        if let bits = parts.last?.split(separator: ":").map({ Int($0) }), bits.count >= 2, !bits.contains(nil) {
            duration = bits.compactMap { $0 }.reduce(0) { $0 * 60 + $1 }
        }
        let album = parts.count >= 3 ? parts[1] : ""
        let thumb = r["thumbnail"]["musicThumbnailRenderer"]["thumbnail"]["thumbnails"].array.last?["url"].string ?? ""
        return Song(videoId: id, title: title, artists: parts.first ?? "", duration: duration, album: album, thumb: thumb)
    }

    // MARK: YouTube Music's own picks

    /// Songs found only by YouTube Music for a search (as playable tracks).
    func searchSongs(_ q: String) async -> [Track] {
        guard let found = try? await search(q, filter: YouTube.songsOnly) else { return [] }
        return Array(found.prefix(12)).map(\.track)
    }

    /// The video already picked for a song, if any (no lookup).
    func known(_ t: Track) -> String? { t.id.hasPrefix("yt:") ? String(t.id.dropFirst(3)) : ids[t.id] }

    /// Songs like this one, from YouTube Music's radio for it; the song itself and covers, karaoke and the like are left out.
    func songRadio(_ t: Track, limit: Int = 40) async -> [Track] {
        guard let vid = try? await videoId(t) else { return [] }
        let body: [String: Any] = ["context": musicContext(visitor), "videoId": vid, "playlistId": "RDAMVM" + vid, "isAudioOnly": true]
        guard let o = try? await post(YouTube.music + "/next?prettyPrint=false", body, musicHeaders(visitor)) else { return [] }
        let same = plain(t.title.components(separatedBy: " (").first ?? t.title)
        let knockOff = try? NSRegularExpression(pattern: #"\b(cover|karaoke|nightcore|sped up|slowed|8d audio|instrumental|tribute|reverb)\b"#, options: .caseInsensitive)
        var out: [Track] = []
        for r in find(o, "playlistPanelVideoRenderer") {
            let id = r["videoId"].string
            guard id.count == 11, id != vid else { continue }
            let title = r["title"]["runs"].array.map { $0["text"].string }.joined()
            let by = r["longBylineText"]["runs"].array.map { $0["text"].string }.joined().components(separatedBy: " • ").map { $0.trimmingCharacters(in: .whitespaces) }
            let album = by.count >= 3 && !(by[safe: 1] ?? "").hasSuffix("views") ? by[1] : ""
            let ns = title as NSString
            if title.isEmpty || plain(title.components(separatedBy: " (").first ?? title) == same { continue }
            if knockOff?.firstMatch(in: title, range: NSRange(location: 0, length: ns.length)) != nil { continue }
            let bits = (r["lengthText"]["runs"][0]["text"].string).split(separator: ":").compactMap { Int($0) }
            let thumb = r["thumbnail"]["thumbnails"].array.last?["url"].string ?? ""
            out.append(Song(videoId: id, title: title, artists: by.first ?? "", duration: bits.reduce(0) { $0 * 60 + $1 }, album: album, thumb: thumb).track)
            if out.count >= limit { break }
        }
        return out
    }

    /// What's popular in a country: YouTube Music's "Trending" chart for it (or its first chart).
    func popular(_ country: String) async -> (title: String, tracks: [Track]) {
        let body: [String: Any] = ["context": musicContext(visitor), "browseId": "FEmusic_charts", "formData": ["selectedValues": [country]]]
        guard let o = try? await post(YouTube.music + "/browse?prettyPrint=false", body, musicHeaders(visitor)) else { return ("", []) }
        let lists: [(String, String)] = find(o, "musicTwoRowItemRenderer").compactMap { r -> (String, String)? in
            let title = r["title"]["runs"].array.map { $0["text"].string }.joined()
            let id = r["navigationEndpoint"]["browseEndpoint"]["browseId"].string
            if title.isEmpty || !id.hasPrefix("VL") { return nil }
            return (title, id)
        }
        guard let pick = lists.first(where: { $0.0.lowercased().contains("trending") }) ?? lists.first else { return ("", []) }
        guard let p = try? await post(YouTube.music + "/browse?prettyPrint=false", ["context": musicContext(visitor), "browseId": pick.1], musicHeaders(visitor)) else { return ("", []) }
        var rows: [J] = []
        collect(p, &rows)
        let songs = rows.compactMap { r -> Song? in
            guard let s = song(r) else { return nil }
            // chart rows keep the length in a column of its own
            let len = r["fixedColumns"][0]["musicResponsiveListItemFixedColumnRenderer"]["text"]["runs"][0]["text"].string.split(separator: ":").compactMap { Int($0) }
            return len.count >= 2 && s.duration == 0 ? Song(videoId: s.videoId, title: s.title, artists: s.artists, duration: len.reduce(0) { $0 * 60 + $1 }, album: s.album, thumb: s.thumb) : s
        }
        return (pick.0, songs.map(\.track))
    }

    /// The words on a song's Lyrics tab in YouTube Music (plain text), or "".
    func lyrics(_ videoId: String) async -> String {
        guard let o = try? await post(YouTube.music + "/next?prettyPrint=false", ["context": musicContext(visitor), "videoId": videoId], musicHeaders(visitor)) else { return "" }
        guard let id = find(o, "browseEndpoint").map({ $0["browseId"].string }).first(where: { $0.hasPrefix("MPLY") }) else { return "" }
        guard let p = try? await post(YouTube.music + "/browse?prettyPrint=false", ["context": musicContext(visitor), "browseId": id], musicHeaders(visitor)) else { return "" }
        return (find(p, "musicDescriptionShelfRenderer").first?["description"]["runs"].array.map { $0["text"].string }.joined() ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var parts: [String: [(Double, Double)]] = [:]

    /// The parts of a music video that aren't music (talking, intros), from SponsorBlock's community list. Cached.
    func nonMusic(_ videoId: String) async -> [(Double, Double)] {
        if let p = parts[videoId] { return p }
        let hash = SHA256.hash(data: Data(videoId.utf8)).map { String(format: "%02x", $0) }.joined().prefix(4)
        let cats = Http.encode(#"["music_offtopic"]"#)
        var r = URLRequest(url: URL(string: "https://sponsor.ajay.app/api/skipSegments/\(hash)?categories=\(cats)")!, timeoutInterval: 8)
        r.setValue(Http.appUA, forHTTPHeaderField: "User-Agent")
        guard let (data, answer) = try? await URLSession.shared.data(for: r) else { return [] }
        let code = (answer as? HTTPURLResponse)?.statusCode ?? 0
        var out: [(Double, Double)] = []
        if code == 200, let j = try? J(data: data) {
            let mine = j.array.first { $0["videoID"].string == videoId }
            out = (mine?["segments"].array ?? []).compactMap { s -> (Double, Double)? in
                let a = s["segment"][0].double, b = s["segment"][1].double
                return b - a > 1 ? (a, b) : nil
            }
        } else if code != 404 { return [] }
        parts[videoId] = out
        return out
    }

    /// Every object under `key`, wherever it sits.
    private func find(_ x: J, _ key: String) -> [J] {
        var out: [J] = []
        func walk(_ x: J) {
            if let d = x.raw as? [String: Any] {
                for (k, v) in d { if k == key, v is [String: Any] { out.append(J(v)) } else { walk(J(v)) } }
            } else if let a = x.raw as? [Any] { for v in a { walk(J(v)) } }
        }
        walk(x)
        return out
    }

    // MARK: audio

    /// The video can't be played at all, so another upload is needed.
    private struct Gone: LocalizedError {
        let reason: String
        var errorDescription: String? { reason }
    }

    /// YouTube turns some visitor ids away: as bots, or by answering normally and then refusing (403)
    /// every address it gave them. A new id usually goes straight through, so an id has to prove
    /// itself once before it's relied on.
    private func audio(_ videoId: String) async throws -> Stream {
        var v: String
        if let known = visitor { v = known } else { v = try await freshVisitor() }
        for n in 1...5 {
            let o = try await player(videoId, v)
            let status = o["playabilityStatus"]["status"].string, reason = o["playabilityStatus"]["reason"].string
            let bot = status == "LOGIN_REQUIRED" && reason.lowercased().contains("bot")
            if !bot {
                let s = try parse(o, status, reason)
                if v == proven { return s }
                if await serves(s.url) {
                    proven = v
                    return s
                }
            }
            if n < 5 {
                if let other = visitor, other != v { v = other } else { v = try await freshVisitor() }
            }
        }
        distrust(v)
        throw AppError("YouTube won't hand over the audio right now. Try again in a bit.")
    }

    private func parse(_ o: J, _ status: String, _ reason: String) throws -> Stream {
        guard status == "OK" else { throw Gone(reason: reason.isEmpty ? "YouTube sent nothing playable" : reason) }
        let formats = o["streamingData"]["adaptiveFormats"].array.filter {
            // iPhones play AAC in MP4; YouTube's other audio format (Opus in WebM) doesn't work here
            $0["mimeType"].string.hasPrefix("audio/mp4") && $0["url"].string.hasPrefix("http")
        }
        let best = formats.first { $0["itag"].int == 140 } ?? formats.max { $0["bitrate"].int < $1["bitrate"].int }
        guard let f = best, let url = URL(string: f["url"].string) else { throw AppError("YouTube sent no audio for this song") }
        let expire = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "expire" }?.value.flatMap(Double.init)
        return Stream(url: url, seconds: f["approxDurationMs"].double / 1000,
                      expires: expire.map { Date(timeIntervalSince1970: $0 - 600) } ?? Date().addingTimeInterval(7200))
    }

    /// Asks for the whole file, as the player does (a bad address still gives out its first megabyte),
    /// and hangs up once the answer is in.
    private func serves(_ url: URL) async -> Bool {
        var r = URLRequest(url: url, timeoutInterval: 8)
        r.setValue(YouTube.visionUA, forHTTPHeaderField: "User-Agent")
        r.setValue("bytes=0-", forHTTPHeaderField: "Range")
        guard let (bytes, answer) = try? await URLSession.shared.bytes(for: r) else { return true } // a network hiccup says nothing about the id
        bytes.task.cancel()
        return (answer as? HTTPURLResponse)?.statusCode != 403
    }

    private func player(_ videoId: String, _ v: String) async throws -> J {
        let client: [String: Any] = [
            "clientName": "VISIONOS", "clientVersion": YouTube.visionVersion, "deviceMake": "Apple", "deviceModel": "RealityDevice17,1",
            "userAgent": YouTube.visionUA, "osName": "visionOS", "osVersion": "26.5.23O471", "hl": "en", "gl": region, "visitorData": v,
        ]
        let body: [String: Any] = [
            "context": ["client": client], "videoId": videoId,
            "playbackContext": ["contentPlaybackContext": ["html5Preference": "HTML5_PREF_WANTS"]],
            "contentCheckOk": true, "racyCheckOk": true,
        ]
        return try await post("https://www.youtube.com/youtubei/v1/player?prettyPrint=false", body, [
            "User-Agent": YouTube.visionUA, "Origin": "https://www.youtube.com", "X-Goog-Visitor-Id": v,
            "X-YouTube-Client-Name": "101", "X-YouTube-Client-Version": YouTube.visionVersion,
        ])
    }

    // MARK: visitor ids and requests

    private func freshVisitor() async throws -> String {
        let o = try await post(YouTube.music + "/visitor_id?prettyPrint=false", ["context": musicContext(nil)], musicHeaders(nil))
        let v = o["responseContext"]["visitorData"].string
        guard !v.isEmpty else { throw AppError("YouTube gave no visitor id") }
        remember(v)
        return v
    }

    private func remember(_ v: String) {
        guard !v.isEmpty else { return }
        visitor = v
        UserDefaults.standard.set(v, forKey: "yt.visitor")
    }

    private func distrust(_ v: String?) {
        guard visitor == v else { return }
        visitor = nil
        proven = nil
        UserDefaults.standard.removeObject(forKey: "yt.visitor")
    }

    private var region: String { Locale.current.region?.identifier ?? "US" }

    /// The web app's version is its build date, which YouTube accepts for today's.
    private var musicVersion: String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyyMMdd"
        return "1.\(f.string(from: Date())).01.00"
    }

    private func musicContext(_ v: String?) -> [String: Any] {
        var c: [String: Any] = ["clientName": "WEB_REMIX", "clientVersion": musicVersion, "hl": "en", "gl": region]
        if let v { c["visitorData"] = v }
        return ["client": c]
    }

    private func musicHeaders(_ v: String?) -> [String: String] {
        var h = [
            "User-Agent": Http.desktopUA, "Origin": "https://music.youtube.com", "Referer": "https://music.youtube.com/",
            "X-YouTube-Client-Name": "67", "X-YouTube-Client-Version": musicVersion,
        ]
        if let v { h["X-Goog-Visitor-Id"] = v }
        return h
    }

    private func post(_ address: String, _ body: [String: Any], _ headers: [String: String]) async throws -> J {
        var r = URLRequest(url: URL(string: address)!, timeoutInterval: 15)
        r.httpMethod = "POST"
        r.httpBody = try JSONSerialization.data(withJSONObject: body)
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.setValue("en", forHTTPHeaderField: "Accept-Language")
        for (k, v) in headers { r.setValue(v, forHTTPHeaderField: k) }
        let (data, answer) = try await URLSession.shared.data(for: r)
        let code = (answer as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(code) else { throw AppError("YouTube answered \(code)") }
        return try J(data: data)
    }
}
