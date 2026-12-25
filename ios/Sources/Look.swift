import SwiftUI
import UIKit

// MARK: pictures

/// Covers and artist photos, kept in memory; URLSession keeps its own copies on disk.
final class Images {
    static let shared = Images()
    private let memory = NSCache<NSString, UIImage>()

    private init() {
        memory.countLimit = 250
        URLCache.shared = URLCache(memoryCapacity: 20_000_000, diskCapacity: 250_000_000)
    }

    func ready(_ address: String) -> UIImage? { memory.object(forKey: address as NSString) }

    func load(_ address: String) async -> UIImage? {
        if let i = ready(address) { return i }
        guard let url = URL(string: address) else { return nil }
        if url.isFileURL {
            guard url.path.hasPrefix(UserPlaylist.covers.path), let i = UIImage(contentsOfFile: url.path) else { return nil }
            memory.setObject(i, forKey: address as NSString)
            return i
        }
        guard url.scheme == "https" else { return nil }
        let r = URLRequest(url: url, cachePolicy: .returnCacheDataElseLoad, timeoutInterval: 20)
        guard let (d, _) = try? await URLSession.shared.data(for: r), let i = UIImage(data: d) else { return nil }
        memory.setObject(i, forKey: address as NSString)
        return i
    }
}

struct Cover: View {
    let address: String
    var icon = "music.note"
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            Ink.text.opacity(0.07)
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                Image(systemName: icon).font(.system(size: 18)).foregroundStyle(Ink.sub.opacity(0.6))
            }
        }
        .task(id: address) {
            image = Images.shared.ready(address)
            if image == nil { image = await Images.shared.load(address) }
        }
    }
}

// MARK: colours

/// The colours of the theme in use.
enum Ink {
    static var text: Color { Theme.now.text }
    static var sub: Color { Theme.now.sub }
    static var solid: Color { Theme.now.solid }
    static var faint: Color { Theme.now.text.opacity(0.09) }

    /// The play button: pearl where the song sets the colours, the accent elsewhere.
    static var pearl: Bool { Theme.now.songColors && !Theme.now.light }

    static func corner(_ r: CGFloat) -> CGFloat { Theme.now.square ? 0 : r }
}

/// The song's own colours, which the whole app takes its light from.
@MainActor
final class Mood: ObservableObject {
    static let shared = Mood()
    static let calm: [UIColor] = [UIColor(red: 0.29, green: 0.27, blue: 0.5, alpha: 1), UIColor(red: 0.12, green: 0.24, blue: 0.5, alpha: 1), UIColor(red: 0.24, green: 0.45, blue: 0.8, alpha: 1)]
    @Published private(set) var colors: [Color] = Mood.calm.map { Color(uiColor: $0) }
    @Published private(set) var art: UIImage?
    /// How bright the cover is, 0 to 1: bright ones need more shade behind text.
    @Published private(set) var artLight = 0.0
    @Published private var found: UIColor?

    /// The highlight colour: the cover's, in themes that follow it, or the theme's own.
    var accent: Color {
        guard Theme.now.songColors, let found else { return Theme.now.accent }
        return Color(uiColor: Theme.now.light ? Mood.deep(found) : Mood.bright(found))
    }

    private var shown = ""

    func follow(_ t: Track?) async {
        guard let t, !t.cover.isEmpty, t.cover != shown else { return }
        guard let img = await Images.shared.load(t.cover), !Task.isCancelled else { return }
        shown = t.cover
        let hues = Mood.palette(img)
        let base = hues.first ?? Mood.calm[0]
        let all = [base, hues[safe: 1] ?? Mood.mix(base, Mood.calm[1]), hues[safe: 2] ?? Mood.mix(base, .lightGray)]
        withAnimation(.easeInOut(duration: 1)) {
            colors = all.map { Color(uiColor: $0) }
            found = base
            art = img
            artLight = Mood.light(img)
        }
    }

    private static func mix(_ a: UIColor, _ b: UIColor) -> UIColor {
        var r1: CGFloat = 0, g1: CGFloat = 0, b1: CGFloat = 0, r2: CGFloat = 0, g2: CGFloat = 0, b2: CGFloat = 0
        a.getRed(&r1, green: &g1, blue: &b1, alpha: nil)
        b.getRed(&r2, green: &g2, blue: &b2, alpha: nil)
        return UIColor(red: (r1 + r2) / 2, green: (g1 + g2) / 2, blue: (b1 + b2) / 2, alpha: 1)
    }

    /// Light enough to read on the dark wash.
    private static func bright(_ c: UIColor) -> UIColor {
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        c.getHue(&h, saturation: &s, brightness: &b, alpha: &a)
        return UIColor(hue: h, saturation: min(s, 0.62), brightness: max(b, 0.95), alpha: 1)
    }

