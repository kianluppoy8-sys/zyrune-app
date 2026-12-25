import UIKit

struct UserPlaylist: Codable, Hashable, Identifiable {
    var id: String = UUID().uuidString
    var name: String
    var tracks: [Track] = []
    /// Your own picture for it: a file in the covers folder.
    var photo: String?
    /// The picture's address, for Cover.
    var photoAddress: String? { photo.map { UserPlaylist.covers.appendingPathComponent($0).absoluteString } }
    var ref: Ref { Ref(kind: .user, key: id, title: name, subtitle: "Playlist • You", image: photoAddress ?? tracks.first?.cover ?? "") }

    static let covers: URL = {
        let u = Files.support.appendingPathComponent("covers", isDirectory: true)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }()
}

struct Played: Codable, Hashable {
    var title: String
    var artist: String
    var artistId: Int
}

struct Saved: Codable, Hashable {
    var track: Track
    var seconds: Double
    var file: String
}

/// Everything that's yours: favorites, playlists, downloads and history. Kept on the phone in one file.
@MainActor
final class Library: ObservableObject {
    static let shared = Library()

    private struct Stored: Codable {
        var liked: [Track] = []
        var playlists: [UserPlaylist] = []
        var downloads: [Saved] = []
        var recent: [Ref] = []
        var played: [Played] = []
        var searches: [String] = []
        var saved: [Ref] = []

        init(liked: [Track], playlists: [UserPlaylist], downloads: [Saved], recent: [Ref], played: [Played], searches: [String], saved: [Ref]) {
            (self.liked, self.playlists, self.downloads, self.recent, self.played, self.searches, self.saved) = (liked, playlists, downloads, recent, played, searches, saved)
        }

