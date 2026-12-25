import Foundation

/// Songs written out as text: the links Spotify's desktop app copies, a CSV from a playlist exporter,
/// or plain "Artist - Title" lines. No limit on length, unlike a playlist link.
/// The same rules as the Android app's SongList.kt.
enum SongList {
    /// Every Spotify link in a text, in order, each once.
    static func links(_ text: String) -> [(kind: String, id: String)] {
        let pattern = #"(?:open\.spotify\.com/(?:intl-[\w-]+/)?(?:embed/)?|spotify:)(track|album|playlist|artist)[/:]([A-Za-z0-9]{22})"#
        guard let re = try? NSRegularExpression(pattern: pattern) else { return [] }
        let ns = text as NSString
        return re.matches(in: text, range: NSRange(location: 0, length: ns.length))
            .map { (kind: ns.substring(with: $0.range(at: 1)), id: ns.substring(with: $0.range(at: 2))) }
            .unique { $0.kind + $0.id }
    }

    /// The songs in a CSV or a list of lines; empty when it's neither.
    static func songs(_ text: String) -> [Spotify.Song] {
        let filed = csv(text)
        return filed.isEmpty ? lines(text) : filed
    }

    private static func plain(_ raw: String) -> String {
        raw.replacingOccurrences(of: "\u{FEFF}", with: "").replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
    }

    /// The songs in a CSV with a header. Try this before `links`: exporters put each song's link in a column.
    static func csv(_ raw: String) -> [Spotify.Song] {
        let text = plain(raw)
        let rows = table(text)
        let head = (rows.first ?? []).map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
        func column(_ names: String...) -> Int? { names.compactMap { head.firstIndex(of: $0) }.first }
        func cell(_ row: [String], _ i: Int?) -> String { i.flatMap { row[safe: $0] }?.trimmingCharacters(in: .whitespaces) ?? "" }
        if let title = column("track name", "title", "song", "song name", "track", "name"), let artist = column("artist name(s)", "artist name", "artists", "artist") {
            let ms = head.firstIndex { $0.contains("duration") && $0.contains("ms") }
            let uri = column("track uri", "spotify uri", "uri", "spotify - id", "spotify id", "track id")
            return rows.dropFirst().compactMap { r in
                let t = cell(r, title)
                if t.isEmpty { return nil }
                let id = cell(r, uri).components(separatedBy: ":").last ?? ""
                return song(t, cell(r, artist), (Int(cell(r, ms)) ?? 0) / 1000, id.count == 22 ? id : nil)
            }
        }
        return []
    }

    /// "Artist - Title", one to a line, with or without numbers in front.
    private static func lines(_ raw: String) -> [Spotify.Song] {
        let lines = plain(raw).components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty && !$0.contains("http") }
        let found: [Spotify.Song] = lines.compactMap { l in
            let bare = l.replacingOccurrences(of: #"^\d{1,4}[.)]\s+"#, with: "", options: .regularExpression)
            guard let dash = bare.range(of: #"\s+[-–—]\s+"#, options: .regularExpression) else { return nil }
            let who = String(bare[..<dash.lowerBound]), what = String(bare[dash.upperBound...])
            return who.isEmpty || what.isEmpty ? nil : song(what, who, 0, nil)
        }
        return found.count * 2 > lines.count ? found : []   // mostly something else: not a song list
    }

    private static func song(_ title: String, _ artists: String, _ seconds: Int, _ id: String?) -> Spotify.Song {
        let who = artists.components(separatedBy: CharacterSet(charactersIn: ";,")).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        return Spotify.Song(uri: id ?? "list:" + Files.safe("\(title)|\(artists)".lowercased()), title: title, artist: who.joined(separator: ", "), seconds: seconds)
    }

    /// CSV with quotes; the separator is whichever of , ; or tab the first line uses most.
    private static func table(_ text: String) -> [[String]] {
        let first = text.components(separatedBy: "\n").first { !$0.trimmingCharacters(in: .whitespaces).isEmpty } ?? ""
        let separators: [Character] = [",", ";", "\t"]
        let sep = separators.max { a, b in first.filter { $0 == a }.count < first.filter { $0 == b }.count } ?? ","
        var rows: [[String]] = [], row: [String] = [], cell = "", quoted = false
        let all = Array(text)
        func endRow() {
            row.append(cell)
            cell = ""
            if row.contains(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) { rows.append(row) }
            row = []
        }
        var i = 0
        while i < all.count {
            let c = all[i]
            if quoted && c == "\"" && i + 1 < all.count && all[i + 1] == "\"" {
                cell.append("\"")
                i += 1
            } else if c == "\"" && (quoted || cell.trimmingCharacters(in: .whitespaces).isEmpty) {
                quoted.toggle()
            } else if quoted {
                cell.append(c)
            } else if c == sep {
                row.append(cell)
                cell = ""
            } else if c == "\n" {
                endRow()
            } else {
                cell.append(c)
            }
            i += 1
        }
        endRow()
        return rows
    }
}
