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
    @State private var synthPickerControl: ExpressionControl? = nil
    @State private var synthPickerHandKind: Int? = nil // 0 = fingers, 1 = handSize, 2 = twoHandSpread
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
                        } else if !isSynthOnly && selectedTab == .midi {
                            MIDIRowTableSection(engine: engine, output: output)
                        } else {
                            synthOneRowGestureList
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
            .sheet(item: $synthPickerControl) { ctrl in
                SynthEffectPickerSheet(
                    title: ctrl.rawValue,
                    current: Self.currentSynthTarget(for: ctrl, mapping: engine.gestureMapping)
                ) { next in
                    engine.setGestureTarget(next, for: ctrl)
                    synthPickerControl = nil
                }
            }
            .sheet(isPresented: Binding(
                get: { synthPickerHandKind != nil },
                set: { if !$0 { synthPickerHandKind = nil } }
            )) {
                let kind = synthPickerHandKind ?? 0
                let title = kind == 0 ? "Fist / Fingers" : (kind == 1 ? "Hand Size" : "Two-Hand Spread")
                let cur = kind == 0
                    ? engine.gestureMapping.fingerCountTarget
                    : (kind == 1 ? engine.gestureMapping.handSizeTarget : engine.gestureMapping.twoHandSpreadTarget)
                SynthEffectPickerSheet(title: title, current: cur) { next in
                    if kind == 0 { engine.gestureMapping.fingerCountTarget = next }
                    else if kind == 1 { engine.gestureMapping.handSizeTarget = next }
                    else { engine.gestureMapping.twoHandSpreadTarget = next }
                    synthPickerHandKind = nil
                }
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
            switch region {
            case .brows: return [.eyebrowRaiseLeft, .eyebrowRaiseRight]
            case .eyes: return [.eyeOpenLeft, .eyeOpenRight]
            case .head: return [.headRoll]
            case .cheeks: return [.smile, .frown]
            case .mouth: return [.mouthOpen, .smile, .frown]
            case .nose: return []
            }
        }
        return region.availableControls
    }

    private var synthOneRowGestureList: some View {
        let faceRows: [(String, ExpressionControl, Float)] = [
            ("Mouth Size", .mouth, engine.expressionState.mouthOpenAmount),
            ("Smile", .smile, engine.expressionState.smileAmount),
            ("Frown", .frown, engine.expressionState.frownAmount),
            ("Left Brow", .leftBrow, engine.expressionState.leftBrowRaise),
            ("Right Brow", .rightBrow, engine.expressionState.rightBrowRaise),
            ("Left Eye", .leftEye, engine.expressionState.leftEyeOpenness),
            ("Right Eye", .rightEye, engine.expressionState.rightEyeOpenness),
            ("Head Tilt", .headTiltRight, 0.5 + 0.5 * engine.expressionState.headTilt)
        ]

        return VStack(alignment: .leading, spacing: 8) {
            Text("FACE GESTURES · 1 ROW EACH (SYNTH ONLY)")
                .font(.system(size: 10, weight: .black, design: .monospaced))
                .foregroundStyle(.cyan)

            ForEach(faceRows, id: \.0) { label, control, liveVal in
                let current = Self.currentSynthTarget(for: control, mapping: engine.gestureMapping)
                synthSingleRow(
                    title: label,
                    liveValue: liveVal,
                    current: current
                ) {
                    synthPickerControl = control
                }
            }

            Text("HAND GESTURES")
                .font(.system(size: 10, weight: .black, design: .monospaced))
                .foregroundStyle(.mint)
                .padding(.top, 6)

            synthSingleRow(
                title: "Fist / Fingers (\(engine.handSnapshot.primaryHand.fingerCount))",
                liveValue: Float(engine.handSnapshot.primaryHand.fingerCount) / 5.0,
                current: engine.gestureMapping.fingerCountTarget
            ) { synthPickerHandKind = 0 }

            synthSingleRow(
                title: "Hand Size",
                liveValue: engine.handSnapshot.primaryHand.handSize,
                current: engine.gestureMapping.handSizeTarget
            ) { synthPickerHandKind = 1 }

            synthSingleRow(
                title: "Two-Hand Spread",
                liveValue: engine.handSnapshot.twoHandSpread,
                current: engine.gestureMapping.twoHandSpreadTarget
            ) { synthPickerHandKind = 2 }
        }
    }

    private func synthSingleRow(
        title: String,
        liveValue: Float,
        current: GestureEffectTarget,
        onTap: @escaping () -> Void
    ) -> some View {
        let clamped = max(Float(0), min(Float(1), liveValue))
        return HStack(spacing: 8) {
            Text(title)
                .font(.system(size: 11, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(width: 96, alignment: .leading)

            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.10))
                    Capsule()
                        .fill(current == .off ? Color.white.opacity(0.3) : Color.cyan)
                        .frame(width: max(2, g.size.width * CGFloat(clamped)))
                }
            }
            .frame(height: 8)

            Button(action: onTap) {
                HStack(spacing: 3) {
                    Text(current.rawValue)
                        .font(.system(size: 10, weight: .black, design: .monospaced))
                        .lineLimit(1)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 8, weight: .bold))
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
                .background(current == .off ? Color.white.opacity(0.08) : Color.cyan.opacity(0.22), in: Capsule())
                .foregroundStyle(current == .off ? .white.opacity(0.65) : .cyan)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 11))
        .overlay(
            RoundedRectangle(cornerRadius: 11)
                .stroke(current == .off ? Color.white.opacity(0.12) : Color.cyan.opacity(0.32), lineWidth: 0.8)
        )
    }

    private var synthHandGesturesCard: some View {
        let targets: [GestureEffectTarget] = [.off, .filterCutoff, .resonance, .pitch, .echo, .reverb, .volume, .arpSpeed]
        return VStack(alignment: .leading, spacing: 10) {
            Text("HAND GESTURES (THEREMIN & FACE)")
                .font(.system(size: 10, weight: .black, design: .monospaced))
                .foregroundStyle(.mint)

            handTargetRow(
                title: "Fist / Fingers (\(engine.handSnapshot.primaryHand.fingerCount))",
                current: engine.gestureMapping.fingerCountTarget,
                options: targets
            ) { engine.gestureMapping.fingerCountTarget = $0 }

            handTargetRow(
                title: "Hand Size",
                current: engine.gestureMapping.handSizeTarget,
                options: targets
            ) { engine.gestureMapping.handSizeTarget = $0 }

            handTargetRow(
                title: "Two-Hand Spread",
                current: engine.gestureMapping.twoHandSpreadTarget,
                options: targets
            ) { engine.gestureMapping.twoHandSpreadTarget = $0 }
        }
        .padding(12)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.mint.opacity(0.24), lineWidth: 0.8))
    }

    private func handTargetRow(
        title: String,
        current: GestureEffectTarget,
        options: [GestureEffectTarget],
        onSelect: @escaping (GestureEffectTarget) -> Void
    ) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(title)
                    .font(.system(size: 11, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                Spacer()
                Text(current.rawValue)
                    .font(.system(size: 10, weight: .black, design: .monospaced))
                    .foregroundStyle(current == .off ? .white.opacity(0.45) : .mint)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 5) {
                    ForEach(options) { t in
                        let active = current == t
                        Button {
                            onSelect(t)
                        } label: {
                            Text(t.rawValue)
                                .font(.system(size: 9, weight: .bold, design: .monospaced))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 5)
                                .background(active ? Color.mint : Color.white.opacity(0.08), in: Capsule())
                                .foregroundStyle(active ? .black : .white)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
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
        case .leftBrow: return mapping.effectiveLeftBrowTarget()
        case .rightBrow: return mapping.effectiveRightBrowTarget()
        case .leftEye: return mapping.effectiveLeftEyeTarget()
        case .rightEye: return mapping.effectiveRightEyeTarget()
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
            output.stopTrainingSweep()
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

// MARK: - 1-Row-Per-Gesture MIDI Table (Live Value + Draggable Max Cap + Message + Channel + Train + Live Msg)

private struct MIDIRowTableSection: View {
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @ObservedObject var engine: SpatialSoundscapeEngine
    @ObservedObject var output: ExternalOutputBridge

    @State private var trainingSource: TrackingSourceID? = nil
    @State private var messageSheetSource: TrackingSourceID? = nil
    @State private var channelSheetSource: TrackingSourceID? = nil
    @State private var showDialsMode: Bool = false
    @State private var showAddControlSheet: Bool = false
    @State private var showSetupsSheet: Bool = false

    private static let allRowSources: [TrackingSourceID] = [
        .mouthOpen, .smile, .frown,
        .eyebrowRaiseLeft, .eyebrowRaiseRight,
        .eyeOpenLeft, .blinkLeft, .eyeOpenRight, .blinkRight,
        .headPitch, .headYaw, .headRoll,
        .noseWrinkle, .cheekRaise,
        .handDistance, .handHeight, .handFingers, .handSize, .leftHandHeight, .rightHandHeight, .twoHandSpread,
        .leftArm, .rightArm, .leftLeg, .rightLeg, .leftStomp, .rightStomp, .lidarMotion
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            // 19-inch Studio Rack Header Strip
            VStack(spacing: 8) {
                HStack(spacing: 6) {
                    rackScrew
                    Circle()
                        .fill(output.midiEnabled || output.oscEnabled ? Color.mint : Color.orange)
                        .frame(width: 7, height: 7)
                        .shadow(color: (output.midiEnabled || output.oscEnabled ? Color.mint : Color.orange).opacity(0.9), radius: 4)
                    Text("MIDI CONTROL RACK")
                        .font(.system(size: 10, weight: .black, design: .monospaced))
                        .tracking(1.1)
                        .foregroundStyle(.white.opacity(0.88))
                    Spacer()
                    Text("\(output.rules.filter(\.enabled).count) PATCHED · \(output.outputRateHz)Hz")
                        .font(.system(size: 9, weight: .bold, design: .monospaced))
                        .foregroundStyle(.mint)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(Color.black.opacity(0.72), in: RoundedRectangle(cornerRadius: 4))
                        .overlay(RoundedRectangle(cornerRadius: 4).stroke(Color.mint.opacity(0.28), lineWidth: 0.7))
                    rackScrew
                }

                HStack(spacing: 6) {
                    Button {
                        withAnimation(.easeInOut(duration: 0.16)) { showDialsMode.toggle() }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: showDialsMode ? "dial.high.fill" : "slider.horizontal.3")
                                .font(.system(size: 10, weight: .bold))
                            Text(showDialsMode ? "RACK KNOBS" : "MIXER STRIPS")
                                .font(.system(size: 9, weight: .black, design: .monospaced))
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 7)
                        .background(showDialsMode ? Color.cyan.opacity(0.28) : Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(showDialsMode ? Color.cyan : Color.white.opacity(0.22), lineWidth: 1))
                        .foregroundStyle(showDialsMode ? .cyan : .white)
                    }
                    .buttonStyle(.plain)

                    Button {
                        showAddControlSheet = true
                    } label: {
                        Text("+ MODULE")
                            .font(.system(size: 9, weight: .black, design: .monospaced))
                            .padding(.horizontal, 9)
                            .padding(.vertical, 7)
                            .background(Color.mint.opacity(0.18), in: RoundedRectangle(cornerRadius: 6))
                            .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.mint.opacity(0.55), lineWidth: 1))
                            .foregroundStyle(.mint)
                    }
                    .buttonStyle(.plain)

                    Button {
                        showSetupsSheet = true
                    } label: {
                        Text("PATCHES")
                            .font(.system(size: 9, weight: .black, design: .monospaced))
                            .padding(.horizontal, 9)
                            .padding(.vertical, 7)
                            .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
                            .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.white.opacity(0.22), lineWidth: 1))
                            .foregroundStyle(.white.opacity(0.9))
                    }
                    .buttonStyle(.plain)

                    Spacer()

                    if trainingSource != nil {
                        Button("EXIT SOLO") {
                            trainingSource = nil
                            output.stopTrainingSweep()
                        }
                        .font(.system(size: 9, weight: .black, design: .monospaced))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 7)
                        .background(Color.yellow, in: RoundedRectangle(cornerRadius: 6))
                        .foregroundStyle(.black)
                    }
                }
            }
            .padding(9)
            .background(
                LinearGradient(
                    colors: [Color(red: 0.11, green: 0.12, blue: 0.15), Color(red: 0.05, green: 0.055, blue: 0.075)],
                    startPoint: .top,
                    endPoint: .bottom
                ),
                in: RoundedRectangle(cornerRadius: 9)
            )
            .overlay(RoundedRectangle(cornerRadius: 9).stroke(Color.white.opacity(0.18), lineWidth: 1))

            if !output.activeLearnLabel.isEmpty {
                Text(output.activeLearnLabel)
                    .font(.system(size: 10, weight: .black, design: .monospaced))
                    .foregroundStyle(.yellow)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.yellow.opacity(0.14), in: RoundedRectangle(cornerRadius: 8))
            }

            if showDialsMode {
                liveSynthDialsBoard
            } else {
                ForEach(Self.allRowSources) { src in
                    gestureMIDIRow(for: src)
                }
            }

            HStack(spacing: 10) {
                Button("Reset to 1 Starter") {
                    trainingSource = nil
                    output.isolatedPreviewRule = nil
                    output.clearAllRules()
                    output.addRule(MIDIMappingRule(
                        source: .mouthOpen,
                        outputType: .note,
                        channel: 1,
                        midiNumber: 48,
                        noteHigh: 72,
                        noteContinuous: true,
                        noteVelocity: 100,
                        noteScale: .pentatonic,
                        triggerThreshold: 0.12
                    ))
                }
                .font(.system(size: 10, weight: .bold, design: .monospaced))
                .foregroundStyle(.cyan)
                Spacer()
                Button("Clear All", role: .destructive) {
                    trainingSource = nil
                    output.isolatedPreviewRule = nil
                    output.clearAllRules()
                }
                .font(.system(size: 10, weight: .bold, design: .monospaced))
            }
            .padding(.top, 6)
        }
        .sheet(isPresented: $showAddControlSheet) {
            MIDIAddControlSheet(
                onAdd: { newRule in
                    output.replaceRule(for: newRule.source, with: newRule)
                    showAddControlSheet = false
                }
            )
            .presentationDetents([.large])
            .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showSetupsSheet) {
            MIDISetupsSheet(output: output)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
        .sheet(item: $messageSheetSource) { src in
            MIDIMessagePickerSheet(
                source: src,
                currentRule: ruleFor(src),
                onApply: { updated in
                    output.replaceRule(for: src, with: updated)
                    if trainingSource == src {
                        output.isolatedPreviewRule = updated.enabled && updated.outputType != .disabled ? updated : nil
                    }
                    messageSheetSource = nil
                }
            )
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
        .sheet(item: $channelSheetSource) { src in
            MIDIChannelPickerSheet(
                source: src,
                currentChannel: ruleFor(src).channel,
                onSelect: { ch in
                    var r = ruleFor(src)
                    r.channel = ch
                    if !r.enabled && r.outputType == .disabled {
                        r.enabled = true
                        r.outputType = .cc
                        r.midiNumber = src.defaultMIDINumber
                    }
                    output.replaceRule(for: src, with: r)
                    if trainingSource == src {
                        output.isolatedPreviewRule = r
                    }
                    channelSheetSource = nil
                }
            )
            .presentationDetents([.fraction(0.42)])
            .presentationDragIndicator(.visible)
        }
        .onDisappear {
            trainingSource = nil
            output.stopTrainingSweep()
        }
    }

    private func ruleFor(_ src: TrackingSourceID) -> MIDIMappingRule {
        if let existing = output.rules.first(where: { $0.source == src }) {
            return existing
        }
        return MIDIMappingRule(
            enabled: false,
            source: src,
            outputType: .disabled,
            channel: 1,
            midiNumber: src.defaultMIDINumber
        )
    }

    private func gestureMIDIRow(for src: TrackingSourceID) -> some View {
        let rule = ruleFor(src)
        let isActive = rule.enabled && rule.outputType != .disabled
        let isTraining = trainingSource == src
        let liveNorm = FaceMapperSheet.normalizedLiveValue(
            for: src,
            expr: engine.expressionState,
            latest: output.latestTrackingValues
        )
        let liveMsg = isActive ? (output.liveRuleMessages[src] ?? "Ch\(rule.channel) \(compactShortRule(rule))") : "OFF"
        let maxCap = max(Float(0.05), min(Float(1.0), rule.maxValue))

        // Strictly ONE single horizontal row per gesture — no wrapping, no cut-off labels
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 7) {
                Text(src.displayName)
                    .font(.system(size: 11, weight: .bold, design: .rounded))
                    .foregroundStyle(isActive ? .white : .white.opacity(0.65))
                    .fixedSize(horizontal: true, vertical: false)
                    .frame(minWidth: 108, alignment: .leading)

                // Live gesture meter + draggable MAX output cap slider directly on the bar
                GeometryReader { g in
                    let w = max(1, g.size.width)
                    let liveW = w * CGFloat(max(0, min(1, liveNorm)))
                    let capX = w * CGFloat(maxCap)
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(Color.white.opacity(0.10))
                            .frame(height: 10)
                        Capsule()
                            .fill(isTraining ? Color.yellow.opacity(0.85) : (isActive ? Color.cyan.opacity(0.75) : Color.white.opacity(0.28)))
                            .frame(width: min(liveW, capX), height: 10)
                        RoundedRectangle(cornerRadius: 2)
                            .fill(Color.mint)
                            .frame(width: 6, height: 16)
                            .offset(x: max(0, min(w - 6, capX - 3)))
                    }
                    .frame(height: 22)
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { val in
                                let frac = Float(max(0.05, min(1.0, val.location.x / w)))
                                var updated = rule
                                updated.maxValue = frac
                                if !updated.enabled && updated.outputType == .disabled {
                                    updated.enabled = true
                                    updated.outputType = .cc
                                    updated.midiNumber = src.defaultMIDINumber
                                }
                                output.replaceRule(for: src, with: updated)
                                if trainingSource == src {
                                    output.isolatedPreviewRule = updated
                                }
                            }
                    )
                }
                .frame(width: 96, height: 22)

                Text("\(Int((maxCap * 100).rounded()))%")
                    .font(.system(size: 9, weight: .bold, design: .monospaced))
                    .foregroundStyle(.mint)
                    .frame(width: 28, alignment: .trailing)

                Button {
                    messageSheetSource = src
                } label: {
                    HStack(spacing: 3) {
                        Text(compactShortRule(rule))
                            .font(.system(size: 10, weight: .black, design: .monospaced))
                            .fixedSize(horizontal: true, vertical: false)
                        Image(systemName: "chevron.down")
                            .font(.system(size: 7, weight: .bold))
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(isActive ? Color.cyan.opacity(0.22) : Color.white.opacity(0.08), in: Capsule())
                    .foregroundStyle(isActive ? .cyan : .white.opacity(0.70))
                }
                .buttonStyle(.plain)

                Button {
                    channelSheetSource = src
                } label: {
                    Text("Ch \(rule.channel)")
                        .font(.system(size: 10, weight: .black, design: .monospaced))
                        .fixedSize(horizontal: true, vertical: false)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(Color.white.opacity(0.12), in: Capsule())
                        .foregroundStyle(.white)
                }
                .buttonStyle(.plain)

                Button {
                    toggleTrain(for: src, rule: rule)
                } label: {
                    Text(isTraining ? "SOLO ●" : "SOLO")
                        .font(.system(size: 10, weight: .black, design: .monospaced))
                        .fixedSize(horizontal: true, vertical: false)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(isTraining ? Color.yellow : Color.mint.opacity(0.20), in: Capsule())
                        .foregroundStyle(isTraining ? .black : .mint)
                }
                .buttonStyle(.plain)

                Text(liveMsg)
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .fixedSize(horizontal: true, vertical: false)
                    .foregroundStyle(isTraining ? .yellow : (isActive ? .mint : .white.opacity(0.4)))
                    .padding(.trailing, 4)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(
            LinearGradient(
                colors: [Color(red: 0.085, green: 0.095, blue: 0.125), Color(red: 0.045, green: 0.05, blue: 0.07)],
                startPoint: .top,
                endPoint: .bottom
            ),
            in: RoundedRectangle(cornerRadius: 7)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 7)
                .stroke(isTraining ? Color.yellow.opacity(0.90) : (isActive ? Color.cyan.opacity(0.35) : Color.white.opacity(0.12)), lineWidth: isTraining ? 1.5 : 0.9)
        )
    }

    private var rackScrew: some View {
        ZStack {
            Circle()
                .fill(LinearGradient(colors: [Color(white: 0.34), Color(white: 0.14)], startPoint: .topLeading, endPoint: .bottomTrailing))
                .frame(width: 9, height: 9)
            Rectangle()
                .fill(Color.black.opacity(0.75))
                .frame(width: 6, height: 1.2)
                .rotationEffect(.degrees(-35))
        }
    }

    private var liveSynthDialsBoard: some View {
        let activeRules = output.rules.filter { $0.enabled && $0.outputType != .disabled }
        let colCount = verticalSizeClass == .compact ? 4 : 2
        let cols = Array(repeating: GridItem(.flexible(), spacing: 10), count: colCount)

        return Group {
            if activeRules.isEmpty {
                VStack(spacing: 8) {
                    Text("No active MIDI controls yet.")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(.white.opacity(0.75))
                    Text("Tap + CONTROL above to add a Filter Cutoff, Resonance, Pitch, or Custom Channel/CC dial.")
                        .font(.system(size: 10))
                        .foregroundStyle(.white.opacity(0.55))
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(20)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14))
            } else {
                LazyVGrid(columns: cols, spacing: 10) {
                    ForEach(activeRules) { rule in
                        synthDialCard(for: rule)
                    }
                }
            }
        }
    }

    private func synthDialCard(for rule: MIDIMappingRule) -> some View {
        let liveNorm = FaceMapperSheet.normalizedLiveValue(
            for: rule.source,
            expr: engine.expressionState,
            latest: output.latestTrackingValues
        )
        let capped = max(Float(0), min(Float(1), liveNorm * rule.maxValue))
        let isTraining = trainingSource == rule.source
        let ledColor: Color = isTraining ? .yellow : (rule.enabled ? .mint : .white.opacity(0.25))
        let angleDeg = -135.0 + Double(capped) * 270.0

        return VStack(spacing: 8) {
            // Hardware panel label + status LED
            HStack(spacing: 5) {
                Circle()
                    .fill(ledColor)
                    .frame(width: 6, height: 6)
                    .shadow(color: ledColor.opacity(0.8), radius: 3)
                Text(compactShortRule(rule).uppercased())
                    .font(.system(size: 9, weight: .black, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.92))
                    .lineLimit(1)
                Spacer(minLength: 0)
                Text("CH\(rule.channel)")
                    .font(.system(size: 8, weight: .bold, design: .monospaced))
                    .foregroundStyle(.cyan)
            }

            // Hardware rotary knob with metallic cap & rotating pointer needle
            ZStack {
                Circle()
                    .trim(from: 0.125, to: 0.875)
                    .stroke(Color.white.opacity(0.14), style: StrokeStyle(lineWidth: 4, lineCap: .butt, dash: [2, 3]))
                    .rotationEffect(.degrees(90))
                    .frame(width: 74, height: 74)
                Circle()
                    .trim(from: 0.125, to: 0.125 + 0.75 * CGFloat(capped))
                    .stroke(isTraining ? Color.yellow : Color.cyan, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                    .rotationEffect(.degrees(90))
                    .frame(width: 74, height: 74)

                Circle()
                    .fill(
                        LinearGradient(
                            colors: [Color(white: 0.24), Color(white: 0.10)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 54, height: 54)
                    .overlay(Circle().stroke(Color.white.opacity(0.22), lineWidth: 1))
                    .shadow(color: .black.opacity(0.75), radius: 4, y: 2)

                RoundedRectangle(cornerRadius: 1.5)
                    .fill(isTraining ? Color.yellow : Color.cyan)
                    .frame(width: 3, height: 18)
                    .offset(y: -14)
                    .rotationEffect(.degrees(angleDeg))
            }
            .frame(width: 78, height: 78)

            // OLED digital readout strip
            HStack {
                Text(rule.source.displayName)
                    .font(.system(size: 9, weight: .bold, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.75))
                    .lineLimit(1)
                Spacer(minLength: 2)
                Text(String(format: "%03d", Int((capped * 127).rounded())))
                    .font(.system(size: 11, weight: .black, design: .monospaced))
                    .foregroundStyle(.mint)
            }
            .padding(.horizontal, 7)
            .padding(.vertical, 4)
            .background(Color.black.opacity(0.72), in: RoundedRectangle(cornerRadius: 5))
            .overlay(RoundedRectangle(cornerRadius: 5).stroke(Color.mint.opacity(0.28), lineWidth: 0.7))

            // Hardware tactile push-buttons (ON/MUTE, LEARN, DEL)
            HStack(spacing: 5) {
                Button {
                    var updated = rule
                    updated.enabled.toggle()
                    output.replaceRule(for: rule.source, with: updated)
                } label: {
                    Text(rule.enabled ? "ON" : "MUTE")
                        .font(.system(size: 8, weight: .black, design: .monospaced))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                        .background(rule.enabled ? Color.mint.opacity(0.24) : Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 5))
                        .overlay(RoundedRectangle(cornerRadius: 5).stroke(rule.enabled ? Color.mint : Color.white.opacity(0.18), lineWidth: 0.9))
                        .foregroundStyle(rule.enabled ? .mint : .white.opacity(0.5))
                }
                .buttonStyle(.plain)

                Button {
                    toggleTrain(for: rule.source, rule: rule)
                } label: {
                    Text(isTraining ? "SOLO ●" : "SOLO")
                        .font(.system(size: 8, weight: .black, design: .monospaced))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                        .background(isTraining ? Color.yellow : Color.cyan.opacity(0.16), in: RoundedRectangle(cornerRadius: 5))
                        .overlay(RoundedRectangle(cornerRadius: 5).stroke(isTraining ? Color.yellow : Color.cyan.opacity(0.45), lineWidth: 0.9))
                        .foregroundStyle(isTraining ? .black : .cyan)
                }
                .buttonStyle(.plain)

                Button(role: .destructive) {
                    if trainingSource == rule.source {
                        trainingSource = nil
                        output.isolatedPreviewRule = nil
                    }
                    output.deleteRule(id: rule.id)
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 8, weight: .black))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 6)
                        .background(Color.red.opacity(0.16), in: RoundedRectangle(cornerRadius: 5))
                        .overlay(RoundedRectangle(cornerRadius: 5).stroke(Color.red.opacity(0.35), lineWidth: 0.8))
                        .foregroundStyle(.red)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity)
        .background(
            LinearGradient(
                colors: [Color(red: 0.08, green: 0.09, blue: 0.12), Color(red: 0.04, green: 0.045, blue: 0.06)],
                startPoint: .top,
                endPoint: .bottom
            ),
            in: RoundedRectangle(cornerRadius: 10)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(isTraining ? Color.yellow : Color.white.opacity(0.16), lineWidth: isTraining ? 1.5 : 1.0)
        )
    }

    private func toggleTrain(for src: TrackingSourceID, rule: MIDIMappingRule) {
        if trainingSource == src {
            trainingSource = nil
            output.stopTrainingSweep()
            return
        }
        var activeRule = rule
        if !activeRule.enabled || activeRule.outputType == .disabled {
            activeRule.enabled = true
            activeRule.outputType = .cc
            activeRule.midiNumber = src.defaultMIDINumber
            output.replaceRule(for: src, with: activeRule)
        }
        trainingSource = src
        output.startTrainingSweep(for: activeRule)
    }

    private func compactShortRule(_ r: MIDIMappingRule) -> String {
        guard r.enabled, r.outputType != .disabled else { return "Off" }
        switch r.outputType {
        case .cc:
            if let name = ExternalOutputBridge.friendlyCCName(r.midiNumber) {
                return "CC\(r.midiNumber) \(name)"
            }
            return "CC \(r.midiNumber)"
        case .note:
            return r.noteContinuous ? "Play Notes" : "Trigger Note \(ExternalOutputBridge.midiNoteName(r.midiNumber))"
        case .pitchBend: return "Pitch Bend"
        case .channelPressure: return "Channel Pressure"
        case .polyAftertouch: return "Poly Aftertouch"
        case .mpePitch: return "MPE Pitch"
        case .mpePressure: return "MPE Pressure"
        case .mpeTimbre: return "MPE CC74"
        case .programChange: return "Program \(r.midiNumber)"
        case .disabled: return "Off"
        }
    }
}

