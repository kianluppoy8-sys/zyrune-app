import SwiftUI
import UIKit

extension Color {
    /// 0xAARRGGBB, as the Android app writes its colours.
    init(argb: UInt32) {
        self.init(.sRGB, red: Double(argb >> 16 & 255) / 255, green: Double(argb >> 8 & 255) / 255, blue: Double(argb & 255) / 255, opacity: Double(argb >> 24 & 255) / 255)
    }

    var rgb: [Double] {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0
        UIColor(self).getRed(&r, green: &g, blue: &b, alpha: nil)
        return [Double(r), Double(g), Double(b)]
    }

    init(rgb c: [Double]) { self.init(.sRGB, red: c[safe: 0] ?? 0, green: c[safe: 1] ?? 0, blue: c[safe: 2] ?? 0, opacity: 1) }
}

/// What moves or glows behind a theme.
enum Effect: String, Codable, CaseIterable, Identifiable {
    case cover, soft, rain, glass, frost, sunset, scanlines, wood, plain
    var id: String { rawValue }
    var label: String {
        switch self {
        case .cover: return "Album cover"
        case .soft: return "Song colors"
        case .rain: return "Stars and rain"
        case .glass: return "Liquid glass"
        case .frost: return "Frosted cover"
        case .sunset: return "Neon sunset"
        case .scanlines: return "Scanlines"
        case .wood: return "Warm grain"
        case .plain: return "Plain"
        }
    }
}

enum Lettering: String, Codable, CaseIterable, Identifiable {
    case serif, modern, rounded, mono
    var id: String { rawValue }
    var label: String { rawValue.capitalized }
    var design: Font.Design {
        switch self {
        case .serif: return .serif
        case .modern: return .default
        case .rounded: return .rounded
        case .mono: return .monospaced
        }
    }
}

extension Lettering {
    /// For the whole app at once: nothing for the modern one, as naming it would overrule the serif titles.
    var whole: Font.Design? { self == .modern ? nil : design }
}

struct Theme: Identifiable {
    let id, name, tagline: String
    let effect: Effect
    let sky: [Color]                // top to bottom
    let panel, solid, line: Color
    let accent, accent2, ink: Color // ink: what's written on the accent
    let text, sub: Color
    var light = false
    var titles = Lettering.modern
    var body = Lettering.modern
    var square = false              // no rounded corners
    var songColors = false          // the accent comes from the cover
    var record = false              // the cover spins as a record

    /// The theme in use. The whole app is drawn again when it changes (see ThemeStore).
    static var now = Theme.zyrune

    static let zyrune = Theme(
        id: "zyrune", name: "Zyrune", tagline: "The album you're playing, softly blurred", effect: .cover,
        sky: [Color(argb: 0xFF0C0D10), Color(argb: 0xFF07080A), Color(argb: 0xFF050506)],
        panel: Color(argb: 0xCC15171B), solid: Color(argb: 0xFF15171B), line: Color(argb: 0x1AFFFFFF),
        accent: Color(argb: 0xFF3D8BFF), accent2: Color(argb: 0xFF0D1F5C), ink: .white,
        text: Color(argb: 0xFFF5F2EC), sub: Color(argb: 0xFFCFD1D6), songColors: true
    )

