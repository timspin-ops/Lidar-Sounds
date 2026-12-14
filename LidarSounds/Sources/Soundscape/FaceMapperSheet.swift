import SwiftUI

/// Unified Interactive Face Outline Mapper with branching gesture options,
/// dedicated live-solo MIDI & Synth mapping screens, inline calibration, and diagnostics.
struct FaceMapperSheet: View {
    enum Tab: String, CaseIterable, Identifiable, Hashable {
        case synth = "SYNTH"
        case midi = "MIDI"
        case diagnostics = "DIAG"
        var id: String { rawValue }
    }

    enum FaceRegion: String, CaseIterable, Identifiable, Hashable {
        case head = "Head Motion"
        case brows = "Eyebrows"
        case eyes = "Eyes"
        case nose = "Nose"
        case cheeks = "Smile & Cheeks"
        case mouth = "Mouth & Jaw"
        var id: String { rawValue }

        /// Spacious, non-overlapping anchor coordinates on the stylized face.
        var anchorNormalized: CGPoint {
            switch self {
            case .head: return CGPoint(x: 0.50, y: 0.11)
            case .brows: return CGPoint(x: 0.30, y: 0.30)
            case .eyes: return CGPoint(x: 0.70, y: 0.42)
            case .nose: return CGPoint(x: 0.50, y: 0.55)
            case .cheeks: return CGPoint(x: 0.24, y: 0.64)
            case .mouth: return CGPoint(x: 0.50, y: 0.76)
            }
        }

        var availableControls: [TrackingSourceID] {
            switch self {
            case .head: return [.headPitch, .headYaw, .headRoll]
            case .brows: return [.eyebrowRaise, .eyebrowRaiseLeft, .eyebrowRaiseRight]
            case .eyes: return [.eyeOpenLeft, .blinkLeft, .eyeOpenRight, .blinkRight]
            case .nose: return [.noseWrinkle]
            case .cheeks: return [.smile, .frown, .cheekRaise]
            case .mouth: return [.mouthOpen, .smile, .frown]
            }
        }

        var defaultColor: Color {
            switch self {
            case .head: return .purple
            case .brows: return .mint
            case .eyes: return .orange
            case .nose: return .teal
            case .cheeks: return .yellow
            case .mouth: return .cyan
            }
        }

        var shortLabel: String {
            switch self {
            case .head: return "HEAD"
            case .brows: return "BROWS"
            case .eyes: return "EYES"
            case .nose: return "NOSE"
            case .cheeks: return "SMILE"
            case .mouth: return "MOUTH"
            }
        }
    }

    @Environment(\.dismiss) private var dismiss
    @ObservedObject var engine: SpatialSoundscapeEngine
    @ObservedObject var output: ExternalOutputBridge

    @State private var selectedTab: Tab
    @State private var selectedRegion: FaceRegion = .mouth
    @State private var showHandDepthRules = false

    /// Strictly separates Built-In Synth mapping from External MIDI / Diagnostics.
    let isSynthOnly: Bool

