import SwiftUI

/// Whether to use the desktop layout: an iPad held sideways (or a big window), as Android tablets and ZYRUNE for PC do.
func deskWide(_ size: CGSize) -> Bool {
    UIDevice.current.userInterfaceIdiom == .pad && size.width > size.height && size.width >= 900
}

/// ZYRUNE for PC's layout on an iPad turned sideways: a top bar with the tabs, the song and its controls on the
/// left, and the pages in a rounded card on the right.
struct DeskLayout<Pages: View>: View {
    let pages: Pages
    @EnvironmentObject private var library: Library

    var body: some View {
        GeometryReader { g in
            VStack(spacing: 14) {
                DeskBar()
                HStack(spacing: 24) {
                    DeskSide().frame(width: min(420, g.size.width * 0.34))
                    pages
                        .background(Ink.text.opacity(0.04))
                        .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous).stroke(Ink.text.opacity(0.08), lineWidth: 1))
                }
            }
            .padding(.horizontal, 28).padding(.bottom, 18)
            .overlay(alignment: .topTrailing) {
                if let n = library.notice {
                    Text(n).font(.text(14, .semibold)).foregroundStyle(Ink.solid).lineLimit(2)
                        .padding(14).frame(maxWidth: 380, alignment: .leading)
                        .background(Ink.text, in: RoundedRectangle(cornerRadius: 12))
                        .padding(.top, 70).padding(.trailing, 28)
                        .transition(.move(edge: .top).combined(with: .opacity))
                        .task(id: n) {
                            try? await Task.sleep(nanoseconds: 2_400_000_000)
                            if !Task.isCancelled { library.notice = nil }
                        }
                }
            }
            .animation(.easeOut(duration: 0.25), value: library.notice)
        }
    }
}

/// The top bar: the name, the tabs as pills, then search and settings.
private struct DeskBar: View {
    @EnvironmentObject private var nav: Nav
    @EnvironmentObject private var mood: Mood

    var body: some View {
        HStack(spacing: 10) {
            Text("ZYRUNE").font(.display(18)).tracking(6).foregroundStyle(Ink.text).padding(.trailing, 18)
            ForEach(Tab.allCases, id: \.self) { t in
                Button { nav.select(t) } label: {
                    HStack(spacing: 8) {
                        Image(systemName: t.symbol).font(.system(size: 15))
                        Text(t.rawValue).font(.text(15, .semibold))
                    }
                    .foregroundStyle(nav.tab == t ? Ink.solid : Ink.text)
                    .padding(.horizontal, 18).frame(height: 40)
                    .background(nav.tab == t ? AnyShapeStyle(Ink.text) : AnyShapeStyle(Ink.text.opacity(0.08)), in: Capsule())
                }
                .buttonStyle(Press())
            }
            Spacer()
            Button { nav.push(Screen.search) } label: {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                    Text("Search").font(.text(15))
                }
                .foregroundStyle(Ink.sub).padding(.horizontal, 18).frame(width: 260, height: 40, alignment: .leading)
                .background(Ink.text.opacity(0.08), in: Capsule())
            }
            .buttonStyle(Press())
            Button { nav.push(Screen.settings) } label: {
                Image(systemName: "gearshape").font(.system(size: 18)).foregroundStyle(Ink.text).frame(width: 44, height: 40)
            }
            .buttonStyle(Press()).accessibilityLabel("Settings")
        }
        .padding(.top, 8)
    }
}

/// The left side, as on the PC: the cover (tap to pause or play), the song with ♥, the seek bar, the controls,
/// and buttons for the lyrics, the queue and the full player.
private struct DeskSide: View {
    @EnvironmentObject private var nav: Nav
    @EnvironmentObject private var player: Player
    @EnvironmentObject private var library: Library
    @EnvironmentObject private var mood: Mood

