import UniformTypeIdentifiers
import SwiftUI

/// The full player: the song, its lyrics, or the queue.
struct PlayerView: View {
    @EnvironmentObject private var player: Player
    @EnvironmentObject private var library: Library
    @EnvironmentObject private var nav: Nav
    @EnvironmentObject private var mood: Mood
    @EnvironmentObject private var sound: SoundStore
    @State private var mixing = false

    var body: some View {
        ZStack {
            Wash()
            VStack(spacing: 0) {
                top
                if let t = player.current {
                    switch nav.playerPage {
                    case .player: song(t)
                    case .lyrics: LyricsView(track: t)
                    case .queue: queue
                    }
                    SeekBar().padding(.top, 8)
                    controls
                    pages
                }
            }
            .padding(.horizontal, 24).padding(.bottom, 8)
        }
        .gesture(DragGesture(minimumDistance: 40).onEnded { d in
            if nav.playerPage == .player, d.translation.height > 110, abs(d.translation.width) < 90 { nav.showPlayer = false }
        })
        .sheet(isPresented: $mixing) { MixView().presentationDetents([.height(400)]).presentationDragIndicator(.visible) }
        .onChange(of: player.current == nil) { gone in if gone { nav.showPlayer = false } }
    }

    private var top: some View {
        HStack(spacing: 14) {
            if nav.playerPage != .player, let t = player.current {
                Cover(address: t.thumb).frame(width: 50, height: 50).clipShape(RoundedRectangle(cornerRadius: 6))
                VStack(alignment: .leading, spacing: 2) {
                    Text(t.title).font(.display(18)).foregroundStyle(Ink.text).lineLimit(1)
                    ArtistName(track: t, size: 12)
                }
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    Text("PLAYING FROM").font(.text(10, .medium)).kerning(2).foregroundStyle(Ink.sub)
                    Text(player.source?.title ?? "ZYRUNE").font(.text(14, .semibold)).foregroundStyle(Ink.text).lineLimit(1)
                }
            }
            Spacer()
            Button { nav.showPlayer = false } label: { Image(systemName: "chevron.down").font(.system(size: 20, weight: .medium)).foregroundStyle(Ink.text).frame(width: 44, height: 44) }
                .accessibilityLabel("Close player")
        }
        .frame(height: 60)
    }

    private func song(_ t: Track) -> some View {
        VStack(spacing: 0) {
            Spacer(minLength: 12)
            art(t).shadow(color: Theme.now.effect == .sunset ? Theme.now.accent.opacity(0.6) : mood.colors[0].opacity(Theme.now.light ? 0.3 : 0.55), radius: 40, y: 18)
                .scaleEffect(player.playing ? 1 : 0.93).animation(.spring(response: 0.5, dampingFraction: 0.75), value: player.playing)
            Spacer(minLength: 12)
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(t.title).font(.display(27)).foregroundStyle(Ink.text).lineLimit(2).minimumScaleFactor(0.8)
                    if let e = player.error { Text(e).font(.text(14)).foregroundStyle(.red).lineLimit(3) } else { ArtistName(track: t, size: 16) }
                }
                Spacer()
                Button { library.toggleLike(t) } label: {
                    Image(systemName: library.isLiked(t) ? "heart.fill" : "heart").font(.system(size: 24)).foregroundStyle(library.isLiked(t) ? mood.accent : Ink.text).frame(width: 44, height: 44)
                }
                .accessibilityLabel(library.isLiked(t) ? "Saved" : "Save")
                Menu { SongMenu(track: t) } label: { Image(systemName: "ellipsis").font(.system(size: 20)).foregroundStyle(Ink.text).frame(width: 40, height: 44) }.accessibilityLabel("More options")
            }
        }
    }

    @ViewBuilder private func art(_ t: Track) -> some View {
        if Theme.now.record {
            Record(address: t.cover, playing: player.playing).aspectRatio(1, contentMode: .fit)
        } else {
            Color.clear.aspectRatio(1, contentMode: .fit).overlay(Cover(address: t.cover)).clipShape(RoundedRectangle(cornerRadius: Ink.corner(12), style: .continuous))
        }
    }

    private var queue: some View {
        List {
            if let t = player.current {
                HStack {
                    Text("Queue").font(.display(28)).foregroundStyle(Ink.text)
                    Spacer()
                    Button { nav.naming = .create([t] + player.upNext) } label: {
                        Label("Save as playlist", systemImage: "text.badge.plus").font(.text(13, .semibold)).foregroundStyle(Ink.text)
                            .padding(.horizontal, 12).frame(height: 32).background(Ink.text.opacity(0.1), in: Capsule())
                    }
                    .buttonStyle(Press())
                }
                .listRowBackground(Color.clear).listRowSeparator(.hidden)
            }
            if let r = player.removed {
                HStack {
                    Text("Removed \(r.track.title)").font(.text(13)).foregroundStyle(Ink.text).lineLimit(1)
                    Spacer()
                    Button("Undo") { player.putBack() }.font(.text(14, .bold)).foregroundStyle(mood.accent)
                }
                .padding(.horizontal, 12).padding(.vertical, 8).background(Ink.text.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
                .listRowBackground(Color.clear).listRowSeparator(.hidden)
            }
            ForEach(Array(player.queue.enumerated()).filter { $0.offset > player.index }, id: \.offset) { i, t in
                HStack(spacing: 12) {
                    Cover(address: t.thumb).frame(width: 44, height: 44).clipShape(RoundedRectangle(cornerRadius: 5))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(t.title).font(.text(15, .medium)).foregroundStyle(Ink.text).lineLimit(1)
                        Text(t.artist).font(.text(12)).foregroundStyle(Ink.sub).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle()).onTapGesture { player.jump(to: i) }
                .listRowBackground(Color.clear).listRowSeparator(.hidden).listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0))
                .swipeActions(edge: .trailing) { Button(role: .destructive) { player.removeFromQueue(i) } label: { Label("Remove", systemImage: "minus.circle") } }
                .swipeActions(edge: .leading) { Button { player.moveNext(i) } label: { Label("Play next", systemImage: "text.line.first.and.arrowtriangle.forward") }.tint(mood.accent) }
            }
            if player.upNext.isEmpty { Text("Nothing up next.").foregroundStyle(Ink.sub).listRowBackground(Color.clear) }
        }
        .listStyle(.plain).scrollContentBackground(.hidden)
    }

    private var controls: some View {
        HStack {
            tool("shuffle", player.shuffled ? "Shuffle on" : "Shuffle off", lit: player.shuffled) { player.toggleShuffle() }
            Spacer()
            big("backward.end", "Previous") { player.previous() }
            Spacer()
            Button { player.toggle() } label: { PlayDisc(playing: player.playing, loading: player.loading, size: 74, glass: true) }.buttonStyle(Press())
            Spacer()
            big("forward.end", "Next") { player.next() }
            Spacer()
            tool(player.repeats == .one ? "repeat.1" : "repeat", "Repeat", lit: player.repeats != .off) { player.cycleRepeat() }
        }
        .padding(.top, 6)
    }

    /// The player's pages and tools, in a plain row. The open page is bright with a dot under it; Mix and Sleep glow while on.
    private var pages: some View {
        HStack(spacing: 0) {
            page(.player, "Song", "music.note")
            page(.lyrics, "Lyrics", "text.alignleft")
            page(.queue, "Queue", "music.note.list")
            Button { mixing = true } label: { slot("Mix", "waveform", open: false, lit: sound.mixing) }
                .buttonStyle(Press())
            Menu { SleepChoices() } label: { slot("Sleep", player.sleep == nil ? "moon.stars" : "moon.stars.fill", open: false, lit: player.sleep != nil) }
        }
        .padding(.top, 12)
    }

    private func page(_ p: Nav.Sheet, _ label: String, _ symbol: String) -> some View {
        Button { withAnimation(.easeInOut(duration: 0.25)) { nav.playerPage = p } } label: {
            slot(label, symbol, open: nav.playerPage == p, lit: false)
        }
        .buttonStyle(Press())
    }

    private func slot(_ label: String, _ symbol: String, open: Bool, lit: Bool) -> some View {
        let color: Color = lit ? mood.accent : open ? Ink.text : Ink.sub
        let dot: Color = lit ? mood.accent : Ink.text
        return VStack(spacing: 5) {
            Image(systemName: symbol).font(.system(size: 18, weight: open || lit ? .regular : .light)).frame(height: 22)
            Text(label).font(.text(11, open || lit ? .semibold : .medium))
            Circle().fill(dot).frame(width: 4, height: 4).opacity(open || lit ? 1 : 0)
        }
        .foregroundStyle(color)
        .frame(maxWidth: .infinity).frame(height: 56)
        .contentShape(Rectangle())
    }

    private func tool(_ symbol: String, _ label: String, lit: Bool, _ act: @escaping () -> Void) -> some View {
        Button(action: act) { Image(systemName: symbol).font(.system(size: 19, weight: .light)).foregroundStyle(lit ? mood.accent : Ink.sub).frame(width: 44, height: 44) }
            .buttonStyle(Press()).accessibilityLabel(label)
    }

    private func big(_ symbol: String, _ label: String, _ act: @escaping () -> Void) -> some View {
        Button(action: act) { Image(systemName: symbol).font(.system(size: 26, weight: .light)).foregroundStyle(Ink.text).frame(width: 54, height: 54) }
            .buttonStyle(Press()).accessibilityLabel(label)
    }
}

