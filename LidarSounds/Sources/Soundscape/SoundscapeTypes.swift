import Foundation
import simd

// MARK: - Spatial Soundscape Modes

enum SoundscapeMode: String, CaseIterable, Identifiable, Sendable {
    case motionSonification = "Motion"
    case multiLayer = "Layers"
    case theremin = "Theremin"
    case dualHandTheremin = "Dual Hand"
    case environmentalOrchestra = "Orchestra"
    case expression = "Expression"

    var id: String { rawValue }

    var shortLabel: String {
        switch self {
        case .motionSonification: return "MOTION"
        case .multiLayer: return "LAYERS"
        case .theremin: return "THEREMIN"
        case .dualHandTheremin: return "HANDS"
        case .environmentalOrchestra: return "ORCHESTRA"
        case .expression: return "EXPRESS"
        }
    }

    var subtitle: String {
        switch self {
        case .motionSonification: return "Motion speed & energy turned into evolving multi-layer sound"
        case .multiLayer: return "5 spatial zones driving pads, strings, bass & particles"
        case .theremin: return "Close-range 1 ft aerial pitch & volume (auto-flips upside down)"
        case .dualHandTheremin: return "Each hand controls its own sound channel: depth for pitch, height for level"
        case .environmentalOrchestra: return "Conduct walls, furniture & people like a living orchestra"
        case .expression: return "TrueDepth face & body expression into evolving ambient music"
        }
    }

    var iconName: String {
        switch self {
        case .motionSonification: return "waveform.path.ecg"
        case .multiLayer: return "square.stack.3d.up.fill"
        case .theremin: return "hand.raised.fill"
        case .dualHandTheremin: return "hands.sparkles.fill"
        case .environmentalOrchestra: return "pianokeys"
        case .expression: return "face.smiling.inverse"
        }
    }
}

enum TerrainVisualStyle: String, CaseIterable, Identifiable, Sendable {
    case mountains = "Mountains"
    case waves = "Waves"
    case digitalTerrain = "Terrain"
    case off = "Orb Only"

    var id: String { rawValue }

    var iconName: String {
        switch self {
        case .mountains: return "mountain.2.fill"
        case .waves: return "water.waves"
        case .digitalTerrain: return "square.grid.3x3.topleft.filled"
        case .off: return "circle.dashed"
        }
    }

    var next: TerrainVisualStyle {
        let all = Self.allCases
        let idx = all.firstIndex(of: self) ?? 0
        return all[(idx + 1) % all.count]
    }
}

enum SensorSourceMode: String, CaseIterable, Identifiable, Hashable, Sendable {
    case frontTrueDepth = "FRONT"
    case rearLiDAR = "REAR LIDAR"
    var id: String { rawValue }
}

enum ExpressionCameraSource: String, CaseIterable, Identifiable, Sendable {
    case frontTrueDepth = "TrueDepth Face"
    case rearPerson = "Point at Person"

    var id: String { rawValue }
}

enum BodyStance: String, Equatable, Sendable {
    case calm = "Grounded"
    case wideWings = "Wide Horizon"
    case skyward = "Skyward Lift"
    case conductor = "Rhythmic Stance"
    case asymmetric = "Dynamic Diagonal"
}

struct BodyPoseAngles: Equatable, Sendable {
    var valid: Bool = false
    var leftArmToBodyDeg: Float = 0
    var rightArmToBodyDeg: Float = 0
    var leftElbowBendDeg: Float = 180
    var rightElbowBendDeg: Float = 180
    var stance: BodyStance = .calm
    /// Positive = Left -> Right horizontal swipe velocity; Negative = Right -> Left
    var swipeVelocityX: Float = 0
}

struct BodySkeletonJoints: Equatable, Sendable {
    var neck: SIMD2<Float>?
    var root: SIMD2<Float>?
    var leftShoulder: SIMD2<Float>?
    var leftElbow: SIMD2<Float>?
    var leftWrist: SIMD2<Float>?
    var leftHip: SIMD2<Float>?
    var rightShoulder: SIMD2<Float>?
    var rightElbow: SIMD2<Float>?
    var rightWrist: SIMD2<Float>?
    var rightHip: SIMD2<Float>?
}

struct ExpressionState: Equatable, Sendable {
    var detected: Bool = false
    var faceTracked: Bool = false
    var bodyTracked: Bool = false
    var source: ExpressionCameraSource = .frontTrueDepth
    var smileAmount: Float = 0
    var frownAmount: Float = 0
    var mouthOpenAmount: Float = 0
    var browRaiseAmount: Float = 0
    var eyeOpenness: Float = 1
    var leftEyeOpenness: Float = 1
    var rightEyeOpenness: Float = 1
    var leftBrowRaise: Float = 0
    var rightBrowRaise: Float = 0
    var leftBrowTracked: Bool = false
    var rightBrowTracked: Bool = false
    var eyesTracked: Bool = false
    var headTilt: Float = 0
    var jawOpen: Float = 0
    var blinkLeft: Float = 0
    var blinkRight: Float = 0
    var noseWrinkle: Float = 0
    var cheekRaise: Float = 0
    var headYaw: Float = 0
    var headPitch: Float = 0
    var distanceMeters: Float = 0.55
    var armSpread: Float = 0
    var armHeight: Float = 0.5
    /// 0.0 = low / floor crouch, 1.0 = reaching high overhead
    var reachHeight: Float = 0.5
    /// -1.0 = far left of frame, +1.0 = far right of frame
    var horizontalPos: Float = 0.0
    var bodyEnergy: Float = 0
    /// Independent limb tracking (0...1) & foot-stomp triggers for rear-camera body mode
    var leftArmHeight: Float = 0
    var rightArmHeight: Float = 0
    var leftLegLift: Float = 0
    var rightLegLift: Float = 0
    var leftStompID: UInt32 = 0
    var leftStompVelocity: Float = 0
    var rightStompID: UInt32 = 0
    var rightStompVelocity: Float = 0
    var moodLabel: String = "Listening…"
    var poseAngles = BodyPoseAngles()
    var skeleton = BodySkeletonJoints()

