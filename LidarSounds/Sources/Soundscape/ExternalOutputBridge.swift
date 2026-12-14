import CoreAudioKit
import CoreMIDI
import Darwin
import Foundation
import Network
import SwiftUI

// MARK: - Legacy Compatibility Enums (kept for unit tests & internal bridge callers)

enum MIDICCTarget: Int, CaseIterable, Identifiable, Hashable, Sendable {
    case noteAndModWheel = -4
    case note = -3
    case pitchBend = -2
    case off = -1
    case modWheel = 1
    case volume = 7
    case pan = 10
    case expression = 11
    case resonance = 71
    case cutoff = 74
    case reverb = 91
    case chorus = 93
    case echo = 94

    var id: Int { rawValue }

    var label: String {
        switch self {
        case .noteAndModWheel: return "MIDI Note + CC 1"
        case .note: return "MIDI Note"
        case .pitchBend: return "Pitch Bend"
        case .off: return "Off"
        case .modWheel: return "CC 1 · Mod Wheel"
        case .volume: return "CC 7 · Volume"
        case .pan: return "CC 10 · Pan"
        case .expression: return "CC 11 · Expression"
        case .resonance: return "CC 71 · Resonance"
        case .cutoff: return "CC 74 · Filter Cutoff"
        case .reverb: return "CC 91 · Reverb"
        case .chorus: return "CC 93 · Chorus"
        case .echo: return "CC 94 · Echo/Delay"
        }
    }
}

struct ExternalMIDIMapping: Equatable, Sendable {
    var handDistanceCC: MIDICCTarget = .off
    var handHeightCC: MIDICCTarget = .off
    var leftHandCC: MIDICCTarget = .off
    var rightHandCC: MIDICCTarget = .off
    var fingersCC: MIDICCTarget = .off
    var handSizeCC: MIDICCTarget = .off
    var twoHandSpreadCC: MIDICCTarget = .off
    var mouthOpenCC: MIDICCTarget = .off
    var smileCC: MIDICCTarget = .off
    var frownCC: MIDICCTarget = .off
    var browCC: MIDICCTarget = .off
    var leftBrowCC: MIDICCTarget = .off
    var rightBrowCC: MIDICCTarget = .off
    var headTiltCC: MIDICCTarget = .off
    var eyeOpennessCC: MIDICCTarget = .off
    var leftEyeCC: MIDICCTarget = .off
    var rightEyeCC: MIDICCTarget = .off
    var reachCC: MIDICCTarget = .off
    var armSpreadCC: MIDICCTarget = .off
    var horizontalCC: MIDICCTarget = .off
    var lidarMotionCC: MIDICCTarget = .off
}

// MARK: - Layer 1 -> Layer 2 Tracking & MIDI Mapping Models

enum TrackingSourceID: String, CaseIterable, Codable, Identifiable, Hashable, Sendable {
    // Face & Head (Layer 1)
    case smile
    case frown
    case mouthOpen
    case jawOpen
    case eyebrowRaise
    case eyebrowRaiseLeft
    case eyebrowRaiseRight
    case eyeOpenLeft
    case eyeOpenRight
    case blinkLeft
    case blinkRight
    case headYaw
    case headPitch
    case headRoll
    case noseWrinkle
    case cheekRaise

    // Hands & Depth (Layer 1)
    case handDistance
    case handHeight
    case leftHandHeight
    case rightHandHeight
    case handFingers
    case handSize
    case twoHandSpread
    case lidarMotion
    case leftArm
    case rightArm
    case leftLeg
    case rightLeg
    case leftStomp
    case rightStomp

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .smile: return "Smile"
        case .frown: return "Frown"
        case .mouthOpen: return "Mouth Size (Open / Tongue)"
        case .jawOpen: return "Jaw Open"
        case .eyebrowRaise: return "Eyebrow Raise"
        case .eyebrowRaiseLeft: return "Eyebrow Raise L"
        case .eyebrowRaiseRight: return "Eyebrow Raise R"
        case .eyeOpenLeft: return "Eye Open L"
        case .eyeOpenRight: return "Eye Open R"
        case .blinkLeft: return "Eye Closed L (Blink)"
        case .blinkRight: return "Eye Closed R (Blink)"
        case .headYaw: return "Head Yaw"
        case .headPitch: return "Head Pitch"
        case .headRoll: return "Head Roll"
        case .noseWrinkle: return "Nose Wrinkle"
        case .cheekRaise: return "Cheek Raise"
        case .handDistance: return "Hand Distance"
        case .handHeight: return "Hand Height"
        case .leftHandHeight: return "Left Hand Height"
        case .rightHandHeight: return "Right Hand Height"
        case .handFingers: return "Hand Fist / Fingers (0–5)"
        case .handSize: return "Hand Size"
        case .twoHandSpread: return "Two-Hand Spread"
        case .lidarMotion: return "LiDAR Motion"
        case .leftArm: return "Left Arm Height"
        case .rightArm: return "Right Arm Height"
        case .leftLeg: return "Left Leg / Foot"
        case .rightLeg: return "Right Leg / Foot"
        case .leftStomp: return "Left Stomp (Kick)"
        case .rightStomp: return "Right Stomp (Snare)"
        }
    }

    var oscPath: String {
        switch self {
        case .smile: return "/auralis/smile"
        case .frown: return "/auralis/frown"
        case .mouthOpen: return "/auralis/mouthOpen"
        case .jawOpen: return "/auralis/jawOpen"
        case .eyebrowRaise: return "/auralis/eyebrowRaise"
        case .eyebrowRaiseLeft: return "/auralis/eyebrowRaiseLeft"
        case .eyebrowRaiseRight: return "/auralis/eyebrowRaiseRight"
        case .eyeOpenLeft: return "/auralis/eyeOpenLeft"
        case .eyeOpenRight: return "/auralis/eyeOpenRight"
        case .blinkLeft: return "/auralis/blinkLeft"
        case .blinkRight: return "/auralis/blinkRight"
        case .headYaw: return "/auralis/headYaw"
        case .headPitch: return "/auralis/headPitch"
        case .headRoll: return "/auralis/headRoll"
        case .noseWrinkle: return "/auralis/noseWrinkle"
        case .cheekRaise: return "/auralis/cheekRaise"
        case .handDistance: return "/auralis/handDistance"
        case .handHeight: return "/auralis/handHeight"
        case .leftHandHeight: return "/auralis/leftHandHeight"
        case .rightHandHeight: return "/auralis/rightHandHeight"
        case .handFingers: return "/auralis/handFingers"
        case .handSize: return "/auralis/handSize"
        case .twoHandSpread: return "/auralis/twoHandSpread"
        case .lidarMotion: return "/auralis/lidarMotion"
        case .leftArm: return "/auralis/leftArm"
        case .rightArm: return "/auralis/rightArm"
        case .leftLeg: return "/auralis/leftLeg"
        case .rightLeg: return "/auralis/rightLeg"
        case .leftStomp: return "/auralis/leftStomp"
        case .rightStomp: return "/auralis/rightStomp"
        }
    }

    var isBipolar: Bool {
        switch self {
        case .headYaw, .headPitch, .headRoll: return true
        default: return false
        }
    }

    var isFaceControl: Bool {
        switch self {
        case .handDistance, .handHeight, .leftHandHeight, .rightHandHeight,
             .handFingers, .handSize, .twoHandSpread, .lidarMotion,
             .leftArm, .rightArm, .leftLeg, .rightLeg, .leftStomp, .rightStomp:
            return false
        default:
            return true
        }
    }

    static var faceControls: [TrackingSourceID] {
        allCases.filter(\.isFaceControl)
    }

    static var handAndDepthControls: [TrackingSourceID] {
        allCases.filter { !$0.isFaceControl }
    }

    /// Unique default CC number per gesture so newly mapped controls never collide on CC 74.
    var defaultMIDINumber: Int {
        switch self {
        case .mouthOpen: return 74       // Filter Cutoff
        case .jawOpen: return 75
        case .eyebrowRaise: return 71    // Resonance
        case .eyebrowRaiseLeft: return 20
        case .eyebrowRaiseRight: return 21
        case .smile: return 11           // Expression
        case .frown: return 1            // Mod Wheel
        case .eyeOpenLeft: return 22
        case .eyeOpenRight: return 23
        case .blinkLeft: return 24
        case .blinkRight: return 25
        case .noseWrinkle: return 26
        case .cheekRaise: return 27
        case .headYaw: return 10         // Pan
        case .headPitch: return 48       // Base Note C3
        case .headRoll: return 28
        case .handDistance: return 7     // Volume
        case .handHeight: return 16
        case .leftHandHeight: return 17
        case .rightHandHeight: return 18
        case .handFingers: return 19
        case .handSize: return 29
        case .twoHandSpread: return 91   // Reverb
        case .lidarMotion: return 94     // Echo / Delay
        case .leftArm: return 22
        case .rightArm: return 23
        case .leftLeg: return 24
        case .rightLeg: return 25
        case .leftStomp: return 36       // GM Kick Drum (C1)
        case .rightStomp: return 38      // GM Snare Drum (D1)
        }
    }
}

