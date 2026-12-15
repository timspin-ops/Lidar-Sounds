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
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                    .tracking(2)
                    .foregroundStyle(.white.opacity(0.75))

                Button(action: onPlayInternal) {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Image(systemName: "waveform.path.ecg")
                                .font(.system(size: 18, weight: .bold))
                            Text("Play Built-In Synth")
                                .font(.system(size: 17, weight: .bold, design: .rounded))
                            Spacer()
                            Image(systemName: "play.fill")
                                .font(.system(size: 13))
                        }
                        Text("Smooth analog pads, glass bells, choir, pure theremin & foot-stomp drums right on your iPhone.")
                            .font(.system(size: 13))
                            .opacity(0.88)
                            .multilineTextAlignment(.leading)
                    }
                    .padding(16)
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
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Image(systemName: "dot.radiowaves.left.and.right")
                                .font(.system(size: 18, weight: .bold))
                                .foregroundStyle(.cyan)
                            Text("Connect External MIDI / OSC Synth")
                                .font(.system(size: 17, weight: .bold, design: .rounded))
                                .foregroundStyle(.white)
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.system(size: 13, weight: .bold))
                                .foregroundStyle(.cyan)
                        }
                        Text("Control Surge XT, GarageBand, Ableton, Logic, or hardware synths via Bluetooth MIDI, Wi-Fi OSC, or USB.")
                            .font(.system(size: 13))
                            .foregroundStyle(.white.opacity(0.82))
                            .multilineTextAlignment(.leading)
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16))
                    .overlay(
                        RoundedRectangle(cornerRadius: 16)
                            .stroke(Color.cyan.opacity(0.45), lineWidth: 1.0)
                    )
                }
            }
            .padding(22)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 24))
            .overlay(RoundedRectangle(cornerRadius: 24).stroke(Color.white.opacity(0.18), lineWidth: 0.9))
            .padding(.horizontal, 22)
        }
    }
}

// MARK: - Step-by-Step External Synth Connection & Troubleshooting Wizard