private struct MIDIMessagePickerSheet: View {
    let source: TrackingSourceID
    @State private var rule: MIDIMappingRule
    let onApply: (MIDIMappingRule) -> Void

    init(source: TrackingSourceID, currentRule: MIDIMappingRule, onApply: @escaping (MIDIMappingRule) -> Void) {
        self.source = source
        _rule = State(initialValue: currentRule)
        self.onApply = onApply
    }

    private struct MsgOption: Identifiable {
        let id: String
        let label: String
        let type: MIDIOutputType
        let num: Int
        let continuous: Bool
    }

    private static let options: [MsgOption] = [
        MsgOption(id: "off", label: "Off (Disabled)", type: .disabled, num: 0, continuous: false),
        MsgOption(id: "cc74", label: "Filter Cutoff (CC 74)", type: .cc, num: 74, continuous: false),
        MsgOption(id: "cc71", label: "Resonance (CC 71)", type: .cc, num: 71, continuous: false),
        MsgOption(id: "notes", label: "Play Notes (Scale)", type: .note, num: 48, continuous: true),
        MsgOption(id: "trig", label: "Trigger Note (C4)", type: .note, num: 60, continuous: false),
        MsgOption(id: "pb", label: "Pitch Bend", type: .pitchBend, num: 0, continuous: false),
        MsgOption(id: "cc1", label: "Mod Wheel (CC 1)", type: .cc, num: 1, continuous: false),
        MsgOption(id: "cc11", label: "Expression (CC 11)", type: .cc, num: 11, continuous: false),
        MsgOption(id: "cc7", label: "Volume (CC 7)", type: .cc, num: 7, continuous: false),
        MsgOption(id: "cc10", label: "Pan (CC 10)", type: .cc, num: 10, continuous: false),
        MsgOption(id: "cc91", label: "Reverb (CC 91)", type: .cc, num: 91, continuous: false),
        MsgOption(id: "cc94", label: "Echo / Delay (CC 94)", type: .cc, num: 94, continuous: false)
    ]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                        ForEach(Self.options) { opt in
                            Button {
                                var updated = rule
                                updated.outputType = opt.type
                                updated.enabled = (opt.type != .disabled)
                                updated.midiNumber = opt.num
                                updated.noteContinuous = opt.continuous
                                if opt.type == .note && opt.continuous {
                                    updated.noteHigh = 72
                                    updated.triggerThreshold = 0.15
                                }
                                onApply(updated)
                            } label: {
                                Text(opt.label)
                                    .font(.system(size: 11, weight: .bold, design: .rounded))
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.8)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 10)
                                    .padding(.horizontal, 8)
                                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 10))
                                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.cyan.opacity(0.35), lineWidth: 0.9))
                                    .foregroundStyle(.white)
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        Text("CUSTOM CC NUMBER (0–127)")
                            .font(.system(size: 10, weight: .black, design: .monospaced))
                            .foregroundStyle(.cyan)
                        Stepper("CC \(rule.midiNumber)", value: $rule.midiNumber, in: 0...127)
                            .font(.system(size: 12, weight: .bold, design: .monospaced))
                        Button("Use Custom CC \(rule.midiNumber)") {
                            var updated = rule
                            updated.enabled = true
                            updated.outputType = .cc
                            onApply(updated)
                        }
                        .font(.system(size: 11, weight: .black, design: .monospaced))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                        .background(Color.cyan, in: Capsule())
                        .foregroundStyle(.black)
                    }
                    .padding(12)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12))
                }
                .padding(16)
            }
            .background(Color(red: 0.02, green: 0.025, blue: 0.055))
            .navigationTitle("\(source.displayName) → MIDI")
            .navigationBarTitleDisplayMode(.inline)
        }
        .preferredColorScheme(.dark)
    }
}