    func value(for control: ExpressionControl) -> Float {
        switch control {
        case .smile: return smileAmount
        case .frown: return frownAmount
        case .mouth: return mouthOpenAmount
        case .leftBrow: return leftBrowRaise
        case .rightBrow: return rightBrowRaise
        case .leftEye: return leftEyeOpenness
        case .rightEye: return rightEyeOpenness
        case .headTiltLeft: return max(0, -headTilt)
        case .headTiltRight: return max(0, headTilt)
        case .reach: return reachHeight
        case .armSpread: return armSpread
        case .horizontal: return max(0, min(1, 0.5 + 0.5 * horizontalPos))
        }
    }
}

enum ExpressionControl: String, CaseIterable, Identifiable, Hashable, Sendable {
    case smile = "Smile"
    case frown = "Frown"
    case mouth = "Mouth open"
    case leftBrow = "Left brow"
    case rightBrow = "Right brow"
    case leftEye = "Left eye"
    case rightEye = "Right eye"
    case headTiltLeft = "Head tilt left"
    case headTiltRight = "Head tilt right"
    case reach = "Reach height"
    case armSpread = "Arms apart"
    case horizontal = "Position left / right"

    var id: String { rawValue }

    var isBodyControl: Bool {
        switch self {
        case .reach, .armSpread, .horizontal, .headTiltLeft, .headTiltRight:
            return true
        default:
            return false
        }
    }

    var isBrowControl: Bool {
        self == .leftBrow || self == .rightBrow
    }

    var defaultRange: ExpressionCalibrationRange {
        switch self {
        case .smile: return ExpressionCalibrationRange(neutral: 0.02, active: 0.55)
        case .frown: return ExpressionCalibrationRange(neutral: 0.02, active: 0.60)
        case .mouth: return ExpressionCalibrationRange(neutral: 0.02, active: 0.60)
        case .leftBrow, .rightBrow: return ExpressionCalibrationRange(neutral: 0.02, active: 0.50)
        case .leftEye, .rightEye: return ExpressionCalibrationRange(neutral: 0.0, active: 1.0)
        case .headTiltLeft, .headTiltRight: return ExpressionCalibrationRange(neutral: 0.0, active: 0.45)
        case .reach: return ExpressionCalibrationRange(neutral: 0.0, active: 1.0)
        case .armSpread: return ExpressionCalibrationRange(neutral: 0.0, active: 1.0)
        case .horizontal: return ExpressionCalibrationRange(neutral: 0.0, active: 1.0)
        }
    }
}

struct ExpressionCalibrationRange: Equatable, Sendable {
    var neutral: Float
    var active: Float
}

// MARK: - Sweeping-Filter Arpeggiator

enum ArpPattern: String, CaseIterable, Identifiable, Hashable, Sendable {
    case up = "Up"
    case down = "Down"
    case upDown = "Up/Down"
    case counterpoint = "Counterpoint"
    case callAndResponse = "Call & Response"
    case shimmer = "Shimmer"
    case sparkle = "Sparkle"
    case acid303 = "Acid 303"
    case tranceGate = "Trance Gate"
    case technoRumble = "Techno Pulse"
    case polyrhythm = "Polyrhythm 5/7"
    case evolvingLead = "Evolving EDM"
    case acidBounce = "Acid Bounce"
    case spaceCascade = "Space Cascade"

    var id: String { rawValue }
}

enum SoundDestination: String, CaseIterable, Identifiable, Hashable, Sendable {
    case all = "All sounds"
    case sound1 = "Sound 1"
    case sound2 = "Sound 2"
    case sound3 = "Sound 3"
    case sound4 = "Sound 4"

    var id: String { rawValue }

    var voiceIndex: Int? {
        switch self {
        case .all: return nil
        case .sound1: return 0
        case .sound2: return 1
        case .sound3: return 2
        case .sound4: return 3
        }
    }

    func includes(voiceIndex: Int) -> Bool {
        if self == .all { return true }
        guard let destinationIndex = self.voiceIndex else { return false }
        return destinationIndex == voiceIndex
    }
}

struct ArpeggiatorConfig: Equatable, Sendable {
    var enabled: Bool = true
    var interplayEnabled: Bool = false
    var pattern: ArpPattern = .acid303
    var noteCount: Int = 4
    var soundDestination: SoundDestination = .all
    var bpm: Float = 128.0
    var engine: SynthEngineType = .analogSynth
    var volume: Float = 0.78
    var filterSweepRateHz: Float = 0.06
    var filterSweepDepth: Float = 0.72
    var filterResonance: Float = 0.56
    var filterCutoffHz: Float = 520.0
    var octaveSpan: Int = 2
    var acidSlideEnabled: Bool = true
    var evolveAmount: Float = 0.85
    var swing: Float = 0.08
}

struct SynthVoiceConfig: Identifiable, Equatable, Sendable {
    let id: Int
    let name: String
    var engine: SynthEngineType
    var enabled: Bool
    var volume: Float
    var octaveOffset: Int
    var chordDegree: Int
    var arpeggiatorEnabled: Bool
    var arpeggiatorPattern: ArpPattern
    var arpeggiatorBPM: Float
    var magicArpeggiatorEnabled: Bool = true
    var expressionGate: ExpressionControl? = nil
    var expressionGateWhenAbove: Bool = true
    var expressionGateThreshold: Float = 0.5

    static let defaultVoices: [SynthVoiceConfig] = [
        SynthVoiceConfig(id: 0, name: "LEAD", engine: .analogSynth, enabled: true, volume: 0.36, octaveOffset: -1, chordDegree: 0, arpeggiatorEnabled: false, arpeggiatorPattern: .up, arpeggiatorBPM: 108),
        SynthVoiceConfig(id: 1, name: "THIRD", engine: .ambientPad, enabled: true, volume: 0.24, octaveOffset: -1, chordDegree: 1, arpeggiatorEnabled: false, arpeggiatorPattern: .upDown, arpeggiatorBPM: 108),
        SynthVoiceConfig(id: 2, name: "FIFTH", engine: .physicalModeling, enabled: false, volume: 0.16, octaveOffset: 0, chordDegree: 2, arpeggiatorEnabled: false, arpeggiatorPattern: .shimmer, arpeggiatorBPM: 108),
        SynthVoiceConfig(id: 3, name: "SHIMMER", engine: .bell, enabled: false, volume: 0.10, octaveOffset: 1, chordDegree: 4, arpeggiatorEnabled: false, arpeggiatorPattern: .sparkle, arpeggiatorBPM: 108)
    ]
}

