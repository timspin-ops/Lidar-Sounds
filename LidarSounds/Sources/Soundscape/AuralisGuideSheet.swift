import SwiftUI

struct AuralisGuideSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView(showsIndicators: false) {
                VStack(spacing: 14) {
                    guideCard(
                        title: "1. Performance Surface (80/20 HUD)",
                        subtitle: "Tap or drag anywhere on the glowing orb to play. Tap the bottom glass dock to open Synth, Layers, FX, Link, or Studio."
                    ) {
                        Canvas { ctx, size in
                            let c = CGPoint(x: size.width * 0.5, y: size.height * 0.48)
                            for r: CGFloat in [24, 38, 52] {
                                ctx.stroke(
                                    Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)),
                                    with: .color(.cyan.opacity(0.65)),
                                    style: StrokeStyle(lineWidth: 1.5, dash: r > 45 ? [8, 6] : [])
                                )
                            }
                            ctx.fill(Path(ellipseIn: CGRect(x: c.x - 8, y: c.y - 8, width: 16, height: 16)), with: .color(.cyan))
                            let dock = CGRect(x: size.width * 0.16, y: size.height - 26, width: size.width * 0.68, height: 18)
                            ctx.stroke(Path(roundedRect: dock, cornerRadius: 9), with: .color(.purple.opacity(0.8)), lineWidth: 1.4)
                        }
                    }

                    guideCard(
                        title: "2. Theremin: TrueDepth vs Rear LiDAR",
                        subtitle: "One hand makes one tone: distance controls pitch smoothly by default (no scale snapping), and hand height controls volume. Move closer for a higher tone; adjust the range, lowest pitch, resonance, or reverse direction in Synth settings. If tracking is lost, the last note holds until tracking returns or you turn that option off."
                    ) {
                        Canvas { ctx, size in
                            let left = CGPoint(x: size.width * 0.28, y: size.height * 0.5)
                            let right = CGPoint(x: size.width * 0.72, y: size.height * 0.5)
                            ctx.stroke(Path(ellipseIn: CGRect(x: left.x - 22, y: left.y - 22, width: 44, height: 44)), with: .color(.cyan), lineWidth: 2)
                            ctx.stroke(Path(ellipseIn: CGRect(x: right.x - 22, y: right.y - 22, width: 44, height: 44)), with: .color(.orange), lineWidth: 2)
                            ctx.draw(Text("L: VOL/SIZE").font(.system(size: 9, weight: .bold, design: .monospaced)).foregroundColor(.cyan), at: CGPoint(x: left.x, y: size.height - 16))
                            ctx.draw(Text("R: PITCH/5F").font(.system(size: 9, weight: .bold, design: .monospaced)).foregroundColor(.orange), at: CGPoint(x: right.x, y: size.height - 16))
                        }
                    }

                    guideCard(
                        title: "3. Calibrate Face Gestures (TrueDepth)",
                        subtitle: "Open STUDIO → FACE CALIBRATION. Hold a relaxed face and tap 'Set Neutral', then open your mouth wide and tap 'Set Wide Mouth'. Eye openness is tracked from TrueDepth or rear-camera face landmarks and can be mapped to sound or MIDI."
                    ) {
                        Canvas { ctx, size in
                            let l = CGPoint(x: size.width * 0.30, y: size.height * 0.45)
                            let r = CGPoint(x: size.width * 0.70, y: size.height * 0.45)
                            ctx.stroke(Path(ellipseIn: CGRect(x: l.x - 24, y: l.y - 24, width: 48, height: 48)), with: .color(.white.opacity(0.6)), lineWidth: 1.5)
                            ctx.stroke(Path(ellipseIn: CGRect(x: l.x - 9, y: l.y + 6, width: 18, height: 4)), with: .color(.white), lineWidth: 1.5)
                            ctx.stroke(Path(ellipseIn: CGRect(x: r.x - 24, y: r.y - 24, width: 48, height: 48)), with: .color(.cyan), lineWidth: 2.0)
                            ctx.fill(Path(ellipseIn: CGRect(x: r.x - 10, y: r.y + 1, width: 20, height: 15)), with: .color(.cyan.opacity(0.75)))
                            ctx.draw(Text("NEUTRAL").font(.system(size: 8, weight: .bold, design: .monospaced)).foregroundColor(.white), at: CGPoint(x: l.x, y: size.height - 14))
                            ctx.draw(Text("WIDE MOUTH").font(.system(size: 8, weight: .bold, design: .monospaced)).foregroundColor(.cyan), at: CGPoint(x: r.x, y: size.height - 14))
                        }
                    }

                    guideCard(
                        title: "4. Gesture Mapping (Hands, Fingers & Face)",
                        subtitle: "In STUDIO → HAND & FACE GESTURE MAPPING, map Distance, Height, Fingers Up (0–5), Hand Size, Mouth, Smile, Brow, or Tilt to Pitch, Filter, Volume, Resonance, Echo, Reverb, Vibrato, Arp Speed, Synth Sound, or Musical Key."
                    ) {
                        Canvas { ctx, size in
                            let cols: [Color] = [.cyan, .mint, .purple, .orange]
                            let labels = ["5F", "MOUTH", "SIZE", "TILT"]
                            let targets = ["FILTER", "ARP", "SOUND", "KEY"]
                            for i in 0..<4 {
                                let x = size.width * CGFloat(0.16 + 0.225 * Double(i))
                                ctx.fill(Path(roundedRect: CGRect(x: x - 22, y: 14, width: 44, height: 22), cornerRadius: 6), with: .color(cols[i].opacity(0.25)))
                                ctx.draw(Text(labels[i]).font(.system(size: 8, weight: .bold, design: .monospaced)).foregroundColor(cols[i]), at: CGPoint(x: x, y: 25))
                                var p = Path()
                                p.move(to: CGPoint(x: x, y: 38))
                                p.addLine(to: CGPoint(x: x, y: 66))
                                ctx.stroke(p, with: .color(cols[i].opacity(0.8)), lineWidth: 1.6)
                                ctx.draw(Text(targets[i]).font(.system(size: 8, weight: .black, design: .monospaced)).foregroundColor(.white), at: CGPoint(x: x, y: 78))
                            }
                        }
                    }

                    guideCard(
                        title: "5. 3D LiDAR Terrain & Face Resonance",
                        subtitle: "Tap the Mountain/Waves icon in the top bar to cycle Mountains, Waves, Digital Terrain, or Orb Only. Room depth raises peaks while head tilt & mouth movement bend and resonate the terrain."
                    ) {
                        Canvas { ctx, size in
                            for row in 0..<4 {
                                var wave = Path()
                                let y0 = 24.0 + Double(row) * 16.0
                                for step in 0...20 {
                                    let xf = Double(step) / 20.0
                                    let lift = sin(xf * .pi * 2.5 + Double(row)) * 10.0 * sin(xf * .pi)
                                    let pt = CGPoint(x: 18 + CGFloat(xf) * (size.width - 36), y: CGFloat(y0 - lift))
                                    if step == 0 { wave.move(to: pt) } else { wave.addLine(to: pt) }
                                }
                                ctx.stroke(wave, with: .color(row.isMultiple(of: 2) ? .cyan : .purple), lineWidth: 1.6)
                            }
                        }
                    }

                    guideCard(
                        title: "6. Wireless iPad MIDI & Wi-Fi OSC",
                        subtitle: "Open LINK → enable CoreMIDI / BLE MIDI → tap 'Connect Synth' (or 'Advertise') to drive GarageBand or AudioKit Synth One on iPad. Standard MIDI is the default; turn on MPE only for an MPE-compatible instrument. Arpeggiator steps are sent as MIDI note events. Wi-Fi OSC streams /auralis/note, /motion & /expr."
                    ) {
                        Canvas { ctx, size in
                            let l = CGRect(x: size.width * 0.12, y: 24, width: 58, height: 42)
                            let r = CGRect(x: size.width * 0.88 - 58, y: 24, width: 58, height: 42)
                            ctx.stroke(Path(roundedRect: l, cornerRadius: 8), with: .color(.cyan), lineWidth: 1.6)
                            ctx.stroke(Path(roundedRect: r, cornerRadius: 8), with: .color(.mint), lineWidth: 1.6)
                            var line = Path()
                            line.move(to: CGPoint(x: l.maxX + 6, y: 45))
                            line.addLine(to: CGPoint(x: r.minX - 6, y: 45))
                            ctx.stroke(line, with: .color(.orange), style: StrokeStyle(lineWidth: 2, dash: [6, 5]))
                            ctx.draw(Text("iPHONE").font(.system(size: 8, weight: .bold, design: .monospaced)).foregroundColor(.cyan), at: CGPoint(x: l.midX, y: 45))
                            ctx.draw(Text("iPAD / PC").font(.system(size: 8, weight: .bold, design: .monospaced)).foregroundColor(.mint), at: CGPoint(x: r.midX, y: 45))
                        }
                    }

                    guideCard(
                        title: "7. Controller Only",
                        subtitle: "Enable Controller Only in the connection setup to hide the built-in instrument controls and silence iPhone audio while keeping sensor tracking active. Use the LiDAR and Theremin buttons to switch modes. Live Mappings shows each source, destination, current value, and whether tracking is live or holding its last value."
                    ) {
                        HStack(spacing: 10) {
                            Label("LiDAR", systemImage: "sensor.tag.radiowaves.forward.fill")
                            Label("THEREMIN", systemImage: "hand.raised.fill")
                        }
                        .font(.system(size: 9, weight: .bold, design: .monospaced))
                        .foregroundStyle(.cyan)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .overlay(alignment: .bottom) {
                            GeometryReader { geometry in
                                ZStack(alignment: .leading) {
                                    Capsule().fill(Color.white.opacity(0.12))
                                    Capsule().fill(Color.green).frame(width: geometry.size.width * 0.62)
                                }
                                .frame(height: 5)
                                .frame(maxHeight: .infinity, alignment: .bottom)
                                .padding(.horizontal, 28)
                            }
                        }
                    }
                }
                .padding(16)
            }
            .background(Color(red: 0.02, green: 0.025, blue: 0.05))
            .navigationTitle("Auralis Performance Guide")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    private func guideCard<Diagram: View>(
        title: String,
        subtitle: String,
        @ViewBuilder diagram: () -> Diagram
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.system(size: 13, weight: .bold, design: .monospaced))
                .foregroundStyle(.cyan)
            diagram()
                .frame(height: 92)
                .frame(maxWidth: .infinity)
                .background(Color.black.opacity(0.45))
                .clipShape(RoundedRectangle(cornerRadius: 12))
            Text(subtitle)
                .font(.system(size: 12))
                .foregroundStyle(.white.opacity(0.84))
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(Color.white.opacity(0.14), lineWidth: 0.7))
    }
}
