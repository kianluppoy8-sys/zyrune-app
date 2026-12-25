import Foundation

/// Turns the singing or the music down while a song plays. Voices are mixed to the middle of the stereo
/// picture and hold their notes, so in every slice of time and pitch it takes what is the same on both
/// sides, leaving out short hits (drums) and everything under the voice (bass). What's left is the music.
/// A good guess rather than the studio's own tracks: echoes and backing singers on the sides stay in the music.
///
/// With the mix off it only remembers the last moments of sound and changes nothing. `process` runs on
/// the audio thread, so it never allocates. The same maths as the Android app's Mixer.kt: change them together.
final class Mixer {
    private static let bits = 12
    private static let n = 4096
    private static let hop = 1024
    private static let ahead = 3            // frames looked into the future
    private static let frames = 7
    private static let near = 8
    private static let keep = 0.55
    private static let ring = 32768
    /// How many samples the sound comes later while the mix is on: about 0.15 s.
    static let late = 7168

    private typealias Doubles = UnsafeMutablePointer<Double>
    private typealias Floats = UnsafeMutablePointer<Float>

    private let rate: Double
    private let top: Int                    // no voice above this slice
    private let wide: Int                   // slices kept for each frame
    private let inL, inR, voice: Floats
    private let window, turnRe, turnIm, re, im, band: Doubles
    private let swap: UnsafeMutablePointer<Int>
    // the middle of the last few frames, one after another: its spectrum, its size, and how alike the sides were
    private let midRe, midIm, size, alike: Doubles
    private let both, all, bothNow, allNow, few, close: Doubles
    private var at = Mixer.ring             // the sample being written
    private var frame = 0
    private var running = false
    private var wet = 0.0, voiceGain = 1.0, musicGain = 1.0
    private var wantVoice = 1.0, wantMusic = 1.0

    private var on: Bool { wantVoice < 0.995 || wantMusic < 0.995 }

    init(rate: Double) {
        self.rate = rate
        let n = Mixer.n
        top = min(n / 2 - 1, Int(15000 * Double(n) / rate))
        wide = top + 1
        func doubles(_ count: Int) -> Doubles {
            let p = Doubles.allocate(capacity: count)
            p.initialize(repeating: 0, count: count)
            return p
        }
        func floats(_ count: Int) -> Floats {
            let p = Floats.allocate(capacity: count)
            p.initialize(repeating: 0, count: count)
            return p
        }
        inL = floats(Mixer.ring)
        inR = floats(Mixer.ring)
        voice = floats(Mixer.ring)
        window = doubles(n)
        turnRe = doubles(n / 2)
        turnIm = doubles(n / 2)
        re = doubles(n)
        im = doubles(n)
        band = doubles(wide)
        swap = UnsafeMutablePointer<Int>.allocate(capacity: n)
        swap.initialize(repeating: 0, count: n)
        midRe = doubles(wide * Mixer.frames)
        midIm = doubles(wide * Mixer.frames)
        size = doubles(wide * Mixer.frames)
        alike = doubles(wide * Mixer.frames)
        both = doubles(wide)
        all = doubles(wide)
        bothNow = doubles(wide)
        allNow = doubles(wide)
        few = doubles(Mixer.frames)
        close = doubles(2 * Mixer.near + 1)
        let circle: Double = 2 * Double.pi / Double(n)
        for i in 0..<n {
            let wave: Double = cos(circle * Double(i))
            window[i] = (0.5 - 0.5 * wave).squareRoot()
            var left = i, turned = 0
            for _ in 0..<Mixer.bits {
                turned = turned * 2 + left % 2
                left /= 2
            }
            swap[i] = turned
        }
        for i in 0..<(n / 2) {
            turnRe[i] = cos(circle * Double(i))
            turnIm[i] = -sin(circle * Double(i))
        }
        for k in 0..<wide {
            let hz: Double = Double(k) * rate / Double(n)
            let rise: Double = Mixer.smooth(hz, 110, 190)
            let fall: Double = Mixer.smooth(hz, 11000, 15000)
            band[k] = rise * (1 - fall)
        }
    }