enum SynthVibe: String, CaseIterable, Identifiable, Sendable {
    case warm = "Warm"
    case space = "Space"
    case glass = "Glass"
    case pulse = "Pulse"
    case acid = "Acid"
    case dream = "Dream"

    var id: String { rawValue }
}

enum SensorResponseRate: String, CaseIterable, Identifiable, Sendable {
    case slow = "Slow"
    case medium = "Med"
    case fast = "Fast"

    var id: String { rawValue }

    var handScanInterval: TimeInterval {
        switch self {
        case .slow: return 0.085
        case .medium: return 0.055
        case .fast: return 0.033
        }
    }

    var smoothingRetention: Float {
        switch self {
        case .slow: return 0.78
        case .medium: return 0.68
        case .fast: return 0.52
        }
    }

    var midiRateHz: Int {
        switch self {
        case .slow: return 10
        case .medium: return 20
        case .fast: return 30
        }
    }
}

struct ArpStepEvaluation: Sendable {
    let frequencyHz: Float
    let cutoffHz: Float
    let resonance: Float
    let stepIndex: UInt32
    let gateGain: Float
    let glideRate: Float
    let isAccent: Bool
    let isSlide: Bool
    let isRest: Bool
}

enum ArpeggiatorEngine {
    static func evaluate(
        at timestamp: TimeInterval,
        config: ArpeggiatorConfig,
        chord: ChordVoicing,
        motionMod: Float,
        elbowSharpness: Float
    ) -> (frequencyHz: Float, cutoffHz: Float, stepIndex: UInt32, gateGain: Float) {
        let step = evaluateStep(
            at: timestamp,
            config: config,
            chord: chord,
            voiceIndex: 0,
            interplay: false,
            motionMod: motionMod,
            expressionMod: elbowSharpness
        )
        return (step.frequencyHz, step.cutoffHz, step.stepIndex, step.gateGain)
    }