enum MIDIOutputType: String, CaseIterable, Codable, Identifiable, Hashable, Sendable {
    case disabled = "Disabled"
    case note = "Note"
    case cc = "CC"
    case pitchBend = "Pitch Bend"
    case channelPressure = "Channel Pressure"
    case polyAftertouch = "Poly Aftertouch"
    case mpePitch = "MPE Pitch"
    case mpePressure = "MPE Pressure"
    case mpeTimbre = "MPE Timbre"
    case programChange = "Program Change"

    var id: String { rawValue }

    var needsMIDINumber: Bool {
        switch self {
        case .cc, .note, .polyAftertouch, .programChange:
            return true
        default:
            return false
        }
    }

    var numberLabel: String {
        switch self {
        case .cc: return "CC # (0-127)"
        case .note: return "Base Note (0-127)"
        case .polyAftertouch: return "Target Note (0-127)"
        case .programChange: return "Program # (0-127)"
        default: return "MIDI #"
        }
    }
}

enum MappingCurve: String, CaseIterable, Codable, Identifiable, Hashable, Sendable {
    case linear = "Linear"
    case exponential = "Exponential"
    case logarithmic = "Logarithmic"
    case sCurve = "S-Curve"

    var id: String { rawValue }

    nonisolated func apply(_ x: Float) -> Float {
        let t = max(0, min(1, x))
        switch self {
        case .linear:
            return t
        case .exponential:
            return t * t
        case .logarithmic:
            return sqrtf(t)
        case .sCurve:
            return t * t * (3.0 - 2.0 * t)
        }
    }
}

struct MIDIMappingRule: Identifiable, Codable, Equatable, Sendable {
    var id: UUID = UUID()
    var enabled: Bool = true
    var source: TrackingSourceID = .smile
    var outputType: MIDIOutputType = .cc
    var channel: Int = 1 // 1...16
    var midiNumber: Int = 11 // 0...127 (CC#, Note# Low, or Program#)
    var noteHigh: Int = 72 // Upper note when sweeping scale notes continuously
    var noteContinuous: Bool = false // false = single trigger note; true = continuous melodic sweep
    var noteVelocity: Int = 100 // 1...127
    var noteScale: MusicalScale = .pentatonic
    var triggerThreshold: Float = 0.45 // Threshold for Gate Note / Program Change
    var scale: Float = 1.0 // 0.25...3.0
    var inverted: Bool = false
    var curve: MappingCurve = .linear
    var smoothing: Float = 0.25 // 0.0...0.92
    var deadZone: Float = 0.04 // 0.0...0.35
    var minValue: Float = 0.0 // 0.0...1.0
    var maxValue: Float = 1.0 // 0.0...1.0

    private enum CodingKeys: String, CodingKey {
        case id, enabled, source, outputType, channel, midiNumber, noteHigh
        case noteContinuous, noteVelocity, noteScale, triggerThreshold
        case scale, inverted, curve, smoothing, deadZone, minValue, maxValue
    }

    init(
        id: UUID = UUID(),
        enabled: Bool = true,
        source: TrackingSourceID = .smile,
        outputType: MIDIOutputType = .cc,
        channel: Int = 1,
        midiNumber: Int = 11,
        noteHigh: Int = 72,
        noteContinuous: Bool = false,
        noteVelocity: Int = 100,
        noteScale: MusicalScale = .pentatonic,
        triggerThreshold: Float = 0.45,
        scale: Float = 1.0,
        inverted: Bool = false,
        curve: MappingCurve = .linear,
        smoothing: Float = 0.25,
        deadZone: Float = 0.04,
        minValue: Float = 0.0,
        maxValue: Float = 1.0
    ) {
        self.id = id
        self.enabled = enabled
        self.source = source
        self.outputType = outputType
        self.channel = channel
        self.midiNumber = midiNumber
        self.noteHigh = noteHigh
        self.noteContinuous = noteContinuous
        self.noteVelocity = noteVelocity
        self.noteScale = noteScale
        self.triggerThreshold = triggerThreshold
        self.scale = scale
        self.inverted = inverted
        self.curve = curve
        self.smoothing = smoothing
        self.deadZone = deadZone
        self.minValue = minValue
        self.maxValue = maxValue
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        source = try c.decodeIfPresent(TrackingSourceID.self, forKey: .source) ?? .smile
        outputType = try c.decodeIfPresent(MIDIOutputType.self, forKey: .outputType) ?? .cc
        channel = try c.decodeIfPresent(Int.self, forKey: .channel) ?? 1
        midiNumber = try c.decodeIfPresent(Int.self, forKey: .midiNumber) ?? 11
        noteHigh = try c.decodeIfPresent(Int.self, forKey: .noteHigh) ?? 72
        noteContinuous = try c.decodeIfPresent(Bool.self, forKey: .noteContinuous) ?? false
        noteVelocity = try c.decodeIfPresent(Int.self, forKey: .noteVelocity) ?? 100
        noteScale = try c.decodeIfPresent(MusicalScale.self, forKey: .noteScale) ?? .pentatonic
        triggerThreshold = try c.decodeIfPresent(Float.self, forKey: .triggerThreshold) ?? 0.45
        scale = try c.decodeIfPresent(Float.self, forKey: .scale) ?? 1.0
        inverted = try c.decodeIfPresent(Bool.self, forKey: .inverted) ?? false
        curve = try c.decodeIfPresent(MappingCurve.self, forKey: .curve) ?? .linear
        smoothing = try c.decodeIfPresent(Float.self, forKey: .smoothing) ?? 0.25
        deadZone = try c.decodeIfPresent(Float.self, forKey: .deadZone) ?? 0.04
        minValue = try c.decodeIfPresent(Float.self, forKey: .minValue) ?? 0.0
        maxValue = try c.decodeIfPresent(Float.self, forKey: .maxValue) ?? 1.0
    }

    nonisolated func shape(rawValue: Float, isBipolar: Bool) -> Float {
        let clampedScale = max(0.1, min(4.0, scale))
        let clampedDZ = max(0, min(0.45, deadZone))
        let lo = max(0, min(1, min(minValue, maxValue)))
        let hi = max(lo, min(1, max(minValue, maxValue)))

        let unit: Float
        if isBipolar {
            let signed = max(-1, min(1, rawValue))
            if abs(signed) <= clampedDZ {
                unit = 0.5
            } else {
                let mag = (abs(signed) - clampedDZ) / max(0.01, 1.0 - clampedDZ)
                let scaledMag = min(1.0, mag * clampedScale)
                let curvedMag = curve.apply(scaledMag)
                let dir: Float = signed >= 0 ? 1.0 : -1.0
                unit = 0.5 + 0.5 * dir * curvedMag
            }
        } else {
            let v = max(0, min(1, rawValue))
            if v <= clampedDZ {
                unit = 0.0
            } else {
                let norm = (v - clampedDZ) / max(0.01, 1.0 - clampedDZ)
                unit = curve.apply(min(1.0, norm * clampedScale))
            }
        }

        let directed = inverted ? (1.0 - unit) : unit
        return lo + (hi - lo) * directed
    }

    var summaryLabel: String {
        switch outputType {
        case .disabled:
            return "Disabled"
        case .cc:
            if let name = ExternalOutputBridge.friendlyCCName(midiNumber) {
                return "\(name) (CC \(midiNumber)) · Ch \(channel)"
            }
            return "CC \(midiNumber) · Ch \(channel)"
        case .note:
            if noteContinuous {
                let lo = ExternalOutputBridge.midiNoteName(min(midiNumber, noteHigh))
                let hi = ExternalOutputBridge.midiNoteName(max(midiNumber, noteHigh))
                return "Notes \(lo)–\(hi) \(noteScale.rawValue) · Ch \(channel)"
            }
            return "Note \(ExternalOutputBridge.midiNoteName(midiNumber)) · Ch \(channel)"
        case .pitchBend:
            return "Pitch Bend · Ch \(channel)"
        case .channelPressure:
            return "Ch Pressure · Ch \(channel)"
        case .polyAftertouch:
            return "Poly AT \(ExternalOutputBridge.midiNoteName(midiNumber)) · Ch \(channel)"
        case .mpePitch:
            return "MPE Pitch · Ch \(max(2, channel))"
        case .mpePressure:
            return "MPE Press · Ch \(max(2, channel))"
        case .mpeTimbre:
            return "MPE Timbre (CC74) · Ch \(max(2, channel))"
        case .programChange:
            return "Program \(midiNumber) · Ch \(channel)"
        }
    }
}