struct AuralisConnectionWizard: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var engine: SpatialSoundscapeEngine
    @ObservedObject var output: ExternalOutputBridge

    enum ConnectionPage: String, Identifiable {
        case bluetooth = "Bluetooth MIDI"
        case wifiOSC = "Wi-Fi OSC (Surge XT / PC)"
        case usb = "USB MIDI Cable"
        var id: String { rawValue }
    }

    @State private var activePage: ConnectionPage? = nil
    @State private var btPickerRole: BluetoothMIDIPickerSheet.Role? = nil
    @State private var showFullGuide = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if let page = activePage {
                        Button {
                            withAnimation(.easeInOut(duration: 0.16)) { activePage = nil }
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "chevron.left")
                                Text("All Connection Methods")
                            }
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(.cyan)
                        }
                        .buttonStyle(.plain)

                        switch page {
                        case .bluetooth:
                            bluetoothPage
                        case .wifiOSC:
                            wifiOSCPage
                        case .usb:
                            usbPage
                        }
                    } else {
                        connectionChoiceHome
                    }
                }
                .padding(18)
            }
            .background(Color(red: 0.025, green: 0.03, blue: 0.06).ignoresSafeArea())
            .navigationTitle(activePage?.rawValue ?? "Connect External Synth")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Help") { showFullGuide = true }
                        .foregroundStyle(.cyan)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .fontWeight(.bold)
                }
            }
        }
        .preferredColorScheme(.dark)
        .sheet(isPresented: $showFullGuide) {
            AuralisGuideSheet()
        }
        .sheet(item: $btPickerRole) { role in
            NavigationStack {
                BluetoothMIDIPickerSheet(role: role)
                    .navigationTitle(role == .central ? "Connect Bluetooth Synth" : "Advertise iPhone MIDI")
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

    // MARK: - Home: Pick Bluetooth vs Wi-Fi OSC vs USB

    private var connectionChoiceHome: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("How do you want to connect?")
                .font(.system(size: 22, weight: .bold, design: .rounded))
                .foregroundStyle(.white)

            Text("Pick one below for clear step-by-step setup and troubleshooting. Face, Hands, and LiDAR all work in MIDI mode.")
                .font(.system(size: 15))
                .foregroundStyle(.white.opacity(0.80))
                .fixedSize(horizontal: false, vertical: true)

            choiceCard(
                title: "Bluetooth MIDI (Wireless)",
                subtitle: "Best for Mac, iPad, GarageBand, Logic, Ableton & Windows BLE MIDI — supports right-click MIDI Learn in Surge XT.",
                icon: "dot.radiowaves.left.and.right",
                badge: output.midiEnabled && output.midiDestinationCount > 0 ? "CONNECTED" : "RECOMMENDED",
                tint: .cyan
            ) {
                activePage = .bluetooth
            }

            choiceCard(
                title: "Wi-Fi OSC (PC / Surge XT)",
                subtitle: "Direct over Wi-Fi using your PC's IPv4 address & Port 9000. Great for Surge XT, TouchOSC, Reaper & Ableton.",
                icon: "wifi",
                badge: output.oscEnabled ? "ACTIVE" : "WI-FI",
                tint: .mint
            ) {
                activePage = .wifiOSC
            }

            choiceCard(
                title: "USB Cable (Zero Latency)",
                subtitle: "Plug iPhone directly into a Mac, iPad, or USB-MIDI interface.",
                icon: "cable.connector",
                badge: "WIRED",
                tint: .purple
            ) {
                activePage = .usb
            }

            liveStatusCard
        }
    }

    // MARK: - Dedicated Page 1: Bluetooth MIDI

    private var bluetoothPage: some View {
        VStack(alignment: .leading, spacing: 16) {
            liveStatusCard

            Toggle("Enable Bluetooth / CoreMIDI Output", isOn: $output.midiEnabled)
                .font(.system(size: 16, weight: .bold))
                .tint(.mint)
                .padding(14)
                .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 12))

            stepCard(number: "1", title: "Pair Your Device") {
                VStack(alignment: .leading, spacing: 10) {
                    Text("• Connecting to a Mac / Windows PC / iPad: tap Advertise iPhone below, then open Audio MIDI Setup (Mac) or Bluetooth MIDI on your PC/iPad and select SoundJester.")
                        .font(.system(size: 15))
                        .foregroundStyle(.white.opacity(0.88))
                    Text("• Connecting to a BLE MIDI keyboard or synth: tap Connect to Synth below and select it.")
                        .font(.system(size: 15))
                        .foregroundStyle(.white.opacity(0.88))

                    HStack(spacing: 10) {
                        Button {
                            output.midiEnabled = true
                            output.bleAdvertisingActive = true
                            btPickerRole = .peripheral
                        } label: {
                            Text("Advertise iPhone")
                                .font(.system(size: 14, weight: .bold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                                .background(Color.cyan, in: RoundedRectangle(cornerRadius: 10))
                                .foregroundStyle(.black)
                        }
                        .buttonStyle(.plain)

                        Button {
                            output.midiEnabled = true
                            btPickerRole = .central
                        } label: {
                            Text("Connect to Synth")
                                .font(.system(size: 14, weight: .bold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                                .background(Color.white.opacity(0.14), in: RoundedRectangle(cornerRadius: 10))
                                .foregroundStyle(.white)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            stepCard(number: "2", title: "Send a Test Note") {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Tap Send Test Note. You should immediately hear Middle C in your synth.")
                        .font(.system(size: 15))
                        .foregroundStyle(.white.opacity(0.88))

                    HStack(spacing: 10) {
                        Button {
                            output.midiEnabled = true
                            output.sendTestNote()
                        } label: {
                            Label("Send Test Note", systemImage: "music.note")
                                .font(.system(size: 15, weight: .bold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                                .background(Color.mint, in: RoundedRectangle(cornerRadius: 10))
                                .foregroundStyle(.black)
                        }
                        .buttonStyle(.plain)

                        Button {
                            output.refreshDestinations()
                        } label: {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 16, weight: .bold))
                                .padding(12)
                                .background(Color.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
                                .foregroundStyle(.white)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            stepCard(number: "3", title: "Map Controls with SOLO (MIDI Learn)") {
                Text("Open the MIDI Rack, pick a CC on one gesture row (e.g. Smile → CC 74 Cutoff), and tap SOLO. SOLO mutes every other gesture and sweeps only that CC so Surge XT / Ableton / Logic MIDI Learn locks onto it cleanly. Tap SOLO again when done.")
                    .font(.system(size: 15))
                    .foregroundStyle(.white.opacity(0.88))
            }

            troubleshootCard(items: [
                "No sound in GarageBand / Surge XT? Tap Refresh above and check that MIDI Output shows at least 1 destination.",
                "Windows PC doesn't see iPhone? Make sure Bluetooth is ON on both devices, tap Advertise iPhone, and pair via Windows Bluetooth MIDI / Korg BLE-MIDI driver.",
                "Learn grabs the wrong knob? Always tap SOLO on the ONE gesture you are teaching so other face/hand movements are silenced."
            ])
        }
    }

    // MARK: - Dedicated Page 2: Wi-Fi OSC (Surge XT / PC)

    private var wifiOSCPage: some View {
        VStack(alignment: .leading, spacing: 16) {
            liveStatusCard

            Toggle("Enable Wi-Fi OSC Streaming", isOn: $output.oscEnabled)
                .font(.system(size: 16, weight: .bold))
                .tint(.mint)
                .padding(14)
                .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 12))

            stepCard(number: "1", title: "Find Your PC / Mac Wi-Fi IP Address") {
                VStack(alignment: .leading, spacing: 10) {
                    Text("• Both iPhone and PC/Mac must be on the SAME Wi-Fi network.")
                        .font(.system(size: 15))
                        .foregroundStyle(.white.opacity(0.88))
                    Text("• On Windows: open Command Prompt, type ipconfig, and copy the IPv4 Address under Wireless LAN Wi-Fi (e.g. 192.168.0.110). Do NOT use Default Gateway (.1).")
                        .font(.system(size: 15))
                        .foregroundStyle(.yellow.opacity(0.95))

                    VStack(alignment: .leading, spacing: 8) {
                        Text("PC / MAC IPv4 ADDRESS")
                            .font(.system(size: 11, weight: .bold, design: .monospaced))
                            .foregroundStyle(.cyan)
                        TextField("192.168.0.110", text: $output.oscHost)
                            .font(.system(size: 17, weight: .bold, design: .monospaced))
                            .keyboardType(.numbersAndPunctuation)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .padding(12)
                            .background(Color.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 10))

                        Text("OSC PORT (Default 9000)")
                            .font(.system(size: 11, weight: .bold, design: .monospaced))
                            .foregroundStyle(.cyan)
                        TextField("9000", text: $output.oscPort)
                            .font(.system(size: 17, weight: .bold, design: .monospaced))
                            .keyboardType(.numberPad)
                            .padding(12)
                            .background(Color.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 10))
                    }
                }
            }

            stepCard(number: "2", title: "Enable OSC In Inside Surge XT") {
                VStack(alignment: .leading, spacing: 8) {
                    Text("1. In Surge XT, click Menu (bottom-right) → OSC settings → Show OSC Settings.")
                        .font(.system(size: 15))
                        .foregroundStyle(.white.opacity(0.88))
                    Text("2. Turn ON 'OSC In' and set the port to 9000 (must match the port above).")
                        .font(.system(size: 15))
                        .foregroundStyle(.white.opacity(0.88))

                    HStack(spacing: 10) {
                        Button {
                            output.oscFormat = .surgeXT
                            output.oscEnabled = true
                            output.reconnectOSC()
                        } label: {
                            Text("Connect OSC")
                                .font(.system(size: 15, weight: .bold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                                .background(Color.cyan, in: RoundedRectangle(cornerRadius: 10))
                                .foregroundStyle(.black)
                        }
                        .buttonStyle(.plain)

                        Button {
                            output.oscFormat = .surgeXT
                            output.oscEnabled = true
                            output.sendTestNote()
                        } label: {
                            Label("Test Note", systemImage: "music.note")
                                .font(.system(size: 15, weight: .bold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                                .background(Color.mint, in: RoundedRectangle(cornerRadius: 10))
                                .foregroundStyle(.black)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            troubleshootCard(items: [
                "FIX #1 — Windows Private Network Firewall (most common): Open Windows Security → Firewall & network protection → Allow an app through firewall → Click 'Change settings' → Find 'Surge XT' → Check the 'Private' box → Click OK.",
                "FIX #2 — Check Windows Wi-Fi is set to Private: Open Windows Settings → Network & internet → Wi-Fi → click your network name → set Network profile type to 'Private network' (not Public).",
                "FIX #3 — iPhone Local Network Permission: Open iPhone Settings → Privacy & Security → Local Network → ensure SoundJester is switched ON.",
                "FIX #4 — Wrong IP Address: Re-run 'ipconfig' on PC — your router can assign a new IPv4 address after a reboot. Never enter the Default Gateway (ending in .1).",
                "FIX #5 — Using Surge XT Right-Click MIDI Learn: Surge XT's right-click MIDI Learn listens to Bluetooth/USB MIDI (not OSC /cc). For right-click Learn, use the Bluetooth MIDI page and tap SOLO."
            ])
        }
    }

    // MARK: - Dedicated Page 3: USB Cable

    private var usbPage: some View {
        VStack(alignment: .leading, spacing: 16) {
            liveStatusCard

            stepCard(number: "1", title: "Connect USB Cable") {
                Text("Plug your iPhone directly into your Mac, iPad, or USB-MIDI interface. On Mac, open Audio MIDI Setup → Window → Show Audio Devices and click 'Enable' next to your iPhone.")
                    .font(.system(size: 15))
                    .foregroundStyle(.white.opacity(0.88))
            }

            stepCard(number: "2", title: "Refresh & Test") {
                HStack(spacing: 10) {
                    Button {
                        output.midiEnabled = true
                        output.refreshDestinations()
                    } label: {
                        Text("Refresh MIDI")
                            .font(.system(size: 15, weight: .bold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .background(Color.cyan, in: RoundedRectangle(cornerRadius: 10))
                            .foregroundStyle(.black)
                    }
                    .buttonStyle(.plain)

                    Button {
                        output.midiEnabled = true
                        output.sendTestNote()
                    } label: {
                        Label("Test Note", systemImage: "music.note")
                            .font(.system(size: 15, weight: .bold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .background(Color.mint, in: RoundedRectangle(cornerRadius: 10))
                            .foregroundStyle(.black)
                    }
                    .buttonStyle(.plain)
                }
            }

            troubleshootCard(items: [
                "Not showing up on Mac? Unlock your iPhone and tap 'Trust This Computer', then enable it in Audio MIDI Setup.",
                "Use a data-capable USB cable (some charging-only cables do not carry MIDI)."
            ])
        }
    }

    // MARK: - Reusable Big-Text Cards

    private var liveStatusCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("LIVE CONNECTION STATUS")
                .font(.system(size: 11, weight: .black, design: .monospaced))
                .foregroundStyle(.white.opacity(0.55))
            HStack(spacing: 8) {
                Circle()
                    .fill(output.midiEnabled && output.midiDestinationCount > 0 ? Color.mint : Color.orange)
                    .frame(width: 9, height: 9)
                Text("MIDI: \(output.midiEnabled ? (output.midiDestinationCount > 0 ? "\(output.midiDestinationCount) connected" : "ON (0 found)") : "OFF")")
                    .font(.system(size: 14, weight: .bold, design: .monospaced))
                    .foregroundStyle(.white)
            }
            HStack(spacing: 8) {
                Circle()
                    .fill(output.oscEnabled ? Color.mint : Color.white.opacity(0.25))
                    .frame(width: 9, height: 9)
                Text("OSC: \(output.oscEnabled ? "\(output.oscHost):\(output.oscPort) · \(output.oscStatus)" : "OFF")")
                    .font(.system(size: 14, weight: .bold, design: .monospaced))
                    .foregroundStyle(.white)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.black.opacity(0.65), in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.mint.opacity(0.28), lineWidth: 1))
    }

    private func choiceCard(
        title: String,
        subtitle: String,
        icon: String,
        badge: String,
        tint: Color,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Image(systemName: icon)
                        .font(.system(size: 20, weight: .bold))
                        .foregroundStyle(tint)
                    Text(title)
                        .font(.system(size: 18, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                    Spacer()
                    Text(badge)
                        .font(.system(size: 10, weight: .black, design: .monospaced))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(tint.opacity(0.22), in: Capsule())
                        .foregroundStyle(tint)
                }
                Text(subtitle)
                    .font(.system(size: 14))
                    .foregroundStyle(.white.opacity(0.80))
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(tint.opacity(0.40), lineWidth: 1.1))
        }
        .buttonStyle(.plain)
    }

    private func stepCard<Content: View>(number: String, title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text("STEP \(number)")
                    .font(.system(size: 11, weight: .black, design: .monospaced))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color.cyan.opacity(0.22), in: Capsule())
                    .foregroundStyle(.cyan)
                Text(title)
                    .font(.system(size: 17, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
            }
            content()
        }
        .padding(15)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.white.opacity(0.14), lineWidth: 0.9))
    }

    private func troubleshootCard(items: [String]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("NOT WORKING? CHECK & FIX", systemImage: "wrench.and.screwdriver.fill")
                .font(.system(size: 13, weight: .black, design: .monospaced))
                .foregroundStyle(.yellow)
            ForEach(items, id: \.self) { line in
                Text(line)
                    .font(.system(size: 14))
                    .foregroundStyle(.white.opacity(0.88))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(15)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.yellow.opacity(0.08), in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.yellow.opacity(0.35), lineWidth: 1))
    }
}