    deinit {
        for p in [inL, inR, voice] { p.deallocate() }
        for p in [window, turnRe, turnIm, re, im, band, midRe, midIm, size, alike] { p.deallocate() }
        for p in [both, all, bothNow, allNow, few, close] { p.deallocate() }
        swap.deallocate()
    }

    func use(voice: Float, music: Float) {
        wantVoice = Double(voice)
        wantMusic = Double(music)
    }

    /// Forget what came before: the song jumped to another place.
    func reset() {
        for i in 0..<Mixer.ring {
            inL[i] = 0
            inR[i] = 0
            voice[i] = 0
        }
        at = Mixer.ring
        running = false
        wet = 0
    }

    /// Works on the samples in place. `right` is nil for mono; `step` is 2 when left and right are interleaved.
    func process(_ left: UnsafeMutablePointer<Float>, _ right: UnsafeMutablePointer<Float>?, frames: Int, step: Int = 1) {
        if on && !running { start() }
        let mask = Mixer.ring - 1
        let fade: Double = 1 / (0.04 * rate)
        let glide: Double = 1 / (0.02 * rate)
        for f in 0..<frames {
            let i = f * step
            let l: Float = left[i]
            var r: Float = l
            if let right { r = right[i] }
            inL[at & mask] = l
            inR[at & mask] = r
            if running {
                wet = on ? min(1, wet + fade) : wet - fade
                if wet <= 0 {
                    wet = 0
                    running = false
                } else {
                    voiceGain += (wantVoice - voiceGain) * glide
                    musicGain += (wantMusic - musicGain) * glide
                    let then = (at - Mixer.late) & mask
                    let v: Double = (voiceGain - musicGain) * Double(voice[then])
                    let newL: Double = Double(inL[then]) * musicGain + v
                    let newR: Double = Double(inR[then]) * musicGain + v
                    let dry: Double = 1 - wet
                    left[i] = Float(Double(l) * dry + newL * wet)
                    if let right { right[i] = Float(Double(r) * dry + newR * wet) }
                }
            }
            at += 1
            if running && at % Mixer.hop == 0 { take(at) }
        }
    }

    /// Works through the last moments first, so the mix is there at once.
    private func start() {
        running = true
        wet = 0
        voiceGain = wantVoice
        musicGain = wantMusic
        for i in 0..<Mixer.ring { voice[i] = 0 }
        for k in 0..<wide {
            both[k] = 0
            all[k] = 0
        }
        for k in 0..<(wide * Mixer.frames) { size[k] = 0 }
        frame = 0
        let last = at - at % Mixer.hop
        var k = 11
        while k >= 0 {
            take(last - k * Mixer.hop)
            k -= 1
        }
    }

    /// Takes in the `n` samples before `end`, then finds the voice in the frame `ahead` back from it.
    private func take(_ end: Int) {
        let n = Mixer.n, mask = Mixer.ring - 1
        for i in 0..<n {
            let s = (end - n + i) & mask, o = swap[i]
            re[o] = Double(inL[s]) * window[i]
            im[o] = Double(inR[s]) * window[i]
        }
        transform()
        let slot = (frame % Mixer.frames) * wide
        for k in 0..<wide {
            // both sides went through one transform: take them apart
            let o = (n - k) & (n - 1)
            let lr: Double = (re[k] + re[o]) / 2
            let li: Double = (im[k] - im[o]) / 2
            let rr: Double = (im[k] + im[o]) / 2
            let ri: Double = (re[o] - re[k]) / 2
            let mr: Double = (lr + rr) / 2
            let mi: Double = (li + ri) / 2
            midRe[slot + k] = mr
            midIm[slot + k] = mi
            size[slot + k] = (mr * mr + mi * mi).squareRoot()
            bothNow[k] = lr * rr + li * ri
            let powerL: Double = lr * lr + li * li
            let powerR: Double = rr * rr + ri * ri
            allNow[k] = (powerL + powerR) / 2
        }
        let keep = Mixer.keep, fresh = 1 - Mixer.keep
        for k in 0..<wide {
            let a = max(0, k - 1), b = min(top, k + 1)
            let nowBoth: Double = (bothNow[a] + 2 * bothNow[k] + bothNow[b]) / 4
            let nowAll: Double = (allNow[a] + 2 * allNow[k] + allNow[b]) / 4
            both[k] = keep * both[k] + fresh * nowBoth
            all[k] = keep * all[k] + fresh * nowAll
            let share: Double = both[k] / (all[k] + 1e-12)
            alike[slot + k] = Mixer.smooth(share, 0.35, 0.9)
        }
        frame += 1
        if frame > Mixer.ahead {
            let back = (frame - 1 - Mixer.ahead) % Mixer.frames
            find(back * wide, from: end - Mixer.ahead * Mixer.hop - n)
        }
    }