    static let all: [Theme] = [
        zyrune,
        Theme(
            id: "lofi", name: "Lofi", tagline: "Dusk sky, soft rain, spinning record", effect: .rain,
            sky: [Color(argb: 0xFF1B1533), Color(argb: 0xFF120F22), Color(argb: 0xFF0B0914)],
            panel: Color(argb: 0xD9161224), solid: Color(argb: 0xFF1D1830), line: Color(argb: 0x14FFFFFF),
            accent: Color(argb: 0xFFB3A6FF), accent2: Color(argb: 0xFFFF8A5B), ink: Color(argb: 0xFF120F1E),
            text: Color(argb: 0xFFEEEAF9), sub: Color(argb: 0xFFA39CC8), record: true
        ),
        Theme(
            id: "glossy", name: "Glossy", tagline: "Liquid glass over your album art", effect: .glass,
            sky: [Color(argb: 0xFF1A1033), Color(argb: 0xFF0C0E1E), Color(argb: 0xFF070912)],
            panel: Color(argb: 0x24FFFFFF), solid: Color(argb: 0xFF1C1E36), line: Color(argb: 0x38FFFFFF),
            accent: Color(argb: 0xFF8EC5FF), accent2: Color(argb: 0xFFFF7AE5), ink: Color(argb: 0xFF06101F),
            text: .white, sub: Color(argb: 0xBFFFFFFF), songColors: true
        ),
        Theme(
            id: "crimson", name: "Crimson", tagline: "Frosted dark with a ruby accent", effect: .frost,
            sky: [Color(argb: 0xFF29292B), Color(argb: 0xFF1F1F1F), Color(argb: 0xFF19191A)],
            panel: Color(argb: 0xE6232325), solid: Color(argb: 0xFF2A2A2C), line: Color(argb: 0x17FFFFFF),
            accent: Color(argb: 0xFFFA2D48), accent2: Color(argb: 0xFFFF6B81), ink: .white,
            text: Color(argb: 0xEBFFFFFF), sub: Color(argb: 0x99EBEBF5)
        ),
        Theme(
            id: "neon", name: "Neon", tagline: "Synthwave sunset, everything glows", effect: .sunset,
            sky: [Color(argb: 0xFF0B0014), Color(argb: 0xFF1C0533), Color(argb: 0xFF4A0D5E)],
            panel: Color(argb: 0xE6140224), solid: Color(argb: 0xFF1A0530), line: Color(argb: 0x66FF2BD6),
            accent: Color(argb: 0xFFFF2BD6), accent2: Color(argb: 0xFF00A8C8), ink: Color(argb: 0xFF14001F),
            text: Color(argb: 0xFFFBEAFF), sub: Color(argb: 0xFFC39AD9)
        ),
        Theme(
            id: "terminal", name: "Terminal", tagline: "Phosphor green and scanlines", effect: .scanlines,
            sky: [Color(argb: 0xFF020A05), Color(argb: 0xFF020A05), Color(argb: 0xFF010603)],
            panel: Color(argb: 0xF203110A), solid: Color(argb: 0xFF03110A), line: Color(argb: 0x664DFF88),
            accent: Color(argb: 0xFF4DFF88), accent2: Color(argb: 0xFF1F7A43), ink: Color(argb: 0xFF00140A),
            text: Color(argb: 0xFFB9FFD2), sub: Color(argb: 0xFF45C574), titles: .mono, body: .mono, square: true
        ),
        Theme(
            id: "vinyl", name: "Vinyl", tagline: "Warm hi-fi with a spinning turntable", effect: .wood,
            sky: [Color(argb: 0xFF2A1A0F), Color(argb: 0xFF1C120B), Color(argb: 0xFF120C08)],
            panel: Color(argb: 0xEB281A10), solid: Color(argb: 0xFF2A1B10), line: Color(argb: 0x38E8A85A),
            accent: Color(argb: 0xFFE8A85A), accent2: Color(argb: 0xFF8A4B1F), ink: Color(argb: 0xFF24160A),
            text: Color(argb: 0xFFF4E7D1), sub: Color(argb: 0xFFC7B092), record: true
        ),
        Theme(
            id: "paper", name: "Paper", tagline: "Light, editorial and calm", effect: .plain,
            sky: [Color(argb: 0xFFFBF9F4), Color(argb: 0xFFF6F3EE), Color(argb: 0xFFF1ECE3)],
            panel: Color(argb: 0xF7FFFDF8), solid: Color(argb: 0xFFFFFDF8), line: Color(argb: 0xFFE1D9CB),
            accent: Color(argb: 0xFFD9480F), accent2: Color(argb: 0xFF8C2F0A), ink: .white,
            text: Color(argb: 0xFF1D1B18), sub: Color(argb: 0xFF6C665C), light: true
        ),
    ]
}

