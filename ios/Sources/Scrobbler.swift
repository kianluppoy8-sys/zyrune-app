import AuthenticationServices
import Foundation

/// Scrobbling: the songs you play, to Last.fm and/or ListenBrainz. Last.fm calls are signed by the ZYRUNE website
/// (/api/lastfm), so its secret never ships in the app; ListenBrainz takes your own token. Scrobbles that fail wait
/// and go out with the next one that works.
@MainActor
final class Scrobbler: ObservableObject {
    static let shared = Scrobbler()

    @Published private(set) var lastfm: String? = UserDefaults.standard.string(forKey: "lfm.session") != nil ? UserDefaults.standard.string(forKey: "lfm.name") : nil
    @Published private(set) var listenbrainz: String? = UserDefaults.standard.string(forKey: "lb.token") != nil ? UserDefaults.standard.string(forKey: "lb.name") : nil
    private var session: ASWebAuthenticationSession?
    private let anchor = SignInAnchor()
    private var server: String { Social.shared.server }

    // MARK: Last.fm

    /// Opens Last.fm's sign-in; it comes back to zyrune://lastfm?token=… Returns a message to show.
    func connectLastfm() async -> String {
        guard let d = try? await Http.get(server + "/lastfm"), let key = (try? J(data: d))?["key"].string, !key.isEmpty else {
            return "Last.fm isn't set up on the ZYRUNE server yet"
        }
        var c = URLComponents(string: "https://www.last.fm/api/auth/")!
        c.queryItems = [URLQueryItem(name: "api_key", value: key), URLQueryItem(name: "cb", value: "zyrune://lastfm")]
        guard let url = c.url else { return "Couldn't open Last.fm" }
        let back: URL? = await withCheckedContinuation { (done: CheckedContinuation<URL?, Never>) in
            let s = ASWebAuthenticationSession(url: url, callbackURLScheme: "zyrune") { answer, _ in done.resume(returning: answer) }
            s.presentationContextProvider = anchor
            session = s
            if !s.start() { done.resume(returning: nil) }
        }
        session = nil
        guard let token = back.flatMap({ URLComponents(url: $0, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "token" }?.value }) else {
            return "Last.fm sign-in was cancelled"
        }
        guard let o = try? await post(server + "/lastfm", ["op": "session", "token": token], auth: nil), !o["session"].string.isEmpty else {
            return "Couldn't connect Last.fm"
        }
        UserDefaults.standard.set(o["session"].string, forKey: "lfm.session")
        UserDefaults.standard.set(o["name"].string, forKey: "lfm.name")
        lastfm = o["name"].string
        return "Scrobbling to Last.fm as \(o["name"].string)"
    }

    func disconnectLastfm() {
        UserDefaults.standard.removeObject(forKey: "lfm.session")
        lastfm = nil
    }

    // MARK: ListenBrainz

    /// Checks the token from listenbrainz.org/settings and keeps it. nil when it worked, else what went wrong.
    func connectListenBrainz(_ token: String) async -> String? {
        let t = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return "Paste your token first" }
        var r = URLRequest(url: URL(string: "https://api.listenbrainz.org/1/validate-token")!, timeoutInterval: 10)
        r.setValue("Token \(t)", forHTTPHeaderField: "Authorization")
        guard let (data, _) = try? await URLSession.shared.data(for: r), let o = try? J(data: data) else { return "Couldn't reach ListenBrainz" }
        guard o["valid"].bool else { return "ListenBrainz says that token isn't right" }
        UserDefaults.standard.set(t, forKey: "lb.token")
        UserDefaults.standard.set(o["user_name"].string, forKey: "lb.name")
        listenbrainz = o["user_name"].string
        return nil
    }

    func disconnectListenBrainz() {
        UserDefaults.standard.removeObject(forKey: "lb.token")
        listenbrainz = nil
    }

    // MARK: sending

    /// "Listening now" (`now`), or a scrobble of a song that started at `at` (seconds since 1970).
    func send(_ t: Track, at: Double, seconds: Double, now: Bool) {
        guard lastfm != nil || listenbrainz != nil else { return }
        Task {
            if now { _ = await deliver(t, at, seconds, now: true); return }
            if await deliver(t, at, seconds, now: false) {
                // what waited goes out now
                var still: [[String: Any]] = []
                for w in waiting() {
                    guard let d = w["t"] as? Data, let x = try? JSONDecoder().decode(Track.self, from: d) else { continue }
                    if !(await deliver(x, w["at"] as? Double ?? 0, w["s"] as? Double ?? 0, now: false)) { still.append(w) }
                }
                UserDefaults.standard.set(still, forKey: "scrobbles.waiting")
            } else if let d = try? JSONEncoder().encode(t) {
                UserDefaults.standard.set(Array((waiting() + [["t": d, "at": at, "s": seconds]]).suffix(300)), forKey: "scrobbles.waiting")
            }
        }
    }

    private func waiting() -> [[String: Any]] { UserDefaults.standard.array(forKey: "scrobbles.waiting") as? [[String: Any]] ?? [] }

    private func deliver(_ t: Track, _ at: Double, _ seconds: Double, now: Bool) async -> Bool {
        var ok = true
        let d = UserDefaults.standard
        if let sk = d.string(forKey: "lfm.session") {
            let body: [String: Any] = ["op": now ? "now" : "scrobble", "session": sk, "artist": t.mainArtist, "track": t.title, "album": t.album, "duration": Int(seconds), "timestamp": Int(at)]
            do { _ = try await post(server + "/lastfm", body, auth: nil) } catch {
                ok = false
                if (error as? AppError)?.message == "401" { disconnectLastfm() }
            }
        }
        if let lb = d.string(forKey: "lb.token") {
            var meta: [String: Any] = ["artist_name": t.mainArtist, "track_name": t.title,
                                       "additional_info": ["duration_ms": Int(seconds * 1000), "media_player": "ZYRUNE", "submission_client": "ZYRUNE"]]
            if !t.album.isEmpty { meta["release_name"] = t.album }
            var listen: [String: Any] = ["track_metadata": meta]
            if !now { listen["listened_at"] = Int(at) }
            let body: [String: Any] = ["listen_type": now ? "playing_now" : "single", "payload": [listen]]
            if (try? await post("https://api.listenbrainz.org/1/submit-listens", body, auth: "Token \(lb)")) == nil { ok = false }
        }
        return ok
    }

    private func post(_ address: String, _ body: [String: Any], auth: String?) async throws -> J {
        var r = URLRequest(url: URL(string: address)!, timeoutInterval: 12)
        r.httpMethod = "POST"
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let auth { r.setValue(auth, forHTTPHeaderField: "Authorization") }
        r.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, answer) = try await URLSession.shared.data(for: r)
        let code = (answer as? HTTPURLResponse)?.statusCode ?? 0
        if code == 401 { throw AppError("401") }
        guard code / 100 == 2 else { throw AppError("HTTP \(code)") }
        return (try? J(data: data)) ?? J(nil)
    }
}