private struct MIDIChannelPickerSheet: View {
    let source: TrackingSourceID
    let currentChannel: Int
    let onSelect: (Int) -> Void

    var body: some View {
        NavigationStack {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
                ForEach(1...16, id: \.self) { ch in
                    let active = ch == currentChannel
                    Button {
                        onSelect(ch)
                    } label: {
                        Text("Ch \(ch)")
                            .font(.system(size: 12, weight: .black, design: .monospaced))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .background(active ? Color.cyan : Color.white.opacity(0.10), in: RoundedRectangle(cornerRadius: 10))
                            .foregroundStyle(active ? .black : .white)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(16)
            .frame(maxHeight: .infinity, alignment: .top)
            .background(Color(red: 0.02, green: 0.025, blue: 0.055))
            .navigationTitle("\(source.displayName) Channel")
            .navigationBarTitleDisplayMode(.inline)
        }
        .preferredColorScheme(.dark)
    }
}

private struct MIDIAddControlSheet: View {
    @State private var selectedSource: TrackingSourceID = .mouthOpen
    @State private var outputType: MIDIOutputType = .cc
    @State private var channel: Int = 1
    @State private var midiNumber: Int = 74
    @State private var noteContinuous: Bool = true
    let onAdd: (MIDIMappingRule) -> Void

    private struct CtrlPreset: Identifiable {
        let id: String
        let title: String
        let type: MIDIOutputType
        let num: Int
        let cont: Bool
    }

    private static let presets: [CtrlPreset] = [
        CtrlPreset(id: "c74", title: "Filter Cutoff (CC 74)", type: .cc, num: 74, cont: false),
        CtrlPreset(id: "c71", title: "Resonance (CC 71)", type: .cc, num: 71, cont: false),
        CtrlPreset(id: "note", title: "Play Notes (Scale)", type: .note, num: 48, cont: true),
        CtrlPreset(id: "pb", title: "Pitch Bend", type: .pitchBend, num: 0, cont: false),
        CtrlPreset(id: "c1", title: "Mod Wheel (CC 1)", type: .cc, num: 1, cont: false),
        CtrlPreset(id: "c11", title: "Expression (CC 11)", type: .cc, num: 11, cont: false),
        CtrlPreset(id: "c7", title: "Volume (CC 7)", type: .cc, num: 7, cont: false),
        CtrlPreset(id: "c91", title: "Reverb (CC 91)", type: .cc, num: 91, cont: false)
    ]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("1. PICK SYNTH CONTROL (OR CUSTOM CH / CC)")
                        .font(.system(size: 10, weight: .black, design: .monospaced))
                        .foregroundStyle(.cyan)
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 7), GridItem(.flexible(), spacing: 7)], spacing: 7) {
                        ForEach(Self.presets) { p in
                            let active = (outputType == p.type && (p.type != .cc || midiNumber == p.num))
                            Button {
                                outputType = p.type
                                midiNumber = p.num
                                noteContinuous = p.cont
                            } label: {
                                Text(p.title)
                                    .font(.system(size: 11, weight: .bold, design: .rounded))
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.8)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 9)
                                    .background(active ? Color.cyan : Color.white.opacity(0.09), in: RoundedRectangle(cornerRadius: 10))
                                    .foregroundStyle(active ? .black : .white)
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        Stepper("Channel: Ch \(channel)", value: $channel, in: 1...16)
                            .font(.system(size: 12, weight: .bold, design: .monospaced))
                        if outputType == .cc {
                            Stepper("CC Number: CC \(midiNumber)", value: $midiNumber, in: 0...127)
                                .font(.system(size: 12, weight: .bold, design: .monospaced))
                        }
                    }
                    .padding(11)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12))

                    Text("2. DRIVEN BY WHICH GESTURE?")
                        .font(.system(size: 10, weight: .black, design: .monospaced))
                        .foregroundStyle(.mint)
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)], spacing: 6) {
                        ForEach(TrackingSourceID.allCases) { src in
                            let active = selectedSource == src
                            Button {
                                selectedSource = src
                            } label: {
                                Text(src.displayName)
                                    .font(.system(size: 10, weight: .bold, design: .rounded))
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.75)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 8)
                                    .background(active ? Color.mint : Color.white.opacity(0.08), in: Capsule())
                                    .foregroundStyle(active ? .black : .white)
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    Button {
                        let rule = MIDIMappingRule(
                            enabled: true,
                            source: selectedSource,
                            outputType: outputType,
                            channel: channel,
                            midiNumber: midiNumber,
                            noteHigh: 72,
                            noteContinuous: noteContinuous,
                            noteVelocity: 100,
                            noteScale: .pentatonic,
                            triggerThreshold: 0.15
                        )
                        onAdd(rule)
                    } label: {
                        Text("ADD CONTROL TO SETUP")
                            .font(.system(size: 12, weight: .black, design: .monospaced))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .background(Color.cyan, in: Capsule())
                            .foregroundStyle(.black)
                    }
                    .buttonStyle(.plain)
                }
                .padding(16)
            }
            .background(Color(red: 0.02, green: 0.025, blue: 0.055))
            .navigationTitle("Add MIDI Control")
            .navigationBarTitleDisplayMode(.inline)
        }
        .preferredColorScheme(.dark)
    }
}