    static func evaluateStep(
        at timestamp: TimeInterval,
        config: ArpeggiatorConfig,
        chord: ChordVoicing,
        voiceIndex: Int = 0,
        interplay: Bool = false,
        motionMod: Float = 0,
        expressionMod: Float = 0
    ) -> ArpStepEvaluation {
        // Keep BPM strictly locked to config.bpm so face/expression movement never
        // multiplies session timestamp and causes chaotic step jumps or resets.
        let bpm = max(55.0, min(195.0, config.bpm))
        let stepsPerSec = Double(bpm / 60.0) * 4.0 // true 16th-note EDM clock
        let phaseOffset = interplay ? Double(voiceIndex) * 0.5 : 0.0
        let rawStepPos = max(0.0, timestamp * stepsPerSec + phaseOffset)
        let stepInt = Int(floor(rawStepPos))
        let frac = Float(rawStepPos - floor(rawStepPos))
        let swingOffset: Float = (stepInt % 2 == 1) ? max(0, min(0.35, config.swing)) : 0.0
        let stepFrac = max(0.0, min(1.0, (frac - swingOffset) / max(0.35, 1.0 - swingOffset)))

        // Build multi-octave melodic ladder (root, 3rd, 5th, 7th, 9th, 11th across 1...3 octaves)
        let octSpan = max(1, min(3, config.octaveSpan))
        // Lower, lush octave range (baseOct = 2) so arpeggios stay warm & full, never piercing
        let baseOct = voiceIndex == 0 ? 2 : (voiceIndex == 1 ? 2 : 3)
        let count = max(1, chord.chordIntervals.count)
        var notes: [Float] = []
        notes.reserveCapacity(18)
        for octOffset in 0..<octSpan {
            for deg in 0..<min(5, count) {
                notes.append(HarmonicProgressionEngine.chordFrequency(chord: chord, degreeIndex: deg, octave: baseOct + octOffset))
            }
        }
        let usableCount = config.noteCount <= 1 ? 1 : max(2, min(notes.count, config.noteCount * octSpan))
        notes = Array(notes.prefix(usableCount))
        if notes.isEmpty { notes = [130.81, 196.0, 261.63, 329.63] }
        let len = notes.count

        let step16 = stepInt % 16
        let step32 = stepInt % 32
        let barIndex = stepInt / 16
        let evolve = max(0, min(1, config.evolveAmount))

        // Generative high-development bar mutation offset when evolving
        let evolveShiftPattern = [0, 1, 3, 2, 4, 1, 5, 2, 0, 3, 6, 4, 2, 5, 1, 3]
        let barShift = evolve > 0.15
            ? (evolve > 0.55 ? evolveShiftPattern[barIndex % evolveShiftPattern.count] : [0, 1, 0, 2, 1, 3, 0, 2][barIndex % 8])
            : 0
        let octaveJump = (evolve > 0.65 && (barIndex % 4 == 3) && (step16 % 4 == 2)) ? 1 : 0

        let patterns = ArpPattern.allCases
        let basePatIdx = patterns.firstIndex(of: config.pattern) ?? 0
        let activePattern = interplay ? patterns[(basePatIdx + voiceIndex) % patterns.count] : config.pattern

        var noteIdx = 0
        var isAccent = false
        var isSlide = false
        var isRest = false

        switch activePattern {
        case .up:
            noteIdx = stepInt % len
            isAccent = (step16 % 4 == 0)
        case .down:
            noteIdx = (len - 1) - (stepInt % len)
            isAccent = (step16 % 4 == 0)
        case .upDown:
            let cycle = max(1, len * 2 - 2)
            let pos = stepInt % cycle
            noteIdx = pos < len ? pos : (cycle - pos)
            isAccent = (step16 == 0 || step16 == 6 || step16 == 12)
        case .counterpoint:
            let pat = [0, 3, 1, 4, 2, 5, 1, 3, 0, 4, 2, 6, 3, 5, 1, 2]
            noteIdx = (pat[step16] + barShift) % len
            isAccent = (step16 % 3 == 0)
        case .callAndResponse:
            let pat = [0, 1, 3, 5, 4, 2, 0, 3, 2, 4, 6, 5, 3, 1, 4, 2]
            noteIdx = pat[step16] % len
            isRest = (step16 == 7 || step16 == 15)
            isAccent = (step16 == 0 || step16 == 8)
        case .shimmer:
            let pat = [0, 2, 4, 5, 3, 6, 4, 7]
            noteIdx = (pat[stepInt % pat.count] + barShift) % len
            isAccent = (step16 % 4 == 2)
        case .sparkle:
            let pat = [0, 4, 2, 7, 1, 6, 3, 8]
            noteIdx = pat[stepInt % pat.count] % len
            isAccent = (step16 % 2 == 0)
        case .acid303:
            let degrees = [0, 0, 5, 0, 2, 0, 7, 3, 0, 4, 5, 0, 2, 6, 4, 7]
            let accents = [true, false, true, false, false, true, true, false, true, false, true, false, false, true, false, true]
            let slides =  [false, false, true, false, false, false, true, true, false, false, true, false, false, true, true, false]
            let rests =   [false, false, false, true, false, false, false, false, false, true, false, false, false, false, false, true]
            noteIdx = (degrees[step16] + (evolve > 0.4 ? barShift : 0)) % len
            isAccent = accents[step16]
            isSlide = config.acidSlideEnabled && slides[step16]
            isRest = rests[step16]
        case .tranceGate:
            let degrees = [0, 0, 2, 4, 0, 5, 2, 4, 1, 1, 3, 5, 2, 6, 4, 7]
            let gate =    [true, false, true, true, false, true, true, false, true, true, false, true, true, false, true, true]
            noteIdx = (degrees[step16] + barShift) % len
            isRest = !gate[step16]
            isAccent = (step16 == 0 || step16 == 3 || step16 == 6 || step16 == 10 || step16 == 14)
        case .technoRumble:
            let degrees = [0, 0, 0, 2, 0, 0, 3, 0, 0, 4, 0, 2, 0, 5, 3, 1]
            noteIdx = degrees[step16] % len
            isAccent = (step16 == 0 || step16 == 4 || step16 == 8 || step16 == 12 || step16 == 14)
            isSlide = config.acidSlideEnabled && (step16 == 6 || step16 == 14)
            isRest = (step16 == 1 || step16 == 5 || step16 == 9 || step16 == 11)
        case .polyrhythm:
            // 5-note phrase cycling against 7-note phrase creates hypnotic evolving polyrhythms
            let a = [0, 2, 4, 1, 5][stepInt % 5]
            let b = [0, 3, 1, 5, 2, 6, 4][stepInt % 7]
            noteIdx = (a + b + barShift) % len
            isAccent = (stepInt % 5 == 0 || stepInt % 7 == 0)
            isSlide = config.acidSlideEnabled && (stepInt % 7 == 3)
        case .evolvingLead:
            let phrase = [0, 2, 4, 5, 3, 4, 6, 7, 2, 5, 4, 8, 6, 3, 5, 7,
                          1, 3, 5, 7, 4, 6, 8, 5, 2, 4, 7, 9, 5, 3, 6, 4]
            noteIdx = (phrase[step32] + barShift) % len
            isAccent = (step32 % 4 == 0 || step32 % 7 == 0)
            isSlide = config.acidSlideEnabled && (step32 % 8 == 6)
            isRest = (step32 == 15 || step32 == 31) && evolve < 0.85
        case .acidBounce:
            let degrees = [0, 5, 2, 7, 0, 4, 6, 2, 1, 6, 3, 8, 0, 5, 7, 3]
            noteIdx = (degrees[step16] + barShift) % len
            isAccent = (step16 % 3 == 0 || step16 == 14)
            isSlide = config.acidSlideEnabled && (step16 % 4 == 2)
        case .spaceCascade:
            let degrees = [0, 2, 4, 6, 7, 5, 3, 8, 4, 6, 9, 7, 5, 8, 6, 10]
            noteIdx = (degrees[step16] + barShift) % len
            isAccent = (step16 == 0 || step16 == 7 || step16 == 12)
            isSlide = config.acidSlideEnabled && (step16 == 4 || step16 == 10)
        }

        if interplay && voiceIndex > 0 && len > 1 {
            noteIdx = (noteIdx + voiceIndex) % len
        }

        // High-development variation: occasional extra accent/slide & motif inversion on phrase boundaries
        if evolve > 0.60 && (barIndex % 2 == 1) && (step16 == 10 || step16 == 14) {
            noteIdx = (len - 1 - noteIdx + barShift) % max(1, len)
            isAccent = true
            isSlide = config.acidSlideEnabled
        }

        // Slow creeping 303-style dual-LFO filter sweep (slow phrase creep + rhythmic breathing)
        let fastLfo = 0.5 + 0.5 * Float(sin(2.0 * Double.pi * Double(max(0.03, config.filterSweepRateHz)) * timestamp))
        let slowCreep = 0.5 + 0.5 * Float(sin(2.0 * Double.pi * 0.022 * timestamp - Double.pi * 0.5))
        let creepContour = slowCreep * 0.62 + fastLfo * 0.38
        let sweepNorm = max(0, min(1, creepContour * config.filterSweepDepth + max(0, min(1, motionMod)) * 0.32 + max(0, min(1, expressionMod)) * 0.42))
        let baseCut = max(140.0, min(4800.0, config.filterCutoffHz))
        let accentBoost: Float = isAccent ? (1150.0 + config.filterResonance * 1450.0) : 0.0
        let cutoffHz = min(7600.0, baseCut + powf(sweepNorm, 1.35) * 3800.0 + accentBoost)
        let resonance = min(0.90, max(0.08, config.filterResonance + (isAccent ? 0.16 : 0.0) + slowCreep * 0.08))

        let gateGain: Float
        if isRest {
            gateGain = 0.04
        } else if isSlide {
            gateGain = config.volume * 0.92
        } else {
            let punch: Float = isAccent ? 1.05 : 0.78
            gateGain = config.volume * punch * max(0.18, expf(-stepFrac * 2.4))
        }

        let glideRate: Float = isSlide ? 0.0028 : 1.0
        let finalFreq = notes[noteIdx] * (octaveJump > 0 ? 2.0 : 1.0)

        return ArpStepEvaluation(
            frequencyHz: min(2600.0, finalFreq),
            cutoffHz: cutoffHz,
            resonance: resonance,
            stepIndex: UInt32(truncatingIfNeeded: stepInt &+ 1),
            gateGain: gateGain,
            glideRate: glideRate,
            isAccent: isAccent,
            isSlide: isSlide,
            isRest: isRest
        )
    }
}