/// The theme you make yourself: two colours, a background and a typeface. The rest follows from them.
struct OwnTheme: Codable, Equatable {
    var back: [Double] = [0.07, 0.08, 0.16]
    var accent: [Double] = [0.24, 0.545, 1]
    var effect = Effect.rain
    var titles = Lettering.rounded
    var songColors = false
    var record = false

    private static func shade(_ c: [Double], _ to: Double, _ k: Double) -> Color { Color(rgb: c.map { $0 + (to - $0) * k }) }
    private static func bright(_ c: [Double]) -> Double { 0.299 * c[0] + 0.587 * c[1] + 0.114 * c[2] }

    var theme: Theme {
        let light = OwnTheme.bright(back) > 0.55
        let text: Color = light ? Color(argb: 0xFF16171B) : Color(argb: 0xFFF5F5F7)
        return Theme(
            id: "own", name: "My theme", tagline: "Made by you", effect: effect,
            sky: [OwnTheme.shade(back, 1, light ? 0.3 : 0.08), Color(rgb: back), OwnTheme.shade(back, 0, light ? 0.05 : 0.4)],
            panel: OwnTheme.shade(back, 1, light ? 0.6 : 0.07).opacity(0.9), solid: OwnTheme.shade(back, 1, light ? 0.6 : 0.1),
            line: text.opacity(0.13), accent: Color(rgb: accent), accent2: OwnTheme.shade(accent, 0, 0.45),
            ink: OwnTheme.bright(accent) > 0.55 ? Color(argb: 0xFF0B0C10) : .white,
            text: text, sub: text.opacity(0.62), light: light, titles: titles, body: titles == .serif ? .modern : titles,
            square: titles == .mono, songColors: songColors, record: record
        )
    }
}

@MainActor
final class ThemeStore: ObservableObject {
    static let shared = ThemeStore()
    /// Changes with every switch; the app hangs its identity on it, so everything is drawn anew.
    @Published private(set) var version = 0
    @Published private(set) var own: OwnTheme?
    @Published var moving: Bool { didSet { UserDefaults.standard.set(moving, forKey: "theme.moving") } }

    private init() {
        let d = UserDefaults.standard
        moving = d.object(forKey: "theme.moving") as? Bool ?? true
        own = d.data(forKey: "theme.own").flatMap { try? JSONDecoder().decode(OwnTheme.self, from: $0) }
        let id = d.string(forKey: "theme.id") ?? "zyrune"
        Theme.now = id == "own" ? (own?.theme ?? .zyrune) : (Theme.all.first { $0.id == id } ?? .zyrune)
    }

    func use(_ t: Theme) {
        Theme.now = t
        UserDefaults.standard.set(t.id, forKey: "theme.id")
        version += 1
    }

    func save(_ o: OwnTheme) {
        own = o
        if let d = try? JSONEncoder().encode(o) { UserDefaults.standard.set(d, forKey: "theme.own") }
        use(o.theme)
    }
}

// MARK: the background

private struct TabKey: EnvironmentKey { static let defaultValue: Tab? = nil }
extension EnvironmentValues {
    /// The tab a page belongs to, so backgrounds on hidden tabs can stand still.
    var ownerTab: Tab? {
        get { self[TabKey.self] }
        set { self[TabKey.self] = newValue }
    }
}

/// The theme's background, behind every page.
struct Wash: View {
    @EnvironmentObject private var mood: Mood
    @EnvironmentObject private var nav: Nav
    @EnvironmentObject private var themes: ThemeStore
    @Environment(\.ownerTab) private var tab
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        let hidden = tab != nil && (tab != nav.tab || nav.showPlayer)
        Backdrop(theme: .now, colors: mood.colors, art: mood.art, moving: !hidden && !still && themes.moving, artLight: mood.artLight).ignoresSafeArea()
    }
}

struct Backdrop: View {
    let theme: Theme
    let colors: [Color]
    var art: UIImage?
    var moving = false
    var small = false       // a preview card
    var artLight = 0.5

