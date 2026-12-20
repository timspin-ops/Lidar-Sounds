import ARKit
import SwiftUI
import UIKit

struct SpatialSoundscapeView: View {
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @StateObject private var engine: SpatialSoundscapeEngine
    @ObservedObject private var externalOutput: ExternalOutputBridge
    var onClose: (() -> Void)? = nil
    var splashComplete: Bool = true

    init(onClose: (() -> Void)? = nil, splashComplete: Bool = true) {
        let engine = SpatialSoundscapeEngine()
        _engine = StateObject(wrappedValue: engine)
        _externalOutput = ObservedObject(wrappedValue: engine.externalOutput)
        self.onClose = onClose
        self.splashComplete = splashComplete
    }

    private enum ConsoleTab: String, CaseIterable, Identifiable {
        case synth = "SYNTH"
        case controller = "MIDI"
        var id: String { rawValue }

        var iconName: String {
            switch self {
            case .synth: return "waveform.path"
            case .controller: return "pianokeys"
            }
        }
    }

    @State private var consoleExpanded = false
    @State private var controlsCollapsed = false
    @State private var terrainStyle: TerrainVisualStyle = .mountains
    @State private var activeTab: ConsoleTab = .synth
    @State private var btSheetMode: BluetoothMIDIPickerSheet.Role? = nil
    @State private var showGuide = false
    @State private var showLaunchOverlay = true
    @State private var showConnectionWizard = false
    @State private var faceMapperTab: FaceMapperSheet.Tab? = nil
    @State private var showHandCalibrationSheet = false
    @State private var showHeartClockSheet = false
    @State private var showGestureWizard = false
    @StateObject private var heartClock = HeartRateClockEngine()