enum SonificationStyle: String, CaseIterable, Identifiable, Sendable {
    case rawReality = "Raw Reality"
    case musical = "Musical"

    var id: String { rawValue }

    var tagline: String {
        switch self {
        case .rawReality: return "Hear the scene — raw mathematical mapping, zero artistic filter"
        case .musical: return "Turn motion into music — evolving chords, layers & space"
        }
    }
}

// MARK: - Musical Scales, Evolving Chords & Pitch Mapping

enum MusicalScale: String, CaseIterable, Codable, Identifiable, Hashable, Sendable {
    case chromatic = "Chromatic"
    case pentatonic = "Pentatonic"
    case major = "Major"
    case minor = "Minor"
    case dorian = "Dorian"
    case lydian = "Lydian"
    case custom = "Custom"

    var id: String { rawValue }

    func intervals(customPitchClasses: Set<Int>) -> [Int] {
        switch self {
        case .chromatic:
            return Array(0...11)
        case .pentatonic:
            return [0, 2, 4, 7, 9]
        case .major:
            return [0, 2, 4, 5, 7, 9, 11]
        case .minor:
            return [0, 2, 3, 5, 7, 8, 10]
        case .dorian:
            return [0, 2, 3, 5, 7, 9, 10]
        case .lydian:
            return [0, 2, 4, 6, 7, 9, 11]
        case .custom:
            let cleaned = Set(customPitchClasses.map { (($0 % 12) + 12) % 12 })
            return cleaned.isEmpty ? [0] : cleaned.sorted()
        }
    }
}

enum HarmonyMood: String, Equatable, Sendable {
    case neutral
    case brightMajor
    case deepMinor
}

struct ChordVoicing: Equatable, Sendable {
    let name: String
    let rootSemitone: Int
    let chordIntervals: [Int]
    let scale: MusicalScale
    let mood: HarmonyMood
}

/// Generates evolving, non-repetitive cinematic chord progressions across keys & moods.
enum HarmonicProgressionEngine {
    private static let neutralSteps: [(offset: Int, suffix: String, intervals: [Int], scale: MusicalScale)] = [
        (0, "maj9", [0, 4, 7, 11, 14], .lydian),
        (9, "m9", [0, 3, 7, 10, 14], .minor),
        (5, "maj7", [0, 4, 7, 11, 16], .major),
        (2, "m9", [0, 3, 7, 10, 14], .dorian),
        (7, "sus4", [0, 5, 7, 10, 14], .pentatonic),
        (4, "m7", [0, 3, 7, 10, 12], .minor)
    ]

    private static let brightSteps: [(offset: Int, suffix: String, intervals: [Int], scale: MusicalScale)] = [
        (0, "maj9", [0, 4, 7, 11, 14], .major),
        (7, "6/9", [0, 4, 7, 9, 14], .pentatonic),
        (5, "maj7#11", [0, 4, 7, 11, 18], .lydian),
        (4, "m7", [0, 3, 7, 10, 14], .major)
    ]

    private static let minorSteps: [(offset: Int, suffix: String, intervals: [Int], scale: MusicalScale)] = [
        (9, "m9", [0, 3, 7, 10, 14], .minor),
        (5, "maj7", [0, 4, 7, 11, 14], .minor),
        (2, "m11", [0, 3, 7, 10, 17], .dorian),
        (4, "m7", [0, 3, 7, 10, 12], .minor)
    ]

    static func currentChord(
        at timestamp: TimeInterval,
        autoEvolve: Bool,
        mood: HarmonyMood,
        baseRoot: Int,
        lockedScale: MusicalScale
    ) -> ChordVoicing {
        let bank: [(offset: Int, suffix: String, intervals: [Int], scale: MusicalScale)]
        switch mood {
        case .brightMajor: bank = brightSteps
        case .deepMinor: bank = minorSteps
        case .neutral: bank = neutralSteps
        }

        let stepSeconds: TimeInterval = 7.5
        let cycleIndex = autoEvolve ? max(0, Int(floor(timestamp / stepSeconds))) : 0
        // Subtle key drift after every full cycle in neutral mode so it never traps in 1 key forever
        let keyDrift = (autoEvolve && mood == .neutral) ? ((cycleIndex / bank.count) * 5) % 12 : 0
        let step = bank[cycleIndex % bank.count]
        let absRoot = ((baseRoot + step.offset + keyDrift) % 12 + 12) % 12
        let rootName = MusicalPitchMapper.rootNoteNames[absRoot]
        let chosenScale = autoEvolve ? step.scale : lockedScale

        return ChordVoicing(
            name: "\(rootName)\(step.suffix)",
            rootSemitone: absRoot,
            chordIntervals: step.intervals,
            scale: chosenScale,
            mood: mood
        )
    }

    /// Returns a clean harmonic chord tone frequency (degreeIndex 0=root, 1=3rd, 2=5th, 3=7th, 4=9th).
    static func chordFrequency(chord: ChordVoicing, degreeIndex: Int, octave: Int) -> Float {
        let count = max(1, chord.chordIntervals.count)
        let interval = chord.chordIntervals[((degreeIndex % count) + count) % count]
        let midi = Float((octave + 1) * 12 + chord.rootSemitone + interval)
        return MusicalPitchMapper.midiToFrequency(midi)
    }
}