/// Singing against music, heard at once on the song that's playing.
struct MixView: View {
    @EnvironmentObject private var sound: SoundStore
    @EnvironmentObject private var mood: Mood

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Mix").font(.display(26)).foregroundStyle(Ink.text)
            HStack(spacing: 8) {
                choice("Full song", 1, 1)
                choice("Music only", 0, 1)
                choice("Vocals only", 1, 0)
            }
            level("Vocals", $sound.voiceLevel)
            level("Music and beat", $sound.musicLevel)
            Text("Some songs separate better than others. Echoes and backing singers can stay behind.").font(.text(12)).foregroundStyle(Ink.sub)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 24).padding(.top, 28)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.now.sky[1].ignoresSafeArea())
        .font(.text(17)).fontDesign(Theme.now.body.whole)
        .preferredColorScheme(Theme.now.light ? .light : .dark)
    }

    private func choice(_ name: String, _ voice: Float, _ music: Float) -> some View {
        let on: Bool = sound.voiceLevel == voice && sound.musicLevel == music
        return Button {
            sound.voiceLevel = voice
            sound.musicLevel = music
        } label: {
            Text(name).font(.text(14, .medium)).foregroundStyle(on ? mood.accent : Ink.text).lineLimit(1).minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity).frame(height: 46)
                .background(Ink.text.opacity(on ? 0.14 : 0.06), in: RoundedRectangle(cornerRadius: Ink.corner(14)))
        }
        .buttonStyle(Press())
    }

    private func level(_ name: String, _ value: Binding<Float>) -> some View {
        VStack(spacing: 4) {
            HStack {
                Text(name).font(.text(14, .medium)).foregroundStyle(Ink.text)
                Spacer()
                Text("\(Int(value.wrappedValue * 100))%").font(.text(13).monospacedDigit()).foregroundStyle(Ink.sub)
            }
            Slider(value: value, in: 0...1).tint(mood.accent).accessibilityLabel(name)
        }
    }
}

