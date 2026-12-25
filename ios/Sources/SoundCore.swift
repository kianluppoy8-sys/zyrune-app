import Foundation

/// A way for the music to sound: level before the limiter, stereo width, and an equaliser curve.
/// The same presets and maths as the Android app's Sound.kt: change them together.
struct SoundPreset: Identifiable {
    enum Curve { case lowShelf, peak, highShelf }
    struct Band {
        let curve: Curve
        let hz, db, q: Double
        init(_ curve: Curve, _ hz: Double, _ db: Double, _ q: Double) { (self.curve, self.hz, self.db, self.q) = (curve, hz, db, q) }
    }

    let id, name, about: String
    let preDb, width: Double
    let bands: [Band]

    static let all: [SoundPreset] = [
        SoundPreset(id: "premium", name: "Premium", about: "Deep bass, clear voices, wide and open", preDb: 1.3, width: 1.25,
                    bands: [Band(.lowShelf, 80, 5.5, 0.8), Band(.peak, 280, -2.4, 0.8), Band(.peak, 3200, 1.5, 0.8), Band(.highShelf, 9000, 4, 0.7)]),
        SoundPreset(id: "bass", name: "Intense bass", about: "Heavy low end you can feel", preDb: 0.6, width: 1.15,
                    bands: [Band(.lowShelf, 85, 8.5, 0.85), Band(.peak, 45, 1.5, 1), Band(.peak, 300, -2.4, 0.8), Band(.highShelf, 8000, 3, 0.7)]),
        SoundPreset(id: "vocal", name: "Clear vocals", about: "Voices up front, less boom", preDb: 1, width: 1.08,
                    bands: [Band(.lowShelf, 90, -1.5, 0.75), Band(.peak, 300, -1.5, 0.9), Band(.peak, 2500, 2.6, 0.8), Band(.highShelf, 8000, 2, 0.7)]),
        SoundPreset(id: "original", name: "Original", about: "Exactly as it was released", preDb: 0, width: 1, bands: []),
    ]
}

/// Equaliser, stereo width, and a look-ahead limiter: it sees peaks 4 ms early and turns down
/// smoothly, so the boost never clips. "Original" only passes through the same short delay, untouched.
///
/// `process` runs on the audio thread, so it never allocates: everything is set aside up front.
final class SoundCore {
    /// A little under full scale, so phones don't clip when they convert the sound.
    static let ceiling = 0.891
    private static let most = 6     // filters a preset may have

    private let rate: Double
    private let look: Int
    private let release: Double
    private let delayL, delayR, gains, lowGain: UnsafeMutablePointer<Double>
    private let lowAt: UnsafeMutablePointer<Int>
    private let coef, state: UnsafeMutablePointer<Double>     // 5 and 4 numbers per filter; the last one is the side filter
    private var filters = 0
    private var at = 0, sum: Double, level = 1.0
    private var head = 0, count = 0, clock = 0
    private var pre = 1.0, extra = 0.0, plain = true

    init(rate: Double) {
        self.rate = rate
        look = max(8, Int(rate * 0.004))
        release = 1 - exp(-1 / (0.12 * rate))
        sum = Double(look)
        func room(_ n: Int, _ v: Double) -> UnsafeMutablePointer<Double> {
            let p = UnsafeMutablePointer<Double>.allocate(capacity: n)
            p.initialize(repeating: v, count: n)
            return p
        }
        delayL = room(look, 0)
        delayR = room(look, 0)
        gains = room(look, 1)
        lowGain = room(look + 2, 1)
        lowAt = UnsafeMutablePointer<Int>.allocate(capacity: look + 2)
        lowAt.initialize(repeating: 0, count: look + 2)
        coef = room((SoundCore.most + 1) * 5, 0)
        state = room((SoundCore.most + 1) * 4, 0)
    }

    deinit {
        for p in [delayL, delayR, gains, lowGain, coef, state] { p.deallocate() }
        lowAt.deallocate()
    }

    func use(_ p: SoundPreset) {
        plain = p.bands.isEmpty
        pre = pow(10, p.preDb / 20)
        extra = p.width - 1
        filters = 0
        for i in 0..<((SoundCore.most + 1) * 4) { state[i] = 0 }
        for b in p.bands where b.hz < rate * 0.45 && filters < SoundCore.most {
            shape(b, into: filters)
            filters += 1
        }
        highPass(180, into: SoundCore.most)
    }

