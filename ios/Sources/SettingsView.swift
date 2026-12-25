import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var player: Player
    @EnvironmentObject private var library: Library
    @EnvironmentObject private var whereabouts: Whereabouts
    @EnvironmentObject private var themes: ThemeStore
    @EnvironmentObject private var mood: Mood
    @EnvironmentObject private var nav: Nav
    @EnvironmentObject private var sound: SoundStore
    @State private var asking: Ask?
    @State private var discordStatus = DiscordPresence.shared.on
    @State private var used = ""
    @AppStorage("autoplay") private var autoplay = true
    @AppStorage("skipNonMusic") private var skipNonMusic = true
    @AppStorage("crossfade") private var crossfade = 0
    @AppStorage("lockLyrics") private var lockLyrics = false
    @ObservedObject private var scrobbler = Scrobbler.shared
    @State private var lbToken = ""
    @State private var askingToken = false

    private enum Ask: Identifiable {
        case downloads, history
        var id: Self { self }
    }

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 0) {
                Text("Settings").font(.display(34)).foregroundStyle(Ink.text).padding(.horizontal, 22)

                group("Look") {
                    link("Theme", "paintpalette", Theme.now.name) { nav.push(Screen.themes) }
                    toggle("Animated backgrounds", "sparkles", $themes.moving)
                }
                group("Sound") {
                    ForEach(SoundPreset.all) { p in
                        Button { sound.pick(p) } label: {
                            HStack(spacing: 14) {
                                Image(systemName: sound.picked == p.id ? "largecircle.fill.circle" : "circle").font(.system(size: 17)).foregroundStyle(mood.accent).frame(width: 26)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(p.name).font(.text(15)).foregroundStyle(Ink.text)
                                    Text(p.about).font(.text(12)).foregroundStyle(Ink.sub).multilineTextAlignment(.leading)
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 16).frame(minHeight: 58).contentShape(Rectangle())
                        }
                        .accessibilityAddTraits(sound.picked == p.id ? .isSelected : [])
                    }
                }
                group("Playing") {
                    Menu { SleepChoices() } label: { row("Sleep timer", "moon.zzz", player.sleep?.label ?? "Off", chevron: true) }
                    toggle("Shuffle", "shuffle", Binding(get: { player.shuffled }, set: { if $0 != player.shuffled { player.toggleShuffle() } }))
                    toggle("Keep playing similar songs", "infinity", $autoplay)
                    toggle("Skip non-music parts", "forward.end", $skipNonMusic)
                    Menu {
                        ForEach([0, 2, 4, 6, 8, 10, 12], id: \.self) { n in Button(n == 0 ? "Off" : "\(n) seconds") { crossfade = n } }
                    } label: { row("Crossfade", "wave.3.right", crossfade == 0 ? "Off" : "\(crossfade) s", chevron: true) }
                    toggle("Lyrics on the lock screen", "lock.rectangle", $lockLyrics)
                    Button {
                        Task {
                            await YouTube.shared.refused()
                            library.notice = "Connection to YouTube refreshed. Try the song again."
                        }
                    } label: { row("Songs won't play? Refresh YouTube", "arrow.clockwise", "") }
                }
                group("Suggestions") {
                    toggle("Songs from around you", "location", Binding(get: { whereabouts.on }, set: { whereabouts.turn($0) }))
                    if whereabouts.on {
                        if whereabouts.denied {
                            Button { if let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) } } label: { row("Location is blocked. Open iPhone Settings", "exclamationmark.triangle", "", chevron: true) }
                        } else { row("You're around", "mappin", whereabouts.place?.label ?? "Finding…") }
                    }
                }
                group("Account") {
                    link("Discord", "person.crop.circle", Social.shared.me.map { "@\($0.username)" } ?? "Connect") { nav.push(Screen.profile("")) }
                    toggle("Show what I'm playing on Discord", "music.note.list", $discordStatus)
                        .onChange(of: discordStatus) { DiscordPresence.shared.on = $0 }
                }
                TimelineView(.periodic(from: .now, by: 1)) { _ in
                    Text(DiscordPresence.shared.describe)
                        .font(.text(12)).foregroundStyle(Ink.sub).padding(.horizontal, 20)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                group("Scrobbling") {
                    Button {
                        if scrobbler.lastfm != nil { scrobbler.disconnectLastfm() } else { Task { library.notice = await scrobbler.connectLastfm() } }
                    } label: { row("Last.fm", "music.note.house", scrobbler.lastfm.map { "\($0) · Disconnect" } ?? "Connect") }
                    Button {
                        if scrobbler.listenbrainz != nil { scrobbler.disconnectListenBrainz() } else { askingToken = true }
                    } label: { row("ListenBrainz", "waveform.path.ecg", scrobbler.listenbrainz.map { "\($0) · Disconnect" } ?? "Connect") }
                }
                group("Your library") {
                    if let f = exportFile("ZYRUNE library.json", (try? JSONSerialization.data(withJSONObject: Transfer.mine(), options: .prettyPrinted)) ?? Data()) {
                        ShareLink(item: f) { row("Export library", "square.and.arrow.up", "") }
                    }
                    if let f = exportFile("ZYRUNE.m3u", Data(m3u.utf8)) {
                        ShareLink(item: f) { row("Export as playlist file", "music.note.list", "") }
                    }
                    link("Your Orbit", "chart.bar.xaxis", "") { nav.push(Screen.orbit) }
                    Button { library.notice = "Open “Your phone” in ZYRUNE for PC, then scan its code with the iPhone's Camera" } label: { row("Copy from PC", "qrcode.viewfinder", "") }
                    link("Import from Spotify", "square.and.arrow.down", "") { nav.push(Screen.importer) }
                }
                group("On this iPhone") {
                    link("Downloads", "arrow.down.circle", "\(library.downloads.count) • \(used)") { nav.open(.downloads) }
                    Button { asking = .downloads } label: { row("Remove all downloads", "trash", "") }.disabled(library.downloads.isEmpty).opacity(library.downloads.isEmpty ? 0.4 : 1)
                    Button {
                        Catalog.shared.clearCache()
                        URLCache.shared.removeAllCachedResponses()
                        library.notice = "Cache cleared"
                    } label: { row("Clear cache of covers and pages", "sparkles.rectangle.stack", "") }
                    Button { asking = .history } label: { row("Clear history and searches", "clock.arrow.circlepath", "") }
                }
                group("About") {
                    link("About ZYRUNE", "info.circle", version) { nav.push(Screen.about) }
                }
            }
            .padding(.bottom, Dock.room)
        }
        .buttonStyle(Press())
        .page()
        .task(id: library.downloads.count) { used = ByteCountFormatter.string(fromByteCount: library.downloadedBytes(), countStyle: .file) }
        .alert("Connect ListenBrainz", isPresented: $askingToken) {
            TextField("Token", text: $lbToken).autocorrectionDisabled().textInputAutocapitalization(.never)
            Button("Cancel", role: .cancel) { lbToken = "" }
            Button("Connect") {
                let t = lbToken
                lbToken = ""
                Task { library.notice = await scrobbler.connectListenBrainz(t) ?? "Scrobbling to ListenBrainz" }
            }
        } message: { Text("Paste your user token from listenbrainz.org/settings") }
        .alert(item: $asking) { a in
            switch a {
            case .downloads:
                return Alert(title: Text("Remove all downloads?"), message: Text("The songs stay in your playlists, but won't play offline."),
                             primaryButton: .destructive(Text("Remove")) { library.removeAllDownloads() }, secondaryButton: .cancel())
            case .history:
                return Alert(title: Text("Clear history and searches?"), message: Text("Your suggestions start over. Favorites, playlists and downloads stay."),
                             primaryButton: .destructive(Text("Clear")) { library.clearHistory() }, secondaryButton: .cancel())
            }
        }
    }

    /// A file to hand to the share sheet, in the temporary folder.
    private func exportFile(_ name: String, _ data: Data) -> URL? {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        return (try? data.write(to: url, options: .atomic)) != nil ? url : nil
    }

    /// Every playlist (and Favorites) as one .m3u file.
    private var m3u: String {
        func line(_ t: Track) -> String {
            let where_ = t.id.hasPrefix("yt:") ? "https://music.youtube.com/watch?v=\(t.id.dropFirst(3))" : t.link
            return "#EXTINF:\(t.duration > 0 ? t.duration : -1),\(t.artist) - \(t.title)\n\(where_)"
        }
        let parts = [("Favorites", library.liked)] + library.playlists.map { ($0.name, $0.tracks) }
        return "#EXTM3U\n" + parts.filter { !$0.1.isEmpty }.map { "#PLAYLIST:\($0.0)\n" + $0.1.map(line).joined(separator: "\n") }.joined(separator: "\n") + "\n"
    }

    private var version: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "" }

    private func group<C: View>(_ title: String, @ViewBuilder _ rows: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).font(.text(13, .semibold)).foregroundStyle(Ink.sub).padding(.horizontal, 6).padding(.bottom, 8)
            VStack(spacing: 0) { rows() }.smoked(18)
        }
        .padding(.horizontal, 16).padding(.top, 24)
    }

    private func row(_ title: String, _ symbol: String, _ value: String, chevron: Bool = false) -> some View {
        HStack(spacing: 14) {
            Image(systemName: symbol).font(.system(size: 17)).foregroundStyle(mood.accent).frame(width: 26)
            Text(title).font(.text(15)).foregroundStyle(Ink.text).multilineTextAlignment(.leading)
            Spacer(minLength: 8)
            if !value.isEmpty { Text(value).font(.text(13)).foregroundStyle(Ink.sub).lineLimit(1) }
            if chevron { Image(systemName: "chevron.right").font(.system(size: 12)).foregroundStyle(Ink.sub) }
        }
        .padding(.horizontal, 16).frame(minHeight: 52).contentShape(Rectangle())
    }

    private func link(_ title: String, _ symbol: String, _ value: String, _ act: @escaping () -> Void) -> some View {
        Button(action: act) { row(title, symbol, value, chevron: true) }
    }

    private func toggle(_ title: String, _ symbol: String, _ on: Binding<Bool>) -> some View {
        Toggle(isOn: on) {
            HStack(spacing: 14) {
                Image(systemName: symbol).font(.system(size: 17)).foregroundStyle(mood.accent).frame(width: 26)
                Text(title).font(.text(15)).foregroundStyle(Ink.text)
            }
        }
        .tint(mood.accent).padding(.horizontal, 16).frame(minHeight: 52)
    }
}

/// When the music should stop by itself.
enum Sleep: Equatable {
    case at(Date), endOfSong

    var label: String {
        switch self {
        case .at(let d): return "Stops at " + d.formatted(date: .omitted, time: .shortened)
        case .endOfSong: return "After this song"
        }
    }
}

struct SleepChoices: View {
    @EnvironmentObject private var player: Player

    var body: some View {
        ForEach([5, 15, 30, 45, 60], id: \.self) { m in Button("\(m) minutes") { player.startSleep(m) } }
        Button("End of this song") { player.sleepAfterSong() }
        if player.sleep != nil { Button("Turn off", role: .destructive) { player.cancelSleep() } }
    }
}
