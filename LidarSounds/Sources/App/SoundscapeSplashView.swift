import SwiftUI

struct SoundscapeSplashView: View {
    let onFinished: () -> Void

    @State private var startDate = Date()
    @State private var didFinish = false

    private let totalDuration: TimeInterval = 3.35
    private let pointCount = 180

    var body: some View {
        TimelineView(.animation) { context in
            let elapsed = max(0, context.date.timeIntervalSince(startDate))
            let morphProgress = smoothStep(edge0: 0.95, edge1: 2.15, x: elapsed)
            let titleAlpha = smoothStep(edge0: 1.85, edge1: 2.55, x: elapsed)
            let fadeOutAlpha = 1.0 - smoothStep(edge0: 2.95, edge1: totalDuration, x: elapsed)

            ZStack {
                Color(red: 0.016, green: 0.024, blue: 0.055)
                    .ignoresSafeArea()

                RadialGradient(
                    colors: [
                        Color(red: 0.08, green: 0.35, blue: 0.55).opacity(0.28 + 0.14 * sin(elapsed * 2.2)),
                        Color(red: 0.42, green: 0.12, blue: 0.58).opacity(0.18 * morphProgress),
                        Color.clear
                    ],
                    center: .center,
                    startRadius: 24,
                    endRadius: 340
                )
                .ignoresSafeArea()

                Canvas { ctx, size in
                    drawSonarRings(ctx: &ctx, size: size, elapsed: elapsed, morph: morphProgress)
                    drawMorphingPointWavefield(ctx: &ctx, size: size, elapsed: elapsed, morph: morphProgress)
                    drawSpectralBars(ctx: &ctx, size: size, elapsed: elapsed, morph: morphProgress)
                }

                VStack(spacing: 14) {
                    Spacer()

                    VStack(spacing: 8) {
                        Text("SOUNDJESTER")
                            .font(.system(size: 29, weight: .black, design: .rounded))
                            .tracking(2.4)
                            .foregroundStyle(
                                LinearGradient(
                                    colors: [
                                        Color(red: 0.35, green: 0.95, blue: 1.0),
                                        Color(red: 0.88, green: 0.92, blue: 1.0),
                                        Color(red: 0.92, green: 0.42, blue: 1.0)
                                    ],
                                    startPoint: .leading,
                                    endPoint: .trailing
                                )
                            )
                            .shadow(color: .cyan.opacity(0.45), radius: 14)

                        Text("SPATIAL MOTION SYNTHESIZER")
                            .font(.system(size: 12, weight: .bold, design: .monospaced))
                            .tracking(3.2)
                            .foregroundColor(.white.opacity(0.75))
                    }
                    .opacity(titleAlpha)
                    .scaleEffect(0.92 + 0.08 * titleAlpha)
                    .padding(.bottom, 64)

                    Text(elapsed > 1.2 ? "Tap anywhere to enter studio" : " ")
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .foregroundColor(.white.opacity(elapsed > 1.2 ? 0.45 : 0))
                        .padding(.bottom, 28)
                }
            }
            .opacity(fadeOutAlpha)
            .contentShape(Rectangle())
            .onTapGesture {
                if elapsed >= 1.2 {
                    triggerFinish()
                }
            }
            .onChange(of: elapsed >= totalDuration) { _, reachedEnd in
                if reachedEnd {
                    triggerFinish()
                }
            }
        }
    }

    private func triggerFinish() {
        guard !didFinish else { return }
        didFinish = true
        onFinished()
    }

    private func drawSonarRings(ctx: inout GraphicsContext, size: CGSize, elapsed: TimeInterval, morph: Double) {
        let center = CGPoint(x: size.width * 0.5, y: size.height * 0.43)
        let ringFade = max(0, 1.0 - morph * 0.7)
        guard ringFade > 0.01 else { return }

        for ringIdx in 0..<3 {
            let phase = (elapsed * 0.65 + Double(ringIdx) * 0.33).truncatingRemainder(dividingBy: 1.0)
            let radius = 34 + phase * min(size.width, size.height) * 0.36
            let alpha = (1.0 - phase) * 0.35 * ringFade
            let rect = CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
            ctx.stroke(
                Path(ellipseIn: rect),
                with: .color(Color.cyan.opacity(alpha)),
                lineWidth: 1.4
            )
        }
    }

