import SwiftUI

// MARK: - Launch Choice Overlay (Built-In Synth vs Connect External Synth)

struct AuralisLaunchOverlay: View {
    let onPlayInternal: () -> Void
    let onConnectExternal: () -> Void

    var body: some View {
        ZStack {
            Color.black.opacity(0.62)
                .ignoresSafeArea()

            VStack(spacing: 16) {
                Text("SOUNDJESTER")
                    .font(.system(size: 24, weight: .black, design: .monospaced))
                    .tracking(4)
                    .foregroundStyle(
                        LinearGradient(
                            colors: [.cyan, Color(red: 0.72, green: 0.45, blue: 1.0)],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )

                Text("CHOOSE HOW TO PERFORM")
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .tracking(2)
                    .foregroundStyle(.white.opacity(0.7))

                Button(action: onPlayInternal) {
                    VStack(alignment: .leading, spacing: 5) {
                        HStack {
                            Image(systemName: "waveform.path.ecg")
                                .font(.system(size: 16, weight: .bold))
                            Text("Play Built-In Synth")
                                .font(.system(size: 15, weight: .bold, design: .rounded))
                            Spacer()
                            Image(systemName: "play.fill")
                                .font(.system(size: 12))
                        }
                        Text("Analog VA, Ambient Pad, Physical Strings, Granular & Drone right on your iPhone.")
                            .font(.system(size: 11))
                            .opacity(0.85)
                            .multilineTextAlignment(.leading)
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity)
                    .foregroundStyle(.black)
                    .background(
                        LinearGradient(
                            colors: [.cyan, Color(red: 0.42, green: 0.88, blue: 1.0)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 16))
                }

                Button(action: onConnectExternal) {
                    VStack(alignment: .leading, spacing: 5) {
                        HStack {
                            Image(systemName: "dot.radiowaves.left.and.right")
                                .font(.system(size: 16, weight: .bold))
                                .foregroundStyle(.cyan)
                            Text("Connect to External Synth")
                                .font(.system(size: 15, weight: .bold, design: .rounded))
                                .foregroundStyle(.white)
                            Spacer()
                            Image(systemName: "wand.and.stars")
                                .font(.system(size: 12))
                                .foregroundStyle(.cyan)
                        }
                        Text("Connect GarageBand, Bluetooth MIDI, Wi-Fi OSC, or USB synths. Set every control mapping later in the Live Mappings panel.")
                            .font(.system(size: 11))
                            .foregroundStyle(.white.opacity(0.75))
                            .multilineTextAlignment(.leading)
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16))
                    .overlay(
                        RoundedRectangle(cornerRadius: 16)
                            .stroke(Color.cyan.opacity(0.45), lineWidth: 1.0)
                    )
                }
            }
            .padding(20)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 24))
            .overlay(RoundedRectangle(cornerRadius: 24).stroke(Color.white.opacity(0.18), lineWidth: 0.9))
            .padding(.horizontal, 22)
        }
    }
}

// MARK: - 3-Step External Synth Connection & Mapping Wizard