    private static func light(_ img: UIImage) -> Double {
        let n = 8
        var px = [UInt8](repeating: 0, count: n * n * 4)
        guard let cg = img.cgImage else { return 0.5 }
        px.withUnsafeMutableBytes { buf in
            let ctx = CGContext(data: buf.baseAddress, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            ctx?.interpolationQuality = .medium
            ctx?.draw(cg, in: CGRect(x: 0, y: 0, width: n, height: n))
        }
        var each: [Double] = []
        for i in 0..<(n * n) {
            let r = Double(px[i * 4]), g = Double(px[i * 4 + 1]), b = Double(px[i * 4 + 2])
            let sum: Double = 0.2126 * r + 0.7152 * g + 0.0722 * b
            each.append(sum / 255)
        }
        each.sort()
        return each[n * n * 3 / 4] // the brighter part, since text can land on it
    }

    /// Dark enough to read on a light theme.
    private static func deep(_ c: UIColor) -> UIColor {
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        c.getHue(&h, saturation: &s, brightness: &b, alpha: &a)
        return UIColor(hue: h, saturation: max(s, 0.6), brightness: min(b, 0.55), alpha: 1)
    }

    /// The cover's strongest hues, most present first.
    private static func palette(_ img: UIImage) -> [UIColor] {
        let n = 24
        var px = [UInt8](repeating: 0, count: n * n * 4)
        guard let cg = img.cgImage else { return [] }
        let drawn = px.withUnsafeMutableBytes { buf -> Bool in
            guard let ctx = CGContext(data: buf.baseAddress, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.interpolationQuality = .medium
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: n, height: n))
            return true
        }
        guard drawn else { return [] }
        var weight = [Double](repeating: 0, count: 12), sum = [[Double]](repeating: [0, 0, 0], count: 12)
        var grey: [Double] = [0, 0, 0], greys = 0.0
        for i in 0..<(n * n) {
            let r = Double(px[i * 4]) / 255, g = Double(px[i * 4 + 1]) / 255, b = Double(px[i * 4 + 2]) / 255
            let hi = max(r, g, b), lo = min(r, g, b), d = hi - lo
            let s = hi == 0 ? 0 : d / hi
            if s < 0.18 || hi < 0.12 {
                greys += 1
                grey[0] += r; grey[1] += g; grey[2] += b
                continue
            }
            var h = hi == r ? (g - b) / d : hi == g ? 2 + (b - r) / d : 4 + (r - g) / d
            if h < 0 { h += 6 }
            let k = min(11, Int(h * 2)), w = s * hi * hi + 0.02
            weight[k] += w
            sum[k][0] += r * w; sum[k][1] += g * w; sum[k][2] += b * w
        }
        let best = (0..<12).filter { weight[$0] > 0.4 }.sorted { weight[$0] > weight[$1] }.prefix(3)
        if best.isEmpty { return greys > 0 ? [UIColor(red: grey[0] / greys, green: grey[1] / greys, blue: grey[2] / greys, alpha: 1)] : [] }
        return best.map { UIColor(red: sum[$0][0] / weight[$0], green: sum[$0][1] / weight[$0], blue: sum[$0][2] / weight[$0], alpha: 1) }
    }
}

// MARK: shared pieces

extension Font {
    /// Titles.
    static func display(_ size: CGFloat) -> Font { face(size, Theme.now.titles == .serif ? .regular : .bold, Theme.now.titles) }

    /// Everything else.
    static func text(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font { face(size, weight, Theme.now.body) }

    /// Modern is Figtree, the nearest free relative of the PC app's lettering. The others come with the iPhone.
    static func face(_ size: CGFloat, _ weight: Font.Weight, _ letters: Lettering) -> Font {
        guard letters == .modern else { return .system(size: size, weight: weight, design: letters.design) }
        let name: String
        switch weight {
        case .bold: name = "Figtree-Bold"
        case .semibold: name = "Figtree-SemiBold"
        case .medium: name = "Figtree-Medium"
        default: name = "Figtree-Regular"
        }
        return .custom(name, fixedSize: size)
    }
}

/// Sinks a little under the finger.
struct Press: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .contentShape(Rectangle())
            .scaleEffect(configuration.isPressed ? 0.95 : 1)
            .opacity(configuration.isPressed ? 0.8 : 1)
            .animation(.spring(response: 0.28, dampingFraction: 0.7), value: configuration.isPressed)
    }
}