    private var animated: Bool { moving && [.rain, .glass, .sunset, .scanlines].contains(theme.effect) }
    private var artStrength: Double {
        switch theme.effect {
        case .frost: return 0.6
        case .wood: return 0.3
        default: return 0
        }
    }

    var body: some View {
        ZStack {
            LinearGradient(colors: theme.sky, startPoint: .top, endPoint: .bottom)
            if theme.effect == .cover {
                if let art { cover(art) } else { SongWash(colors: colors) }
            } else if let art, theme.effect == .glass {
                swirl(art)
            } else if let art, artStrength > 0 {
                Color.clear.overlay(Image(uiImage: art).resizable().scaledToFill().blur(radius: 42).scaleEffect(1.35)).clipped().opacity(artStrength)
                theme.sky[1].opacity(0.5)
            }
            if theme.effect == .soft { SongWash(colors: colors) } else if theme.effect != .plain && theme.effect != .cover {
                TimelineView(.animation(minimumInterval: 1 / 30, paused: !animated)) { time in
                    // the clock is shared, so a page slides in with the same sky as the one it covers
                    let s = animated ? time.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 36000) : 40
                    Canvas { ctx, size in Painter(ctx: ctx, size: size, s: s, theme: theme, colors: colors).paint() }
                }
            }
        }
    }
}

extension Backdrop {
    /// The cover, only softened, so you can still tell which album it is. Shaded most at the bottom,
    /// where the controls and lists are.
    fileprivate func cover(_ art: UIImage) -> some View {
        ZStack {
            Color.clear
                .overlay(Image(uiImage: art).resizable().scaledToFill().scaleEffect(1.12).blur(radius: small ? 3 : 13, opaque: true))
                .clipped()
                .id(ObjectIdentifier(art))
                .transition(.opacity)
            LinearGradient(stops: [.init(color: shade.opacity(0.4 + more), location: 0), .init(color: shade.opacity(0.44 + more), location: 0.45), .init(color: shade.opacity(min(0.8, 0.68 + more)), location: 1)],
                           startPoint: .top, endPoint: .bottom)
        }
    }

    /// Glossy: the cover turns and swells behind the glass, like something liquid.
    fileprivate func swirl(_ art: UIImage) -> some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: !moving)) { time in
            let s = moving ? time.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 36000) : 40
            let turn: Double = 16 * sin(s * 0.24)
            let wide: Double = 1.6 + 0.12 * sin(s * 0.37)
            let tall: Double = wide * (1 + 0.1 * cos(s * 0.29))
            let across: Double = 0.1 * sin(s * 0.19), down: Double = 0.05 * cos(s * 0.16)
            GeometryReader { g in
                Image(uiImage: art).resizable().scaledToFill().frame(width: g.size.width, height: g.size.height).blur(radius: small ? 8 : 34)
                    .rotationEffect(.degrees(turn))
                    .scaleEffect(x: CGFloat(wide), y: CGFloat(tall))
                    .offset(x: g.size.width * CGFloat(across), y: g.size.height * CGFloat(down))
            }
        }
        .clipped().opacity(0.92)
        .overlay(theme.sky[1].opacity(0.4))
    }

    private var shade: Color { theme.light ? .white : .black }
    /// Extra shade for covers close to the text's own brightness.
    private var more: Double {
        let close: Double = theme.light ? 1 - artLight : artLight
        let part: Double = (close - 0.2) / 0.55
        return 0.29 * min(1, max(0, part))
    }
}

/// Pools of the cover's colours drifting into each other, with no shapes or edges.
private struct SongWash: View {
    let colors: [Color]

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            ZStack {
                Color.black
                colors[0].opacity(0.42)
                pool(colors[0], 0.62, UnitPoint(x: 0.18, y: 0.14), w * 1.35)
                pool(colors[2], 0.4, UnitPoint(x: 0.98, y: 0.3), w * 1.15)
                pool(colors[1], 0.55, UnitPoint(x: 0.05, y: 0.75), w * 1.3)
                LinearGradient(colors: [.black.opacity(0.2), .black.opacity(0.34), .black.opacity(0.55)], startPoint: .top, endPoint: .bottom)
            }
        }
    }

    private func pool(_ c: Color, _ a: Double, _ at: UnitPoint, _ r: CGFloat) -> some View {
        RadialGradient(colors: [c.opacity(a), c.opacity(a * 0.45), c.opacity(0)], center: at, startRadius: 0, endRadius: r)
    }
}

