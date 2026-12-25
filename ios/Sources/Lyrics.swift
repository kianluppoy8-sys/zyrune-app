import Foundation

/// Lyrics, cached per song. In order: lyrics you wrote or imported, LRCLIB (time-synced), NetEase (synced, strong on
/// Asian songs), YouTube Music's lyrics tab, then lyrics.ovh. Lines can carry word timings (<mm:ss.xx> marks) for the
/// word-by-word highlight; a translation and romanization can be asked for each song.
struct Lyrics {
    struct Word: Hashable {
        let at: Double
        let text: String
    }

    struct Line: Identifiable {
        let id: Int
        let at: Double
        let text: String
        var words: [Word] = []
    }

    var lines: [Line] = []      // with times
    var plain: [String] = []    // without
    var instrumental = false
    var source = "LRCLIB"

    static let own = "you"
    var isOwn: Bool { source == Lyrics.own }
    var empty: Bool { lines.isEmpty && plain.isEmpty && !instrumental }
    /// The text lines in order, for translation.
    var texts: [String] { lines.isEmpty ? plain : lines.map(\.text) }

    // MARK: looking up

    private static func ownFile(_ t: Track) -> URL { Files.support.appendingPathComponent("lyrics_own_" + Files.safe(t.id) + ".lrc") }

    /// nil when there's no connection; empty when there are none for the song.
    static func load(_ t: Track) async -> Lyrics? {
        if let s = try? String(contentsOf: ownFile(t), encoding: .utf8) { return fromText(s) }
        let file = Files.support.appendingPathComponent("lyrics3_" + Files.safe(t.id) + ".json")
        if let d = try? Data(contentsOf: file), let j = try? J(data: d) {
            let age = (try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate).map { Date().timeIntervalSince($0) } ?? 0
            let found = Lyrics(j)
            // "none found" is kept for three days, then searched again
            if !found.empty || age < 3 * 86400 { return found }
        }
        if let d = try? Data(contentsOf: Files.support.appendingPathComponent("lyrics_" + Files.safe(t.id) + ".json")), let j = try? J(data: d) {
            let old = Lyrics(j)
            if !old.empty { return old }
        }
        var reached = false
        var keep: [String: Any]? = nil
        let first = await lrclib(t)
        keep = first.0
        reached = first.1
        if keep == nil {
            do {
                keep = try await netease(t)
                reached = true
            } catch {}
        }
        if keep == nil, let vid = await YouTube.shared.known(t) {
            let s = await YouTube.shared.lyrics(vid)
            if !s.isEmpty { keep = ["plainLyrics": s, "source": "YouTube Music"]; reached = true }
        }
        if keep == nil, let s = try? await ovh(t) {
            reached = true
            if !s.isEmpty { keep = ["plainLyrics": s, "source": "lyrics.ovh"] }
        }
        if keep == nil && !reached { return nil }
        let out = keep ?? [:]
        if let d = try? JSONSerialization.data(withJSONObject: out) { try? d.write(to: file, options: .atomic) }
        return Lyrics(J(out))
    }