extension View {
    /// The theme's panel: translucent glass, or its own solid tone.
    /// With `shine`, Glossy sends a band of light across it.
    func smoked(_ radius: CGFloat = 20, shine: Bool = false) -> some View {
        let shape = RoundedRectangle(cornerRadius: Ink.corner(radius), style: .continuous)
        let glass = [.cover, .soft, .glass].contains(Theme.now.effect)
        return background {
            if glass { shape.fill(.ultraThinMaterial) } else { shape.fill(Theme.now.panel) }
            if shine && Theme.now.effect == .glass { Shine().clipShape(shape) }
        }
        .overlay(shape.stroke(Theme.now.line, lineWidth: 1))
    }

    /// A pushed page: the wash behind, and room for the dock at the bottom.
    func page() -> some View {
        background(Wash())
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.visible, for: .navigationBar)
            .toolbarBackground(.hidden, for: .navigationBar)
    }
}

struct SectionTitle: View {
    let text: String
    var above: CGFloat = 30
    var body: some View {
        Text(text).font(.display(24)).foregroundStyle(Ink.text)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 22).padding(.top, above).padding(.bottom, 12)
    }
}

struct PlayDisc: View {
    let playing: Bool
    var loading = false
    var size: CGFloat = 62
    /// See-through: frosted, with a thin light edge and a white icon (the full player).
    var glass = false

    var body: some View {
        // light themes get dark glass, so it still shows
        let shine: Color = Theme.now.light ? Ink.text : .white
        let ink: Color = glass ? shine : Ink.pearl ? Color(argb: 0xFF07080A) : Theme.now.ink
        let edge = LinearGradient(colors: [shine.opacity(0.55), shine.opacity(0.12)], startPoint: .top, endPoint: .bottom)
        return ZStack {
            if glass {
                Circle().fill(.ultraThinMaterial)
                Circle().fill(LinearGradient(colors: [shine.opacity(0.16), shine.opacity(0.04)], startPoint: .top, endPoint: .bottom))
                Circle().strokeBorder(edge, lineWidth: 1.2)
            } else {
                Circle().fill(Ink.pearl ? Color.white.opacity(0.94) : Theme.now.accent)
            }
            if loading { ProgressView().tint(ink) } else {
                Image(systemName: playing ? "pause.fill" : "play.fill").font(.system(size: size * 0.34)).foregroundStyle(ink)
                    .offset(x: playing ? 0 : size * 0.03)
            }
        }
        .frame(width: size, height: size)
        .accessibilityLabel(playing ? "Pause" : "Play")
    }
}

struct RefArt: View {
    let ref: Ref
    var body: some View {
        switch ref.kind {
        case .liked: tile("heart.fill")
        case .downloads: tile("arrow.down")
        case .chart, .picks: ref.image.isEmpty ? AnyView(tile("chart.bar.fill")) : AnyView(Cover(address: ref.image))
        case .artist, .mix: Cover(address: ref.image, icon: "person.fill")
        default: Cover(address: ref.image)
        }
    }

    private func tile(_ symbol: String) -> some View {
        ZStack {
            LinearGradient(colors: [Theme.now.accent, Theme.now.accent2], startPoint: .topLeading, endPoint: .bottomTrailing)
            Image(systemName: symbol).font(.system(size: 22)).foregroundStyle(Theme.now.ink)
        }
    }
}

/// Artwork with a title and a line under it.
struct Card: View {
    let ref: Ref
    var body: some View {
        NavigationLink(value: ref) {
            VStack(alignment: .leading, spacing: 4) {
                RefArt(ref: ref).frame(width: 148, height: 148)
                    .clipShape(RoundedRectangle(cornerRadius: ref.kind == .artist ? 74 : Ink.corner(8), style: .continuous))
                Text(ref.title).font(.text(14, .medium)).foregroundStyle(Ink.text).lineLimit(1).padding(.top, 4)
                Text(ref.subtitle).font(.text(12)).foregroundStyle(Ink.sub).lineLimit(1)
            }
            .frame(width: 148)
        }
        .buttonStyle(Press())
    }
}

struct Shelf: View {
    let title: String
    let refs: [Ref]
    var body: some View {
        if !refs.isEmpty {
            SectionTitle(text: title)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 14) { ForEach(refs) { Card(ref: $0) } }.padding(.horizontal, 22)
            }
        }
    }
}

struct Trouble: View {
    let text: String
    let retry: () -> Void
    var body: some View {
        VStack(spacing: 14) {
            Text(text).font(.text(15)).foregroundStyle(Ink.sub).multilineTextAlignment(.center)
            Button("Try again", action: retry).font(.text(15, .semibold)).foregroundStyle(Ink.text)
                .padding(.horizontal, 22).padding(.vertical, 11).smoked(22)
        }
        .frame(maxWidth: .infinity).padding(40)
    }
}

/// Loads something for a page, with a spinner and a way to try again.
struct Loading<T, Content: View>: View {
    let key: String
    let work: () async throws -> T
    @ViewBuilder let content: (T) -> Content
    @State private var value: T?
    @State private var trouble: String?
    @State private var attempt = 0