    init(engine: SpatialSoundscapeEngine, output: ExternalOutputBridge, initialTab: Tab = .synth) {
        _engine = ObservedObject(wrappedValue: engine)
        _output = ObservedObject(wrappedValue: output)
        _selectedTab = State(initialValue: initialTab)
        self.isSynthOnly = (initialTab == .synth)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 10) {
                if !isSynthOnly {
                    Picker("Mapper Tab", selection: $selectedTab) {
                        Text(Tab.midi.rawValue).tag(Tab.midi)
                        Text(Tab.diagnostics.rawValue).tag(Tab.diagnostics)
                    }
                    .pickerStyle(.segmented)
                    .padding(.horizontal, 16)
                    .padding(.top, 6)
                }

                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 12) {
                        statusHeader
                        blankFaceCalibrationBar

                        if !isSynthOnly && selectedTab == .diagnostics {
                            diagnosticsTab
                        } else {
                            interactiveFaceCard
                            branchingOptionsCard
                            if !isSynthOnly && selectedTab == .midi {
                                handDepthMidiSection
                            }
                        }
                    }
                    .padding(16)
                }
            }
            .background(Color(red: 0.02, green: 0.025, blue: 0.055))
            .navigationTitle(isSynthOnly ? "Synth Face Mapper" : "MIDI & OSC Mapper")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        output.isolatedPreviewRule = nil
                        dismiss()
                    }
                    .fontWeight(.bold)
                }
            }
            .onDisappear {
                output.isolatedPreviewRule = nil
            }
        }
        .preferredColorScheme(.dark)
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
                .lineLimit(1)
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

    private var blankFaceCalibrationBar: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Button {
                    engine.calibrateFaceNeutral()
                } label: {
                    Label("BLANK FACE = 0%", systemImage: "face.smiling")
                        .font(.system(size: 10, weight: .black, design: .monospaced))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                }
                .buttonStyle(.borderedProminent)
                .tint(.cyan)
                .disabled(!engine.expressionState.faceTracked)

                Button("Reset") {
                    engine.faceCalibration = FaceCalibrationConfig()
                    engine.calibrationFeedback = "All calibration reset to defaults"
                }
                .font(.system(size: 10, weight: .bold, design: .monospaced))
                .buttonStyle(.bordered)
                .tint(.white.opacity(0.65))

                Picker("Response", selection: $engine.sensorResponseRate) {
                    ForEach(SensorResponseRate.allCases) { rate in
                        Text(rate.rawValue).tag(rate)
                    }
                }
                .pickerStyle(.segmented)
                .frame(width: 118)
            }
            if !engine.calibrationFeedback.isEmpty {
                Text(engine.calibrationFeedback)
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundStyle(.mint)
            }
        }
        .padding(10)
        .background(Color.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 11))
    }

    // MARK: - Stylized Interactive Neon Face Outline

    private var interactiveFaceCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("1. TAP A FACE REGION")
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
                    ForEach(visibleRegions) { region in
                        hotspotButton(for: region, in: size)
                    }
                }
            }
            .frame(height: 280)
            .background(Color.black.opacity(0.48), in: RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).stroke(Color.cyan.opacity(0.28), lineWidth: 0.9))
        }
        .padding(12)
        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 14))
    }

    private func hotspotButton(for region: FaceRegion, in size: CGSize) -> some View {
        let pt = region.anchorNormalized
        let isSelected = selectedRegion == region
        let badge = badgeText(for: region)
        let labelText = badge.isEmpty ? region.shortLabel : "\(region.shortLabel) · \(badge)"
        let strokeColor: Color = isSelected ? .white : region.defaultColor
        let bgColor: Color = isSelected ? region.defaultColor.opacity(0.92) : Color.black.opacity(0.78)
        let fgColor: Color = isSelected ? .black : .white

        return Button {
            withAnimation(.easeInOut(duration: 0.16)) {
                selectedRegion = region
            }
        } label: {
            HStack(spacing: 4) {
                Circle()
                    .fill(isSelected ? Color.black : region.defaultColor)
                    .frame(width: 6, height: 6)
                Text(labelText)
                    .font(.system(size: 9, weight: .black, design: .monospaced))
                    .lineLimit(1)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(bgColor, in: Capsule())
            .overlay(Capsule().stroke(strokeColor, lineWidth: isSelected ? 1.8 : 0.9))
            .foregroundStyle(fgColor)
        }
        .buttonStyle(.plain)
        .position(x: pt.x * size.width, y: pt.y * size.height)
    }

    private var faceOutlineCanvas: some View {
        let expr = engine.expressionState
        return Canvas { context, canvasSize in
            drawStylizedFace(context: &context, size: canvasSize, expr: expr)
        }
    }

    private func drawStylizedFace(context: inout GraphicsContext, size: CGSize, expr: ExpressionState) {
        let w = size.width
        let h = size.height
        let cx = w * 0.50
        let yawShift = CGFloat(expr.headYaw) * 10
        let pitchShift = CGFloat(expr.headPitch) * -8
        let fx = cx + yawShift * 0.35
        let fy = h * 0.50 + pitchShift * 0.35

        // Sculpted human head contour (forehead -> temples -> cheekbones -> tapered jaw -> chin)
        let faceW = min(w * 0.54, h * 0.64)
        let faceH = h * 0.72
        let topY = fy - faceH * 0.50
        let botY = fy + faceH * 0.50
        let halfW = faceW * 0.50

        var head = Path()
        head.move(to: CGPoint(x: fx, y: topY))
        // Right forehead to cheekbone
        head.addCurve(
            to: CGPoint(x: fx + halfW, y: fy - faceH * 0.06),
            control1: CGPoint(x: fx + halfW * 0.72, y: topY),
            control2: CGPoint(x: fx + halfW * 1.04, y: topY + faceH * 0.22)
        )
        // Right cheekbone to chin
        head.addCurve(
            to: CGPoint(x: fx, y: botY),
            control1: CGPoint(x: fx + halfW * 0.96, y: fy + faceH * 0.24),
            control2: CGPoint(x: fx + halfW * 0.42, y: botY)
        )
        // Chin to left cheekbone
        head.addCurve(
            to: CGPoint(x: fx - halfW, y: fy - faceH * 0.06),
            control1: CGPoint(x: fx - halfW * 0.42, y: botY),
            control2: CGPoint(x: fx - halfW * 0.96, y: fy + faceH * 0.24)
        )
        // Left cheekbone to forehead top
        head.addCurve(
            to: CGPoint(x: fx, y: topY),
            control1: CGPoint(x: fx - halfW * 1.04, y: topY + faceH * 0.22),
            control2: CGPoint(x: fx - halfW * 0.72, y: topY)
        )
        context.stroke(head, with: .color(.cyan.opacity(0.65)), lineWidth: 1.8)

        // Subtle ears
        var lEar = Path()
        lEar.move(to: CGPoint(x: fx - halfW * 0.98, y: fy - faceH * 0.08))
        lEar.addQuadCurve(
            to: CGPoint(x: fx - halfW * 0.92, y: fy + faceH * 0.12),
            control: CGPoint(x: fx - halfW * 1.15, y: fy + faceH * 0.02)
        )
        var rEar = Path()
        rEar.move(to: CGPoint(x: fx + halfW * 0.98, y: fy - faceH * 0.08))
        rEar.addQuadCurve(
            to: CGPoint(x: fx + halfW * 0.92, y: fy + faceH * 0.12),
            control: CGPoint(x: fx + halfW * 1.15, y: fy + faceH * 0.02)
        )
        context.stroke(lEar, with: .color(.cyan.opacity(0.38)), lineWidth: 1.3)
        context.stroke(rEar, with: .color(.cyan.opacity(0.38)), lineWidth: 1.3)

        // Arched Eyebrows (animated vertically)
        let lBrowLift = CGFloat(expr.leftBrowRaise) * 9
        let rBrowLift = CGFloat(expr.rightBrowRaise) * 9
        let browY = fy - faceH * 0.19
        var lBrow = Path()
        lBrow.move(to: CGPoint(x: fx - halfW * 0.68, y: browY + 3 - lBrowLift))
        lBrow.addQuadCurve(
            to: CGPoint(x: fx - halfW * 0.16, y: browY + 1 - lBrowLift),
            control: CGPoint(x: fx - halfW * 0.44, y: browY - 10 - lBrowLift)
        )
        var rBrow = Path()
        rBrow.move(to: CGPoint(x: fx + halfW * 0.16, y: browY + 1 - rBrowLift))
        rBrow.addQuadCurve(
            to: CGPoint(x: fx + halfW * 0.68, y: browY + 3 - rBrowLift),
            control: CGPoint(x: fx + halfW * 0.44, y: browY - 10 - rBrowLift)
        )
        context.stroke(lBrow, with: .color(.mint.opacity(0.92)), lineWidth: 2.3)
        context.stroke(rBrow, with: .color(.mint.opacity(0.92)), lineWidth: 2.3)

        // Almond Eyes + Pupils (openness animates live!)
        let eyeY = fy - faceH * 0.07
        let eyeOffsetX = halfW * 0.42
        let eyeHalfW = halfW * 0.24
        let eyeMaxH = faceH * 0.075
        drawAlmondEye(
            context: &context,
            center: CGPoint(x: fx - eyeOffsetX, y: eyeY),
            halfW: eyeHalfW,
            openH: max(2.0, eyeMaxH * CGFloat(expr.leftEyeOpenness))
        )
        drawAlmondEye(
            context: &context,
            center: CGPoint(x: fx + eyeOffsetX, y: eyeY),
            halfW: eyeHalfW,
            openH: max(2.0, eyeMaxH * CGFloat(expr.rightEyeOpenness))
        )

        // Sculpted Nose
        var nose = Path()
        nose.move(to: CGPoint(x: fx, y: eyeY + faceH * 0.03))
        nose.addLine(to: CGPoint(x: fx - halfW * 0.09, y: fy + faceH * 0.11))
        nose.addQuadCurve(
            to: CGPoint(x: fx + halfW * 0.09, y: fy + faceH * 0.11),
            control: CGPoint(x: fx, y: fy + faceH * 0.15)
        )
        context.stroke(nose, with: .color(.teal.opacity(0.75)), lineWidth: 1.5)

        // Expressive Mouth
        let mouthY = fy + faceH * 0.26
        let mouthHalfW = halfW * 0.38
        let openPx = CGFloat(expr.mouthOpenAmount) * 18
        let curveBias = CGFloat(expr.smileAmount - expr.frownAmount) * 12
        let mL = CGPoint(x: fx - mouthHalfW, y: mouthY - curveBias * 0.35)
        let mR = CGPoint(x: fx + mouthHalfW, y: mouthY - curveBias * 0.35)

        var upperLip = Path()
        upperLip.move(to: mL)
        upperLip.addQuadCurve(to: mR, control: CGPoint(x: fx, y: mouthY - 4 - openPx * 0.35 + curveBias * 0.2))
        var lowerLip = Path()
        lowerLip.move(to: mL)
        lowerLip.addQuadCurve(to: mR, control: CGPoint(x: fx, y: mouthY + 4 + openPx + curveBias * 0.8))
        context.stroke(upperLip, with: .color(.cyan), lineWidth: 2.0)
        context.stroke(lowerLip, with: .color(.cyan), lineWidth: 2.0)
    }

    private func drawAlmondEye(context: inout GraphicsContext, center: CGPoint, halfW: CGFloat, openH: CGFloat) {
        let left = CGPoint(x: center.x - halfW, y: center.y)
        let right = CGPoint(x: center.x + halfW, y: center.y)
        var upper = Path()
        upper.move(to: left)
        upper.addQuadCurve(to: right, control: CGPoint(x: center.x, y: center.y - openH))
        var lower = Path()
        lower.move(to: left)
        lower.addQuadCurve(to: right, control: CGPoint(x: center.x, y: center.y + openH))
        context.stroke(upper, with: .color(.orange.opacity(0.95)), lineWidth: 1.9)
        context.stroke(lower, with: .color(.orange.opacity(0.78)), lineWidth: 1.5)

        if openH > 4.5 {
            let pupilR = min(openH * 0.55, 5.0)
            let pupilRect = CGRect(x: center.x - pupilR, y: center.y - pupilR, width: pupilR * 2, height: pupilR * 2)
            context.fill(Path(ellipseIn: pupilRect), with: .color(.orange.opacity(0.85)))
        }
    }

    private var visibleRegions: [FaceRegion] {
        if isSynthOnly {
            return [.head, .brows, .eyes, .cheeks, .mouth]
        }
        return FaceRegion.allCases
    }

    private func controlsForRegion(_ region: FaceRegion) -> [TrackingSourceID] {
        if isSynthOnly {
            return region.availableControls.filter { Self.expressionControl(for: $0) != nil }
        }
        return region.availableControls
    }

    // MARK: - Branching Gesture Options (Tap Any Branch -> Dedicated Mapping & Calibration Screen)

    private var branchingOptionsCard: some View {
        let controls = controlsForRegion(selectedRegion)
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("2. CHOOSE \(selectedRegion.rawValue.uppercased()) GESTURE")
                    .font(.system(size: 10, weight: .black, design: .monospaced))
                    .foregroundStyle(selectedRegion.defaultColor)
                Spacer()
                Text("TAP TO MAP & CALIBRATE")
                    .font(.system(size: 9, weight: .bold, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.55))
            }

            ForEach(controls) { src in
                NavigationLink {
                    GestureDetailMapperView(
                        engine: engine,
                        output: output,
                        source: src,
                        accentColor: selectedRegion.defaultColor,
                        initialMode: selectedTab == .midi ? .midi : .synth
                    )
                } label: {
                    branchRow(for: src)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(12)
        .background(Color.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 14))
    }

    private func branchRow(for src: TrackingSourceID) -> some View {
        let norm = liveValue(for: src)
        let summary = mappingSummary(for: src)
        let isMapped = summary != "Unmapped"

        return HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text(src.displayName)
                        .font(.system(size: 13, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                    Spacer()
                    Text(summary)
                        .font(.system(size: 10, weight: .black, design: .monospaced))
                        .lineLimit(1)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(
                            isMapped ? selectedRegion.defaultColor.opacity(0.22) : Color.white.opacity(0.08),
                            in: Capsule()
                        )
                        .foregroundStyle(isMapped ? selectedRegion.defaultColor : .white.opacity(0.55))
                }

                GeometryReader { g in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.white.opacity(0.12))
                        Capsule()
                            .fill(selectedRegion.defaultColor)
                            .frame(width: g.size.width * CGFloat(max(Float(0.03), min(Float(1.0), norm))))
                    }
                }
                .frame(height: 6)
            }

            Image(systemName: "chevron.right")
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(.white.opacity(0.45))
        }
        .padding(11)
        .background(Color.black.opacity(0.34), in: RoundedRectangle(cornerRadius: 11))
        .overlay(
            RoundedRectangle(cornerRadius: 11)
                .stroke(isMapped ? selectedRegion.defaultColor.opacity(0.35) : Color.white.opacity(0.08), lineWidth: 0.8)
        )
    }

    // MARK: - Hands & LiDAR MIDI Section

    private var handDepthMidiSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            DisclosureGroup("HANDS & LiDAR MIDI (\(handRulesCount) active)", isExpanded: $showHandDepthRules) {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(TrackingSourceID.handAndDepthControls) { src in
                        NavigationLink {
                            GestureDetailMapperView(
                                engine: engine,
                                output: output,
                                source: src,
                                accentColor: .mint,
                                initialMode: .midi
                            )
                        } label: {
                            HStack {
                                Text(src.displayName)
                                    .font(.system(size: 12, weight: .bold))
                                    .foregroundStyle(.white)
                                Spacer()
                                Text(mappingSummary(for: src))
                                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                                    .foregroundStyle(.mint)
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 10))
                                    .foregroundStyle(.white.opacity(0.45))
                            }
                            .padding(9)
                            .background(Color.black.opacity(0.32), in: RoundedRectangle(cornerRadius: 9))
                        }
                        .buttonStyle(.plain)
                    }

                    HStack(spacing: 10) {
                        Button("Reset Starter MIDI") {
                            output.clearAllRules()
                            output.loadStarterFaceRules()
                        }
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .foregroundStyle(.cyan)

                        Spacer()

                        if !output.rules.isEmpty {
                            Button("Clear All Rules", role: .destructive) {
                                output.clearAllRules()
                            }
                            .font(.system(size: 10, weight: .bold, design: .monospaced))
                        }
                    }
                    .padding(.top, 4)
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
        output.rules.filter { !$0.source.isFaceControl && $0.enabled && $0.outputType != .disabled }.count
    }

    // MARK: - Diagnostics Tab

    private var diagnosticsTab: some View {
        VStack(alignment: .leading, spacing: 12) {
            diagSection("LIVE MIDI / OSC MONITOR (\(output.midiMessagesPerSecond) MIDI/s · \(output.oscMessagesPerSecond) OSC/s)") {
                HStack {
                    Text("LAST MESSAGE")
                        .font(.system(size: 9, weight: .bold, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.6))
                    Spacer()
                    Button("Clear") { output.clearDiagnosticsLog() }
                        .font(.system(size: 9, weight: .bold, design: .monospaced))
                        .foregroundStyle(.cyan)
                }
                Text(output.lastMIDIMessageSummary)
                    .font(.system(size: 11, weight: .black, design: .monospaced))
                    .foregroundStyle(.cyan)

                if output.latestMIDIReadouts.isEmpty {
                    Text("No MIDI/OSC messages sent yet. Tap a face gesture or TEST C4.")
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.6))
                } else {
                    Divider().background(Color.white.opacity(0.15))
                    ForEach(output.latestMIDIReadouts) { item in
                        diagRow(item.label, item.value)
                    }
                }
                if !output.recentMIDILog.isEmpty {
                    Divider().background(Color.white.opacity(0.15))
                    Text("RECENT MESSAGES (CHANNEL · TYPE · VALUE)")
                        .font(.system(size: 9, weight: .bold, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.55))
                    ForEach(output.recentMIDILog, id: \.self) { line in
                        Text(line)
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.82))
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
                diagRow("Format", output.oscFormat.rawValue)
                diagRow("Status", output.oscStatus)
                diagRow("Target", "\(output.oscHost):\(output.oscPort)")
                diagRow("Last Packet", output.lastOSCPacket)
            }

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

    private func liveValue(for src: TrackingSourceID) -> Float {
        Self.normalizedLiveValue(for: src, expr: engine.expressionState, latest: output.latestTrackingValues)
    }

    static func normalizedLiveValue(
        for src: TrackingSourceID,
        expr: ExpressionState,
        latest: [TrackingSourceID: Float]
    ) -> Float {
        switch src {
        case .smile: return expr.smileAmount
        case .frown: return expr.frownAmount
        case .mouthOpen: return expr.mouthOpenAmount
        case .jawOpen: return expr.jawOpen
        case .eyebrowRaise: return expr.browRaiseAmount
        case .eyebrowRaiseLeft: return expr.leftBrowRaise
        case .eyebrowRaiseRight: return expr.rightBrowRaise
        case .eyeOpenLeft: return expr.leftEyeOpenness
        case .eyeOpenRight: return expr.rightEyeOpenness
        case .blinkLeft: return expr.blinkLeft
        case .blinkRight: return expr.blinkRight
        case .headYaw: return 0.5 + 0.5 * expr.headYaw
        case .headPitch: return 0.5 + 0.5 * expr.headPitch
        case .headRoll: return 0.5 + 0.5 * expr.headTilt
        case .noseWrinkle: return expr.noseWrinkle
        case .cheekRaise: return expr.cheekRaise
        default: return latest[src] ?? 0
        }
    }

    static func expressionControl(for src: TrackingSourceID) -> ExpressionControl? {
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

    private func mappingSummary(for src: TrackingSourceID) -> String {
        if selectedTab == .midi {
            if let rule = output.rules.first(where: { $0.source == src && $0.enabled && $0.outputType != .disabled }) {
                return rule.summaryLabel
            }
            return "Unmapped"
        } else {
            guard let ctrl = Self.expressionControl(for: src) else { return "MIDI Only" }
            let target = Self.currentSynthTarget(for: ctrl, mapping: engine.gestureMapping)
            return target == .off ? "Unmapped" : target.rawValue
        }
    }

    static func currentSynthTarget(for control: ExpressionControl, mapping: GestureMappingConfig) -> GestureEffectTarget {
        switch control {
        case .smile: return mapping.smileTarget
        case .frown: return mapping.frownTarget
        case .mouth: return mapping.mouthOpenTarget
        case .leftBrow, .rightBrow: return mapping.browRaiseTarget
        case .leftEye, .rightEye: return mapping.eyeOpennessTarget
        case .headTiltLeft, .headTiltRight: return mapping.headTiltTarget
        case .reach: return mapping.reachTarget
        case .armSpread: return mapping.armSpreadTarget
        case .horizontal: return mapping.horizontalTarget
        }
    }

    private func badgeText(for region: FaceRegion) -> String {
        if selectedTab == .midi {
            if let rule = output.rules.first(where: { $0.enabled && $0.outputType != .disabled && region.availableControls.contains($0.source) }) {
                switch rule.outputType {
                case .cc: return "CC\(rule.midiNumber)"
                case .note: return rule.noteContinuous ? "NOTES" : ExternalOutputBridge.midiNoteName(rule.midiNumber)
                case .pitchBend: return "BEND"
                case .mpePitch: return "MPE"
                case .mpePressure: return "PRESS"
                case .mpeTimbre: return "CC74"
                case .channelPressure: return "AT"
                case .polyAftertouch: return "PAT"
                case .programChange: return "PC\(rule.midiNumber)"
                case .disabled: return ""
                }
            }
            return ""
        } else {
            for src in region.availableControls {
                if let ctrl = Self.expressionControl(for: src) {
                    let t = Self.currentSynthTarget(for: ctrl, mapping: engine.gestureMapping)
                    if t != .off { return t.rawValue.prefix(6).uppercased() }
                }
            }
            return ""
        }
    }
}

