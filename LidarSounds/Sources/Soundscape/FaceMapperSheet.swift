import SwiftUI

/// Unified Interactive Face Outline Mapper for Synth Effects, MIDI (Notes & CCs),
/// Inline Expression Calibration, and Live Diagnostics.
@MainActor
struct FaceMapperSheet: View {
    enum Tab: String, CaseIterable, Identifiable, Hashable {
        case synth = "SYNTH"
        case midi = "MIDI"
        case diagnostics = "DIAG"
        var id: String { rawValue }
    }

    enum FaceRegion: String, CaseIterable, Identifiable {
        case leftBrow = "Left Brow"
        case rightBrow = "Right Brow"
        case leftEye = "Left Eye"
        case rightEye = "Right Eye"
        case nose = "Nose"
        case cheeks = "Smile / Frown"
        case mouth = "Mouth / Jaw"
        case head = "Head Motion"
        var id: String { rawValue }

        var anchorNormalized: CGPoint {
            switch self {
            case .leftBrow: return CGPoint(x: 0.34, y: 0.31)
            case .rightBrow: return CGPoint(x: 0.66, y: 0.31)
            case .leftEye: return CGPoint(x: 0.34, y: 0.42)
            case .rightEye: return CGPoint(x: 0.66, y: 0.42)
            case .nose: return CGPoint(x: 0.50, y: 0.55)
            case .cheeks: return CGPoint(x: 0.22, y: 0.63)
            case .mouth: return CGPoint(x: 0.50, y: 0.72)
            case .head: return CGPoint(x: 0.50, y: 0.13)
            }
        }

        var availableControls: [TrackingSourceID] {
            switch self {
            case .leftBrow: return [.eyebrowRaiseLeft, .eyebrowRaise]
            case .rightBrow: return [.eyebrowRaiseRight, .eyebrowRaise]
            case .leftEye: return [.eyeOpenLeft, .blinkLeft]
            case .rightEye: return [.eyeOpenRight, .blinkRight]
            case .nose: return [.noseWrinkle]
            case .cheeks: return [.smile, .frown, .cheekRaise]
            case .mouth: return [.mouthOpen, .jawOpen]
            case .head: return [.headRoll, .headYaw, .headPitch]
            }
        }

        var defaultColor: Color {
            switch self {
            case .leftBrow, .rightBrow: return .mint
            case .leftEye, .rightEye: return .orange
            case .nose: return .teal
            case .cheeks: return .yellow
            case .mouth: return .cyan
            case .head: return .purple
            }
        }
    }

    @Environment(\.dismiss) private var dismiss
    @ObservedObject var engine: SpatialSoundscapeEngine
    @ObservedObject var output: ExternalOutputBridge

    @State private var selectedTab: Tab
    @State private var selectedRegion: FaceRegion = .mouth
    @State private var selectedSource: TrackingSourceID = .mouthOpen
    @State private var editingRule: MIDIMappingRule?
    @State private var showHandDepthRules = false