    var body: some View {
        ZStack {
            // Live camera feed background (world LiDAR or front TrueDepth) when toggled on
            let frontActive = engine.isTrueDepthSupported
                && engine.sensorSource == .frontTrueDepth
                && !engine.isUpsideDownThereminActive
            let isExpressionHUD = engine.mode == .expression && engine.showCameraFeed
            if engine.showCameraFeed && (engine.isLiDARSupported || frontActive) {
                SoundscapeARBackground(session: engine.arSession, engine: engine)
                    .ignoresSafeArea()
                    .opacity(isExpressionHUD ? 0.74 : 0.45)
            }

            LinearGradient(
                colors: [
                    Color(red: 0.015, green: 0.018, blue: 0.04)
                        .opacity(engine.showCameraFeed ? (isExpressionHUD ? 0.22 : 0.55) : 1.0),
                    Color(red: 0.025, green: 0.01, blue: 0.065)
                        .opacity(engine.showCameraFeed ? (isExpressionHUD ? 0.42 : 0.78) : 1.0)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()

            if !engine.controllerOnly {
                GeometryReader { geo in
                    ZStack {
                        soundscapeFieldCanvas
                        MultiTouchPerformanceOverlay { points in
                            engine.updateTouches(points, canvasSize: geo.size)
                        }
                    }
                }
                .ignoresSafeArea()
            }

            VStack(spacing: 7) {
                if controlsCollapsed {
                    Button {
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
                            controlsCollapsed = false
                        }
                    } label: {
                        Label("SHOW MODES", systemImage: "chevron.down")
                            .font(.system(size: 12, weight: .bold, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.82))
                            .frame(maxWidth: .infinity, minHeight: 36)
                            .background(.ultraThinMaterial, in: Capsule())
                    }
                    .buttonStyle(.plain)
                } else {
                    topBar
                    modeSelectorBar
                        .simultaneousGesture(
                            DragGesture(minimumDistance: 24).onEnded { value in
                                if value.translation.height < -24 {
                                    withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
                                        controlsCollapsed = true
                                    }
                                }
                            }
                        )
                    sensorContextBar
                }
                Spacer(minLength: 0)
                if consoleExpanded {
                    instrumentConsole
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
                floatingGlassDock
            }
            .padding(.horizontal, 12)
            .padding(.top, 8)
            .padding(.bottom, 10)

            if splashComplete && showLaunchOverlay {
                AuralisLaunchOverlay(
                    onPlayInternal: {
                        withAnimation(.easeOut(duration: 0.25)) {
                            showLaunchOverlay = false
                        }
                    },
                    onConnectExternal: {
                        withAnimation(.easeOut(duration: 0.2)) {
                            showLaunchOverlay = false
                            activeTab = .controller
                            engine.controllerOnly = true
                            consoleExpanded = true
                        }
                        showConnectionWizard = true
                    }
                )
                .transition(.opacity)
                .zIndex(5)
            }
        }
        .preferredColorScheme(.dark)
        .onAppear {
            engine.start()
            heartClock.onClockByte = { [weak engine] byte in
                engine?.externalOutput.sendMIDIClockByte(byte)
            }
            heartClock.onEffectiveBPMChanged = { [weak engine] bpm in
                engine?.updateArpeggiator { $0.bpm = bpm }
            }
            heartClock.onCameraRequested = { [weak engine] in
                engine?.arSession.pause()
            }
            heartClock.onCameraReleased = { [weak engine] in
                engine?.start()
            }
        }
        .onDisappear {
            heartClock.stop()
            engine.stop()
        }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .active:
                engine.start()
            case .background:
                heartClock.stop()
                engine.stop()
            default:
                break
            }
        }
        .onChange(of: activeTab) { _, tab in
            let isMIDI = (tab == .controller)
            engine.controllerOnly = isMIDI
            if isMIDI {
                consoleExpanded = true
                engine.externalOutput.refreshDestinations()
                if !engine.externalOutput.midiEnabled && !engine.externalOutput.oscEnabled {
                    showConnectionWizard = true
                }
            } else {
                engine.externalOutput.allNotesOff()
            }
        }
        .onChange(of: engine.sensorSource) { _, sensor in
            let supported: [ExpressionControl] = sensor == .frontTrueDepth
                ? [.smile, .frown, .mouth, .leftBrow, .rightBrow, .leftEye, .rightEye, .headTiltLeft, .headTiltRight]
                : [.reach, .armSpread, .horizontal, .headTiltLeft, .headTiltRight]
            if !supported.contains(engine.expressionMonitorControl), let first = supported.first {
                engine.expressionMonitorControl = first
            }
        }
        .sheet(item: $btSheetMode) { role in
            NavigationStack {
                BluetoothMIDIPickerSheet(role: role)
                    .navigationTitle(role == .central ? "Bluetooth MIDI Synths" : "Advertise iPhone MIDI")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") {
                                btSheetMode = nil
                                engine.externalOutput.refreshDestinations()
                            }
                        }
                    }
            }
        }
        .sheet(isPresented: $showGuide) {
            AuralisGuideSheet()
        }
        .sheet(item: $faceMapperTab) { tab in
            FaceMapperSheet(engine: engine, output: engine.externalOutput, initialTab: tab)
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showHandCalibrationSheet) {
            NavigationStack {
                ScrollView {
                    handCalibrationPanel.padding(16)
                }
                .background(Color(red: 0.025, green: 0.025, blue: 0.055))
                .navigationTitle("Hand Distance")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { showHandCalibrationSheet = false }
                    }
                }
            }
            .preferredColorScheme(.dark)
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showConnectionWizard) {
            AuralisConnectionWizard(engine: engine, output: engine.externalOutput)
        }
        .sheet(isPresented: $showHeartClockSheet) {
            HeartRateRackSheet(heartClock: heartClock)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showGestureWizard) {
            MIDIFaceWizardSheet(engine: engine)
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
        }
    }

    private var controllerOnlyInterface: some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: 14) {
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("CONTROLLER ONLY")
                            .font(.system(size: 14, weight: .black, design: .monospaced))
                            .tracking(1)
                        Text(outputStatus)
                            .font(.system(size: 10, weight: .medium, design: .monospaced))
                            .foregroundStyle(!engine.isMuted && (engine.externalOutput.midiEnabled || engine.externalOutput.oscEnabled) ? .mint : .orange)
                    }
                    Spacer()
                    Button {
                        engine.toggleMute()
                    } label: {
                        Label(engine.isMuted ? "Resume" : "Stop", systemImage: engine.isMuted ? "play.fill" : "stop.fill")
                            .font(.system(size: 10, weight: .black, design: .monospaced))
                            .foregroundStyle(engine.isMuted ? .mint : .white)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 8)
                            .background(engine.isMuted ? Color.mint.opacity(0.16) : Color.red.opacity(0.30), in: Capsule())
                    }
                    Button {
                        showGuide = true
                    } label: {
                        Label("Help", systemImage: "questionmark.circle")
                            .font(.system(size: 10, weight: .bold, design: .monospaced))
                            .padding(.horizontal, 9)
                            .padding(.vertical, 8)
                            .background(Color.cyan.opacity(0.16), in: Capsule())
                            .foregroundStyle(.cyan)
                    }
                    Button {
                        showConnectionWizard = true
                    } label: {
                        Label("Connect", systemImage: "slider.horizontal.3")
                            .font(.system(size: 10, weight: .bold, design: .monospaced))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 8)
                            .background(Color.white.opacity(0.10), in: Capsule())
                    }
                }

                modeSelectorBar
                sensorContextBar

                VStack(spacing: 7) {
                    Text(engine.activeNoteLabel)
                        .font(.system(size: 28, weight: .bold, design: .rounded))
                        .foregroundStyle(.cyan)
                        .contentTransition(.numericText())
                        .frame(maxWidth: .infinity)
                    Text(controllerModeDescription)
                        .font(.system(size: 9, weight: .bold, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.68))
                        .multilineTextAlignment(.center)
                }
                .padding(.vertical, 18)
                .frame(maxWidth: .infinity)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18))

                Button {
                    faceMapperTab = .midi
                } label: {
                    Label("Face MIDI Mapper & Diagnostics", systemImage: "face.smiling.inverse")
                        .font(.system(size: 12, weight: .bold, design: .monospaced))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 13)
                        .background(Color.green.opacity(0.20), in: RoundedRectangle(cornerRadius: 12))
                        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.green.opacity(0.55), lineWidth: 1))
                }

                HStack(spacing: 14) {
                    Button {
                        showConnectionWizard = true
                    } label: {
                        Label("Connections", systemImage: "dot.radiowaves.left.and.right")
                    }
                    Button {
                        engine.controllerOnly = false
                    } label: {
                        Label("Built-in Instrument", systemImage: "waveform")
                    }
                }
                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                .foregroundStyle(.white.opacity(0.78))
                .padding(.vertical, 6)
            }
            .padding(.horizontal, 18)
            .padding(.top, 12)
            .padding(.bottom, 20)
        }
    }

    private var outputStatus: String {
        if engine.isMuted {
            return "STOPPED Â· AUDIO AND MIDI SILENCED"
        }
        if engine.externalOutput.midiEnabled {
            return engine.externalOutput.midiDestinationCount > 0
                ? "MIDI READY Â· \(engine.externalOutput.midiDestinationCount) OUTPUT(S)"
                : "MIDI ON Â· NO OUTPUT FOUND"
        }
        if engine.externalOutput.oscEnabled {
            return "OSC ON Â· \(engine.externalOutput.oscStatus)"
        }
        return "AUDIO OFF Â· CONNECT A MIDI OR OSC OUTPUT"
    }

    // MARK: - Futuristic Canvas Visualizer

    private var soundscapeFieldCanvas: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 20.0, paused: false)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            let motion = engine.motionSnapshot
            let audioLevel = min(1.0, (engine.meterLeft + engine.meterRight) * 0.6 + motion.motionMagnitude * 0.5)

            Canvas { context, size in
                let cols = max(1, motion.heatmapWidth)
                let rows = max(1, motion.heatmapHeight)
                let cellW = size.width / CGFloat(cols)
                let cellH = size.height / CGFloat(rows)

                // 1. LiDAR depth-delta motion field
                if motion.heatmap.count == cols * rows {
                    for r in 0..<rows {
                        for c in 0..<cols {
                            let energy = motion.heatmap[r * cols + c]
                            guard energy > 0.04 else { continue }
                            let x = (CGFloat(c) + 0.5) * cellW
                            let y = (CGFloat(r) + 0.5) * cellH
                            let radius = max(3, min(cellW, cellH) * CGFloat(0.28 + energy * 0.65))
                            let rect = CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2)
                            let color = heatColor(for: energy)
                            context.fill(Path(ellipseIn: rect), with: .color(color.opacity(Double(min(0.85, energy * 0.9)))))
                        }
                    }
                }

                // 1b. LiDAR 3D Terrain (Mountains / Waves / Digital Terrain)
                if terrainStyle != .off {
                    drawLiDARTerrain(
                        context: &context,
                        size: size,
                        time: t,
                        motion: motion,
                        expr: engine.expressionState,
                        samples: engine.waveformSamples,
                        level: audioLevel,
                        style: terrainStyle
                    )
                }

                // 2. Living Energy Orb (all non-expression modes) + mode-specific spatial HUD
                if engine.mode != .expression {
                    drawEnergyOrb(
                        context: &context,
                        size: size,
                        time: t,
                        motion: motion,
                        samples: engine.waveformSamples,
                        level: audioLevel
                    )
                }

                switch engine.mode {
                case .motionSonification:
                    drawMotionVectorOverlay(context: &context, size: size, motion: motion)
                    if engine.handSnapshot.handCount > 0 {
                        drawThereminReticles(context: &context, size: size, hands: engine.handSnapshot)
                    }
                case .multiLayer:
                    drawMultiLayerZones(context: &context, size: size, motion: motion)
                    if engine.handSnapshot.handCount > 0 {
                        drawThereminReticles(context: &context, size: size, hands: engine.handSnapshot)
                    }
                case .theremin, .dualHandTheremin:
                    drawThereminReticles(context: &context, size: size, hands: engine.handSnapshot)
                case .environmentalOrchestra:
                    drawOrchestraOrbs(context: &context, size: size, voices: engine.orchestraVoices)
                case .expression:
                    drawExpressionAura(
                        context: &context,
                        size: size,
                        expr: engine.expressionState,
                        time: t,
                        samples: engine.waveformSamples,
                        level: audioLevel
                    )
                    if engine.handSnapshot.handCount > 0 {
                        drawThereminReticles(context: &context, size: size, hands: engine.handSnapshot)
                    }
                }

                // 3. Subtle lower stereo oscilloscope ribbon
                drawOscilloscope(context: &context, size: size, samples: engine.waveformSamples)
            }
        }
        .allowsHitTesting(false)
    }

    private func drawLiDARTerrain(
        context: inout GraphicsContext,
        size: CGSize,
        time: TimeInterval,
        motion: MotionAnalysisSnapshot,
        expr: ExpressionState,
        samples: [Float],
        level: Float,
        style: TerrainVisualStyle
    ) {
        let gCols = 16
        let gRows = 10
        let mW = max(1, motion.heatmapWidth)
        let mH = max(1, motion.heatmapHeight)
        let hasDepth = motion.depthTerrain.count == mW * mH && motion.depthTerrain.contains { $0 > 0.02 }
        let hasHeat = motion.heatmap.count == mW * mH
        let lvl = Double(level)
        let mouthRes = Double(expr.mouthOpenAmount)
        let yawShift = CGFloat(expr.headTilt * 36 + motion.motionDirection.x * 22)
        let pitchShift = CGFloat(expr.browRaiseAmount * 14 - expr.frownAmount * 10)
        let horizonY = size.height * (consoleExpanded ? 0.30 : 0.44) + pitchShift
        let depthSpan = size.height * (consoleExpanded ? 0.24 : 0.40)

        // Precompute projected 2D grid points + normalized elevation (0...1)
        var pts = Array(repeating: Array(repeating: CGPoint.zero, count: gCols), count: gRows)
        var elevs = Array(repeating: Array(repeating: Double(0), count: gCols), count: gRows)

        for r in 0..<gRows {
            let depthFrac = Double(r) / Double(gRows - 1) // 0 = far horizon, 1 = foreground
            let persp = 0.48 + 0.62 * depthFrac
            let rowWidth = size.width * CGFloat(persp)
            let rowCenterX = size.width * 0.5 + yawShift * CGFloat(1.0 - depthFrac)
            let baseY = horizonY + depthSpan * CGFloat(pow(depthFrac, 1.35))

            for c in 0..<gCols {
                let colFrac = Double(c) / Double(gCols - 1)
                let srcX = min(mW - 1, Int(colFrac * Double(mW - 1)))
                let srcY = min(mH - 1, Int(depthFrac * Double(mH - 1)))
                let srcIdx = srcY * mW + srcX

                let realElev = hasDepth ? Double(motion.depthTerrain[srcIdx]) : 0.0
                let heatBoost = hasHeat ? Double(motion.heatmap[srcIdx]) * 0.55 : 0.0
                let sIdx = samples.isEmpty ? 0 : ((c * 4 + r) % samples.count)
                let waveSample = samples.isEmpty ? 0.0 : Double(samples[sIdx])

                let procedural: Double
                switch style {
                case .waves:
                    procedural = 0.35 + 0.28 * sin(colFrac * 6.5 + time * 1.8 - depthFrac * 4.0)
                        + 0.16 * cos(depthFrac * 5.0 - time * 1.2)
                case .mountains, .digitalTerrain, .off:
                    procedural = 0.28 + 0.24 * sin(colFrac * 5.2 + depthFrac * 3.1 + time * 0.35)
                        * cos(colFrac * 3.4 - depthFrac * 2.4)
                }

                let baseH = hasDepth ? (realElev * 0.78 + procedural * 0.22) : procedural
                let resLift = waveSample * (0.28 + 0.42 * lvl + 0.35 * mouthRes)
                let h = max(0.0, min(1.25, baseH + heatBoost + resLift * (0.4 + 0.6 * sin(colFrac * .pi))))

                let x = rowCenterX + (CGFloat(colFrac) - 0.5) * rowWidth
                let maxLift = size.height * (style == .waves ? 0.085 : 0.125) * CGFloat(0.6 + 0.4 * depthFrac)
                let y = baseY - CGFloat(h) * maxLift
                pts[r][c] = CGPoint(x: x, y: y)
                elevs[r][c] = h
            }
        }

        switch style {
        case .mountains:
            for r in 0..<gRows {
                var ridge = Path()
                for c in 0..<gCols {
                    if c == 0 { ridge.move(to: pts[r][c]) } else { ridge.addLine(to: pts[r][c]) }
                }
                var fillPath = ridge
                let lastPt = pts[r][gCols - 1]
                let firstPt = pts[r][0]
                fillPath.addLine(to: CGPoint(x: lastPt.x, y: size.height))
                fillPath.addLine(to: CGPoint(x: firstPt.x, y: size.height))
                fillPath.closeSubpath()

                let alpha = 0.26 + 0.54 * Double(r) / Double(gRows - 1)
                context.fill(fillPath, with: .color(Color(red: 0.015, green: 0.02, blue: 0.05).opacity(0.55)))
                context.stroke(
                    ridge,
                    with: .linearGradient(
                        Gradient(colors: [
                            Color.cyan.opacity(alpha),
                            Color(red: 0.62, green: 0.36, blue: 0.98).opacity(alpha),
                            Color(red: 0.98, green: 0.74, blue: 0.20).opacity(alpha)
                        ]),
                        startPoint: firstPt,
                        endPoint: lastPt
                    ),
                    lineWidth: 1.4 + CGFloat(lvl) * 0.9
                )
            }

        case .waves:
            for r in 0..<gRows {
                var ribbon = Path()
                for c in 0..<gCols {
                    if c == 0 { ribbon.move(to: pts[r][c]) } else { ribbon.addLine(to: pts[r][c]) }
                }
                let alpha = 0.24 + 0.62 * Double(r) / Double(gRows - 1)
                context.stroke(
                    ribbon,
                    with: .linearGradient(
                        Gradient(colors: [
                            Color(red: 0.14, green: 0.92, blue: 1.0).opacity(alpha),
                            Color(red: 0.45, green: 0.55, blue: 1.0).opacity(alpha),
                            Color(red: 0.85, green: 0.38, blue: 1.0).opacity(alpha)
                        ]),
                        startPoint: pts[r][0],
                        endPoint: pts[r][gCols - 1]
                    ),
                    lineWidth: 1.8 + CGFloat(lvl) * 1.1
                )
            }

        case .digitalTerrain:
            var mesh = Path()
            for r in 0..<gRows {
                for c in 0..<gCols {
                    if c + 1 < gCols {
                        mesh.move(to: pts[r][c])
                        mesh.addLine(to: pts[r][c + 1])
                    }
                    if r + 1 < gRows {
                        mesh.move(to: pts[r][c])
                        mesh.addLine(to: pts[r + 1][c])
                    }
                }
            }
            context.stroke(mesh, with: .color(Color.cyan.opacity(0.30 + 0.22 * lvl)), lineWidth: 0.9)

            for r in 0..<gRows {
                for c in 0..<gCols {
                    let h = elevs[r][c]
                    guard h > 0.35 else { continue }
                    let p = pts[r][c]
                    let dotR = CGFloat(1.6 + min(1.0, h) * 2.0)
                    let dotColor: Color = h > 0.72
                        ? Color(red: 0.98, green: 0.74, blue: 0.20)
                        : (h > 0.52 ? Color(red: 0.66, green: 0.40, blue: 1.0) : .cyan)
                    context.fill(
                        Path(ellipseIn: CGRect(x: p.x - dotR, y: p.y - dotR, width: dotR * 2, height: dotR * 2)),
                        with: .color(dotColor.opacity(0.85))
                    )
                }
            }

        case .off:
            break
        }
    }

    private func drawEnergyOrb(
        context: inout GraphicsContext,
        size: CGSize,
        time: TimeInterval,
        motion: MotionAnalysisSnapshot,
        samples: [Float],
        level: Float
    ) {
        let baseY = size.height * (consoleExpanded ? 0.34 : 0.46)
        let touchPoint = engine.activeTouchNormalized.map { CGPoint(x: $0.x * size.width, y: $0.y * size.height) }
        let center = CGPoint(
            x: (touchPoint?.x ?? size.width * 0.5) + CGFloat(motion.motionDirection.x) * (touchPoint == nil ? 28 : 8),
            y: (touchPoint?.y ?? baseY) + CGFloat(motion.motionDirection.y) * (touchPoint == nil ? 20 : 6)
        )
        if let tp = touchPoint {
            let crossR: CGFloat = 26
            var cross = Path()
            cross.move(to: CGPoint(x: tp.x - crossR, y: tp.y))
            cross.addLine(to: CGPoint(x: tp.x + crossR, y: tp.y))
            cross.move(to: CGPoint(x: tp.x, y: tp.y - crossR))
            cross.addLine(to: CGPoint(x: tp.x, y: tp.y + crossR))
            context.stroke(cross, with: .color(Color.cyan.opacity(0.65)), lineWidth: 1.0)
        }
        let lvl = Double(level)
        let pulse = 1.0 + 0.14 * sin(time * 2.4) + 0.28 * lvl
        let coreRadius = min(size.width, size.height) * 0.15 * pulse

        // Bioluminescent radial core
        let glowR = coreRadius * 2.35
        let glowRect = CGRect(x: center.x - glowR, y: center.y - glowR, width: glowR * 2, height: glowR * 2)
        context.fill(
            Path(ellipseIn: glowRect),
            with: .radialGradient(
                Gradient(colors: [
                    Color(red: 0.25, green: 0.95, blue: 1.0).opacity(0.42 + 0.25 * lvl),
                    Color(red: 0.58, green: 0.32, blue: 0.98).opacity(0.20 + 0.14 * lvl),
                    .clear
                ]),
                center: center,
                startRadius: 4,
                endRadius: glowR
            )
        )

        // Outer dashed counter-rotating holographic ring
        let outerR = coreRadius * 1.48
        var outerPath = Path()
        outerPath.addArc(
            center: center,
            radius: outerR,
            startAngle: .radians(time * 0.45),
            endAngle: .radians(time * 0.45 + .pi * 2.0),
            clockwise: false
        )
        context.stroke(
            outerPath,
            with: .color(Color.cyan.opacity(0.45 + 0.25 * lvl)),
            style: StrokeStyle(lineWidth: 1.4, dash: [14, 10, 5, 10])
        )

        // Middle audio-reactive harmonic wave ring
        let waveSteps = 64
        var waveRing = Path()
        for i in 0...waveSteps {
            let frac = Double(i % waveSteps) / Double(waveSteps)
            let theta = frac * .pi * 2.0 - time * 0.65
            let sIdx = samples.isEmpty ? 0 : (i % samples.count)
            let sampleAmp = samples.isEmpty ? 0.0 : Double(samples[sIdx]) * (18.0 + 20.0 * lvl)
            let r = coreRadius * 1.15 + sampleAmp
            let pt = CGPoint(x: center.x + cos(theta) * r, y: center.y + sin(theta) * r)
            if i == 0 { waveRing.move(to: pt) } else { waveRing.addLine(to: pt) }
        }
        context.stroke(
            waveRing,
            with: .linearGradient(
                Gradient(colors: [.cyan, Color(red: 0.66, green: 0.40, blue: 1.0), Color(red: 0.98, green: 0.74, blue: 0.20)]),
                startPoint: CGPoint(x: center.x - outerR, y: center.y),
                endPoint: CGPoint(x: center.x + outerR, y: center.y)
            ),
            lineWidth: 2.0
        )

        // Inner luminous ring
        let innerR = coreRadius * 0.78
        context.stroke(
            Path(ellipseIn: CGRect(x: center.x - innerR, y: center.y - innerR, width: innerR * 2, height: innerR * 2)),
            with: .color(Color.white.opacity(0.48 + 0.28 * lvl)),
            lineWidth: 1.1
        )

        // 24 orbiting bioluminescent particles with fading comet tails
        let particleCount = 24
        let speed = 0.75 + lvl * 1.85
        for idx in 0..<particleCount {
            let baseAngle = Double(idx) / Double(particleCount) * .pi * 2.0
            let orbitBand = coreRadius * (1.02 + 0.56 * Double(idx % 3) * 0.35 + 0.16 * sin(time * 1.7 + Double(idx)))
            let ang = baseAngle + time * speed * (idx.isMultiple(of: 2) ? 1.0 : -0.7)
            let pColor: Color = idx.isMultiple(of: 3)
                ? Color(red: 0.98, green: 0.74, blue: 0.22)
                : (idx.isMultiple(of: 2) ? Color(red: 0.66, green: 0.40, blue: 1.0) : .cyan)

            for tail in 0..<3 {
                let tailAng = ang - Double(tail) * 0.085 * (idx.isMultiple(of: 2) ? 1.0 : -1.0)
                let px = center.x + cos(tailAng) * orbitBand
                let py = center.y + sin(tailAng) * orbitBand
                let dotR = max(1.0, (3.2 - Double(tail) * 0.85) * (0.8 + 0.4 * lvl))
                let alpha = (0.82 - Double(tail) * 0.26) * (0.45 + 0.55 * lvl)
                context.fill(
                    Path(ellipseIn: CGRect(x: px - dotR, y: py - dotR, width: dotR * 2, height: dotR * 2)),
                    with: .color(pColor.opacity(alpha))
                )
            }
        }
    }

    private func heatColor(for energy: Float) -> Color {
        if energy > 0.72 {
            return Color(red: 0.98, green: 0.74, blue: 0.20)
        } else if energy > 0.38 {
            return Color(red: 0.62, green: 0.36, blue: 0.98)
        } else {
            return Color(red: 0.14, green: 0.88, blue: 0.95)
        }
    }

    private func drawMotionVectorOverlay(context: inout GraphicsContext, size: CGSize, motion: MotionAnalysisSnapshot) {
        let center = CGPoint(x: size.width * 0.5, y: size.height * 0.40)
        let ringRadius = CGFloat(44 + motion.motionMagnitude * 75)
        let ringRect = CGRect(x: center.x - ringRadius, y: center.y - ringRadius, width: ringRadius * 2, height: ringRadius * 2)
        context.stroke(
            Path(ellipseIn: ringRect),
            with: .color(Color.cyan.opacity(0.25 + Double(motion.motionMagnitude) * 0.55)),
            lineWidth: 1.5
        )

        let target = CGPoint(
            x: center.x + CGFloat(motion.motionDirection.x) * 85,
            y: center.y - CGFloat(motion.motionDirection.y) * 85
        )
        var beam = Path()
        beam.move(to: center)
        beam.addLine(to: target)
        context.stroke(beam, with: .color(Color.orange.opacity(0.8)), lineWidth: 2.2)

        let dot = CGRect(x: target.x - 6, y: target.y - 6, width: 12, height: 12)
        context.fill(Path(ellipseIn: dot), with: .color(Color.white))
    }

    private func drawMultiLayerZones(context: inout GraphicsContext, size: CGSize, motion: MotionAnalysisSnapshot) {
        let zoneColors: [Color] = [.cyan, .mint, .purple, .orange, .yellow]
        for (i, layer) in engine.layers.prefix(5).enumerated() {
            let m = motion.zones[layer.zone] ?? ZoneMotionMetrics()
            let anchor = layer.zone.normalizedAnchor
            let pt = CGPoint(x: CGFloat(anchor.x) * size.width, y: CGFloat(anchor.y) * size.height * 0.72)
            let r = CGFloat(24 + m.energy * 58)
            let color = zoneColors[i % zoneColors.count]
            let rect = CGRect(x: pt.x - r, y: pt.y - r, width: r * 2, height: r * 2)
            context.fill(Path(ellipseIn: rect), with: .color(color.opacity(layer.enabled ? (0.14 + Double(m.energy) * 0.48) : 0.04)))
            context.stroke(Path(ellipseIn: rect), with: .color(color.opacity(layer.enabled ? 0.85 : 0.25)), lineWidth: 1.5)

            let tag = Text("\(layer.engine.shortName) Â· \(layer.zone.rawValue)")
                .font(.system(size: 9, weight: .bold, design: .monospaced))
                .foregroundColor(.white.opacity(layer.enabled ? 0.92 : 0.35))
            context.draw(tag, at: CGPoint(x: pt.x, y: pt.y))
        }
    }

    private func drawThereminReticles(context: inout GraphicsContext, size: CGSize, hands: HandTrackingSnapshot) {
        for step in 1...5 {
            let x = size.width * CGFloat(step) / 6.0
            var line = Path()
            line.move(to: CGPoint(x: x, y: size.height * 0.16))
            line.addLine(to: CGPoint(x: x, y: size.height * 0.62))
            context.stroke(line, with: .color(Color.white.opacity(0.06)), lineWidth: 0.7)
        }

        let slotColors: [Color] = [.cyan, .purple, .mint, Color(red: 0.98, green: 0.78, blue: 0.22)]

        func drawHand(_ hand: TrackedHandState, label: String, color: Color) {
            guard hand.detected else { return }
            let pt = CGPoint(x: CGFloat(hand.screenPosition.x) * size.width, y: CGFloat(hand.screenPosition.y) * size.height)
            let outerR = CGFloat(32 + hand.velocity * 16)
            let outerRect = CGRect(x: pt.x - outerR, y: pt.y - outerR, width: outerR * 2, height: outerR * 2)
            context.stroke(Path(ellipseIn: outerRect), with: .color(color.opacity(0.85)), lineWidth: 2)
            let innerRect = CGRect(x: pt.x - 10, y: pt.y - 10, width: 20, height: 20)
            context.fill(Path(ellipseIn: innerRect), with: .color(color))

            let readout = Text(String(format: "%@ Â· %dF Â· %.0fcm", label, hand.fingerCount, hand.distanceMeters * 100))
                .font(.system(size: 10, weight: .bold, design: .monospaced))
                .foregroundColor(.white)
            context.draw(readout, at: CGPoint(x: pt.x, y: pt.y - outerR - 12))
        }

        let active = hands.hands.filter(\.detected)
        if engine.mode == .dualHandTheremin && active.count >= 3 {
            var arc = Path()
            for (i, h) in active.enumerated() {
                let p = CGPoint(x: CGFloat(h.screenPosition.x) * size.width, y: CGFloat(h.screenPosition.y) * size.height)
                if i == 0 { arc.move(to: p) } else { arc.addLine(to: p) }
            }
            context.stroke(arc, with: .color(Color.white.opacity(0.28)), lineWidth: 1.5)

            for (i, h) in active.prefix(4).enumerated() {
                let chIdx = (h.slotIndex >= 0 && h.slotIndex < 4) ? h.slotIndex : i
                let chName = engine.handChannels[chIdx].engine.shortName
                drawHand(h, label: "CH\(chIdx + 1) \(chName)", color: slotColors[chIdx % slotColors.count])
            }
        } else {
            drawHand(hands.primaryHand, label: "SOUND 1 Â· PITCH", color: .cyan)
            if hands.secondaryHand.detected {
                drawHand(hands.secondaryHand, label: "SOUND 2 Â· PITCH", color: .orange)
                if hands.primaryHand.detected {
                    let pA = CGPoint(x: CGFloat(hands.primaryHand.screenPosition.x) * size.width, y: CGFloat(hands.primaryHand.screenPosition.y) * size.height)
                    let pB = CGPoint(x: CGFloat(hands.secondaryHand.screenPosition.x) * size.width, y: CGFloat(hands.secondaryHand.screenPosition.y) * size.height)
                    var beam = Path()
                    beam.move(to: pA)
                    beam.addLine(to: pB)
                    context.stroke(beam, with: .color(.mint.opacity(0.65)), style: StrokeStyle(lineWidth: 2, dash: [6, 5]))
                    let mid = CGPoint(x: (pA.x + pB.x) * 0.5, y: (pA.y + pB.y) * 0.5 - 12)
                    context.draw(
                        Text("EXPRESSION \(Int(hands.twoHandSpread * 100))%")
                            .font(.system(size: 11, weight: .black, design: .monospaced))
                            .foregroundColor(.mint),
                        at: mid
                    )
                }
            }
        }
    }

    private func drawOrchestraOrbs(context: inout GraphicsContext, size: CGSize, voices: [OrchestraVoiceTelemetry]) {
        for (idx, v) in voices.enumerated() {
            let pt = CGPoint(
                x: CGFloat(v.screenPosition.x) * size.width,
                y: CGFloat(v.screenPosition.y) * size.height * 0.72
            )
            let isSpot = idx == 0
            let r = CGFloat(22 + v.energy * 42)
            let rect = CGRect(x: pt.x - r, y: pt.y - r, width: r * 2, height: r * 2)
            let fillCol: Color = isSpot ? .cyan : .purple
            context.fill(Path(ellipseIn: rect), with: .color(fillCol.opacity(0.16 + Double(v.energy) * 0.45)))
            context.stroke(Path(ellipseIn: rect), with: .color((isSpot ? Color.white : Color.cyan).opacity(0.85)), lineWidth: isSpot ? 2.2 : 1.2)
            let txt = Text(v.label)
                .font(.system(size: isSpot ? 10 : 8, weight: .bold, design: .monospaced))
                .foregroundColor(.white)
            context.draw(txt, at: CGPoint(x: pt.x, y: pt.y))
        }
    }

    private func drawExpressionAura(
        context: inout GraphicsContext,
        size: CGSize,
        expr: ExpressionState,
        time: TimeInterval,
        samples: [Float],
        level: Float
    ) {
        let center = CGPoint(x: size.width * 0.5 + CGFloat(expr.headTilt) * 65, y: size.height * 0.42)
        let r = CGFloat(78 + expr.mouthOpenAmount * 56 + expr.armSpread * 38)
        let rect = CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2)

        let auraColor: Color
        if expr.smileAmount > expr.frownAmount + 0.10 {
            auraColor = Color(red: 0.98, green: 0.78, blue: 0.22)
        } else if expr.frownAmount > expr.smileAmount + 0.10 {
            auraColor = Color(red: 0.48, green: 0.38, blue: 0.98)
        } else {
            auraColor = .cyan
        }

        // Iron Man HUD Ring 1: Outer rotating segmented arc ring
        let outerR = r * 1.38
        var outerArc = Path()
        let outerRot = time * 0.55 + Double(expr.headTilt) * 1.4
        outerArc.addArc(
            center: center,
            radius: outerR,
            startAngle: .radians(outerRot),
            endAngle: .radians(outerRot + .pi * 2.0),
            clockwise: false
        )
        context.stroke(
            outerArc,
            with: .color(auraColor.opacity(0.68)),
            style: StrokeStyle(lineWidth: 1.8, dash: [18, 10, 6, 10])
        )

        // Iron Man HUD Ring 2: Middle harmonic wave ring
        let steps = 64
        var harmonicRing = Path()
        for i in 0...steps {
            let theta = Double(i % steps) / Double(steps) * .pi * 2.0 - time * 0.45
            let sIdx = samples.isEmpty ? 0 : (i % samples.count)
            let mod = samples.isEmpty ? 0.0 : Double(samples[sIdx]) * (14.0 + Double(expr.mouthOpenAmount) * 20.0)
            let rad = r * 1.12 + mod
            let pt = CGPoint(x: center.x + cos(theta) * rad, y: center.y + sin(theta) * rad)
            if i == 0 { harmonicRing.move(to: pt) } else { harmonicRing.addLine(to: pt) }
        }
        context.stroke(harmonicRing, with: .color(auraColor.opacity(0.85)), lineWidth: 2.0)

        // Iron Man HUD Ring 3: Inner glow + 12 radial tick marks
        context.fill(Path(ellipseIn: rect), with: .color(auraColor.opacity(0.10 + Double(expr.mouthOpenAmount) * 0.18)))
        context.stroke(Path(ellipseIn: rect), with: .color(Color.white.opacity(0.45)), lineWidth: 1.0)
        for tick in 0..<12 {
            let ang = Double(tick) / 12.0 * .pi * 2.0 + time * 0.25
            let p0 = CGPoint(x: center.x + cos(ang) * (r * 0.86), y: center.y + sin(ang) * (r * 0.86))
            let p1 = CGPoint(x: center.x + cos(ang) * (r * 0.98), y: center.y + sin(ang) * (r * 0.98))
            var tickPath = Path()
            tickPath.move(to: p0)
            tickPath.addLine(to: p1)
            context.stroke(tickPath, with: .color(auraColor.opacity(0.7)), lineWidth: 1.3)
        }

        // 18 glowing HUD particles with trailing dots around the face halo
        let lvl = Double(max(level, expr.mouthOpenAmount * 0.7))
        for idx in 0..<18 {
            let ang = Double(idx) / 18.0 * .pi * 2.0 + time * (0.9 + lvl * 1.4) * (idx.isMultiple(of: 2) ? 1.0 : -0.75)
            let rad = r * (1.22 + 0.14 * Double(idx % 3))
            for tail in 0..<2 {
                let ta = ang - Double(tail) * 0.08 * (idx.isMultiple(of: 2) ? 1.0 : -1.0)
                let px = center.x + cos(ta) * rad
                let py = center.y + sin(ta) * rad
                let dotR = tail == 0 ? 2.8 : 1.7
                context.fill(
                    Path(ellipseIn: CGRect(x: px - dotR, y: py - dotR, width: dotR * 2, height: dotR * 2)),
                    with: .color(auraColor.opacity(tail == 0 ? 0.85 : 0.35))
                )
            }
        }

        // Glowing Body Pose Skeleton + Shoulder & Elbow Angle Readouts (Rear Person Mode)
        let sk = expr.skeleton
        func toPt(_ v: SIMD2<Float>?) -> CGPoint? {
            guard let v else { return nil }
            return CGPoint(x: CGFloat(v.x) * size.width, y: CGFloat(v.y) * size.height)
        }
        func drawBone(_ a: CGPoint?, _ b: CGPoint?, col: Color) {
            guard let a, let b else { return }
            var bone = Path()
            bone.move(to: a)
            bone.addLine(to: b)
            context.stroke(bone, with: .color(col.opacity(0.85)), lineWidth: 2.6)
        }
        func drawJoint(_ p: CGPoint?, col: Color) {
            guard let p else { return }
            context.fill(Path(ellipseIn: CGRect(x: p.x - 5, y: p.y - 5, width: 10, height: 10)), with: .color(col))
        }

        let ls = toPt(sk.leftShoulder), le = toPt(sk.leftElbow), lw = toPt(sk.leftWrist), lh = toPt(sk.leftHip)
        let rs = toPt(sk.rightShoulder), re = toPt(sk.rightElbow), rw = toPt(sk.rightWrist), rh = toPt(sk.rightHip)
        let nk = toPt(sk.neck), rt = toPt(sk.root)

        drawBone(nk, rt, col: .white.opacity(0.55))
        drawBone(ls, rs, col: .cyan)
        drawBone(lh, rh, col: .cyan.opacity(0.6))
        drawBone(ls, lh, col: .cyan.opacity(0.5))
        drawBone(rs, rh, col: .cyan.opacity(0.5))
        drawBone(ls, le, col: .mint)
        drawBone(le, lw, col: .mint)
        drawBone(rs, re, col: Color(red: 0.98, green: 0.78, blue: 0.22))
        drawBone(re, rw, col: Color(red: 0.98, green: 0.78, blue: 0.22))
        for j in [ls, le, lw, rs, re, rw] { drawJoint(j, col: .white) }

        if expr.poseAngles.valid {
            if let ls {
                let txt = Text("L \(Int(expr.poseAngles.leftArmToBodyDeg.rounded()))Â°")
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundColor(.mint)
                context.draw(txt, at: CGPoint(x: ls.x - 18, y: ls.y - 14))
            }
            if let le {
                let txt = Text("ELB \(Int(expr.poseAngles.leftElbowBendDeg.rounded()))Â°")
                    .font(.system(size: 9, weight: .semibold, design: .monospaced))
                    .foregroundColor(.white.opacity(0.85))
                context.draw(txt, at: CGPoint(x: le.x - 18, y: le.y + 14))
            }
            if let rs {
                let txt = Text("R \(Int(expr.poseAngles.rightArmToBodyDeg.rounded()))Â°")
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundColor(Color(red: 0.98, green: 0.78, blue: 0.22))
                context.draw(txt, at: CGPoint(x: rs.x + 18, y: rs.y - 14))
            }
            if let re {
                let txt = Text("ELB \(Int(expr.poseAngles.rightElbowBendDeg.rounded()))Â°")
                    .font(.system(size: 9, weight: .semibold, design: .monospaced))
                    .foregroundColor(.white.opacity(0.85))
                context.draw(txt, at: CGPoint(x: re.x + 18, y: re.y + 14))
            }
        }

        let moodText = Text(expr.moodLabel.uppercased())
            .font(.system(size: 11, weight: .bold, design: .monospaced))
            .foregroundColor(.white)
        context.draw(moodText, at: CGPoint(x: center.x, y: center.y + r + 16))
    }

    private func drawOscilloscope(context: inout GraphicsContext, size: CGSize, samples: [Float]) {
        // Directional swish trail banner when fast horizontal motion fires
        if abs(engine.lastSwishDirection) > 0.1 {
            let dirArrow = engine.lastSwishDirection > 0 ? "SWISH >>>" : "<<< SWISH"
            let swishTxt = Text(dirArrow)
                .font(.system(size: 10, weight: .black, design: .monospaced))
                .foregroundColor(Color(red: 0.98, green: 0.74, blue: 0.20).opacity(0.9))
            context.draw(swishTxt, at: CGPoint(x: size.width * (engine.lastSwishDirection > 0 ? 0.75 : 0.25), y: size.height * 0.22))
        }
        guard samples.count > 1 else { return }
        let baseY = size.height * (consoleExpanded ? 0.48 : 0.78)
        let amp: CGFloat = 34
        var path = Path()
        for i in 0..<samples.count {
            let x = size.width * CGFloat(i) / CGFloat(samples.count - 1)
            let y = baseY - CGFloat(samples[i]) * amp
            if i == 0 {
                path.move(to: CGPoint(x: x, y: y))
            } else {
                path.addLine(to: CGPoint(x: x, y: y))
            }
        }
        context.stroke(
            path,
            with: .linearGradient(
                Gradient(colors: [.cyan, Color(red: 0.65, green: 0.42, blue: 1.0), Color(red: 0.98, green: 0.74, blue: 0.20)]),
                startPoint: CGPoint(x: 0, y: baseY),
                endPoint: CGPoint(x: size.width, y: baseY)
            ),
            lineWidth: 2.2
        )
    }

    // MARK: - VisionOS Floating Glass HUD & Dock

    private var topBar: some View {
        HStack(spacing: 8) {
            if let onClose {
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 34, height: 38)
                        .background(.ultraThinMaterial, in: Circle())
                        .overlay(Circle().stroke(Color.white.opacity(0.18), lineWidth: 0.7))
                }
            }

            Button {
                showGuide = true
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: "waveform.path")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(.cyan)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("SOUNDJESTER")
                            .font(.system(size: 12, weight: .black, design: .monospaced))
                            .tracking(0.6)
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                            .foregroundStyle(.white)
                        Text(engine.isMuted
                             ? (engine.isSynthPreviewActive ? "PREVIEW · OTHERWISE PAUSED" : "OUTPUT PAUSED")
                             : "SPATIAL INSTRUMENT")
                            .font(.system(size: 10, weight: .bold, design: .monospaced))
                            .lineLimit(1)
                            .minimumScaleFactor(0.72)
                            .foregroundStyle(engine.isMuted && !engine.isSynthPreviewActive ? .orange : .white.opacity(0.68))
                    }
                }
                .padding(.horizontal, 10)
                .frame(height: 40)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 13))
                .overlay(
                    RoundedRectangle(cornerRadius: 13)
                        .stroke(Color.cyan.opacity(0.22), lineWidth: 0.8)
                )
            }

            Spacer(minLength: 2)

            Button {
                showHeartClockSheet = true
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "heart.fill")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(heartClock.beatFlash ? .red : (heartClock.isRunning ? .pink : .white.opacity(0.6)))
                        .scaleEffect(heartClock.beatFlash ? 1.22 : 1.0)
                        .animation(.easeOut(duration: 0.08), value: heartClock.beatFlash)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(heartClock.isRunning
                             ? (heartClock.hasLiveReading ? "\(Int(heartClock.effectiveBPM.rounded()))" : "--")
                             : "HR")
                            .font(.system(size: 11, weight: .black, design: .monospaced))
                            .foregroundStyle(heartClock.isRunning ? .white : .white.opacity(0.75))
                        if heartClock.isRunning {
                            Text(heartClock.trackingState == .holdFreewheel ? "HOLD" : "BPM")
                                .font(.system(size: 7, weight: .black, design: .monospaced))
                                .foregroundStyle(heartClock.trackingState == .holdFreewheel ? .yellow : .mint)
                        }
                    }
                }
                .padding(.horizontal, 8)
                .frame(height: 38)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12))
                .overlay(
                    RoundedRectangle(cornerRadius: 12)
                        .stroke(
                            heartClock.isRunning
                                ? (heartClock.trackingState == .holdFreewheel ? Color.yellow.opacity(0.65) : Color.pink.opacity(0.65))
                                : Color.white.opacity(0.16),
                            lineWidth: 0.9
                        )
                )
            }
            .buttonStyle(.plain)

            VStack(alignment: .trailing, spacing: 2) {
                Text("LIVE NOTE")
                    .font(.system(size: 12, weight: .bold, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.48))
                Text(engine.activeNoteLabel)
                    .font(.system(size: 14, weight: .black, design: .monospaced))
                    .lineLimit(1)
                    .foregroundStyle(.cyan)
            }
            .frame(width: 66)

            Button {
                engine.toggleMute()
            } label: {
                Image(systemName: engine.isMuted ? "play.fill" : "stop.fill")
                    .font(.system(size: 12, weight: .black))
                    .foregroundStyle(engine.isMuted ? .mint : .white)
                    .frame(width: 38, height: 38)
                    .background(engine.isMuted ? Color.mint.opacity(0.16) : Color.red.opacity(0.30), in: Circle())
                    .overlay(Circle().stroke(engine.isMuted ? Color.mint.opacity(0.55) : Color.red.opacity(0.45), lineWidth: 0.8))
            }
            .accessibilityLabel(engine.isMuted ? "Resume sound and MIDI" : "Stop sound and MIDI")

            Menu {
                Button {
                    showConnectionWizard = true
                } label: {
                    Label("Connection & MIDI Setup", systemImage: "antenna.radiowaves.left.and.right")
                }
                Button {
                    showHeartClockSheet = true
                } label: {
                    Label("Heartbeat MIDI Clock", systemImage: "heart.fill")
                }
                Divider()
                Button {
                    engine.randomizeSetup()
                } label: {
                    Label("Randomize sound", systemImage: "die.face.5.fill")
                }
                Button {
                    engine.cycleLoop()
                } label: {
                    Label("Loop: \(engine.loopState.rawValue)", systemImage: "repeat")
                }
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        terrainStyle = terrainStyle.next
                    }
                } label: {
                    Label("Visualization: \(terrainStyle.rawValue)", systemImage: terrainStyle.iconName)
                }
                Button {
                    engine.showCameraFeed.toggle()
                } label: {
                    Label(engine.showCameraFeed ? "Hide camera view" : "Show camera view", systemImage: "camera")
                }
                Button {
                    engine.toggleMute()
                } label: {
                    Label(engine.isMuted ? "Resume sound and MIDI" : "Stop sound and MIDI", systemImage: engine.isMuted ? "speaker.wave.2.fill" : "speaker.slash.fill")
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 14, weight: .black))
                    .foregroundStyle(.cyan)
                    .frame(width: 36, height: 36)
                    .background(.ultraThinMaterial, in: Capsule())
                    .overlay(Circle().stroke(Color.cyan.opacity(0.3), lineWidth: 0.7))
            }
            .accessibilityLabel("More controls")
            .accessibilityHint("Sound, loop, visualization, and camera controls")
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 17))
        .overlay(
            RoundedRectangle(cornerRadius: 17)
                .stroke(
                    LinearGradient(
                        colors: [.cyan.opacity(0.24), .purple.opacity(0.14)],
                        startPoint: .leading,
                        endPoint: .trailing
                    ),
                    lineWidth: 0.8
                )
        )
    }

    private var modeHintText: String {
        if engine.controllerOnly {
            switch engine.mode {
            case .motionSonification:
                return engine.lidarTracksDistance
                    ? "LiDAR DISTANCE â†’ PITCH"
                    : "ROOM MOTION â†’ MIDI NOTES & CONTROLS"
            case .theremin: return "DISTANCE = PITCH Â· HEIGHT = VOLUME"
            case .expression:
                return engine.sensorSource == .rearLiDAR
                    ? "BODY POSE + FACE â†’ MIDI"
                    : "FACE + HANDS â†’ MIDI"
            default: break
            }
        }
        switch engine.mode {
        case .motionSonification:
            return engine.lidarTracksDistance && engine.sensorSource == .rearLiDAR
                ? "LiDAR distance â†’ pitch Â· move closer / farther"
                : "Room motion â†’ notes Â· touch orb for control"
        case .multiLayer: return "Wave in zones or touch orb"
        case .theremin: return "Distance = pitch Â· Height = volume"
        case .dualHandTheremin: return "Each hand controls one sound: depth = pitch Â· height = level"
        case .environmentalOrchestra: return "Point rear LiDAR at room & sweep"
        case .expression:
            if engine.sensorSource == .rearLiDAR {
                return "Rear camera Â· body pose and expression"
            }
            return engine.isTrueDepthSupported
                ? "TrueDepth camera Â· face, eyes and brows"
                : "TrueDepth unavailable Â· rear camera fallback"
        }
    }

    private var controllerModeDescription: String {
        switch engine.mode {
        case .theremin:
            return "DISTANCE â†’ PITCH Â· HEIGHT â†’ VOLUME"
        case .dualHandTheremin:
            return "EACH HAND â†’ ITS OWN SOUND Â· DEPTH â†’ PITCH Â· HEIGHT â†’ LEVEL"
        case .expression:
            return engine.sensorSource == .rearLiDAR
                ? "BODY POSE + FACE â†’ MIDI"
                : "FACE + HANDS â†’ MIDI"
        default:
            return engine.lidarTracksDistance
                ? "LiDAR DISTANCE â†’ MIDI PITCH"
                : "ROOM MOTION â†’ MIDI NOTES & CONTROLS"
        }
    }

    private var sensorContextBar: some View {
        let isHandMode = engine.mode == .theremin || engine.mode == .dualHandTheremin
        let hasHeldHand = engine.handSnapshot.hands.contains(where: \.isOutOfRange)
        let hasDetectedHand = engine.handSnapshot.handCount > 0
        let hasTouchInput = engine.activeTouchNormalized != nil
        let expressionLive = engine.expressionState.detected
        let motionLive = engine.motionSnapshot.motionMagnitude > 0.025
        let statusTitle: String
        let statusColor: Color
        if isHandMode {
            if hasHeldHand {
                statusTitle = "OUT OF RANGE Â· HOLDING LAST VALUE"
                statusColor = .orange
            } else if hasDetectedHand || hasTouchInput {
                statusTitle = hasTouchInput && !hasDetectedHand ? "TOUCH CONTROL LIVE" : "HAND TRACKING LIVE"
                statusColor = .mint
            } else {
                statusTitle = "WAITING FOR HAND"
                statusColor = .orange
            }
        } else if engine.mode == .expression {
            if engine.trackingDiagnostic != nil {
                statusTitle = "TRACKING NEEDS ATTENTION"
            } else if engine.sensorSource == .frontTrueDepth && !engine.isTrueDepthSupported {
                statusTitle = "TRUEDEPTH UNAVAILABLE Â· REAR FALLBACK"
            } else {
                statusTitle = expressionLive ? "EXPRESSION TRACKING LIVE" : "WAITING FOR FACE / BODY"
            }
            statusColor = expressionLive && engine.trackingDiagnostic == nil
                && !(engine.sensorSource == .frontTrueDepth && !engine.isTrueDepthSupported)
                ? .mint
                : .orange
        } else if engine.lidarTracksDistance {
            statusTitle = "LiDAR DISTANCE Â· \(String(format: "%.2f m", engine.motionSnapshot.proximityMeters))"
            statusColor = .cyan
        } else {
            statusTitle = motionLive ? "LiDAR MOTION LIVE" : "LiDAR READY Â· MOVE IN VIEW"
            statusColor = motionLive ? .mint : .orange
        }

        return HStack(spacing: 9) {
            Circle()
                .fill(statusColor)
                .frame(width: 8, height: 8)
                .shadow(color: statusColor.opacity(0.75), radius: 5)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(statusTitle)
                        .font(.system(size: 12, weight: .black, design: .monospaced))
                        .foregroundStyle(statusColor)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                    let handCount = engine.handSnapshot.handCount
                    Text(handCount == 0 ? "0 HANDS" : (handCount == 1 ? "1 HAND" : "\(handCount) HANDS"))
                        .font(.system(size: 9, weight: .black, design: .monospaced))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(
                            handCount >= 2 ? Color.mint.opacity(0.24) : (handCount == 1 ? Color.cyan.opacity(0.22) : Color.white.opacity(0.08)),
                            in: Capsule()
                        )
                        .foregroundStyle(handCount >= 2 ? .mint : (handCount == 1 ? .cyan : .white.opacity(0.5)))
                }
                Text(engine.trackingDiagnostic ?? modeHintText)
                    .font(.system(size: 11, weight: engine.trackingDiagnostic == nil ? .medium : .bold, design: .monospaced))
                    .foregroundStyle(engine.trackingDiagnostic == nil ? .white.opacity(0.72) : .orange)
                    .lineLimit(2)
                    .minimumScaleFactor(0.85)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button {
                faceMapperTab = activeTab == .controller ? .midi : .synth
            } label: {
                Label("FACE MAP", systemImage: "face.smiling.inverse")
                    .font(.system(size: 11, weight: .black, design: .monospaced))
                    .labelStyle(.titleAndIcon)
                    .foregroundStyle(.cyan)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .frame(minHeight: 40)
                    .background(Color.cyan.opacity(0.14), in: Capsule())
                    .overlay(Capsule().stroke(Color.cyan.opacity(0.42), lineWidth: 0.8))
            }
            if isHandMode {
                Button {
                    showHandCalibrationSheet = true
                } label: {
                    Label("HAND CAL", systemImage: "scope")
                        .font(.system(size: 11, weight: .black, design: .monospaced))
                        .foregroundStyle(.mint)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 7)
                        .frame(minHeight: 40)
                        .background(Color.mint.opacity(0.11), in: Capsule())
                        .overlay(Capsule().stroke(Color.mint.opacity(0.35), lineWidth: 0.7))
                }
            }
            if engine.mode == .expression && engine.sensorSource == .rearLiDAR {
                Button {
                    showHandCalibrationSheet = true
                } label: {
                    Label("RANGE", systemImage: "ruler")
                        .font(.system(size: 11, weight: .black, design: .monospaced))
                        .foregroundStyle(.mint)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 7)
                        .frame(minHeight: 40)
                        .background(Color.mint.opacity(0.11), in: Capsule())
                        .overlay(Capsule().stroke(Color.mint.opacity(0.35), lineWidth: 0.7))
                }
            }
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 9)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 13))
        .overlay(
            RoundedRectangle(cornerRadius: 13)
                .stroke(Color.white.opacity(0.12), lineWidth: 0.7)
        )
    }

    private var modeSelectorBar: some View {
        HStack(spacing: 5) {
            inputModeButton("HAND", detail: "FRONT", icon: "hand.raised.fill", mode: .theremin, sensor: .frontTrueDepth)
            inputModeButton("HANDS", detail: "2 HANDS", icon: "hands.sparkles.fill", mode: .dualHandTheremin, sensor: .frontTrueDepth)
            inputModeButton(
                "FACE",
                detail: engine.isTrueDepthSupported ? "FRONT" : "BACK",
                icon: "face.smiling.inverse",
                mode: .expression,
                sensor: .frontTrueDepth
            )
            inputModeButton("BODY", detail: "BACK", icon: "figure.arms.open", mode: .expression, sensor: .rearLiDAR)
            inputModeButton("LiDAR", detail: "BACK", icon: "sensor.tag.radiowaves.forward.fill", mode: .motionSonification, sensor: .rearLiDAR)
        }
    }

    private func inputModeButton(
        _ title: String,
        detail: String,
        icon: String,
        mode: SoundscapeMode,
        sensor: SensorSourceMode
    ) -> some View {
        let active = engine.mode == mode && engine.sensorSource == sensor
        return Button {
            engine.selectPerformance(mode: mode, sensor: sensor)
        } label: {
            VStack(spacing: 3) {
                Image(systemName: icon)
                    .font(.system(size: 12, weight: .bold))
                Text(title)
                    .font(.system(size: 12, weight: .black, design: .monospaced))
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                Text(detail)
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .opacity(0.65)
            }
            .foregroundStyle(active ? .black : .white.opacity(0.78))
            .frame(maxWidth: .infinity, minHeight: 48)
            .background(active ? Color.cyan : Color.white.opacity(0.075), in: RoundedRectangle(cornerRadius: 11))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    private func sensorSelectorButton(
        _ title: String,
        detail: String,
        icon: String,
        sensor: SensorSourceMode
    ) -> some View {
        let active = engine.sensorSource == sensor
        return Button {
            guard !active else { return }
            let defaultMode: SoundscapeMode = sensor == .frontTrueDepth ? .expression : .motionSonification
            engine.selectPerformance(mode: defaultMode, sensor: sensor)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 13, weight: .bold))
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(.system(size: 13, weight: .black, design: .monospaced))
                    Text(detail)
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .opacity(active ? 0.7 : 0.48)
                }
                Spacer(minLength: 0)
                if active {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 11, weight: .bold))
                }
            }
            .foregroundStyle(active ? .black : .white.opacity(0.78))
            .padding(.horizontal, 11)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background {
                RoundedRectangle(cornerRadius: 12)
                    .fill(active
                          ? LinearGradient(colors: [.cyan, Color(red: 0.42, green: 0.82, blue: 0.98)], startPoint: .topLeading, endPoint: .bottomTrailing)
                          : LinearGradient(colors: [Color.white.opacity(0.09), Color.white.opacity(0.045)], startPoint: .top, endPoint: .bottom))
            }
            .overlay(
                RoundedRectangle(cornerRadius: 12)
                    .stroke(active ? Color.cyan.opacity(0.65) : Color.white.opacity(0.12), lineWidth: 0.8)
            )
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    private func performanceModeButton(
        _ title: String,
        subtitle: String,
        icon: String,
        mode: SoundscapeMode,
        sensor: SensorSourceMode
    ) -> some View {
        let active = engine.mode == mode && engine.sensorSource == sensor
        return Button {
            engine.selectPerformance(mode: mode, sensor: sensor)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 13, weight: .semibold))
                    .frame(width: 18)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 12, weight: .black, design: .monospaced))
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                    Text(subtitle)
                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                        .opacity(active ? 0.72 : 0.52)
                }
                Spacer(minLength: 0)
                if active {
                    Image(systemName: "checkmark")
                        .font(.system(size: 11, weight: .black))
                }
            }
            .foregroundStyle(active ? .black : .white)
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, minHeight: 47)
            .background {
                RoundedRectangle(cornerRadius: 12)
                    .fill(active
                          ? LinearGradient(colors: [Color.mint, Color.cyan], startPoint: .topLeading, endPoint: .bottomTrailing)
                          : LinearGradient(colors: [Color.white.opacity(0.075), Color.white.opacity(0.035)], startPoint: .top, endPoint: .bottom))
            }
            .overlay(
                RoundedRectangle(cornerRadius: 12)
                    .stroke(active ? Color.mint.opacity(0.7) : Color.white.opacity(0.12), lineWidth: 0.8)
            )
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    private var floatingGlassDock: some View {
        HStack(spacing: 5) {
            ForEach(ConsoleTab.allCases) { tab in
                let isSelected = consoleExpanded && activeTab == tab
                dockButton(
                    title: tab.rawValue,
                    icon: tab.iconName,
                    active: isSelected
                ) {
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
                        if consoleExpanded && activeTab == tab {
                            consoleExpanded = false
                        } else {
                            activeTab = tab
                            consoleExpanded = true
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(
            Capsule()
                .stroke(
                    LinearGradient(
                        colors: [.cyan.opacity(0.45), Color(red: 0.65, green: 0.35, blue: 1.0).opacity(0.45)],
                        startPoint: .leading,
                        endPoint: .trailing
                    ),
                    lineWidth: 0.9
                )
        )
        .simultaneousGesture(
            DragGesture(minimumDistance: 24).onEnded { value in
                if value.translation.height < -24 {
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
                        consoleExpanded = true
                    }
                } else if value.translation.height > 24 {
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
                        consoleExpanded = false
                    }
                }
            }
        )
    }

    private func dockButton(title: String, icon: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 2) {
                Image(systemName: icon)
                    .font(.system(size: 12, weight: .bold))
                Text(title)
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
            .foregroundStyle(active ? .black : .white.opacity(0.9))
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
            .background(active ? Color.cyan : Color.white.opacity(0.08))
            .clipShape(Capsule())
        }
    }

    private func expressionControls(for sensor: SensorSourceMode) -> [ExpressionControl] {
        if sensor == .frontTrueDepth {
            return [.smile, .frown, .mouth, .leftBrow, .rightBrow, .leftEye, .rightEye, .headTiltLeft, .headTiltRight]
        }
        return [.reach, .armSpread, .horizontal, .headTiltLeft, .headTiltRight]
    }

    // MARK: - Two focused instrument interfaces

    private var instrumentConsole: some View {
        ScrollView(showsIndicators: true) {
            Group {
                consoleHandle
                if activeTab == .synth {
                    synthInterface
                } else {
                    midiInterface
                }
            }
            .padding(12)
        }
        .frame(maxHeight: verticalSizeClass == .compact ? 255 : 350)
        .background(
            LinearGradient(
                colors: [
                    Color(red: 0.11, green: 0.12, blue: 0.14),
                    Color(red: 0.06, green: 0.065, blue: 0.08)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        )
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(Color.white.opacity(0.14), lineWidth: 1)
        )
        .overlay(
            VStack {
                HStack {
                    rackScrewView
                    Spacer()
                    rackScrewView
                }
                Spacer()
                HStack {
                    rackScrewView
                    Spacer()
                    rackScrewView
                }
            }
            .padding(6)
            .allowsHitTesting(false)
        )
        .shadow(color: .black.opacity(0.55), radius: 14, y: 6)
    }

    private var rackScrewView: some View {
        ZStack {
            Circle()
                .fill(
                    RadialGradient(
                        colors: [Color(white: 0.42), Color(white: 0.16)],
                        center: .topLeading,
                        startRadius: 0.5,
                        endRadius: 5
                    )
                )
                .frame(width: 8, height: 8)
                .overlay(Circle().stroke(Color.black.opacity(0.75), lineWidth: 0.8))
            Rectangle()
                .fill(Color.black.opacity(0.65))
                .frame(width: 5, height: 1)
                .rotationEffect(.degrees(35))
        }
    }

    private var consoleHandle: some View {
        HStack(spacing: 8) {
            Capsule()
                .fill(Color.white.opacity(0.42))
                .frame(width: 34, height: 4)
            Text(activeTab.rawValue.uppercased())
                .font(.system(size: 10, weight: .black, design: .monospaced))
                .foregroundStyle(.white.opacity(0.75))
            Spacer()
            Button {
                withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
                    consoleExpanded = false
                }
            } label: {
                Label("Hide", systemImage: "chevron.down")
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundStyle(.cyan)
            }
            .buttonStyle(.plain)
        }
        .frame(minHeight: 28)
        .contentShape(Rectangle())
        .simultaneousGesture(
            DragGesture(minimumDistance: 18).onEnded { value in
                if value.translation.height > 24 {
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
                        consoleExpanded = false
                    }
                }
            }
        )
    }

    private var synthInterface: some View {
        VStack(alignment: .leading, spacing: 11) {
            // 2035 Active Gesture & Deadpan → Build → Drop Telemetry Bar
            activeGestureTelemetry2035

            // Quick Instant Vibe Strip (Trance Ambience / 303 Acid / Randomize)
            HStack(spacing: 6) {
                Button {
                    engine.applyVibe(.space)
                    engine.updateArpeggiator { $0.enabled = true; $0.evolveAmount = 0.85; $0.filterSweepDepth = 0.78 }
                } label: {
                    Text("TRANCE")
                        .font(.system(size: 10, weight: .black, design: .monospaced))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                        .foregroundStyle(engine.selectedVibe == .space ? .black : .white.opacity(0.88))
                        .background(engine.selectedVibe == .space ? Color(red: 0.25, green: 0.92, blue: 0.55) : Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 7))
                }
                .buttonStyle(.plain)

                Button {
                    engine.applyVibe(.acid)
                    engine.updateArpeggiator { $0.enabled = true; $0.pattern = .acid303; $0.acidSlideEnabled = true; $0.filterResonance = 0.68 }
                } label: {
                    Text("303 ACID")
                        .font(.system(size: 10, weight: .black, design: .monospaced))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                        .foregroundStyle(engine.selectedVibe == .acid ? .black : .white.opacity(0.88))
                        .background(engine.selectedVibe == .acid ? Color(red: 0.96, green: 0.62, blue: 0.16) : Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 7))
                }
                .buttonStyle(.plain)

                Button {
                    engine.randomizeSetup()
                    engine.updateArpeggiator { $0.enabled = true; $0.evolveAmount = 0.85 }
                } label: {
                    Label("RANDOM", systemImage: "shuffle")
                        .font(.system(size: 10, weight: .black, design: .monospaced))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                        .foregroundStyle(.black)
                        .background(Color(red: 0.98, green: 0.72, blue: 0.24), in: RoundedRectangle(cornerRadius: 7))
                }
                .buttonStyle(.plain)
            }

            // Live Hand Pinch → Cutoff & Finger Count Strip (Auto-Default Hand Size)
            handPinchTelemetryStrip

            HStack {
                Text("SOUND CHARACTER")
                    .font(.system(size: 10, weight: .black, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.55))
                Spacer()
                Button {
                    showGestureWizard = true
                } label: {
                    Label("FACE WIZARD", systemImage: "wand.and.stars")
                        .font(.system(size: 9.5, weight: .black, design: .monospaced))
                        .foregroundStyle(Color(red: 0.25, green: 0.92, blue: 0.55))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(Color(red: 0.25, green: 0.92, blue: 0.55).opacity(0.14), in: Capsule())
                        .overlay(Capsule().stroke(Color(red: 0.25, green: 0.92, blue: 0.55).opacity(0.35), lineWidth: 0.8))
                }
                .buttonStyle(.plain)
            }

            LazyVGrid(columns: [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)], spacing: 6) {
                ForEach(SynthVibe.allCases) { vibe in
                    let active = engine.selectedVibe == vibe
                    Button {
                        engine.applyVibe(vibe)
                    } label: {
                        Text(vibe.rawValue)
                            .font(.system(size: 10, weight: .black, design: .monospaced))
                            .lineLimit(1)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 7)
                            .foregroundStyle(active ? .black : .white.opacity(0.85))
                            .background(active ? Color.white : Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
                    }
                    .buttonStyle(.plain)
                }
            }

            HStack(spacing: 8) {
                Text("RESPONSE")
                    .font(.system(size: 10, weight: .black, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.65))
                Picker("Sensor Response", selection: $engine.sensorResponseRate) {
                    ForEach(SensorResponseRate.allCases) { rate in
                        Text(rate.rawValue).tag(rate)
                    }
                }
                .pickerStyle(.segmented)
            }

            HStack(spacing: 7) {
                SelectionListButton(
                    title: "Scale",
                    selection: $engine.scale,
                    options: MusicalScale.allCases,
                    displayName: \.rawValue
                ) {
                    compactSelectorLabel(title: "SCALE", value: engine.scale.rawValue, tint: .cyan)
                }
                SelectionListButton(
                    title: "Root note",
                    selection: $engine.rootSemitone,
                    options: Array(0..<MusicalPitchMapper.rootNoteNames.count),
                    displayName: { MusicalPitchMapper.rootNoteNames[$0] }
                ) {
                    compactSelectorLabel(
                        title: "ROOT",
                        value: MusicalPitchMapper.rootNoteNames[engine.rootSemitone],
                        tint: .mint
                    )
                }
                Spacer(minLength: 0)
            }

            HStack(spacing: 6) {
                Button {
                    engine.harmonyEnabled.toggle()
                } label: {
                    Label(engine.harmonyEnabled ? "CHORD ON" : "SINGLE NOTE", systemImage: "music.note.list")
                        .font(.system(size: 9, weight: .black, design: .monospaced))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 6)
                        .background(engine.harmonyEnabled ? Color.cyan : Color.white.opacity(0.09), in: Capsule())
                        .foregroundStyle(engine.harmonyEnabled ? .black : .white)
                }
                .buttonStyle(.plain)

                Button {
                    engine.scale = .major
                } label: {
                    Text("MAJOR")
                        .font(.system(size: 9, weight: .black, design: .monospaced))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 6)
                        .background(engine.scale == .major ? Color.mint : Color.white.opacity(0.09), in: Capsule())
                        .foregroundStyle(engine.scale == .major ? .black : .white)
                }
                .buttonStyle(.plain)

                Button {
                    engine.scale = .minor
                } label: {
                    Text("MINOR")
                        .font(.system(size: 9, weight: .black, design: .monospaced))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 6)
                        .background(engine.scale == .minor ? Color.purple : Color.white.opacity(0.09), in: Capsule())
                        .foregroundStyle(.white)
                }
                .buttonStyle(.plain)

                Spacer(minLength: 0)
            }

            if engine.mode == .dualHandTheremin {
                handChannelMixerSection
            } else if engine.mode == .theremin || engine.mode == .expression {
                synthVoiceMixerSection
            } else {
                primarySoundSelector
            }

            handGesturesQuickCard

            magicArpeggiatorSection

            DisclosureGroup("CALIBRATE HAND DISTANCE") {
                handCalibrationPanel
                    .padding(.top, 6)
            }
            .font(.system(size: 13, weight: .bold, design: .monospaced))
            .tint(.cyan)

            DisclosureGroup("ALL EFFECTS") {
                effectsRackSection
                    .padding(.top, 6)
            }
            .font(.system(size: 13, weight: .bold, design: .monospaced))
            .tint(.cyan)
        }
    }

    private func synthVoiceRow(_ voice: Binding<SynthVoiceConfig>) -> some View {
        // Sleek 1-row frosted-glass sound strip
        HStack(spacing: 6) {
            Toggle("", isOn: voice.enabled)
                .labelsHidden()
                .tint(.cyan)
                .scaleEffect(0.80)
                .frame(width: 42)
            Text(voice.wrappedValue.name)
                .font(.system(size: 10, weight: .black, design: .monospaced))
                .foregroundStyle(voice.wrappedValue.enabled ? .white : .white.opacity(0.45))
                .frame(width: 46, alignment: .leading)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
            SelectionListButton(
                title: "Sound",
                selection: Binding(
                    get: { voice.wrappedValue.engine },
                    set: { engine.setSynthVoiceEngine(id: voice.wrappedValue.id, engine: $0) }
                ),
                options: SynthEngineType.allCases,
                displayName: \.shortName
            ) {
                Text(voice.wrappedValue.engine.shortName)
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .lineLimit(1)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 5)
                    .background(Color.cyan.opacity(0.18), in: Capsule())
                    .foregroundStyle(.cyan)
            }
            Slider(value: voice.volume, in: 0...0.8)
                .tint(.cyan)
            Button {
                engine.previewSynthVoice(id: voice.wrappedValue.id)
            } label: {
                Image(systemName: "play.fill")
                    .font(.system(size: 10, weight: .black))
                    .foregroundStyle(.mint)
                    .padding(6)
                    .background(Color.mint.opacity(0.16), in: Circle())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 10))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(voice.wrappedValue.enabled ? Color.cyan.opacity(0.32) : Color.white.opacity(0.10), lineWidth: 0.8)
        )
    }

    private var synthVoiceMixerSection: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("SOUND VOICES Â· ENABLE EACH PART")
                .font(.system(size: 11, weight: .black, design: .monospaced))
                .foregroundStyle(.white.opacity(0.72))
            ForEach($engine.synthVoices) { $voice in
                synthVoiceRow($voice)
            }
        }
    }

    private var handChannelMixerSection: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("HAND SOUNDS Â· ENABLE EACH PART")
                .font(.system(size: 11, weight: .black, design: .monospaced))
                .foregroundStyle(.white.opacity(0.72))
            Text("Each hand controls its own sound. Depth sets pitch; height sets volume.")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.white.opacity(0.64))
                .fixedSize(horizontal: false, vertical: true)
            ForEach($engine.handChannels) { $channel in
                if channel.id < engine.handChannelCount {
                    handChannelRow(channel: $channel)
                }
            }
        }
    }

    private func handChannelRow(channel: Binding<HandChannelConfig>) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Toggle("", isOn: channel.enabled)
                    .labelsHidden()
                    .tint(.cyan)
                    .scaleEffect(0.82)
                Text("HAND \(channel.wrappedValue.id + 1)")
                    .font(.system(size: 9, weight: .black, design: .monospaced))
                    .foregroundStyle(.white)
                    .frame(width: 50, alignment: .leading)
                SelectionListButton(
                    title: "Hand sound",
                    selection: Binding(
                        get: { channel.wrappedValue.engine },
                        set: { engine.setHandChannelEngine(id: channel.wrappedValue.id, engine: $0) }
                    ),
                    options: SynthEngineType.allCases,
                    displayName: \.shortName
                ) {
                    compactSelectorLabel(
                        title: "SOUND",
                        value: channel.wrappedValue.engine.shortName,
                        tint: .cyan
                    )
                }
                Spacer(minLength: 0)
            }
            HStack(spacing: 6) {
                Text("LEVEL")
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.58))
                Slider(value: channel.volume, in: 0...1)
                    .tint(.cyan)
                Button {
                    engine.previewHandChannel(id: channel.wrappedValue.id)
                } label: {
                    Label("TEST", systemImage: "play.fill")
                        .font(.system(size: 9, weight: .black, design: .monospaced))
                        .foregroundStyle(.mint)
                }
                .buttonStyle(.plain)
                Text("\(Int(channel.wrappedValue.volume * 100))%")
                    .font(.system(size: 9, weight: .bold, design: .monospaced))
                    .foregroundStyle(.cyan)
                    .frame(width: 30, alignment: .trailing)
            }
            HStack(spacing: 6) {
                SelectionListButton(
                    title: "Hand trigger",
                    selection: Binding(
                        get: { channel.wrappedValue.expressionGate },
                        set: { engine.setHandChannelGate(id: channel.wrappedValue.id, control: $0) }
                    ),
                    options: expressionControls(for: engine.sensorSource).map { Optional($0) } + [nil],
                    displayName: { $0?.rawValue ?? "No gate (free run)" }
                ) {
                    compactSelectorLabel(
                        title: "TRIGGER",
                        value: channel.wrappedValue.expressionGate?.rawValue ?? "No gate",
                        tint: .mint
                    )
                }
                if channel.wrappedValue.expressionGate != nil {
                    Button(channel.wrappedValue.expressionGateWhenAbove ? "ABOVE" : "BELOW") {
                        channel.expressionGateWhenAbove.wrappedValue.toggle()
                    }
                    .font(.system(size: 11, weight: .black, design: .monospaced))
                    .foregroundStyle(.mint)
                    Slider(value: channel.expressionGateThreshold, in: 0...1)
                        .tint(.mint)
                    Text("\(Int(channel.wrappedValue.expressionGateThreshold * 100))")
                        .font(.system(size: 11, weight: .bold, design: .monospaced))
                        .foregroundStyle(.mint)
                }
            }
        }
        .padding(8)
        .background(Color.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 9))
    }

    private var primarySoundSelector: some View {
        HStack {
            Text(engine.mode == .expression ? "FACE SOUND" : "MAIN SOUND")
                .font(.system(size: 9, weight: .black, design: .monospaced))
                .foregroundStyle(.white.opacity(0.62))
            Spacer()
            SelectionListButton(
                title: "Instrument",
                selection: Binding(
                    get: { engine.selectedEngine },
                    set: { engine.selectMainSynthEngine($0) }
                ),
                options: SynthEngineType.allCases,
                displayName: \.shortName
            ) {
                compactSelectorLabel(title: "INSTRUMENT", value: engine.selectedEngine.shortName, tint: .cyan)
            }
        }
    }

    private var handGesturesQuickCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label("HAND GESTURES", systemImage: "hand.raised.fingers.spread.fill")
                    .font(.system(size: 10, weight: .black, design: .monospaced))
                    .foregroundStyle(.mint)
                Spacer()
                Text(engine.handSnapshot.primaryHand.detected
                     ? "\(engine.handSnapshot.primaryHand.fingerCount) FINGERS · \(engine.handSnapshot.handCount)H"
                     : "SHOW HAND TO CAMERA")
                    .font(.system(size: 9, weight: .bold, design: .monospaced))
                    .foregroundStyle(engine.handSnapshot.primaryHand.detected ? .cyan : .white.opacity(0.45))
            }
            HStack(spacing: 6) {
                SelectionListButton(
                    title: "Fist / Fingers (0–5)",
                    selection: $engine.gestureMapping.fingerCountTarget,
                    options: GestureEffectTarget.allCases,
                    displayName: \.rawValue
                ) {
                    compactSelectorLabel(
                        title: "FIST/FINGERS",
                        value: engine.gestureMapping.fingerCountTarget.rawValue,
                        tint: .mint
                    )
                }
                SelectionListButton(
                    title: "Hand Size",
                    selection: $engine.gestureMapping.handSizeTarget,
                    options: GestureEffectTarget.allCases,
                    displayName: \.rawValue
                ) {
                    compactSelectorLabel(
                        title: "HAND SIZE",
                        value: engine.gestureMapping.handSizeTarget.rawValue,
                        tint: .cyan
                    )
                }
                SelectionListButton(
                    title: "Two-Hand Spread",
                    selection: $engine.gestureMapping.twoHandSpreadTarget,
                    options: GestureEffectTarget.allCases,
                    displayName: \.rawValue
                ) {
                    compactSelectorLabel(
                        title: "2-HAND",
                        value: engine.gestureMapping.twoHandSpreadTarget.rawValue,
                        tint: .purple
                    )
                }
            }
        }
        .padding(8)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 11))
        .overlay(RoundedRectangle(cornerRadius: 11).stroke(Color.mint.opacity(0.25), lineWidth: 0.8))
    }

    private var magicArpeggiatorSection: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 8) {
                Circle()
                    .fill(engine.arpeggiator.enabled ? Color(red: 0.25, green: 0.92, blue: 0.55) : Color.white.opacity(0.18))
                    .frame(width: 7, height: 7)
                    .shadow(color: engine.arpeggiator.enabled ? Color.green.opacity(0.75) : .clear, radius: 4)
                Text("TB-303 ARPEGGIATOR / SEQ")
                    .font(.system(size: 10, weight: .black, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.88))
                Spacer()
                Toggle("", isOn: Binding(
                    get: { engine.arpeggiator.enabled },
                    set: { value in engine.updateArpeggiator { $0.enabled = value } }
                ))
                .labelsHidden()
                .tint(Color(red: 0.25, green: 0.92, blue: 0.55))
                .scaleEffect(0.82)
            }
            if engine.arpeggiator.enabled {
                // Select ANY combination of Sounds 1, 2, 3, 4 for the Arpeggiator
                HStack(spacing: 6) {
                    Text("CH")
                        .font(.system(size: 9, weight: .bold, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.55))
                    ForEach(0..<min(4, engine.synthVoices.count), id: \.self) { idx in
                        let selected = engine.synthVoices[idx].magicArpeggiatorEnabled && engine.synthVoices[idx].enabled
                        Button {
                            let id = engine.synthVoices[idx].id
                            engine.updateSynthVoice(id: id) { v in
                                if v.magicArpeggiatorEnabled && v.enabled {
                                    v.magicArpeggiatorEnabled = false
                                } else {
                                    v.enabled = true
                                    v.magicArpeggiatorEnabled = true
                                }
                            }
                        } label: {
                            Text("\(idx + 1)")
                                .font(.system(size: 10, weight: .black, design: .monospaced))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 6)
                                .background(selected ? Color(red: 0.95, green: 0.62, blue: 0.16) : Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 5))
                                .overlay(RoundedRectangle(cornerRadius: 5).stroke(selected ? Color.orange.opacity(0.8) : Color.white.opacity(0.14), lineWidth: 0.8))
                                .foregroundStyle(selected ? .black : .white.opacity(0.82))
                        }
                        .buttonStyle(.plain)
                    }
                    Toggle("ACID SLIDE", isOn: Binding(
                        get: { engine.arpeggiator.acidSlideEnabled },
                        set: { value in engine.updateArpeggiator { $0.acidSlideEnabled = value } }
                    ))
                    .font(.system(size: 8.5, weight: .black, design: .monospaced))
                    .tint(Color(red: 0.96, green: 0.62, blue: 0.16))
                    .fixedSize()
                }

                // Clean 8-step live sequencer indicator (replaces confusing Magic Arp swap)
                TimelineView(.animation(minimumInterval: 0.06, paused: !engine.arpeggiator.enabled)) { timeline in
                    let stepsPerSec = max(1.0, Double(engine.arpeggiator.bpm) / 60.0 * 4.0)
                    let activeStep = Int(timeline.date.timeIntervalSinceReferenceDate * stepsPerSec) % 8
                    HStack(spacing: 4) {
                        ForEach(0..<8, id: \.self) { step in
                            let isCurrent = activeStep == step
                            RoundedRectangle(cornerRadius: 2.5)
                                .fill(isCurrent ? Color(red: 0.25, green: 0.92, blue: 0.55) : Color.white.opacity(0.10))
                                .frame(height: 6)
                                .shadow(color: isCurrent ? Color(red: 0.25, green: 0.92, blue: 0.55).opacity(0.75) : .clear, radius: 4)
                        }
                    }
                }
                .padding(.vertical, 2)

                HStack(spacing: 8) {
                    SelectionListButton(
                        title: "Arpeggiator pattern",
                        selection: Binding(
                            get: { engine.arpeggiator.pattern },
                            set: { pattern in engine.updateArpeggiator { $0.pattern = pattern } }
                        ),
                        options: ArpPattern.allCases,
                        displayName: \.rawValue
                    ) {
                        compactSelectorLabel(title: "PATTERN", value: engine.arpeggiator.pattern.rawValue, tint: Color(red: 0.95, green: 0.62, blue: 0.16))
                    }

                    Picker("Octaves", selection: Binding(
                        get: { engine.arpeggiator.octaveSpan },
                        set: { val in engine.updateArpeggiator { $0.octaveSpan = val } }
                    )) {
                        Text("1O").tag(1)
                        Text("2O").tag(2)
                        Text("3O").tag(3)
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 84)
                }

                HStack(spacing: 5) {
                    Text("STEPS")
                        .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.55))
                    ForEach([1, 2, 3, 4, 6, 8], id: \.self) { count in
                        let active = engine.arpeggiator.noteCount == count
                        Button {
                            engine.updateArpeggiator { $0.noteCount = count }
                        } label: {
                            Text("\(count)")
                                .font(.system(size: 10, weight: .black, design: .monospaced))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 5)
                                .foregroundStyle(active ? .black : .white.opacity(0.8))
                                .background(active ? Color(red: 0.25, green: 0.92, blue: 0.55) : Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 4))
                        }
                        .buttonStyle(.plain)
                    }
                }

                // Hardware Rotary Dial Bank: 303 Cutoff, Resonance, Slow Creep Depth, Development, BPM
                HStack(spacing: 6) {
                    SynthRotaryDial(
                        title: "BPM",
                        value: Binding(
                            get: { engine.arpeggiator.bpm },
                            set: { v in engine.updateArpeggiator { $0.bpm = v } }
                        ),
                        range: 60...175,
                        defaultValue: 128,
                        accent: Color(red: 0.25, green: 0.92, blue: 0.55),
                        display: "\(Int(engine.arpeggiator.bpm))"
                    )
                    SynthRotaryDial(
                        title: "CUTOFF",
                        value: Binding(
                            get: { engine.arpeggiator.filterCutoffHz },
                            set: { v in engine.updateArpeggiator { $0.filterCutoffHz = v } }
                        ),
                        range: 140...4800,
                        defaultValue: 520,
                        accent: Color(red: 0.96, green: 0.62, blue: 0.16),
                        display: engine.arpeggiator.filterCutoffHz >= 1000
                            ? String(format: "%.1fk", engine.arpeggiator.filterCutoffHz / 1000.0)
                            : "\(Int(engine.arpeggiator.filterCutoffHz))"
                    )
                    SynthRotaryDial(
                        title: "RES",
                        value: Binding(
                            get: { engine.arpeggiator.filterResonance },
                            set: { v in engine.updateArpeggiator { $0.filterResonance = v } }
                        ),
                        range: 0.08...0.90,
                        defaultValue: 0.56,
                        accent: Color(red: 0.95, green: 0.34, blue: 0.28),
                        display: "\(Int(engine.arpeggiator.filterResonance * 100))%"
                    )
                    SynthRotaryDial(
                        title: "CREEP",
                        value: Binding(
                            get: { engine.arpeggiator.filterSweepDepth },
                            set: { v in engine.updateArpeggiator { $0.filterSweepDepth = v } }
                        ),
                        range: 0...1,
                        defaultValue: 0.72,
                        accent: Color(red: 0.98, green: 0.80, blue: 0.22),
                        display: "\(Int(engine.arpeggiator.filterSweepDepth * 100))%"
                    )
                    SynthRotaryDial(
                        title: "EVOLVE",
                        value: Binding(
                            get: { engine.arpeggiator.evolveAmount },
                            set: { v in engine.updateArpeggiator { $0.evolveAmount = v } }
                        ),
                        range: 0...1,
                        defaultValue: 0.85,
                        accent: Color(red: 0.36, green: 0.82, blue: 0.92),
                        display: "\(Int(engine.arpeggiator.evolveAmount * 100))%"
                    )
                }
                .padding(.top, 2)
                .frame(maxWidth: .infinity)

                Toggle("ACID SLIDE", isOn: Binding(
                    get: { engine.arpeggiator.acidSlideEnabled },
                    set: { value in engine.updateArpeggiator { $0.acidSlideEnabled = value } }
                ))
                .font(.system(size: 9, weight: .bold, design: .monospaced))
                .tint(Color(red: 0.96, green: 0.62, blue: 0.16))
            }
        }
        .padding(10)
        .background(
            LinearGradient(
                colors: [Color(red: 0.14, green: 0.15, blue: 0.17), Color(red: 0.09, green: 0.10, blue: 0.12)],
                startPoint: .top,
                endPoint: .bottom
            ),
            in: RoundedRectangle(cornerRadius: 8)
        )
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.white.opacity(0.14), lineWidth: 0.9))
    }

    private var handCalibrationPanel: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("Move a hand closer for NEAR and farther away for FAR. Hand depth controls pitch.")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.white.opacity(0.68))
            handDistanceVisual
            HStack(spacing: 6) {
                Button {
                    engine.calibrateHandNear()
                } label: {
                    Label("SET NEAR", systemImage: "arrow.down.right.and.arrow.up.left")
                        .frame(maxWidth: .infinity, minHeight: 40)
                }
                .buttonStyle(.borderedProminent)
                .tint(.cyan)
                Button {
                    engine.calibrateHandFar()
                } label: {
                    Label("SET FAR", systemImage: "arrow.up.left.and.arrow.down.right")
                        .frame(maxWidth: .infinity, minHeight: 40)
                }
                .buttonStyle(.bordered)
                .tint(.cyan)
            }
            HStack {
                Label("ACTIVE RANGE", systemImage: "arrow.left.and.right")
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.7))
                Spacer()
                Text(String(format: "%.0fâ€“%.0f cm", engine.thereminNearMeters * 100, engine.thereminFarMeters * 100))
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                    .foregroundStyle(.cyan)
            }
            Toggle("Closer hand = higher pitch", isOn: $engine.closerRaisesPitch)
                .font(.system(size: 11, weight: .medium))
                .tint(.cyan)
            labeledSlider(
                title: "LOWEST PITCH",
                value: $engine.thereminMinFrequencyHz,
                range: 55...220,
                display: String(format: "%.0f Hz", engine.thereminMinFrequencyHz)
            )
            if !engine.calibrationFeedback.isEmpty {
                Text(engine.calibrationFeedback)
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundStyle(.mint)
            }
        }
    }

    private var handDistanceVisual: some View {
        let hands = calibrationHands
        let markerColors: [Color] = [.cyan, .mint, .orange, .purple]
        return VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text(engine.sensorSource == .rearLiDAR ? "LIVE LIDAR DISTANCE" : "LIVE TRUEDEPTH DISTANCE")
                    .font(.system(size: 10, weight: .black, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.7))
                Spacer()
                Text(hands.isEmpty ? "NO HAND" : "\(hands.count) TRACKED")
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundStyle(hands.isEmpty ? .orange : .mint)
            }

            if hands.isEmpty {
                Label("Move a hand into the camera view", systemImage: "viewfinder")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.orange)
            } else {
                ForEach(hands.indices, id: \.self) { index in
                    let hand = hands[index]
                    HStack(spacing: 7) {
                        Circle()
                            .fill(markerColors[index % markerColors.count])
                            .frame(width: 9, height: 9)
                        Text("HAND \(hand.slotIndex + 1)")
                            .font(.system(size: 10, weight: .bold, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.7))
                        Spacer()
                        Text(String(format: "%.0f cm", hand.distanceMeters * 100))
                            .font(.system(size: 14, weight: .black, design: .monospaced))
                            .monospacedDigit()
                            .foregroundStyle(markerColors[index % markerColors.count])
                    }
                }

                GeometryReader { geometry in
                    let width = max(geometry.size.width, 1)
                    let near = max(0, min(1, engine.thereminNearMeters / 2))
                    let far = max(near, min(1, engine.thereminFarMeters / 2))
                    ZStack {
                        Capsule()
                            .fill(Color.white.opacity(0.12))
                            .frame(height: 8)
                            .position(x: width / 2, y: 17)
                        Capsule()
                            .fill(Color.cyan.opacity(0.65))
                            .frame(width: max(2, CGFloat(far - near) * width), height: 8)
                            .position(x: CGFloat((near + far) / 2) * width, y: 17)
                        Rectangle()
                            .fill(.white.opacity(0.8))
                            .frame(width: 2, height: 24)
                            .position(x: CGFloat(near) * width, y: 17)
                        Rectangle()
                            .fill(.white.opacity(0.8))
                            .frame(width: 2, height: 24)
                            .position(x: CGFloat(far) * width, y: 17)
                        ForEach(hands.indices, id: \.self) { index in
                            let hand = hands[index]
                            Circle()
                                .fill(markerColors[index % markerColors.count])
                                .frame(width: 13, height: 13)
                                .overlay(Circle().stroke(.black.opacity(0.7), lineWidth: 1.5))
                                .position(
                                    x: CGFloat(max(0, min(1, hand.distanceMeters / 2))) * width,
                                    y: 17
                                )
                        }
                    }
                }
                .frame(height: 36)

                HStack {
                    Text("0 m Â· CAMERA")
                    Spacer()
                    Text("2 m Â· FAR")
                }
                .font(.system(size: 9, weight: .bold, design: .monospaced))
                .foregroundStyle(.white.opacity(0.5))
            }
        }
        .padding(11)
        .background(Color.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 10))
    }

    private var calibrationHands: [TrackedHandState] {
        let tracked = engine.handSnapshot.hands.filter(\.detected)
        if !tracked.isEmpty {
            return Array(tracked.prefix(4))
        }
        return [engine.handSnapshot.primaryHand, engine.handSnapshot.secondaryHand]
            .filter(\.detected)
    }

    private var midiInterface: some View {
        VStack(alignment: .leading, spacing: 9) {
            // 19-inch Studio Rack OLED Status Strip
            HStack(spacing: 7) {
                Circle()
                    .fill(engine.externalOutput.midiEnabled && engine.externalOutput.midiDestinationCount > 0 ? Color.mint : Color.orange)
                    .frame(width: 8, height: 8)
                    .shadow(color: (engine.externalOutput.midiEnabled && engine.externalOutput.midiDestinationCount > 0 ? Color.mint : Color.orange).opacity(0.9), radius: 4)
                VStack(alignment: .leading, spacing: 1) {
                    Text("SOUNDJESTER · MIDI RACK UNIT")
                        .font(.system(size: 8, weight: .black, design: .monospaced))
                        .tracking(1.0)
                        .foregroundStyle(.white.opacity(0.45))
                    Text(outputStatus)
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .foregroundStyle(.mint)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
                Spacer(minLength: 4)
                Button {
                    engine.externalOutput.sendTestNote()
                } label: {
                    Text("TEST NOTE")
                        .font(.system(size: 9, weight: .black, design: .monospaced))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 6)
                        .background(Color.mint.opacity(0.22), in: RoundedRectangle(cornerRadius: 5))
                        .overlay(RoundedRectangle(cornerRadius: 5).stroke(Color.mint, lineWidth: 1))
                        .foregroundStyle(.mint)
                }
                .buttonStyle(.plain)
            }
            .padding(8)
            .background(Color.black.opacity(0.75), in: RoundedRectangle(cornerRadius: 7))
            .overlay(RoundedRectangle(cornerRadius: 7).stroke(Color.mint.opacity(0.25), lineWidth: 0.8))

            // Primary Rack Action Keys — 1-Gesture-at-a-Time Wizard + Full Rack
            HStack(spacing: 6) {
                Button {
                    showGestureWizard = true
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "wand.and.stars")
                        Text("ADD GESTURE (STEP-BY-STEP)")
                    }
                    .font(.system(size: 9.5, weight: .black, design: .monospaced))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .background(Color(red: 0.25, green: 0.92, blue: 0.55).opacity(0.20), in: RoundedRectangle(cornerRadius: 6))
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color(red: 0.25, green: 0.92, blue: 0.55), lineWidth: 1.0))
                    .foregroundStyle(Color(red: 0.25, green: 0.92, blue: 0.55))
                }
                .buttonStyle(.plain)

                Button {
                    faceMapperTab = .midi
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "dial.high.fill")
                        Text("RACK (\(externalOutput.rules.filter(\.enabled).count))")
                    }
                    .font(.system(size: 9.5, weight: .black, design: .monospaced))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.white.opacity(0.22), lineWidth: 0.9))
                    .foregroundStyle(.white)
                }
                .buttonStyle(.plain)

                Button {
                    faceMapperTab = .diagnostics
                } label: {
                    Text("DIAG")
                        .font(.system(size: 10, weight: .black, design: .monospaced))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 9)
                        .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.white.opacity(0.22), lineWidth: 0.9))
                        .foregroundStyle(.white)
                }
                .buttonStyle(.plain)

                Button {
                    showConnectionWizard = true
                } label: {
                    Text("SETUP")
                        .font(.system(size: 10, weight: .black, design: .monospaced))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 9)
                        .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.white.opacity(0.22), lineWidth: 0.9))
                        .foregroundStyle(.white)
                }
                .buttonStyle(.plain)
            }

            // Hardware Bus Switches & BLE MIDI Patch Keys
            HStack(spacing: 6) {
                Button {
                    externalOutput.midiEnabled.toggle()
                } label: {
                    HStack(spacing: 4) {
                        Circle()
                            .fill(externalOutput.midiEnabled ? Color.mint : Color.white.opacity(0.25))
                            .frame(width: 6, height: 6)
                        Text("MIDI OUT")
                    }
                    .font(.system(size: 9, weight: .black, design: .monospaced))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 7)
                    .background(externalOutput.midiEnabled ? Color.mint.opacity(0.18) : Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 5))
                    .overlay(RoundedRectangle(cornerRadius: 5).stroke(externalOutput.midiEnabled ? Color.mint.opacity(0.7) : Color.white.opacity(0.16), lineWidth: 0.9))
                    .foregroundStyle(externalOutput.midiEnabled ? .mint : .white.opacity(0.6))
                }
                .buttonStyle(.plain)

                Button { btSheetMode = .central } label: {
                    Text("CONNECT")
                        .font(.system(size: 9, weight: .black, design: .monospaced))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 7)
                        .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 5))
                        .overlay(RoundedRectangle(cornerRadius: 5).stroke(Color.cyan.opacity(0.35), lineWidth: 0.8))
                        .foregroundStyle(.cyan)
                }
                .buttonStyle(.plain)

                Button {
                    engine.externalOutput.bleAdvertisingActive = true
                    btSheetMode = .peripheral
                } label: {
                    Text("ADVERTISE")
                        .font(.system(size: 9, weight: .black, design: .monospaced))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 7)
                        .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 5))
                        .overlay(RoundedRectangle(cornerRadius: 5).stroke(Color.cyan.opacity(0.35), lineWidth: 0.8))
                        .foregroundStyle(.cyan)
                }
                .buttonStyle(.plain)

                Button {
                    showHeartClockSheet = true
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "heart.fill")
                            .font(.system(size: 9))
                            .foregroundStyle(heartClock.beatFlash ? .red : (heartClock.isRunning ? .pink : .white.opacity(0.65)))
                        Text(heartClock.isRunning ? "\(Int(heartClock.effectiveBPM.rounded()))" : "BPM")
                    }
                    .font(.system(size: 9, weight: .black, design: .monospaced))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 7)
                    .background(heartClock.isRunning ? Color.pink.opacity(0.20) : Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 5))
                    .overlay(RoundedRectangle(cornerRadius: 5).stroke(heartClock.isRunning ? Color.pink : Color.white.opacity(0.18), lineWidth: 0.9))
                    .foregroundStyle(heartClock.isRunning ? .pink : .white.opacity(0.85))
                }
                .buttonStyle(.plain)

                Spacer(minLength: 0)

                Button { engine.externalOutput.refreshDestinations() } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 10, weight: .bold))
                        .padding(7)
                        .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 5))
                        .foregroundStyle(.white.opacity(0.8))
                }
                .buttonStyle(.plain)
            }

            DisclosureGroup("OSC & UPDATE RATE (\(externalOutput.outputRateHz) Hz)") {
                VStack(alignment: .leading, spacing: 6) {
                    Picker("Rate", selection: $externalOutput.outputRateHz) {
                        Text("10 Hz").tag(10)
                        Text("20 Hz").tag(20)
                        Text("30 Hz").tag(30)
                        Text("60 Hz").tag(60)
                    }
                    .pickerStyle(.segmented)
                    Toggle("Wi-Fi OSC Streaming", isOn: $externalOutput.oscEnabled)
                        .font(.system(size: 10, weight: .semibold))
                        .tint(.mint)
                    Picker("OSC Format", selection: $externalOutput.oscFormat) {
                        ForEach(OSCFormatMode.allCases) { mode in
                            Text(mode.rawValue).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    HStack(spacing: 7) {
                        Text("DEADBAND")
                            .font(.system(size: 10, weight: .bold, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.65))
                        Slider(value: $externalOutput.oscDeadband, in: 0.002...0.10)
                            .tint(.mint)
                        Text(String(format: "%.3f", externalOutput.oscDeadband))
                            .font(.system(size: 10, weight: .bold, design: .monospaced))
                            .foregroundStyle(.mint)
                    }
                }
                .padding(.top, 5)
            }
            .font(.system(size: 9, weight: .bold, design: .monospaced))
            .tint(.mint)
        }
    }

    private var noteRangeControl: some View {
        VStack(spacing: 4) {
            midiNoteRangeSlider(title: "LOW NOTE", value: Binding(
                get: { engine.externalOutput.midiNoteLow },
                set: { engine.externalOutput.midiNoteLow = $0 }
            ), range: 0...max(0, engine.externalOutput.midiNoteHigh - 1))
            midiNoteRangeSlider(title: "HIGH NOTE", value: Binding(
                get: { engine.externalOutput.midiNoteHigh },
                set: { engine.externalOutput.midiNoteHigh = $0 }
            ), range: min(engine.externalOutput.midiNoteLow + 1, 127)...127)
        }
    }

    private func midiNoteRangeSlider(title: String, value: Binding<Int>, range: ClosedRange<Int>) -> some View {
        HStack(spacing: 7) {
            Text(title)
                .font(.system(size: 11, weight: .bold, design: .monospaced))
                .foregroundStyle(.white.opacity(0.65))
                .frame(width: 55, alignment: .leading)
            Slider(value: Binding(
                get: { Double(value.wrappedValue) },
                set: { value.wrappedValue = Int($0.rounded()) }
            ), in: Double(range.lowerBound)...Double(range.upperBound))
            .tint(.mint)
            Text("\(value.wrappedValue)")
                .font(.system(size: 11, weight: .bold, design: .monospaced))
                .foregroundStyle(.mint)
                .frame(width: 22, alignment: .trailing)
        }
    }

    private var synthControlsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("SYNTH ENGINE")
                .font(.system(size: 11, weight: .bold, design: .monospaced))
                .foregroundStyle(.white.opacity(0.55))

            LazyVGrid(columns: [GridItem(.adaptive(minimum: 84), spacing: 6)], spacing: 6) {
                ForEach(SynthEngineType.allCases) { eng in
                    let active = engine.selectedEngine == eng
                    Button {
                        engine.selectedEngine = eng
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: eng.iconName)
                                .font(.system(size: 10))
                            Text(eng.shortName)
                                .font(.system(size: 10, weight: .bold, design: .monospaced))
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 7)
                        .foregroundStyle(active ? .black : .white)
                        .background(active ? Color.cyan : Color.white.opacity(0.08))
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                    }
                }
            }

            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("SCALE")
                        .font(.system(size: 9, weight: .bold, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.55))
                    SelectionListButton(
                        title: "Scale",
                        selection: $engine.scale,
                        options: MusicalScale.allCases,
                        displayName: \.rawValue
                    ) {
                        compactSelectorLabel(title: "SCALE", value: engine.scale.rawValue, tint: .cyan)
                    }
                }

                Spacer()

                VStack(alignment: .leading, spacing: 4) {
                    Text("ROOT")
                        .font(.system(size: 9, weight: .bold, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.55))
                    SelectionListButton(
                        title: "Root note",
                        selection: $engine.rootSemitone,
                        options: Array(0..<MusicalPitchMapper.rootNoteNames.count),
                        displayName: { MusicalPitchMapper.rootNoteNames[$0] }
                    ) {
                        compactSelectorLabel(
                            title: "ROOT",
                            value: MusicalPitchMapper.rootNoteNames[engine.rootSemitone],
                            tint: .mint
                        )
                    }
                }

                Spacer()

                VStack(alignment: .trailing, spacing: 4) {
                    Toggle("Evolve Chords", isOn: $engine.autoEvolveHarmony)
                        .font(.system(size: 10, weight: .semibold))
                        .tint(.cyan)
                    Toggle("Flip Theremin", isOn: $engine.autoFlipThereminEnabled)
                        .font(.system(size: 10, weight: .semibold))
                        .tint(.orange)
                }
            }

            if engine.scale == .custom {
                HStack(spacing: 4) {
                    ForEach(0..<12, id: \.self) { pc in
                        let selected = engine.customPitchClasses.contains(pc)
                        Button {
                            if selected {
                                if engine.customPitchClasses.count > 1 {
                                    engine.customPitchClasses.remove(pc)
                                }
                            } else {
                                engine.customPitchClasses.insert(pc)
                            }
                        } label: {
                            Text(MusicalPitchMapper.rootNoteNames[pc])
                                .font(.system(size: 9, weight: .bold, design: .monospaced))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 6)
                                .foregroundStyle(selected ? .black : .white.opacity(0.7))
                                .background(selected ? Color.cyan : Color.white.opacity(0.08))
                                .clipShape(RoundedRectangle(cornerRadius: 6))
                        }
                    }
                }
            }

            VStack(spacing: 6) {
                Text("Theremin: hand distance controls pitch; hand height controls loudness. Values stay held if tracking is lost.")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.white.opacity(0.72))
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                labeledSlider(
                    title: "THEREMIN PLAY RANGE",
                    value: $engine.thereminFarMeters,
                    range: 0.30...1.80,
                    display: String(format: "%.1f ft (%d cm)", engine.thereminFarMeters * 3.28084, Int((engine.thereminFarMeters * 100).rounded()))
                )
                labeledSlider(
                    title: "LOWEST PITCH",
                    value: $engine.thereminMinFrequencyHz,
                    range: 55...220,
                    display: String(format: "%.0f Hz", engine.thereminMinFrequencyHz)
                )
                labeledSlider(
                    title: "FILTER RESONANCE",
                    value: $engine.thereminResonance,
                    range: 0.02...0.75,
                    display: "\(Int((engine.thereminResonance * 100).rounded()))%"
                )
                labeledSlider(
                    title: "PITCH SNAP (0% = SMOOTH)",
                    value: $engine.pitchQuantizeAmount,
                    range: 0...1,
                    display: engine.pitchQuantizeAmount < 0.01 ? "Smooth" : "\(Int((engine.pitchQuantizeAmount * 100).rounded()))%"
                )
                labeledSlider(
                    title: "TINY MOVEMENT AMPLIFICATION",
                    value: $engine.tinyMovementBoost,
                    range: 1...5,
                    display: String(format: "%.1fx", engine.tinyMovementBoost)
                )
                Toggle("Closer hand = higher pitch", isOn: $engine.closerRaisesPitch)
                    .font(.system(size: 10, weight: .semibold))
                    .tint(.cyan)
                Toggle("Brief hold on tracking loss (0.75 s)", isOn: $engine.holdHandWhenLost)
                    .font(.system(size: 10, weight: .semibold))
                    .tint(.mint)
            }
        }
    }

    private var layersOrOrchestraSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            if engine.mode == .environmentalOrchestra {
                Text("CONDUCTED ORCHESTRA (\(engine.orchestraVoices.count) ROLES)")
                    .font(.system(size: 9, weight: .bold, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.55))

                if engine.orchestraVoices.isEmpty {
                    Text("Aim at a wall, desk, chair, or person to spotlight their instrument.")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.65))
                } else {
                    ForEach(Array(engine.orchestraVoices.enumerated()), id: \.element.id) { idx, v in
                        HStack {
                            Text(idx == 0 ? "â˜… \(v.label)" : v.label)
                                .font(.system(size: 11, weight: idx == 0 ? .bold : .medium))
                                .foregroundStyle(idx == 0 ? .cyan : .white.opacity(0.85))
                            Spacer()
                            Text(String(format: "%.1fm Â· %d%%", v.distanceMeters, Int(v.energy * 100)))
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(.cyan)
                        }
                        .padding(8)
                        .background(Color.white.opacity(idx == 0 ? 0.12 : 0.05))
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                    }
                }
            } else if engine.mode == .dualHandTheremin {
                Text("HAND CHANNEL MIXER")
                    .font(.system(size: 9, weight: .bold, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.55))

                ForEach($engine.handChannels) { $ch in
                    VStack(spacing: 6) {
                        HStack(spacing: 6) {
                            Toggle("", isOn: $ch.enabled)
                                .labelsHidden()
                                .tint(.cyan)
                                .scaleEffect(0.8)

                            Text(ch.name)
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(.white)
                                .lineLimit(1)

                            Spacer()

                            SelectionListButton(
                                title: "\(ch.name) sound",
                                selection: $ch.engine,
                                options: SynthEngineType.allCases,
                                displayName: \.shortName
                            ) {
                                compactSelectorLabel(title: "SOUND", value: ch.engine.shortName, tint: .cyan)
                            }
                        }
                        Slider(value: $ch.volume, in: 0...1)
                            .tint(.cyan)
                    }
                    .padding(8)
                    .background(Color.white.opacity(0.06))
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                }
            } else {
                Text("5-LAYER SPATIAL SOUNDSCAPE MIXER")
                    .font(.system(size: 9, weight: .bold, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.55))

                ForEach($engine.layers) { $layer in
                    VStack(spacing: 6) {
                        HStack(spacing: 6) {
                            Toggle("", isOn: $layer.enabled)
                                .labelsHidden()
                                .tint(.cyan)
                                .scaleEffect(0.8)

                            Text(layer.name)
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(.white)
                                .lineLimit(1)
                            Spacer()
                        }
                        HStack(spacing: 8) {
                            SelectionListButton(
                                title: "\(layer.name) zone",
                                selection: $layer.zone,
                                options: SpatialZone.allCases,
                                displayName: \.rawValue
                            ) {
                                Label(layer.zone.rawValue, systemImage: "scope")
                                    .font(.system(size: 12, weight: .semibold, design: .monospaced))
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.85)
                            }
                            .tint(.orange)
                            .frame(maxWidth: .infinity, alignment: .leading)

                            SelectionListButton(
                                title: "\(layer.name) sound",
                                selection: $layer.engine,
                                options: SynthEngineType.allCases,
                                displayName: \.shortName
                            ) {
                                Label(layer.engine.shortName, systemImage: "waveform")
                                    .font(.system(size: 12, weight: .semibold, design: .monospaced))
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.85)
                            }
                            .tint(.cyan)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        Slider(value: $layer.volume, in: 0...1)
                            .tint(.cyan)
                    }
                    .padding(8)
                    .background(Color.white.opacity(0.06))
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                }
            }
        }
    }

    private var effectsRackSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("OUTBOARD FX RACK (10 UNITS)")
                .font(.system(size: 9, weight: .black, design: .monospaced))
                .foregroundStyle(.white.opacity(0.55))

            LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                ForEach(AudioEffectID.allCases) { fxID in
                    let binding = Binding<AudioEffectSlot>(
                        get: { engine.effects[fxID] },
                        set: { engine.effects[fxID] = $0 }
                    )
                    let isOn = binding.wrappedValue.enabled
                    VStack(spacing: 7) {
                        HStack(spacing: 6) {
                            Circle()
                                .fill(isOn ? Color(red: 0.96, green: 0.62, blue: 0.16) : Color.white.opacity(0.16))
                                .frame(width: 6, height: 6)
                                .shadow(color: isOn ? Color.orange.opacity(0.8) : .clear, radius: 3)
                            Text(fxID.rawValue.uppercased())
                                .font(.system(size: 8.5, weight: .black, design: .monospaced))
                                .foregroundStyle(isOn ? .white : .white.opacity(0.45))
                                .lineLimit(1)
                            Spacer()
                            Button {
                                binding.wrappedValue.enabled.toggle()
                            } label: {
                                Text(isOn ? "IN" : "BYP")
                                    .font(.system(size: 7.5, weight: .black, design: .monospaced))
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 3)
                                    .background(isOn ? Color(red: 0.96, green: 0.62, blue: 0.16) : Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 3))
                                    .foregroundStyle(isOn ? .black : .white.opacity(0.55))
                            }
                            .buttonStyle(.plain)
                        }

                        HStack(spacing: 10) {
                            SynthRotaryDial(
                                title: "WET",
                                value: binding.amount,
                                range: 0...1,
                                defaultValue: fxID == .reverb ? 0.86 : (fxID == .echo ? 0.76 : 0.35),
                                accent: Color(red: 0.96, green: 0.62, blue: 0.16),
                                size: 42,
                                display: "\(Int(binding.wrappedValue.amount * 100))%"
                            )
                            SynthRotaryDial(
                                title: "MOD",
                                value: binding.motionMod,
                                range: 0...1,
                                defaultValue: 0.25,
                                accent: Color(red: 0.25, green: 0.92, blue: 0.55),
                                size: 42,
                                display: "\(Int(binding.wrappedValue.motionMod * 100))%"
                            )
                        }
                        .opacity(isOn ? 1.0 : 0.42)
                        .allowsHitTesting(isOn)
                    }
                    .padding(8)
                    .background(
                        LinearGradient(
                            colors: [Color(red: 0.14, green: 0.15, blue: 0.17), Color(red: 0.08, green: 0.09, blue: 0.11)],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        in: RoundedRectangle(cornerRadius: 7)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 7)
                            .stroke(isOn ? Color.orange.opacity(0.32) : Color.white.opacity(0.11), lineWidth: 0.8)
                    )
                }
            }
        }
    }

    private func labeledSlider(title: String, value: Binding<Float>, range: ClosedRange<Float>, display: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(title)
                    .font(.system(size: 9, weight: .bold, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.55))
                Spacer()
                Text(display)
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundStyle(.cyan)
            }
            Slider(value: value, in: range)
                .tint(.cyan)
        }
    }
}