    private static func norm(_ s: String) -> String { String(s.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }) }
    private static func same(_ a: String, _ b: String) -> Bool { !a.isEmpty && !b.isEmpty && (a == b || a.contains(b) || b.contains(a)) }

    /// LRCLIB: the best row for title and artist, then the title alone, then a free search. nil only when unreachable.
    private static func lrclib(_ t: Track) async -> ([String: Any]?, Bool) {
        let title = clean(t.title)
        let queries = ["track_name=\(Http.encode(title))&artist_name=\(Http.encode(t.mainArtist))", "track_name=\(Http.encode(title))", "q=\(Http.encode("\(title) \(t.mainArtist)"))"]
        var reached = false
        for q in queries {
            guard let d = try? await Http.get("https://lrclib.net/api/search?" + q), let found = try? J(data: d).array else { continue }
            reached = true
            let want = norm(title), artist = norm(t.mainArtist)
            func has(_ o: J, _ k: String) -> Bool { !o[k].string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            var best: (J, Double)? = nil
            for o in found {
                let synced = has(o, "syncedLyrics"), plain = has(o, "plainLyrics"), instr = o["instrumental"].bool
                if !synced && !plain && !instr { continue }
                var n: Double = synced ? 18 : instr ? 8 : 10
                if t.duration > 0, o["duration"].double > 0 {
                    let d = abs(o["duration"].double - Double(t.duration))
                    n += d <= 2 ? 24 : d <= 4 ? 18 : d <= 10 ? 9 : d <= 20 ? 1 : -14
                }
                if same(want, norm(o["trackName"].string)) { n += 10 }
                if !artist.isEmpty, norm(o["artistName"].string).contains(artist) { n += 8 }
                if best == nil || n > best!.1 { best = (o, n) }
            }
            if let b = best, b.1 > 0 {
                return (["syncedLyrics": b.0["syncedLyrics"].string, "plainLyrics": b.0["plainLyrics"].string, "instrumental": b.0["instrumental"].bool, "source": "LRCLIB"], true)
            }
        }
        return (nil, reached)
    }

    private static func getJ(_ address: String, ua: String = Http.desktopUA) async throws -> J {
        guard let url = URL(string: address) else { throw AppError("Bad address") }
        var r = URLRequest(url: url, timeoutInterval: 10)
        r.setValue(ua, forHTTPHeaderField: "User-Agent")
        let (data, answer) = try await URLSession.shared.data(for: r)
        guard ((answer as? HTTPURLResponse)?.statusCode ?? 0) / 100 == 2 else { throw AppError("HTTP") }
        return try J(data: data)
    }

    /// NetEase Cloud Music: many time-synced lyrics, a lot of them for Asian songs.
    private static func netease(_ t: Track) async throws -> [String: Any]? {
        let title = clean(t.title)
        let want = norm(title), artist = norm(t.mainArtist)
        let o = try await getJ("https://music.163.com/api/search/get?type=1&limit=8&s=" + Http.encode("\(title) \(t.mainArtist)"))
        func score(_ s: J) -> Double {
            var n: Double = same(want, norm(s["name"].string)) ? 10 : 0
            if s["artists"].array.contains(where: { same(norm($0["name"].string), artist) }) { n += 8 }
            let d = s["duration"].double / 1000
            if t.duration > 0, d > 0 { n += abs(d - Double(t.duration)) <= 4 ? 10 : abs(d - Double(t.duration)) <= 12 ? 3 : -12 }
            return n
        }
        guard let best = o["result"]["songs"].array.max(by: { score($0) < score($1) }), same(want, norm(best["name"].string)) else { return nil }
        let l = try await getJ("https://music.163.com/api/song/lyric?lv=1&kv=1&tv=-1&id=\(best["id"].string)")
        // NetEase puts credit lines ("作词 : …") at the top; leave those out
        let lines = parse(l["lrc"]["lyric"].string).filter { !$0.text.contains(" : ") && !$0.text.contains("：") }
        guard lines.count >= 4 else { return nil }
        return ["syncedLyrics": lines.map { "[\(stamp($0.at))]\($0.text)" }.joined(separator: "\n"), "source": "NetEase"]
    }

    private static func ovh(_ t: Track) async throws -> String {
        let a = t.mainArtist.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? ""
        let b = clean(t.title).addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? ""
        let o = try await getJ("https://api.lyrics.ovh/v1/\(a)/\(b)", ua: Http.appUA)
        return o["lyrics"].string.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: #"\n{3,}"#, with: "\n\n", options: .regularExpression).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: your own lyrics

    /// Keeps `text` (LRC or plain lines) as the song's lyrics, over anything found online; empty text removes them.
    static func saveOwn(_ t: Track, _ text: String) {
        let clean = text.replacingOccurrences(of: "\r\n", with: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        if clean.isEmpty { try? FileManager.default.removeItem(at: ownFile(t)) } else { try? clean.write(to: ownFile(t), atomically: true, encoding: .utf8) }
    }

    static func fromText(_ s: String) -> Lyrics {
        var l = Lyrics()
        l.source = own
        l.lines = parse(s)
        if l.lines.isEmpty {
            l.plain = s.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty && !($0.hasPrefix("[") && $0.hasSuffix("]")) }
        }
        return l
    }

    /// Lyrics as text to edit: LRC when timed, plain lines otherwise.
    var text: String {
        if lines.isEmpty { return plain.joined(separator: "\n") }
        return lines.map { l in "[\(Lyrics.stamp(l.at))]" + (l.words.isEmpty ? l.text : l.words.map { "<\(Lyrics.stamp($0.at))>\($0.text)" }.joined(separator: " ")) }.joined(separator: "\n")
    }

    static func stamp(_ s: Double) -> String { String(format: "%02d:%05.2f", Int(s) / 60, s.truncatingRemainder(dividingBy: 60)) }

    // MARK: reading LRC

    private init() {}

    private init(_ o: J) {
        instrumental = o["instrumental"].bool
        source = o["source"].string.isEmpty ? "LRCLIB" : o["source"].string
        plain = o["plainLyrics"].string.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        lines = Lyrics.parse(o["syncedLyrics"].string)
    }

    private static let stampRx = try? NSRegularExpression(pattern: #"\[(\d{1,3}):(\d{1,2}(?:[.:]\d{1,3})?)\]"#)
    private static let wordRx = try? NSRegularExpression(pattern: #"<(\d{1,3}):(\d{1,2}(?:[.:]\d{1,3})?)>"#)

    private static func secs(_ ns: NSString, _ m: NSTextCheckingResult) -> Double {
        (Double(ns.substring(with: m.range(at: 1))) ?? 0) * 60 + (Double(ns.substring(with: m.range(at: 2)).replacingOccurrences(of: ":", with: ".")) ?? 0)
    }

    static func parse(_ lrc: String) -> [Line] {
        var found: [(Double, String, [Word])] = []
        for raw in lrc.components(separatedBy: .newlines) {
            let ns = raw as NSString
            guard let hits = stampRx?.matches(in: raw, range: NSRange(location: 0, length: ns.length)), let last = hits.last else { continue }
            let rest = ns.substring(from: last.range.upperBound)
            let rs = rest as NSString
            let marks = wordRx?.matches(in: rest, range: NSRange(location: 0, length: rs.length)) ?? []
            var words: [Word] = []
            for (i, m) in marks.enumerated() {
                let end = i + 1 < marks.count ? marks[i + 1].range.location : rs.length
                let w = rs.substring(with: NSRange(location: m.range.upperBound, length: end - m.range.upperBound)).trimmingCharacters(in: .whitespaces)
                if !w.isEmpty { words.append(Word(at: secs(rs, m), text: w)) }
            }
            let text = (marks.isEmpty ? rest : (wordRx?.stringByReplacingMatches(in: rest, range: NSRange(location: 0, length: rs.length), withTemplate: " ") ?? rest))
                .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces)
            for m in hits { found.append((secs(ns, m), text, words)) }
        }
        return found.sorted { $0.0 < $1.0 }.enumerated().map { Line(id: $0.offset, at: $0.element.0, text: $0.element.1, words: $0.element.2) }
    }

    /// "Song (feat. X) - Remastered 2011" -> "Song": the part lyrics sites file it under.
    private static func clean(_ title: String) -> String {
        var s = title
        while let r = s.range(of: #"\s*[(\[](feat\.|ft\.|with |from |remaster|live|bonus)[^)\]]*[)\]]"#, options: [.regularExpression, .caseInsensitive]) { s.removeSubrange(r) }
        s = (s.components(separatedBy: " - ").first ?? s).trimmingCharacters(in: .whitespaces)
        return s.isEmpty ? title : s
    }

    // MARK: translation and romanization

    struct Extra {
        var translated: [String?]
        var roman: [String?]
    }

    /// The song translated into `target` and in Latin letters, line by line, from Google Translate's free endpoint.
    /// Lines go out joined by "|" (the one mark romanization keeps). Cached per song.
    static func extra(_ t: Track, _ l: Lyrics, target: String = Locale.current.language.languageCode?.identifier ?? "en") async -> Extra? {
        let texts = l.texts
        guard !texts.isEmpty else { return nil }
        let file = Files.support.appendingPathComponent("lyrics_tr_" + Files.safe("\(t.id)-\(target)-\(l.source)") + ".json")
        var tr: [String] = [], ro: [String] = [], src = ""
        if let d = try? Data(contentsOf: file), let j = try? J(data: d) {
            tr = j["tr"].array.map(\.string)
            ro = j["roman"].array.map(\.string)
            src = j["src"].string
        } else {
            var chunks: [[String]] = [], cur: [String] = [], len = 0
            for line in texts {
                if !cur.isEmpty && len + line.count > 1200 { chunks.append(cur); cur = []; len = 0 }
                let x = line.replacingOccurrences(of: "|", with: "/")
                cur.append(x.isEmpty ? "♪" : x)
                len += line.count + 3
            }
            if !cur.isEmpty { chunks.append(cur) }
            for chunk in chunks {
                let q = Http.encode(chunk.joined(separator: "\n|\n"))
                var a: J? = nil
                for client in ["dict-chrome-ex", "gtx"] {
                    if let j = try? await getJ("https://translate.googleapis.com/translate_a/single?client=\(client)&sl=auto&tl=\(target)&dt=t&dt=rm&q=\(q)"), j[0].exists { a = j; break }
                }
                guard let a else { return nil }
                var tt = "", rr = ""
                for p in a[0].array { if p[0].exists { tt += p[0].string } else if p[3].exists { rr = p[3].string } }
                if src.isEmpty { src = a[2].string }
                let tl = tt.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                let rl = rr.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                for k in chunk.indices {
                    tr.append(tl.count == chunk.count ? tl[k] : "")
                    ro.append(rl.count == chunk.count ? rl[k] : "")
                }
            }
            if let d = try? JSONSerialization.data(withJSONObject: ["tr": tr, "roman": ro, "src": src]) { try? d.write(to: file, options: .atomic) }
        }
        func fit(_ list: [String], _ keep: Bool) -> [String?] {
            texts.indices.map { i in
                guard keep, let v = list[safe: i], !v.isEmpty, v != "♪", v.lowercased() != texts[i].trimmingCharacters(in: .whitespaces).lowercased() else { return nil }
                return v
            }
        }
        return Extra(translated: fit(tr, src.components(separatedBy: "-").first != target), roman: fit(ro, true))
    }
}