    init(engine: SpatialSoundscapeEngine, output: ExternalOutputBridge, initialTab: Tab = .synth) {
        _engine = ObservedObject(wrappedValue: engine)
        _output = ObservedObject(wrappedValue: output)
        _selectedTab = State(initialValue: initialTab)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 10) {
                Picker("Mapper Tab", selection: $selectedTab) {
                    ForEach(Tab.allCases) { tab in
                        Text(tab.rawValue).tag(tab)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                .padding(.top, 6)

                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 12) {
                        statusHeader

                        if selectedTab == .diagnostics {
                            diagnosticsTab
                        } else {
                            interactiveFaceCard
                            regionControlCard
                            if selectedTab == .midi {
                                handDepthMidiSection
                            }
                        }
                    }
                    .padding(16)
                }
            }
            .background(Color(red: 0.02, green: 0.025, blue: 0.055))
            .navigationTitle("Face & MIDI Mapper")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .fontWeight(.bold)
                }
            }
        }
        .preferredColorScheme(.dark)
        .sheet(item: $editingRule) { rule in
            MIDIRuleEditorSheet(
                initialRule: rule,
                isNew: !output.rules.contains(where: { $0.id == rule.id }),
                onSave: { saved in
                    output.updateRule(saved)
                    editingRule = nil
                },
                onCancel: { editingRule = nil }
            )
        }
    }

    // MARK: - Header Status

    private var statusHeader: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(engine.expressionState.faceTracked ? Color.mint : Color.orange)
                .frame(width: 8, height: 8)
            Text(engine.expressionState.faceTracked ? "FACE TRACKING LIVE" : "POINT CAMERA AT FACE")
                .font(.system(size: 10, weight: .black, design: .monospaced))
                .foregroundStyle(engine.expressionState.faceTracked ? .mint : .orange)
            Spacer()
            if selectedTab == .midi {
                Toggle("MIDI", isOn: $output.midiEnabled)
                    .labelsHidden()
                    .tint(.mint)
                Button("TEST C4") { output.sendTestNote() }
                    .font(.system(size: 10, weight: .black, design: .monospaced))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(Color.cyan.opacity(0.22), in: Capsule())
                    .foregroundStyle(.cyan)
            } else {
                Text(engine.sensorSource.rawValue)
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundStyle(.cyan)
            }
        }
        .padding(10)
        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
    }

    // MARK: - Interactive Neon Face Outline

    private var interactiveFaceCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("TAP ANY PART OF THE FACE TO MAP & CALIBRATE")
                    .font(.system(size: 10, weight: .black, design: .monospaced))
                    .foregroundStyle(.cyan)
                Spacer()
                Text(selectedRegion.rawValue.uppercased())
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundStyle(selectedRegion.defaultColor)
            }

            GeometryReader { geo in
                let size = geo.size
                ZStack {
                    faceOutlineCanvas

                    ForEach(FaceRegion.allCases) { region in
                        let pt = region.anchorNormalized
                        let isSelected = selectedRegion == region
                        let badge = badgeText(for: region)
                        let activeGlow = liveValue(for: region.availableControls[0])

                        Button {
                            selectedRegion = region
                            selectedSource = region.availableControls[0]
                        } label: {
                            VStack(spacing: 2) {
                                ZStack {
                                    Circle()
                                        .fill(region.defaultColor.opacity(isSelected ? 0.34 : 0.14 + Double(activeGlow) * 0.18))
                                        .frame(width: isSelected ? 34 : 26, height: isSelected ? 34 : 26)
                                    Circle()
                                        .stroke(isSelected ? Color.white : region.defaultColor, lineWidth: isSelected ? 2.0 : 1.1)
                                        .frame(width: isSelected ? 34 : 26, height: isSelected ? 34 : 26)
                                    Circle()
                                        .fill(region.defaultColor)
                                        .frame(width: 7, height: 7)
                                }
                                if !badge.isEmpty || isSelected {
                                    Text(badge.isEmpty ? regionShortLabel(region) : badge)
                                        .font(.system(size: 8, weight: .black, design: .monospaced))
                                        .lineLimit(1)
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 2)
                                        .background(Color.black.opacity(0.75), in: Capsule())
                                        .overlay(Capsule().stroke(region.defaultColor.opacity(0.6), lineWidth: 0.6))
                                        .foregroundStyle(.white)
                                }
                            }
                        }
                        .buttonStyle(.plain)
                        .position(x: pt.x * size.width, y: pt.y * size.height)
                    }
                }
            }
            .frame(height: 250)
            .background(Color.black.opacity(0.45), in: RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).stroke(Color.cyan.opacity(0.28), lineWidth: 0.9))
        }
        .padding(12)
        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 14))
    }

    private var faceOutlineCanvas: some View {
        let expr = engine.expressionState
        return Canvas { context, canvasSize in
            let w = canvasSize.width
            let h = canvasSize.height
            let cx = w * 0.50
            let cy = h * 0.51
            let rx = min(w * 0.25, h * 0.36)
            let ry = h * 0.36

            // Head rotation halo arcs
            let yawShift = CGFloat(expr.headYaw) * 14
            let pitchShift = CGFloat(expr.headPitch) * -10
            let headRect = CGRect(x: cx - rx + yawShift * 0.35, y: cy - ry + pitchShift * 0.35, width: rx * 2, height: ry * 2)
            let headPath = Path(ellipseIn: headRect)
            context.stroke(headPath, with: .color(.cyan.opacity(0.55)), lineWidth: 1.6)

            // Subtle outer orbital guide for head rotation
            let haloRect = headRect.insetBy(dx: -16, dy: -14)
            context.stroke(Path(ellipseIn: haloRect), with: .color(.purple.opacity(0.32)), style: StrokeStyle(lineWidth: 1, dash: [5, 5]))

            // Left & Right Brows (animated height)
            let lBrowLift = CGFloat(expr.leftBrowRaise) * 10
            let rBrowLift = CGFloat(expr.rightBrowRaise) * 10
            var lBrow = Path()
            lBrow.move(to: CGPoint(x: w * 0.27, y: h * 0.33 - lBrowLift))
            lBrow.addQuadCurve(to: CGPoint(x: w * 0.41, y: h * 0.32 - lBrowLift), control: CGPoint(x: w * 0.34, y: h * 0.28 - lBrowLift))
            context.stroke(lBrow, with: .color(.mint.opacity(0.88)), lineWidth: 2.2)

            var rBrow = Path()
            rBrow.move(to: CGPoint(x: w * 0.59, y: h * 0.32 - rBrowLift))
            rBrow.addQuadCurve(to: CGPoint(x: w * 0.73, y: h * 0.33 - rBrowLift), control: CGPoint(x: w * 0.66, y: h * 0.28 - rBrowLift))
            context.stroke(rBrow, with: .color(.mint.opacity(0.88)), lineWidth: 2.2)

            // Left & Right Eyes (openness shapes vertical aperture live!)
            let lOpen = max(CGFloat(0.12), CGFloat(expr.leftEyeOpenness))
            let rOpen = max(CGFloat(0.12), CGFloat(expr.rightEyeOpenness))
            let eyeW = w * 0.11
            let eyeH = h * 0.08
            let lEyeRect = CGRect(x: w * 0.34 - eyeW * 0.5, y: h * 0.42 - eyeH * 0.5 * lOpen, width: eyeW, height: eyeH * lOpen)
            let rEyeRect = CGRect(x: w * 0.66 - eyeW * 0.5, y: h * 0.42 - eyeH * 0.5 * rOpen, width: eyeW, height: eyeH * rOpen)
            context.stroke(Path(ellipseIn: lEyeRect), with: .color(.orange.opacity(0.9)), lineWidth: 1.8)
            context.stroke(Path(ellipseIn: rEyeRect), with: .color(.orange.opacity(0.9)), lineWidth: 1.8)

            // Nose bridge
            var nose = Path()
            nose.move(to: CGPoint(x: cx, y: h * 0.43))
            nose.addLine(to: CGPoint(x: cx - w * 0.025, y: h * 0.58))
            nose.addLine(to: CGPoint(x: cx + w * 0.025, y: h * 0.58))
            context.stroke(nose, with: .color(.teal.opacity(0.7)), lineWidth: 1.5)

            // Expressive Mouth (opens with mouthOpenAmount, curves with smile/frown)
            let openPx = CGFloat(expr.mouthOpenAmount) * 18
            let curveBias = CGFloat(expr.smileAmount - expr.frownAmount) * 14
            let mLeft = CGPoint(x: w * 0.38, y: h * 0.72)
            let mRight = CGPoint(x: w * 0.62, y: h * 0.72)
            var upperLip = Path()
            upperLip.move(to: mLeft)
            upperLip.addQuadCurve(to: mRight, control: CGPoint(x: cx, y: h * 0.72 + curveBias * 0.3 - openPx * 0.4))
            var lowerLip = Path()
            lowerLip.move(to: mLeft)
            lowerLip.addQuadCurve(to: mRight, control: CGPoint(x: cx, y: h * 0.72 + curveBias + openPx))
            context.stroke(upperLip, with: .color(.cyan), lineWidth: 2.0)
            context.stroke(lowerLip, with: .color(.cyan), lineWidth: 2.0)
        }
    }

    // MARK: - Selected Region Card (Sub-Controls + Calibration + Synth/MIDI Map)

    private var regionControlCard: some View {
        let controls = selectedRegion.availableControls
        let liveNorm = liveValue(for: selectedSource)
        let expControl = expressionControl(for: selectedSource)
        let rawVal = expControl.flatMap { engine.currentRawExpressionValue(for: $0) }

        return VStack(alignment: .leading, spacing: 10) {
            if controls.count > 1 {
                Picker("Face Feature", selection: $selectedSource) {
                    ForEach(controls) { src in
                        Text(src.displayName).tag(src)
                    }
                }
                .pickerStyle(.segmented)
            } else {
                Text(selectedSource.displayName.uppercased())
                    .font(.system(size: 11, weight: .black, design: .monospaced))
                    .foregroundStyle(selectedRegion.defaultColor)
            }

            // Live Meter + Inline Calibration
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(selectedSource.isBipolar
                         ? String(format: "LIVE %.2f", liveRawSigned(for: selectedSource))
                         : String(format: "LIVE %d%%", Int((liveNorm * 100).rounded())))
                        .font(.system(size: 11, weight: .black, design: .monospaced))
                        .foregroundStyle(.mint)
                    Spacer()
                    if let rawVal {
                        Text(String(format: "RAW %.2f", rawVal))
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.65))
                    }
                }

                GeometryReader { g in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.white.opacity(0.12))
                        Capsule()
                            .fill(selectedRegion.defaultColor)
                            .frame(width: g.size.width * CGFloat(max(Float(0.02), min(Float(1.0), liveNorm))))
                    }
                }
                .frame(height: 8)

                if let expControl {
                    HStack(spacing: 6) {
                        Button("SET MIN") {
                            calibrateEndpoint(expControl, isMax: false)
                        }
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .buttonStyle(.bordered)
                        .tint(.cyan)
                        .disabled(rawVal == nil)

                        Button("SET MAX") {
                            calibrateEndpoint(expControl, isMax: true)
                        }
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .buttonStyle(.bordered)
                        .tint(.mint)
                        .disabled(rawVal == nil)

                        Spacer()

                        Button("RESET") {
                            var cal = engine.faceCalibration
                            cal.ranges.removeValue(forKey: expControl)
                            engine.faceCalibration = cal
                            engine.calibrationFeedback = "Reset \(expControl.rawValue) calibration"
                        }
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.7))
                    }
                    if !engine.calibrationFeedback.isEmpty {
                        Text(engine.calibrationFeedback)
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(.mint)
                    }
                }
            }
            .padding(10)
            .background(Color.black.opacity(0.30), in: RoundedRectangle(cornerRadius: 10))

            if selectedTab == .synth {
                synthMappingControls(for: expControl)
            } else if selectedTab == .midi {
                midiRulesForSelectedSource
            }
        }
        .padding(12)
        .background(Color.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 14))
    }

    @ViewBuilder
    private func synthMappingControls(for expControl: ExpressionControl?) -> some View {
        if let expControl {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("SYNTH PARAMETER")
                        .font(.system(size: 10, weight: .black, design: .monospaced))
                        .foregroundStyle(.cyan)
                    Spacer()
                    Picker("Target", selection: synthTargetBinding(for: expControl)) {
                        ForEach(GestureEffectTarget.allCases) { target in
                            Text(target.rawValue).tag(target)
                        }
                    }
                    .tint(.cyan)
                }

                HStack {
                    Text("AFFECTS SOUND")
                        .font(.system(size: 10, weight: .black, design: .monospaced))
                        .foregroundStyle(.mint)
                    Spacer()
                    Picker("Destination", selection: Binding(
                        get: { engine.gestureMapping.soundDestination(for: expControl) },
                        set: { engine.setGestureSoundDestination($0, for: expControl) }
                    )) {
                        ForEach(SoundDestination.allCases) { dest in
                            Text(dest.rawValue).tag(dest)
                        }
                    }
                    .tint(.mint)
                }
            }
        } else {
            Text("This sensor signal (`\(selectedSource.displayName)`) is routed via MIDI/OSC. Switch to MIDI tab to assign Notes or CCs.")
                .font(.system(size: 11))
                .foregroundStyle(.white.opacity(0.72))
        }
    }

    private var midiRulesForSelectedSource: some View {
        let matchingRules = output.rules.filter { $0.source == selectedSource }
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("MIDI RULES FOR \(selectedSource.displayName.uppercased())")
                    .font(.system(size: 10, weight: .black, design: .monospaced))
                    .foregroundStyle(.cyan)
                Spacer()
                Button {
                    editingRule = MIDIMappingRule(source: selectedSource, outputType: .cc, channel: 1, midiNumber: 74)
                } label: {
                    Label("Add Rule", systemImage: "plus.circle.fill")
                        .font(.system(size: 11, weight: .bold, design: .monospaced))
                }
                .buttonStyle(.borderedProminent)
                .tint(.cyan)
            }

            if matchingRules.isEmpty {
                Text("No MIDI rule assigned yet. Tap Add Rule to map \(selectedSource.displayName) to MIDI Notes (Trigger or Scale Sweep), CC 0-127, Pitch Bend, or Aftertouch.")
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.68))
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                ForEach(matchingRules) { rule in
                    midiRuleRow(rule)
                }
            }
        }
    }

    private var handDepthMidiSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            DisclosureGroup("HANDS & LiDAR MIDI RULES (\(handRulesCount))", isExpanded: $showHandDepthRules) {
                VStack(alignment: .leading, spacing: 8) {
                    Button {
                        editingRule = MIDIMappingRule(source: .handHeight, outputType: .cc, channel: 1, midiNumber: 11)
                    } label: {
                        Label("Add Hand / LiDAR Rule", systemImage: "hand.raised.fill")
                            .font(.system(size: 11, weight: .bold, design: .monospaced))
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.mint)

                    let handRules = output.rules.filter { !$0.source.isFaceControl }
                    ForEach(handRules) { rule in
                        midiRuleRow(rule)
                    }

                    if !output.rules.isEmpty {
                        Button("Clear All MIDI Rules", role: .destructive) {
                            output.clearAllRules()
                        }
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                    }
                }
                .padding(.top, 6)
            }
            .font(.system(size: 10, weight: .black, design: .monospaced))
            .tint(.mint)
        }
        .padding(12)
        .background(Color.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 14))
    }

    private var handRulesCount: Int {
        output.rules.filter { !$0.source.isFaceControl }.count
    }

    private func midiRuleRow(_ rule: MIDIMappingRule) -> some View {
        HStack(spacing: 8) {
            Toggle("", isOn: Binding(
                get: { rule.enabled },
                set: { val in
                    var updated = rule
                    updated.enabled = val
                    output.updateRule(updated)
                }
            ))
            .labelsHidden()
            .tint(.mint)

            VStack(alignment: .leading, spacing: 2) {
                Text("\(rule.source.displayName) -> \(rule.summaryLabel)")
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                    .foregroundStyle(.white)
                Text("\(rule.curve.rawValue) · DZ \(Int(rule.deadZone * 100))% · Smooth \(Int(rule.smoothing * 100))%")
                    .font(.system(size: 9, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.6))
            }
            Spacer()
            Button("LEARN") {
                output.sendLearnPulse(for: rule)
            }
            .font(.system(size: 9, weight: .black, design: .monospaced))
            .padding(.horizontal, 7)
            .padding(.vertical, 4)
            .background(Color.cyan.opacity(0.2), in: Capsule())
            .foregroundStyle(.cyan)

            Button("Edit") { editingRule = rule }
                .font(.system(size: 10, weight: .bold, design: .monospaced))
                .foregroundStyle(.cyan)
            Button(role: .destructive) {
                output.deleteRule(id: rule.id)
            } label: {
                Image(systemName: "trash")
                    .font(.system(size: 11))
            }
        }
        .padding(9)
        .background(Color.black.opacity(0.32), in: RoundedRectangle(cornerRadius: 10))
    }

    // MARK: - Diagnostics Tab

    private var diagnosticsTab: some View {
        VStack(alignment: .leading, spacing: 12) {
            diagSection("FACE TRACKING (LAYER 1)") {
                ForEach(TrackingSourceID.faceControls) { src in
                    let val = output.latestTrackingValues[src]
                    diagRow(src.displayName, val.map { String(format: "%.2f", $0) } ?? "—")
                }
            }

            diagSection("HANDS & DEPTH (LAYER 1)") {
                ForEach(TrackingSourceID.handAndDepthControls) { src in
                    let val = output.latestTrackingValues[src]
                    diagRow(src.displayName, val.map { String(format: "%.2f", $0) } ?? "—")
                }
            }

            diagSection("MIDI OUTPUT (\(output.midiMessagesPerSecond) msg/s)") {
                if output.latestMIDIReadouts.isEmpty {
                    Text("No MIDI messages sent yet. Add a mapping or tap TEST C4.")
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.6))
                } else {
                    ForEach(output.latestMIDIReadouts) { item in
                        diagRow(item.label, item.value)
                    }
                }
                if !output.recentMIDILog.isEmpty {
                    Divider().background(Color.white.opacity(0.15))
                    ForEach(output.recentMIDILog, id: \.self) { line in
                        Text(line)
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.7))
                    }
                }
            }

            diagSection("BLE MIDI / COREMIDI") {
                diagRow("MIDI Enabled", output.midiEnabled ? "Yes" : "No")
                diagRow("Destinations", "\(output.midiDestinationCount)")
                diagRow("Advertising", output.bleAdvertisingActive ? "Started" : "Idle")
                if !output.midiDestinationNames.isEmpty {
                    Text(output.midiDestinationNames.joined(separator: ", "))
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.mint)
                }
            }

            diagSection("OSC (\(output.oscMessagesPerSecond) msg/s)") {
                diagRow("Status", output.oscStatus)
                diagRow("Target", "\(output.oscHost):\(output.oscPort)")
                diagRow("Rate / Deadband", "\(output.outputRateHz) Hz / \(String(format: "%.3f", output.oscDeadband))")
                diagRow("Last Packet", output.lastOSCPacket)
            }
        }
    }

    private func diagSection<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.system(size: 10, weight: .black, design: .monospaced))
                .foregroundStyle(.cyan)
            content()
        }
        .padding(11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 12))
    }

    private func diagRow(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(.white.opacity(0.78))
            Spacer()
            Text(value)
                .font(.system(size: 11, weight: .bold, design: .monospaced))
                .foregroundStyle(.mint)
        }
    }

    // MARK: - Helpers

    private func liveRawSigned(for src: TrackingSourceID) -> Float {
        let e = engine.expressionState
        switch src {
        case .headYaw: return e.headYaw
        case .headPitch: return e.headPitch
        case .headRoll: return e.headTilt
        default: return liveValue(for: src)
        }
    }

    private func liveValue(for src: TrackingSourceID) -> Float {
        let e = engine.expressionState
        switch src {
        case .smile: return e.smileAmount
        case .frown: return e.frownAmount
        case .mouthOpen: return e.mouthOpenAmount
        case .jawOpen: return e.jawOpen
        case .eyebrowRaise: return e.browRaiseAmount
        case .eyebrowRaiseLeft: return e.leftBrowRaise
        case .eyebrowRaiseRight: return e.rightBrowRaise
        case .eyeOpenLeft: return e.leftEyeOpenness
        case .eyeOpenRight: return e.rightEyeOpenness
        case .blinkLeft: return e.blinkLeft
        case .blinkRight: return e.blinkRight
        case .headYaw: return 0.5 + 0.5 * e.headYaw
        case .headPitch: return 0.5 + 0.5 * e.headPitch
        case .headRoll: return 0.5 + 0.5 * e.headTilt
        case .noseWrinkle: return e.noseWrinkle
        case .cheekRaise: return e.cheekRaise
        default: return output.latestTrackingValues[src] ?? 0
        }
    }

    private func expressionControl(for src: TrackingSourceID) -> ExpressionControl? {
        switch src {
        case .smile: return .smile
        case .frown: return .frown
        case .mouthOpen, .jawOpen: return .mouth
        case .eyebrowRaiseLeft, .eyebrowRaise: return .leftBrow
        case .eyebrowRaiseRight: return .rightBrow
        case .eyeOpenLeft, .blinkLeft: return .leftEye
        case .eyeOpenRight, .blinkRight: return .rightEye
        case .headRoll: return .headTiltRight
        default: return nil
        }
    }

    private func currentSynthTarget(for control: ExpressionControl) -> GestureEffectTarget {
        switch control {
        case .smile: return engine.gestureMapping.smileTarget
        case .frown: return engine.gestureMapping.frownTarget
        case .mouth: return engine.gestureMapping.mouthOpenTarget
        case .leftBrow, .rightBrow: return engine.gestureMapping.browRaiseTarget
        case .leftEye, .rightEye: return engine.gestureMapping.eyeOpennessTarget
        case .headTiltLeft, .headTiltRight: return engine.gestureMapping.headTiltTarget
        case .reach: return engine.gestureMapping.reachTarget
        case .armSpread: return engine.gestureMapping.armSpreadTarget
        case .horizontal: return engine.gestureMapping.horizontalTarget
        }
    }

    private func synthTargetBinding(for control: ExpressionControl) -> Binding<GestureEffectTarget> {
        Binding(
            get: { self.currentSynthTarget(for: control) },
            set: { self.engine.setGestureTarget($0, for: control) }
        )
    }

    private func calibrateEndpoint(_ control: ExpressionControl, isMax: Bool) {
        guard let raw = engine.currentRawExpressionValue(for: control) else { return }
        var cal = engine.faceCalibration
        var range = cal.ranges[control] ?? control.defaultRange
        if isMax {
            range.active = raw
        } else {
            range.neutral = raw
        }
        guard abs(range.active - range.neutral) >= 0.03 else {
            engine.calibrationFeedback = "Move further from \(isMax ? "MIN" : "MAX") before tapping"
            return
        }
        cal.ranges[control] = range
        engine.faceCalibration = cal
        engine.calibrationFeedback = "\(control.rawValue) \(isMax ? "MAX" : "MIN") set to \(Int(raw * 100))%"
    }

    private func regionShortLabel(_ region: FaceRegion) -> String {
        switch region {
        case .leftBrow: return "L BROW"
        case .rightBrow: return "R BROW"
        case .leftEye: return "L EYE"
        case .rightEye: return "R EYE"
        case .nose: return "NOSE"
        case .cheeks: return "SMILE"
        case .mouth: return "MOUTH"
        case .head: return "HEAD"
        }
    }

    private func badgeText(for region: FaceRegion) -> String {
        if selectedTab == .midi {
            if let rule = output.rules.first(where: { $0.enabled && region.availableControls.contains($0.source) }) {
                switch rule.outputType {
                case .cc: return "CC\(rule.midiNumber)"
                case .note: return ExternalOutputBridge.midiNoteName(rule.midiNumber)
                case .pitchBend: return "BEND"
                case .mpePitch: return "MPE-P"
                case .mpePressure: return "MPE-PR"
                case .mpeTimbre: return "CC74"
                case .channelPressure: return "AT"
                case .polyAftertouch: return "PAT"
                case .programChange: return "PC\(rule.midiNumber)"
                case .disabled: return ""
                }
            }
            return ""
        } else {
            guard let ctrl = expressionControl(for: region.availableControls[0]) else { return "" }
            let target = currentSynthTarget(for: ctrl)
            if target == .off { return "" }
            switch target {
            case .filterCutoff: return "CUTOFF"
            case .resonance: return "RESO"
            case .pitch: return "PITCH"
            case .echo: return "ECHO"
            case .reverb: return "REV"
            case .volume: return "VOL"
            case .vibrato: return "VIB"
            case .arpSpeed: return "ARP"
            case .synthEngine: return "ENG"
            case .musicalKey: return "KEY"
            case .expression: return "EXPR"
            case .off: return ""
            }
        }
    }
}