/// Draws what a theme has in its sky. The same pictures as Android's Themes.kt.
private struct Painter {
    let ctx: GraphicsContext
    let size: CGSize
    let s: Double
    let theme: Theme
    let colors: [Color]

    private var w: Double { size.width }
    private var h: Double { size.height }

    func paint() {
        switch theme.effect {
        case .rain: rain()
        case .glass: glass()
        case .frost: glow(theme.accent.opacity(0.12), 0.5, 0, 0.9)
        case .sunset: sunset()
        case .scanlines: scanlines()
        case .wood: wood()
        case .cover, .soft, .plain: break
        }
    }

    /// A fixed "random" number for star or raindrop i.
    private func hash(_ i: Int, _ k: Int) -> Double {
        let v = sin(Double(i) * 127.1 + Double(k) * 311.7) * 43758.5453
        return v - floor(v)
    }

    private func glow(_ c: Color, _ x: Double, _ y: Double, _ r: Double) {
        let at = CGPoint(x: w * x, y: h * y), radius = w * r
        let box = CGRect(x: at.x - radius, y: at.y - radius, width: radius * 2, height: radius * 2)
        ctx.fill(Path(ellipseIn: box), with: .radialGradient(Gradient(colors: [c, c.opacity(0)]), center: at, startRadius: 0, endRadius: radius))
    }

    private func line(_ a: CGPoint, _ b: CGPoint, _ c: Color, _ width: Double) {
        var p = Path()
        p.move(to: a)
        p.addLine(to: b)
        ctx.stroke(p, with: .color(c), style: StrokeStyle(lineWidth: width, lineCap: .round))
    }