private struct MIDISetupsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var output: ExternalOutputBridge
    @State private var setupName: String = ""

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 8) {
                    TextField("Setup name (e.g. Surge Bass)", text: $setupName)
                        .font(.system(size: 12, design: .monospaced))
                        .padding(10)
                        .background(Color.black.opacity(0.45), in: RoundedRectangle(cornerRadius: 10))
                    Button("SAVE") {
                        let clean = setupName.trimmingCharacters(in: .whitespacesAndNewlines)
                        let finalName = clean.isEmpty ? "Setup \(output.savedSetups.count + 1)" : clean
                        output.saveSetup(named: finalName)
                        setupName = "Setup \(output.savedSetups.count + 1)"
                    }
                    .font(.system(size: 11, weight: .black, design: .monospaced))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(Color.cyan, in: Capsule())
                    .foregroundStyle(.black)
                }
                .onAppear {
                    if setupName.isEmpty {
                        setupName = "Setup \(output.savedSetups.count + 1)"
                    }
                }

                if output.savedSetups.isEmpty {
                    Text("No saved setups yet. Name your current MIDI controls above and tap SAVE.")
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.6))
                } else {
                    ScrollView {
                        VStack(spacing: 8) {
                            ForEach(output.savedSetups) { preset in
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(preset.name)
                                            .font(.system(size: 13, weight: .bold))
                                            .foregroundStyle(.white)
                                        Text("\(preset.rules.count) control(s)")
                                            .font(.system(size: 10, design: .monospaced))
                                            .foregroundStyle(.white.opacity(0.6))
                                    }
                                    Spacer()
                                    Button("LOAD") {
                                        output.loadSetup(preset)
                                        dismiss()
                                    }
                                    .font(.system(size: 10, weight: .black, design: .monospaced))
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .background(Color.mint.opacity(0.24), in: Capsule())
                                    .foregroundStyle(.mint)

                                    Button(role: .destructive) {
                                        output.deleteSetup(id: preset.id)
                                    } label: {
                                        Image(systemName: "trash")
                                            .font(.system(size: 12))
                                            .foregroundStyle(.red)
                                    }
                                    .buttonStyle(.plain)
                                }
                                .padding(11)
                                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12))
                            }
                        }
                    }
                }
                Spacer()
            }
            .padding(16)
            .background(Color(red: 0.02, green: 0.025, blue: 0.055))
            .navigationTitle("MIDI Setups")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .preferredColorScheme(.dark)
    }
}

