import CoreAudioKit
import CoreMIDI
import Foundation
import Network
import SwiftUI

/// Streams real-time performance telemetry from Auralis to CoreMIDI / Bluetooth MIDI (with MPE)
/// and Wi-Fi OSC over UDP (`Network.framework`).
@MainActor
final class ExternalOutputBridge: ObservableObject {
    @Published var midiEnabled: Bool = false {
        didSet {
            if midiEnabled {
                ensureMIDISetup()
                refreshDestinations()
                if mpeEnabled { sendMPEConfiguration() }
            } else {
                allNotesOff()
            }
        }
    }

    @Published var mpeEnabled: Bool = true {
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

    @Published var oscHost: String = "192.168.1.100"
    @Published var oscPort: String = "9000"
    @Published var midiDestinationCount: Int = 0
    @Published var oscStatus: String = "Idle"

    // CoreMIDI handles
    private var midiClient: MIDIClientRef = 0
    private var outputPort: MIDIPortRef = 0
    private var activeNote: UInt8?
    private var activeChannel: UInt8 = 0
    private var lastCC74: UInt8 = 255
    private var lastCC1: UInt8 = 255
    private var lastPressure: UInt8 = 255
    private var lastBend: Int = 8192

    // Wi-Fi UDP OSC connection
    private var oscConnection: NWConnection?
    private let oscQueue = DispatchQueue(label: "com.timspinops.lidarsounds.osc", qos: .userInteractive)

    // MARK: - CoreMIDI / MPE

    func refreshDestinations() {
        midiDestinationCount = MIDIGetNumberOfDestinations()
    }

    private func ensureMIDISetup() {
        guard midiClient == 0 else { return }
        var client: MIDIClientRef = 0
        let status = MIDIClientCreateWithBlock("AuralisMIDI" as CFString, &client) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refreshDestinations()
            }
        }
        guard status == noErr else { return }
        midiClient = client

        var port: MIDIPortRef = 0
        if MIDIOutputPortCreate(client, "AuralisOut" as CFString, &port) == noErr {
            outputPort = port
        }
    }

    private func sendMPEConfiguration() {
        // MPE Lower Zone: Master Ch 1 (0xB0), RPN 0x0006, 7 member channels
        sendMIDI([0xB0, 101, 0])
        sendMIDI([0xB0, 100, 6])
        sendMIDI([0xB0, 6, 7])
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
        for ch: UInt8 in 0..<8 {
            sendMIDI([0xB0 | ch, 123, 0])
        }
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

    // MARK: - 30 Hz Frame Dispatch

    func pushFrame(
        frequencyHz: Float,
        energy: Float,
        pan: Float,
        cutoffNorm: Float,
        timbre: Float,
        expr: ExpressionState
    ) {
        let clampedEnergy = max(0, min(1, energy))
        let midiFloat: Float = frequencyHz > 16
            ? max(24, min(108, 69.0 + 12.0 * log2f(frequencyHz / 440.0)))
            : 60.0
        let targetNote = UInt8(roundf(midiFloat))

        if midiEnabled {
            let ch: UInt8 = mpeEnabled ? 1 : 0
            if clampedEnergy > 0.06 {
                if activeNote != targetNote || activeChannel != ch {
                    if let prev = activeNote {
                        sendMIDI([0x80 | activeChannel, prev, 0])
                    }
                    let vel = UInt8(max(24, min(127, Int(clampedEnergy * 115) + 12)))
                    sendMIDI([0x90 | ch, targetNote, vel])
                    activeNote = targetNote
                    activeChannel = ch
                }

                // MPE / Pitch Bend (±2 semitones standard or ±48 when MPE enabled)
                let semiDelta = midiFloat - Float(targetNote)
                let bendRange: Float = mpeEnabled ? 48.0 : 2.0
                let bendNorm = max(-1, min(1, semiDelta / bendRange))
                let bend14 = max(0, min(16383, Int(8192 + bendNorm * 8191)))
                if abs(bend14 - lastBend) >= 24 {
                    lastBend = bend14
                    sendMIDI([0xE0 | ch, UInt8(bend14 & 0x7F), UInt8((bend14 >> 7) & 0x7F)])
                }

                // CC74 Slide/Brightness (Filter cutoff + mouth openness)
                let slideVal = UInt8(max(0, min(127, Int((cutoffNorm * 0.7 + expr.mouthOpenAmount * 0.3) * 127))))
                if abs(Int(slideVal) - Int(lastCC74)) >= 2 {
                    lastCC74 = slideVal
                    sendMIDI([0xB0 | ch, 74, slideVal])
                }

                // Channel Pressure (Aftertouch from energy)
                let pressVal = UInt8(max(0, min(127, Int(clampedEnergy * 127))))
                if abs(Int(pressVal) - Int(lastPressure)) >= 2 {
                    lastPressure = pressVal
                    sendMIDI([0xD0 | ch, pressVal])
                }

                // CC1 Mod Wheel (Timbre)
                let modVal = UInt8(max(0, min(127, Int(timbre * 127))))
                if abs(Int(modVal) - Int(lastCC1)) >= 2 {
                    lastCC1 = modVal
                    sendMIDI([0xB0 | ch, 1, modVal])
                }
            } else if let prev = activeNote {
                sendMIDI([0x80 | activeChannel, prev, 0])
                activeNote = nil
            }
        }

        if oscEnabled {
            sendOSC(address: "/auralis/note", floats: [midiFloat, frequencyHz, clampedEnergy])
            sendOSC(address: "/auralis/motion", floats: [clampedEnergy, pan, cutoffNorm])
            sendOSC(address: "/auralis/expr", floats: [expr.smileAmount, expr.mouthOpenAmount, expr.headTilt])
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
