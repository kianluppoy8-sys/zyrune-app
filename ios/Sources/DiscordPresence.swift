import Foundation

/// "Listening to ZYRUNE" on your Discord profile while you play, as on the PC and Android. An iPhone can't talk to
/// the Discord app beside it, so this goes through Discord's Social SDK (Frameworks/discord_partner_sdk.xcframework)
/// and the small C layer in Discord/. Everything runs on the main thread, which also runs the SDK's callbacks.
@MainActor
final class DiscordPresence {
    static let shared = DiscordPresence()
    private static let ready: Int32 = 3   // Discord_Client_Status_Ready

    private var started = false
    private var signedIn: String?
    private var shown: String?            // the song Discord shows now
    private var shownStart = 0.0
    private var wasReady = false
    private var ticker: Timer?

    /// What's happening, in a line for Settings.
    var describe: String {
        let problem = String(cString: zy_discord_problem())
        if !problem.isEmpty { return "Not working: \(problem)" }
        if Social.shared.me == nil { return "Connect Discord first, under Your profile" }
        if Social.shared.presenceToken == nil { return "Disconnect and connect Discord again once to turn this on" }
        if !on { return "Off" }
        switch zy_discord_status() {
        case Self.ready: return shown == nil ? "Ready: play a song and it shows on Discord" : "On: Discord shows what you're playing"
        case 0: return started ? "Not connected to Discord yet" : "Starting…"
        default: return "Connecting to Discord…"
        }
    }

    /// Whether to show it at all: the switch in Settings.
    var on: Bool {
        get { UserDefaults.standard.object(forKey: "discord.status") as? Bool ?? true }
        set {
            UserDefaults.standard.set(newValue, forKey: "discord.status")
            if !newValue { hide() }
        }
    }

    private func start() {
        guard !started else { return }
        started = true
        zy_discord_start(UInt64(Social.clientId) ?? 0)
        ticker = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { _ in
            Task { @MainActor in zy_discord_tick() }
        }
    }

    /// Signs in with a Discord token that may show presence; nil signs out.
    func signIn(_ token: String?) {
        guard token != signedIn else { return }
        start()
        let before = signedIn
        signedIn = token
        shown = nil
        if let token { zy_discord_token(token) } else if before != nil { zy_discord_clear(); zy_discord_disconnect() }
    }

    private func hide() {
        guard shown != nil else { return }
        shown = nil
        zy_discord_clear()
    }

    /// What's playing, a few times a second from the player. Discord is told only when something changed: a new
    /// song, play or pause, or a jump. A paused song clears the status, as on the PC.
    func update(_ track: Track?, playing: Bool, position: Double, length: Double) {
        guard signedIn != nil else { return }
        guard zy_discord_status() == Self.ready else { wasReady = false; return }
        if !wasReady { wasReady = true; shown = nil }
        guard on, let track, playing else { hide(); return }
        let now = Date().timeIntervalSince1970 * 1000
        let start = now - position * 1000
        if shown == track.id && abs(start - shownStart) < 3000 { return }
        shown = track.id
        shownStart = start
        let end = length > 0 ? start + length * 1000 : 0
        let cover = [track.cover, track.coverSmall].first { $0.hasPrefix("https://") } ?? ""
        zy_discord_show(String(track.title.prefix(128)), String(track.artist.prefix(128)), String(track.album.prefix(128)), cover,
                        UInt64(start), UInt64(max(0, end)))
    }
}