    var body: some View {
        Group {
            if let value { content(value) } else if let trouble {
                Trouble(text: trouble) {
                    self.trouble = nil
                    attempt += 1
                }
            } else {
                ProgressView().tint(Ink.text).frame(maxWidth: .infinity).padding(60)
            }
        }
        .task(id: "\(key)#\(attempt)") {
            do { value = try await work() } catch {
                if !Task.isCancelled && value == nil { trouble = error.localizedDescription }
            }
        }
    }
}

// MARK: songs

struct SongRow: View {
    let track: Track
    var number: Int?
    var playlist: String?
    let play: () -> Void
    @EnvironmentObject private var player: Player
    @EnvironmentObject private var library: Library
    @EnvironmentObject private var mood: Mood

    var body: some View {
        let now = player.current?.id == track.id
        HStack(spacing: 14) {
            if let number { Text("\(number)").font(.display(17)).foregroundStyle(now ? mood.accent : Ink.sub).frame(width: 26) }
            Cover(address: track.thumb).frame(width: 50, height: 50).clipShape(RoundedRectangle(cornerRadius: 5))
            VStack(alignment: .leading, spacing: 3) {
                Text(track.title).font(.text(15, .medium)).foregroundStyle(now ? mood.accent : Ink.text).lineLimit(1)
                HStack(spacing: 5) {
                    if library.downloading.contains(track.id) { ProgressView().controlSize(.mini).tint(Ink.text) }
                    else if library.local(track) != nil { Image(systemName: "arrow.down.circle.fill").font(.system(size: 11)).foregroundStyle(mood.accent) }
                    Text(track.artist).font(.text(12)).foregroundStyle(Ink.sub).lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            Menu { SongMenu(track: track, playlist: playlist) } label: {
                Image(systemName: "ellipsis").foregroundStyle(Ink.sub).frame(width: 40, height: 44).contentShape(Rectangle())
            }
            .accessibilityLabel("More options for \(track.title)")
        }
        .padding(.leading, 22).padding(.trailing, 10).padding(.vertical, 6)
        .contentShape(Rectangle())
        .onTapGesture(perform: play)
        .contextMenu { SongMenu(track: track, playlist: playlist) }
    }
}

struct SongMenu: View {
    let track: Track
    var playlist: String?
    @EnvironmentObject private var library: Library
    @EnvironmentObject private var player: Player
    @EnvironmentObject private var nav: Nav

    var body: some View {
        Button { library.toggleLike(track) } label: {
            Label(library.isLiked(track) ? "Remove from Favorites" : "Add to Favorites", systemImage: library.isLiked(track) ? "heart.slash" : "heart")
        }
        Menu {
            Button { nav.naming = .create([track]) } label: { Label("New playlist", systemImage: "plus") }
            ForEach(library.playlists) { p in Button(p.name) { library.add(track, to: p.id) } }
            SharedAddItems(track: track)
        } label: { Label("Add to playlist", systemImage: "text.badge.plus") }
        Button { player.playNext(track) } label: { Label("Play next", systemImage: "text.line.first.and.arrowtriangle.forward") }
        Button { player.addToQueue([track]) } label: { Label("Add to queue", systemImage: "text.line.last.and.arrowtriangle.forward") }
        if library.local(track) != nil {
            Button(role: .destructive) { library.removeDownload(track) } label: { Label("Remove download", systemImage: "trash") }
        } else {
            Button { library.download(track) } label: { Label("Download", systemImage: "arrow.down.circle") }
        }
        ForEach(track.artists.prefix(4), id: \.self) { n in
            Button { nav.openArtist(n, of: track) } label: { Label(track.artists.count == 1 ? "Go to artist" : "Go to \(n)", systemImage: "person") }
        }
        if track.artistId != 0 {
            Button { nav.open(Ref(kind: .mix, key: String(track.artistId), title: "\(track.mainArtist) Radio", subtitle: "\(track.mainArtist) and more", image: track.cover)) } label: { Label("Go to song radio", systemImage: "dot.radiowaves.left.and.right") }
        }
        if track.albumId != 0 {
            Button { nav.open(Ref(kind: .album, key: String(track.albumId), title: track.album, subtitle: track.mainArtist, image: track.cover)) } label: { Label("Go to album", systemImage: "square.stack") }
        }
        if let url = URL(string: track.link) { ShareLink(item: url) { Label("Share", systemImage: "square.and.arrow.up") } }
        if let playlist {
            Button(role: .destructive) { library.remove(track, from: playlist) } label: { Label("Remove from this playlist", systemImage: "minus.circle") }
        }
    }
}
