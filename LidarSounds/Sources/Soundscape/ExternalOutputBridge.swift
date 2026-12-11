import CoreAudioKit
import CoreMIDI
import Foundation
import Network
import SwiftUI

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
    var handDistanceCC: MIDICCTarget = .pitchBend
    var handHeightCC: MIDICCTarget = .expression
    var leftHandCC: MIDICCTarget = .off
    var rightHandCC: MIDICCTarget = .off
    var fingersCC: MIDICCTarget = .cutoff
    var handSizeCC: MIDICCTarget = .resonance
    var twoHandSpreadCC: MIDICCTarget = .cutoff
    var mouthOpenCC: MIDICCTarget = .cutoff
    var smileCC: MIDICCTarget = .reverb
    var frownCC: MIDICCTarget = .off
    var browCC: MIDICCTarget = .echo
    var leftBrowCC: MIDICCTarget = .off
    var rightBrowCC: MIDICCTarget = .off
    var headTiltCC: MIDICCTarget = .off
    var eyeOpennessCC: MIDICCTarget = .off
    var leftEyeCC: MIDICCTarget = .off
    var rightEyeCC: MIDICCTarget = .off
    var reachCC: MIDICCTarget = .off
    var armSpreadCC: MIDICCTarget = .off
    var horizontalCC: MIDICCTarget = .off
    var lidarMotionCC: MIDICCTarget = .noteAndModWheel
}

/// Streams real-time performance telemetry from SoundJester to CoreMIDI / Bluetooth MIDI
/// and Wi-Fi OSC over UDP (`Network.framework`).
@MainActor
final class ExternalOutputBridge: ObservableObject {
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
            if midiEnabled {
                if mpeEnabled { sendMPEConfiguration() }
                else { sendStandardPitchBendRange() }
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

    @Published var oscHost: String = "192.168.1.100"
    @Published var oscPort: String = "9000"
    @Published var midiDestinationCount: Int = 0
    @Published var oscStatus: String = "Idle"
    @Published var mapping = ExternalMIDIMapping()
    @Published var midiChannel = 1 {
        didSet {
            midiChannel = max(1, min(16, midiChannel))
            allNotesOff()
        }
    }
    @Published var midiNoteLow = 36 {
        didSet {
            midiNoteLow = max(0, min(127, midiNoteLow))
        }
    }
    @Published var midiNoteHigh = 96 {
        didSet {
            midiNoteHigh = max(0, min(127, midiNoteHigh))
            if midiEnabled { sendStandardPitchBendRange() }
        }
    }
    @Published var midiNotesAscending = true
    @Published var midiSmoothing: Float = 0.72

    // CoreMIDI handles
    private var midiClient: MIDIClientRef = 0
    private var outputPort: MIDIPortRef = 0
    private var activeNote: UInt8?
    private var activeChannel: UInt8 = 0
    private var lastCCValues: [UInt16: UInt8] = [:]
    private var lastPressure: UInt8 = 255
    private var lastBend: Int = 8192
    private var lastBendChannel: UInt8?
    private var expressionBendWasActive = false
    private var lastArpeggiatorStepID: UInt32?
    private var configuredBendChannel: UInt8?
    private var configuredBendRange: UInt8?
    private var activeMappedNotes: [String: UInt8] = [:]
    private var mappedNoteReferenceCounts: [UInt8: Int] = [:]
    private var smoothedMappingValues: [String: Float] = [:]

    // Wi-Fi UDP OSC connection
    private var oscConnection: NWConnection?
    private let oscQueue = DispatchQueue(label: "com.timspinops.lidarsounds.osc", qos: .userInteractive)

    // MARK: - CoreMIDI / MPE

    func refreshDestinations() {
        let count = MIDIGetNumberOfDestinations()
        midiDestinationCount = count
        if midiEnabled && count > 0 {
            if mpeEnabled { sendMPEConfiguration() }
            else { sendStandardPitchBendRange() }
        }
    }

    private func ensureMIDISetup() {
        guard midiClient == 0 else { return }
        var client: MIDIClientRef = 0
        let status = MIDIClientCreateWithBlock("SoundJesterMIDI" as CFString, &client) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refreshDestinations()
            }
        }
        guard status == noErr else { return }
        midiClient = client