    private func rain() {
        glow(theme.accent2.opacity(0.25), 0.12, 1.02, 1)
        glow(theme.accent.opacity(0.12), 0.3, 0.05, 0.8)
        for i in 0..<48 {
            let x = hash(i, 1) * w, y = hash(i, 2) * h * 0.55, r = 0.7 + hash(i, 3) * 1.4
            let twinkle = 0.35 + 0.65 * (0.5 + 0.5 * sin(s * (0.6 + hash(i, 4)) + Double(i)))
            let a = 0.75 * twinkle * (1 - y / (h * 0.55))
            ctx.fill(Path(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)), with: .color(theme.text.opacity(a)))
        }
        for i in 0..<60 {
            let speed = 0.5 + hash(i, 5) * 0.4
            let fall = (hash(i, 6) + s * speed).truncatingRemainder(dividingBy: 1)
            let y = fall * (h + 160) - 80, x = hash(i, 7) * (w + 120) - y * 0.1, len = 22 + hash(i, 8) * 20
            line(CGPoint(x: x, y: y), CGPoint(x: x - len * 0.1, y: y + len), theme.text.opacity(0.13), 1)
        }
    }

    private func glass() {
        let four = colors.count >= 3 ? Array(colors.prefix(3)) + [theme.accent2] : [theme.accent, theme.accent2]
        for (i, c) in four.enumerated() {
            let ph = Double(i) * 1.7
            let x: Double = 0.5 + 0.44 * sin(s * 0.34 + ph)
            let y: Double = 0.42 + 0.38 * cos(s * 0.28 + ph * 1.3)
            let r: Double = 0.72 + 0.2 * sin(s * 0.45 + ph)
            glow(c.opacity(0.4), x, y, r)
        }
        ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.black.opacity(0.22)))
    }

    private func sunset() {
        let horizon = h * 0.6, r = w * 0.3
        let sun = CGPoint(x: w / 2, y: horizon - r * 0.3)
        glow(theme.accent.opacity(0.35), 0.5, sun.y / h, 0.72)
        var above = ctx
        above.clip(to: Path(CGRect(x: 0, y: 0, width: w, height: horizon)))
        let warm = Gradient(colors: [Color(argb: 0xFFFFE066), Color(argb: 0xFFFF8A3C), theme.accent])
        above.fill(Path(ellipseIn: CGRect(x: sun.x - r, y: sun.y - r, width: r * 2, height: r * 2)),
                   with: .linearGradient(warm, startPoint: CGPoint(x: 0, y: sun.y - r), endPoint: CGPoint(x: 0, y: sun.y + r)))
        for k in 0..<6 {
            let y = sun.y + r * (0.08 + Double(k) * 0.15)
            above.fill(Path(CGRect(x: 0, y: y, width: w, height: 1.5 + Double(k) * 1.6)), with: .color(theme.sky[2]))
        }
        ctx.fill(Path(CGRect(x: 0, y: horizon, width: w, height: h - horizon)), with: .color(theme.sky[0]))
        for k in -14...14 {
            line(CGPoint(x: w / 2 + Double(k) * w * 0.03, y: horizon), CGPoint(x: w / 2 + Double(k) * w * 0.2, y: h), theme.accent.opacity(0.5), 1.2)
        }
        let off = (s * 0.3).truncatingRemainder(dividingBy: 1)
        for j in 0..<14 {
            let z = (Double(j) + off) / 14, y = horizon + (h - horizon) * z * z
            line(CGPoint(x: 0, y: y), CGPoint(x: w, y: y), theme.accent.opacity(min(1, 0.15 + 0.7 * z)), 1.2)
        }
        line(CGPoint(x: 0, y: horizon), CGPoint(x: w, y: horizon), Color(argb: 0xFF00F0FF).opacity(0.7), 1.5)
        // dims the picture enough to read over
        ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(theme.sky[0].opacity(0.45)))
    }

    private func scanlines() {
        glow(theme.accent.opacity(0.1), 0.5, 0.45, 1.4)
        var rows = Path()
        var y = 0.0
        while y < h {
            rows.addRect(CGRect(x: 0, y: y, width: w, height: 1.5))
            y += 3
        }
        ctx.fill(rows, with: .color(.black.opacity(0.25)))
        let bar = (s * 0.12).truncatingRemainder(dividingBy: 1) * h
        ctx.fill(Path(CGRect(x: 0, y: bar, width: w, height: 90)), with: .color(theme.accent.opacity(0.04)))
    }

    private func wood() {
        glow(theme.accent.opacity(0.2), 0.88, 0.06, 0.85)
        glow(theme.accent2.opacity(0.12), 0.1, 0.9, 0.9)
        for i in 0..<32 {
            let y = h * Double(i) / 32
            var p = Path()
            p.move(to: CGPoint(x: 0, y: y))
            p.addQuadCurve(to: CGPoint(x: w / 2, y: y), control: CGPoint(x: w * 0.25, y: y + 10 * sin(Double(i) * 1.3)))
            p.addQuadCurve(to: CGPoint(x: w, y: y), control: CGPoint(x: w * 0.75, y: y - 10 * cos(Double(i) * 0.9)))
            ctx.stroke(p, with: .color(theme.accent.opacity(0.06)), lineWidth: 1)
        }
    }
}

/// The same light, crossing one glass panel.
struct Shine: View {
    @Environment(\.accessibilityReduceMotion) private var still
    @EnvironmentObject private var themes: ThemeStore
    @State private var across = false

    var body: some View {
        GeometryReader { g in
            let band = max(60, g.size.width * 0.3)
            LinearGradient(colors: [.white.opacity(0), .white.opacity(0.26), .white.opacity(0)], startPoint: .leading, endPoint: .trailing)
                .frame(width: band, height: g.size.height * 2.4).rotationEffect(.degrees(20))
                .offset(x: across ? g.size.width + band : -band * 2, y: -g.size.height * 0.7)
        }
        .onAppear {
            guard !still, themes.moving else { return }
            withAnimation(.linear(duration: 4.2).repeatForever(autoreverses: false)) { across = true }
        }
        .allowsHitTesting(false).accessibilityHidden(true)
    }
}

