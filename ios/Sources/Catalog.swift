import Foundation

struct SearchResult {
    var tracks: [Track] = []
    var artists: [Artist] = []
    var albums: [Album] = []
    var playlists: [CatPlaylist] = []
    var isEmpty: Bool { tracks.isEmpty && artists.isEmpty && albums.isEmpty && playlists.isEmpty }
}

struct HomeFeed {
    var tracks: [Track]
    var albums: [Album]
    var artists: [Artist]
    var playlists: [CatPlaylist]
}

struct ArtistPage {
    var artist: Artist
    var top: [Track]
    var albums: [Album]
    var related: [Artist]
}

/// The music catalogue: Deezer's public API (no account or key), cached on disk. Offline, the last
/// copy of a page is used, so pages you've visited still open.
final class Catalog {
    static let shared = Catalog()
    private let memory = NSCache<NSString, Box>()

    private final class Box {
        let at: Date
        let json: J
        init(_ at: Date, _ json: J) { self.at = at; self.json = json }
    }

    static let hour: TimeInterval = 3600
    static let day: TimeInterval = 86400

    func clearCache() {
        memory.removeAllObjects()
        for f in (try? FileManager.default.contentsOfDirectory(at: Files.cache, includingPropertiesForKeys: nil)) ?? [] { try? FileManager.default.removeItem(at: f) }
    }

    private func get(_ path: String, ttl: TimeInterval = Catalog.hour) async throws -> J {
        let key = path as NSString
        if let b = memory.object(forKey: key), Date().timeIntervalSince(b.at) < ttl { return b.json }
        let file = Files.cache.appendingPathComponent("cat_" + Files.safe(path) + ".json")
        let saved = (try? FileManager.default.attributesOfItem(atPath: file.path)[.modificationDate]) as? Date
        if let saved, Date().timeIntervalSince(saved) < ttl, let d = try? Data(contentsOf: file), let j = try? J(data: d) {
            memory.setObject(Box(saved, j), forKey: key)
            return j
        }
        var attempt = 0, waits = 0
        while attempt <= 1 {
            do {
                let d = try await Http.get("https://api.deezer.com/" + path)
                let j = try J(data: d)
                if j["error"].exists {
                    if j["error"]["code"].int == 4 && waits < 5 { // too many requests: wait a moment
                        waits += 1
                        try await Task.sleep(nanoseconds: 1_300_000_000)
                        continue
                    }
                    throw AppError("Not found")
                }
                try? d.write(to: file, options: .atomic)
                memory.setObject(Box(Date(), j), forKey: key)
                return j
            } catch is CancellationError {
                throw CancellationError()
            } catch let e as AppError where e.message == "Not found" {
                throw e
            } catch {
                if Task.isCancelled { throw CancellationError() }
                if attempt == 0 { try await Task.sleep(nanoseconds: 500_000_000) }
                attempt += 1
            }
        }
        if let d = try? Data(contentsOf: file), let j = try? J(data: d) { return j }
        throw AppError("No internet connection")
    }

    // MARK: parsing

    private func track(_ o: J, _ album: Album? = nil) -> Track? {
        let id = o["id"].int
        let type = o["type"].string
        guard id != 0, type.isEmpty || type == "track" else { return nil }
        let a = o["artist"], al = o["album"]
        func pick(_ s: String, _ other: String?) -> String { s.isEmpty ? (other ?? "") : s }
        return Track(
            id: "dz:\(id)", title: o["title"].string.trimmingCharacters(in: .whitespaces),
            artist: pick(a["name"].string, album?.artist), artistId: a["id"].int != 0 ? a["id"].int : (album?.artistId ?? 0),
            album: pick(al["title"].string, album?.title), albumId: al["id"].int != 0 ? al["id"].int : (album?.id ?? 0),
            cover: pick(al["cover_big"].string, album?.cover), coverSmall: pick(al["cover_medium"].string, album?.coverSmall),
            duration: o["duration"].int, explicit: o["explicit_lyrics"].bool
        )
    }

    private func album(_ o: J, artist: Artist? = nil) -> Album? {
        guard o["id"].int != 0 else { return nil }
        let a = o["artist"]
        let kinds = ["single": "Single", "ep": "EP", "compile": "Compilation"]
        var al = Album(
            id: o["id"].int, title: o["title"].string,
            artist: a["name"].string.isEmpty ? (artist?.name ?? "") : a["name"].string,
            artistId: a["id"].int != 0 ? a["id"].int : (artist?.id ?? 0),
            cover: o["cover_big"].string, coverSmall: o["cover_medium"].string,
            year: String(o["release_date"].string.prefix(4)), kind: kinds[o["record_type"].string] ?? "Album", tracks: []
        )
        al.tracks = o["tracks"]["data"].array.compactMap { track($0, al) }
        return al
    }

    private func artist(_ o: J) -> Artist? {
        guard o["id"].int != 0 else { return nil }
        return Artist(id: o["id"].int, name: o["name"].string, picture: o["picture_big"].string, pictureSmall: o["picture_medium"].string)
    }

    private func playlist(_ o: J) -> CatPlaylist? {
        guard o["id"].int != 0 else { return nil }
        let who = o["creator"].exists ? o["creator"] : o["user"]
        return CatPlaylist(
            id: o["id"].int, title: o["title"].string, picture: o["picture_big"].string, creator: who["name"].string,
            count: o["nb_tracks"].int, tracks: o["tracks"]["data"].array.compactMap { track($0) }
        )
    }

    // MARK: the catalogue

    func chartTracks(_ genre: Int = 0, limit: Int = 50) async throws -> [Track] {
        try await get("chart/\(genre)/tracks?limit=\(limit)")["data"].array.compactMap { track($0) }
    }

