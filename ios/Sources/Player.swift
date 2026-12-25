import AVFoundation
import Combine
import MediaPlayer
import UIKit

/// The playing position, apart from the rest so that only what shows it redraws.
@MainActor
final class Clock: ObservableObject {
    @Published var position: Double = 0
}

/// Plays the queue, in the background and from the lock screen too.
@MainActor
final class Player: ObservableObject {
    static let shared = Player()
    enum Repeat { case off, all, one }

    @Published private(set) var queue: [Track] = []
    @Published private(set) var index = 0
    @Published private(set) var playing = false
    @Published private(set) var loading = false
    @Published private(set) var error: String?
    @Published private(set) var source: Ref?
    @Published private(set) var length: Double = 0
    @Published private(set) var shuffled = false
    @Published private(set) var repeats = Repeat.off
    @Published private(set) var sleep: Sleep?
    let clock = Clock()

    var current: Track? { queue[safe: index] }
    var upNext: [Track] { Array(queue.dropFirst(index + 1)) }

    private let av = AVPlayer()
    private var unshuffled: [Track] = []
    private var job: Task<Void, Never>?
    private var watching: Set<AnyCancellable> = []
    private var itemWatch: AnyCancellable?
    private var retried = false
    private var skipped = 0
    private var wanted = false      // whether it should be playing once it can
    private var seeking = false
    private var sleeper: Task<Void, Never>?