// MARK: the record

/// Lofi and Vinyl turn the cover into a record that spins while the song plays.
struct Record: View {
    let address: String
    let playing: Bool
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var turned = 0.0
    @State private var since: Date?

    private var vinyl: Bool { Theme.now.effect == .wood }
    private var speed: Double { vinyl ? 48 : 14 }   // degrees a second

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 60, paused: since == nil)) { time in
            let angle = turned + (since.map { time.date.timeIntervalSince($0) } ?? 0) * speed
            disc.rotationEffect(.degrees(angle.truncatingRemainder(dividingBy: 360)))
        }
        .overlay(Circle().fill(AngularGradient(colors: [.clear, .white.opacity(0.1), .clear, .white.opacity(0.07), .clear], center: .center)))
        .onAppear { spin(playing && !still) }
        .onChange(of: playing) { p in spin(p && !still) }
    }

    private var disc: some View {
        GeometryReader { g in
            let d = min(g.size.width, g.size.height)
            ZStack {
                if vinyl {
                    Circle().fill(Color(argb: 0xFF121010))
                    grooves(d, 24, 0.018, .white.opacity(0.045))
                    Cover(address: address).frame(width: d * 0.4, height: d * 0.4).clipShape(Circle())
                } else {
                    Cover(address: address).frame(width: d, height: d).clipShape(Circle())
                    grooves(d, 18, 0.035, .black.opacity(0.1))
                    Circle().fill(Color(argb: 0xCC0D0B16)).frame(width: d * 0.17, height: d * 0.17)
                    Circle().stroke(Theme.now.accent.opacity(0.8), lineWidth: 2).frame(width: d * 0.17, height: d * 0.17)
                }
                Circle().fill(Color(argb: 0xFF0B0B0B)).frame(width: 10, height: 10)
            }
            .frame(width: g.size.width, height: g.size.height)
        }
    }

    private func grooves(_ d: CGFloat, _ n: Int, _ step: CGFloat, _ c: Color) -> some View {
        ForEach(0..<n, id: \.self) { i in
            Circle().stroke(c, lineWidth: 1).frame(width: d * (0.97 - CGFloat(i) * step), height: d * (0.97 - CGFloat(i) * step))
        }
    }

    private func spin(_ on: Bool) {
        if on, since == nil { since = Date() } else if !on, let s = since {
            turned += Date().timeIntervalSince(s) * speed
            since = nil
        }
    }
}

// MARK: the page

struct ThemesView: View {
    @EnvironmentObject private var themes: ThemeStore
    @EnvironmentObject private var mood: Mood
    @State private var editing = false

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 0) {
                Text("Themes").font(.display(34)).foregroundStyle(Ink.text)
                Text("Pick a look, or make your own.").font(.text(14)).foregroundStyle(Ink.sub).padding(.top, 4).padding(.bottom, 18)
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 14), GridItem(.flexible())], spacing: 20) {
                    ForEach(Theme.all) { t in card(t) { themes.use(t) } }
                    if let own = themes.own { card(own.theme) { themes.use(own.theme) } }
                }
                Button { editing = true } label: {
                    Label(themes.own == nil ? "Make your own theme" : "Edit my theme", systemImage: "paintpalette")
                        .font(.text(16, .medium)).foregroundStyle(Ink.text).frame(maxWidth: .infinity).frame(height: 52).smoked(26)
                }
                .buttonStyle(Press()).padding(.top, 26)
                Toggle("Animated backgrounds", isOn: $themes.moving).font(.text(15)).foregroundStyle(Ink.text).tint(mood.accent).padding(.top, 24)
            }
            .padding(.horizontal, 22).padding(.bottom, Dock.room)
        }
        .page()
        .sheet(isPresented: $editing) { ThemeEditor(draft: themes.own ?? OwnTheme()) }
    }

    private func card(_ t: Theme, _ pick: @escaping () -> Void) -> some View {
        let on = Theme.now.id == t.id
        return Button(action: pick) {
            VStack(alignment: .leading, spacing: 6) {
                ThemePicture(theme: t, colors: mood.colors, art: mood.art).frame(height: 118)
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(on ? mood.accent : .clear, lineWidth: 2.5))
                    .overlay(alignment: .topTrailing) {
                        if on { Image(systemName: "checkmark.circle.fill").font(.system(size: 20)).foregroundStyle(.white, mood.accent).padding(8) }
                    }
                Text(t.name).font(.face(15, .semibold, t.titles)).foregroundStyle(Ink.text)
                Text(t.tagline).font(.text(11)).foregroundStyle(Ink.sub).lineLimit(2, reservesSpace: true).multilineTextAlignment(.leading)
            }
        }
        .buttonStyle(Press())
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// A theme in miniature: its sky, with a player card on it.
struct ThemePicture: View {
    let theme: Theme
    let colors: [Color]
    var art: UIImage?