struct AuralisConnectionWizard: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var engine: SpatialSoundscapeEngine
    @ObservedObject var output: ExternalOutputBridge

    enum ConnectionType: String, CaseIterable, Identifiable {
        case bluetooth = "MIDI - Bluetooth"
        case wifiOSC = "MIDI - OSC Wi-Fi"
        case usb = "MIDI - USB"
        var id: String { rawValue }
    }

    @State private var step = 0
    @State private var connType: ConnectionType = .bluetooth
    @State private var btPickerRole: BluetoothMIDIPickerSheet.Role? = nil
    @State private var showFullGuide = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                stepHeader

                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 14) {
                        switch step {
                        case 0:
                            step1ConnectView
                        case 1:
                            step2MappingView
                        default:
                            step3PerformView
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 16)
                }

                wizardFooter
                    .padding(.horizontal, 16)
                    .padding(.bottom, 10)
            }
            .background(Color(red: 0.02, green: 0.025, blue: 0.05).ignoresSafeArea())
            .navigationTitle("External Synth Wizard")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        showFullGuide = true
                    } label: {
                        Label("Help", systemImage: "questionmark.circle.fill")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(.cyan)
                    }
                }
            }
            .sheet(isPresented: $showFullGuide) {
                AuralisGuideSheet()
            }
            .sheet(item: $btPickerRole) { role in
                NavigationStack {
                    BluetoothMIDIPickerSheet(role: role)
                        .navigationTitle(role == .central ? "Bluetooth MIDI Synths" : "Advertise iPhone MIDI")
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) {
                                Button("Done") {
                                    btPickerRole = nil
                                    output.refreshDestinations()
                                }
                            }
                        }
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    private var stepHeader: some View {
        let titles = ["1. Connect", "2. Routes", "3. Perform"]
        return HStack(spacing: 6) {
            ForEach(0..<3, id: \.self) { idx in
                Button {
                    step = idx
                } label: {
                    Text(titles[idx])
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .lineLimit(1)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 7)
                        .foregroundStyle(step == idx ? .black : .white.opacity(0.75))
                        .background(step == idx ? Color.cyan : Color.white.opacity(0.08))
                        .clipShape(Capsule())
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 6)
    }

    private var step1ConnectView: some View {
        VStack(alignment: .leading, spacing: 12) {
            Picker("Connection", selection: $connType) {
                ForEach(ConnectionType.allCases) { t in
                    Text(t.rawValue).tag(t)
                }
            }
            .pickerStyle(.segmented)

            switch connType {
            case .bluetooth:
                infoBox(
                    title: "Bluetooth MIDI (iPad, Mac & Hardware)",
                    items: [
                        "Works with: GarageBand (iPad), AudioKit Synth One (Free iPad), Moog Model D, Logic Pro, Ableton, or WIDI adapters.",
                        "1. Turn on Bluetooth on both iPhone & iPad.",
                        "2. On iPad: open your synth app → Settings → Bluetooth MIDI → Advertise (or Scan).",
                        "3. Tap 'Connect Synth' below and tap your iPad/synth in the list."
                    ]
                )

                Toggle("Enable CoreMIDI / Bluetooth Output", isOn: $output.midiEnabled)
                    .font(.system(size: 12, weight: .bold))
                    .tint(.cyan)

                Toggle("MPE Expressive (Slide + Pitch Bend)", isOn: $output.mpeEnabled)
                    .font(.system(size: 11, weight: .semibold))
                    .tint(.mint)
                Text("Standard MIDI notes are selected by default for GarageBand. Turn on MPE only for MPE-compatible instruments.")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.white.opacity(0.72))
                    .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: 8) {
                    Button {
                        output.midiEnabled = true
                        btPickerRole = .central
                    } label: {
                        Label("Connect Synth", systemImage: "antenna.radiowaves.left.and.right")
                            .font(.system(size: 11, weight: .bold, design: .monospaced))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 9)
                            .background(Color.cyan)
                            .foregroundStyle(.black)
                            .clipShape(Capsule())
                    }

                    Button {
                        output.midiEnabled = true
                        output.bleAdvertisingActive = true
                        btPickerRole = .peripheral
                    } label: {
                        Text("Advertise iPhone")
                            .font(.system(size: 11, weight: .bold, design: .monospaced))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 9)
                            .background(Color.white.opacity(0.12))
                            .foregroundStyle(.white)
                            .clipShape(Capsule())
                    }
                }

                midiStatusAndTestRow

            case .wifiOSC:
                infoBox(
                    title: "Wi-Fi OSC (Surge XT / VCV Rack / Modular)",
                    items: [
                        "Works directly with: Surge XT (OSC In port 9000), VCV Rack, Pure Data, TouchOSC, Reaper OSC.",
                        "1. Put iPhone and PC/Mac on the same Wi-Fi (allow Surge XT through Windows Firewall UDP port 9000).",
                        "2. Choose 'Surge XT' format below to send exact /mnote, /cc, /pbend, /chan_at, /poly_at packets from your Face Mapper rules.",
                        "3. Tap Connect, then Send Test Ping (C4) to hear Surge XT play immediately."
                    ]
                )

                Picker("OSC Format", selection: $output.oscFormat) {
                    ForEach(OSCFormatMode.allCases) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                .pickerStyle(.segmented)

                Toggle("Enable Wi-Fi OSC (UDP)", isOn: $output.oscEnabled)
                    .font(.system(size: 12, weight: .bold))
                    .tint(.cyan)

                HStack(spacing: 8) {
                    TextField("Host IP", text: $output.oscHost)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.decimalPad)
                        .font(.system(size: 12, design: .monospaced))
                        .padding(8)
                        .background(Color.black.opacity(0.45))
                        .clipShape(RoundedRectangle(cornerRadius: 8))

                    TextField("Port", text: $output.oscPort)
                        .keyboardType(.numberPad)
                        .font(.system(size: 12, design: .monospaced))
                        .frame(width: 72)
                        .padding(8)
                        .background(Color.black.opacity(0.45))
                        .clipShape(RoundedRectangle(cornerRadius: 8))

                    Button("Connect") {
                        if output.oscEnabled {
                            output.reconnectOSC()
                        } else {
                            output.oscEnabled = true
                        }
                    }
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(Color.cyan)
                    .foregroundStyle(.black)
                    .clipShape(Capsule())
                }

                HStack {
                    Text("Status: \(output.oscStatus)")
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.75))
                    Spacer()
                    Button("Send Test Ping") {
                        if !output.oscEnabled {
                            output.oscEnabled = true
                        }
                        output.sendTestNote()
                    }
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Color.mint)
                    .foregroundStyle(.black)
                    .clipShape(Capsule())
                }

                Text("Use your PC's IPv4 Address (e.g. 192.168.0.110, NOT Default Gateway 192.168.0.1). In Surge XT: Menu → OSC Settings → Enable OSC In (Port 9000). On iPhone: Settings → SoundJester → Local Network = ON.")
                    .font(.system(size: 10))
                    .foregroundStyle(.white.opacity(0.68))
                    .fixedSize(horizontal: false, vertical: true)

            case .usb:
                infoBox(
                    title: "USB-C / Hardware Synths & DAWs",
                    items: [
                        "Works with: Roland, Korg, Moog, Sequential, Arturia, Mac Logic/Ableton, or any class-compliant USB MIDI interface.",
                        "1. Connect iPhone via USB-C cable (or Camera Adapter + USB MIDI).",
                        "2. CoreMIDI automatically detects plugged-in synths below."
                    ]
                )

                Toggle("Enable CoreMIDI Output", isOn: $output.midiEnabled)
                    .font(.system(size: 12, weight: .bold))
                    .tint(.cyan)

                midiStatusAndTestRow
            }
        }
    }

    private var midiStatusAndTestRow: some View {
        HStack {
            Button {
                output.refreshDestinations()
            } label: {
                Label("\(output.midiDestinationCount) MIDI dest(s)", systemImage: "arrow.clockwise")
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundStyle(output.midiDestinationCount > 0 ? .mint : .orange)
            }
            Spacer()
            Button("Send Test Note (C4)") {
                output.sendTestNote()
            }
            .font(.system(size: 10, weight: .bold, design: .monospaced))
            .padding(.horizontal, 11)
            .padding(.vertical, 7)
            .background(Color.mint)
            .foregroundStyle(.black)
            .clipShape(Capsule())
        }
        .padding(10)
        .background(Color.white.opacity(0.06))
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }

    private var step2MappingView: some View {
        VStack(alignment: .leading, spacing: 10) {
            infoBox(
                title: "Full User Control · Zero Forced Presets",
                items: [
                    "Layer 1 tracks face, head, and hands cleanly. Layer 2 lets you create unlimited MIDI mapping rules with zero assumptions.",
                    "Open Live Mappings -> Mappings to add rules in 4 steps (Gesture -> MIDI Type -> CC 0-127 / Channel / Curve / Dead Zone -> Save), and use Diagnostics to verify live values."
                ]
            )
        }
    }

    private var step3PerformView: some View {
        VStack(alignment: .leading, spacing: 12) {
            infoBox(
                title: "Ready to Control External Synth",
                items: [
                    "Choose whether to hear ONLY your external synth (Controller Mode) or layer SoundJester + your external synth together.",
                    "You can return to this wizard anytime from LINK → Open Connection Wizard."
                ]
            )

            Toggle("Controller Only (Mute iPhone Synth)", isOn: $engine.controllerOnly)
                .font(.system(size: 12, weight: .bold))
                .tint(.orange)
                .padding(12)
                .background(Color.white.opacity(0.07))
                .clipShape(RoundedRectangle(cornerRadius: 12))

            VStack(alignment: .leading, spacing: 6) {
                Text("ACTIVE OUTPUTS")
                    .font(.system(size: 9, weight: .bold, design: .monospaced))
                    .foregroundStyle(.cyan)
                Text("• MIDI / Bluetooth: \(output.midiEnabled ? "ON (\(output.midiDestinationCount) dest)" : "OFF")")
                    .font(.system(size: 11, design: .monospaced))
                Text("• MPE Expressive: \(output.mpeEnabled ? "ON" : "OFF")")
                    .font(.system(size: 11, design: .monospaced))
                Text("• Wi-Fi OSC: \(output.oscEnabled ? output.oscStatus : "OFF")")
                    .font(.system(size: 11, design: .monospaced))
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.white.opacity(0.06))
            .clipShape(RoundedRectangle(cornerRadius: 12))
        }
    }

    private var wizardFooter: some View {
        HStack(spacing: 10) {
            if step > 0 {
                Button("Back") {
                    step -= 1
                }
                .font(.system(size: 12, weight: .bold, design: .monospaced))
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(Color.white.opacity(0.12))
                .foregroundStyle(.white)
                .clipShape(Capsule())
            }

            Spacer()

            Button(step < 2 ? "Next Step" : "Start Performing") {
                if step < 2 {
                    step += 1
                } else {
                    dismiss()
                }
            }
            .font(.system(size: 12, weight: .bold, design: .monospaced))
            .padding(.horizontal, 18)
            .padding(.vertical, 10)
            .background(Color.cyan)
            .foregroundStyle(.black)
            .clipShape(Capsule())
        }
    }

    private func infoBox(title: String, items: [String]) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title)
                .font(.system(size: 12, weight: .bold, design: .monospaced))
                .foregroundStyle(.cyan)
            ForEach(items, id: \.self) { line in
                Text(line)
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.84))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(0.06))
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }
}
