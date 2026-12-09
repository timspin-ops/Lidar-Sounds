import AVFoundation
import Foundation

// MARK: - Presets

struct AuralisPreset: Codable, Identifiable, Equatable, Sendable {
    var id: UUID = UUID()
    var name: String
    var modeRaw: String
    var engineRaw: String
    var scaleRaw: String
    var rootSemitone: Int
    var arpEnabled: Bool
    var echoAmount: Float
    var reverbAmount: Float
    var chorusAmount: Float
    var delayAmount: Float
    var tapeAmount: Float

    static let factoryPresets: [AuralisPreset] = [
        AuralisPreset(
            name: "Obsidian VA",
            modeRaw: SoundscapeMode.motionSonification.rawValue,
            engineRaw: SynthEngineType.analogSynth.rawValue,
            scaleRaw: MusicalScale.pentatonic.rawValue,
            rootSemitone: 0,
            arpEnabled: false,
            echoAmount: 0.36,
            reverbAmount: 0.54,
            chorusAmount: 0.38,
            delayAmount: 0.34,
            tapeAmount: 0.32
        ),
        AuralisPreset(
            name: "Juno Drift",
            modeRaw: SoundscapeMode.expression.rawValue,
            engineRaw: SynthEngineType.ambientPad.rawValue,
            scaleRaw: MusicalScale.major.rawValue,
            rootSemitone: 0,
            arpEnabled: false,
            echoAmount: 0.42,
            reverbAmount: 0.65,
            chorusAmount: 0.55,
            delayAmount: 0.30,
            tapeAmount: 0.35
        ),
        AuralisPreset(
            name: "Glass Harp",
            modeRaw: SoundscapeMode.dualHandTheremin.rawValue,
            engineRaw: SynthEngineType.physicalModeling.rawValue,
            scaleRaw: MusicalScale.lydian.rawValue,
            rootSemitone: 5,
            arpEnabled: false,
            echoAmount: 0.30,
            reverbAmount: 0.62,
            chorusAmount: 0.22,
            delayAmount: 0.48,
            tapeAmount: 0.18
        ),
        AuralisPreset(
            name: "Deep Drone",
            modeRaw: SoundscapeMode.motionSonification.rawValue,
            engineRaw: SynthEngineType.drone.rawValue,
            scaleRaw: MusicalScale.minor.rawValue,
            rootSemitone: 2,
            arpEnabled: false,
            echoAmount: 0.45,
            reverbAmount: 0.78,
            chorusAmount: 0.32,
            delayAmount: 0.28,
            tapeAmount: 0.45
        ),
        AuralisPreset(
            name: "Neon Arp",
            modeRaw: SoundscapeMode.theremin.rawValue,
            engineRaw: SynthEngineType.analogSynth.rawValue,
            scaleRaw: MusicalScale.pentatonic.rawValue,
            rootSemitone: 9,
            arpEnabled: true,
            echoAmount: 0.46,
            reverbAmount: 0.48,
            chorusAmount: 0.35,
            delayAmount: 0.46,
            tapeAmount: 0.25
        )
    ]
}

enum AuralisPresetStore {
    private static let key = "auralis.userPresets.v1"

    static func load() -> [AuralisPreset] {
        guard let data = UserDefaults.standard.data(forKey: key),
              let decoded = try? JSONDecoder().decode([AuralisPreset].self, from: data) else {
            return []
        }
        return decoded
    }

    static func save(_ presets: [AuralisPreset]) {
        if let data = try? JSONEncoder().encode(presets) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }
}

// MARK: - Zero-Allocation Stereo Audio Looper (8-second max loop)

final class AudioLoopRecorder: @unchecked Sendable {
    enum State: String, Equatable, Sendable {
        case idle = "IDLE"
        case recording = "REC"
        case playing = "PLAY"
        case overdubbing = "OVERDUB"
    }

    private let lock = UnfairLock()
    private let maxFrames: Int
    private var bufL: [Float]
    private var bufR: [Float]
    private var state: State = .idle
    private var writeIndex: Int = 0
    private var playIndex: Int = 0
    private var loopLength: Int = 0

    init(sampleRate: Double = 44100.0) {
        let frames = max(44100, Int(sampleRate * 8.0))
        self.maxFrames = frames
        self.bufL = [Float](repeating: 0, count: frames)
        self.bufR = [Float](repeating: 0, count: frames)
    }

    func currentState() -> State {
        lock.lock()
        let s = state
        lock.unlock()
        return s
    }

    @discardableResult
    func cycleAction() -> State {
        lock.lock()
        switch state {
        case .idle:
            writeIndex = 0
            playIndex = 0
            loopLength = 0
            state = .recording
        case .recording:
            if writeIndex >= 2048 {
                loopLength = writeIndex
                playIndex = 0
                state = .playing
            } else {
                loopLength = 0
                state = .idle
            }
        case .playing:
            state = .overdubbing
        case .overdubbing:
            state = .playing
        }
        let next = state
        lock.unlock()
        return next
    }

    @discardableResult
    func clear() -> State {
        lock.lock()
        state = .idle
        writeIndex = 0
        playIndex = 0
        loopLength = 0
        lock.unlock()
        return .idle
    }

    /// Real-time audio thread processing (zero heap allocations).
    func processAudio(
        frameCount: Int,
        left: UnsafeMutablePointer<Float>,
        right: UnsafeMutablePointer<Float>
    ) {
        guard lock.tryLock() else { return }
        defer { lock.unlock() }

        switch state {
        case .idle:
            return

        case .recording:
            for i in 0..<frameCount {
                if writeIndex < maxFrames {
                    bufL[writeIndex] = left[i]
                    bufR[writeIndex] = right[i]
                    writeIndex += 1
                } else {
                    loopLength = maxFrames
                    playIndex = 0
                    state = .playing
                    break
                }
            }

        case .playing:
            guard loopLength > 0 else { return }
            for i in 0..<frameCount {
                left[i] = tanhf(left[i] + bufL[playIndex] * 0.85)
                right[i] = tanhf(right[i] + bufR[playIndex] * 0.85)
                playIndex += 1
                if playIndex >= loopLength { playIndex = 0 }
            }

        case .overdubbing:
            guard loopLength > 0 else { return }
            for i in 0..<frameCount {
                let mixedL = tanhf(bufL[playIndex] * 0.90 + left[i])
                let mixedR = tanhf(bufR[playIndex] * 0.90 + right[i])
                bufL[playIndex] = mixedL
                bufR[playIndex] = mixedR
                left[i] = tanhf(left[i] + mixedL * 0.85)
                right[i] = tanhf(right[i] + mixedR * 0.85)
                playIndex += 1
                if playIndex >= loopLength { playIndex = 0 }
            }
        }
    }
}
