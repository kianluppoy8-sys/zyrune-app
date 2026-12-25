// Checks the sound engine on the build's Mac, before the app is built:
//   swiftc -O Sources/SoundCore.swift Sources/Mixer.swift Checks/main.swift -o check && ./check
import Foundation

func run(_ id: String, _ l: inout [Float], _ r: inout [Float], rate: Double) {
    let core = SoundCore(rate: rate)
    core.use(SoundPreset.all.first { $0.id == id }!)
    var at = 0, n = 700
    while at < l.count { // in uneven blocks, as a player hands them over
        let k = min(n, l.count - at)
        l.withUnsafeMutableBufferPointer { a in r.withUnsafeMutableBufferPointer { b in core.process(a.baseAddress! + at, b.baseAddress! + at, frames: k) } }
        at += k
        n = n == 700 ? 1131 : 700
    }
}

var failed = false
func expect(_ ok: Bool, _ what: String) {
    print(ok ? "ok   " : "FAIL ", what)
    if !ok { failed = true }
}

// written out in small steps: Apple's compiler gives up on long formulas
func tone(_ count: Int, _ each: (Double) -> Double) -> [Float] {
    var out: [Float] = []
    out.reserveCapacity(count)
    for i in 0..<count { out.append(Float(each(Double(i)))) }
    return out
}

let x: [Float] = tone(20000) { (i: Double) -> Double in sin(i * 0.05) * 0.999 }
var a = x, b = x
run("original", &a, &b, rate: 48000)
var same = true
for i in 192..<x.count {
    let was: Float = x[i - 192]
    if a[i] != was || b[i] != was { same = false }
}
expect(same, "original is untouched")

for p in SoundPreset.all where p.id != "original" {
    for rate in [44100.0, 48000.0] {
        let n = Int(rate) * 3
        let low: Double = 2 * Double.pi * 55 / rate, high: Double = 2 * Double.pi * 9000 / rate
        var l: [Float] = tone(n) { (i: Double) -> Double in
            let loud: Double = (Int(i) / 4000) % 3 == 0 ? 1.0 : 0.2
            let up: Bool = sin(i * low) > 0
            return up ? loud : -loud
        }
        var r: [Float] = tone(n) { (i: Double) -> Double in sin(i * high) }
        let started = Date()
        run(p.id, &l, &r, rate: rate)
        let took: Double = Date().timeIntervalSince(started)
        var peak: Float = 0
        for v in l { peak = max(peak, abs(v)) }
        for v in r { peak = max(peak, abs(v)) }
        let limit = Float(SoundCore.ceiling + 0.0001)
        expect(peak <= limit, "\(p.id) at \(Int(rate)) peaks at \(peak)")
        expect(peak > 0.5, "\(p.id) at \(Int(rate)) is heard")
        expect(took < 1, "\(p.id) keeps up: \(took) s for 3 s of sound")
    }
}
// the mixer: a voice in the middle, a bass under it, a guitar on one side
func level(_ s: [Float], _ hz: Double) -> Double {
    var c: Double = 0, d: Double = 0
    let turn: Double = 2 * Double.pi * hz / 48000
    for i in (s.count - 48000)..<s.count {
        let v = Double(s[i]), a: Double = turn * Double(i)
        c += v * cos(a)
        d += v * sin(a)
    }
    return 2 * (c * c + d * d).squareRoot() / 48000
}

func mixed(_ voice: Float, _ music: Float) -> ([Float], Double) {
    let third: Double = 0.3, turn: Double = 2 * Double.pi / 48000
    var r: [Float] = tone(144000) { (i: Double) -> Double in
        let sung: Double = third * sin(turn * 600 * i)
        let bass: Double = third * sin(turn * 60 * i)
        return sung + bass
    }
    let guitar: [Float] = tone(144000) { (i: Double) -> Double in third * sin(turn * 900 * i) }
    var l: [Float] = []
    for i in 0..<r.count { l.append(r[i] + guitar[i]) }
    let mixer = Mixer(rate: 48000)
    mixer.use(voice: voice, music: music)
    let started = Date()
    var at = 0
    while at < l.count {
        let k = min(1131, l.count - at)
        l.withUnsafeMutableBufferPointer { a in r.withUnsafeMutableBufferPointer { b in mixer.process(a.baseAddress! + at, b.baseAddress! + at, frames: k) } }
        at += k
    }
    return (l, Date().timeIntervalSince(started))
}

let (band, tookBand) = mixed(0, 1)
expect(level(band, 600) < 0.04, "music only: the voice is gone, \(level(band, 600)) of 0.3")
expect(level(band, 60) > 0.28, "music only: the bass stays")
expect(level(band, 900) > 0.26, "music only: the guitar stays")
expect(tookBand < 1, "the mixer keeps up: \(tookBand) s for 3 s of sound")
let (singer, _) = mixed(1, 0)
expect(level(singer, 600) > 0.25, "vocals only: the voice stays")
expect(level(singer, 60) < 0.01 && level(singer, 900) < 0.03, "vocals only: the rest is gone")
exit(failed ? 1 : 0)