enum MusicalPitchMapper {
    static let rootNoteNames = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]

    /// Exponential pitch curve so equal physical distances produce equal musical intervals.
    static func exponentialFrequency(
        normalized: Float,
        minHz: Float = 65.4064,
        octaves: Float = 4.0
    ) -> Float {
        let clamped = max(0, min(1, normalized))
        return minHz * powf(2.0, clamped * octaves)
    }

    static func frequencyToMIDI(_ hz: Float) -> Float {
        let safeHz = max(16.0, hz)
        return 69.0 + 12.0 * log2f(safeHz / 440.0)
    }

    static func midiToFrequency(_ midi: Float) -> Float {
        440.0 * powf(2.0, (midi - 69.0) / 12.0)
    }

    /// Maps an arbitrary frequency to the nearest scale degree, blended by quantizeAmount (0...1).
    /// When `previousHz` is supplied, applies a 0.32-semitone hysteresis band so notes never flicker at boundaries.
    static func mapFrequency(
        _ rawHz: Float,
        scale: MusicalScale,
        rootSemitone: Int,
        customPitchClasses: Set<Int>,
        quantizeAmount: Float,
        previousHz: Float? = nil
    ) -> Float {
        let safeHz = max(24.0, min(4200.0, rawHz))
        let rawMIDI = frequencyToMIDI(safeHz)
        let q = max(0, min(1, quantizeAmount))
        if q <= 0.001 || (scale == .chromatic && q < 0.5) {
            return safeHz
        }

        let intervals = scale.intervals(customPitchClasses: customPitchClasses)
        let root = ((rootSemitone % 12) + 12) % 12
        let centerOctave = Int(floor((rawMIDI - Float(root)) / 12.0))

        var bestMIDI = rawMIDI
        var bestDist = Float.greatestFiniteMagnitude

        for oct in (centerOctave - 1)...(centerOctave + 1) {
            for iv in intervals {
                let candidate = Float(oct * 12 + root + iv)
                let dist = abs(candidate - rawMIDI)
                if dist < bestDist {
                    bestDist = dist
                    bestMIDI = candidate
                }
            }
        }

        if let prevHz = previousHz, prevHz > 20 {
            let prevMIDI = frequencyToMIDI(prevHz)
            // Stay on previous note unless rawMIDI has moved clearly past the midpoint (+0.32 semitone)
            let distToPrev = abs(prevMIDI - rawMIDI)
            if distToPrev <= bestDist + 0.32 {
                bestMIDI = prevMIDI
            }
        }

        let blendedMIDI = rawMIDI + (bestMIDI - rawMIDI) * q
        return max(24.0, min(4200.0, midiToFrequency(blendedMIDI)))
    }

    /// Octaves sub-audible periodic room/hand motion (0.25...8 Hz) into audible pitch (110...880 Hz).
    static func frequencyFromPeriodicRate(
        _ motionHz: Float,
        scale: MusicalScale,
        rootSemitone: Int,
        customPitchClasses: Set<Int>,
        musical: Bool
    ) -> Float {
        guard motionHz > 0.08 else { return 0 }
        var audible = motionHz
        while audible < 110.0 {
            audible *= 2.0
        }
        while audible > 880.0 {
            audible *= 0.5
        }
        guard musical else { return audible }
        return mapFrequency(
            audible,
            scale: scale,
            rootSemitone: rootSemitone,
            customPitchClasses: customPitchClasses,
            quantizeAmount: 1.0
        )
    }

    static func noteName(for frequencyHz: Float) -> String {
        guard frequencyHz > 16.0 else { return "—" }
        let midi = Int(round(frequencyToMIDI(frequencyHz)))
        let pitchClass = ((midi % 12) + 12) % 12
        let octave = (midi / 12) - 1
        return "\(rootNoteNames[pitchClass])\(octave)"
    }
}

// MARK: - 10 Synth Engines

enum SynthEngineType: String, CaseIterable, Identifiable, Hashable, Sendable {
    case analogSynth = "Analog Synth"
    case fmSynth = "FM Synth"
    case wavetable = "Wavetable"
    case granularSynth = "Granular Synth"
    case ambientPad = "Ambient Pad"
    case choir = "Choir Engine"
    case bell = "Bell Engine"
    case drone = "Drone Engine"
    case physicalModeling = "Physical Modeling"
    case experimentalNoise = "Experimental Noise"

    var id: String { rawValue }

    var shortName: String {
        switch self {
        case .analogSynth: return "ANALOG"
        case .fmSynth: return "FM"
        case .wavetable: return "WAVETBL"
        case .granularSynth: return "GRANULAR"
        case .ambientPad: return "PAD"
        case .choir: return "CHOIR"
        case .bell: return "BELL"
        case .drone: return "DRONE"
        case .physicalModeling: return "STRING"
        case .experimentalNoise: return "NOISE"
        }
    }

    var iconName: String {
        switch self {
        case .analogSynth: return "waveform"
        case .fmSynth: return "sinewave"
        case .wavetable: return "square.grid.3x1.below.line.grid.1x2"
        case .granularSynth: return "sparkles"
        case .ambientPad: return "cloud.fill"
        case .choir: return "person.wave.2.fill"
        case .bell: return "bell.fill"
        case .drone: return "dot.radiowaves.left.and.right"
        case .physicalModeling: return "guitars.fill"
        case .experimentalNoise: return "bolt.horizontal.fill"
        }
    }
}

// MARK: - 11 Real-Time Audio Effects

enum AudioEffectID: String, CaseIterable, Identifiable, Sendable {
    case reverb = "Reverb"
    case delay = "Delay"
    case echo = "Echo"
    case chorus = "Chorus"
    case flanger = "Flanger"
    case phaser = "Phaser"
    case distortion = "Distortion"
    case bitcrush = "Bitcrush"
    case tapeSaturation = "Tape Sat"
    case autoPan = "Auto Pan"
    case spatialAudio = "Spatial 3D"

    var id: String { rawValue }
}

struct AudioEffectSlot: Equatable, Sendable {
    var enabled: Bool
    var amount: Float
    var motionMod: Float

    init(enabled: Bool = false, amount: Float = 0.35, motionMod: Float = 0.5) {
        self.enabled = enabled
        self.amount = max(0, min(1, amount))
        self.motionMod = max(0, min(1, motionMod))
    }
}

/// Fixed-layout value type (zero heap allocations) so it can cross the audio lock safely.
struct AudioEffectsRack: Equatable, Sendable {
    var reverb = AudioEffectSlot(enabled: true, amount: 0.86, motionMod: 0.28)
    var delay = AudioEffectSlot(enabled: false, amount: 0.36, motionMod: 0.28)
    var echo = AudioEffectSlot(enabled: true, amount: 0.76, motionMod: 0.30)
    var chorus = AudioEffectSlot(enabled: true, amount: 0.34, motionMod: 0.20)
    var flanger = AudioEffectSlot(enabled: false, amount: 0.25, motionMod: 0.50)
    var phaser = AudioEffectSlot(enabled: false, amount: 0.32, motionMod: 0.55)
    var distortion = AudioEffectSlot(enabled: false, amount: 0.22, motionMod: 0.60)
    var bitcrush = AudioEffectSlot(enabled: false, amount: 0.20, motionMod: 0.50)
    var tapeSaturation = AudioEffectSlot(enabled: false, amount: 0.14, motionMod: 0.10)
    var autoPan = AudioEffectSlot(enabled: false, amount: 0.28, motionMod: 0.65)
    var spatialAudio = AudioEffectSlot(enabled: true, amount: 0.85, motionMod: 0.50)