enum OSCFormatMode: String, CaseIterable, Identifiable, Codable, Sendable {
    case surgeXT = "Surge XT"
    case auralis = "Generic (/auralis)"
    var id: String { rawValue }
}

struct MIDIOutputReadout: Identifiable, Equatable, Sendable {
    let id: String
    let label: String
    let value: String
}

struct MIDISetupPreset: Identifiable, Codable, Equatable, Sendable {
    var id: UUID = UUID()
    var name: String
    var rules: [MIDIMappingRule]
}

/// Layer 2 & Transport Bridge: converts pure Layer 1 tracking telemetry into
/// standards-compliant CoreMIDI / BLE MIDI messages and deadband/rate-limited UDP OSC.
@MainActor
final class ExternalOutputBridge: ObservableObject {
    private static let rulesStorageKey = "auralis.midiRules.v2"
    private static let rulesInitializedKey = "auralis.midiRules.initialized.v4"
    private static let savedSetupsStorageKey = "auralis.midiSetups.v1"
    private static let oscHostKey = "auralis.oscHost.v1"
    private static let oscPortKey = "auralis.oscPort.v1"
    private static let oscFormatKey = "auralis.oscFormat.v1"

    nonisolated static func friendlyCCName(_ cc: Int) -> String? {
        switch cc {
        case 1: return "Mod Wheel"
        case 7: return "Volume"
        case 10: return "Pan"
        case 11: return "Expression"
        case 71: return "Resonance"
        case 74: return "Filter Cutoff"
        case 91: return "Reverb"
        case 93: return "Chorus"
        case 94: return "Echo / Delay"
        default: return nil
        }
    }

    @Published var midiEnabled: Bool = false {
        didSet {
            if midiEnabled {
                ensureMIDISetup()
                refreshDestinations()
            } else {
                allNotesOff()
            }
        }
    }

    @Published var mpeEnabled: Bool = false {
        didSet {
            if midiEnabled && mpeEnabled {
                sendMPEConfiguration()
            }
        }
    }

    @Published var oscEnabled: Bool = false {
        didSet {
            if oscEnabled {
                reconnectOSC()
            } else {
                disconnectOSC()
            }
        }
    }

    @Published var oscHost: String = UserDefaults.standard.string(forKey: "auralis.oscHost.v1") ?? "192.168.0.110" {
        didSet {
            UserDefaults.standard.set(oscHost, forKey: Self.oscHostKey)
            if oscEnabled && oldValue != oscHost {
                reconnectOSC()
            }
        }
    }
    @Published var oscPort: String = UserDefaults.standard.string(forKey: "auralis.oscPort.v1") ?? "9000" {
        didSet {
            UserDefaults.standard.set(oscPort, forKey: Self.oscPortKey)
            if oscEnabled && oldValue != oscPort {
                reconnectOSC()
            }
        }
    }
    @Published var oscFormat: OSCFormatMode = {
        if let raw = UserDefaults.standard.string(forKey: "auralis.oscFormat.v1"),
           let mode = OSCFormatMode(rawValue: raw) {
            return mode
        }
        return .surgeXT
    }() {
        didSet { UserDefaults.standard.set(oscFormat.rawValue, forKey: Self.oscFormatKey) }
    }

    /// When non-nil (e.g. while calibrating/editing one gesture), ONLY this rule streams live MIDI/OSC.
    @Published var isolatedPreviewRule: MIDIMappingRule? = nil
    private var learnMuteUntil: TimeInterval = 0
    @Published var outputRateHz: Int = 20 {
        didSet {
            if ![10, 20, 30, 60].contains(outputRateHz) {
                outputRateHz = max(10, min(60, outputRateHz))
            }
        }
    }
    @Published var oscDeadband: Float = 0.015 {
        didSet { oscDeadband = max(0.001, min(0.25, oscDeadband)) }
    }

    @Published var midiDestinationCount: Int = 0
    @Published var midiDestinationNames: [String] = []
    @Published var bleAdvertisingActive: Bool = false
    @Published var oscStatus: String = "Idle"

    /// User-defined unlimited MIDI mapping rules. Starts with 1 clean rule (Mouth Size -> Play Notes Ch 1).
    @Published var rules: [MIDIMappingRule] = ExternalOutputBridge.loadSavedRules() {
        didSet { persistRules() }
    }

    @Published var savedSetups: [MIDISetupPreset] = ExternalOutputBridge.loadSavedSetups() {
        didSet { persistSetups() }
    }

    // Legacy compatibility fields (still exposed for older controls/tests)
    @Published var mapping = ExternalMIDIMapping()
    @Published var midiChannel = 1 {
        didSet { midiChannel = max(1, min(16, midiChannel)) }
    }
    @Published var midiNoteLow = 36 {
        didSet { midiNoteLow = max(0, min(127, midiNoteLow)) }
    }
    @Published var midiNoteHigh = 96 {
        didSet { midiNoteHigh = max(0, min(127, midiNoteHigh)) }
    }
    @Published var midiNotesAscending = true
    @Published var midiSmoothing: Float = 0.35

    // Diagnostics telemetry (Layer 1, MIDI, BLE, OSC)
    @Published private(set) var latestTrackingValues: [TrackingSourceID: Float] = [:]
    @Published private(set) var liveRuleMessages: [TrackingSourceID: String] = [:]
    @Published private(set) var latestMIDIReadouts: [MIDIOutputReadout] = []
    @Published private(set) var recentMIDILog: [String] = []
    @Published private(set) var lastMIDIMessageSummary: String = "None"
    @Published private(set) var activeLearnLabel: String = ""
    @Published private(set) var lastOSCPacket: String = "None"
    @Published private(set) var oscMessagesPerSecond: Int = 0
    @Published private(set) var midiMessagesPerSecond: Int = 0

    // CoreMIDI handles
    private var midiClient: MIDIClientRef = 0
    private var outputPort: MIDIPortRef = 0
    private var virtualSource: MIDIEndpointRef = 0
    private var activeDestinations: [MIDIEndpointRef] = []

    // Per-rule change detection / smoothing state
    private var smoothedRuleValues: [UUID: Float] = [:]
    private var lastSentCC: [UInt16: UInt8] = [:]
    private var lastSentBend: [UInt8: Int] = [:]
    private var lastSentPressure: [UInt8: UInt8] = [:]
    private var lastSentPolyAT: [UInt16: UInt8] = [:]
    private var lastSentProgram: [UInt8: UInt8] = [:]
    private var activeRuleNotes: [UUID: (channel: UInt8, note: UInt8)] = [:]
    private var lastRuleNoteTime: [UUID: TimeInterval] = [:]
    private var previousThresholdState: [UUID: Bool] = [:]

    // OSC change detection & rate limiting
    private var lastOSCValues: [TrackingSourceID: Float] = [:]
    private var lastDispatchTimestamp: TimeInterval = 0
    private var lastStompLeftID: UInt32 = 0
    private var lastStompRightID: UInt32 = 0
    private var trainSweepTimer: Timer?
    private var trainSweepStep: Int = 0
    private var rateWindowStart: TimeInterval = 0
    private var oscRateCounter: Int = 0
    private var midiRateCounter: Int = 0
    private var readoutMap: [String: String] = [:]

    // Wi-Fi UDP OSC connection
    private var oscConnection: NWConnection?
    private let oscQueue = DispatchQueue(label: "com.timspinops.lidarsounds.osc", qos: .userInteractive)

    // MARK: - Rule Management & Persistence

    private static func loadSavedRules() -> [MIDIMappingRule] {
        if let data = UserDefaults.standard.data(forKey: rulesStorageKey),
           let decoded = try? JSONDecoder().decode([MIDIMappingRule].self, from: data) {
            if !decoded.isEmpty || UserDefaults.standard.bool(forKey: rulesInitializedKey) {
                return decoded
            }
        }
        UserDefaults.standard.set(true, forKey: rulesInitializedKey)
        let defaults: [MIDIMappingRule] = [
            MIDIMappingRule(
                source: .mouthOpen,
                outputType: .note,
                channel: 1,
                midiNumber: 48,
                noteHigh: 72,
                noteContinuous: true,
                noteVelocity: 100,
                noteScale: .pentatonic,
                triggerThreshold: 0.12
            )
        ]
        if let data = try? JSONEncoder().encode(defaults) {
            UserDefaults.standard.set(data, forKey: rulesStorageKey)
        }
        return defaults
    }