// MARK: - BLE MIDI, MPE & Wi-Fi OSC Console Panel

private struct LinkConsoleSection: View {
    @ObservedObject var output: ExternalOutputBridge
    let onOpenBT: (BluetoothMIDIPickerSheet.Role) -> Void
    let onOpenWizard: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button(action: onOpenWizard) {
                Label("Open Connection & Mapping Wizard", systemImage: "wand.and.stars")
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                    .background(Color.cyan)
                    .foregroundStyle(.black)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
            }

            Text("MIDI NOTES Â· CC Â· WI-FI OSC")
                .font(.system(size: 9, weight: .bold, design: .monospaced))
                .foregroundStyle(.white.opacity(0.55))

            VStack(alignment: .leading, spacing: 8) {
                Toggle("CoreMIDI / BLE MIDI Output", isOn: $output.midiEnabled)
                    .font(.system(size: 12, weight: .bold))
                    .tint(.cyan)

                Toggle("MPE Expressive (Pitch + CC74 Slide + Pressure)", isOn: $output.mpeEnabled)
                    .font(.system(size: 11, weight: .semibold))
                    .tint(.mint)
                Text("Standard MIDI notes are the default for GarageBand. Enable MPE only for an MPE instrument.")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.white.opacity(0.68))
                    .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: 8) {
                    Button {
                        onOpenBT(.central)
                    } label: {
                        Label("Connect Synth", systemImage: "antenna.radiowaves.left.and.right")
                            .font(.system(size: 10, weight: .bold, design: .monospaced))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(Color.cyan.opacity(0.22))
                            .foregroundStyle(.cyan)
                            .clipShape(Capsule())
                    }

                    Button {
                        onOpenBT(.peripheral)
                    } label: {
                        Text("Advertise")
                            .font(.system(size: 10, weight: .bold, design: .monospaced))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(Color.white.opacity(0.10))
                            .foregroundStyle(.white)
                            .clipShape(Capsule())
                    }

                    Spacer()

                    Button {
                        output.refreshDestinations()
                    } label: {
                        Text("\(output.midiDestinationCount) dest")
                            .font(.system(size: 10, weight: .bold, design: .monospaced))
                            .foregroundStyle(output.midiDestinationCount > 0 ? .mint : .white.opacity(0.6))
                    }
                }
            }
            .padding(9)
            .background(Color.white.opacity(0.06))
            .clipShape(RoundedRectangle(cornerRadius: 12))

            VStack(alignment: .leading, spacing: 8) {
                Toggle("Wi-Fi OSC over UDP", isOn: $output.oscEnabled)
                    .font(.system(size: 12, weight: .bold))
                    .tint(.cyan)

                HStack(spacing: 8) {
                    TextField("Host IP", text: $output.oscHost)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.decimalPad)
                        .font(.system(size: 11, design: .monospaced))
                        .padding(6)
                        .background(Color.black.opacity(0.35))
                        .clipShape(RoundedRectangle(cornerRadius: 8))

                    TextField("Port", text: $output.oscPort)
                        .keyboardType(.numberPad)
                        .font(.system(size: 11, design: .monospaced))
                        .frame(width: 66)
                        .padding(6)
                        .background(Color.black.opacity(0.35))
                        .clipShape(RoundedRectangle(cornerRadius: 8))

                    Button("Apply") {
                        output.reconnectOSC()
                    }
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Color.cyan)
                    .foregroundStyle(.black)
                    .clipShape(Capsule())
                }

                Text("OSC: \(output.oscStatus)")
                    .font(.system(size: 9, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.65))
            }
            .padding(9)
            .background(Color.white.opacity(0.06))
            .clipShape(RoundedRectangle(cornerRadius: 12))
        }
    }
}