    static let musicalDefault = AudioEffectsRack()

    subscript(id: AudioEffectID) -> AudioEffectSlot {
        get {
            switch id {
            case .reverb: return reverb
            case .delay: return delay
            case .echo: return echo
            case .chorus: return chorus
            case .flanger: return flanger
            case .phaser: return phaser
            case .distortion: return distortion
            case .bitcrush: return bitcrush
            case .tapeSaturation: return tapeSaturation
            case .autoPan: return autoPan
            case .spatialAudio: return spatialAudio
            }
        }
        set {
            switch id {
            case .reverb: reverb = newValue
            case .delay: delay = newValue
            case .echo: echo = newValue
            case .chorus: chorus = newValue
            case .flanger: flanger = newValue
            case .phaser: phaser = newValue
            case .distortion: distortion = newValue
            case .bitcrush: bitcrush = newValue
            case .tapeSaturation: tapeSaturation = newValue
            case .autoPan: autoPan = newValue
            case .spatialAudio: spatialAudio = newValue
            }
        }
    }
}

// MARK: - Multi-Layer & Environmental Orchestra Models

enum SpatialZone: String, CaseIterable, Identifiable, Hashable, Sendable {
    case left = "Left Room"
    case center = "Center"
    case right = "Right Room"
    case near = "Near Field"
    case far = "Far / Spark"

    var id: String { rawValue }

    var defaultPan: Float {
        switch self {
        case .left: return -0.78
        case .center: return 0.0
        case .right: return 0.78
        case .near: return -0.22
        case .far: return 0.22
        }
    }

    var normalizedAnchor: SIMD2<Float> {
        switch self {
        case .left: return SIMD2<Float>(0.18, 0.52)
        case .center: return SIMD2<Float>(0.50, 0.48)
        case .right: return SIMD2<Float>(0.82, 0.52)
        case .near: return SIMD2<Float>(0.35, 0.72)
        case .far: return SIMD2<Float>(0.65, 0.30)
        }
    }
}

struct SoundscapeLayerConfig: Identifiable, Equatable, Sendable {
    let id: Int
    var name: String
    var zone: SpatialZone
    var engine: SynthEngineType
    var enabled: Bool
    var volume: Float
    var octaveOffset: Int

    static let defaultLayers: [SoundscapeLayerConfig] = [
        SoundscapeLayerConfig(id: 0, name: "Deep Evolving Pads", zone: .left, engine: .ambientPad, enabled: true, volume: 0.75, octaveOffset: -1),
        SoundscapeLayerConfig(id: 1, name: "Sparkling Textures", zone: .right, engine: .granularSynth, enabled: true, volume: 0.68, octaveOffset: 1),
        SoundscapeLayerConfig(id: 2, name: "Physical Strings", zone: .center, engine: .physicalModeling, enabled: true, volume: 0.78, octaveOffset: 0),
        SoundscapeLayerConfig(id: 3, name: "Bass Drones", zone: .near, engine: .drone, enabled: true, volume: 0.70, octaveOffset: -2),
        SoundscapeLayerConfig(id: 4, name: "Percussive Particles", zone: .far, engine: .bell, enabled: true, volume: 0.65, octaveOffset: 1)
    ]
}

enum OrchestraRole: String, CaseIterable, Identifiable, Sendable {
    case wall = "Wall"
    case chair = "Chair"
    case person = "Person"
    case desk = "Desk"
    case floor = "Floor"
    case object = "Object"

    var id: String { rawValue }

    var instrumentLabel: String {
        switch self {
        case .wall: return "Ambient Pad"
        case .chair: return "Warm Bass"
        case .person: return "Lead Choir"
        case .desk: return "Bell Tones"
        case .floor: return "Sub Drone"
        case .object: return "Plucked Strings"
        }
    }

    var defaultEngine: SynthEngineType {
        switch self {
        case .wall: return .ambientPad
        case .chair: return .analogSynth
        case .person: return .choir
        case .desk: return .bell
        case .floor: return .drone
        case .object: return .physicalModeling
        }
    }

    var chordDegreeIndex: Int {
        switch self {
        case .floor: return 0
        case .chair: return 2
        case .wall: return 1
        case .object: return 3
        case .person: return 4
        case .desk: return 2
        }
    }

    var chordOctave: Int {
        switch self {
        case .floor: return 2
        case .chair: return 2
        case .wall: return 3
        case .object: return 4
        case .person: return 4
        case .desk: return 5
        }
    }

    var baseFrequencyHz: Float {
        switch self {
        case .wall: return 196.00      // G3
        case .chair: return 98.00      // G2
        case .person: return 392.00    // G4
        case .desk: return 523.25      // C5
        case .floor: return 65.41      // C2
        case .object: return 293.66    // D4
        }
    }
}

struct OrchestraVoiceTelemetry: Identifiable, Equatable, Sendable {
    let id: String
    let role: OrchestraRole
    let label: String
    let screenPosition: SIMD2<Float>
    let azimuth: Float
    let distanceMeters: Float
    let energy: Float
    let frequencyHz: Float
}

// MARK: - Telemetry & Analysis Snapshots

struct HandChannelConfig: Identifiable, Equatable, Sendable {
    let id: Int
    var name: String
    var engine: SynthEngineType
    var enabled: Bool
    var volume: Float
    var octaveOffset: Int
    var chordDegree: Int
    var arpeggiatorEnabled: Bool = false
    var arpeggiatorPattern: ArpPattern = .up
    var arpeggiatorBPM: Float = 108
    var magicArpeggiatorEnabled: Bool = true
    var expressionGate: ExpressionControl? = nil
    var expressionGateWhenAbove: Bool = true
    var expressionGateThreshold: Float = 0.5