    private init() {
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
        av.automaticallyWaitsToMinimizeStalling = true
        av.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.2, preferredTimescale: 600), queue: .main) { [weak self] t in
            Task { @MainActor in
                guard let self, !self.seeking else { return }
                self.clock.position = min(t.seconds.isFinite ? t.seconds : 0, self.length)
                if self.playing { Orbit.shared.tick(self.current, at: self.clock.position) }
                self.everyTick()
                DiscordPresence.shared.update(self.current, playing: self.playing, position: self.clock.position, length: self.length)
            }
        }
        av.publisher(for: \.timeControlStatus).receive(on: RunLoop.main).sink { [weak self] s in
            guard let self else { return }
            self.playing = s == .playing
            if self.job == nil { self.loading = s == .waitingToPlayAtSpecifiedRate }
            self.showOnLockScreen()
        }.store(in: &watching)

        let center = NotificationCenter.default
        center.publisher(for: .AVPlayerItemDidPlayToEndTime).receive(on: RunLoop.main).sink { [weak self] n in
            guard let self, let item = n.object as? AVPlayerItem, item === self.av.currentItem else { return }
            self.finished()
        }.store(in: &watching)
        center.publisher(for: AVAudioSession.interruptionNotification).receive(on: RunLoop.main).sink { [weak self] n in
            guard let self, let raw = n.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt, let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
            if type == .ended, self.wanted,
               let o = n.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt, AVAudioSession.InterruptionOptions(rawValue: o).contains(.shouldResume) { self.resume() }
        }.store(in: &watching)
        center.publisher(for: AVAudioSession.routeChangeNotification).receive(on: RunLoop.main).sink { [weak self] n in
            // headphones pulled out: stop, rather than carry on out loud
            guard let raw = n.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt, AVAudioSession.RouteChangeReason(rawValue: raw) == .oldDeviceUnavailable else { return }
            self?.pause()
        }.store(in: &watching)
        lockScreenButtons()
    }

    // MARK: the queue

    func play(_ tracks: [Track], at start: Int = 0, from ref: Ref?) {
        guard !tracks.isEmpty else { return }
        let first = min(max(0, start), tracks.count - 1)
        unshuffled = tracks
        source = ref
        if shuffled {
            var rest = tracks
            let t = rest.remove(at: first)
            queue = [t] + rest.shuffled()
            index = 0
        } else {
            queue = tracks
            index = first
        }
        if let ref { Library.shared.opened(ref) }
        skipped = 0
        load()
    }

    /// One song on its own (from search): similar songs follow it, from YouTube Music's radio for it (or the artist's).
    func playAlone(_ t: Track) {
        play([t], from: nil)
        Task {
            let radio = await YouTube.shared.songRadio(t, limit: 40)
            if !radio.isEmpty {
                guard queue.count == 1, current?.id == t.id else { return }
                queue += radio
                unshuffled = queue
                return
            }
            var id = t.artistId
            if id == 0 { id = await Catalog.shared.findArtist(t.mainArtist)?.id ?? 0 }
            guard id != 0, let more = try? await Catalog.shared.artistRadio(id), queue.count == 1, current?.id == t.id else { return }
            let rest = more.filter { $0.id != t.id && $0.title.lowercased() != t.title.lowercased() }
            queue += rest
            unshuffled = queue
        }
    }

    func playNext(_ t: Track) {
        guard current != nil else { return play([t], from: nil) }
        queue.insert(t, at: index + 1)
        unshuffled.append(t)
        Library.shared.notice = "Plays next"
    }

    func addToQueue(_ tracks: [Track]) {
        guard current != nil else { return play(tracks, from: nil) }
        queue += tracks
        unshuffled += tracks
        Library.shared.notice = tracks.count == 1 ? "Added to queue" : "Added \(tracks.count) songs to queue"
    }

    func jump(to i: Int) {
        guard queue.indices.contains(i) else { return }
        index = i
        skipped = 0
        load()
    }

    /// The song last taken out of the queue, for Undo (for six seconds).
    @Published private(set) var removed: (at: Int, track: Track, until: Date)?

    func removeFromQueue(_ i: Int) {
        guard i > index, queue.indices.contains(i) else { return }
        let t = queue.remove(at: i)
        if let u = unshuffled.firstIndex(where: { $0.id == t.id }) { unshuffled.remove(at: u) }
        removed = (i, t, Date().addingTimeInterval(6))
        Task {
            try? await Task.sleep(nanoseconds: 6_200_000_000)
            if let r = removed, r.until <= Date() { removed = nil }
        }
    }

    /// A song further down the queue, moved to play right after this one.
    func moveNext(_ i: Int) {
        guard i > index + 1, queue.indices.contains(i) else { return }
        let t = queue.remove(at: i)
        queue.insert(t, at: index + 1)
    }

    func putBack() {
        guard let r = removed else { return }
        queue.insert(r.track, at: min(max(index + 1, r.at), queue.count))
        unshuffled.append(r.track)
        removed = nil
    }

    /// Adds songs after the last one, quietly: only if it's still that song and nothing was queued after it.
    func continueWith(_ id: String, _ more: [Track]) {
        guard current?.id == id, index == queue.count - 1, !more.isEmpty else { return }
        let have = Set(queue.map(\.id))
        let fresh = more.filter { !have.contains($0.id) }
        queue += fresh
        unshuffled += fresh
    }

    // MARK: every fifth of a second

    private var extendedFor = ""
    private var nonMusic: [(Double, Double)] = []
    private var fadingIn = false
    private var followOn = false
    private var lyrics: Lyrics?
    private var lockLine: String?
    private var heard: (id: String, started: Double, seconds: Double, told: Bool, done: Bool, last: Double) = ("", 0, 0, false, false, 0)

    private func everyTick() {
        guard let t = current else { return }
        let at = clock.position
        let d = UserDefaults.standard
        // endless play: under a minute left of the last song, songs like it are added
        if d.object(forKey: "autoplay") as? Bool ?? true, repeats == .off, index == queue.count - 1, extendedFor != t.id, length > 0, length - at < 60 {
            extendedFor = t.id
            Task {
                let more = await YouTube.shared.songRadio(t, limit: 25)
                continueWith(t.id, more)
            }
        }
        // SponsorBlock: talking and intros in music videos
        if playing, d.object(forKey: "skipNonMusic") as? Bool ?? true, let part = nonMusic.first(where: { at >= $0.0 && at < $0.1 - 0.8 }) {
            if part.1 >= length - 1.5 { next() } else { seek(to: part.1) }
        }
        // crossfade: a fade out at the end and in at the start, between songs that follow on by themselves
        let span = Double(d.integer(forKey: "crossfade"))
        var v: Float = 1
        if span > 0 {
            if fadingIn { if at < span { v = Float(max(0.05, at / span)) } else { fadingIn = false } }
            let more = repeats != .one && (index + 1 < queue.count || repeats == .all)
            if more, length > span * 2, length - at < span { v = min(v, Float(max(0, (length - at) / span))) }
        }
        if abs(av.volume - v) > 0.01 { av.volume = v }
        // scrobbling: "listening now" at once, a scrobble after half the song or four minutes
        if heard.id != t.id { heard = (t.id, Date().timeIntervalSince1970, 0, false, false, at) }
        let step = at - heard.last
        heard.last = at
        if playing, step > 0, step < 1.5 { heard.seconds += step }
        if playing, !heard.told { heard.told = true; Scrobbler.shared.send(t, at: heard.started, seconds: length, now: true) }
        if !heard.done, length >= 30, heard.seconds >= min(length / 2, 240) {
            heard.done = true
            Scrobbler.shared.send(t, at: heard.started, seconds: length, now: false)
        }
        // the line being sung, on the lock screen (Settings › Lyrics on the lock screen)
        let line: String?
        if d.bool(forKey: "lockLyrics"), let l = lyrics, !l.lines.isEmpty {
            let i = l.lines.lastIndex { $0.at <= at + 0.2 }
            line = i.map { l.lines[$0].text.isEmpty ? "♪" : l.lines[$0].text } ?? "♪"
        } else { line = nil }
        if line != lockLine {
            lockLine = line
            showOnLockScreen()
        }
    }

    func next() {
        skipped = 0
        advance()
    }

    private func advance() {
        if index + 1 < queue.count {
            index += 1
            load()
        } else if repeats == .all, !queue.isEmpty {
            index = 0
            load()
        } else {
            pause()
        }
    }

    func previous() {
        if clock.position > 4 || index == 0 { seek(to: 0) } else {
            index -= 1
            load()
        }
    }

    func toggle() { (playing || (loading && wanted)) ? pause() : resume() }

    func pause() {
        wanted = false
        av.pause()
    }

    func resume() {
        guard current != nil else { return }
        wanted = true
        if error != nil || av.currentItem == nil {
            if job == nil { load() }
            return
        }
        try? AVAudioSession.sharedInstance().setActive(true)
        av.play()
    }

    func seek(to seconds: Double) {
        seeking = true
        clock.position = seconds
        av.seek(to: CMTime(seconds: seconds, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            Task { @MainActor in
                self?.seeking = false
                self?.showOnLockScreen()
            }
        }
    }

    func toggleShuffle() {
        shuffled.toggle()
        guard let now = current else { return }
        if shuffled {
            queue = Array(queue[0...index]) + upNext.shuffled()
        } else if let i = unshuffled.firstIndex(where: { $0.id == now.id }) {
            queue = unshuffled
            index = i
        }
        prefetch()
    }

    func cycleRepeat() { repeats = repeats == .off ? .all : repeats == .all ? .one : .off }

    // MARK: sleep timer

    func startSleep(_ minutes: Int) {
        cancelSleep()
        let end = Date().addingTimeInterval(Double(minutes) * 60)
        sleep = .at(end)
        sleeper = Task {
            // checked against the clock, as a long wait can drift while the phone rests
            while Date() < end {
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                if Task.isCancelled { return }
            }
            sleep = nil
            pause()
        }
    }

    func sleepAfterSong() {
        cancelSleep()
        sleep = .endOfSong
    }

    func cancelSleep() {
        sleeper?.cancel()
        sleeper = nil
        sleep = nil
    }

    // MARK: loading

    private func load(retry: Bool = false) {
        guard let t = current else { return }
        job?.cancel()
        itemWatch = nil
        if !retry { retried = false }
        av.pause()
        av.replaceCurrentItem(with: nil)
        wanted = true
        loading = true
        error = nil
        length = Double(t.duration)
        clock.position = 0
        fadingIn = followOn && UserDefaults.standard.integer(forKey: "crossfade") > 0
        followOn = false
        av.volume = fadingIn ? 0.05 : 1
        nonMusic = []
        lyrics = nil
        lockLine = nil
        showOnLockScreen()
        Task {
            if let vid = await YouTube.shared.known(t) {
                let p = await YouTube.shared.nonMusic(vid)
                if current?.id == t.id { nonMusic = p }
            }
            let l = await Lyrics.load(t)
            if current?.id == t.id { lyrics = l }
        }
        // keeps the app awake between songs when the screen is off
        let awake = UIApplication.shared.beginBackgroundTask(withName: "next song")
        job = Task {
            defer { UIApplication.shared.endBackgroundTask(awake) }
            do {
                let asset: AVURLAsset, seconds: Double
                if let d = Library.shared.local(t) {
                    asset = AVURLAsset(url: d.url)
                    seconds = d.seconds
                } else {
                    let s = try await YouTube.shared.stream(for: t)
                    asset = AVURLAsset(url: s.url, options: ["AVURLAssetHTTPHeaderFieldsKey": ["User-Agent": YouTube.visionUA]])
                    seconds = s.seconds
                }
                let sound = await SoundTap.mix(for: asset)
                if Task.isCancelled { return }
                let item = AVPlayerItem(asset: asset)
                item.audioMix = sound
                // iOS can read these files as twice their length, so the real one is set by hand
                if seconds > 0 {
                    length = seconds
                    item.forwardPlaybackEndTime = CMTime(seconds: seconds, preferredTimescale: 600)
                }
                start(item, t)
            } catch {
                if !Task.isCancelled {
                    job = nil
                    failed(error.localizedDescription)
                }
            }
        }
    }

    private func start(_ item: AVPlayerItem, _ t: Track) {
        job = nil
        itemWatch = item.publisher(for: \.status).receive(on: RunLoop.main).sink { [weak self, weak item] s in
            guard let self, let item, item === self.av.currentItem else { return }
            if s == .failed { self.failed(item.error?.localizedDescription ?? "Couldn't play this song") }
            if s == .readyToPlay {
                self.skipped = 0
                self.prefetch()
            }
        }
        av.replaceCurrentItem(with: item)
        if wanted {
            try? AVAudioSession.sharedInstance().setActive(true)
            av.play()
        } else {
            loading = false
        }
        Library.shared.heard(t)
        showOnLockScreen()
    }

    /// One more try with a new address, then on to the next song.
    private func failed(_ why: String) {
        if !retried, let t = current, Library.shared.local(t) == nil {
            retried = true
            Task {
                await YouTube.shared.refused()
                if current?.id == t.id { load(retry: true) }
            }
            return
        }
        loading = false
        error = why
        skipped += 1
        if skipped < 4, wanted, index + 1 < queue.count { advance() }
    }

    private func finished() {
        if sleep == .endOfSong {
            cancelSleep()
            pause()
            seek(to: 0)
        } else if repeats == .one {
            seek(to: 0)
            av.play()
        } else if index + 1 >= queue.count && repeats == .off {
            wanted = false
            seek(to: 0)
            av.pause()
        } else {
            followOn = true
            advance()
        }
    }

    /// Looks the next song up early, so it starts without a wait.
    private func prefetch() {
        guard let t = queue[safe: index + 1], Library.shared.local(t) == nil else { return }
        Task { _ = try? await YouTube.shared.stream(for: t) }
    }

    // MARK: lock screen

    private func lockScreenButtons() {
        let c = MPRemoteCommandCenter.shared()
        func on(_ command: MPRemoteCommand, _ act: @escaping @MainActor () -> Void) {
            command.addTarget { _ in
                Task { @MainActor in act() }
                return .success
            }
        }
        on(c.playCommand) { self.resume() }
        on(c.pauseCommand) { self.pause() }
        on(c.togglePlayPauseCommand) { self.toggle() }
        on(c.nextTrackCommand) { self.next() }
        on(c.previousTrackCommand) { self.previous() }
        c.changePlaybackPositionCommand.addTarget { e in
            guard let e = e as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            let to = e.positionTime
            Task { @MainActor in self.seek(to: to) }
            return .success
        }
    }

    private func showOnLockScreen() {
        guard let t = current else { return }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: t.title, MPMediaItemPropertyArtist: lockLine ?? t.artist, MPMediaItemPropertyAlbumTitle: lockLine == nil ? t.album : t.artist,
            MPMediaItemPropertyPlaybackDuration: length, MPNowPlayingInfoPropertyElapsedPlaybackTime: clock.position,
            MPNowPlayingInfoPropertyPlaybackRate: playing ? 1.0 : 0.0,
        ]
        if let img = Images.shared.ready(t.cover) { info[MPMediaItemPropertyArtwork] = art(img) }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        if info[MPMediaItemPropertyArtwork] == nil, !t.cover.isEmpty {
            Task {
                guard await Images.shared.load(t.cover) != nil, current?.id == t.id else { return }
                showOnLockScreen()
            }
        }
    }

    /// Not on the main actor: iOS asks for the picture from its own thread.
    nonisolated private func art(_ img: UIImage) -> MPMediaItemArtwork { MPMediaItemArtwork(boundsSize: img.size) { _ in img } }
}