/// One slim bar that thickens under the finger.
struct SeekBar: View {
    @EnvironmentObject private var player: Player
    @EnvironmentObject private var clock: Clock
    @EnvironmentObject private var mood: Mood
    @State private var drag: Double?

    var body: some View {
        let part = drag ?? (player.length > 0 ? min(1, clock.position / player.length) : 0)
        VStack(spacing: 2) {
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(Ink.text.opacity(0.16))
                    Capsule().fill(LinearGradient(colors: [mood.accent, Ink.text], startPoint: .leading, endPoint: .trailing)).frame(width: max(6, g.size.width * part))
                }
                .frame(height: drag == nil ? 5 : 10).frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { drag = min(1, max(0, $0.location.x / max(1, g.size.width))) }
                    .onEnded { _ in
                        if let d = drag { player.seek(to: d * player.length) }
                        drag = nil
                    })
            }
            .frame(height: 30).animation(.easeOut(duration: 0.15), value: drag == nil)
            HStack {
                Text(clockText(part * player.length))
                Spacer()
                Text(clockText(player.length))
            }
            .font(.text(11).monospacedDigit()).foregroundStyle(Ink.sub)
        }
        .accessibilityElement(children: .ignore).accessibilityLabel("Position").accessibilityValue(clockText(part * player.length))
        .accessibilityAdjustableAction { player.seek(to: min(player.length, max(0, clock.position + ($0 == .increment ? 15 : -15)))) }
    }
}