// MARK: - Studio Console (Presets Â· Looper Â· WAV Record Â· Calibration)

private struct StudioConsoleSection: View {
    @ObservedObject var engine: SpatialSoundscapeEngine
    let onOpenGuide: () -> Void
    @State private var newPresetName = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button(action: onOpenGuide) {
                Label("Open Illustrated SoundJester Guide", systemImage: "book.pages.fill")
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 7)
                    .background(Color.cyan.opacity(0.18))
                    .foregroundStyle(.cyan)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
            }

            Text("PRESETS")
                .font(.system(size: 9, weight: .bold, design: .monospaced))
                .foregroundStyle(.white.opacity(0.55))

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(AuralisPreset.factoryPresets + engine.userPresets) { preset in
                        let active = engine.activePresetName == preset.name
                        Button {
                            engine.applyPreset(preset)
                        } label: {
                            Text(preset.name)
                                .font(.system(size: 10, weight: .bold, design: .monospaced))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .foregroundStyle(active ? .black : .white)
                                .background(active ? Color.cyan : Color.white.opacity(0.10))
                                .clipShape(Capsule())
                        }
                    }
                }
            }

            HStack(spacing: 8) {
                TextField("New preset name", text: $newPresetName)
                    .font(.system(size: 11, design: .monospaced))
                    .padding(6)
                    .background(Color.black.opacity(0.35))
                    .clipShape(RoundedRectangle(cornerRadius: 8))

                Button("Save") {
                    engine.saveCurrentPreset(name: newPresetName)
                    newPresetName = ""
                }
                .font(.system(size: 10, weight: .bold, design: .monospaced))
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Color.cyan)
                .foregroundStyle(.black)
                .clipShape(Capsule())
            }

            Text("LOOPER & RECORDING")
                .font(.system(size: 9, weight: .bold, design: .monospaced))
                .foregroundStyle(.white.opacity(0.55))

            HStack(spacing: 8) {
                Button {
                    engine.cycleLoop()
                } label: {
                    Text("LOOP: \(engine.loopState.rawValue)")
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .foregroundStyle(engine.loopState == .idle ? .white : .black)
                        .background(
                            engine.loopState == .recording ? Color.red :
                            (engine.loopState == .playing ? Color.cyan :
                             (engine.loopState == .overdubbing ? Color.orange : Color.white.opacity(0.12)))
                        )
                        .clipShape(Capsule())
                }

                Button("Clear") {
                    engine.clearLoop()
                }
                .font(.system(size: 10, weight: .bold, design: .monospaced))
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(Color.white.opacity(0.10))
                .foregroundStyle(.white)
                .clipShape(Capsule())

                Button {
                    engine.toggleWAVRecording()
                } label: {
                    Text(engine.isRecordingWAV ? "Stop WAV" : "Rec WAV")
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(engine.isRecordingWAV ? Color.red : Color.white.opacity(0.12))
                        .foregroundStyle(.white)
                        .clipShape(Capsule())
                }

                if let url = engine.lastRecordingURL {
                    ShareLink(item: url) {
                        Image(systemName: "square.and.arrow.up")
                            .font(.system(size: 11, weight: .bold))
                            .padding(7)
                            .background(Color.mint)
                            .foregroundStyle(.black)
                            .clipShape(Circle())
                    }
                }
            }

            Button {
                engine.calibrateSensors()
            } label: {
                Label("Calibrate Motion & Pose", systemImage: "scope")
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                    .background(Color.white.opacity(0.10))
                    .foregroundStyle(.cyan)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
            }

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("FACE CALIBRATION & SENSOR")
                        .font(.system(size: 9, weight: .bold, design: .monospaced))
                        .foregroundStyle(.cyan)
                    Spacer()
                    Text(engine.expressionState.detected ? "MOUTH \(Int(engine.expressionState.mouthOpenAmount * 100))% Â· SMILE \(Int(engine.expressionState.smileAmount * 100))%" : "NO FACE (USE FRONT)")
                        .font(.system(size: 11, weight: .bold, design: .monospaced))
                        .foregroundStyle(engine.expressionState.detected ? .mint : .orange)
                        .lineLimit(1)
                }

                SelectionListButton(
                    title: "Sensor",
                    selection: $engine.sensorSource,
                    options: SensorSourceMode.allCases,
                    displayName: \.rawValue
                ) {
                    compactSelectorLabel(title: "SENSOR", value: engine.sensorSource.rawValue, tint: .cyan)
                }

                HStack(spacing: 8) {
                    Button("Set Neutral") {
                        engine.calibrateFaceNeutral()
                    }
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 7)
                    .background(Color.white.opacity(0.12))
                    .foregroundStyle(.white)
                    .clipShape(Capsule())

                    Button("Set Wide Mouth") {
                        engine.calibrateFaceWide()
                    }
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 7)
                    .background(Color.cyan)
                    .foregroundStyle(.black)
                    .clipShape(Capsule())
                }

                HStack(spacing: 8) {
                    Text(String(format: "SENS %.1fx", engine.faceCalibration.sensitivity))
                        .font(.system(size: 9, weight: .bold, design: .monospaced))
                        .foregroundStyle(.cyan)
                    Slider(value: $engine.faceCalibration.sensitivity, in: 0.8...3.2)
                        .tint(.cyan)
                }

                if !engine.calibrationFeedback.isEmpty {
                    Text(engine.calibrationFeedback)
                        .font(.system(size: 9, weight: .bold, design: .monospaced))
                        .foregroundStyle(.mint)
                }
            }
            .padding(9)
            .background(Color.white.opacity(0.06))
            .clipShape(RoundedRectangle(cornerRadius: 10))

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("HAND & FACE GESTURE MAPPING")
                        .font(.system(size: 9, weight: .bold, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.55))
                    Spacer()
                    Button {
                        engine.randomizeSetup()
                    } label: {
                        Label("Shuffle", systemImage: "die.face.5.fill")
                            .font(.system(size: 9, weight: .bold, design: .monospaced))
                            .foregroundStyle(.black)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Color.mint)
                            .clipShape(Capsule())
                    }
                }

                fixedGestureRow("Hand distance", destination: "PITCH")
                fixedGestureRow("Hand height", destination: "LEVEL")
                gestureMapRow("Fingers Up (0-5)", target: $engine.gestureMapping.fingerCountTarget)
                gestureMapRow("Hand Size", target: $engine.gestureMapping.handSizeTarget)
                fixedGestureRow("Hands apart/together", destination: "SUBTLE EXPRESSION")
                gestureMapRow("Mouth Open", target: $engine.gestureMapping.mouthOpenTarget)
                gestureMapRow("Smile", target: $engine.gestureMapping.smileTarget)
                gestureMapRow("Brow Raise", target: $engine.gestureMapping.browRaiseTarget)
                gestureMapRow("Head Tilt", target: $engine.gestureMapping.headTiltTarget)
                gestureMapRow("Eyes Open", target: $engine.gestureMapping.eyeOpennessTarget)
            }
            .padding(9)
            .background(Color.white.opacity(0.06))
            .clipShape(RoundedRectangle(cornerRadius: 10))

            AuralisProCard(store: engine.store)
        }
    }

    private func gestureMapRow(_ title: String, target: Binding<GestureEffectTarget>) -> some View {
        HStack {
            Text(title)
                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                .foregroundStyle(.white.opacity(0.85))
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            SelectionListButton(
                title: "\(title) mapping",
                selection: target,
                options: GestureEffectTarget.allCases,
                displayName: \.rawValue
            ) {
                Text(target.wrappedValue.rawValue)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(2)
                    .multilineTextAlignment(.trailing)
                    .fixedSize(horizontal: false, vertical: true)
                    .foregroundStyle(.cyan)
                    .frame(maxWidth: 132, alignment: .trailing)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                    .background(Color.cyan.opacity(0.10), in: RoundedRectangle(cornerRadius: 8))
            }
            .accessibilityLabel("\(title) controls \(target.wrappedValue.rawValue)")
        }
        .padding(.vertical, 2)
    }

    private func fixedGestureRow(_ title: String, destination: String) -> some View {
        HStack {
            Text(title)
                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                .foregroundStyle(.white.opacity(0.85))
            Spacer()
            Text(destination)
                .font(.system(size: 9, weight: .bold, design: .monospaced))
                .foregroundStyle(.cyan)
        }
        .padding(.vertical, 2)
    }
}