// MARK: - Dedicated Gesture Detail Screen (Live Solo MIDI + Quick Synth Presets + Calibration)

private struct GestureDetailMapperView: View {
    enum Mode: String, CaseIterable, Identifiable {
        case midi = "External MIDI / OSC"
        case synth = "Built-In Synth"
        var id: String { rawValue }
    }

    struct QuickPreset: Identifiable {
        let id: String
        let title: String
        let subtitle: String
        let outputType: MIDIOutputType
        let midiNumber: Int
        let noteContinuous: Bool
    }

    private static let quickPresets: [QuickPreset] = [
        QuickPreset(id: "cutoff", title: "Filter Cutoff", subtitle: "CC 74", outputType: .cc, midiNumber: 74, noteContinuous: false),
        QuickPreset(id: "reso", title: "Resonance", subtitle: "CC 71", outputType: .cc, midiNumber: 71, noteContinuous: false),
        QuickPreset(id: "notes", title: "Play Notes", subtitle: "Scale Sweep", outputType: .note, midiNumber: 48, noteContinuous: true),
        QuickPreset(id: "trig", title: "Trigger Note", subtitle: "Single C4", outputType: .note, midiNumber: 60, noteContinuous: false),
        QuickPreset(id: "bend", title: "Pitch Bend", subtitle: "Smooth Pitch", outputType: .pitchBend, midiNumber: 0, noteContinuous: false),
        QuickPreset(id: "mod", title: "Mod Wheel", subtitle: "CC 1", outputType: .cc, midiNumber: 1, noteContinuous: false),
        QuickPreset(id: "expr", title: "Expression", subtitle: "CC 11", outputType: .cc, midiNumber: 11, noteContinuous: false),
        QuickPreset(id: "vol", title: "Volume", subtitle: "CC 7", outputType: .cc, midiNumber: 7, noteContinuous: false),
        QuickPreset(id: "rev", title: "Reverb", subtitle: "CC 91", outputType: .cc, midiNumber: 91, noteContinuous: false),
        QuickPreset(id: "echo", title: "Echo / Delay", subtitle: "CC 94", outputType: .cc, midiNumber: 94, noteContinuous: false)
    ]