        var port: MIDIPortRef = 0
        if MIDIOutputPortCreate(client, "SoundJesterOut" as CFString, &port) == noErr {
            outputPort = port
        }
    }

    private func sendMPEConfiguration() {
        let channel = midiChannelByte
        sendMIDI([0xB0 | channel, 101, 0])
        sendMIDI([0xB0 | channel, 100, 6])
        sendMIDI([0xB0 | channel, 6, 7])
    }

    private func sendStandardPitchBendRange() {
        let channel = midiChannelByte
        let range = midiNoteRange
        let center = (range.lowerBound + range.upperBound) / 2
        let bendRange = UInt8(max(1, min(64, max(center - range.lowerBound, range.upperBound - center))))
        guard configuredBendChannel != channel || configuredBendRange != bendRange else { return }
        sendMIDI([0xB0 | channel, 101, 0])
        sendMIDI([0xB0 | channel, 100, 0])
        sendMIDI([0xB0 | channel, 6, bendRange])
        sendMIDI([0xB0 | channel, 101, 127])
        sendMIDI([0xB0 | channel, 100, 127])
        configuredBendChannel = channel
        configuredBendRange = bendRange
    }

    private func sendMIDI(_ bytes: [UInt8]) {
        guard outputPort != 0, !bytes.isEmpty else { return }
        let destCount = MIDIGetNumberOfDestinations()
        if destCount != midiDestinationCount {
            midiDestinationCount = destCount
        }
        guard destCount > 0 else { return }

        var packetList = MIDIPacketList()
        let first = MIDIPacketListInit(&packetList)
        let added = bytes.withUnsafeBufferPointer { buf -> UnsafeMutablePointer<MIDIPacket>? in
            guard let base = buf.baseAddress else { return nil }
            return MIDIPacketListAdd(&packetList, MemoryLayout<MIDIPacketList>.size, first, 0, buf.count, base)
        }
        guard added != nil else { return }

        for i in 0..<destCount {
            let dest = MIDIGetDestination(i)
            if dest != 0 {
                MIDISend(outputPort, dest, &packetList)
            }
        }
    }

    func allNotesOff() {
        if let note = activeNote {
            sendMIDI([0x80 | activeChannel, note, 0])
            activeNote = nil
        }
        activeMappedNotes.removeAll()
        mappedNoteReferenceCounts.removeAll()
        for ch: UInt8 in 0..<16 {
            sendMIDI([0xE0 | ch, 0, 64])
            sendMIDI([0xB0 | ch, 120, 0])
            sendMIDI([0xB0 | ch, 123, 0])
        }
        lastArpeggiatorStepID = nil
        lastBendChannel = nil
        lastBend = 8192
        expressionBendWasActive = false
        smoothedMappingValues.removeAll()
        lastCCValues.removeAll()
    }

    // MARK: - Wi-Fi OSC (UDP)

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
    }

    private func sendOSC(address: String, floats: [Float]) {
        guard let conn = oscConnection, conn.state == .ready else { return }
        let data = Self.encodeOSC(address: address, floats: floats)
        conn.send(content: data, completion: .contentProcessed { _ in })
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

    func sendTestNote() {
        if !midiEnabled { midiEnabled = true }
        ensureMIDISetup()
        refreshDestinations()
        let ch = midiChannelByte
        sendMIDI([0x90 | ch, 60, 100])
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
            self?.sendMIDI([0x80 | ch, 60, 0])
        }
        if oscEnabled {
            sendOSC(address: "/auralis/note", floats: [60, 261.63, 0.9])
        }
    }

    private func sendMappedCC(_ target: MIDICCTarget, normValue: Float, channel: UInt8) {
        guard target.rawValue >= 0 else { return }
        let ccNum = UInt8(target.rawValue)
        let val = UInt8(max(0, min(127, Int(max(0, min(1, normValue)) * 127.0))))
        let cacheKey = UInt16(ccNum) | (UInt16(channel) << 7)
        let prev = Int(lastCCValues[cacheKey] ?? 255)
        if abs(Int(val) - prev) >= 2 {
            lastCCValues[cacheKey] = val
            sendMIDI([0xB0 | channel, ccNum, val])
        }
    }

    private var midiChannelByte: UInt8 {
        UInt8(max(0, min(15, midiChannel - 1)))
    }

    private var midiNoteRange: ClosedRange<Int> {
        let low = max(0, min(127, midiNoteLow))
        let high = max(low, min(127, midiNoteHigh))
        return low...high
    }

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

    nonisolated static func pitchBendBytes(value: Float, channel: UInt8) -> [UInt8] {
        let bend14 = Int((max(0, min(1, value)) * 16383).rounded())
        return [
            0xE0 | (channel & 0x0F),
            UInt8(bend14 & 0x7F),
            UInt8((bend14 >> 7) & 0x7F)
        ]
    }

    private func smoothedValue(_ source: String, value: Float) -> Float {
        let value = max(0, min(1, value))
        guard let previous = smoothedMappingValues[source] else {
            smoothedMappingValues[source] = value
            return value
        }
        let retention = max(0, min(0.95, midiSmoothing))
        let smoothed = previous * retention + value * (1 - retention)
        smoothedMappingValues[source] = smoothed
        return smoothed
    }

    private func sendMappedPitchBend(_ value: Float, channel: UInt8) {
        let bytes = Self.pitchBendBytes(value: value, channel: channel)
        let bend14 = Int(bytes[1]) | (Int(bytes[2]) << 7)
        if lastBendChannel != channel || abs(bend14 - lastBend) >= 24 {
            lastBend = bend14
            lastBendChannel = channel
            sendMIDI(bytes)
        }
    }

    private func sendMappedNote(_ source: String, value: Float, active: Bool, channel: UInt8) {
        let oldNote = activeMappedNotes[source]
        let note = Self.stableMIDINote(
            value: value,
            low: midiNoteLow,
            high: midiNoteHigh,
            ascending: midiNotesAscending,
            previous: oldNote
        )
        let newNote = active ? note : nil
        guard oldNote != newNote else { return }

        if let oldNote {
            let remaining = (mappedNoteReferenceCounts[oldNote] ?? 1) - 1
            if remaining <= 0 {
                mappedNoteReferenceCounts.removeValue(forKey: oldNote)
                sendMIDI([0x80 | channel, oldNote, 0])
            } else {
                mappedNoteReferenceCounts[oldNote] = remaining
            }
            activeMappedNotes.removeValue(forKey: source)
        }

        if let newNote {
            let count = mappedNoteReferenceCounts[newNote, default: 0]
            mappedNoteReferenceCounts[newNote] = count + 1
            if count == 0 {
                sendMIDI([0x90 | channel, newNote, 92])
            }
            activeMappedNotes[source] = newNote
        }
    }

    private func dispatchMapping(
        _ source: String,
        target: MIDICCTarget,
        value: Float,
        active: Bool,
        channel: UInt8
    ) {
        guard active else {
            sendMappedNote(source, value: 0, active: false, channel: channel)
            return
        }

        let smoothed = smoothedValue(source, value: value)
        if target == .note || target == .noteAndModWheel {
            sendMappedNote(source, value: smoothed, active: true, channel: channel)
            if target == .noteAndModWheel {
                sendMappedCC(.modWheel, normValue: smoothed, channel: channel)
            }
        } else {
            sendMappedNote(source, value: 0, active: false, channel: channel)
            if target == .pitchBend {
                sendMappedPitchBend(smoothed, channel: channel)
            } else {
                sendMappedCC(target, normValue: smoothed, channel: channel)
            }
        }
    }

    // MARK: - Frame Dispatch

    func pushFrame(
        frequencyHz: Float,
        energy: Float,
        pan: Float,
        cutoffNorm: Float,
        timbre: Float,
        mode: SoundscapeMode = .motionSonification,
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
        let clampedEnergy = max(0, min(1, energy))
        let outputFrequencyHz = arpeggiatorFrequencyHz ?? frequencyHz
        let noteRange = midiNoteRange
        let rangeCenter = (noteRange.lowerBound + noteRange.upperBound) / 2
        let bendRange = Float(max(1, max(rangeCenter - noteRange.lowerBound, noteRange.upperBound - rangeCenter)))
        let frequencyMIDI: Float = outputFrequencyHz > 16
            ? max(Float(noteRange.lowerBound), min(Float(noteRange.upperBound), 69.0 + 12.0 * log2f(outputFrequencyHz / 440.0)))
            : 60.0
        let midiFloat = frequencyMIDI
        let expressionBendActive = mode == .expression && expr.detected && (
            mapping.mouthOpenCC == .pitchBend
            || mapping.leftBrowCC == .pitchBend
            || mapping.rightBrowCC == .pitchBend
            || mapping.headTiltCC == .pitchBend
            || mapping.smileCC == .pitchBend
            || mapping.browCC == .pitchBend
            || (expr.eyesTracked && mapping.eyeOpennessCC == .pitchBend)
            || (expr.eyesTracked && mapping.leftEyeCC == .pitchBend)
            || (expr.eyesTracked && mapping.rightEyeCC == .pitchBend)
        )
        let targetNote = UInt8(continuousPitch && arpeggiatorStepID == nil
                              ? rangeCenter
                              : max(0, min(127, Int(roundf(frequencyMIDI)))))
        let forcedNote = continuousPitch || arpeggiatorStepID != nil || expressionBendActive
        let midiEnergy = forcedNote && outputFrequencyHz > 16 ? max(clampedEnergy, 0.24) : clampedEnergy

        if midiEnabled {
            if expressionBendWasActive && !expressionBendActive {
                sendMappedPitchBend(0.5, channel: midiChannelByte)
            }
            expressionBendWasActive = expressionBendActive
            if !mpeEnabled { sendStandardPitchBendRange() }
            let ch = midiChannelByte
            let continuousBend = (continuousPitch && mapping.handDistanceCC == .pitchBend && arpeggiatorStepID == nil)
                || expressionBendActive
            let routeBaseFrequency = arpeggiatorStepID != nil || continuousBend
            if routeBaseFrequency && outputFrequencyHz > 16 && (midiEnergy > 0.06 || forcedNote) {
                let newArpeggiatorStep = arpeggiatorStepID.map { $0 != lastArpeggiatorStepID } ?? false
                if activeNote == nil || activeChannel != ch || newArpeggiatorStep || activeNote != targetNote {
                    if let prev = activeNote {
                        sendMIDI([0x80 | activeChannel, prev, 0])
                    }
                    let vel = UInt8(max(24, min(127, Int(midiEnergy * 115) + 12)))
                    sendMIDI([0x90 | ch, targetNote, vel])
                    activeNote = targetNote
                    activeChannel = ch
                }
                lastArpeggiatorStepID = arpeggiatorStepID

                let semiDelta = midiFloat - Float(targetNote)
                let bendNorm = max(-1, min(1, semiDelta / bendRange))
                let bend14 = max(0, min(16383, Int(((bendNorm + 1) * 0.5 * 16383).rounded())))
                if lastBendChannel != ch || abs(bend14 - lastBend) >= 24 {
                    lastBend = bend14
                    lastBendChannel = ch
                    sendMIDI([0xE0 | ch, UInt8(bend14 & 0x7F), UInt8((bend14 >> 7) & 0x7F)])
                }

                // Channel Pressure (Aftertouch from energy)
                let pressVal = UInt8(max(0, min(127, Int(midiEnergy * 127))))
                if abs(Int(pressVal) - Int(lastPressure)) >= 2 {
                    lastPressure = pressVal
                    sendMIDI([0xD0 | ch, pressVal])
                }

            } else if let prev = activeNote {
                sendMIDI([0x80 | activeChannel, prev, 0])
                activeNote = nil
                lastArpeggiatorStepID = nil
            }

            dispatchMapping("hand-distance", target: mapping.handDistanceCC,
                            value: handDistanceNormalized,
                            active: hand?.detected == true && !(continuousBend || arpeggiatorStepID != nil),
                            channel: ch)
            dispatchMapping("hand-height", target: mapping.handHeightCC,
                            value: hand?.heightNormalized ?? 0,
                            active: hand?.detected == true,
                            channel: ch)
            let leftHand = hands.filter { $0.detected && $0.screenPosition.x < 0.5 }.min { $0.screenPosition.x < $1.screenPosition.x }
            let rightHand = hands.filter { $0.detected && $0.screenPosition.x >= 0.5 }.max { $0.screenPosition.x < $1.screenPosition.x }
            dispatchMapping("hand-left", target: mapping.leftHandCC,
                            value: leftHand?.heightNormalized ?? 0,
                            active: leftHand != nil,
                            channel: ch)
            dispatchMapping("hand-right", target: mapping.rightHandCC,
                            value: rightHand?.heightNormalized ?? 0,
                            active: rightHand != nil,
                            channel: ch)
            dispatchMapping("fingers", target: mapping.fingersCC,
                            value: Float(hand?.fingerCount ?? 0) / 5,
                            active: hand?.detected == true,
                            channel: ch)
            dispatchMapping("hand-size", target: mapping.handSizeCC,
                            value: hand?.handSize ?? 0,
                            active: hand?.detected == true,
                            channel: ch)
            dispatchMapping("hand-spread", target: mapping.twoHandSpreadCC,
                            value: twoHandSpread,
                            active: handCount >= 2,
                            channel: ch)
            dispatchMapping("mouth", target: mapping.mouthOpenCC,
                            value: expr.mouthOpenAmount,
                            active: expr.detected,
                            channel: ch)
            dispatchMapping("brow-left", target: mapping.leftBrowCC,
                            value: expr.leftBrowRaise,
                            active: expr.detected,
                            channel: ch)
            dispatchMapping("brow-right", target: mapping.rightBrowCC,
                            value: expr.rightBrowRaise,
                            active: expr.detected,
                            channel: ch)
            dispatchMapping("head-tilt", target: mapping.headTiltCC,
                            value: 0.5 + 0.5 * expr.headTilt,
                            active: expr.detected,
                            channel: ch)
            dispatchMapping("smile", target: mapping.smileCC,
                            value: expr.smileAmount,
                            active: expr.detected,
                            channel: ch)
            dispatchMapping("frown", target: mapping.frownCC,
                            value: expr.frownAmount,
                            active: expr.detected,
                            channel: ch)
            dispatchMapping("brow", target: mapping.browCC,
                            value: expr.browRaiseAmount,
                            active: expr.detected,
                            channel: ch)
            dispatchMapping("eyes", target: mapping.eyeOpennessCC,
                            value: expr.eyeOpenness,
                            active: expr.detected && expr.eyesTracked,
                            channel: ch)
            dispatchMapping("eye-left", target: mapping.leftEyeCC,
                            value: expr.leftEyeOpenness,
                            active: expr.detected && expr.eyesTracked,
                            channel: ch)
            dispatchMapping("eye-right", target: mapping.rightEyeCC,
                            value: expr.rightEyeOpenness,
                            active: expr.detected && expr.eyesTracked,
                            channel: ch)
            dispatchMapping("reach", target: mapping.reachCC,
                            value: expr.reachHeight,
                            active: expr.detected && expr.bodyTracked,
                            channel: ch)
            dispatchMapping("arm-spread", target: mapping.armSpreadCC,
                            value: expr.armSpread,
                            active: expr.detected && expr.bodyTracked,
                            channel: ch)
            dispatchMapping("horizontal", target: mapping.horizontalCC,
                            value: 0.5 + 0.5 * expr.horizontalPos,
                            active: expr.detected && expr.bodyTracked,
                            channel: ch)
            let lidarActive = lidarMotion > 0.02 && mode != .theremin && mode != .dualHandTheremin
            dispatchMapping("lidar-motion", target: mapping.lidarMotionCC,
                            value: lidarMotion,
                            active: lidarActive,
                            channel: ch)
        }

        if oscEnabled {
            sendOSC(address: "/auralis/note", floats: [midiFloat, outputFrequencyHz, clampedEnergy])
            sendOSC(address: "/auralis/motion", floats: [max(clampedEnergy, lidarMotion), pan, cutoffNorm])
            sendOSC(address: "/auralis/expr", floats: [expr.smileAmount, expr.mouthOpenAmount, expr.headTilt])
            if let hand, hand.detected {
                sendOSC(address: "/auralis/hand", floats: [Float(hand.fingerCount) / 5.0, hand.handSize, hand.heightNormalized, twoHandSpread])
            }
        }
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