    var body: some View {
        Backdrop(theme: theme, colors: colors, art: art, small: true)
            .overlay(alignment: .bottom) {
                HStack(spacing: 8) {
                    RoundedRectangle(cornerRadius: theme.square ? 0 : theme.record ? 16 : 6).fill(LinearGradient(colors: [theme.accent, theme.accent2], startPoint: .topLeading, endPoint: .bottomTrailing)).frame(width: 32, height: 32)
                    VStack(alignment: .leading, spacing: 5) {
                        Capsule().fill(theme.text).frame(width: 52, height: 5)
                        Capsule().fill(theme.sub).frame(width: 34, height: 4)
                    }
                    Spacer(minLength: 0)
                    Circle().fill(theme.accent).frame(width: 20, height: 20)
                }
                .padding(8)
                .background(theme.panel, in: RoundedRectangle(cornerRadius: theme.square ? 0 : 11))
                .overlay(RoundedRectangle(cornerRadius: theme.square ? 0 : 11).stroke(theme.line, lineWidth: 1))
                .padding(9)
            }
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

/// Two colours, a background and a typeface, with the result shown as you go.
struct ThemeEditor: View {
    @State var draft: OwnTheme
    @EnvironmentObject private var themes: ThemeStore
    @EnvironmentObject private var mood: Mood
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ThemePicture(theme: draft.theme, colors: mood.colors, art: mood.art).frame(height: 190).listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
                }
                Section("Colors") {
                    ColorPicker("Background", selection: color(\.back), supportsOpacity: false)
                    ColorPicker("Buttons and highlights", selection: color(\.accent), supportsOpacity: false)
                    Toggle("Highlights follow the album cover", isOn: $draft.songColors)
                }
                Section("Style") {
                    Picker("Background", selection: $draft.effect) { ForEach(Effect.allCases) { Text($0.label).tag($0) } }
                    Picker("Lettering", selection: $draft.titles) { ForEach(Lettering.allCases) { Text($0.label).tag($0) } }
                    Toggle("Spinning record", isOn: $draft.record)
                }
                if draft.effect == .soft {
                    Section { Text("Song colors replaces your background color with the colors of the cover.").font(.footnote) }
                }
            }
            .navigationTitle("My theme").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Use it") {
                        let made = draft
                        dismiss()
                        // once the sheet is down: switching themes draws the app anew, the sheet included
                        Task {
                            try? await Task.sleep(nanoseconds: 450_000_000)
                            themes.save(made)
                        }
                    }
                    .fontWeight(.semibold)
                }
            }
        }
        .tint(.accentColor)
    }

    private func color(_ part: WritableKeyPath<OwnTheme, [Double]>) -> Binding<Color> {
        Binding(get: { Color(rgb: draft[keyPath: part]) }, set: { draft[keyPath: part] = $0.rgb })
    }
}