private struct AuralisProCard: View {
    @ObservedObject var store: AuralisStore

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("SOUNDJESTER PRO")
                    .font(.system(size: 9, weight: .bold, design: .monospaced))
                    .foregroundStyle(.cyan)
                Spacer()
                Button("Restore") {
                    Task { await store.restorePurchases() }
                }
                .font(.system(size: 9, weight: .bold, design: .monospaced))
                .foregroundStyle(.white.opacity(0.75))
            }

            HStack(spacing: 8) {
                Text(store.statusMessage)
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.85))
                Spacer()
                if !store.isProUnlocked, let pro = store.products.first {
                    Button("Upgrade \(pro.displayPrice)") {
                        Task { await store.purchase(pro) }
                    }
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Color.cyan)
                    .foregroundStyle(.black)
                    .clipShape(Capsule())
                }
            }
        }
        .padding(9)
        .background(Color.white.opacity(0.06))
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .task {
            await store.loadProducts()
        }
    }
}

// MARK: - Live AR Camera Background

private struct SoundscapeARBackground: UIViewRepresentable {
    let session: ARSession
    let engine: SpatialSoundscapeEngine

    func makeUIView(context: Context) -> ARSCNView {
        let view = ARSCNView(frame: .zero)
        view.session = session
        // Keep sensor callbacks routed to the engine after the AR view attaches the session.
        session.delegate = engine
        view.automaticallyUpdatesLighting = false
        view.rendersMotionBlur = false
        return view
    }

