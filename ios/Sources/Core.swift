import Foundation

/// Loose JSON, for answers whose shape isn't ours: anything missing reads as empty.
struct J {
    let raw: Any?

    init(_ raw: Any?) { self.raw = raw }
    init(data: Data) throws { raw = try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) }

    subscript(key: String) -> J { J((raw as? [String: Any])?[key]) }
    subscript(i: Int) -> J {
        guard let a = raw as? [Any], a.indices.contains(i) else { return J(nil) }
        return J(a[i])
    }

    var exists: Bool { raw != nil && !(raw is NSNull) }
    var string: String { (raw as? String) ?? (raw as? NSNumber)?.stringValue ?? "" }
    var int: Int { (raw as? NSNumber)?.intValue ?? Int(raw as? String ?? "") ?? 0 }
    var double: Double { (raw as? NSNumber)?.doubleValue ?? Double(raw as? String ?? "") ?? 0 }
    var bool: Bool { (raw as? NSNumber)?.boolValue ?? false }
    var array: [J] { (raw as? [Any])?.map { J($0) } ?? [] }
    var values: [J] { (raw as? [String: Any])?.values.map { J($0) } ?? [] }
}

struct AppError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

enum Http {
    static let desktopUA = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0 Safari/537.36"
    static let appUA = "ZYRUNE/1.0 (iOS)"

    static func encode(_ s: String) -> String {
        var ok = CharacterSet.alphanumerics
        ok.insert(charactersIn: "-._~")
        return s.addingPercentEncoding(withAllowedCharacters: ok) ?? ""
    }

    static func get(_ address: String) async throws -> Data {
        guard let url = URL(string: address) else { throw AppError("Bad address") }
        var r = URLRequest(url: url, timeoutInterval: 15)
        r.setValue(appUA, forHTTPHeaderField: "User-Agent")
        let (data, answer) = try await URLSession.shared.data(for: r)
        let code = (answer as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(code) else { throw AppError("HTTP \(code)") }
        return data
    }
}

/// A song. `id` is "dz:<n>" from Deezer's catalogue, as in the Android app.
struct Track: Codable, Hashable, Identifiable {
    var id: String
    var title: String
    var artist: String
    var artistId: Int = 0
    var album: String = ""
    var albumId: Int = 0
    var cover: String = ""
    var coverSmall: String = ""
    var duration: Int = 0
    var explicit: Bool = false

    var thumb: String { coverSmall.isEmpty ? cover : coverSmall }
    var mainArtist: String { (artist.components(separatedBy: ", ").first ?? artist).trimmingCharacters(in: .whitespaces) }
    var artists: [String] { artist.components(separatedBy: ", ").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.unique { $0 } }
    var link: String {
        if id.hasPrefix("sp:") { return "https://open.spotify.com/track/" + id.dropFirst(3) }
        if id.hasPrefix("tx:") { return "https://music.youtube.com/search?q=" + Http.encode("\(artist) \(title)") }
        return "https://www.deezer.com/track/" + id.replacingOccurrences(of: "dz:", with: "")
    }
}

struct Album: Hashable, Identifiable {
    var id: Int
    var title: String
    var artist: String
    var artistId: Int
    var cover: String
    var coverSmall: String
    var year: String
    var kind: String
    var tracks: [Track]
}

struct Artist: Hashable, Identifiable {
    var id: Int
    var name: String
    var picture: String
    var pictureSmall: String
}

struct CatPlaylist: Hashable, Identifiable {
    var id: Int
    var title: String
    var picture: String
    var creator: String
    var count: Int
    var tracks: [Track]
}

struct Genre: Hashable, Identifiable {
    var id: Int
    var name: String
    var picture: String
}

/// Something you can open or play from: kept in "recently played" and shown as "playing from".
struct Ref: Codable, Hashable, Identifiable {
    enum Kind: String, Codable { case album, artist, playlist, user, liked, downloads, chart, genre, picks, mix, discography }
    var kind: Kind
    var key: String
    var title: String
    var subtitle: String = ""
    var image: String = ""
    var id: String { kind.rawValue + ":" + key }

    /// The page on the web, for sharing.
    var link: URL? {
        switch kind {
        case .album, .artist, .playlist: return URL(string: "https://www.deezer.com/\(kind.rawValue)/\(key)")
        default: return nil
        }
    }

    static let liked = Ref(kind: .liked, key: "liked", title: "Favorites", subtitle: "Playlist")
    static let downloads = Ref(kind: .downloads, key: "downloads", title: "Downloaded songs", subtitle: "Playlist")
}

extension Album { var ref: Ref { Ref(kind: .album, key: String(id), title: title, subtitle: artist, image: cover) } }
extension Artist { var ref: Ref { Ref(kind: .artist, key: String(id), title: name, subtitle: "Artist", image: picture) } }
extension CatPlaylist { var ref: Ref { Ref(kind: .playlist, key: String(id), title: title, subtitle: creator.isEmpty ? "Playlist" : creator, image: picture) } }
extension Genre {
    var chart: Ref { Ref(kind: .chart, key: String(id), title: id == 0 ? "Top Songs" : "Top \(name)", subtitle: "Chart", image: picture) }
    var ref: Ref { Ref(kind: .genre, key: String(id), title: name, subtitle: "Genre", image: picture) }
}

extension Array {
    func unique<K: Hashable>(_ key: (Element) -> K) -> [Element] {
        var seen = Set<K>()
        return filter { seen.insert(key($0)).inserted }
    }
}

extension Array {
    subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}

func clockText(_ seconds: Double) -> String {
    guard seconds.isFinite, seconds > 0 else { return "0:00" }
    let s = Int(seconds)
    return String(format: "%d:%02d", s / 60, s % 60)
}

enum Files {
    static let support: URL = folder(.applicationSupportDirectory, "zyrune")
    static let cache: URL = folder(.cachesDirectory, "zyrune")
    static let music: URL = folder(.applicationSupportDirectory, "zyrune/music")

    private static func folder(_ base: FileManager.SearchPathDirectory, _ name: String) -> URL {
        let u = FileManager.default.urls(for: base, in: .userDomainMask)[0].appendingPathComponent(name, isDirectory: true)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }

    /// A file name made from any text.
    static func safe(_ s: String) -> String { String(s.map { $0.isASCII && ($0.isLetter || $0.isNumber) ? $0 : "_" }.suffix(120)) }
}