    /// Adds the voice of one frame, which begins at sample `from`, to `voice`.
    private func find(_ slot: Int, from: Int) {
        let n = Mixer.n, mask = Mixer.ring - 1, near = Mixer.near
        // taking the voice out leans towards catching all of it; keeping only the voice leans the other way
        let lean: Double = wantVoice < wantMusic ? 0.45 : 0.75
        for i in 0..<n {
            re[i] = 0
            im[i] = 0
        }
        let sizes = size + slot
        for j in 0...(2 * near) { close[j] = sizes[abs(j - near)] }
        sort(close, 2 * near + 1)
        for k in 0..<wide {
            if k > 0 {
                let next = k + near <= top ? k + near : 2 * top - k - near
                swapNear(sizes[abs(k - 1 - near)], sizes[next])
            }
            let m: Double = band[k] * alike[slot + k]
            if m < 1e-4 { continue }
            for f in 0..<Mixer.frames { few[f] = size[f * wide + k] }
            sort(few, Mixer.frames)
            let held: Double = few[Mixer.frames / 2]    // stays through time: a note
            let hit: Double = close[near] * lean        // spread over pitch: a drum
            let h: Double = held * held * held
            let d: Double = hit * hit * hit
            let g: Double = m * h / (h + d + 1e-18)
            // the inverse is the forward transform with its input mirrored
            let a = swap[k], b = swap[(n - k) & (n - 1)]
            let x: Double = midRe[slot + k] * g
            let y: Double = midIm[slot + k] * g
            re[a] = x
            im[a] = -y
            re[b] = x
            im[b] = y
        }
        transform()
        for i in (n - Mixer.hop)..<n { voice[(from + i) & mask] = 0 }
        let scale: Double = 1 / (2 * Double(n))
        for i in 0..<n {
            let s = (from + i) & mask
            let add: Double = re[i] * window[i] * scale
            voice[s] = Float(Double(voice[s]) + add)
        }
    }

    private func sort(_ p: UnsafeMutablePointer<Double>, _ count: Int) {
        for i in 1..<count {
            let x: Double = p[i]
            var j = i
            while j > 0 && p[j - 1] > x {
                p[j] = p[j - 1]
                j -= 1
            }
            p[j] = x
        }
    }

    /// Keeps `close` in order while one size leaves and another comes in.
    private func swapNear(_ out: Double, _ into: Double) {
        let last = 2 * Mixer.near
        var i = 0
        while i < last && close[i] < out { i += 1 }
        while i < last && close[i + 1] < into {
            close[i] = close[i + 1]
            i += 1
        }
        while i > 0 && close[i - 1] > into {
            close[i] = close[i - 1]
            i -= 1
        }
        close[i] = into
    }

    /// In place, on numbers already put in swapped order.
    private func transform() {
        let n = Mixer.n
        var half = 1
        while half < n {
            let jump = n / (2 * half)
            var a = 0
            while a < n {
                var t = 0
                for i in a..<(a + half) {
                    let j = i + half
                    let c: Double = turnRe[t], s: Double = turnIm[t]
                    let x: Double = re[j] * c - im[j] * s
                    let y: Double = re[j] * s + im[j] * c
                    re[j] = re[i] - x
                    im[j] = im[i] - y
                    re[i] += x
                    im[i] += y
                    t += jump
                }
                a += 2 * half
            }
            half *= 2
        }
    }

    private static func smooth(_ x: Double, _ a: Double, _ b: Double) -> Double {
        let y: Double = min(1, max(0, (x - a) / (b - a)))
        return y * y * (3 - 2 * y)
    }
}