    private static func loadSavedSetups() -> [MIDISetupPreset] {
        guard let data = UserDefaults.standard.data(forKey: savedSetupsStorageKey),
              let decoded = try? JSONDecoder().decode([MIDISetupPreset].self, from: data) else {
            return []
        }
        return decoded
    }

    private func persistSetups() {
        if let data = try? JSONEncoder().encode(savedSetups) {
            UserDefaults.standard.set(data, forKey: Self.savedSetupsStorageKey)
        }
    }

    func saveSetup(named name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if let idx = savedSetups.firstIndex(where: { $0.name.caseInsensitiveCompare(trimmed) == .orderedSame }) {
            savedSetups[idx].rules = rules
        } else {
            savedSetups.append(MIDISetupPreset(name: trimmed, rules: rules))
        }
    }

    func loadSetup(_ preset: MIDISetupPreset) {
        allNotesOff()
        rules = preset.rules
    }

    func deleteSetup(id: UUID) {
        savedSetups.removeAll { $0.id == id }
    }

    private func persistRules() {
        UserDefaults.standard.set(true, forKey: Self.rulesInitializedKey)
        if let data = try? JSONEncoder().encode(rules) {
            UserDefaults.standard.set(data, forKey: Self.rulesStorageKey)
        }
    }

    func addRule(_ rule: MIDIMappingRule) {
        rules.append(rule)
    }

    func updateRule(_ rule: MIDIMappingRule) {
        if let idx = rules.firstIndex(where: { $0.id == rule.id }) {
            rules[idx] = rule
        } else {
            rules.append(rule)
        }
    }

    /// Replaces ALL rules for `source` with a single clean rule (prevents duplicate ghost rules
    /// on old channels from overwriting live output or blocking Channel/Message edits).
    func replaceRule(for source: TrackingSourceID, with rule: MIDIMappingRule) {
        for existing in rules where existing.source == source {
            releaseRuleState(id: existing.id)
        }
        rules.removeAll { $0.source == source }
        if rule.enabled && rule.outputType != .disabled {
            rules.append(rule)
            liveRuleMessages[source] = "Ch\(rule.channel) \(rule.summaryLabel)"
        } else {
            liveRuleMessages.removeValue(forKey: source)
        }
    }

    func deleteRule(id: UUID) {
        releaseRuleState(id: id)
        rules.removeAll { $0.id == id }
    }

    func clearAllRules() {
        for rule in rules { releaseRuleState(id: rule.id) }
        rules.removeAll()
        allNotesOff()
    }

    func loadStarterFaceRules() {
        let starters = [
            MIDIMappingRule(source: .eyebrowRaise, outputType: .cc, channel: 1, midiNumber: 74, curve: .exponential),
            MIDIMappingRule(source: .smile, outputType: .cc, channel: 1, midiNumber: 11, curve: .linear),
            MIDIMappingRule(source: .headRoll, outputType: .pitchBend, channel: 1, midiNumber: 0, curve: .linear),
            MIDIMappingRule(source: .blinkLeft, outputType: .note, channel: 1, midiNumber: 60, triggerThreshold: 0.65)
        ]
        for rule in starters {
            rules.append(rule)
        }
    }

    private func releaseRuleState(id: UUID) {
        if let active = activeRuleNotes.removeValue(forKey: id) {
            sendMIDIBatch([[0x80 | active.channel, active.note, 0]])
        }
        smoothedRuleValues.removeValue(forKey: id)
        previousThresholdState.removeValue(forKey: id)
    }

    // MARK: - CoreMIDI / BLE MIDI Setup & Standards-Compliant Output

    func refreshDestinations() {
        let total = MIDIGetNumberOfDestinations()
        var valid: [MIDIEndpointRef] = []
        var names: [String] = []
        for i in 0..<total {
            let ep = MIDIGetDestination(i)
            guard ep != 0 else { continue }
            var offline: Int32 = 0
            MIDIObjectGetIntegerProperty(ep, kMIDIPropertyOffline, &offline)
            guard offline == 0 else { continue }
            valid.append(ep)
            names.append(Self.endpointDisplayName(ep))
        }
        activeDestinations = valid
        midiDestinationCount = valid.count
        midiDestinationNames = names
    }

    private static func endpointDisplayName(_ ep: MIDIEndpointRef) -> String {
        var nameRef: Unmanaged<CFString>?
        if MIDIObjectGetStringProperty(ep, kMIDIPropertyDisplayName, &nameRef) == noErr,
           let cfStr = nameRef?.takeRetainedValue() {
            return cfStr as String
        }
        var rawRef: Unmanaged<CFString>?
        if MIDIObjectGetStringProperty(ep, kMIDIPropertyName, &rawRef) == noErr,
           let cfStr = rawRef?.takeRetainedValue() {
            return cfStr as String
        }
        return "MIDI Device"
    }