/// Big lines that follow the song. Lyrics without times show the same way, but stand still.
struct LyricsView: View {
    let track: Track
    @EnvironmentObject private var player: Player
    @EnvironmentObject private var clock: Clock
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var lyrics: Lyrics?
    @State private var loaded = false
    @State private var browsing = false
    @State private var rest: Task<Void, Never>?
    @State private var extra: Lyrics.Extra?
    @State private var editing = false
    @State private var importing = false
    @State private var round = 0
    @AppStorage("translate") private var translate = false
    @AppStorage("romanize") private var romanize = false

    var body: some View {
        Group {
            if !loaded { ProgressView().tint(Ink.text) }
            else if let l = lyrics {
                if l.instrumental { note("This song is instrumental.") }
                else if !l.lines.isEmpty { timed(l.lines) }
                else if !l.plain.isEmpty { untimed(l.plain) }
                else { note("No lyrics for this song.") }
            } else { note("Lyrics need an internet connection.") }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.06), .init(color: .black, location: 0.88), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom))
        .overlay(alignment: .topTrailing) { if loaded { tools } }
        .overlay(alignment: .bottomLeading) {
            if let l = lyrics, !l.empty { Text(l.isOwn ? "Your own lyrics" : "Lyrics from \(l.source)").font(.text(10)).foregroundStyle(Ink.sub) }
        }
        .task(id: "\(track.id)|\(round)") {
            loaded = false
            lyrics = await Lyrics.load(track)
            if !Task.isCancelled { loaded = true }
        }
        .task(id: "\(track.id)|\(round)|\(translate || romanize)|\(loaded)") {
            extra = nil
            guard translate || romanize, loaded, let l = lyrics, !l.empty, !l.instrumental else { return }
            extra = await Lyrics.extra(track, l)
        }
        .sheet(isPresented: $editing) { LyricsEditor(track: track, start: lyrics?.text ?? "") { round += 1 } }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.plainText, .data]) { r in
            guard case .success(let url) = r else { return }
            let ok = url.startAccessingSecurityScopedResource()
            defer { if ok { url.stopAccessingSecurityScopedResource() } }
            if let s = try? String(contentsOf: url, encoding: .utf8), !s.isEmpty {
                Lyrics.saveOwn(track, s)
                Library.shared.notice = "Lyrics added to \(track.title)"
                round += 1
            } else { Library.shared.notice = "Couldn't read that file" }
        }
    }

    private var tools: some View {
        Menu {
            if let l = lyrics, !l.empty, !l.instrumental {
                Button { translate.toggle() } label: { Label(translate ? "Hide translation" : "Translate", systemImage: "character.bubble") }
                Button { romanize.toggle() } label: { Label(romanize ? "Hide romanization" : "Romanize", systemImage: "textformat.abc") }
            }
            Button { editing = true } label: { Label(lyrics?.empty ?? true ? "Write lyrics" : "Edit lyrics", systemImage: "pencil") }
            Button { importing = true } label: { Label("Import .lrc file", systemImage: "doc.badge.plus") }
            if lyrics?.isOwn == true {
                Button { Lyrics.saveOwn(track, ""); round += 1 } label: { Label("Use the lyrics found online", systemImage: "arrow.uturn.backward") }
            }
        } label: {
            Image(systemName: "ellipsis").font(.system(size: 18)).foregroundStyle(Ink.text).frame(width: 40, height: 40).background(Ink.text.opacity(0.1), in: Circle())
        }
        .accessibilityLabel("Lyrics options")
    }

    /// The translation and/or romanization under line `i`, when switched on.
    private func sub(_ i: Int) -> String? {
        guard let e = extra else { return nil }
        let parts = [romanize ? e.roman[safe: i] ?? nil : nil, translate ? e.translated[safe: i] ?? nil : nil].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: "\n")
    }

    /// Always plain letters, also in the themes whose titles have serifs.
    private func words(_ size: CGFloat, _ weight: Font.Weight = .bold) -> Font {
        let titles = Theme.now.titles
        return .face(size, weight, titles == .serif ? .modern : titles)
    }

    private func note(_ s: String) -> some View { Text(s).font(words(22)).foregroundStyle(Ink.sub).multilineTextAlignment(.center) }

    private func untimed(_ lines: [String]) -> some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 20) {
                ForEach(Array(lines.enumerated()), id: \.offset) { i, s in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(s).font(words(28, .semibold)).foregroundStyle(Ink.text)
                        if let x = sub(i) { Text(x).font(words(17, .medium)).foregroundStyle(Ink.text.opacity(0.7)) }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 30)
        }
    }

    private func timed(_ lines: [Lyrics.Line]) -> some View {
        let now = lines.lastIndex { $0.at <= clock.position + 0.3 } ?? -1
        return ScrollViewReader { scroll in
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 20) {
                    ForEach(lines) { l in
                        line(l, now: now).id(l.id)
                            .onTapGesture {
                                browsing = false
                                player.seek(to: l.at)
                            }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 70).padding(.bottom, 320)
            }
            .simultaneousGesture(DragGesture().onChanged { _ in
                browsing = true
                rest?.cancel()
            }.onEnded { _ in
                rest = Task {
                    try? await Task.sleep(nanoseconds: 3_000_000_000)
                    if !Task.isCancelled { browsing = false }
                }
            })
            .onAppear { if now >= 0 { scroll.scrollTo(now, anchor: UnitPoint(x: 0, y: 0.2)) } }
            .onChange(of: now) { n in follow(scroll, n) }
            .onChange(of: browsing) { b in if !b { follow(scroll, now) } }
        }
    }

    private func follow(_ scroll: ScrollViewProxy, _ n: Int) {
        guard n >= 0, !browsing else { return }
        withAnimation(still ? nil : .spring(response: 0.6, dampingFraction: 0.9)) { scroll.scrollTo(n, anchor: UnitPoint(x: 0, y: 0.2)) }
    }

    /// The whole line lights up as it's sung, and the others soften with distance.
    private func line(_ l: Lyrics.Line, now: Int) -> some View {
        let on = l.id == now
        let far = Double(min(5, abs(l.id - max(0, now))))
        let light: Double = on ? 1 : browsing ? 0.6 : 0.46 - far * 0.045
        let soft: Double = on || browsing || still ? 0 : min(3, far * 0.65)
        return VStack(alignment: .leading, spacing: 4) {
            if on, !l.words.isEmpty {
                // word by word: the words already sung are bright, the rest wait dimmed
                l.words.enumerated().reduce(Text("")) { acc, w in
                    let sung = w.element.at <= clock.position + 0.12
                    return acc + Text((w.offset > 0 ? " " : "") + w.element.text).foregroundColor(sung ? Ink.text : Ink.text.opacity(0.35))
                }
                .font(words(28))
            } else {
                Text(l.text.isEmpty ? "♪" : l.text).font(words(28)).foregroundStyle(Ink.text)
            }
            if let x = sub(l.id) { Text(x).font(words(17, .medium)).foregroundStyle(Ink.text.opacity(0.75)) }
        }
            .opacity(light)
            .blur(radius: soft)
            .scaleEffect(on ? 1 : 0.97, anchor: .leading)
            .animation(still ? nil : .easeInOut(duration: 0.4), value: now)
            .contentShape(Rectangle())
    }
}