        /// What an older version of the app didn't write yet reads as empty, so updating loses nothing.
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            liked = try c.decodeIfPresent([Track].self, forKey: .liked) ?? []
            playlists = try c.decodeIfPresent([UserPlaylist].self, forKey: .playlists) ?? []
            downloads = try c.decodeIfPresent([Saved].self, forKey: .downloads) ?? []
            recent = try c.decodeIfPresent([Ref].self, forKey: .recent) ?? []
            played = try c.decodeIfPresent([Played].self, forKey: .played) ?? []
            searches = try c.decodeIfPresent([String].self, forKey: .searches) ?? []
            saved = try c.decodeIfPresent([Ref].self, forKey: .saved) ?? []
        }
    }

    @Published private(set) var liked: [Track] = []
    @Published private(set) var playlists: [UserPlaylist] = []
    @Published private(set) var downloads: [Saved] = []
    @Published private(set) var recent: [Ref] = []
    @Published private(set) var played: [Played] = []
    @Published private(set) var searches: [String] = []
    /// Albums, playlists and mixes you saved, and artists you follow.
    @Published private(set) var saved: [Ref] = []
    @Published private(set) var downloading: Set<String> = []
    @Published var notice: String?

    private let file = Files.support.appendingPathComponent("library.json")

    private init() {
        guard let d = try? Data(contentsOf: file) else { return }
        guard let s = try? JSONDecoder().decode(Stored.self, from: d) else {
            // never overwrite a library that couldn't be read: put it aside
            try? FileManager.default.moveItem(at: file, to: Files.support.appendingPathComponent("library-unreadable-\(Int(Date().timeIntervalSince1970)).json"))
            return
        }
        (liked, playlists, downloads, recent, played, searches, saved) = (s.liked, s.playlists, s.downloads, s.recent, s.played, s.searches, s.saved)
    }

    private func save() {
        let s = Stored(liked: liked, playlists: playlists, downloads: downloads, recent: recent, played: played, searches: searches, saved: saved)
        if let d = try? JSONEncoder().encode(s) { try? d.write(to: file, options: .atomic) }
    }

    // MARK: favorites and playlists

    func isLiked(_ t: Track) -> Bool { liked.contains { $0.id == t.id } }

    func toggleLike(_ t: Track) {
        if isLiked(t) {
            liked.removeAll { $0.id == t.id }
            notice = "Removed from Favorites"
        } else {
            liked.insert(t, at: 0)
            notice = "Added to Favorites"
        }
        save()
    }

    func isSaved(_ r: Ref) -> Bool { saved.contains { $0.id == r.id } }

    func toggleSaved(_ r: Ref) {
        let artist = r.kind == .artist
        if isSaved(r) {
            saved.removeAll { $0.id == r.id }
            notice = artist ? "Unfollowed \(r.title)" : "Removed from your library"
        } else {
            saved.insert(r, at: 0)
            notice = artist ? "Following \(r.title)" : "Added to your library"
        }
        save()
    }

    func create(_ name: String, with tracks: [Track] = []) {
        let n = name.trimmingCharacters(in: .whitespaces)
        playlists.insert(UserPlaylist(name: n.isEmpty ? "My playlist" : n, tracks: tracks), at: 0)
        save()
    }

    func add(_ t: Track, to id: String) {
        guard let i = playlists.firstIndex(where: { $0.id == id }) else { return }
        if playlists[i].tracks.contains(where: { $0.id == t.id }) {
            notice = "Already in \(playlists[i].name)"
            return
        }
        playlists[i].tracks.append(t)
        notice = "Added to \(playlists[i].name)"
        save()
    }

    /// Favorites and playlists from ZYRUNE on a PC. Only adds: a playlist with the same name gets the songs it hasn't got.
    func mergeIn(liked more: [Track], lists: [(String, [Track])]) -> (songs: Int, playlists: Int) {
        var songs = 0, made = 0
        var have = Set(liked.map(\.id))
        for t in more where !have.contains(t.id) {
            have.insert(t.id)
            liked.append(t)
            songs += 1
        }
        for (raw, tracks) in lists {
            let trimmed = raw.trimmingCharacters(in: .whitespaces)
            let name = trimmed.isEmpty ? "From your PC" : trimmed
            if let i = playlists.firstIndex(where: { $0.name.trimmingCharacters(in: .whitespaces).lowercased() == name.lowercased() }) {
                var ids = Set(playlists[i].tracks.map(\.id))
                for t in tracks where !ids.contains(t.id) {
                    ids.insert(t.id)
                    playlists[i].tracks.append(t)
                    songs += 1
                }
            } else {
                let unique = tracks.unique(\.id)
                playlists.append(UserPlaylist(name: name, tracks: unique))
                songs += unique.count
                made += 1
            }
        }
        save()
        return (songs, made)
    }

    func add(_ tracks: [Track], to id: String) {
        guard let i = playlists.firstIndex(where: { $0.id == id }) else { return }
        let have = Set(playlists[i].tracks.map(\.id)), new = tracks.unique(\.id).filter { !have.contains($0.id) }
        playlists[i].tracks += new
        notice = new.isEmpty ? "Already in \(playlists[i].name)" : "Added \(new.count) to \(playlists[i].name)"
        save()
    }

    func arrange(_ id: String, _ tracks: [Track]) {
        guard let i = playlists.firstIndex(where: { $0.id == id }) else { return }
        playlists[i].tracks = tracks
        save()
    }

    func remove(_ t: Track, from id: String) {
        guard let i = playlists.firstIndex(where: { $0.id == id }) else { return }
        playlists[i].tracks.removeAll { $0.id == t.id }
        save()
    }

    func rename(_ id: String, _ name: String) {
        let n = name.trimmingCharacters(in: .whitespaces)
        guard !n.isEmpty, let i = playlists.firstIndex(where: { $0.id == id }) else { return }
        playlists[i].name = n
        save()
    }

    /// A picked picture, cropped square and kept small; nil puts the album covers back.
    func setPhoto(_ id: String, _ image: UIImage?) {
        guard let i = playlists.firstIndex(where: { $0.id == id }) else { return }
        if let old = playlists[i].photo { try? FileManager.default.removeItem(at: UserPlaylist.covers.appendingPathComponent(old)) }
        playlists[i].photo = nil
        if let image, let data = UserPlaylist.square(image, 900).jpegData(compressionQuality: 0.88) {
            let name = "\(id)-\(Int(Date().timeIntervalSince1970)).jpg"
            if (try? data.write(to: UserPlaylist.covers.appendingPathComponent(name), options: .atomic)) != nil {
                playlists[i].photo = name
                notice = "Cover changed"
            }
        }
        save()
    }

    func delete(_ id: String) {
        if let old = playlists.first(where: { $0.id == id })?.photo { try? FileManager.default.removeItem(at: UserPlaylist.covers.appendingPathComponent(old)) }
        playlists.removeAll { $0.id == id }
        recent.removeAll { $0.kind == .user && $0.key == id }
        save()
    }

    // MARK: history

    func opened(_ r: Ref) {
        guard r.kind != .picks else { return }
        recent = Array(([r] + recent.filter { $0.id != r.id }).prefix(40))
        save()
    }

    func heard(_ t: Track) {
        played = Array(([Played(title: t.title, artist: t.mainArtist, artistId: t.artistId)] + played).prefix(60))
        save()
    }

    func searched(_ q: String) {
        searches = Array(([q] + searches.filter { $0.lowercased() != q.lowercased() }).prefix(10))
        save()
    }

    func clearHistory() {
        (recent, played, searches) = ([], [], [])
        save()
        notice = "History cleared"
    }

    func clearSearches() {
        searches = []
        save()
    }

    // MARK: downloads

    func local(_ t: Track) -> (url: URL, seconds: Double)? {
        guard let d = downloads.first(where: { $0.track.id == t.id }) else { return nil }
        let u = Files.music.appendingPathComponent(d.file)
        return FileManager.default.fileExists(atPath: u.path) ? (u, d.seconds) : nil
    }

    func download(_ t: Track) {
        guard local(t) == nil, !downloading.contains(t.id) else { return }
        downloading.insert(t.id)
        Task {
            defer { downloading.remove(t.id) }
            do {
                let s = try await YouTube.shared.stream(for: t)
                var r = URLRequest(url: s.url, timeoutInterval: 60)
                r.setValue(YouTube.visionUA, forHTTPHeaderField: "User-Agent")
                r.setValue("bytes=0-", forHTTPHeaderField: "Range")
                let (temp, answer) = try await URLSession.shared.download(for: r)
                let code = (answer as? HTTPURLResponse)?.statusCode ?? 0
                if code == 403 { await YouTube.shared.refused() }
                guard (200..<300).contains(code) else { throw AppError("YouTube answered \(code)") }
                let name = Files.safe(t.id) + ".m4a", to = Files.music.appendingPathComponent(name)
                try? FileManager.default.removeItem(at: to)
                try FileManager.default.moveItem(at: temp, to: to)
                downloads.removeAll { $0.track.id == t.id }
                downloads.insert(Saved(track: t, seconds: s.seconds, file: name), at: 0)
                save()
                notice = "Downloaded \(t.title)"
            } catch {
                notice = "Couldn't download \(t.title): \(error.localizedDescription)"
            }
        }
    }

    func downloadAll(_ tracks: [Track]) {
        let todo = tracks.filter { local($0) == nil }
        guard !todo.isEmpty else { return }
        notice = "Downloading \(todo.count) songs"
        Task {
            for t in todo { // a few at a time, so YouTube doesn't mind
                while downloading.count >= 2 { try? await Task.sleep(nanoseconds: 400_000_000) }
                download(t)
            }
        }
    }

    func removeAllDownloads() {
        for d in downloads { try? FileManager.default.removeItem(at: Files.music.appendingPathComponent(d.file)) }
        downloads = []
        save()
        notice = "Downloads removed"
    }

    func downloadedBytes() -> Int64 {
        downloads.reduce(0) { sum, d in
            let a = try? FileManager.default.attributesOfItem(atPath: Files.music.appendingPathComponent(d.file).path)
            return sum + ((a?[.size] as? NSNumber)?.int64Value ?? 0)
        }
    }

    func removeDownload(_ t: Track) {
        if let d = downloads.first(where: { $0.track.id == t.id }) { try? FileManager.default.removeItem(at: Files.music.appendingPathComponent(d.file)) }
        downloads.removeAll { $0.track.id == t.id }
        save()
    }
}

extension UserPlaylist {
    /// The middle square of a picture, at most `size` points across.
    static func square(_ image: UIImage, _ size: CGFloat) -> UIImage {
        let w = image.size.width, h = image.size.height
        let side = min(w, h)
        let out = min(size, side)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: out, height: out), format: format).image { _ in
            let k = out / side
            image.draw(in: CGRect(x: -(w - side) / 2 * k, y: -(h - side) / 2 * k, width: w * k, height: h * k))
        }
    }
}