// MARK: - Complete 4-Step Rule Editor with Full MIDI Note Detail

private struct MIDIRuleEditorSheet: View {
    @State private var rule: MIDIMappingRule
    let isNew: Bool
    let onSave: (MIDIMappingRule) -> Void
    let onCancel: () -> Void

    init(
        initialRule: MIDIMappingRule,
        isNew: Bool,
        onSave: @escaping (MIDIMappingRule) -> Void,
        onCancel: @escaping () -> Void
    ) {
        _rule = State(initialValue: initialRule)
        self.isNew = isNew
        self.onSave = onSave
        self.onCancel = onCancel
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("1. Gesture Source") {
                    Picker("Gesture", selection: $rule.source) {
                        ForEach(TrackingSourceID.allCases) { src in
                            Text(src.displayName).tag(src)
                        }
                    }
                }

                Section("2. MIDI Output Type") {
                    Picker("Output Type", selection: $rule.outputType) {
                        ForEach(MIDIOutputType.allCases) { type in
                            Text(type.rawValue).tag(type)
                        }
                    }
                }

                if rule.outputType != .disabled {
                    if rule.outputType == .note {
                        Section("3. MIDI Note Detail") {
                            Stepper("Channel: \(rule.channel)", value: $rule.channel, in: 1...16)
                            Toggle("Continuous Scale Sweep", isOn: $rule.noteContinuous)
                            if rule.noteContinuous {
                                Picker("Scale", selection: $rule.noteScale) {
                                    ForEach(MusicalScale.allCases) { sc in
                                        Text(sc.rawValue).tag(sc)
                                    }
                                }
                                Stepper("Low Note: \(ExternalOutputBridge.midiNoteName(rule.midiNumber)) (\(rule.midiNumber))", value: $rule.midiNumber, in: 0...127)
                                Stepper("High Note: \(ExternalOutputBridge.midiNoteName(rule.noteHigh)) (\(rule.noteHigh))", value: $rule.noteHigh, in: 0...127)
                            } else {
                                Stepper("Trigger Note: \(ExternalOutputBridge.midiNoteName(rule.midiNumber)) (\(rule.midiNumber))", value: $rule.midiNumber, in: 0...127)
                            }
                            Stepper("Velocity: \(rule.noteVelocity)", value: $rule.noteVelocity, in: 1...127)
                            sliderRow("Threshold", value: $rule.triggerThreshold, range: 0.05...0.95)
                        }
                    } else {
                        Section("3. MIDI Number & Channel") {
                            Stepper("Channel: \(rule.channel)", value: $rule.channel, in: 1...16)
                            if rule.outputType.needsMIDINumber {
                                Stepper("\(rule.outputType.numberLabel): \(rule.midiNumber)", value: $rule.midiNumber, in: 0...127)
                                Slider(value: Binding(
                                    get: { Double(rule.midiNumber) },
                                    set: { rule.midiNumber = Int($0.rounded()) }
                                ), in: 0...127, step: 1)
                                .tint(.cyan)
                            }
                            if rule.outputType == .programChange {
                                sliderRow("Threshold", value: $rule.triggerThreshold, range: 0.05...0.95)
                            }
                        }
                    }

                    Section("Shaping & Anti-Jitter") {
                        Picker("Curve", selection: $rule.curve) {
                            ForEach(MappingCurve.allCases) { c in
                                Text(c.rawValue).tag(c)
                            }
                        }
                        Toggle("Invert Output", isOn: $rule.inverted)
                        sliderRow("Scale", value: $rule.scale, range: 0.25...3.0)
                        sliderRow("Dead Zone", value: $rule.deadZone, range: 0.0...0.35)
                        sliderRow("Smoothing", value: $rule.smoothing, range: 0.0...0.92)
                        sliderRow("Min", value: $rule.minValue, range: 0.0...0.95)
                        sliderRow("Max", value: $rule.maxValue, range: 0.05...1.0)
                    }
                }
            }
            .navigationTitle(isNew ? "New MIDI Rule" : "Edit MIDI Rule")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", action: onCancel)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("4. Save") {
                        onSave(rule)
                    }
                    .fontWeight(.bold)
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    private func sliderRow(_ title: String, value: Binding<Float>, range: ClosedRange<Float>) -> some View {
        HStack {
            Text(title)
            Slider(value: value, in: range).tint(.mint)
            Text(String(format: "%.2f", value.wrappedValue))
                .font(.system(size: 11, design: .monospaced))
                .frame(width: 40, alignment: .trailing)
        }
    }
}