    private func ensureMIDISetup() {
        if midiClient == 0 {
            var client: MIDIClientRef = 0
            let status = MIDIClientCreateWithBlock("AuralisMIDI" as CFString, &client) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.refreshDestinations()
                }
            }
            guard status == noErr else { return }
            midiClient = client
        }

        if outputPort == 0 {
            var port: MIDIPortRef = 0
            if MIDIOutputPortCreate(midiClient, "AuralisOut" as CFString, &port) == noErr {
                outputPort = port
            }
        }

        if virtualSource == 0 {
            var src: MIDIEndpointRef = 0
            if MIDISourceCreate(midiClient, "Auralis MIDI Out" as CFString, &src) == noErr {
                virtualSource = src
            }
        }
    }

    private func sendMPEConfiguration() {
        // MPE Lower Zone (master ch 1, 15 member channels) + 48-semitone bend range
        let batch: [[UInt8]] = [
            [0xB0, 101, 0],
            [0xB0, 100, 6],
            [0xB0, 6, 15],
            [0xB1, 101, 0],
            [0xB1, 100, 0],
            [0xB1, 6, 48]
        ]
        sendMIDIBatch(batch)
    }

    private func sendMIDIBatch(_ messages: [[UInt8]]) {
        guard !messages.isEmpty else { return }
        ensureMIDISetup()
        guard outputPort != 0 || virtualSource != 0 else { return }

        if activeDestinations.count != MIDIGetNumberOfDestinations() {
            refreshDestinations()
        }

        let bufferSize = 1024
        let rawBuffer = UnsafeMutableRawPointer.allocate(byteCount: bufferSize, alignment: 4)
        defer { rawBuffer.deallocate() }
        let packetListPtr = rawBuffer.assumingMemoryBound(to: MIDIPacketList.self)

        func flushPacketList() {
            if outputPort != 0 {
                for dest in activeDestinations where dest != 0 {
                    MIDISend(outputPort, dest, packetListPtr)
                }
            }
            if virtualSource != 0 {
                MIDIReceived(virtualSource, packetListPtr)
            }
        }

        var current = MIDIPacketListInit(packetListPtr)
        let nowTimestamp = mach_absolute_time()
        var hasQueuedPackets = false

        for msg in messages where !msg.isEmpty {
            let added = msg.withUnsafeBufferPointer { buf -> UnsafeMutablePointer<MIDIPacket>? in
                guard let base = buf.baseAddress else { return nil }
                return MIDIPacketListAdd(packetListPtr, bufferSize, current, nowTimestamp, buf.count, base)
            }
            if let next = added {
                current = next
                hasQueuedPackets = true
            } else {
                flushPacketList()
                current = MIDIPacketListInit(packetListPtr)
                hasQueuedPackets = false
                if let next = msg.withUnsafeBufferPointer({ buf -> UnsafeMutablePointer<MIDIPacket>? in
                    guard let base = buf.baseAddress else { return nil }
                    return MIDIPacketListAdd(packetListPtr, bufferSize, current, nowTimestamp, buf.count, base)
                }) {
                    current = next
                    hasQueuedPackets = true
                }
            }
        }

        if hasQueuedPackets {
            flushPacketList()
        }

        midiRateCounter += messages.count
        for msg in messages {
            recordMIDIDiagnostic(msg, transport: "MIDI")
        }
    }

    func clearDiagnosticsLog() {
        recentMIDILog.removeAll()
        readoutMap.removeAll()
        latestMIDIReadouts.removeAll()
        lastMIDIMessageSummary = "None"
    }

    private func recordMIDIDiagnostic(_ bytes: [UInt8], transport: String = "MIDI") {
        guard !bytes.isEmpty else { return }
        let status = bytes[0] & 0xF0
        let ch = Int(bytes[0] & 0x0F) + 1
        let d1 = bytes.count > 1 ? Int(bytes[1]) : 0
        let d2 = bytes.count > 2 ? Int(bytes[2]) : 0

        let key: String
        let valStr: String
        let logLine: String

        switch status {
        case 0xB0:
            let ccName = Self.friendlyCCName(d1).map { " (\($0))" } ?? ""
            key = "Ch \(ch) · CC \(d1)\(ccName)"
            valStr = "\(d2)"
            logLine = "[\(transport)] Ch \(ch) · CC \(d1)\(ccName) = \(d2)"
        case 0xE0:
            let bend14 = d1 | (d2 << 7)
            key = "Ch \(ch) · Pitch Bend"
            valStr = "\(bend14)"
            logLine = "[\(transport)] Ch \(ch) · Pitch Bend = \(bend14)"
        case 0x90:
            let noteName = Self.midiNoteName(d1)
            key = "Ch \(ch) · Note On"
            valStr = "\(noteName) (#\(d1)) vel \(d2)"
            logLine = "[\(transport)] Ch \(ch) · Note On \(noteName) (#\(d1)) vel \(d2)"
        case 0x80:
            let noteName = Self.midiNoteName(d1)
            key = "Ch \(ch) · Note Off"
            valStr = "\(noteName) (#\(d1))"
            logLine = "[\(transport)] Ch \(ch) · Note Off \(noteName) (#\(d1))"
        case 0xD0:
            key = "Ch \(ch) · Ch Pressure"
            valStr = "\(d1)"
            logLine = "[\(transport)] Ch \(ch) · Ch Pressure = \(d1)"
        case 0xA0:
            let noteName = Self.midiNoteName(d1)
            key = "Ch \(ch) · Poly AT \(noteName)"
            valStr = "\(d2)"
            logLine = "[\(transport)] Ch \(ch) · Poly AT \(noteName) (#\(d1)) = \(d2)"
        case 0xC0:
            key = "Ch \(ch) · Program"
            valStr = "\(d1)"
            logLine = "[\(transport)] Ch \(ch) · Program Change #\(d1)"
        default:
            return
        }

        lastMIDIMessageSummary = logLine
        readoutMap[key] = valStr
        latestMIDIReadouts = readoutMap
            .sorted { $0.key < $1.key }
            .map { MIDIOutputReadout(id: $0.key, label: $0.key, value: $0.value) }
        recentMIDILog.insert(logLine, at: 0)
        if recentMIDILog.count > 16 {
            recentMIDILog.removeLast(recentMIDILog.count - 16)
        }
    }

    func allNotesOff() {
        var batch: [[UInt8]] = []
        for (_, active) in activeRuleNotes {
            batch.append([0x80 | active.channel, active.note, 0])
        }
        activeRuleNotes.removeAll()
        previousThresholdState.removeAll()
        smoothedRuleValues.removeAll()

        for ch: UInt8 in 0..<16 {
            batch.append([0xE0 | ch, 0, 64])
            batch.append([0xB0 | ch, 120, 0])
            batch.append([0xB0 | ch, 123, 0])
        }
        if midiEnabled {
            sendMIDIBatch(batch)
        }
        if oscEnabled && oscFormat == .surgeXT {
            sendOSC(address: "/allnotesoff", floats: [])
        }
        lastSentCC.removeAll()
        lastSentBend.removeAll()
        lastSentPressure.removeAll()
        lastSentPolyAT.removeAll()
    }

    /// Sends a single Real-Time MIDI Clock byte (`0xF8` Tick, `0xFA` Start, `0xFC` Stop).
    func sendMIDIClockByte(_ byte: UInt8) {
        guard midiEnabled || midiDestinationCount > 0 else { return }
        sendMIDIBatch([[byte]])
    }

    func sendTestNote() {
        let ch = UInt8(max(0, min(15, midiChannel - 1)))
        if midiEnabled || !oscEnabled {
            if !midiEnabled { midiEnabled = true }
            ensureMIDISetup()
            refreshDestinations()
            sendMIDIBatch([[0x90 | ch, 60, 100]])
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
                self?.sendMIDIBatch([[0x80 | ch, 60, 0]])
            }
        }
        if oscEnabled {
            if oscConnection == nil {
                reconnectOSC()
            }
            if oscFormat == .surgeXT {
                sendOSC(address: "/mnote", floats: [60.0, 100.0])
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
                    self?.sendOSC(address: "/mnote", floats: [60.0, 0.0])
                }
            } else {
                sendOSC(address: "/auralis/test", floats: [1.0])
            }
        }
    }

    /// Continuous isolated MIDI Learn sweep: silences ALL other gestures indefinitely
    /// and pulses ONLY `rule` every 0.28s until `stopTrainingSweep()` is called.
    func startTrainingSweep(for rule: MIDIMappingRule) {
        stopTrainingSweep()
        guard rule.outputType != .disabled else { return }
        isolatedPreviewRule = rule
        learnMuteUntil = Date.distantFuture.timeIntervalSinceReferenceDate
        activeLearnLabel = "TRAINING \(rule.summaryLabel) — ALL OTHERS MUTED (click Learn in synth, then tap TRAIN to stop)"
        if !midiEnabled && !oscEnabled { midiEnabled = true }
        ensureMIDISetup()
        refreshDestinations()
        if oscEnabled && oscConnection == nil { reconnectOSC() }

        trainSweepStep = 0
        emitTrainingSweepStep(for: rule)
        trainSweepTimer = Timer.scheduledTimer(withTimeInterval: 0.28, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.isolatedPreviewRule?.id == rule.id else { return }
                self.emitTrainingSweepStep(for: rule)
            }
        }
    }

    private func emitTrainingSweepStep(for rule: MIDIMappingRule) {
        let ch = UInt8(max(0, min(15, rule.channel - 1)))
        let mpeCh = UInt8(max(1, min(15, rule.channel - 1)))
        let num = UInt8(max(0, min(127, rule.midiNumber)))
        let ccSweep: [UInt8] = [16, 48, 84, 120, 84, 48]
        let bendSweep: [Float] = [0.5, 0.78, 0.95, 0.65, 0.25, 0.5]
        let step = trainSweepStep
        trainSweepStep &+= 1
        let bytes: [UInt8]
        switch rule.outputType {
        case .disabled: return
        case .cc:
            bytes = [0xB0 | ch, num, ccSweep[step % ccSweep.count]]
        case .note:
            let on = (step % 2 == 0)
            bytes = [on ? (0x90 | ch) : (0x80 | ch), num, on ? 100 : 0]
        case .pitchBend:
            bytes = Self.pitchBendBytes(value: bendSweep[step % bendSweep.count], channel: ch)
        case .channelPressure:
            bytes = [0xD0 | ch, ccSweep[step % ccSweep.count]]
        case .polyAftertouch:
            bytes = [0xA0 | ch, num, ccSweep[step % ccSweep.count]]
        case .mpePitch:
            bytes = Self.pitchBendBytes(value: bendSweep[step % bendSweep.count], channel: mpeCh)
        case .mpePressure:
            bytes = [0xD0 | mpeCh, ccSweep[step % ccSweep.count]]
        case .mpeTimbre:
            bytes = [0xB0 | mpeCh, 74, ccSweep[step % ccSweep.count]]
        case .programChange:
            bytes = [0xC0 | ch, num]
        }
        if midiEnabled || midiDestinationCount > 0 { sendMIDIBatch([bytes]) }
        if oscEnabled && oscFormat == .surgeXT { mirrorMIDIToSurgeOSC(bytes) }
    }

    func stopTrainingSweep() {
        trainSweepTimer?.invalidate()
        trainSweepTimer = nil
        isolatedPreviewRule = nil
        learnMuteUntil = 0
        activeLearnLabel = ""
    }

    /// Sends a 2.4-second isolated Learn sweep (mutes all other rules for 3.0s)
    /// so DAWs / Surge XT MIDI Learn cannot miss the exact Channel + CC/Note/Bend.
    func sendLearnPulse(for rule: MIDIMappingRule) {
        learnMuteUntil = Date.timeIntervalSinceReferenceDate + 3.0
        activeLearnLabel = "SWEEPING \(rule.summaryLabel)..."
        let ch = UInt8(max(0, min(15, rule.channel - 1)))
        let mpeCh = UInt8(max(1, min(15, rule.channel - 1)))
        let num = UInt8(max(0, min(127, rule.midiNumber)))

        if !midiEnabled && !oscEnabled { midiEnabled = true }
        ensureMIDISetup()
        refreshDestinations()
        if oscEnabled && oscConnection == nil {
            reconnectOSC()
        }

        let sweepSteps: [UInt8] = [10, 35, 64, 96, 127, 96, 64, 35, 10]
        let bendSteps: [Float] = [0.5, 0.72, 0.95, 0.72, 0.5, 0.25, 0.5]

        func emitNow(_ bytes: [UInt8]) {
            if midiEnabled || midiDestinationCount > 0 { sendMIDIBatch([bytes]) }
            if oscEnabled && oscFormat == .surgeXT {
                mirrorMIDIToSurgeOSC(bytes)
            }
        }

        switch rule.outputType {
        case .disabled:
            activeLearnLabel = ""
            return
        case .cc:
            for (idx, v) in sweepSteps.enumerated() {
                DispatchQueue.main.asyncAfter(deadline: .now() + Double(idx) * 0.24) { [weak self] in
                    guard self != nil else { return }
                    emitNow([0xB0 | ch, num, v])
                }
            }
        case .note:
            for i in 0..<3 {
                let start = Double(i) * 0.65
                DispatchQueue.main.asyncAfter(deadline: .now() + start) { [weak self] in
                    guard self != nil else { return }
                    emitNow([0x90 | ch, num, 100])
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + start + 0.30) { [weak self] in
                    guard self != nil else { return }
                    emitNow([0x80 | ch, num, 0])
                }
            }
        case .pitchBend:
            for (idx, v) in bendSteps.enumerated() {
                DispatchQueue.main.asyncAfter(deadline: .now() + Double(idx) * 0.26) { [weak self] in
                    guard self != nil else { return }
                    emitNow(Self.pitchBendBytes(value: v, channel: ch))
                }
            }
        case .channelPressure:
            for (idx, v) in sweepSteps.enumerated() {
                DispatchQueue.main.asyncAfter(deadline: .now() + Double(idx) * 0.24) { [weak self] in
                    guard self != nil else { return }
                    emitNow([0xD0 | ch, v])
                }
            }
        case .polyAftertouch:
            for (idx, v) in sweepSteps.enumerated() {
                DispatchQueue.main.asyncAfter(deadline: .now() + Double(idx) * 0.24) { [weak self] in
                    guard self != nil else { return }
                    emitNow([0xA0 | ch, num, v])
                }
            }
        case .mpePitch:
            for (idx, v) in bendSteps.enumerated() {
                DispatchQueue.main.asyncAfter(deadline: .now() + Double(idx) * 0.26) { [weak self] in
                    guard self != nil else { return }
                    emitNow(Self.pitchBendBytes(value: v, channel: mpeCh))
                }
            }
        case .mpePressure:
            for (idx, v) in sweepSteps.enumerated() {
                DispatchQueue.main.asyncAfter(deadline: .now() + Double(idx) * 0.24) { [weak self] in
                    guard self != nil else { return }
                    emitNow([0xD0 | mpeCh, v])
                }
            }
        case .mpeTimbre:
            for (idx, v) in sweepSteps.enumerated() {
                DispatchQueue.main.asyncAfter(deadline: .now() + Double(idx) * 0.24) { [weak self] in
                    guard self != nil else { return }
                    emitNow([0xB0 | mpeCh, 74, v])
                }
            }
        case .programChange:
            emitNow([0xC0 | ch, num])
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 2.6) { [weak self] in
            self?.activeLearnLabel = ""
        }
    }

    nonisolated static func compactMIDIString(_ bytes: [UInt8]) -> String {
        guard !bytes.isEmpty else { return "—" }
        let status = bytes[0] & 0xF0
        let ch = Int(bytes[0] & 0x0F) + 1
        let d1 = bytes.count > 1 ? Int(bytes[1]) : 0
        let d2 = bytes.count > 2 ? Int(bytes[2]) : 0
        switch status {
        case 0xB0: return "Ch\(ch) CC\(d1)=\(d2)"
        case 0xE0: return "Ch\(ch) PB=\(d1 | (d2 << 7))"
        case 0x90: return "Ch\(ch) \(midiNoteName(d1)) v\(d2)"
        case 0x80: return "Ch\(ch) Off \(midiNoteName(d1))"
        case 0xD0: return "Ch\(ch) AT=\(d1)"
        case 0xA0: return "Ch\(ch) PAT=\(d2)"
        case 0xC0: return "Ch\(ch) PC\(d1)"
        default: return "—"
        }
    }

    nonisolated static func surgeOSCPacket(forMIDI bytes: [UInt8]) -> (address: String, floats: [Float])? {
        guard !bytes.isEmpty else { return nil }
        let status = bytes[0] & 0xF0
        let ch = Float(bytes[0] & 0x0F)
        let d1 = bytes.count > 1 ? bytes[1] : 0
        let d2 = bytes.count > 2 ? bytes[2] : 0

        switch status {
        case 0x90:
            return ("/mnote", [Float(d1), Float(d2)])
        case 0x80:
            return ("/mnote", [Float(d1), 0.0])
        case 0xB0:
            if d1 == 120 || d1 == 123 { return ("/allnotesoff", []) }
            return ("/cc", [ch, Float(d1), Float(d2)])
        case 0xE0:
            let bend14 = Int(d1) | (Int(d2) << 7)
            let offset = max(-1.0, min(1.0, (Float(bend14) - 8192.0) / 8192.0))
            return ("/pbend", [ch, offset])
        case 0xD0:
            return ("/chan_at", [ch, Float(d1)])
        case 0xA0:
            return ("/poly_at", [ch, Float(d1), Float(d2)])
        default:
            return nil
        }
    }

    private func mirrorMIDIToSurgeOSC(_ bytes: [UInt8]) {
        guard let pkt = Self.surgeOSCPacket(forMIDI: bytes) else { return }
        sendOSC(address: pkt.address, floats: pkt.floats)
        if !midiEnabled {
            recordMIDIDiagnostic(bytes, transport: "OSC")
        }
    }

    // MARK: - Wi-Fi OSC (UDP, Deadband & Rate-Limited)

    func reconnectOSC() {
        disconnectOSC()
        let trimmedHost = oscHost.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedHost.isEmpty,
              let portNum = UInt16(oscPort.trimmingCharacters(in: .whitespacesAndNewlines)),
              let port = NWEndpoint.Port(rawValue: portNum) else {
            oscStatus = "Invalid host/port"
            return
        }

        let conn = NWConnection(host: NWEndpoint.Host(trimmedHost), port: port, using: .udp)
        conn.stateUpdateHandler = { [weak self] state in
            Task { @MainActor [weak self] in
                guard let self else { return }
                switch state {
                case .ready: self.oscStatus = "Streaming UDP \(trimmedHost):\(portNum)"
                case .preparing, .setup: self.oscStatus = "Connecting..."
                case .waiting(let err): self.oscStatus = "Waiting: \(err.localizedDescription)"
                case .failed(let err): self.oscStatus = "Failed: \(err.localizedDescription)"
                case .cancelled: self.oscStatus = "Idle"
                @unknown default: break
                }
            }
        }
        conn.start(queue: oscQueue)
        oscConnection = conn
    }

    private func disconnectOSC() {
        oscConnection?.cancel()
        oscConnection = nil
        oscStatus = "Idle"
        lastOSCValues.removeAll()
    }

    private func sendOSC(address: String, floats: [Float]) {
        if oscEnabled && oscConnection == nil {
            reconnectOSC()
        }
        guard let conn = oscConnection else { return }
        switch conn.state {
        case .failed, .cancelled:
            return
        default:
            break
        }
        let data = Self.encodeOSC(address: address, floats: floats)
        conn.send(content: data, completion: .contentProcessed { [weak self] error in
            if let error {
                Task { @MainActor [weak self] in
                    self?.oscStatus = "UDP Error: \(error.localizedDescription)"
                }
            }
        })
        if let first = floats.first {
            lastOSCPacket = String(format: "%@ = %.2f", address, first)
        } else {
            lastOSCPacket = address
        }
        oscRateCounter += 1
    }

    nonisolated static func shouldEmitOSC(
        newValue: Float,
        lastValue: Float?,
        deadband: Float
    ) -> Bool {
        guard let lastValue else { return true }
        return abs(newValue - lastValue) >= max(0.0005, deadband)
    }

    static func encodeOSC(address: String, floats: [Float]) -> Data {
        var data = Data()
        func appendPaddedString(_ s: String) {
            data.append(contentsOf: s.utf8)
            data.append(0)
            while data.count % 4 != 0 { data.append(0) }
        }
        appendPaddedString(address)
        appendPaddedString("," + String(repeating: "f", count: floats.count))
        for f in floats {
            var big = f.bitPattern.bigEndian
            withUnsafeBytes(of: &big) { data.append(contentsOf: $0) }
        }
        return data
    }

    // MARK: - Legacy Static MIDI Helpers (kept for unit tests)

    nonisolated static func mappedMIDINote(value: Float, low: Int, high: Int, ascending: Bool) -> UInt8 {
        let lower = max(0, min(127, low))
        let upper = max(lower, min(127, high))
        let normalized = max(0, min(1, value))
        let directed = ascending ? normalized : 1 - normalized
        return UInt8(lower + Int((Float(upper - lower) * directed).rounded()))
    }

    nonisolated static func stableMIDINote(
        value: Float,
        low: Int,
        high: Int,
        ascending: Bool,
        previous: UInt8?,
        hysteresis: Float = 0.12
    ) -> UInt8 {
        let target = mappedMIDINote(value: value, low: low, high: high, ascending: ascending)
        guard let previous, Int(previous) >= max(0, low), Int(previous) <= min(127, high),
              abs(Int(target) - Int(previous)) == 1 else {
            return target
        }
        let lower = max(0, min(127, low))
        let upper = max(lower, min(127, high))
        let normalized = max(0, min(1, value))
        let directed = ascending ? normalized : 1 - normalized
        let position = Float(lower) + Float(upper - lower) * directed
        if target > previous && position < Float(previous) + 0.5 + hysteresis {
            return previous
        }
        if target < previous && position > Float(previous) - 0.5 - hysteresis {
            return previous
        }
        return target
    }

    nonisolated static func midiNoteName(_ note: Int) -> String {
        let clamped = max(0, min(127, note))
        let names = MusicalPitchMapper.rootNoteNames
        return "\(names[clamped % 12])\((clamped / 12) - 1)"
    }

    nonisolated static func quantizedMIDINote(
        value: Float,
        low: Int,
        high: Int,
        scale: MusicalScale,
        previous: UInt8?,
        hysteresis: Float = 0.38
    ) -> UInt8 {
        let lo = max(0, min(127, min(low, high)))
        let hi = max(lo, min(127, max(low, high)))
        let clamped = max(0.0, min(1.0, value))
        let exact = Float(lo) + clamped * Float(hi - lo)
        let intervals = scale.intervals(customPitchClasses: [0, 2, 4, 7, 9])
        let candidates: [Int]
        if scale == .chromatic || intervals.isEmpty {
            candidates = Array(lo...hi)
        } else {
            let scaleNotes = (lo...hi).filter { intervals.contains($0 % 12) }
            candidates = scaleNotes.isEmpty ? Array(lo...hi) : scaleNotes
        }
        var best = candidates[0]
        var bestDist = Float.greatestFiniteMagnitude
        for candidate in candidates {
            let d = abs(Float(candidate) - exact)
            if d < bestDist {
                bestDist = d
                best = candidate
            }
        }
        if let prev = previous, candidates.contains(Int(prev)) {
            let distToPrev = abs(Float(prev) - exact)
            // Stay locked on previous scale note until crossing midpoint + hysteresis
            if distToPrev <= bestDist + hysteresis {
                return prev
            }
        }
        return UInt8(max(0, min(127, best)))
    }

    nonisolated static func pitchBendBytes(value: Float, channel: UInt8) -> [UInt8] {
        let bend14 = Int((max(0, min(1, value)) * 16383).rounded())
        return [
            0xE0 | (channel & 0x0F),
            UInt8(bend14 & 0x7F),
            UInt8((bend14 >> 7) & 0x7F)
        ]
    }

    // MARK: - Layer 1 Extraction & Rate-Limited Layer 2 Dispatch

    func processTrackingFrame(
        expr: ExpressionState,
        hands: HandTrackingSnapshot,
        handDistanceNormalized: Float,
        lidarMotion: Float,
        isRearLiDARActive: Bool,
        now: TimeInterval = Date.timeIntervalSinceReferenceDate
    ) {
        // Always update diagnostic rolling counters every 1.0s
        if rateWindowStart == 0 {
            rateWindowStart = now
        } else if now - rateWindowStart >= 1.0 {
            oscMessagesPerSecond = oscRateCounter
            midiMessagesPerSecond = midiRateCounter
            oscRateCounter = 0
            midiRateCounter = 0
            rateWindowStart = now
        }

        // Layer 1 snapshot extraction (zero MIDI or sound logic here)
        let xSortedHands = hands.hands.filter(\.detected).sorted { $0.screenPosition.x < $1.screenPosition.x }
        let leftHand = xSortedHands.first(where: { $0.screenPosition.x < 0.5 })
        let rightHand = xSortedHands.last(where: { $0.screenPosition.x >= 0.5 })
        let primary = hands.primaryHand.detected ? hands.primaryHand : nil

        var activeSources: [TrackingSourceID: Float] = [:]
        if expr.faceTracked {
            activeSources[.smile] = expr.smileAmount
            activeSources[.frown] = expr.frownAmount
            activeSources[.mouthOpen] = expr.mouthOpenAmount
            activeSources[.jawOpen] = expr.jawOpen
            activeSources[.eyebrowRaise] = expr.browRaiseAmount
            activeSources[.eyebrowRaiseLeft] = expr.leftBrowRaise
            activeSources[.eyebrowRaiseRight] = expr.rightBrowRaise
            activeSources[.eyeOpenLeft] = expr.leftEyeOpenness
            activeSources[.eyeOpenRight] = expr.rightEyeOpenness
            activeSources[.blinkLeft] = expr.blinkLeft
            activeSources[.blinkRight] = expr.blinkRight
            activeSources[.headYaw] = expr.headYaw
            activeSources[.headPitch] = expr.headPitch
            activeSources[.headRoll] = expr.headTilt
            activeSources[.noseWrinkle] = expr.noseWrinkle
            activeSources[.cheekRaise] = expr.cheekRaise
        }
        if let primary {
            activeSources[.handDistance] = handDistanceNormalized
            activeSources[.handHeight] = primary.heightNormalized
            activeSources[.handFingers] = Float(primary.fingerCount) / 5.0
            activeSources[.handSize] = primary.handSize
        }
        if let leftHand { activeSources[.leftHandHeight] = leftHand.heightNormalized }
        if let rightHand { activeSources[.rightHandHeight] = rightHand.heightNormalized }
        if hands.handCount >= 2 { activeSources[.twoHandSpread] = hands.twoHandSpread }
        if isRearLiDARActive { activeSources[.lidarMotion] = max(0, min(1, lidarMotion)) }
        if expr.bodyTracked {
            activeSources[.leftArm] = expr.leftArmHeight
            activeSources[.rightArm] = expr.rightArmHeight
            activeSources[.leftLeg] = expr.leftLegLift
            activeSources[.rightLeg] = expr.rightLegLift
            let leftPulse: Float = expr.leftStompID != lastStompLeftID ? expr.leftStompVelocity : 0
            let rightPulse: Float = expr.rightStompID != lastStompRightID ? expr.rightStompVelocity : 0
            lastStompLeftID = expr.leftStompID
            lastStompRightID = expr.rightStompID
            activeSources[.leftStomp] = leftPulse
            activeSources[.rightStomp] = rightPulse
        }

        latestTrackingValues = activeSources

        // Configurable rate limit (10 / 20 / 30 / 60 Hz)
        let interval = 1.0 / Double(max(10, min(60, outputRateHz)))
        guard now - lastDispatchTimestamp >= interval else { return }
        lastDispatchTimestamp = now

        // Layer 2: User-defined MIDI Rules (sent to CoreMIDI/BLE MIDI and/or Surge XT OSC)
        let wantsRuleEval = midiEnabled || (oscEnabled && oscFormat == .surgeXT)
        if wantsRuleEval && now >= learnMuteUntil {
            let activeRuleList: [MIDIMappingRule] = isolatedPreviewRule.map { [$0] } ?? rules
            var batch: [[UInt8]] = []
            for rule in activeRuleList {
                guard rule.enabled, rule.outputType != .disabled else {
                    if let active = activeRuleNotes.removeValue(forKey: rule.id) {
                        batch.append([0x80 | active.channel, active.note, 0])
                    }
                    continue
                }
                guard let raw = activeSources[rule.source] else {
                    if let active = activeRuleNotes.removeValue(forKey: rule.id) {
                        batch.append([0x80 | active.channel, active.note, 0])
                    }
                    continue
                }

                let shaped = rule.shape(rawValue: raw, isBipolar: rule.source.isBipolar)
                let retention = max(0, min(0.92, rule.smoothing))
                let smoothed: Float
                if let prev = smoothedRuleValues[rule.id] {
                    smoothed = prev * retention + shaped * (1.0 - retention)
                } else {
                    smoothed = shaped
                }
                smoothedRuleValues[rule.id] = smoothed

                let beforeCount = batch.count
                appendMIDIMessages(for: rule, value: smoothed, now: now, into: &batch)
                if batch.count > beforeCount, let latestBytes = batch.last {
                    liveRuleMessages[rule.source] = Self.compactMIDIString(latestBytes)
                }
            }
            if !batch.isEmpty {
                if midiEnabled {
                    sendMIDIBatch(batch)
                }
                if oscEnabled && oscFormat == .surgeXT {
                    for msg in batch {
                        mirrorMIDIToSurgeOSC(msg)
                    }
                }
            }
        }

        // Layer 2: Explicit Generic OSC Output (when in Generic /auralis mode)
        if oscEnabled && oscFormat == .auralis {
            for (source, value) in activeSources {
                if Self.shouldEmitOSC(newValue: value, lastValue: lastOSCValues[source], deadband: oscDeadband) {
                    lastOSCValues[source] = value
                    sendOSC(address: source.oscPath, floats: [value])
                }
            }
        }
    }

    private func appendMIDIMessages(for rule: MIDIMappingRule, value: Float, now: TimeInterval, into batch: inout [[UInt8]]) {
        let ch = UInt8(max(0, min(15, rule.channel - 1)))
        let mpeCh = UInt8(max(1, min(15, rule.channel - 1)))
        let midiNum = UInt8(max(0, min(127, rule.midiNumber)))
        let val7 = UInt8(max(0, min(127, Int((value * 127.0).rounded()))))

        switch rule.outputType {
        case .disabled:
            break

        case .cc:
            let cacheKey = UInt16(midiNum) | (UInt16(ch) << 7)
            let prev = lastSentCC[cacheKey]
            let atBoundary = (val7 == 0 || val7 == 127) && prev != val7
            if prev == nil || atBoundary || abs(Int(val7) - Int(prev!)) >= 2 {
                lastSentCC[cacheKey] = val7
                batch.append([0xB0 | ch, midiNum, val7])
            }

        case .pitchBend:
            let bend14 = max(0, min(16383, Int((value * 16383.0).rounded())))
            let prev = lastSentBend[ch] ?? 8192
            let atCenter = abs(bend14 - 8192) <= 32 && prev != 8192
            if lastSentBend[ch] == nil || atCenter || abs(bend14 - prev) >= 64 {
                let target = atCenter ? 8192 : bend14
                lastSentBend[ch] = target
                batch.append([0xE0 | ch, UInt8(target & 0x7F), UInt8((target >> 7) & 0x7F)])
            }

        case .mpePitch:
            let bend14 = max(0, min(16383, Int((value * 16383.0).rounded())))
            let prev = lastSentBend[mpeCh] ?? 8192
            let atCenter = abs(bend14 - 8192) <= 32 && prev != 8192
            if lastSentBend[mpeCh] == nil || atCenter || abs(bend14 - prev) >= 64 {
                let target = atCenter ? 8192 : bend14
                lastSentBend[mpeCh] = target
                batch.append([0xE0 | mpeCh, UInt8(target & 0x7F), UInt8((target >> 7) & 0x7F)])
            }

        case .channelPressure:
            let prev = lastSentPressure[ch]
            if prev == nil || abs(Int(val7) - Int(prev!)) >= 2 || ((val7 == 0 || val7 == 127) && prev != val7) {
                lastSentPressure[ch] = val7
                batch.append([0xD0 | ch, val7])
            }

        case .mpePressure:
            let prev = lastSentPressure[mpeCh]
            if prev == nil || abs(Int(val7) - Int(prev!)) >= 2 || ((val7 == 0 || val7 == 127) && prev != val7) {
                lastSentPressure[mpeCh] = val7
                batch.append([0xD0 | mpeCh, val7])
            }

        case .mpeTimbre:
            let cacheKey = UInt16(74) | (UInt16(mpeCh) << 7)
            let prev = lastSentCC[cacheKey]
            if prev == nil || abs(Int(val7) - Int(prev!)) >= 2 || ((val7 == 0 || val7 == 127) && prev != val7) {
                lastSentCC[cacheKey] = val7
                batch.append([0xB0 | mpeCh, 74, val7])
            }

        case .polyAftertouch:
            let cacheKey = UInt16(midiNum) | (UInt16(ch) << 7)
            let prev = lastSentPolyAT[cacheKey]
            if prev == nil || abs(Int(val7) - Int(prev!)) >= 2 || ((val7 == 0 || val7 == 127) && prev != val7) {
                lastSentPolyAT[cacheKey] = val7
                batch.append([0xA0 | ch, midiNum, val7])
            }

        case .note:
            let vel = UInt8(max(1, min(127, rule.noteVelocity)))
            if rule.noteContinuous {
                let isActive = value >= max(0.05, min(0.85, rule.triggerThreshold * 0.5))
                if !isActive {
                    if let old = activeRuleNotes.removeValue(forKey: rule.id) {
                        batch.append([0x80 | old.channel, old.note, 0])
                    }
                    return
                }
                let prevNote = activeRuleNotes[rule.id]?.note
                let targetNote = Self.quantizedMIDINote(
                    value: value,
                    low: rule.midiNumber,
                    high: rule.noteHigh,
                    scale: rule.noteScale,
                    previous: prevNote
                )
                let lastTime = lastRuleNoteTime[rule.id] ?? 0
                if prevNote != targetNote && (now - lastTime >= 0.12) {
                    if let old = activeRuleNotes.removeValue(forKey: rule.id) {
                        batch.append([0x80 | old.channel, old.note, 0])
                    }
                    batch.append([0x90 | ch, targetNote, vel])
                    activeRuleNotes[rule.id] = (channel: ch, note: targetNote)
                    lastRuleNoteTime[rule.id] = now
                }
            } else {
                let isTriggered = value >= max(0.05, min(0.95, rule.triggerThreshold))
                let wasTriggered = previousThresholdState[rule.id] ?? false
                if isTriggered && !wasTriggered {
                    if let old = activeRuleNotes.removeValue(forKey: rule.id) {
                        batch.append([0x80 | old.channel, old.note, 0])
                    }
                    batch.append([0x90 | ch, midiNum, vel])
                    activeRuleNotes[rule.id] = (channel: ch, note: midiNum)
                    lastRuleNoteTime[rule.id] = now
                } else if !isTriggered && wasTriggered {
                    if let old = activeRuleNotes.removeValue(forKey: rule.id) {
                        batch.append([0x80 | old.channel, old.note, 0])
                    }
                }
                previousThresholdState[rule.id] = isTriggered
            }

        case .programChange:
            let isTriggered = value >= max(0.05, min(0.95, rule.triggerThreshold))
            let wasTriggered = previousThresholdState[rule.id] ?? false
            if isTriggered && !wasTriggered && lastSentProgram[ch] != midiNum {
                lastSentProgram[ch] = midiNum
                batch.append([0xC0 | ch, midiNum])
            }
            previousThresholdState[rule.id] = isTriggered
        }
    }

    // Legacy entry point kept so any caller compiling against pushFrame still routes cleanly
    func pushFrame(
        frequencyHz: Float = 0,
        energy: Float = 0,
        pan: Float = 0,
        cutoffNorm: Float = 0,
        timbre: Float = 0,
        mode: SoundscapeMode = .expression,
        expr: ExpressionState,
        hand: TrackedHandState? = nil,
        hands: [TrackedHandState] = [],
        handDistanceNormalized: Float = 0,
        lidarMotion: Float = 0,
        handCount: Int = 0,
        twoHandSpread: Float = 0,
        arpeggiatorFrequencyHz: Float? = nil,
        arpeggiatorStepID: UInt32? = nil,
        continuousPitch: Bool = false
    ) {
        let snapshot = HandTrackingSnapshot(
            primaryHand: hand ?? TrackedHandState(),
            hands: hands,
            handCount: handCount,
            twoHandSpread: twoHandSpread
        )
        processTrackingFrame(
            expr: expr,
            hands: snapshot,
            handDistanceNormalized: handDistanceNormalized,
            lidarMotion: lidarMotion,
            isRearLiDARActive: lidarMotion > 0.02
        )
    }
}

// MARK: - Bluetooth MIDI Picker Sheet

struct BluetoothMIDIPickerSheet: UIViewControllerRepresentable {
    enum Role: String, Identifiable {
        case central
        case peripheral
        var id: String { rawValue }
    }

    let role: Role

    func makeUIViewController(context: Context) -> UIViewController {
        #if !targetEnvironment(simulator)
        switch role {
        case .central:
            return CABTMIDICentralViewController()
        case .peripheral:
            return CABTMIDILocalPeripheralViewController()
        }
        #else
        let vc = UIViewController()
        vc.view.backgroundColor = .black
        return vc
        #endif
    }

    func updateUIViewController(_ uiViewController: UIViewController, context: Context) {}
}