    @Environment(\.dismiss) private var dismiss
    @ObservedObject var engine: SpatialSoundscapeEngine
    @ObservedObject var output: ExternalOutputBridge

    let source: TrackingSourceID
    let accentColor: Color

    @State private var rule: MIDIMappingRule
    @State private var liveSoloEnabled: Bool = true
    @State private var showAdvanced: Bool = false
    @State private var savedBanner: String = ""

    let isMIDIMode: Bool

    init(
        engine: SpatialSoundscapeEngine,
        output: ExternalOutputBridge,
        source: TrackingSourceID,
        accentColor: Color,
        initialMode: Mode
    ) {
        _engine = ObservedObject(wrappedValue: engine)
        _output = ObservedObject(wrappedValue: output)
        self.source = source
        self.accentColor = accentColor
        self.isMIDIMode = (initialMode == .midi)

        if let existing = output.rules.first(where: { $0.source == source }) {
            _rule = State(initialValue: existing)
        } else {
            _rule = State(initialValue: MIDIMappingRule(
                enabled: false,
                source: source,
                outputType: .cc,
                channel: 1,
                midiNumber: source.defaultMIDINumber
            ))
        }
    }

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 14) {
                liveCalibrationCard

                if isMIDIMode {
                    midiSoloAndLearnCard
                    quickSynthControlsCard
                    midiChannelAndDetailCard
                    advancedShapingCard
                } else {
                    synthControlCard
                }
            }
            .padding(16)
        }
        .background(Color(red: 0.02, green: 0.025, blue: 0.055))
        .navigationTitle(source.displayName)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if isMIDIMode {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        saveRuleAndClose()
                    }
                    .fontWeight(.black)
                    .foregroundStyle(.cyan)
                }
            }
        }
        .onAppear {
            syncLiveSolo()
        }
        .onChange(of: rule) { _, _ in
            syncLiveSolo()
        }
        .onChange(of: liveSoloEnabled) { _, _ in
            syncLiveSolo()
        }
        .onDisappear {
            output.isolatedPreviewRule = nil
        }
    }

    private func syncLiveSolo() {
        if isMIDIMode && liveSoloEnabled && rule.enabled && rule.outputType != .disabled {
            output.isolatedPreviewRule = rule
        } else {
            output.isolatedPreviewRule = nil
        }
    }

    private func saveRuleAndClose() {
        output.updateRule(rule)
        output.isolatedPreviewRule = nil
        savedBanner = "Saved \(rule.summaryLabel)"
        dismiss()
    }

    // MARK: - Live Meter + Calibration

    private var liveCalibrationCard: some View {
        let norm = FaceMapperSheet.normalizedLiveValue(
            for: source,
            expr: engine.expressionState,
            latest: output.latestTrackingValues
        )
        let expControl = FaceMapperSheet.expressionControl(for: source)
        let rawVal = expControl.flatMap { engine.currentRawExpressionValue(for: $0) }

        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("LIVE SENSOR & CALIBRATION")
                    .font(.system(size: 10, weight: .black, design: .monospaced))
                    .foregroundStyle(accentColor)
                Spacer()
                Text("\(Int((norm * 100).rounded()))%")
                    .font(.system(size: 13, weight: .black, design: .monospaced))
                    .foregroundStyle(.mint)
            }

            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.12))
                    Capsule()
                        .fill(accentColor)
                        .frame(width: g.size.width * CGFloat(max(Float(0.02), min(Float(1.0), norm))))
                }
            }
            .frame(height: 10)

            if let expControl {
                HStack(spacing: 8) {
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
                        engine.calibrationFeedback = "Reset \(expControl.rawValue)"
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
        .padding(12)
        .background(Color.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 13))
    }

    // MARK: - Live Solo + Isolated MIDI Learn

    private var midiSoloAndLearnCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Toggle("LIVE SOLO THIS GESTURE", isOn: $liveSoloEnabled)
                    .font(.system(size: 11, weight: .black, design: .monospaced))
                    .tint(.mint)
            }
            Text("Mutes all other gestures while you are on this screen so you hear and learn ONLY \(source.displayName).")
                .font(.system(size: 10))
                .foregroundStyle(.white.opacity(0.68))

            if !output.midiEnabled && !output.oscEnabled {
                Button {
                    output.midiEnabled = true
                } label: {
                    Label("MIDI & OSC are OFF — Tap to Enable MIDI", systemImage: "bolt.slash.fill")
                        .font(.system(size: 11, weight: .bold, design: .monospaced))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                }
                .buttonStyle(.borderedProminent)
                .tint(.orange)
            }

            HStack(spacing: 8) {
                Button {
                    output.sendLearnPulse(for: rule)
                    savedBanner = "Sent isolated Learn pulse: \(rule.summaryLabel)"
                } label: {
                    Label("SEND MIDI LEARN", systemImage: "antenna.radiowaves.left.and.right")
                        .font(.system(size: 11, weight: .black, design: .monospaced))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                }
                .buttonStyle(.borderedProminent)
                .tint(.cyan)
                .disabled(rule.outputType == .disabled)

                Button {
                    output.updateRule(rule)
                    savedBanner = "Saved \(rule.summaryLabel)"
                } label: {
                    Text("SAVE")
                        .font(.system(size: 11, weight: .black, design: .monospaced))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 9)
                }
                .buttonStyle(.borderedProminent)
                .tint(.mint)
            }

            Text("Surge XT tip: Right-click Filter Cutoff or Resonance → MIDI Learn → tap SEND MIDI LEARN above.")
                .font(.system(size: 10))
                .foregroundStyle(.cyan.opacity(0.85))

            if !output.activeLearnLabel.isEmpty {
                Text(output.activeLearnLabel)
                    .font(.system(size: 10, weight: .black, design: .monospaced))
                    .foregroundStyle(.yellow)
            } else if !savedBanner.isEmpty {
                Text(savedBanner)
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundStyle(.mint)
            }
        }
        .padding(12)
        .background(Color.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 13))
    }

    // MARK: - 1-Tap Quick Synth Controls

    private var quickSynthControlsCard: some View {
        let columns = [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)]
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("WHAT SHOULD THIS GESTURE CONTROL?")
                    .font(.system(size: 10, weight: .black, design: .monospaced))
                    .foregroundStyle(.cyan)
                Spacer()
                Text(rule.summaryLabel)
                    .font(.system(size: 9, weight: .bold, design: .monospaced))
                    .foregroundStyle(.mint)
                    .lineLimit(1)
            }

            LazyVGrid(columns: columns, spacing: 8) {
                ForEach(Self.quickPresets) { preset in
                    let isSelected = isPresetSelected(preset)
                    Button {
                        applyPreset(preset)
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(preset.title)
                                .font(.system(size: 11, weight: .bold, design: .rounded))
                                .lineLimit(1)
                            Text(preset.subtitle)
                                .font(.system(size: 9, weight: .bold, design: .monospaced))
                                .opacity(0.78)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                        .foregroundStyle(isSelected ? .black : .white)
                        .background(isSelected ? accentColor : Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
                        .overlay(
                            RoundedRectangle(cornerRadius: 10)
                                .stroke(isSelected ? Color.white : Color.white.opacity(0.12), lineWidth: isSelected ? 1.4 : 0.6)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(12)
        .background(Color.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 13))
    }

    private func isPresetSelected(_ p: QuickPreset) -> Bool {
        if rule.outputType != p.outputType { return false }
        switch p.outputType {
        case .cc: return rule.midiNumber == p.midiNumber
        case .note: return rule.noteContinuous == p.noteContinuous
        case .pitchBend: return true
        default: return false
        }
    }

    private func applyPreset(_ p: QuickPreset) {
        rule.enabled = true
        rule.outputType = p.outputType
        rule.midiNumber = p.midiNumber
        rule.noteContinuous = p.noteContinuous
        if p.outputType == .note && p.noteContinuous {
            rule.noteHigh = max(rule.midiNumber + 24, 72)
            rule.triggerThreshold = 0.15
        }
        output.updateRule(rule)
        savedBanner = "Active: \(rule.summaryLabel)"
    }

    // MARK: - Channel, CC # & Note Detail

    private var midiChannelAndDetailCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Toggle("Rule Enabled", isOn: $rule.enabled)
                .font(.system(size: 12, weight: .bold))
                .tint(.mint)

            Stepper("MIDI Channel: \(rule.channel)", value: $rule.channel, in: 1...16)
                .font(.system(size: 12, weight: .semibold, design: .monospaced))

            if rule.outputType == .cc {
                let ccTitle = ExternalOutputBridge.friendlyCCName(rule.midiNumber)
                    .map { "CC \(rule.midiNumber) · \($0)" } ?? "CC \(rule.midiNumber)"
                Stepper(ccTitle, value: $rule.midiNumber, in: 0...127)
                    .font(.system(size: 12, weight: .semibold, design: .monospaced))
                Slider(value: Binding(
                    get: { Double(rule.midiNumber) },
                    set: { rule.midiNumber = Int($0.rounded()) }
                ), in: 0...127, step: 1)
                .tint(.cyan)
            } else if rule.outputType == .note {
                Toggle("Continuous Scale Sweep", isOn: $rule.noteContinuous)
                    .font(.system(size: 12, weight: .semibold))
                    .tint(.cyan)
                if rule.noteContinuous {
                    Text("SCALE")
                        .font(.system(size: 10, weight: .black, design: .monospaced))
                        .foregroundStyle(.cyan)
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)], spacing: 6) {
                        ForEach(MusicalScale.allCases) { sc in
                            let active = rule.noteScale == sc
                            Button {
                                rule.noteScale = sc
                                output.updateRule(rule)
                            } label: {
                                Text(sc.rawValue)
                                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.75)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 7)
                                    .foregroundStyle(active ? .black : .white)
                                    .background(active ? Color.cyan : Color.white.opacity(0.09), in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    Stepper("Low Note: \(ExternalOutputBridge.midiNoteName(rule.midiNumber))", value: $rule.midiNumber, in: 0...127)
                        .font(.system(size: 11, design: .monospaced))
                    Stepper("High Note: \(ExternalOutputBridge.midiNoteName(rule.noteHigh))", value: $rule.noteHigh, in: 0...127)
                        .font(.system(size: 11, design: .monospaced))
                } else {
                    Stepper("Trigger Note: \(ExternalOutputBridge.midiNoteName(rule.midiNumber))", value: $rule.midiNumber, in: 0...127)
                        .font(.system(size: 11, design: .monospaced))
                }
                Stepper("Velocity: \(rule.noteVelocity)", value: $rule.noteVelocity, in: 1...127)
                    .font(.system(size: 11, design: .monospaced))
                sliderRow("Trigger Threshold", value: $rule.triggerThreshold, range: 0.05...0.95)
            }

            if output.rules.contains(where: { $0.id == rule.id }) {
                Button("Remove This MIDI Rule", role: .destructive) {
                    output.deleteRule(id: rule.id)
                    output.isolatedPreviewRule = nil
                    dismiss()
                }
                .font(.system(size: 11, weight: .bold, design: .monospaced))
                .padding(.top, 4)
            }
        }
        .padding(12)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.white.opacity(0.14), lineWidth: 0.8))
    }

    // MARK: - Advanced MIDI Types & Shaping

    private var advancedShapingCard: some View {
        DisclosureGroup("ADVANCED MIDI TYPE & SHAPING", isExpanded: $showAdvanced) {
            VStack(alignment: .leading, spacing: 10) {
                Text("MIDI TYPE")
                    .font(.system(size: 10, weight: .black, design: .monospaced))
                    .foregroundStyle(.cyan)
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)], spacing: 6) {
                    ForEach(MIDIOutputType.allCases) { t in
                        let active = rule.outputType == t
                        Button {
                            rule.outputType = t
                            output.updateRule(rule)
                        } label: {
                            Text(t.rawValue)
                                .font(.system(size: 10, weight: .bold, design: .monospaced))
                                .lineLimit(1)
                                .minimumScaleFactor(0.75)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 7)
                                .foregroundStyle(active ? .black : .white)
                                .background(active ? Color.cyan : Color.white.opacity(0.09), in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }

                Text("RESPONSE CURVE")
                    .font(.system(size: 10, weight: .black, design: .monospaced))
                    .foregroundStyle(.mint)
                HStack(spacing: 6) {
                    ForEach(MappingCurve.allCases) { c in
                        let active = rule.curve == c
                        Button {
                            rule.curve = c
                            output.updateRule(rule)
                        } label: {
                            Text(c.rawValue)
                                .font(.system(size: 9, weight: .bold, design: .monospaced))
                                .lineLimit(1)
                                .minimumScaleFactor(0.7)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 7)
                                .foregroundStyle(active ? .black : .white)
                                .background(active ? Color.mint : Color.white.opacity(0.09), in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }

                Toggle("Invert Output", isOn: $rule.inverted)
                    .font(.system(size: 12, weight: .semibold))
                    .tint(.cyan)

                sliderRow("Scale", value: $rule.scale, range: 0.25...3.0)
                sliderRow("Dead Zone", value: $rule.deadZone, range: 0.0...0.35)
                sliderRow("Smoothing", value: $rule.smoothing, range: 0.0...0.92)
                sliderRow("Min", value: $rule.minValue, range: 0.0...0.95)
                sliderRow("Max", value: $rule.maxValue, range: 0.05...1.0)
            }
            .padding(.top, 8)
        }
        .font(.system(size: 10, weight: .black, design: .monospaced))
        .tint(.cyan)
        .padding(12)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.white.opacity(0.14), lineWidth: 0.8))
    }

    // MARK: - Built-in Synth Mapping Card (Frosted Glass Tap Grids — Zero Broken Dropdowns)

    @ViewBuilder
    private var synthControlCard: some View {
        if let expControl = FaceMapperSheet.expressionControl(for: source) {
            let currentTarget = FaceMapperSheet.currentSynthTarget(for: expControl, mapping: engine.gestureMapping)
            let currentDest = engine.gestureMapping.soundDestination(for: expControl)
            let cols = [GridItem(.flexible(), spacing: 7), GridItem(.flexible(), spacing: 7)]

            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("SYNTH PARAMETER")
                        .font(.system(size: 10, weight: .black, design: .monospaced))
                        .foregroundStyle(.cyan)
                    Spacer()
                    Text(currentTarget.rawValue.uppercased())
                        .font(.system(size: 10, weight: .black, design: .monospaced))
                        .foregroundStyle(accentColor)
                }

                LazyVGrid(columns: cols, spacing: 7) {
                    ForEach(GestureEffectTarget.allCases) { target in
                        let active = currentTarget == target
                        Button {
                            engine.setGestureTarget(target, for: expControl)
                        } label: {
                            Text(target.rawValue)
                                .font(.system(size: 11, weight: .bold, design: .rounded))
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 9)
                                .foregroundStyle(active ? .black : .white)
                                .background(active ? accentColor : Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 10)
                                        .stroke(active ? Color.white : Color.white.opacity(0.14), lineWidth: active ? 1.4 : 0.7)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }

                Divider().background(Color.white.opacity(0.15))

                HStack {
                    Text("AFFECTS SOUND")
                        .font(.system(size: 10, weight: .black, design: .monospaced))
                        .foregroundStyle(.mint)
                    Spacer()
                    Text(currentDest.rawValue.uppercased())
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .foregroundStyle(.mint)
                }

                HStack(spacing: 6) {
                    ForEach(SoundDestination.allCases) { dest in
                        let active = currentDest == dest
                        Button {
                            engine.setGestureSoundDestination(dest, for: expControl)
                        } label: {
                            Text(dest == .all ? "All" : dest.rawValue.replacingOccurrences(of: "Sound ", with: "S"))
                                .font(.system(size: 10, weight: .black, design: .monospaced))
                                .lineLimit(1)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 8)
                                .foregroundStyle(active ? .black : .white)
                                .background(active ? Color.mint : Color.white.opacity(0.08), in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(12)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.cyan.opacity(0.24), lineWidth: 0.9))
        }
    }

    private func sliderRow(_ title: String, value: Binding<Float>, range: ClosedRange<Float>) -> some View {
        HStack {
            Text(title)
                .font(.system(size: 11, design: .monospaced))
            Slider(value: value, in: range).tint(.mint)
            Text(String(format: "%.2f", value.wrappedValue))
                .font(.system(size: 11, design: .monospaced))
                .frame(width: 40, alignment: .trailing)
        }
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
}