    func updateUIView(_ uiView: ARSCNView, context: Context) {
        if uiView.session !== session {
            uiView.session = session
        }
        if uiView.session.delegate !== engine {
            uiView.session.delegate = engine
        }
    }
}

// MARK: - Multi-Touch Performance Overlay (1 & 2 Finger Playable Surface)

private func compactSelectorLabel(title: String, value: String, tint: Color) -> some View {
    HStack(spacing: 4) {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.system(size: 12, weight: .bold, design: .monospaced))
                .foregroundStyle(.white.opacity(0.52))
                .lineLimit(1)
            Text(value)
                .font(.system(size: 14, weight: .bold, design: .monospaced))
                .foregroundStyle(tint)
                .lineLimit(1)
                .minimumScaleFactor(0.88)
        }
        Image(systemName: "chevron.down")
            .font(.system(size: 12, weight: .black))
            .foregroundStyle(tint)
    }
    .padding(.horizontal, 9)
    .padding(.vertical, 7)
    .frame(minHeight: 44)
    .background(tint.opacity(0.08), in: RoundedRectangle(cornerRadius: 7))
    .contentShape(RoundedRectangle(cornerRadius: 7))
}

private struct SelectionListButton<Value: Hashable, Label: View>: View {
    let title: String
    @Binding private var selection: Value
    let options: [Value]
    let displayName: (Value) -> String
    private let label: Label
    @State private var isPresented = false