    static let defaultChannels: [HandChannelConfig] = [
        HandChannelConfig(id: 0, name: "CH 1 · PAD", engine: .ambientPad, enabled: true, volume: 0.78, octaveOffset: -1, chordDegree: 0),
        HandChannelConfig(id: 1, name: "CH 2 · VOICE", engine: .choir, enabled: true, volume: 0.76, octaveOffset: 0, chordDegree: 1),
        HandChannelConfig(id: 2, name: "CH 3 · LEAD", engine: .wavetable, enabled: true, volume: 0.82, octaveOffset: 0, chordDegree: 2),
        HandChannelConfig(id: 3, name: "CH 4 · BELLS", engine: .granularSynth, enabled: true, volume: 0.72, octaveOffset: 1, chordDegree: 4)
    ]
}

enum GestureEffectTarget: String, CaseIterable, Identifiable, Hashable, Sendable {
    case off = "Off"
    case pitch = "Pitch / Frequency"
    case expression = "Expression (subtle)"
    case filterCutoff = "Filter Cutoff"
    case volume = "Volume"
    case resonance = "Resonance"
    case echo = "Echo Amount"
    case reverb = "Reverb Amount"
    case vibrato = "Vibrato"
    case arpSpeed = "Arpeggiator Speed"
    case synthEngine = "Synth Engine"
    case musicalKey = "Musical Key"

    var id: String { rawValue }
}

struct GestureMappingConfig: Equatable, Sendable {
    // Supplemental hand gestures (distance and height remain pitch and level).
    var fingerCountTarget: GestureEffectTarget = .filterCutoff
    var handSizeTarget: GestureEffectTarget = .reverb
    var twoHandSpreadTarget: GestureEffectTarget = .off

    // Face gesture mappings (unique defaults: Head Tilt=Cutoff, Frown=Cutoff, Smile=Resonance, Brows=Echo/Reverb, Mouth=Pitch/Arp Root)
    var mouthOpenTarget: GestureEffectTarget = .pitch
    var smileTarget: GestureEffectTarget = .resonance
    var frownTarget: GestureEffectTarget = .filterCutoff
    var browRaiseTarget: GestureEffectTarget = .echo
    var leftBrowTarget: GestureEffectTarget? = .echo
    var rightBrowTarget: GestureEffectTarget? = .reverb
    var headTiltTarget: GestureEffectTarget = .filterCutoff
    var eyeOpennessTarget: GestureEffectTarget = .pitch
    var leftEyeTarget: GestureEffectTarget? = nil
    var rightEyeTarget: GestureEffectTarget? = nil
    var reachTarget: GestureEffectTarget = .pitch
    var armSpreadTarget: GestureEffectTarget = .filterCutoff
    var horizontalTarget: GestureEffectTarget = .filterCutoff
    var soundDestinations: [ExpressionControl: SoundDestination] = [:]

    func effectiveLeftEyeTarget() -> GestureEffectTarget { leftEyeTarget ?? eyeOpennessTarget }
    func effectiveRightEyeTarget() -> GestureEffectTarget { rightEyeTarget ?? eyeOpennessTarget }
    func effectiveLeftBrowTarget() -> GestureEffectTarget { leftBrowTarget ?? browRaiseTarget }
    func effectiveRightBrowTarget() -> GestureEffectTarget { rightBrowTarget ?? browRaiseTarget }

    func soundDestination(for control: ExpressionControl) -> SoundDestination {
        soundDestinations[control] ?? .all
    }
}

struct FaceCalibrationConfig: Equatable, Sendable {
    var neutralMouth: Float = 0.04
    var maxMouth: Float = 0.50
    var neutralSmile: Float = 0.05
    var maxSmile: Float = 0.55
    var neutralBrow: Float = 0.05
    var maxBrow: Float = 0.45
    var neutralTilt: Float = 0.0
    var sensitivity: Float = 1.0
    var ranges: [ExpressionControl: ExpressionCalibrationRange] = [:]

    func normalized(_ raw: Float, for control: ExpressionControl) -> Float {
        let range = ranges[control] ?? control.defaultRange
        let span = range.active - range.neutral
        guard abs(span) >= 0.04 else { return 0 }
        let value = max(0, min(1, ((raw - range.neutral) / span) * sensitivity))
        return powf(value, 0.82)
    }
}

struct TrackedHandState: Equatable, Sendable {
    var slotIndex: Int = 0
    var detected: Bool = false
    var isOutOfRange: Bool = false
    var screenPosition: SIMD2<Float> = SIMD2<Float>(0.5, 0.5)
    var distanceMeters: Float = 0.25
    var heightNormalized: Float = 0.5
    var velocity: Float = 0
    var acceleration: Float = 0
    var pinchOpenness: Float = 0.5
    var fingerCount: Int = 5
    var handSize: Float = 0.5
}

struct HandTrackingSnapshot: Equatable, Sendable {
    var primaryHand = TrackedHandState()
    var secondaryHand = TrackedHandState()
    var hands: [TrackedHandState] = []
    var handCount: Int = 0
    var usedDepthFallback: Bool = false
    var twoHandSpread: Float = 0
}

struct ZoneMotionMetrics: Equatable, Sendable {
    var energy: Float = 0
    var proximityMeters: Float = 1.8
    var velocity: Float = 0
    var verticalCenter: Float = 0.5
    var centroid: SIMD2<Float> = SIMD2<Float>(0.5, 0.5)
}

struct MotionAnalysisSnapshot: Equatable, Sendable {
    static let gridWidth = 32
    static let gridHeight = 24

    var motionMagnitude: Float = 0
    var rawMagnitude: Float = 0
    var motionSpeed: Float = 0
    var motionAcceleration: Float = 0
    var motionDirection: SIMD2<Float> = .zero
    var approachVelocity: Float = 0
    var motionSmoothness: Float = 1.0
    var proximityMeters: Float = 1.6
    var verticalCenter: Float = 0.5
    var harmonicComplexity: Float = 0.2
    var dominantMotionHz: Float = 0
    var periodicityConfidence: Float = 0
    var zones: [SpatialZone: ZoneMotionMetrics] = [:]
    var heatmapWidth: Int = gridWidth
    var heatmapHeight: Int = gridHeight
    var heatmap: [Float] = Array(repeating: 0, count: gridWidth * gridHeight)
    var depthTerrain: [Float] = Array(repeating: 0, count: gridWidth * gridHeight)
}
