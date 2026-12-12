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
    @State private var showMappingMonitor = false
    @State private var showHandCalibrationSheet = false
    @State private var calibratingExpression: ExpressionControl?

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
                }
                sensorContextBar
                if engine.mode == .expression {
                    expressionStatusStrip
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
                        }
                        showConnectionWizard = true
                    }
                )
                .transition(.opacity)
                .zIndex(5)
            }
        }
        .preferredColorScheme(.dark)
        .onAppear { engine.start() }
        .onDisappear { engine.stop() }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .active:
                engine.start()
            case .background:
                engine.stop()
            default:
                break
            }
        }
        .onChange(of: activeTab) { _, tab in
            engine.controllerOnly = tab == .controller
        }
        .onChange(of: engine.sensorSource) { _, sensor in
            let supported = expressionControls(for: sensor)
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
        .sheet(isPresented: $showMappingMonitor) {
            MappingMonitorSheet(engine: engine, output: engine.externalOutput)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
        .fullScreenCover(item: $calibratingExpression) { control in
            ExpressionCalibrationScreen(engine: engine, control: control) {
                calibratingExpression = nil
            }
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
                        showConnectionWizard = true
                    } label: {
                        Label("Setup", systemImage: "slider.horizontal.3")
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
                    showMappingMonitor = true
                } label: {
                    Label("Live Mappings & Sensor Values", systemImage: "waveform.path.ecg")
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
            return "STOPPED · AUDIO AND MIDI SILENCED"
        }
        if engine.externalOutput.midiEnabled {
            return engine.externalOutput.midiDestinationCount > 0
                ? "MIDI READY · \(engine.externalOutput.midiDestinationCount) OUTPUT(S)"
                : "MIDI ON · NO OUTPUT FOUND"
        }
        if engine.externalOutput.oscEnabled {
            return "OSC ON · \(engine.externalOutput.oscStatus)"
        }
        return "AUDIO OFF · CONNECT A MIDI OR OSC OUTPUT"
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
                case .multiLayer:
                    drawMultiLayerZones(context: &context, size: size, motion: motion)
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

            let tag = Text("\(layer.engine.shortName) · \(layer.zone.rawValue)")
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

            let readout = Text(String(format: "%@ · %dF · %.0fcm", label, hand.fingerCount, hand.distanceMeters * 100))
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
            drawHand(hands.primaryHand, label: "SOUND 1 · PITCH", color: .cyan)
            if hands.secondaryHand.detected {
                drawHand(hands.secondaryHand, label: "SOUND 2 · PITCH", color: .orange)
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
                let txt = Text("L \(Int(expr.poseAngles.leftArmToBodyDeg.rounded()))°")
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundColor(.mint)
                context.draw(txt, at: CGPoint(x: ls.x - 18, y: ls.y - 14))
            }
            if let le {
                let txt = Text("ELB \(Int(expr.poseAngles.leftElbowBendDeg.rounded()))°")
                    .font(.system(size: 9, weight: .semibold, design: .monospaced))
                    .foregroundColor(.white.opacity(0.85))
                context.draw(txt, at: CGPoint(x: le.x - 18, y: le.y + 14))
            }
            if let rs {
                let txt = Text("R \(Int(expr.poseAngles.rightArmToBodyDeg.rounded()))°")
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundColor(Color(red: 0.98, green: 0.78, blue: 0.22))
                context.draw(txt, at: CGPoint(x: rs.x + 18, y: rs.y - 14))
            }
            if let re {
                let txt = Text("ELB \(Int(expr.poseAngles.rightElbowBendDeg.rounded()))°")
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
                            .foregroundStyle(.white)
                        Text(engine.isMuted
                             ? (engine.isSynthPreviewActive ? "PREVIEW · OTHERWISE PAUSED" : "OUTPUT PAUSED")
                             : "SPATIAL INSTRUMENT")
                            .font(.system(size: 10, weight: .bold, design: .monospaced))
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
                    ? "LiDAR DISTANCE → PITCH"
                    : "ROOM MOTION → MIDI NOTES & CONTROLS"
            case .theremin: return "DISTANCE = PITCH · HEIGHT = VOLUME"
            case .expression:
                return engine.sensorSource == .rearLiDAR
                    ? "BODY POSE + FACE → MIDI"
                    : "FACE + HANDS → MIDI"
            default: break
            }
        }
        switch engine.mode {
        case .motionSonification:
            return engine.lidarTracksDistance && engine.sensorSource == .rearLiDAR
                ? "LiDAR distance → pitch · move closer / farther"
                : "Room motion → notes · touch orb for control"
        case .multiLayer: return "Wave in zones or touch orb"
        case .theremin: return "Distance = pitch · Height = volume"
        case .dualHandTheremin: return "Each hand controls one sound: depth = pitch · height = level"
        case .environmentalOrchestra: return "Point rear LiDAR at room & sweep"
        case .expression:
            if engine.sensorSource == .rearLiDAR {
                return "Rear camera · body pose and expression"
            }
            return engine.isTrueDepthSupported
                ? "TrueDepth camera · face, eyes and brows"
                : "TrueDepth unavailable · rear camera fallback"
        }
    }

    private var controllerModeDescription: String {
        switch engine.mode {
        case .theremin:
            return "DISTANCE → PITCH · HEIGHT → VOLUME"
        case .dualHandTheremin:
            return "EACH HAND → ITS OWN SOUND · DEPTH → PITCH · HEIGHT → LEVEL"
        case .expression:
            return engine.sensorSource == .rearLiDAR
                ? "BODY POSE + FACE → MIDI"
                : "FACE + HANDS → MIDI"
        default:
            return engine.lidarTracksDistance
                ? "LiDAR DISTANCE → MIDI PITCH"
                : "ROOM MOTION → MIDI NOTES & CONTROLS"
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
                statusTitle = "OUT OF RANGE · HOLDING LAST VALUE"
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
                statusTitle = "TRUEDEPTH UNAVAILABLE · REAR FALLBACK"
            } else {
                statusTitle = expressionLive ? "EXPRESSION TRACKING LIVE" : "WAITING FOR FACE / BODY"
            }
            statusColor = expressionLive && engine.trackingDiagnostic == nil
                && !(engine.sensorSource == .frontTrueDepth && !engine.isTrueDepthSupported)
                ? .mint
                : .orange
        } else if engine.lidarTracksDistance {
            statusTitle = "LiDAR DISTANCE · \(String(format: "%.2f m", engine.motionSnapshot.proximityMeters))"
            statusColor = .cyan
        } else {
            statusTitle = motionLive ? "LiDAR MOTION LIVE" : "LiDAR READY · MOVE IN VIEW"
            statusColor = motionLive ? .mint : .orange
        }

        return HStack(spacing: 9) {
            Circle()
                .fill(statusColor)
                .frame(width: 8, height: 8)
                .shadow(color: statusColor.opacity(0.75), radius: 5)
            VStack(alignment: .leading, spacing: 2) {
                Text(statusTitle)
                    .font(.system(size: 12, weight: .black, design: .monospaced))
                    .foregroundStyle(statusColor)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                Text(engine.trackingDiagnostic ?? modeHintText)
                    .font(.system(size: 11, weight: engine.trackingDiagnostic == nil ? .medium : .bold, design: .monospaced))
                    .foregroundStyle(engine.trackingDiagnostic == nil ? .white.opacity(0.72) : .orange)
                    .lineLimit(2)
                    .minimumScaleFactor(0.85)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if !engine.controllerOnly {
                Button {
                    showMappingMonitor = true
                } label: {
                    Label("MAP", systemImage: "slider.horizontal.3")
                        .font(.system(size: 11, weight: .black, design: .monospaced))
                        .labelStyle(.titleAndIcon)
                        .foregroundStyle(.green)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 7)
                        .frame(minHeight: 40)
                        .background(Color.green.opacity(0.11), in: Capsule())
                        .overlay(Capsule().stroke(Color.green.opacity(0.35), lineWidth: 0.7))
                }
            }
            if isHandMode {
                Button {
                    showHandCalibrationSheet = true
                } label: {
                    Label("CAL", systemImage: "scope")
                        .font(.system(size: 11, weight: .black, design: .monospaced))
                        .foregroundStyle(.cyan)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 7)
                        .frame(minHeight: 40)
                        .background(Color.cyan.opacity(0.11), in: Capsule())
                        .overlay(Capsule().stroke(Color.cyan.opacity(0.35), lineWidth: 0.7))
                }
            }
            if engine.mode == .expression {
                Button {
                    calibratingExpression = engine.expressionMonitorControl
                } label: {
                    Label("CAL", systemImage: "scope")
                        .font(.system(size: 11, weight: .black, design: .monospaced))
                        .foregroundStyle(.cyan)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 7)
                        .frame(minHeight: 40)
                        .background(Color.cyan.opacity(0.11), in: Capsule())
                        .overlay(Capsule().stroke(Color.cyan.opacity(0.35), lineWidth: 0.7))
                }
                if engine.sensorSource == .rearLiDAR {
                    Button {
                        showHandCalibrationSheet = true
                    } label: {
                        Label("RANGE", systemImage: "ruler")
                            .font(.system(size: 12, weight: .black, design: .monospaced))
                            .foregroundStyle(.mint)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 7)
                            .frame(minHeight: 44)
                            .background(Color.mint.opacity(0.11), in: Capsule())
                            .overlay(Capsule().stroke(Color.mint.opacity(0.35), lineWidth: 0.7))
                    }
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

    private var expressionStatusStrip: some View {
        let state = engine.expressionState
        let controls = expressionControls(for: engine.sensorSource)
        let columns = Array(repeating: GridItem(.flexible(), spacing: 5), count: 4)
        return LazyVGrid(columns: columns, spacing: 5) {
            ForEach(controls) { control in
                Button {
                    calibratingExpression = control
                } label: {
                    expressionBadge(
                        title: expressionShortName(control, sensor: engine.sensorSource),
                        value: state.value(for: control),
                        color: expressionColor(control)
                    )
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Calibrate \(control.rawValue)")
            }
        }
        .padding(6)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(Color.cyan.opacity(0.20), lineWidth: 0.7)
        )
    }

    private func expressionControls(for sensor: SensorSourceMode) -> [ExpressionControl] {
        if sensor == .frontTrueDepth {
            return [.smile, .frown, .mouth, .leftBrow, .rightBrow, .leftEye, .rightEye, .headTiltLeft, .headTiltRight]
        }
        return [.reach, .armSpread, .horizontal, .headTiltLeft, .headTiltRight]
    }

    private func expressionShortName(_ control: ExpressionControl, sensor: SensorSourceMode) -> String {
        switch control {
        case .smile: return "SMILE"
        case .frown: return "FROWN"
        case .mouth: return "MOUTH"
        case .leftBrow: return "L BROW"
        case .rightBrow: return "R BROW"
        case .leftEye: return "L EYE"
        case .rightEye: return "R EYE"
        case .headTiltLeft: return sensor == .rearLiDAR ? "TILT L" : "TILT L"
        case .headTiltRight: return sensor == .rearLiDAR ? "TILT R" : "TILT R"
        case .reach: return "REACH"
        case .armSpread: return "ARM SPAN"
        case .horizontal: return "LEFT / RIGHT"
        }
    }

    private func expressionColor(_ control: ExpressionControl) -> Color {
        switch control {
        case .smile: return .yellow
        case .frown: return .purple
        case .mouth: return .cyan
        case .leftBrow, .rightBrow: return .mint
        case .leftEye, .rightEye: return .orange
        case .headTiltLeft, .headTiltRight: return .pink
        case .reach, .armSpread, .horizontal: return .green
        }
    }

    private func expressionBadge(title: String, value: Float, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(title)
                    .font(.system(size: 12, weight: .bold, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.75))
                Spacer()
                Text("\(Int((value * 100).rounded()))%")
                    .font(.system(size: 12, weight: .bold, design: .monospaced))
                    .foregroundStyle(color)
            }
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.14))
                    Capsule().fill(color).frame(width: max(2, g.size.width * CGFloat(min(1, value))))
                }
            }
            .frame(height: 5)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 8))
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
            .padding(11)
        }
        .frame(maxHeight: verticalSizeClass == .compact ? 245 : 330)
        .background(.ultraThinMaterial)
        .background(Color(red: 0.04, green: 0.05, blue: 0.09).opacity(0.68))
        .clipShape(RoundedRectangle(cornerRadius: 18))
        .overlay(
            RoundedRectangle(cornerRadius: 18)
                .stroke(
                    LinearGradient(
                        colors: [.cyan.opacity(0.45), Color(red: 0.65, green: 0.35, blue: 1.0).opacity(0.4)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 0.9
                )
        )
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
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text("SOUND CHARACTER")
                    .font(.system(size: 12, weight: .black, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.6))
                Spacer()
            }

            HStack(spacing: 6) {
                ForEach(SynthVibe.allCases) { vibe in
                    let active = engine.selectedVibe == vibe
                    Button {
                        engine.applyVibe(vibe)
                    } label: {
                        Text(vibe.rawValue)
                            .font(.system(size: 10, weight: .black, design: .monospaced))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                            .foregroundStyle(active ? .black : .white)
                            .background(active ? Color.cyan : Color.white.opacity(0.09), in: Capsule())
                    }
                }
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

            if engine.mode == .dualHandTheremin {
                handChannelMixerSection
            } else if engine.mode == .theremin || engine.mode == .expression {
                synthVoiceMixerSection
            } else {
                primarySoundSelector
            }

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
        VStack(spacing: 5) {
            HStack(spacing: 6) {
                Toggle("", isOn: voice.enabled)
                    .labelsHidden()
                    .tint(.cyan)
                    .scaleEffect(0.86)
                Text(voice.wrappedValue.name)
                    .font(.system(size: 11, weight: .black, design: .monospaced))
                    .frame(width: 52, alignment: .leading)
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
                    compactSelectorLabel(title: "SOUND", value: voice.wrappedValue.engine.shortName, tint: .cyan)
                }
                SelectionListButton(
                    title: "Chord note",
                    selection: Binding(
                        get: { voice.wrappedValue.chordDegree },
                        set: { degree in engine.updateSynthVoice(id: voice.wrappedValue.id) { $0.chordDegree = degree } }
                    ),
                    options: Array(0..<5),
                    displayName: { ["ROOT", "3RD", "5TH", "7TH", "9TH"][$0] }
                ) {
                    compactSelectorLabel(
                        title: "NOTE",
                        value: ["ROOT", "3RD", "5TH", "7TH", "9TH"][max(0, min(4, voice.wrappedValue.chordDegree))],
                        tint: .mint
                    )
                }
                Spacer(minLength: 0)
            }

            HStack(spacing: 7) {
                Text("LEVEL")
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.55))
                Slider(value: voice.volume, in: 0...0.8)
                    .tint(.cyan)
                Button {
                    engine.previewSynthVoice(id: voice.wrappedValue.id)
                } label: {
                    Label("TEST", systemImage: "play.fill")
                        .font(.system(size: 11, weight: .black, design: .monospaced))
                        .foregroundStyle(.mint)
                }
                .buttonStyle(.plain)
                Toggle("ARP", isOn: voice.arpeggiatorEnabled)
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                    .tint(.mint)
                    .fixedSize()
                Toggle("MAGIC", isOn: voice.magicArpeggiatorEnabled)
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                    .tint(.purple)
                    .fixedSize()
            }

            if voice.wrappedValue.arpeggiatorEnabled {
                HStack(spacing: 6) {
                    SelectionListButton(
                        title: "Arpeggiator pattern",
                        selection: voice.arpeggiatorPattern,
                        options: ArpPattern.allCases,
                        displayName: \.rawValue
                    ) {
                        compactSelectorLabel(
                            title: "PATTERN",
                            value: voice.wrappedValue.arpeggiatorPattern.rawValue,
                            tint: .mint
                        )
                    }
                    Slider(value: voice.arpeggiatorBPM, in: 55...190)
                        .tint(.mint)
                    Text("\(Int(voice.wrappedValue.arpeggiatorBPM))")
                        .font(.system(size: 9, weight: .bold, design: .monospaced))
                        .foregroundStyle(.mint)
                }
            }

            if engine.mode == .expression {
                HStack(spacing: 6) {
                    SelectionListButton(
                        title: "Trigger",
                        selection: Binding(
                            get: { voice.wrappedValue.expressionGate },
                            set: { engine.setSynthVoiceGate(id: voice.wrappedValue.id, control: $0) }
                        ),
                        options: expressionControls(for: engine.sensorSource).map { Optional($0) } + [nil],
                        displayName: { $0?.rawValue ?? "No gate (free run)" }
                    ) {
                        compactSelectorLabel(
                            title: "TRIGGER",
                            value: voice.wrappedValue.expressionGate?.rawValue ?? "No gate",
                            tint: .mint
                        )
                    }
                    if voice.wrappedValue.expressionGate != nil {
                        Button(voice.wrappedValue.expressionGateWhenAbove ? "ABOVE" : "BELOW") {
                            voice.expressionGateWhenAbove.wrappedValue.toggle()
                        }
                        .font(.system(size: 11, weight: .black, design: .monospaced))
                        .foregroundStyle(.mint)
                        Slider(value: voice.expressionGateThreshold, in: 0...1)
                            .tint(.mint)
                        Text("\(Int(voice.wrappedValue.expressionGateThreshold * 100))")
                            .font(.system(size: 11, weight: .bold, design: .monospaced))
                            .foregroundStyle(.mint)
                    }
                }
            }
        }
        .padding(7)
        .background(Color.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 10))
    }

    private var synthVoiceMixerSection: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("SOUND VOICES · ENABLE EACH PART")
                .font(.system(size: 11, weight: .black, design: .monospaced))
                .foregroundStyle(.white.opacity(0.72))
            ForEach($engine.synthVoices) { $voice in
                synthVoiceRow($voice)
            }
        }
    }

    private var handChannelMixerSection: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("HAND SOUNDS · ENABLE EACH PART")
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
                Toggle("ARP", isOn: channel.arpeggiatorEnabled)
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                    .tint(.mint)
                    .fixedSize()
                Toggle("MAGIC", isOn: channel.magicArpeggiatorEnabled)
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                    .tint(.purple)
                    .fixedSize()
                Text("\(Int(channel.wrappedValue.volume * 100))%")
                    .font(.system(size: 9, weight: .bold, design: .monospaced))
                    .foregroundStyle(.cyan)
                    .frame(width: 30, alignment: .trailing)
            }
            if channel.wrappedValue.arpeggiatorEnabled {
                HStack(spacing: 7) {
                    SelectionListButton(
                        title: "Arpeggiator pattern",
                        selection: channel.arpeggiatorPattern,
                        options: ArpPattern.allCases,
                        displayName: \.rawValue
                    ) {
                        compactSelectorLabel(
                            title: "ARP PATTERN",
                            value: channel.wrappedValue.arpeggiatorPattern.rawValue,
                            tint: .mint
                        )
                    }
                    Slider(value: channel.arpeggiatorBPM, in: 55...190)
                        .tint(.mint)
                    Text("\(Int(channel.wrappedValue.arpeggiatorBPM))")
                        .font(.system(size: 11, weight: .bold, design: .monospaced))
                        .foregroundStyle(.mint)
                }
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

    private var magicArpeggiatorSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle("MAGIC ARPEGGIATOR", isOn: Binding(
                get: { engine.arpeggiator.enabled },
                set: { value in engine.updateArpeggiator { $0.enabled = value } }
            ))
                .font(.system(size: 9, weight: .black, design: .monospaced))
                .tint(.mint)
            if engine.arpeggiator.enabled {
                Toggle("VOICE INTERPLAY", isOn: Binding(
                    get: { engine.arpeggiator.interplayEnabled },
                    set: { value in engine.updateArpeggiator { $0.interplayEnabled = value } }
                ))
                    .font(.system(size: 9, weight: .bold, design: .monospaced))
                    .tint(.mint)
                Text("Enable MAGIC on each sound that should join. Interplay gives each enabled sound a different staggered pattern.")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.white.opacity(0.62))
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    SelectionListButton(
                        title: "Magic arp pattern",
                        selection: Binding(
                            get: { engine.arpeggiator.pattern },
                            set: { pattern in engine.updateArpeggiator { $0.pattern = pattern } }
                        ),
                        options: ArpPattern.allCases,
                        displayName: \.rawValue
                    ) {
                        compactSelectorLabel(title: "PATTERN", value: engine.arpeggiator.pattern.rawValue, tint: .mint)
                    }
                }
                HStack(spacing: 7) {
                    Text("NOTES")
                        .font(.system(size: 9, weight: .bold, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.58))
                    Slider(value: Binding(
                        get: { Double(engine.arpeggiator.noteCount) },
                        set: { value in
                            engine.updateArpeggiator { $0.noteCount = Int(value.rounded()) }
                        }
                    ), in: 1...8, step: 1)
                        .tint(.mint)
                    Text("\(engine.arpeggiator.noteCount)")
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .foregroundStyle(.mint)
                        .frame(width: 18, alignment: .trailing)
                    Text("BPM")
                        .font(.system(size: 9, weight: .bold, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.58))
                    Slider(value: Binding(
                        get: { Double(engine.arpeggiator.bpm) },
                        set: { value in
                            engine.updateArpeggiator { $0.bpm = Float(value) }
                        }
                    ), in: 55...190)
                        .tint(.mint)
                    Text("\(Int(engine.arpeggiator.bpm)) BPM")
                        .font(.system(size: 9, weight: .bold, design: .monospaced))
                        .foregroundStyle(.mint)
                        .lineLimit(1)
                }
            }
        }
        .padding(8)
        .background(Color.mint.opacity(0.055), in: RoundedRectangle(cornerRadius: 10))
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
                Text(String(format: "%.0f–%.0f cm", engine.thereminNearMeters * 100, engine.thereminFarMeters * 100))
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
                    Text("0 m · CAMERA")
                    Spacer()
                    Text("2 m · FAR")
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
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Circle()
                    .fill(engine.externalOutput.midiEnabled && engine.externalOutput.midiDestinationCount > 0 ? .mint : .orange)
                    .frame(width: 7, height: 7)
                Text(outputStatus)
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.8))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Spacer(minLength: 3)
                Button("TEST NOTE") { engine.externalOutput.sendTestNote() }
                    .font(.system(size: 11, weight: .black, design: .monospaced))
                    .tint(.mint)
            }

            Toggle("MIDI output to GarageBand / synth", isOn: $externalOutput.midiEnabled)
                .font(.system(size: 10, weight: .bold))
                .tint(.mint)
            HStack(spacing: 6) {
                Button("CONNECT") { btSheetMode = .central }
                Button("ADVERTISE") { btSheetMode = .peripheral }
                Button("REFRESH") { engine.externalOutput.refreshDestinations() }
                Spacer(minLength: 0)
                SelectionListButton(
                    title: "MIDI channel",
                    selection: $externalOutput.midiChannel,
                    options: Array(1...16),
                    displayName: { "CH \($0)" }
                ) {
                    compactSelectorLabel(title: "MIDI CH", value: "CH \(externalOutput.midiChannel)", tint: .cyan)
                }
            }
            .font(.system(size: 11, weight: .bold, design: .monospaced))
            .buttonStyle(.bordered)
            .tint(.cyan)

            HStack(spacing: 6) {
                Button {
                    showMappingMonitor = true
                } label: {
                    Label("MAPPINGS", systemImage: "slider.horizontal.3")
                        .frame(maxWidth: .infinity)
                }
                Button {
                    showConnectionWizard = true
                } label: {
                    Label("CONNECTION HELP", systemImage: "questionmark.circle")
                        .frame(maxWidth: .infinity)
                }
            }
            .font(.system(size: 11, weight: .bold, design: .monospaced))
            .buttonStyle(.bordered)

            DisclosureGroup("MIDI NOTE RANGE & SMOOTHING") {
                VStack(spacing: 5) {
                    noteRangeControl
                    Slider(value: $externalOutput.midiSmoothing, in: 0...0.95)
                        .tint(.mint)
                    Toggle("Descending notes", isOn: Binding(
                        get: { !engine.externalOutput.midiNotesAscending },
                        set: { engine.externalOutput.midiNotesAscending = !$0 }
                    ))
                    .font(.system(size: 9, weight: .medium))
                    .tint(.mint)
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

            Divider().background(Color.white.opacity(0.14))

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Toggle("ARPEGGIATOR + SWEEP FILTER", isOn: $engine.arpeggiator.enabled)
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .foregroundStyle(.mint)
                        .tint(.mint)
                }

                if engine.arpeggiator.enabled {
                    Text("Arpeggiator plays locally and sends each step as a MIDI note.")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.white.opacity(0.72))
                        .fixedSize(horizontal: false, vertical: true)
                    Toggle("VOICE INTERPLAY", isOn: $engine.arpeggiator.interplayEnabled)
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .tint(.mint)
                    if engine.arpeggiator.interplayEnabled {
                        Text("Enabled hand channels and synth voices use distinct, staggered chord patterns.")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(.white.opacity(0.65))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    HStack(spacing: 8) {
                        SelectionListButton(
                            title: "Arpeggiator pattern",
                            selection: $engine.arpeggiator.pattern,
                            options: ArpPattern.allCases,
                            displayName: \.rawValue
                        ) {
                            compactSelectorLabel(
                                title: "PATTERN",
                                value: engine.arpeggiator.pattern.rawValue,
                                tint: .mint
                            )
                        }

                        Spacer()

                        SelectionListButton(
                            title: "Arpeggiator sound",
                            selection: $engine.arpeggiator.engine,
                            options: SynthEngineType.allCases,
                            displayName: \.shortName
                        ) {
                            compactSelectorLabel(
                                title: "SOUND",
                                value: engine.arpeggiator.engine.shortName,
                                tint: .cyan
                            )
                        }
                    }

                    labeledSlider(
                        title: "ARP TEMPO",
                        value: $engine.arpeggiator.bpm,
                        range: 65...170,
                        display: "\(Int(engine.arpeggiator.bpm.rounded())) BPM"
                    )
                    labeledSlider(
                        title: "FILTER SWEEP RATE",
                        value: $engine.arpeggiator.filterSweepRateHz,
                        range: 0.05...1.80,
                        display: String(format: "%.2f Hz", engine.arpeggiator.filterSweepRateHz)
                    )
                    labeledSlider(
                        title: "FILTER RESONANCE",
                        value: $engine.arpeggiator.filterResonance,
                        range: 0.10...0.85,
                        display: "\(Int((engine.arpeggiator.filterResonance * 100).rounded()))%"
                    )
                }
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
                            Text(idx == 0 ? "★ \(v.label)" : v.label)
                                .font(.system(size: 11, weight: idx == 0 ? .bold : .medium))
                                .foregroundStyle(idx == 0 ? .cyan : .white.opacity(0.85))
                            Spacer()
                            Text(String(format: "%.1fm · %d%%", v.distanceMeters, Int(v.energy * 100)))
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
            Text("REAL-TIME MOTION FX RACK (10 PROCESSORS)")
                .font(.system(size: 9, weight: .bold, design: .monospaced))
                .foregroundStyle(.white.opacity(0.55))

            ForEach(AudioEffectID.allCases) { fxID in
                let binding = Binding<AudioEffectSlot>(
                    get: { engine.effects[fxID] },
                    set: { engine.effects[fxID] = $0 }
                )
                VStack(spacing: 4) {
                    HStack {
                        Toggle(fxID.rawValue, isOn: binding.enabled)
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(.white)
                            .tint(.cyan)
                    }
                    if binding.wrappedValue.enabled {
                        HStack(spacing: 8) {
                            Text("WET")
                                .font(.system(size: 9, design: .monospaced))
                                .foregroundStyle(.white.opacity(0.6))
                            Slider(value: binding.amount, in: 0...1)
                                .tint(.cyan)
                            Text("MOD")
                                .font(.system(size: 9, design: .monospaced))
                                .foregroundStyle(.orange.opacity(0.85))
                            Slider(value: binding.motionMod, in: 0...1)
                                .tint(.orange)
                        }
                    }
                }
                .padding(8)
                .background(Color.white.opacity(0.06))
                .clipShape(RoundedRectangle(cornerRadius: 10))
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

            Text("MIDI NOTES · CC · WI-FI OSC")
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

// MARK: - Studio Console (Presets · Looper · WAV Record · Calibration)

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
                    Text(engine.expressionState.detected ? "MOUTH \(Int(engine.expressionState.mouthOpenAmount * 100))% · SMILE \(Int(engine.expressionState.smileAmount * 100))%" : "NO FACE (USE FRONT)")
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

private struct MappingMonitorSheet: View {
    @ObservedObject var engine: SpatialSoundscapeEngine
    @ObservedObject var output: ExternalOutputBridge
    @State private var calibratingExpression: ExpressionControl?

    private struct Row: Identifiable {
        let id: String
        let source: String
        let soundTarget: String
        let midiTarget: MIDICCTarget
        let value: Double
        let readout: String
        let state: String
        let isAvailable: Bool
        let isHolding: Bool
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 8) {
                        Circle()
                            .fill(output.midiEnabled && output.midiDestinationCount > 0 && !engine.isMuted ? Color.green : Color.orange)
                            .frame(width: 8, height: 8)
                        Text(engine.isMuted
                             ? "OUTPUT PAUSED · STOP IS ON"
                             : (output.midiEnabled
                                ? (output.midiDestinationCount > 0 ? "MIDI READY · \(output.midiDestinationCount) OUTPUT(S)" : "MIDI ON · NO DESTINATION")
                                : "MIDI OFF · OPEN CONNECTIONS"))
                            .font(.system(size: 10, weight: .bold, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.75))
                        Spacer()
                        Text("\(engine.sensorSource.rawValue) · \(engine.mode.shortLabel)")
                            .font(.system(size: 10, weight: .black, design: .monospaced))
                            .foregroundStyle(.cyan)
                    }
                    .padding(10)
                    .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))

                    expressionOverview
                    tuningPanel

                    ForEach(rows) { row in
                        mappingRow(row)
                    }
                }
                .padding(16)
            }
            .background(Color(red: 0.025, green: 0.025, blue: 0.055))
            .navigationTitle("Live Mappings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .preferredColorScheme(.dark)
        .fullScreenCover(item: $calibratingExpression) { control in
            ExpressionCalibrationScreen(engine: engine, control: control) {
                calibratingExpression = nil
            }
        }
    }

    @Environment(\.dismiss) private var dismiss

    private var expressionControls: [ExpressionControl] {
        engine.sensorSource == .frontTrueDepth
            ? [.smile, .frown, .mouth, .leftBrow, .rightBrow, .leftEye, .rightEye, .headTiltLeft, .headTiltRight]
            : [.reach, .armSpread, .horizontal, .headTiltLeft, .headTiltRight]
    }

    private var expressionOverview: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("LIVE EXPRESSIONS", systemImage: engine.sensorSource == .frontTrueDepth ? "face.smiling" : "figure.arms.open")
                .font(.system(size: 11, weight: .black, design: .monospaced))
                .foregroundStyle(.cyan)
            Text("Tap an expression bar to open its full-screen calibration.")
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.white.opacity(0.7))
            VStack(spacing: 5) {
                ForEach(expressionControls) { control in
                    let value = normalized(engine.expressionState.value(for: control))
                    let color = expressionColor(for: control)
                    Button {
                        calibratingExpression = control
                    } label: {
                        VStack(spacing: 4) {
                            HStack {
                                Text(expressionName(for: control))
                                    .font(.system(size: 9, weight: .bold, design: .monospaced))
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.75)
                                Spacer()
                                Text("\(Int(value * 100))%")
                                    .font(.system(size: 9, weight: .bold, design: .monospaced))
                                    .monospacedDigit()
                            }
                            GeometryReader { geometry in
                                ZStack(alignment: .leading) {
                                    Capsule().fill(Color.white.opacity(0.12))
                                    Capsule()
                                        .fill(color)
                                        .frame(width: geometry.size.width * CGFloat(value))
                                }
                            }
                            .frame(height: 7)
                        }
                        .foregroundStyle(.white.opacity(0.88))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 7)
                        .background(Color.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 8))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Calibrate \(control.rawValue), current value \(Int(value * 100)) percent")
                }
            }
        }
        .padding(12)
        .background(Color.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 12))
    }

    private func expressionName(for control: ExpressionControl) -> String {
        switch control {
        case .headTiltLeft: return "TILT L"
        case .headTiltRight: return "TILT R"
        case .leftBrow: return "BROW L"
        case .rightBrow: return "BROW R"
        case .leftEye: return "EYE L"
        case .rightEye: return "EYE R"
        case .armSpread: return "ARMS"
        case .horizontal: return "POSITION"
        case .reach: return "REACH"
        default: return control.rawValue.uppercased()
        }
    }

    private func expressionColor(for control: ExpressionControl) -> Color {
        switch control {
        case .smile: return .yellow
        case .frown: return .purple
        case .mouth: return .cyan
        case .leftBrow, .rightBrow: return .mint
        case .leftEye, .rightEye: return .orange
        case .headTiltLeft, .headTiltRight: return .pink
        case .reach, .armSpread, .horizontal: return .green
        }
    }

    private var rows: [Row] {
        let hand = engine.handSnapshot.primaryHand
        let leftHand = engine.handSnapshot.hands.filter(\.detected).min { $0.screenPosition.x < $1.screenPosition.x }
        let rightHand = engine.handSnapshot.hands.filter(\.detected).max { $0.screenPosition.x < $1.screenPosition.x }
        let held = engine.handSnapshot.hands.contains(where: \.isOutOfRange)
        let handAvailable = engine.handSnapshot.handCount > 0 || held
        let face = engine.expressionState
        let motionAvailable = engine.isLiDARSupported && engine.sensorSource == .rearLiDAR
        let lidarDistanceActive = engine.lidarTracksDistance && motionAvailable
        let directedDistance = SoundscapeMappingBuilder.normalizedHandDistance(
            hand.distanceMeters,
            near: engine.thereminNearMeters,
            far: engine.thereminFarMeters,
            closerRaisesPitch: engine.closerRaisesPitch
        )

        return [
            Row(
                id: "distance", source: "Hand distance",
                soundTarget: "Pitch (fixed)",
                midiTarget: output.mapping.handDistanceCC,
                value: Double(directedDistance),
                readout: String(format: "%.2f m", hand.distanceMeters),
                state: held ? "HOLDING LAST" : (handAvailable ? "LIVE" : "WAITING FOR HAND"),
                isAvailable: handAvailable, isHolding: held
            ),
            Row(
                id: "height", source: "Hand height",
                soundTarget: "Level (fixed)",
                midiTarget: output.mapping.handHeightCC,
                value: normalized(hand.heightNormalized),
                readout: "\(Int(normalized(hand.heightNormalized) * 100))%",
                state: held ? "HOLDING LAST" : (handAvailable ? "LIVE" : "WAITING FOR HAND"),
                isAvailable: handAvailable, isHolding: held
            ),
            Row(
                id: "hand-left", source: "Screen-left hand",
                soundTarget: "—",
                midiTarget: output.mapping.leftHandCC,
                value: normalized(leftHand?.heightNormalized ?? 0),
                readout: "\(Int(normalized(leftHand?.heightNormalized ?? 0) * 100))%",
                state: leftHand == nil ? "WAITING FOR HAND" : "LIVE",
                isAvailable: leftHand != nil, isHolding: false
            ),
            Row(
                id: "hand-right", source: "Screen-right hand",
                soundTarget: "—",
                midiTarget: output.mapping.rightHandCC,
                value: normalized(rightHand?.heightNormalized ?? 0),
                readout: "\(Int(normalized(rightHand?.heightNormalized ?? 0) * 100))%",
                state: rightHand == nil ? "WAITING FOR HAND" : "LIVE",
                isAvailable: rightHand != nil, isHolding: false
            ),
            Row(
                id: "fingers", source: "Fingers raised",
                soundTarget: engine.gestureMapping.fingerCountTarget.rawValue,
                midiTarget: output.mapping.fingersCC,
                value: normalized(Float(hand.fingerCount) / 5),
                readout: "\(hand.fingerCount) / 5",
                state: held ? "HOLDING LAST" : (handAvailable ? "LIVE" : "WAITING FOR HAND"),
                isAvailable: handAvailable, isHolding: held
            ),
            Row(
                id: "size", source: "Hand size",
                soundTarget: engine.gestureMapping.handSizeTarget.rawValue,
                midiTarget: output.mapping.handSizeCC,
                value: normalized(hand.handSize),
                readout: "\(Int(normalized(hand.handSize) * 100))%",
                state: held ? "HOLDING LAST" : (handAvailable ? "LIVE" : "WAITING FOR HAND"),
                isAvailable: handAvailable, isHolding: held
            ),
            Row(
                id: "spread", source: "Hands apart",
                soundTarget: "Expression (subtle)",
                midiTarget: output.mapping.twoHandSpreadCC,
                value: normalized(engine.handSnapshot.twoHandSpread),
                readout: "\(Int(normalized(engine.handSnapshot.twoHandSpread) * 100))%",
                state: engine.handSnapshot.handCount > 1 ? "LIVE" : "NEED TWO HANDS",
                isAvailable: engine.handSnapshot.handCount > 1, isHolding: false
            ),
            Row(
                id: "mouth", source: "Mouth open",
                soundTarget: engine.gestureMapping.mouthOpenTarget.rawValue,
                midiTarget: output.mapping.mouthOpenCC,
                value: normalized(face.mouthOpenAmount),
                readout: "\(Int(normalized(face.mouthOpenAmount) * 100))%",
                state: face.detected ? "LIVE" : "WAITING FOR FACE",
                isAvailable: face.detected, isHolding: false
            ),
            Row(
                id: "frown", source: "Frown",
                soundTarget: engine.gestureMapping.frownTarget.rawValue,
                midiTarget: output.mapping.frownCC,
                value: normalized(face.frownAmount),
                readout: "\(Int(normalized(face.frownAmount) * 100))%",
                state: face.detected ? "LIVE" : "WAITING FOR FACE",
                isAvailable: face.detected, isHolding: false
            ),
            Row(
                id: "smile", source: "Smile",
                soundTarget: engine.gestureMapping.smileTarget.rawValue,
                midiTarget: output.mapping.smileCC,
                value: normalized(face.smileAmount),
                readout: "\(Int(normalized(face.smileAmount) * 100))%",
                state: face.detected ? "LIVE" : "WAITING FOR FACE",
                isAvailable: face.detected, isHolding: false
            ),
            Row(
                id: "brow-left", source: "Left eyebrow",
                soundTarget: engine.gestureMapping.browRaiseTarget.rawValue,
                midiTarget: output.mapping.leftBrowCC,
                value: normalized(face.leftBrowRaise),
                readout: "\(Int(normalized(face.leftBrowRaise) * 100))%",
                state: face.detected ? "LIVE" : "WAITING FOR FACE",
                isAvailable: face.detected, isHolding: false
            ),
            Row(
                id: "brow-right", source: "Right eyebrow",
                soundTarget: engine.gestureMapping.browRaiseTarget.rawValue,
                midiTarget: output.mapping.rightBrowCC,
                value: normalized(face.rightBrowRaise),
                readout: "\(Int(normalized(face.rightBrowRaise) * 100))%",
                state: face.detected ? "LIVE" : "WAITING FOR FACE",
                isAvailable: face.detected, isHolding: false
            ),
            Row(
                id: "tilt", source: "Head tilt",
                soundTarget: engine.gestureMapping.headTiltTarget.rawValue,
                midiTarget: output.mapping.headTiltCC,
                value: normalized(0.5 + 0.5 * face.headTilt),
                readout: face.headTilt < -0.03
                    ? "LEFT \(Int(abs(face.headTilt) * 100))%"
                    : (face.headTilt > 0.03 ? "RIGHT \(Int(face.headTilt * 100))%" : "CENTER"),
                state: face.detected ? "LIVE" : "WAITING FOR FACE",
                isAvailable: face.detected, isHolding: false
            ),
            Row(
                id: "eye-left", source: "Left eye",
                soundTarget: engine.gestureMapping.eyeOpennessTarget.rawValue,
                midiTarget: output.mapping.leftEyeCC,
                value: normalized(face.leftEyeOpenness),
                readout: "\(Int(normalized(face.leftEyeOpenness) * 100))%",
                state: face.eyesTracked ? "LIVE" : "EYE TRACKING UNAVAILABLE",
                isAvailable: face.eyesTracked, isHolding: false
            ),
            Row(
                id: "reach", source: "Reach height",
                soundTarget: engine.gestureMapping.reachTarget.rawValue,
                midiTarget: output.mapping.reachCC,
                value: normalized(face.reachHeight),
                readout: "\(Int(normalized(face.reachHeight) * 100))%",
                state: face.bodyTracked ? "LIVE" : "WAITING FOR BODY",
                isAvailable: face.bodyTracked, isHolding: false
            ),
            Row(
                id: "arm-spread", source: "Arms apart",
                soundTarget: engine.gestureMapping.armSpreadTarget.rawValue,
                midiTarget: output.mapping.armSpreadCC,
                value: normalized(face.armSpread),
                readout: "\(Int(normalized(face.armSpread) * 100))%",
                state: face.bodyTracked ? "LIVE" : "WAITING FOR BODY",
                isAvailable: face.bodyTracked, isHolding: false
            ),
            Row(
                id: "horizontal", source: "Position left / right",
                soundTarget: engine.gestureMapping.horizontalTarget.rawValue,
                midiTarget: output.mapping.horizontalCC,
                value: normalized(0.5 + 0.5 * face.horizontalPos),
                readout: "\(Int(normalized(0.5 + 0.5 * face.horizontalPos) * 100))%",
                state: face.bodyTracked ? "LIVE" : "WAITING FOR BODY",
                isAvailable: face.bodyTracked, isHolding: false
            ),
            Row(
                id: "eye-right", source: "Right eye",
                soundTarget: engine.gestureMapping.eyeOpennessTarget.rawValue,
                midiTarget: output.mapping.rightEyeCC,
                value: normalized(face.rightEyeOpenness),
                readout: "\(Int(normalized(face.rightEyeOpenness) * 100))%",
                state: face.eyesTracked ? "LIVE" : "EYE TRACKING UNAVAILABLE",
                isAvailable: face.eyesTracked, isHolding: false
            ),
            Row(
                id: "lidar", source: lidarDistanceActive ? "LiDAR distance" : "LiDAR motion",
                soundTarget: "Motion / notes",
                midiTarget: output.mapping.lidarMotionCC,
                value: normalized(lidarDistanceActive
                    ? max(0, min(1, 1.0 - (engine.motionSnapshot.proximityMeters - 0.25) / 3.55))
                    : engine.motionSnapshot.motionMagnitude),
                readout: lidarDistanceActive
                    ? String(format: "%.2f m", engine.motionSnapshot.proximityMeters)
                    : "\(Int(normalized(engine.motionSnapshot.motionMagnitude) * 100))%",
                state: motionAvailable ? "LIVE" : "SELECT REAR LiDAR",
                isAvailable: motionAvailable, isHolding: false
            )
        ]
    }

    private var tuningPanel: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle("LiDAR follows distance (off = movement)", isOn: $engine.lidarTracksDistance)
                .font(.system(size: 10, weight: .semibold))
                .tint(.cyan)
                .disabled(!engine.isLiDARSupported || engine.sensorSource != .rearLiDAR)
            HStack {
                Text("MIDI CHANNEL")
                    .font(.system(size: 9, weight: .bold, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.65))
                Spacer()
                SelectionListButton(
                    title: "MIDI channel",
                    selection: $output.midiChannel,
                    options: Array(1...16),
                    displayName: { "CH \($0)" }
                ) {
                    compactSelectorLabel(title: "CHANNEL", value: "CH \(output.midiChannel)", tint: .cyan)
                }
            }
            noteRangeSlider(title: "LOW NOTE", value: $output.midiNoteLow, range: 0...max(0, output.midiNoteHigh - 1))
            noteRangeSlider(title: "HIGH NOTE", value: $output.midiNoteHigh, range: min(output.midiNoteLow + 1, 127)...127)
            Toggle("Descending MIDI note ranges", isOn: Binding(
                get: { !output.midiNotesAscending },
                set: { output.midiNotesAscending = !$0 }
            ))
            .font(.system(size: 10, weight: .semibold))
            .tint(.cyan)

            tuningSlider(title: "MIDI SMOOTHING", value: $output.midiSmoothing, range: 0.0...0.95)
            tuningSlider(title: "LiDAR SENSITIVITY", value: $engine.tinyMovementBoost, range: 0.5...5.0)
            tuningSlider(title: "MOTION SMOOTHING", value: $engine.motionSmoothing, range: 0.45...0.97)
            tuningSlider(title: "HAND / FACE SMOOTHING", value: $engine.trackingSmoothing, range: 0.2...0.9)
        }
        .padding(11)
        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
    }

    private func noteRangeSlider(title: String, value: Binding<Int>, range: ClosedRange<Int>) -> some View {
        HStack(spacing: 8) {
            Text(title)
                .font(.system(size: 11, weight: .bold, design: .monospaced))
                .foregroundStyle(.white.opacity(0.65))
                .frame(width: 64, alignment: .leading)
            Slider(value: Binding(
                get: { Double(value.wrappedValue) },
                set: { value.wrappedValue = Int($0.rounded()) }
            ), in: Double(range.lowerBound)...Double(range.upperBound))
            .tint(.cyan)
            Text("\(value.wrappedValue)")
                .font(.system(size: 9, weight: .bold, design: .monospaced))
                .foregroundStyle(.cyan)
                .frame(width: 24, alignment: .trailing)
        }
    }

    private func tuningSlider(title: String, value: Binding<Float>, range: ClosedRange<Float>) -> some View {
        HStack(spacing: 8) {
            Text(title)
                .font(.system(size: 11, weight: .bold, design: .monospaced))
                .foregroundStyle(.white.opacity(0.65))
                .frame(width: 126, alignment: .leading)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Slider(value: value, in: range)
                .tint(.green)
            Text("\(Int(value.wrappedValue * 100))%")
                .font(.system(size: 11, weight: .bold, design: .monospaced))
                .foregroundStyle(.green)
                .frame(width: 27, alignment: .trailing)
        }
    }

    private func mappingRow(_ row: Row) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(row.source)
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(.white)
                Spacer(minLength: 4)
                Text(row.readout)
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundStyle(row.isAvailable ? .green : .white.opacity(0.55))
            }
            HStack(spacing: 6) {
                if let target = soundBinding(for: row.id) {
                    SelectionListButton(
                        title: "\(row.source) sound mapping",
                        selection: target,
                        options: GestureEffectTarget.allCases,
                        displayName: \.rawValue
                    ) {
                        Text("SOUND · \(row.soundTarget)")
                            .font(.system(size: 12, weight: .semibold, design: .monospaced))
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                            .foregroundStyle(.cyan)
                            .frame(minHeight: 44, alignment: .leading)
                    }
                } else {
                    Text("SOUND · \(row.soundTarget)")
                        .font(.system(size: 12, weight: .medium, design: .monospaced))
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                        .foregroundStyle(.white.opacity(0.62))
                }
                Spacer(minLength: 4)
                SelectionListButton(
                    title: "\(row.source) MIDI mapping",
                    selection: midiBinding(for: row.id),
                    options: MIDICCTarget.allCases,
                    displayName: \.label
                ) {
                    Text("MIDI · \(row.midiTarget.label)")
                        .font(.system(size: 12, weight: .bold, design: .monospaced))
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                        .foregroundStyle(.green)
                        .frame(minHeight: 44, alignment: .leading)
                }
            }

            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.10))
                    Capsule()
                        .fill(row.isHolding ? Color.orange : Color.green)
                        .frame(width: geometry.size.width * CGFloat(row.isAvailable ? row.value : 0))
                }
            }
            .frame(height: 8)
            .accessibilityLabel("Live value for \(row.source): \(row.readout)")

            Text(row.state)
                .font(.system(size: 11, weight: .bold, design: .monospaced))
                .foregroundStyle(row.isHolding ? .orange : (row.isAvailable ? .green : .white.opacity(0.45)))
        }
        .padding(11)
        .background(Color.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 10))
    }

    private func soundBinding(for id: String) -> Binding<GestureEffectTarget>? {
        switch id {
        case "distance", "height": return nil
        case "spread": return Binding(get: { engine.gestureMapping.twoHandSpreadTarget }, set: { engine.setSupplementalGestureTarget($0, for: id) })
        case "fingers": return Binding(get: { engine.gestureMapping.fingerCountTarget }, set: { engine.setSupplementalGestureTarget($0, for: id) })
        case "size": return Binding(get: { engine.gestureMapping.handSizeTarget }, set: { engine.setSupplementalGestureTarget($0, for: id) })
        case "mouth": return expressionSoundBinding(for: .mouth)
        case "smile": return expressionSoundBinding(for: .smile)
        case "frown": return expressionSoundBinding(for: .frown)
        case "brow-left", "brow-right": return expressionSoundBinding(for: id == "brow-left" ? .leftBrow : .rightBrow)
        case "tilt": return expressionSoundBinding(for: .headTiltRight)
        case "eye-left", "eye-right": return expressionSoundBinding(for: id == "eye-left" ? .leftEye : .rightEye)
        case "reach": return expressionSoundBinding(for: .reach)
        case "arm-spread": return expressionSoundBinding(for: .armSpread)
        case "horizontal": return expressionSoundBinding(for: .horizontal)
        default: return nil
        }
    }

    private func expressionSoundBinding(for control: ExpressionControl) -> Binding<GestureEffectTarget> {
        let currentValue: () -> GestureEffectTarget = {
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
        return Binding(get: currentValue, set: { engine.setGestureTarget($0, for: control) })
    }

    private func midiBinding(for id: String) -> Binding<MIDICCTarget> {
        switch id {
        case "distance": return Binding(get: { output.mapping.handDistanceCC }, set: { setMIDITarget($0, for: id) })
        case "height": return Binding(get: { output.mapping.handHeightCC }, set: { setMIDITarget($0, for: id) })
        case "hand-left": return Binding(get: { output.mapping.leftHandCC }, set: { setMIDITarget($0, for: id) })
        case "hand-right": return Binding(get: { output.mapping.rightHandCC }, set: { setMIDITarget($0, for: id) })
        case "fingers": return Binding(get: { output.mapping.fingersCC }, set: { setMIDITarget($0, for: id) })
        case "size": return Binding(get: { output.mapping.handSizeCC }, set: { setMIDITarget($0, for: id) })
        case "spread": return Binding(get: { output.mapping.twoHandSpreadCC }, set: { setMIDITarget($0, for: id) })
        case "mouth": return Binding(get: { output.mapping.mouthOpenCC }, set: { setMIDITarget($0, for: id) })
        case "smile": return Binding(get: { output.mapping.smileCC }, set: { setMIDITarget($0, for: id) })
        case "frown": return Binding(get: { output.mapping.frownCC }, set: { setMIDITarget($0, for: id) })
        case "brow-left": return Binding(get: { output.mapping.leftBrowCC }, set: { setMIDITarget($0, for: id) })
        case "brow-right": return Binding(get: { output.mapping.rightBrowCC }, set: { setMIDITarget($0, for: id) })
        case "tilt": return Binding(get: { output.mapping.headTiltCC }, set: { setMIDITarget($0, for: id) })
        case "eye-left": return Binding(get: { output.mapping.leftEyeCC }, set: { setMIDITarget($0, for: id) })
        case "eye-right": return Binding(get: { output.mapping.rightEyeCC }, set: { setMIDITarget($0, for: id) })
        case "reach": return Binding(get: { output.mapping.reachCC }, set: { setMIDITarget($0, for: id) })
        case "arm-spread": return Binding(get: { output.mapping.armSpreadCC }, set: { setMIDITarget($0, for: id) })
        case "horizontal": return Binding(get: { output.mapping.horizontalCC }, set: { setMIDITarget($0, for: id) })
        default: return Binding(get: { output.mapping.lidarMotionCC }, set: { setMIDITarget($0, for: id) })
        }
    }

    private func setMIDITarget(_ target: MIDICCTarget, for id: String) {
        var mapping = output.mapping
        switch id {
        case "distance": mapping.handDistanceCC = target
        case "height": mapping.handHeightCC = target
        case "hand-left": mapping.leftHandCC = target
        case "hand-right": mapping.rightHandCC = target
        case "fingers": mapping.fingersCC = target
        case "size": mapping.handSizeCC = target
        case "spread": mapping.twoHandSpreadCC = target
        case "mouth": mapping.mouthOpenCC = target
        case "smile": mapping.smileCC = target
        case "frown": mapping.frownCC = target
        case "brow-left": mapping.leftBrowCC = target
        case "brow-right": mapping.rightBrowCC = target
        case "tilt": mapping.headTiltCC = target
        case "eye-left": mapping.leftEyeCC = target
        case "eye-right": mapping.rightEyeCC = target
        case "reach": mapping.reachCC = target
        case "arm-spread": mapping.armSpreadCC = target
        case "horizontal": mapping.horizontalCC = target
        default: mapping.lidarMotionCC = target
        }
        output.mapping = mapping
    }

    private func normalized(_ value: Float) -> Double {
        Double(min(1, max(0, value)))
    }
}