private struct SynthEffectPickerSheet: View {
    @Environment(\.dismiss) private var dismiss
    let title: String
    let current: GestureEffectTarget
    let onSelect: (GestureEffectTarget) -> Void

    private static let synthTargets: [GestureEffectTarget] = [
        .off, .filterCutoff, .resonance, .pitch, .echo, .reverb, .volume, .vibrato
    ]

    var body: some View {
        NavigationStack {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                ForEach(Self.synthTargets) { target in
                    let active = target == current
                    Button {
                        onSelect(target)
                        dismiss()
                    } label: {
                        Text(target.rawValue)
                            .font(.system(size: 13, weight: .bold, design: .rounded))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12))
                            .overlay(
                                RoundedRectangle(cornerRadius: 12)
                                    .stroke(active ? Color.cyan : Color.white.opacity(0.16), lineWidth: active ? 1.8 : 0.9)
                            )
                            .foregroundStyle(active ? .cyan : .white)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(16)
            .frame(maxHeight: .infinity, alignment: .top)
            .background(Color(red: 0.02, green: 0.025, blue: 0.055))
            .navigationTitle("\(title) → Synth Effect")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
        .preferredColorScheme(.dark)
        .presentationDetents([.fraction(0.45)])
        .presentationDragIndicator(.visible)
    }
}