/// Write or fix a song's lyrics. [mm:ss.xx] at the start of a line times it; Stamp times the next line now.
struct LyricsEditor: View {
    let track: Track
    let start: String
    let saved: () -> Void
    @EnvironmentObject private var player: Player
    @EnvironmentObject private var clock: Clock
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 10) {
                Text("Start a line with [01:23.45] to time it. While the song plays, Stamp times the next line.").font(.text(13)).foregroundStyle(Ink.sub)
                TextEditor(text: $text).font(.system(size: 15, design: .monospaced)).scrollContentBackground(.hidden)
                    .padding(8).background(Ink.text.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
                if player.current?.id == track.id {
                    Button {
                        var lines = text.components(separatedBy: "\n")
                        if let i = lines.firstIndex(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty && !$0.trimmingCharacters(in: .whitespaces).hasPrefix("[") }) {
                            lines[i] = "[\(Lyrics.stamp(clock.position))]" + lines[i].trimmingCharacters(in: .whitespaces)
                            text = lines.joined(separator: "\n")
                        }
                    } label: { Label("Stamp", systemImage: "timer") }
                }
            }
            .padding(20)
            .navigationTitle(track.title).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        Lyrics.saveOwn(track, text)
                        Library.shared.notice = text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Back to the lyrics found online" : "Lyrics saved"
                        saved()
                        dismiss()
                    }
                }
            }
        }
        .onAppear { text = start }
    }
}