private struct ExpressionCalibrationScreen: View {
    @ObservedObject var engine: SpatialSoundscapeEngine
    @ObservedObject private var output: ExternalOutputBridge
    let control: ExpressionControl
    let onClose: () -> Void

    init(engine: SpatialSoundscapeEngine, control: ExpressionControl, onClose: @escaping () -> Void) {
        self.engine = engine
        _output = ObservedObject(wrappedValue: engine.externalOutput)
        self.control = control
        self.onClose = onClose
    }

    private var currentValue: Float {
        max(0, min(1, engine.expressionState.value(for: control)))
    }

    private var rawCurrentValue: Float? {
        engine.currentRawExpressionValue(for: control).map { max(0, min(1, $0)) }
    }

    private var inputAvailable: Bool {
        let state = engine.expressionState
        guard state.detected else { return false }
        switch control {
        case .smile, .frown, .mouth, .leftBrow, .rightBrow:
            return state.faceTracked
        case .leftEye, .rightEye:
            return state.faceTracked && state.eyesTracked
        case .headTiltLeft, .headTiltRight:
            return state.faceTracked || state.bodyTracked
        case .reach, .armSpread, .horizontal:
            return state.bodyTracked
        }
    }

    private var range: ExpressionCalibrationRange {
        engine.faceCalibration.ranges[control] ?? control.defaultRange
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("CALIBRATE EXPRESSION")
                            .font(.system(size: 12, weight: .black, design: .monospaced))
                            .foregroundStyle(.cyan)
                        Text(control.rawValue)
                            .font(.system(size: 18, weight: .bold))
                            .foregroundStyle(.white)
                        Text(instructions)
                            .font(.system(size: 12, weight: .regular))
                            .foregroundStyle(.white.opacity(0.7))
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("LIVE VALUE")
                                .font(.system(size: 12, weight: .black, design: .monospaced))
                                .foregroundStyle(.white.opacity(0.62))
                            Spacer()
                            Text("\(Int(currentValue * 100))%")
                                .font(.system(size: 24, weight: .bold, design: .rounded))
                                .monospacedDigit()
                                .foregroundStyle(inputAvailable ? .mint : .orange)
                        }
                        GeometryReader { geometry in
                            ZStack(alignment: .leading) {
                                Capsule().fill(Color.white.opacity(0.13))
                                Capsule()
                                    .fill(inputAvailable ? Color.mint : Color.orange)
                                    .frame(width: geometry.size.width * CGFloat(currentValue))
                            }
                        }
                        .frame(height: 14)
                        Label(
                            inputAvailable ? "Tracking live" : "Move into camera view to calibrate",
                            systemImage: inputAvailable ? "checkmark.circle.fill" : "exclamationmark.circle.fill"
                        )
                        .font(.system(size: 12, weight: .bold, design: .monospaced))
                        .foregroundStyle(inputAvailable ? .mint : .orange)
                        Text(rawCurrentValue.map { String(format: "SENSOR %.2f", $0) } ?? "SENSOR --")
                            .font(.system(size: 12, weight: .bold, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.65))
                    }
                    .padding(14)
                    .background(Color.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 12))

                    VStack(alignment: .leading, spacing: 10) {
                        Text("SET SENSOR MIN / MAX")
                            .font(.system(size: 12, weight: .black, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.75))
                        Text("Drag either handle. The white marker follows the live sensor value.")
                            .font(.system(size: 12, weight: .regular))
                            .foregroundStyle(.white.opacity(0.68))
                        expressionRangeBar
                        HStack(spacing: 8) {
                            Button("MIN = LIVE") {
                                if let rawCurrentValue {
                                    setRangeEndpoint(rawCurrentValue, isMinimum: true)
                                }
                            }
                            .buttonStyle(.bordered)
                            .tint(.cyan)
                            .disabled(!inputAvailable || rawCurrentValue == nil)
                            .frame(maxWidth: .infinity)
                            Button("MAX = LIVE") {
                                if let rawCurrentValue {
                                    setRangeEndpoint(rawCurrentValue, isMinimum: false)
                                }
                            }
                            .buttonStyle(.bordered)
                            .tint(.mint)
                            .disabled(!inputAvailable || rawCurrentValue == nil)
                            .frame(maxWidth: .infinity)
                        }
                        HStack {
                            Text("MIN \(Int(min(range.neutral, range.active) * 100))%")
                            Spacer()
                            Text("MAX \(Int(max(range.neutral, range.active) * 100))%")
                        }
                        .font(.system(size: 12, weight: .bold, design: .monospaced))
                        .foregroundStyle(.mint)
                        Button("Use Default Range") {
                            var calibration = engine.faceCalibration
                            calibration.ranges.removeValue(forKey: control)
                            engine.faceCalibration = calibration
                        }
                        .font(.system(size: 13, weight: .bold))
                        .tint(.white.opacity(0.8))
                    }
                    .padding(14)
                    .background(Color.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 12))

                    VStack(alignment: .leading, spacing: 10) {
                        Text("SOUND ROUTE")
                            .font(.system(size: 12, weight: .black, design: .monospaced))
                            .foregroundStyle(.cyan)
                        SelectionListButton(
                            title: "Sound destination",
                            selection: soundTarget,
                            options: GestureEffectTarget.allCases,
                            displayName: \.rawValue
                        ) {
                            routeButton(title: "SOUND", value: soundTarget.wrappedValue.rawValue, tint: .cyan)
                        }
                        SelectionListButton(
                            title: "Affected sounds",
                            selection: Binding(
                                get: { soundDestination },
                                set: { engine.setGestureSoundDestination($0, for: control) }
                            ),
                            options: SoundDestination.allCases,
                            displayName: \.rawValue
                        ) {
                            routeButton(title: "AFFECTS", value: soundDestination.rawValue, tint: .mint)
                        }
                        Text("Choose one sound or all. Effects such as Echo and Reverb remain shared.")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(.white.opacity(0.65))
                            .fixedSize(horizontal: false, vertical: true)
                        SelectionListButton(
                            title: "MIDI mapping",
                            selection: midiTarget,
                            options: MIDICCTarget.allCases,
                            displayName: \.label
                        ) {
                            routeButton(title: "MIDI", value: midiTarget.wrappedValue.label, tint: .mint)
                        }
                    }
                    .padding(14)
                    .background(Color.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 12))

                    if !engine.calibrationFeedback.isEmpty {
                        Text(engine.calibrationFeedback)
                            .font(.system(size: 10, weight: .medium, design: .monospaced))
                            .foregroundStyle(.mint)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(16)
            }
            .background(Color(red: 0.025, green: 0.025, blue: 0.055))
            .navigationTitle("Expression Setup")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done", action: onClose)
                        .font(.system(size: 15, weight: .bold))
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    private var instructions: String {
        switch control {
        case .smile: return "Set MIN with a relaxed face, then set MAX with a comfortable smile."
        case .frown: return "Set MIN with a relaxed face, then set MAX with a clear frown."
        case .mouth: return "Set MIN with your mouth closed, then set MAX with it open."
        case .leftBrow: return "Set MIN with your left brow relaxed, then set MAX with it raised."
        case .rightBrow: return "Set MIN with your right brow relaxed, then set MAX with it raised."
        case .leftEye: return "Open your left eye and set MAX; close or squint and set MIN."
        case .rightEye: return "Open your right eye and set MAX; close or squint and set MIN."
        case .headTiltLeft: return "Face forward and set MIN, then tilt left and set MAX."
        case .headTiltRight: return "Face forward and set MIN, then tilt right and set MAX."
        case .reach: return "Hold your arms low and set MIN, then reach overhead and set MAX."
        case .armSpread: return "Hold your arms close and set MIN, then spread them and set MAX."
        case .horizontal: return "Stand at the left edge and set MIN, then move right and set MAX."
        }
    }

    private var soundTarget: Binding<GestureEffectTarget> {
        switch control {
        case .smile: return Binding(get: { engine.gestureMapping.smileTarget }, set: { engine.setGestureTarget($0, for: control) })
        case .frown: return Binding(get: { engine.gestureMapping.frownTarget }, set: { engine.setGestureTarget($0, for: control) })
        case .mouth: return Binding(get: { engine.gestureMapping.mouthOpenTarget }, set: { engine.setGestureTarget($0, for: control) })
        case .leftBrow, .rightBrow: return Binding(get: { engine.gestureMapping.browRaiseTarget }, set: { engine.setGestureTarget($0, for: control) })
        case .leftEye, .rightEye: return Binding(get: { engine.gestureMapping.eyeOpennessTarget }, set: { engine.setGestureTarget($0, for: control) })
        case .headTiltLeft, .headTiltRight: return Binding(get: { engine.gestureMapping.headTiltTarget }, set: { engine.setGestureTarget($0, for: control) })
        case .reach: return Binding(get: { engine.gestureMapping.reachTarget }, set: { engine.setGestureTarget($0, for: control) })
        case .armSpread: return Binding(get: { engine.gestureMapping.armSpreadTarget }, set: { engine.setGestureTarget($0, for: control) })
        case .horizontal: return Binding(get: { engine.gestureMapping.horizontalTarget }, set: { engine.setGestureTarget($0, for: control) })
        }
    }

    private var soundDestination: SoundDestination {
        engine.gestureMapping.soundDestination(for: control)
    }

    private var midiTarget: Binding<MIDICCTarget> {
        switch control {
        case .smile: return Binding(get: { output.mapping.smileCC }, set: { output.mapping.smileCC = $0 })
        case .frown: return Binding(get: { output.mapping.frownCC }, set: { output.mapping.frownCC = $0 })
        case .mouth: return Binding(get: { output.mapping.mouthOpenCC }, set: { output.mapping.mouthOpenCC = $0 })
        case .leftBrow: return Binding(get: { output.mapping.leftBrowCC }, set: { output.mapping.leftBrowCC = $0 })
        case .rightBrow: return Binding(get: { output.mapping.rightBrowCC }, set: { output.mapping.rightBrowCC = $0 })
        case .leftEye: return Binding(get: { output.mapping.leftEyeCC }, set: { output.mapping.leftEyeCC = $0 })
        case .rightEye: return Binding(get: { output.mapping.rightEyeCC }, set: { output.mapping.rightEyeCC = $0 })
        case .headTiltLeft, .headTiltRight: return Binding(get: { output.mapping.headTiltCC }, set: { output.mapping.headTiltCC = $0 })
        case .reach: return Binding(get: { output.mapping.reachCC }, set: { output.mapping.reachCC = $0 })
        case .armSpread: return Binding(get: { output.mapping.armSpreadCC }, set: { output.mapping.armSpreadCC = $0 })
        case .horizontal: return Binding(get: { output.mapping.horizontalCC }, set: { output.mapping.horizontalCC = $0 })
        }
    }

    private func routeButton(title: String, value: String, tint: Color) -> some View {
        HStack {
            Text(title)
                .font(.system(size: 11, weight: .black, design: .monospaced))
                .foregroundStyle(.white.opacity(0.6))
            Spacer()
            Text(value)
                .font(.system(size: 13, weight: .bold, design: .monospaced))
                .foregroundStyle(tint)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
            Image(systemName: "chevron.down")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(tint)
        }
        .frame(minHeight: 44)
        .contentShape(Rectangle())
        .padding(11)
        .background(tint.opacity(0.07), in: RoundedRectangle(cornerRadius: 9))
    }

    private var expressionRangeBar: some View {
        GeometryReader { geometry in
            let width = max(geometry.size.width, 1)
            let inset: CGFloat = 15
            let usableWidth = max(1, width - inset * 2)
            let minimum = min(range.neutral, range.active)
            let maximum = max(range.neutral, range.active)
            let xPosition: (Float) -> CGFloat = { inset + CGFloat($0) * usableWidth }
            ZStack {
                Capsule()
                    .fill(Color.white.opacity(0.14))
                    .frame(width: usableWidth, height: 8)
                    .position(x: width / 2, y: 22)
                Capsule()
                    .fill(LinearGradient(colors: [.cyan, .mint], startPoint: .leading, endPoint: .trailing))
                    .frame(width: max(2, CGFloat(maximum - minimum) * usableWidth), height: 8)
                    .position(x: xPosition((minimum + maximum) / 2), y: 22)
                if let rawCurrentValue {
                    RoundedRectangle(cornerRadius: 1)
                        .fill(.white)
                        .frame(width: 3, height: 38)
                        .position(x: xPosition(rawCurrentValue), y: 22)
                    Circle()
                        .fill(.white)
                        .frame(width: 9, height: 9)
                        .position(x: xPosition(rawCurrentValue), y: 3)
                }
                rangeHandle(title: "MIN", color: .cyan)
                    .position(x: xPosition(minimum), y: 22)
                    .highPriorityGesture(
                        DragGesture(minimumDistance: 0, coordinateSpace: .named("expressionRangeBar"))
                            .onChanged { value in
                                setRangeEndpoint(Float((value.location.x - inset) / usableWidth), isMinimum: true)
                            }
                    )
                rangeHandle(title: "MAX", color: .mint)
                    .position(x: xPosition(maximum), y: 22)
                    .highPriorityGesture(
                        DragGesture(minimumDistance: 0, coordinateSpace: .named("expressionRangeBar"))
                            .onChanged { value in
                                setRangeEndpoint(Float((value.location.x - inset) / usableWidth), isMinimum: false)
                            }
                    )
            }
            .coordinateSpace(name: "expressionRangeBar")
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(height: 44)
        .accessibilityLabel("Draggable minimum and maximum sensor range")
    }

    private func rangeHandle(title: String, color: Color) -> some View {
        Circle()
            .fill(color)
            .frame(width: 30, height: 30)
            .overlay {
                Text(title)
                    .font(.system(size: 10, weight: .black, design: .monospaced))
                    .foregroundStyle(.black)
            }
            .contentShape(Circle())
            .accessibilityLabel("\(title) sensor value")
    }

    private func setRangeEndpoint(_ value: Float, isMinimum: Bool) {
        let currentMinimum = min(range.neutral, range.active)
        let currentMaximum = max(range.neutral, range.active)
        let adjusted = max(0, min(1, value))
        let updatedRange: ExpressionCalibrationRange

        if isMinimum {
            let minimum = min(adjusted, max(0, currentMaximum - 0.04))
            updatedRange = ExpressionCalibrationRange(neutral: minimum, active: currentMaximum)
        } else {
            let maximum = max(adjusted, min(1, currentMinimum + 0.04))
            updatedRange = ExpressionCalibrationRange(neutral: currentMinimum, active: maximum)
        }

        var calibration = engine.faceCalibration
        calibration.ranges[control] = updatedRange
        engine.faceCalibration = calibration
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

    func updateUIView(_ uiView: ARSCNView, context: Context) {}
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