    init(
        title: String,
        selection: Binding<Value>,
        options: [Value],
        displayName: @escaping (Value) -> String,
        @ViewBuilder label: () -> Label
    ) {
        self.title = title
        _selection = selection
        self.options = options
        self.displayName = displayName
        self.label = label()
    }

    var body: some View {
        Button {
            isPresented = true
        } label: {
            label
        }
        .buttonStyle(.plain)
        .accessibilityValue(displayName(selection))
        .sheet(isPresented: $isPresented) {
            NavigationStack {
                List(options, id: \.self) { option in
                    Button {
                        selection = option
                        isPresented = false
                    } label: {
                        HStack {
                            Text(displayName(option))
                                .font(.system(size: 15, weight: .medium))
                            Spacer()
                            if option == selection {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 14, weight: .bold))
                                    .foregroundStyle(.cyan)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .foregroundStyle(.primary)
                }
                .navigationTitle(title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { isPresented = false }
                            .font(.system(size: 15, weight: .semibold))
                    }
                }
            }
            .preferredColorScheme(.dark)
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
    }
}

private struct MultiTouchPerformanceOverlay: UIViewRepresentable {
    let onTouches: ([CGPoint]) -> Void

    func makeUIView(context: Context) -> MultiTouchPadView {
        let v = MultiTouchPadView()
        v.backgroundColor = .clear
        v.isMultipleTouchEnabled = true
        v.onTouches = onTouches
        return v
    }

    func updateUIView(_ uiView: MultiTouchPadView, context: Context) {
        uiView.onTouches = onTouches
    }
}

private final class MultiTouchPadView: UIView {
    var onTouches: (([CGPoint]) -> Void)?
    private var orderedTouches: [UITouch] = []

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        for t in touches where !orderedTouches.contains(t) {
            orderedTouches.append(t)
        }
        emit()
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        emit()
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        orderedTouches.removeAll { touches.contains($0) }
        emit()
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        orderedTouches.removeAll { touches.contains($0) }
        emit()
    }

    private func emit() {
        let pts = orderedTouches.prefix(4).map { $0.location(in: self) }
        onTouches?(pts)
    }
}

// MARK: - Heartbeat MIDI Clock Rack Unit

private struct HeartRateRackSheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var heartClock: HeartRateClockEngine

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    oledHeaderCard
                    if heartClock.source == .cameraFingerPPG {
                        cameraLensGuideCard
                    }
                    if heartClock.isRunning {
                        livePulseWaveCard
                    }
                    calibrationCard
                    if heartClock.isRunning && heartClock.source == .cameraFingerPPG && heartClock.trackingState != .holdFreewheel {
                        resumeGesturesButton
                    }
                    sourceSelectorCard
                    multiplierRow
                    outputControlsSection
                    howToUseCard
                }
                .padding(16)
            }
            .background(Color(red: 0.03, green: 0.035, blue: 0.055))
            .navigationTitle("Heartbeat MIDI Clock")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .preferredColorScheme(.dark)
        .onDisappear {
            // Always release rear camera PPG when leaving the sheet so TrueDepth/Face/Hand/LiDAR resumes immediately
            if heartClock.isRunning && heartClock.source == .cameraFingerPPG {
                heartClock.holdAndResumeGestures()
            }
        }
    }

    private var oledHeaderCard: some View {
        HStack(spacing: 12) {
            Image(systemName: "heart.fill")
                .font(.system(size: 30, weight: .bold))
                .foregroundStyle(heartClock.beatFlash ? .red : .pink.opacity(0.75))
                .scaleEffect(heartClock.beatFlash ? 1.18 : 1.0)
                .animation(.easeOut(duration: 0.08), value: heartClock.beatFlash)

            VStack(alignment: .leading, spacing: 2) {
                Text("HEARTBEAT · MIDI CLOCK (24 PPQN)")
                    .font(.system(size: 9, weight: .black, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.5))
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(heartClock.hasLiveReading ? "\(Int(heartClock.effectiveBPM.rounded())) BPM" : "-- BPM")
                        .font(.system(size: 28, weight: .black, design: .monospaced))
                        .foregroundStyle(heartClock.hasLiveReading ? .mint : .orange)
                    if heartClock.hasLiveReading {
                        Text("HR \(Int(heartClock.liveBPM.rounded())) · \(heartClock.detectedBeatsCount) beats")
                            .font(.system(size: 11, weight: .bold, design: .monospaced))
                            .foregroundStyle(.cyan)
                    }
                }
                Text("\(heartClock.trackingState.rawValue) · \(heartClock.statusMessage)")
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundStyle(heartClock.trackingState == .locked ? .mint : .yellow)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(Color.black.opacity(0.78), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.pink.opacity(0.35), lineWidth: 1))
    }

    private var cameraLensGuideCard: some View {
        HStack(spacing: 12) {
            // Simple back-of-iPhone lens diagram showing Main 1× Wide lens (top-left) + Flash
            ZStack {
                RoundedRectangle(cornerRadius: 10)
                    .fill(Color.white.opacity(0.08))
                    .frame(width: 56, height: 56)
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.white.opacity(0.22), lineWidth: 1))
                // Top-left = Main 1x Wide lens (highlighted!)
                Circle()
                    .fill(heartClock.fingerDetected ? Color.mint.opacity(0.45) : Color.pink.opacity(0.35))
                    .frame(width: 20, height: 20)
                    .overlay(Circle().stroke(heartClock.fingerDetected ? Color.mint : Color.pink, lineWidth: 2))
                    .offset(x: -12, y: -12)
                // Bottom-left = Ultra-Wide
                Circle()
                    .stroke(Color.white.opacity(0.3), lineWidth: 1.2)
                    .frame(width: 16, height: 16)
                    .offset(x: -12, y: 12)
                // Right-middle = Telephoto
                Circle()
                    .stroke(Color.white.opacity(0.3), lineWidth: 1.2)
                    .frame(width: 16, height: 16)
                    .offset(x: 13, y: 2)
                // Top-right = LED Flash
                Circle()
                    .fill(Color.yellow.opacity(0.85))
                    .frame(width: 9, height: 9)
                    .offset(x: 13, y: -14)
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text("WHICH LENS TO COVER")
                        .font(.system(size: 10, weight: .black, design: .monospaced))
                        .foregroundStyle(.pink)
                    if heartClock.isRunning {
                        Text(heartClock.fingerDetected ? "FINGER OK ✓" : "NO FINGER")
                            .font(.system(size: 9, weight: .black, design: .monospaced))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(heartClock.fingerDetected ? Color.mint.opacity(0.25) : Color.orange.opacity(0.25), in: Capsule())
                            .foregroundStyle(heartClock.fingerDetected ? .mint : .orange)
                    }
                }
                Text("Rest your fingertip lightly over the TOP-LEFT Main 1× lens (right next to the glowing yellow flash). Don't press hard — light touch lets blood pulse clearly.")
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.85))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(10)
        .background(Color.pink.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.pink.opacity(0.30), lineWidth: 0.9))
    }

    private var livePulseWaveCard: some View {
        let isRecordingBeats = heartClock.isRunning && heartClock.fingerDetected && heartClock.detectedBeatsCount > 0
        let statusLabel: String = {
            if heartClock.hasLiveReading { return "LOCKED • \(Int(heartClock.liveBPM.rounded())) BPM" }
            if isRecordingBeats { return "RECORDING • \(heartClock.detectedBeatsCount) BEATS" }
            if heartClock.fingerDetected { return "SENSING PULSE..." }
            return "PLACE FINGER ON LENS"
        }()
        let statusColor: Color = heartClock.hasLiveReading
            ? Color(red: 0.25, green: 0.92, blue: 0.55)
            : (isRecordingBeats ? Color(red: 0.98, green: 0.72, blue: 0.24) : .pink)

        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Circle()
                    .fill(heartClock.beatFlash ? Color.white : statusColor)
                    .frame(width: 7, height: 7)
                    .scaleEffect(heartClock.beatFlash ? 1.45 : 1.0)
                    .animation(.easeOut(duration: 0.09), value: heartClock.beatFlash)
                Text("LIVE PULSE TELEMETRY")
                    .font(.system(size: 9, weight: .black, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.68))
                Spacer()
                Text(statusLabel)
                    .font(.system(size: 9, weight: .black, design: .monospaced))
                    .foregroundStyle(statusColor)
            }
            GeometryReader { g in
                let pts = heartClock.pulseWaveform
                let w = max(1, g.size.width)
                let h = max(1, g.size.height)
                ZStack {
                    Path { grid in
                        grid.move(to: CGPoint(x: 0, y: h * 0.5))
                        grid.addLine(to: CGPoint(x: w, y: h * 0.5))
                        grid.move(to: CGPoint(x: 0, y: h * 0.25))
                        grid.addLine(to: CGPoint(x: w, y: h * 0.25))
                        grid.move(to: CGPoint(x: 0, y: h * 0.75))
                        grid.addLine(to: CGPoint(x: w, y: h * 0.75))
                    }
                    .stroke(Color.white.opacity(0.08), lineWidth: 0.6)

                    Path { p in
                        guard pts.count > 1 else { return }
                        for i in pts.indices {
                            let x = w * CGFloat(i) / CGFloat(pts.count - 1)
                            let y = h * 0.5 - CGFloat(pts[i]) * (h * 0.44)
                            if i == 0 { p.move(to: CGPoint(x: x, y: y)) }
                            else { p.addLine(to: CGPoint(x: x, y: y)) }
                        }
                    }
                    .stroke(
                        LinearGradient(colors: [.pink, Color(red: 0.25, green: 0.92, blue: 0.55)], startPoint: .leading, endPoint: .trailing),
                        style: StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round)
                    )
                    .shadow(color: statusColor.opacity(heartClock.beatFlash ? 0.85 : 0.3), radius: heartClock.beatFlash ? 6 : 2)
                }
            }
            .frame(height: 58)
        }
        .padding(10)
        .background(Color.black.opacity(0.72), in: RoundedRectangle(cornerRadius: 10))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(heartClock.beatFlash ? statusColor.opacity(0.85) : Color.white.opacity(0.14), lineWidth: heartClock.beatFlash ? 1.4 : 0.8)
        )
    }

    private var calibrationCard: some View {
        let baseBPMInt = Int(heartClock.targetBaseBPM.rounded())
        let calTitle: String
        if let restHR = heartClock.calibratedRestingHR {
            calTitle = "RE-CALIBRATE (\(Int(restHR.rounded()))→\(baseBPMInt))"
        } else {
            calTitle = "SET MY PULSE = \(baseBPMInt) BPM"
        }
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("CALIBRATE RESTING HR → BASE BPM")
                    .font(.system(size: 10, weight: .black, design: .monospaced))
                    .foregroundStyle(.cyan)
                Spacer()
                Text("\(baseBPMInt) BPM")
                    .font(.system(size: 12, weight: .black, design: .monospaced))
                    .foregroundStyle(.mint)
            }
            Slider(value: Binding(
                get: { heartClock.targetBaseBPM },
                set: { heartClock.setTargetBaseBPM($0) }
            ), in: 60...180, step: 1)
            .tint(.cyan)
            HStack(spacing: 8) {
                Button {
                    heartClock.calibrateRestingHeartRate()
                } label: {
                    Text(calTitle)
                        .font(.system(size: 10, weight: .black, design: .monospaced))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                        .background(heartClock.hasLiveReading ? Color.cyan.opacity(0.24) : Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 7))
                        .overlay(RoundedRectangle(cornerRadius: 7).stroke(heartClock.hasLiveReading ? Color.cyan : Color.white.opacity(0.15), lineWidth: 1))
                        .foregroundStyle(heartClock.hasLiveReading ? .cyan : .white.opacity(0.45))
                }
                .buttonStyle(.plain)
                .disabled(!heartClock.hasLiveReading)

                if heartClock.calibratedRestingHR != nil {
                    Button("RESET") {
                        heartClock.clearCalibration()
                    }
                    .font(.system(size: 10, weight: .black, design: .monospaced))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 9)
                    .background(Color.white.opacity(0.10), in: RoundedRectangle(cornerRadius: 7))
                    .foregroundStyle(.white)
                }
            }
            Text("Locks your resting pulse to your chosen Base BPM (e.g. 120). As your heart speeds up or slows down, the tempo rises and falls proportionally.")
                .font(.system(size: 11))
                .foregroundStyle(.white.opacity(0.68))
        }
        .padding(10)
        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 9))
    }

    private var resumeGesturesButton: some View {
        Button {
            heartClock.holdAndResumeGestures()
        } label: {
            Text("HOLD TEMPO & RESUME FACE / HAND GESTURES")
                .font(.system(size: 11, weight: .black, design: .monospaced))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
                .background(Color.yellow.opacity(0.22), in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.yellow, lineWidth: 1))
                .foregroundStyle(.yellow)
        }
        .buttonStyle(.plain)
    }

    private var sourceSelectorCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("HEART RATE SOURCE")
                .font(.system(size: 9, weight: .black, design: .monospaced))
                .foregroundStyle(.white.opacity(0.6))
            ForEach(HeartRateSource.allCases) { src in
                let selected = heartClock.source == src
                Button {
                    heartClock.source = src
                    if heartClock.isRunning { heartClock.start() }
                } label: {
                    HStack {
                        Circle()
                            .fill(selected ? Color.cyan : Color.white.opacity(0.2))
                            .frame(width: 8, height: 8)
                        Text(src.rawValue)
                            .font(.system(size: 11, weight: .black, design: .monospaced))
                        Spacer()
                        if selected {
                            Text("SELECTED")
                                .font(.system(size: 9, weight: .black, design: .monospaced))
                                .foregroundStyle(.cyan)
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 9)
                    .background(selected ? Color.cyan.opacity(0.18) : Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 7))
                    .overlay(RoundedRectangle(cornerRadius: 7).stroke(selected ? Color.cyan : Color.white.opacity(0.14), lineWidth: 1))
                    .foregroundStyle(.white)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var multiplierRow: some View {
        HStack(spacing: 8) {
            Button {
                heartClock.setMultiplier(1.0)
            } label: {
                Text("×1 BPM")
                    .font(.system(size: 10, weight: .black, design: .monospaced))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 9)
                    .background(heartClock.tempoMultiplier == 1.0 ? Color.cyan.opacity(0.24) : Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 6))
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(heartClock.tempoMultiplier == 1.0 ? Color.cyan : Color.white.opacity(0.16), lineWidth: 1))
                    .foregroundStyle(heartClock.tempoMultiplier == 1.0 ? .cyan : .white)
            }
            .buttonStyle(.plain)

            Button {
                heartClock.setMultiplier(2.0)
            } label: {
                Text("×2 EDM")
                    .font(.system(size: 10, weight: .black, design: .monospaced))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 9)
                    .background(heartClock.tempoMultiplier == 2.0 ? Color.cyan.opacity(0.24) : Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 6))
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(heartClock.tempoMultiplier == 2.0 ? Color.cyan : Color.white.opacity(0.16), lineWidth: 1))
                    .foregroundStyle(heartClock.tempoMultiplier == 2.0 ? .cyan : .white)
            }
            .buttonStyle(.plain)
        }
    }

    private var outputControlsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Toggle("Send MIDI Clock (0xF8) to External Synths", isOn: Binding(
                get: { heartClock.clockEnabled },
                set: { heartClock.setClockEnabled($0) }
            ))
            .font(.system(size: 11, weight: .bold))
            .tint(.mint)

            Toggle("Sync Built-In Arpeggiator Tempo", isOn: $heartClock.syncArpeggiator)
                .font(.system(size: 11, weight: .bold))
                .tint(.cyan)

            Button {
                if heartClock.isRunning {
                    heartClock.stop()
                } else {
                    heartClock.start()
                }
            } label: {
                Text(heartClock.isRunning ? "STOP HEARTBEAT CLOCK" : "START HEARTBEAT CLOCK")
                    .font(.system(size: 12, weight: .black, design: .monospaced))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(heartClock.isRunning ? Color.red.opacity(0.28) : Color.mint.opacity(0.26), in: RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(heartClock.isRunning ? Color.red : Color.mint, lineWidth: 1.2))
                    .foregroundStyle(heartClock.isRunning ? .red : .mint)
            }
            .buttonStyle(.plain)
        }
    }

    private var howToUseCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("HOW TO USE")
                .font(.system(size: 9, weight: .black, design: .monospaced))
                .foregroundStyle(.cyan)
            Text("• Apple Watch (Health): Start any Workout on your Apple Watch (e.g. Other or Mind & Body) so watchOS streams live heart rate every ~5 seconds. Without an active Workout, Watch only updates every few minutes.")
                .font(.system(size: 11))
                .foregroundStyle(.white.opacity(0.78))
            Text("• BLE Watch / Strap: Connects automatically to any Bluetooth Heart Rate strap (Polar, Garmin, Wahoo) or Apple Watch running a BLE broadcaster app like HeartCast for 1-second live BPM.")
                .font(.system(size: 11))
                .foregroundStyle(.white.opacity(0.78))
            Text("• Camera Finger PPG: Rest fingertip gently over the rear camera lens. Lift your finger after locking to HOLD your tempo and immediately resume Face/Hand/LiDAR gestures.")
                .font(.system(size: 11))
                .foregroundStyle(.white.opacity(0.78))
        }
        .padding(10)
        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 9))
    }
}