    private func drawMorphingPointWavefield(ctx: inout GraphicsContext, size: CGSize, elapsed: TimeInterval, morph: Double) {
        let center = CGPoint(x: size.width * 0.5, y: size.height * 0.43)
        let sphereRadius = min(size.width, size.height) * 0.24
        let waveWidth = size.width * 0.84
        let spinY = elapsed * 1.35
        let spinX = elapsed * 0.55

        let goldenAngle = Double.pi * (3.0 - sqrt(5.0))
        var prevLissajousPoint: CGPoint?

        for i in 0..<pointCount {
            let norm = (Double(i) + 0.5) / Double(pointCount)
            let ySphere = 1.0 - 2.0 * norm
            let rSlice = sqrt(max(0, 1.0 - ySphere * ySphere))
            let theta = goldenAngle * Double(i)

            let sx = cos(theta) * rSlice
            let sz = sin(theta) * rSlice
            let sy = ySphere

            // Rotate 3D LiDAR sphere point
            let rx1 = sx * cos(spinY) - sz * sin(spinY)
            let rz1 = sx * sin(spinY) + sz * cos(spinY)
            let ry2 = sy * cos(spinX) - rz1 * sin(spinX)
            let rz2 = sy * sin(spinX) + rz1 * cos(spinX)
            let depthScale = 1.0 / (1.0 - rz2 * 0.28)

            let spherePt = CGPoint(
                x: center.x + rx1 * sphereRadius * depthScale,
                y: center.y + ry2 * sphereRadius * depthScale
            )

            // Target dual-channel harmonic wavefield + subtle Lissajous curve
            let t = Double(i) / Double(pointCount - 1)
            let harmonicY = sin(t * Double.pi * 6.0 - elapsed * 5.2) * 34.0
                + cos(t * Double.pi * 11.0 + elapsed * 3.1) * 16.0
                + sin(t * Double.pi * 2.0) * 12.0
            let wavePt = CGPoint(
                x: (size.width - waveWidth) * 0.5 + t * waveWidth,
                y: center.y + harmonicY
            )

            let x = spherePt.x * (1.0 - morph) + wavePt.x * morph
            let y = spherePt.y * (1.0 - morph) + wavePt.y * morph
            let pt = CGPoint(x: x, y: y)

            if morph > 0.25, let prev = prevLissajousPoint {
                var ribbon = Path()
                ribbon.move(to: prev)
                ribbon.addLine(to: pt)
                let ribbonColor = Color(
                    hue: 0.50 + 0.28 * t,
                    saturation: 0.85,
                    brightness: 0.98
                ).opacity(0.45 * morph)
                ctx.stroke(ribbon, with: .color(ribbonColor), lineWidth: 1.8)
            }
            prevLissajousPoint = pt

            let dotSize = (2.0 + 1.8 * max(0, rz2 + 0.5)) * (1.0 - 0.2 * morph)
            let hue = 0.51 + 0.30 * (norm * morph + (1.0 - morph) * (0.5 + 0.5 * ry2))
            let dotRect = CGRect(x: pt.x - dotSize * 0.5, y: pt.y - dotSize * 0.5, width: dotSize, height: dotSize)
            ctx.fill(
                Path(ellipseIn: dotRect),
                with: .color(Color(hue: hue.truncatingRemainder(dividingBy: 1.0), saturation: 0.85, brightness: 1.0).opacity(0.92))
            )
        }
    }

    private func drawSpectralBars(ctx: inout GraphicsContext, size: CGSize, elapsed: TimeInterval, morph: Double) {
        guard morph > 0.2 else { return }
        let barCount = 32
        let width = size.width * 0.72
        let startX = (size.width - width) * 0.5
        let baseY = size.height * 0.62
        let spacing = width / CGFloat(barCount)

        for idx in 0..<barCount {
            let phase = Double(idx) * 0.42 + elapsed * 6.0
            let amp = (0.35 + 0.65 * abs(sin(phase) * cos(Double(idx) * 0.21 - elapsed * 2.4))) * morph
            let barH = CGFloat(8.0 + 46.0 * amp)
            let x = startX + CGFloat(idx) * spacing
            let rect = CGRect(x: x, y: baseY - barH * 0.5, width: max(2.5, spacing * 0.55), height: barH)
            let color = Color(hue: 0.52 + 0.28 * (Double(idx) / Double(barCount)), saturation: 0.85, brightness: 0.95)
                .opacity(0.62 * morph)
            ctx.fill(Path(roundedRect: rect, cornerRadius: 2), with: .color(color))
        }
    }

    private func smoothStep(edge0: Double, edge1: Double, x: Double) -> Double {
        let t = min(1.0, max(0.0, (x - edge0) / max(0.0001, edge1 - edge0)))
        return t * t * (3.0 - 2.0 * t)
    }
}