    var body: some View {
        VStack(spacing: 16) {
            if let t = player.current {
                Spacer(minLength: 0)
                Color.clear.aspectRatio(1, contentMode: .fit)
                    .overlay(Cover(address: t.cover))
                    .clipShape(RoundedRectangle(cornerRadius: Ink.corner(16), style: .continuous))
                    .overlay {
                        Image(systemName: player.playing ? "pause.fill" : "play.fill").font(.system(size: 30)).foregroundStyle(.white)
                            .frame(width: 78, height: 78).background(.black.opacity(0.42), in: Circle())
                            .overlay(Circle().stroke(.white.opacity(0.18), lineWidth: 1))
                    }
                    .shadow(color: mood.colors[0].opacity(Theme.now.light ? 0.3 : 0.5), radius: 34, y: 16)
                    .contentShape(Rectangle())
                    .onTapGesture { player.toggle() }
                    .accessibilityLabel(player.playing ? "Pause" : "Play").accessibilityAddTraits(.isButton)
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(t.title).font(.display(24)).foregroundStyle(Ink.text).lineLimit(2).minimumScaleFactor(0.8)
                        if let e = player.error { Text(e).font(.text(13)).foregroundStyle(.red).lineLimit(2) } else { ArtistName(track: t, size: 15) }
                    }
                    Spacer()
                    round(library.isLiked(t) ? "heart.fill" : "heart", library.isLiked(t) ? "Saved" : "Save", lit: library.isLiked(t)) { library.toggleLike(t) }
                    Menu { SongMenu(track: t) } label: {
                        Image(systemName: "ellipsis").font(.system(size: 17)).foregroundStyle(Ink.text).frame(width: 42, height: 42).background(Ink.text.opacity(0.1), in: Circle())
                    }
                    .accessibilityLabel("More options")
                }
                SeekBar()
                HStack {
                    tool("shuffle", "Shuffle", lit: player.shuffled) { player.toggleShuffle() }
                    Spacer()
                    tool("backward.end.fill", "Previous", big: true) { player.previous() }
                    Spacer()
                    Button { player.toggle() } label: { PlayDisc(playing: player.playing, loading: player.loading, size: 66, glass: true) }.buttonStyle(Press())
                    Spacer()
                    tool("forward.end.fill", "Next", big: true) { player.next() }
                    Spacer()
                    tool(player.repeats == .one ? "repeat.1" : "repeat", "Repeat", lit: player.repeats != .off) { player.cycleRepeat() }
                }
                HStack {
                    tool("text.alignleft", "Lyrics") { nav.openPlayer(.lyrics) }
                    Spacer()
                    tool("music.note.list", "Queue") { nav.openPlayer(.queue) }
                    Spacer()
                    Menu { SleepChoices() } label: {
                        Image(systemName: player.sleep == nil ? "moon.stars" : "moon.stars.fill").font(.system(size: 20))
                            .foregroundStyle(player.sleep == nil ? Ink.text : mood.accent).frame(width: 46, height: 46)
                    }
                    .accessibilityLabel("Sleep timer")
                    Spacer()
                    tool("arrow.up.left.and.arrow.down.right", "Full player") { nav.openPlayer() }
                }
                Spacer(minLength: 0)
            } else {
                Spacer()
                Image(systemName: "music.note").font(.system(size: 54)).foregroundStyle(Ink.sub)
                Text("Pick something to play").font(.display(22)).foregroundStyle(Ink.text)
                Text("Songs you play show up here, with their controls.").font(.text(14)).foregroundStyle(Ink.sub).multilineTextAlignment(.center)
                Spacer()
            }
        }
    }

    private func round(_ symbol: String, _ label: String, lit: Bool, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            Image(systemName: symbol).font(.system(size: 18)).foregroundStyle(lit ? mood.accent : Ink.text)
                .frame(width: 42, height: 42).background(Ink.text.opacity(0.1), in: Circle())
        }
        .buttonStyle(Press()).accessibilityLabel(label)
    }

    private func tool(_ symbol: String, _ label: String, lit: Bool = false, big: Bool = false, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            Image(systemName: symbol).font(.system(size: big ? 26 : 20)).foregroundStyle(lit ? mood.accent : Ink.text).frame(width: 46, height: 46)
        }
        .buttonStyle(Press()).accessibilityLabel(label)
    }
}