// MARK: - Hardware Rack-Mount Rotary Dial

private struct SynthRotaryDial: View {
    let title: String
    @Binding var value: Float
    let range: ClosedRange<Float>
    let defaultValue: Float
    var accent: Color = Color(red: 0.96, green: 0.62, blue: 0.16)
    var size: CGFloat = 46
    let display: String

    @State private var dragStartValue: Float? = nil

    private var normalized: Double {
        let span = max(0.0001, range.upperBound - range.lowerBound)
        return Double(max(0, min(1, (value - range.lowerBound) / span)))
    }

    private var knobAngle: Angle {
        .degrees(-135.0 + normalized * 270.0)
    }

    var body: some View {
        VStack(spacing: 3) {
            ZStack {
                // Engraved detent tick ring
                ForEach(0..<11, id: \.self) { i in
                    Rectangle()
                        .fill(Double(i) / 10.0 <= normalized + 0.01 ? accent.opacity(0.85) : Color.white.opacity(0.22))
                        .frame(width: i == 0 || i == 5 || i == 10 ? 1.5 : 1.0, height: i == 0 || i == 5 || i == 10 ? 4.5 : 3.0)
                        .offset(y: -(size * 0.52))
                        .rotationEffect(.degrees(-135.0 + Double(i) * 27.0))
                }

                // Recessed LED collar background track
                Circle()
                    .trim(from: 0.125, to: 0.875)
                    .stroke(Color.black.opacity(0.65), style: StrokeStyle(lineWidth: 2.8, lineCap: .round))
                    .rotationEffect(.degrees(90))
                    .frame(width: size * 0.86, height: size * 0.86)

                // Active LED collar arc
                Circle()
                    .trim(from: 0.125, to: 0.125 + 0.75 * normalized)
                    .stroke(accent, style: StrokeStyle(lineWidth: 2.8, lineCap: .round))
                    .rotationEffect(.degrees(90))
                    .frame(width: size * 0.86, height: size * 0.86)
                    .shadow(color: accent.opacity(0.55), radius: 2.5)

                // Outer knurled metal skirt
                Circle()
                    .fill(
                        RadialGradient(
                            colors: [Color(white: 0.28), Color(white: 0.08)],
                            center: .topLeading,
                            startRadius: 2,
                            endRadius: size * 0.55
                        )
                    )
                    .frame(width: size * 0.68, height: size * 0.68)
                    .overlay(Circle().stroke(Color.white.opacity(0.18), lineWidth: 0.7))
                    .shadow(color: .black.opacity(0.75), radius: 3, y: 2)

                // Top anodized cap + crisp indicator notch
                Circle()
                    .fill(
                        LinearGradient(
                            colors: [Color(white: 0.22), Color(white: 0.11)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .frame(width: size * 0.54, height: size * 0.54)
                    .overlay(
                        VStack {
                            Capsule()
                                .fill(accent)
                                .frame(width: 2.2, height: size * 0.18)
                                .padding(.top, 2.5)
                            Spacer()
                        }
                        .rotationEffect(knobAngle)
                    )
            }
            .frame(width: size * 1.08, height: size * 1.08)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { gesture in
                        if dragStartValue == nil {
                            dragStartValue = value
                        }
                        let start = dragStartValue ?? value
                        let span = range.upperBound - range.lowerBound
                        let delta = Float(-gesture.translation.height / 130.0) * span
                        value = max(range.lowerBound, min(range.upperBound, start + delta))
                    }
                    .onEnded { _ in
                        dragStartValue = nil
                    }
            )
            .onTapGesture(count: 2) {
                value = max(range.lowerBound, min(range.upperBound, defaultValue))
            }

            Text(title)
                .font(.system(size: 7.5, weight: .black, design: .monospaced))
                .foregroundStyle(.white.opacity(0.62))
                .lineLimit(1)
            Text(display)
                .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                .foregroundStyle(accent)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .frame(maxWidth: .infinity)
    }
}

// MARK: - 2035 Spatial Active Gesture Telemetry & Hand Pinch Helpers

extension SpatialSoundscapeView {
    private var activeGestureTelemetry2035: some View {
        let e = engine.expressionState
        let dev = max(
            e.mouthOpenAmount * 1.15,
            max(e.smileAmount, e.frownAmount) * 0.95,
            e.browRaiseAmount * 0.90,
            max(abs(e.headPitch), abs(e.headYaw)) * 0.85,
            abs(e.headTilt) * 0.70
        )
        let energy = Double(max(0, min(1, dev)))
        let phaseLabel: String = energy < 0.20 ? "DEADPAN GROOVE" : (energy < 0.60 ? "BUILD" : "DROP")
        let phaseColor: Color = energy < 0.20
            ? Color.white.opacity(0.75)
            : (energy < 0.60 ? Color(red: 0.98, green: 0.72, blue: 0.24) : Color(red: 0.25, green: 0.92, blue: 0.55))

        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Circle()
                    .fill(e.detected ? phaseColor : Color.white.opacity(0.22))
                    .frame(width: 6, height: 6)
                    .shadow(color: e.detected ? phaseColor.opacity(0.85) : .clear, radius: 5)
                Text(phaseLabel)
                    .font(.system(size: 9.5, weight: .black, design: .monospaced))
                    .tracking(0.8)
                    .foregroundStyle(phaseColor)
                Spacer()
                Text("TILT→\(engine.gestureMapping.headTiltTarget.rawValue.uppercased())")
                    .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.55))
                    .lineLimit(1)
            }

            // Sleek 2035 energy bar: Deadpan → Build → Drop
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.white.opacity(0.08))
                    Capsule()
                        .fill(
                            LinearGradient(
                                colors: [Color.white.opacity(0.45), Color(red: 0.98, green: 0.72, blue: 0.24), Color(red: 0.25, green: 0.92, blue: 0.55)],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                        .frame(width: max(8, geo.size.width * energy))
                        .animation(.easeOut(duration: 0.12), value: energy)
                }
            }
            .frame(height: 5)

            HStack {
                Text("DEADPAN")
                Spacer()
                Text("BUILD")
                Spacer()
                Text("DROP")
            }
            .font(.system(size: 7.5, weight: .bold, design: .monospaced))
            .foregroundStyle(.white.opacity(0.38))
        }
        .padding(9)
        .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.white.opacity(0.11), lineWidth: 0.7))
    }

    private var handPinchTelemetryStrip: some View {
        let hand = engine.handSnapshot.primaryHand
        let detected = hand.detected
        let pinch = max(0, min(1, hand.pinchOpenness))
        let cutoffHz = Int(220.0 + powf(pinch, 1.35) * 6200.0)
        let fingers = detected ? hand.fingerCount : 0

        return HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("THUMB↔INDEX PINCH")
                    .font(.system(size: 8, weight: .black, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.52))
                Text(detected ? "\(Int(pinch * 100))% → \(cutoffHz) Hz" : "AUTO DEFAULT SIZE")
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundStyle(detected ? Color(red: 0.25, green: 0.92, blue: 0.55) : .white.opacity(0.65))
            }
            Spacer()
            HStack(spacing: 3) {
                ForEach(1...5, id: \.self) { idx in
                    Circle()
                        .fill(idx <= fingers ? Color(red: 0.98, green: 0.72, blue: 0.24) : Color.white.opacity(0.14))
                        .frame(width: 7, height: 7)
                }
            }
            Text("\(fingers)/5")
                .font(.system(size: 9, weight: .black, design: .monospaced))
                .foregroundStyle(.white.opacity(0.75))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 7))
        .overlay(RoundedRectangle(cornerRadius: 7).stroke(detected ? Color(red: 0.25, green: 0.92, blue: 0.55).opacity(0.35) : Color.white.opacity(0.10), lineWidth: 0.7))
    }
}

// MARK: - 1-Page, 1-Gesture-at-a-Time MIDI Face Wizard

private struct MIDIFaceWizardSheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var engine: SpatialSoundscapeEngine
    @State private var stepIndex = 0

    private struct WizardStep: Identifiable {
        let id: String
        let title: String
        let hint: String
        let icon: String
    }

    private let steps: [WizardStep] = [
        WizardStep(id: "headTilt", title: "HEAD TILT", hint: "Tilt your head left or right to bend the sound.", icon: "arrow.left.and.right"),
        WizardStep(id: "mouth", title: "MOUTH OPEN", hint: "Open your mouth wide to build & drop energy.", icon: "mouth"),
        WizardStep(id: "smile", title: "SMILE", hint: "Smile smoothly to sweep resonance or shimmer.", icon: "face.smiling"),
        WizardStep(id: "brow", title: "BROW RAISE", hint: "Lift your eyebrows to wash in long reverb & echo.", icon: "eyebrow")
    ]

    private let quickTargets: [GestureEffectTarget] = [
        .filterCutoff, .resonance, .reverb, .echo, .pitch, .arpSpeed, .vibrato, .off
    ]

    private func liveValue(for id: String) -> Float {
        let e = engine.expressionState
        switch id {
        case "headTilt": return min(1, abs(e.headTilt))
        case "mouth": return min(1, e.mouthOpenAmount)
        case "smile": return min(1, e.smileAmount)
        case "brow": return min(1, e.browRaiseAmount)
        default: return 0
        }
    }

    private func targetBinding(for id: String) -> Binding<GestureEffectTarget> {
        Binding(
            get: {
                switch id {
                case "headTilt": return engine.gestureMapping.headTiltTarget
                case "mouth": return engine.gestureMapping.mouthOpenTarget
                case "smile": return engine.gestureMapping.smileTarget
                case "brow": return engine.gestureMapping.browRaiseTarget
                default: return .off
                }
            },
            set: { newTarget in
                switch id {
                case "headTilt": engine.gestureMapping.headTiltTarget = newTarget
                case "mouth": engine.gestureMapping.mouthOpenTarget = newTarget
                case "smile": engine.gestureMapping.smileTarget = newTarget
                case "brow":
                    engine.gestureMapping.browRaiseTarget = newTarget
                    engine.gestureMapping.leftBrowTarget = newTarget
                    engine.gestureMapping.rightBrowTarget = newTarget
                default: break
                }
            }
        )
    }

    var body: some View {
        let step = steps[stepIndex]
        let live = Double(liveValue(for: step.id))
        let currentTarget = targetBinding(for: step.id).wrappedValue

        NavigationStack {
            VStack(spacing: 18) {
                // Step progress header
                VStack(spacing: 6) {
                    Text("STEP \(stepIndex + 1) OF \(steps.count)")
                        .font(.system(size: 11, weight: .black, design: .monospaced))
                        .tracking(1.2)
                        .foregroundStyle(Color(red: 0.25, green: 0.92, blue: 0.55))
                    HStack(spacing: 6) {
                        ForEach(0..<steps.count, id: \.self) { i in
                            Capsule()
                                .fill(i <= stepIndex ? Color(red: 0.25, green: 0.92, blue: 0.55) : Color.white.opacity(0.14))
                                .frame(height: 4)
                        }
                    }
                }
                .padding(.top, 8)

                // Focused 2035 gesture sensor card
                VStack(spacing: 12) {
                    Image(systemName: step.icon)
                        .font(.system(size: 38, weight: .light))
                        .foregroundStyle(live > 0.15 ? Color(red: 0.25, green: 0.92, blue: 0.55) : .white.opacity(0.85))
                        .scaleEffect(1.0 + live * 0.14)
                        .animation(.easeOut(duration: 0.12), value: live)

                    Text(step.title)
                        .font(.system(size: 22, weight: .black, design: .monospaced))
                        .foregroundStyle(.white)

                    Text(step.hint)
                        .font(.system(size: 13))
                        .foregroundStyle(.white.opacity(0.68))
                        .multilineTextAlignment(.center)

                    // Live test meter
                    VStack(spacing: 5) {
                        HStack {
                            Text("TRY IT NOW")
                            Spacer()
                            Text("\(Int(live * 100))%")
                                .foregroundStyle(Color(red: 0.25, green: 0.92, blue: 0.55))
                        }
                        .font(.system(size: 10, weight: .black, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.55))

                        GeometryReader { g in
                            ZStack(alignment: .leading) {
                                Capsule().fill(Color.white.opacity(0.10))
                                Capsule()
                                    .fill(Color(red: 0.25, green: 0.92, blue: 0.55))
                                    .frame(width: max(6, g.size.width * live))
                                    .animation(.easeOut(duration: 0.1), value: live)
                            }
                        }
                        .frame(height: 8)
                    }
                    .padding(.top, 4)
                }
                .padding(20)
                .frame(maxWidth: .infinity)
                .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 16))
                .overlay(RoundedRectangle(cornerRadius: 16).stroke(Color.white.opacity(0.14), lineWidth: 1))

                // Simple target buttons
                VStack(alignment: .leading, spacing: 8) {
                    Text("MAP THIS GESTURE TO")
                        .font(.system(size: 10, weight: .black, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.55))

                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                        ForEach(quickTargets) { target in
                            let selected = currentTarget == target
                            Button {
                                targetBinding(for: step.id).wrappedValue = target
                            } label: {
                                Text(target.rawValue.uppercased())
                                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 12)
                                    .foregroundStyle(selected ? .black : .white)
                                    .background(selected ? Color(red: 0.25, green: 0.92, blue: 0.55) : Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                Spacer()

                // Navigation buttons
                HStack(spacing: 10) {
                    Button {
                        if stepIndex > 0 { stepIndex -= 1 } else { dismiss() }
                    } label: {
                        Text(stepIndex > 0 ? "BACK" : "CLOSE")
                            .font(.system(size: 12, weight: .black, design: .monospaced))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                            .background(Color.white.opacity(0.09), in: RoundedRectangle(cornerRadius: 10))
                            .foregroundStyle(.white)
                    }
                    .buttonStyle(.plain)

                    Button {
                        if stepIndex < steps.count - 1 {
                            stepIndex += 1
                        } else {
                            dismiss()
                        }
                    } label: {
                        Text(stepIndex < steps.count - 1 ? "NEXT GESTURE →" : "DONE")
                            .font(.system(size: 12, weight: .black, design: .monospaced))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                            .background(Color(red: 0.25, green: 0.92, blue: 0.55), in: RoundedRectangle(cornerRadius: 10))
                            .foregroundStyle(.black)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(18)
            .background(Color(red: 0.06, green: 0.065, blue: 0.08).ignoresSafeArea())
            .navigationTitle("Add Gesture Control")
            .navigationBarTitleDisplayMode(.inline)
        }
        .preferredColorScheme(.dark)
    }
}
