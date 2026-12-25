import AVFoundation
import MediaToolbox
import SwiftUI

/// The sound picked in Settings. `index` is what the audio thread reads: one number, so it needs no lock.
@MainActor
final class SoundStore: ObservableObject {
    static let shared = SoundStore()
    nonisolated(unsafe) static var index = 0
    nonisolated(unsafe) static var voice: Float = 1
    nonisolated(unsafe) static var music: Float = 1
    @Published private(set) var picked: String
    /// Singing against music, 0 to 1. Not kept: the app always opens with songs as they are.
    @Published var voiceLevel: Float = 1 { didSet { SoundStore.voice = voiceLevel } }
    @Published var musicLevel: Float = 1 { didSet { SoundStore.music = musicLevel } }
    var mixing: Bool { voiceLevel < 0.995 || musicLevel < 0.995 }

    private init() {
        let id = UserDefaults.standard.string(forKey: "sound") ?? "premium"
        picked = id
        SoundStore.index = SoundPreset.all.firstIndex { $0.id == id } ?? 0
    }

    var preset: SoundPreset { SoundPreset.all.first { $0.id == picked } ?? SoundPreset.all[0] }

    func pick(_ p: SoundPreset) {
        picked = p.id
        UserDefaults.standard.set(p.id, forKey: "sound")
        SoundStore.index = SoundPreset.all.firstIndex { $0.id == p.id } ?? 0
    }
}

/// Puts Mixer and SoundCore between AVPlayer and the speaker.
enum SoundTap {
    /// What one song's tap keeps while it plays.
    private final class Keeper {
        var core: SoundCore?
        var mixer: Mixer?
        var using = -1
        var apart = true        // left and right in separate buffers, or interleaved
        var channels = 0
    }

    /// The mix for a song, or nil if it can't be tapped: the song then simply plays as it is.
    static func mix(for asset: AVAsset) async -> AVAudioMix? {
        guard let track = try? await asset.loadTracks(withMediaType: .audio).first else { return nil }
        var calls = MTAudioProcessingTapCallbacks(
            version: kMTAudioProcessingTapCallbacksVersion_0,
            clientInfo: UnsafeMutableRawPointer(Unmanaged.passRetained(Keeper()).toOpaque()),
            init: { _, info, storage in storage.pointee = info },
            finalize: { tap in Unmanaged<Keeper>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).release() },
            prepare: { tap, _, format in
                let k = Unmanaged<Keeper>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).takeUnretainedValue()
                let f = format.pointee
                let float = f.mFormatFlags & kAudioFormatFlagIsFloat != 0 && f.mBitsPerChannel == 32
                k.channels = Int(f.mChannelsPerFrame)
                k.apart = f.mFormatFlags & kAudioFormatFlagIsNonInterleaved != 0
                k.core = float && (1...2).contains(k.channels) ? SoundCore(rate: f.mSampleRate) : nil
                k.mixer = k.core == nil ? nil : Mixer(rate: f.mSampleRate)
                k.using = -1
            },
            unprepare: { _ in },
            process: { tap, frames, _, buffers, got, flags in
                guard MTAudioProcessingTapGetSourceAudio(tap, frames, buffers, flags, nil, got) == noErr else { return }
                let k = Unmanaged<Keeper>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).takeUnretainedValue()
                guard let core = k.core, let mixer = k.mixer else { return }
                if UInt32(flags.pointee) & UInt32(kMTAudioProcessingTapFlag_StartOfStream) != 0 { mixer.reset() }     // a new song, or a jump inside it
                mixer.use(voice: SoundStore.voice, music: SoundStore.music)
                let pick = SoundStore.index
                if pick != k.using {
                    k.using = pick
                    core.use(SoundPreset.all[pick])
                }
                let list = UnsafeMutableAudioBufferListPointer(buffers), n = got.pointee
                guard let first = list.first?.mData?.assumingMemoryBound(to: Float.self), n > 0 else { return }
                if k.channels == 1 {
                    mixer.process(first, nil, frames: n)
                    core.process(first, nil, frames: n)
                } else if k.apart {
                    guard list.count > 1, let second = list[1].mData?.assumingMemoryBound(to: Float.self) else { return }
                    mixer.process(first, second, frames: n)
                    core.process(first, second, frames: n)
                } else {
                    mixer.process(first, first + 1, frames: n, step: 2)
                    core.process(first, first + 1, frames: n, step: 2)
                }
            }
        )
        // newer versions of Apple's kit hand the tap over directly, older ones wrapped
        #if compiler(>=6.2)
        var tap: MTAudioProcessingTap?
        #else
        var tap: Unmanaged<MTAudioProcessingTap>?
        #endif
        guard MTAudioProcessingTapCreate(kCFAllocatorDefault, &calls, kMTAudioProcessingTapCreationFlag_PostEffects, &tap) == noErr, let made = tap else { return nil }
        let input = AVMutableAudioMixInputParameters(track: track)
        #if compiler(>=6.2)
        input.audioTapProcessor = made
        #else
        input.audioTapProcessor = made.takeRetainedValue()
        #endif
        let mix = AVMutableAudioMix()
        mix.inputParameters = [input]
        return mix
    }
}