    func chartAlbums(_ genre: Int = 0) async throws -> [Album] {
        try await get("chart/\(genre)/albums?limit=20")["data"].array.compactMap { album($0) }
    }

    func chartArtists(_ genre: Int = 0) async throws -> [Artist] {
        try await get("chart/\(genre)/artists?limit=20")["data"].array.compactMap { artist($0) }
    }

    func chartPlaylists(_ genre: Int = 0) async throws -> [CatPlaylist] {
        try await get("chart/\(genre)/playlists?limit=20")["data"].array.compactMap { playlist($0) }
    }

    func genres() async throws -> [Genre] {
        try await get("genre", ttl: 7 * Catalog.day)["data"].array.compactMap { o in
            o["id"].int == 0 ? nil : Genre(id: o["id"].int, name: o["name"].string, picture: o["picture_medium"].string)
        }
    }

    /// The charts for everything (0) or one genre, loaded side by side; what fails is left out.
    func feed(_ genre: Int = 0) async throws -> HomeFeed {
        async let t = quiet { try await self.chartTracks(genre) }
        async let al = quiet { try await self.chartAlbums(genre) }
        async let ar = quiet { try await self.chartArtists(genre) }
        async let pl = quiet { try await self.chartPlaylists(genre) }
        let f = await HomeFeed(tracks: t, albums: al, artists: ar, playlists: pl)
        if f.tracks.isEmpty && f.albums.isEmpty && f.playlists.isEmpty { throw AppError("No internet connection") }
        return f
    }

    func artistPage(_ id: Int) async throws -> ArtistPage {
        guard let a = artist(try await get("artist/\(id)", ttl: Catalog.day)) else { throw AppError("Artist not found") }
        async let top = quiet { try await self.get("artist/\(id)/top?limit=15")["data"].array.compactMap { self.track($0) } }
        async let albums = quiet { try await self.get("artist/\(id)/albums?limit=60", ttl: Catalog.day)["data"].array.compactMap { self.album($0, artist: a) } }
        async let rel = quiet { try await self.get("artist/\(id)/related?limit=15", ttl: Catalog.day)["data"].array.compactMap { self.artist($0) } }
        return await ArtistPage(artist: a, top: top, albums: albums.unique { $0.title.lowercased() + $0.kind }, related: rel)
    }

    func artistRadio(_ id: Int, limit: Int = 25) async throws -> [Track] {
        try await get("artist/\(id)/radio?limit=\(limit)", ttl: 1200)["data"].array.compactMap { track($0) }
    }

    func album(_ id: Int) async throws -> Album {
        guard let a = album(try await get("album/\(id)", ttl: Catalog.day)) else { throw AppError("Album not found") }
        return a
    }

    func playlist(_ id: Int) async throws -> CatPlaylist {
        guard var p = playlist(try await get("playlist/\(id)")) else { throw AppError("Playlist not found") }
        while !p.tracks.isEmpty && p.tracks.count < p.count && p.tracks.count < 600 { // long ones arrive in pages
            let at = p.tracks.count
            let page = await quiet { try await self.get("playlist/\(id)/tracks?index=\(at)&limit=100")["data"].array.compactMap { self.track($0) } }
            if page.isEmpty { break }
            p.tracks += page
        }
        return p
    }

    func search(_ q: String) async throws -> SearchResult {
        let e = Http.encode(q)
        // the songs decide whether the search worked; the rest is a bonus
        async let ar = quiet { try await self.get("search/artist?q=\(e)&limit=10", ttl: 600)["data"].array.compactMap { self.artist($0) } }
        async let al = quiet { try await self.get("search/album?q=\(e)&limit=15", ttl: 600)["data"].array.compactMap { self.album($0) } }
        async let pl = quiet { try await self.get("search/playlist?q=\(e)&limit=15", ttl: 600)["data"].array.compactMap { self.playlist($0) } }
        let t = try await get("search/track?q=\(e)&limit=30", ttl: 600)["data"].array.compactMap { track($0) }
        return await SearchResult(tracks: t, artists: ar, albums: al, playlists: pl)
    }

    /// The catalogue's copy of a song known by title, artist and length (used for Spotify links).
    func match(_ title: String, _ artist: String, _ seconds: Int) async -> Track? {
        var name = title
        if let r = name.range(of: #"\s*[(\[](feat\.|ft\.|with )[^)\]]*[)\]]"#, options: [.regularExpression, .caseInsensitive]) { name.removeSubrange(r) }
        name = name.trimmingCharacters(in: .whitespaces)
        func bare(_ s: String) -> String { s.replacingOccurrences(of: "\"", with: "") }
        func fits(_ t: Track) -> Bool { seconds <= 0 || t.duration <= 0 || abs(t.duration - seconds) <= 7 }
        let strict = Http.encode("artist:\"\(bare(artist))\" track:\"\(bare(name))\""), loose = Http.encode("\(artist) \(name)")
        let a = await quiet { try await self.get("search/track?q=\(strict)&limit=6", ttl: 7 * Catalog.day)["data"].array.compactMap { self.track($0) } }
        if let t = a.first(where: fits) { return t }
        let b = await quiet { try await self.get("search/track?q=\(loose)&limit=6", ttl: 7 * Catalog.day)["data"].array.compactMap { self.track($0) } }
        return b.first { fits($0) && $0.title.lowercased().contains(name.lowercased().prefix(12)) }
    }

    func findArtist(_ name: String) async -> Artist? {
        let j = try? await get("search/artist?q=\(Http.encode(name))&limit=1", ttl: Catalog.day)
        return j?["data"].array.first.flatMap { artist($0) }
    }

    private func quiet<T>(_ work: @escaping () async throws -> [T]) async -> [T] { (try? await work()) ?? [] }
}