    @inline(__always) private func filter(_ f: Int, _ x: Double, _ ch: Int) -> Double {
        let c = coef + f * 5, z = state + f * 4 + ch * 2
        let y = c[0] * x + z[0]
        z[0] = c[1] * x - c[3] * y + z[1]
        z[1] = c[2] * x - c[4] * y
        return y
    }

    /// Works on the samples in place. `right` is nil for mono; `step` is 2 when left and right are interleaved.
    func process(_ left: UnsafeMutablePointer<Float>, _ right: UnsafeMutablePointer<Float>?, frames: Int, step: Int = 1) {
        let slots = look + 2
        for n in 0..<frames {
            let i = n * step
            var l = Double(left[i]), r = right.map { Double($0[i]) } ?? l
            var wanted = 1.0
            if !plain {
                l *= pre
                r *= pre
                for f in 0..<filters {
                    l = filter(f, l, 0)
                    r = right == nil ? l : filter(f, r, 1)
                }
                if extra > 0 && right != nil {
                    let mid = (l + r) / 2, apart = (l - r) / 2
                    let wide = apart + filter(SoundCore.most, apart, 0) * extra
                    l = mid + wide
                    r = mid - wide
                }
                let peak = max(abs(l), abs(r))
                if peak > SoundCore.ceiling { wanted = SoundCore.ceiling / peak }
            }
            // the smallest gain wanted in the last `look` samples, as a queue that only ever rises
            while count > 0 && lowGain[(head + count - 1) % slots] >= wanted { count -= 1 }
            let end = (head + count) % slots
            lowGain[end] = wanted
            lowAt[end] = clock
            count += 1
            if lowAt[head] <= clock - look - 1 {
                head = (head + 1) % slots
                count -= 1
            }
            clock += 1
            let low = lowGain[head]
            level = low < level ? low : min(low, level + (1 - level) * release)
            sum += level - gains[at]
            gains[at] = level
            let outL = delayL[at], outR = delayR[at]
            delayL[at] = l
            delayR[at] = r
            at += 1
            if at == look {
                at = 0
                sum = 0     // clears what rounding has added up
                for k in 0..<look { sum += gains[k] }
            }
            let g = sum >= Double(look) - 1e-9 ? 1 : sum / Double(look)
            left[i] = Float(outL * g)
            right?[i] = Float(outR * g)
        }
    }

    // the standard "audio EQ cookbook" filters
    private func shape(_ b: SoundPreset.Band, into f: Int) {
        let a = pow(10, b.db / 40), w = 2 * Double.pi * b.hz / rate
        let c = cos(w), alpha = sin(w) / (2 * b.q)
        let r = 2 * a.squareRoot() * alpha, up = a + 1, down = a - 1
        switch b.curve {
        case .peak:
            put(f, 1 + alpha * a, -2 * c, 1 - alpha * a, 1 + alpha / a, -2 * c, 1 - alpha / a)
        case .lowShelf:
            let b0 = a * (up - down * c + r), b1 = 2 * a * (down - up * c), b2 = a * (up - down * c - r)
            put(f, b0, b1, b2, up + down * c + r, -2 * (down + up * c), up + down * c - r)
        case .highShelf:
            let b0 = a * (up + down * c + r), b1 = -2 * a * (down + up * c), b2 = a * (up + down * c - r)
            put(f, b0, b1, b2, up - down * c + r, 2 * (down - up * c), up - down * c - r)
        }
    }

    private func highPass(_ hz: Double, into f: Int) {
        let w = 2 * Double.pi * hz / rate, c = cos(w), alpha = sin(w) / (2 * 0.707)
        put(f, (1 + c) / 2, -(1 + c), (1 + c) / 2, 1 + alpha, -2 * c, 1 - alpha)
    }

    private func put(_ f: Int, _ b0: Double, _ b1: Double, _ b2: Double, _ a0: Double, _ a1: Double, _ a2: Double) {
        let c = coef + f * 5
        c[0] = b0 / a0
        c[1] = b1 / a0
        c[2] = b2 / a0
        c[3] = a1 / a0
        c[4] = a2 / a0
    }
}
