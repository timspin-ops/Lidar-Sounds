import XCTest
import simd
@testable import LidarSounds

final class SoundscapeTests: XCTestCase {

    func testMIDINoteMappingUsesConfiguredRangeAndDirection() {
        XCTAssertEqual(
            ExternalOutputBridge.mappedMIDINote(value: 0, low: 36, high: 96, ascending: true),
            36
        )
        XCTAssertEqual(
            ExternalOutputBridge.mappedMIDINote(value: 1, low: 36, high: 96, ascending: true),
            96
        )
        XCTAssertEqual(
            ExternalOutputBridge.mappedMIDINote(value: 0, low: 36, high: 96, ascending: false),
            96
        )
        XCTAssertEqual(
            ExternalOutputBridge.mappedMIDINote(value: 2, low: -10, high: 150, ascending: true),
            127
        )
    }

    func testMIDINoteHysteresisAndPitchBendEncoding() {
        XCTAssertEqual(
            ExternalOutputBridge.stableMIDINote(
                value: (60.55 - 48) / 24,
                low: 48,
                high: 72,
                ascending: true,
                previous: 60
            ),
            60,
            "Small movement across a semitone boundary should not retrigger a note"
        )
        XCTAssertEqual(
            ExternalOutputBridge.stableMIDINote(
                value: (61.20 - 48) / 24,
                low: 48,
                high: 72,
                ascending: true,
                previous: 60
            ),
            61
        )
        XCTAssertEqual(ExternalOutputBridge.pitchBendBytes(value: 0, channel: 2), [0xE2, 0, 0])
        XCTAssertEqual(ExternalOutputBridge.pitchBendBytes(value: 0.5, channel: 2), [0xE2, 0, 64])
        XCTAssertEqual(ExternalOutputBridge.pitchBendBytes(value: 1, channel: 2), [0xE2, 127, 127])
    }

    func testExponentialPitchMappingAndScaleQuantization() {
        let low = MusicalPitchMapper.exponentialFrequency(normalized: 0.0, minHz: 110.0, octaves: 3.0)
        let mid = MusicalPitchMapper.exponentialFrequency(normalized: 0.5, minHz: 110.0, octaves: 3.0)
        let high = MusicalPitchMapper.exponentialFrequency(normalized: 1.0, minHz: 110.0, octaves: 3.0)

        XCTAssertEqual(low, 110.0, accuracy: 0.01)
        XCTAssertEqual(mid, 110.0 * powf(2.0, 1.5), accuracy: 0.1)
        XCTAssertEqual(high, 880.0, accuracy: 0.1)

        // Check major-scale quantization (C Major: C=0, D=2, E=4, F=5, G=7, A=9, B=11)
        // C#4 is ~277.18 Hz; quantized to C Major (root 0) should snap to C4 (~261.63) or D4 (~293.66)
        let cSharp4: Float = 277.18
        let snapped = MusicalPitchMapper.mapFrequency(
            cSharp4,
            scale: .major,
            rootSemitone: 0,
            customPitchClasses: [],
            quantizeAmount: 1.0
        )
        let snappedMIDI = Int(round(MusicalPitchMapper.frequencyToMIDI(snapped)))
        let pitchClass = ((snappedMIDI % 12) + 12) % 12
        XCTAssertTrue([0, 2, 4, 5, 7, 9, 11].contains(pitchClass), "Expected quantized C-major pitch class, got \(pitchClass)")

        // Custom scale fallback when only G (7) is selected
        let customSnapped = MusicalPitchMapper.mapFrequency(
            440.0,
            scale: .custom,
            rootSemitone: 0,
            customPitchClasses: [7],
            quantizeAmount: 1.0
        )
        let customPC = ((Int(round(MusicalPitchMapper.frequencyToMIDI(customSnapped))) % 12) + 12) % 12
        XCTAssertEqual(customPC, 7)
    }

    func testMotionAnalyzerDetectsMovementZonesAndTinyAmplification() {
        let analyzer = LiDARMotionAnalyzer()
        let w = analyzer.gridWidth
        let h = analyzer.gridHeight
        let baseGrid = [Float](repeating: 2.0, count: w * h)

        _ = analyzer.processDepthGrid(baseGrid, width: w, height: h, timestamp: 0.0, tinyMovementGain: 1.0)

        // Subtle 7mm shift on left column of room (x < 0.35)
        var tinyGrid = baseGrid
        for gy in 0..<h {
            for gx in 0..<8 {
                tinyGrid[gy * w + gx] = 1.993
            }
        }

        let normalResult = analyzer.processDepthGrid(tinyGrid, width: w, height: h, timestamp: 1.0 / 30.0, tinyMovementGain: 1.0)

        // Reset and compare with tiny movement amplification = 4.0x on identical 7mm perturbation
        analyzer.reset()
        _ = analyzer.processDepthGrid(baseGrid, width: w, height: h, timestamp: 0.0, tinyMovementGain: 4.0)
        let amplifiedResult = analyzer.processDepthGrid(tinyGrid, width: w, height: h, timestamp: 1.0 / 30.0, tinyMovementGain: 4.0)

        XCTAssertGreaterThan(amplifiedResult.motionMagnitude, normalResult.motionMagnitude, "Tiny amplification should increase sensitivity to subtle mm motion")
        let leftEnergy = amplifiedResult.zones[.left]?.energy ?? 0
        let rightEnergy = amplifiedResult.zones[.right]?.energy ?? 0
        XCTAssertGreaterThan(leftEnergy, rightEnergy * 2.0 + 0.01, "Left-side movement should strongly localize to SpatialZone.left")
    }

    func testMotionAnalyzerFFTExtractsDominantPeriodicFrequency() {
        let analyzer = LiDARMotionAnalyzer()
        let w = analyzer.gridWidth
        let h = analyzer.gridHeight
        let targetHz: Float = 2.5
        let sampleRate: Double = 30.0

        var lastSnap = MotionAnalysisSnapshot()
        for frameIdx in 0..<96 {
            let t = Double(frameIdx) / sampleRate
            // Oscillate center depth at 2.5 Hz (well inside 0.25...8.5 Hz band)
            let depth = Float(1.2 + 0.22 * sin(2.0 * Double.pi * Double(targetHz) * t))
            var grid = [Float](repeating: 2.2, count: w * h)
            for gy in 6..<(h - 6) {
                for gx in 8..<(w - 8) {
                    grid[gy * w + gx] = depth
                }
            }
            lastSnap = analyzer.processDepthGrid(grid, width: w, height: h, timestamp: t, tinyMovementGain: 1.5)
        }

        XCTAssertGreaterThan(lastSnap.periodicityConfidence, 0.35, "Expected periodic motion confidence > 0.35")
        XCTAssertEqual(lastSnap.dominantMotionHz, targetHz, accuracy: 0.45, "Expected FFT peak near \(targetHz) Hz")
    }

    func testAllTenSynthEnginesProduceFiniteNonSilentStereoAudio() {
        let frameCount = 2048
        var left = [Float](repeating: 0, count: frameCount)
        var right = [Float](repeating: 0, count: frameCount)

        for (index, engineType) in SynthEngineType.allCases.enumerated() {
            let dsp = MultiVoiceSoundscapeDSP(sampleRate: 44100.0)
            var packet = DSPControlPacket()
            packet.bypassEffectsForRawMode = true
            packet.masterGain = 0.85

            var v0 = VoiceControlTarget()
            v0.active = true
            v0.engine = engineType
            v0.frequencyHz = 220.0
            v0.gain = 0.75
            v0.cutoffHz = 3600.0
            v0.timbre = 0.55
            v0.pan = 0.0
            v0.impulseID = UInt32(index + 1)
            v0.impulseStrength = 0.9
            packet[0] = v0

            dsp.updateControl(packet)
            left.withUnsafeMutableBufferPointer { lPtr in
                right.withUnsafeMutableBufferPointer { rPtr in
                    dsp.render(frameCount: frameCount, left: lPtr.baseAddress!, right: rPtr.baseAddress!)
                }
            }

            var sumSq: Float = 0
            for i in 0..<frameCount {
                XCTAssertTrue(left[i].isFinite && right[i].isFinite, "Non-finite sample in \(engineType.rawValue)")
                XCTAssertLessThanOrEqual(abs(left[i]), 1.0, "Left sample clipped in \(engineType.rawValue)")
                XCTAssertLessThanOrEqual(abs(right[i]), 1.0, "Right sample clipped in \(engineType.rawValue)")
                sumSq += left[i] * left[i] + right[i] * right[i]
            }
            let rms = sqrtf(sumSq / Float(frameCount * 2))
            XCTAssertGreaterThan(rms, 0.004, "Engine \(engineType.rawValue) produced near-silent audio (rms=\(rms))")
        }
    }

    func testFourVoiceMixKeepsHeadroomAndAddsAudibleEnergy() {
        func renderMetrics(voiceCount: Int) -> (peak: Float, rms: Float) {
            let dsp = MultiVoiceSoundscapeDSP(sampleRate: 44100.0)
            var packet = DSPControlPacket()
            packet.bypassEffectsForRawMode = true
            packet.masterGain = 0.85

            for index in 0..<voiceCount {
                var voice = VoiceControlTarget()
                voice.active = true
                voice.engine = .analogSynth
                voice.frequencyHz = 220
                voice.gain = 0.75
                voice.cutoffHz = 3600
                voice.impulseID = 1
                packet[index] = voice
            }

            let frameCount = 4096
            var left = [Float](repeating: 0, count: frameCount)
            var right = [Float](repeating: 0, count: frameCount)
            dsp.updateControl(packet)
            left.withUnsafeMutableBufferPointer { leftBuffer in
                right.withUnsafeMutableBufferPointer { rightBuffer in
                    dsp.render(frameCount: frameCount, left: leftBuffer.baseAddress!, right: rightBuffer.baseAddress!)
                }
            }

            var peak: Float = 0
            var sumSquares: Float = 0
            for index in 0..<frameCount {
                peak = max(peak, max(abs(left[index]), abs(right[index])))
                sumSquares += left[index] * left[index] + right[index] * right[index]
            }
            return (peak, sqrtf(sumSquares / Float(frameCount * 2)))
        }

        let solo = renderMetrics(voiceCount: 1)
        let layered = renderMetrics(voiceCount: 4)
        XCTAssertLessThan(layered.peak, 0.99)
        XCTAssertGreaterThan(layered.rms, solo.rms * 1.3)
    }

    func testAllTenAudioEffectsWithMotionModulationStayBounded() {
        let dsp = MultiVoiceSoundscapeDSP(sampleRate: 44100.0)
        var rack = AudioEffectsRack.musicalDefault
        for id in AudioEffectID.allCases {
            rack[id] = AudioEffectSlot(enabled: true, amount: 0.65, motionMod: 0.9)
        }

        var packet = DSPControlPacket()
        packet.effects = rack
        packet.bypassEffectsForRawMode = false
        packet.motionIntensity = 0.95
        packet.motionDirectionX = 0.65
        packet.masterGain = 0.9

        var v0 = VoiceControlTarget()
        v0.active = true
        v0.engine = .analogSynth
        v0.frequencyHz = 196.0
        v0.gain = 0.8
        v0.cutoffHz = 3200.0
        v0.pan = 0.5
        packet[0] = v0

        dsp.updateControl(packet)

        let frameCount = 4096
        var left = [Float](repeating: 0, count: frameCount)
        var right = [Float](repeating: 0, count: frameCount)
        left.withUnsafeMutableBufferPointer { lPtr in
            right.withUnsafeMutableBufferPointer { rPtr in
                dsp.render(frameCount: frameCount, left: lPtr.baseAddress!, right: rPtr.baseAddress!)
            }
        }

        var energy: Float = 0
        for i in 0..<frameCount {
            XCTAssertTrue(left[i].isFinite && right[i].isFinite)
            XCTAssertLessThanOrEqual(abs(left[i]), 1.0)
            XCTAssertLessThanOrEqual(abs(right[i]), 1.0)
            energy += abs(left[i]) + abs(right[i])
        }
        XCTAssertGreaterThan(energy / Float(frameCount * 2), 0.01)
    }

    func testRawRealityVsMusicalOutputStyleMapping() {
        var motion = MotionAnalysisSnapshot()
        motion.motionMagnitude = 0.5
        motion.rawMagnitude = 0.5
        motion.motionSpeed = 1.1
        motion.motionSmoothness = 0.8
        motion.proximityMeters = 1.27 // non-scale-aligned distance
        motion.harmonicComplexity = 0.6

        var rawConfig = SoundscapeMappingBuilder.ConfigSnapshot()
        rawConfig.mode = .motionSonification
        rawConfig.sonificationStyle = .rawReality
        rawConfig.scale = .pentatonic

        let rawOut = SoundscapeMappingBuilder.buildControlPacket(
            config: rawConfig,
            motion: motion,
            hands: HandTrackingSnapshot(),
            orchestraVoices: [],
            touchPrimary: nil,
            touchSecondary: nil,
            impulseID: 1
        )
        XCTAssertTrue(rawOut.packet.bypassEffectsForRawMode)
        XCTAssertTrue(rawOut.packet.voice0.active)
        XCTAssertFalse(rawOut.packet.voice2.active, "Raw Reality mode should not add artistic harmony pad")

        var musicalConfig = rawConfig
        musicalConfig.sonificationStyle = .musical
        musicalConfig.pitchQuantizeAmount = 1.0
        musicalConfig.autoEvolveHarmony = false

        let musicalOut = SoundscapeMappingBuilder.buildControlPacket(
            config: musicalConfig,
            motion: motion,
            hands: HandTrackingSnapshot(),
            orchestraVoices: [],
            touchPrimary: nil,
            touchSecondary: nil,
            impulseID: 1
        )
        XCTAssertFalse(musicalOut.packet.bypassEffectsForRawMode)
        XCTAssertTrue(musicalOut.packet.voice0.active)
        XCTAssertTrue(musicalOut.packet.voice2.active, "Musical mode should include companion shimmer voice")
        // Quantized note pitch should be aligned cleanly to a MIDI integer in C pentatonic [0, 2, 4, 7, 9]
        let midi = MusicalPitchMapper.frequencyToMIDI(musicalOut.activeFrequencyHz)
        let pc = ((Int(round(midi)) % 12) + 12) % 12
        XCTAssertTrue([0, 2, 4, 7, 9].contains(pc))
    }

    func testLiDARDistanceModeRespondsToNearbyStaticDepthAndFallsSilentAtRangeLimit() {
        var config = SoundscapeMappingBuilder.ConfigSnapshot()
        config.mode = .motionSonification
        config.lidarTracksDistance = true
        config.useFrontTrueDepthGlobal = false

        var motion = MotionAnalysisSnapshot()
        motion.proximityMeters = 0.5
        let nearby = SoundscapeMappingBuilder.buildControlPacket(
            config: config,
            motion: motion,
            hands: HandTrackingSnapshot(),
            orchestraVoices: [],
            touchPrimary: nil,
            touchSecondary: nil,
            impulseID: 1
        )
        XCTAssertTrue(nearby.packet.voice0.active)
        XCTAssertTrue(nearby.packet.voice1.active)

        motion.proximityMeters = 4.5
        let outOfRange = SoundscapeMappingBuilder.buildControlPacket(
            config: config,
            motion: motion,
            hands: HandTrackingSnapshot(),
            orchestraVoices: [],
            touchPrimary: nil,
            touchSecondary: nil,
            impulseID: 2
        )
        XCTAssertFalse(outOfRange.packet.voice0.active)
        XCTAssertFalse(outOfRange.packet.voice1.active)
    }

    func testHarmonicProgressionEvolvesChordsAndAdaptsToMood() {
        let step0 = HarmonicProgressionEngine.currentChord(
            at: 0.0,
            autoEvolve: true,
            mood: .neutral,
            baseRoot: 0,
            lockedScale: .pentatonic
        )
        let step1 = HarmonicProgressionEngine.currentChord(
            at: 8.5,
            autoEvolve: true,
            mood: .neutral,
            baseRoot: 0,
            lockedScale: .pentatonic
        )
        let laterCycle = HarmonicProgressionEngine.currentChord(
            at: 48.0,
            autoEvolve: true,
            mood: .neutral,
            baseRoot: 0,
            lockedScale: .pentatonic
        )

        XCTAssertNotEqual(step0.name, step1.name, "Chord progression should evolve smoothly over time")
        XCTAssertNotEqual(step0.rootSemitone, laterCycle.rootSemitone, "Longer cycles should modulate keys rather than repeating endlessly")

        let happy = HarmonicProgressionEngine.currentChord(at: 0, autoEvolve: true, mood: .brightMajor, baseRoot: 0, lockedScale: .major)
        let sad = HarmonicProgressionEngine.currentChord(at: 0, autoEvolve: true, mood: .deepMinor, baseRoot: 0, lockedScale: .minor)
        XCTAssertNotEqual(happy.name, sad.name)
        XCTAssertEqual(happy.mood, .brightMajor)
        XCTAssertEqual(sad.mood, .deepMinor)
    }

    func testThereminOneFootSensitivityAndDualHandDepthBlobs() {
        let w = 32
        let h = 24
        var grid = [Float](repeating: 2.5, count: w * h)

        // Simulate left hand at ~28cm (cols 3...8) and right hand at ~18cm (cols 22...27)
        for gy in 8..<15 {
            for gx in 3..<9 {
                grid[gy * w + gx] = 0.28
            }
            for gx in 22..<28 {
                grid[gy * w + gx] = 0.18
            }
        }

        let blobs = HandThereminTracker.extractDualDepthBlobs(
            fallbackGrid: grid,
            gridWidth: w,
            gridHeight: h,
            maxRangeMeters: 0.48
        )
        XCTAssertNotNil(blobs.leftHand, "Left close-range hand should be detected")
        XCTAssertNotNil(blobs.rightHand, "Right close-range hand should be detected")

        var cfg = SoundscapeMappingBuilder.ConfigSnapshot()
        cfg.mode = .dualHandTheremin
        cfg.thereminNearMeters = 0.06
        cfg.thereminFarMeters = 0.34 // ~1.1 ft max range
        cfg.autoEvolveHarmony = false
        cfg.scale = .chromatic
        cfg.pitchQuantizeAmount = 0.0

        let hands = HandTrackingSnapshot(
            primaryHand: blobs.rightHand!,
            secondaryHand: blobs.leftHand!,
            handCount: 2,
            usedDepthFallback: true
        )
        let outClose = SoundscapeMappingBuilder.buildControlPacket(
            config: cfg,
            motion: MotionAnalysisSnapshot(),
            hands: hands,
            orchestraVoices: [],
            touchPrimary: nil,
            touchSecondary: nil,
            impulseID: 1
        )
        XCTAssertTrue(outClose.packet.voice0.active)
        XCTAssertTrue(outClose.packet.voice1.active, "Second hand should activate choir harmony layer")
        XCTAssertGreaterThan(outClose.packet.voice1.frequencyHz, 350.0, "18cm inside 34cm range should reach high playable pitch on its own channel")
        XCTAssertNotEqual(outClose.packet.voice0.frequencyHz, outClose.packet.voice1.frequencyHz,
                          "Each hand should independently control its own channel pitch")
    }

    func testThereminSingleVoiceRangeIsSmoothAndDistanceDirectionCanBeReversed() {
        var config = SoundscapeMappingBuilder.ConfigSnapshot()
        config.mode = .theremin
        config.autoEvolveHarmony = false
        config.scale = .chromatic
        config.synthVoices[1].enabled = false

        func frequency(at distance: Float, closerRaisesPitch: Bool) -> Float {
            config.closerRaisesPitch = closerRaisesPitch
            let hand = TrackedHandState(
                detected: true,
                distanceMeters: distance,
                heightNormalized: 0.65
            )
            let snapshot = HandTrackingSnapshot(primaryHand: hand, handCount: 1)
            return SoundscapeMappingBuilder.buildControlPacket(
                config: config,
                motion: MotionAnalysisSnapshot(),
                hands: snapshot,
                orchestraVoices: [],
                impulseID: 1
            ).activeFrequencyHz
        }

        let closeForward = frequency(at: 0.14, closerRaisesPitch: true)
        let interiorForward = frequency(at: 0.23, closerRaisesPitch: true)
        let farForward = frequency(at: 0.30, closerRaisesPitch: true)
        XCTAssertGreaterThan(closeForward, farForward)
        let interiorMidi = MusicalPitchMapper.frequencyToMIDI(interiorForward)
        XCTAssertGreaterThan(abs(interiorMidi.rounded() - interiorMidi), 0.05,
                             "Default Theremin pitch should not snap to semitones")

        let closeReversed = frequency(at: 0.14, closerRaisesPitch: false)
        let farReversed = frequency(at: 0.30, closerRaisesPitch: false)
        XCTAssertLessThan(closeReversed, farReversed)
        let oneHandOutput = SoundscapeMappingBuilder.buildControlPacket(
            config: config,
            motion: MotionAnalysisSnapshot(),
            hands: HandTrackingSnapshot(
                primaryHand: TrackedHandState(detected: true, distanceMeters: 0.20, heightNormalized: 0.65),
                handCount: 1
            ),
            orchestraVoices: [],
            impulseID: 1
        )
        XCTAssertFalse(oneHandOutput.packet.voice1.active, "Single-hand Theremin should start with one tone")
        XCTAssertFalse(oneHandOutput.packet.voice2.active)
        XCTAssertFalse(oneHandOutput.packet.voice3.active)
        XCTAssertEqual(oneHandOutput.packet.voice0.resonance, config.thereminResonance, accuracy: 0.001)

        let twoHandOutput = SoundscapeMappingBuilder.buildControlPacket(
            config: config,
            motion: MotionAnalysisSnapshot(),
            hands: HandTrackingSnapshot(
                primaryHand: TrackedHandState(detected: true, distanceMeters: 0.20, heightNormalized: 0.65),
                secondaryHand: TrackedHandState(detected: true, distanceMeters: 0.35, heightNormalized: 0.25),
                handCount: 2
            ),
            orchestraVoices: [],
            impulseID: 2
        )
        XCTAssertEqual(twoHandOutput.activeFrequencyHz, oneHandOutput.activeFrequencyHz, accuracy: 0.01)
        XCTAssertEqual(
            twoHandOutput.packet.voice0.gain,
            0.25 * 0.92 * SynthVoiceConfig.defaultVoices[0].volume,
            accuracy: 0.01
        )
    }

    func testDualHandEachHandControlsItsOwnSoundAndPitch() {
        var config = SoundscapeMappingBuilder.ConfigSnapshot()
        config.mode = .dualHandTheremin
        config.handChannelCount = 2
        config.autoEvolveHarmony = false
        config.harmonyEnabled = false
        config.scale = .chromatic
        config.handChannels[0].octaveOffset = 0
        config.handChannels[1].octaveOffset = 0
        config.handChannels[1].chordDegree = config.handChannels[0].chordDegree
        let left = TrackedHandState(detected: true, screenPosition: SIMD2<Float>(0.2, 0.5), distanceMeters: 0.28, heightNormalized: 0.2)
        let right = TrackedHandState(detected: true, screenPosition: SIMD2<Float>(0.8, 0.5), distanceMeters: 0.58, heightNormalized: 0.8)
        let hands = HandTrackingSnapshot(primaryHand: left, secondaryHand: right, hands: [left, right], handCount: 2)

        let output = SoundscapeMappingBuilder.buildControlPacket(
            config: config,
            motion: MotionAnalysisSnapshot(),
            hands: hands,
            orchestraVoices: [],
            impulseID: 1
        ).packet
        XCTAssertTrue(output.voice0.active)
        XCTAssertTrue(output.voice1.active)
        XCTAssertNotEqual(output.voice0.frequencyHz, output.voice1.frequencyHz)
        XCTAssertGreaterThan(output.voice1.gain, output.voice0.gain)

        let movedLeft = TrackedHandState(detected: true, screenPosition: left.screenPosition, distanceMeters: 0.42, heightNormalized: left.heightNormalized)
        let updatedHands = HandTrackingSnapshot(primaryHand: movedLeft, secondaryHand: right, hands: [movedLeft, right], handCount: 2)
        let movedOutput = SoundscapeMappingBuilder.buildControlPacket(
            config: config,
            motion: MotionAnalysisSnapshot(),
            hands: updatedHands,
            orchestraVoices: [],
            impulseID: 2
        ).packet

        XCTAssertNotEqual(output.voice0.frequencyHz, movedOutput.voice0.frequencyHz)
        XCTAssertEqual(output.voice1.frequencyHz, movedOutput.voice1.frequencyHz, accuracy: 0.01)
    }

    func testHandChannelExpressionGatesCanTriggerOnOpenOrClosedEyes() {
        var config = SoundscapeMappingBuilder.ConfigSnapshot()
        config.mode = .dualHandTheremin
        config.handChannelCount = 2
        config.autoEvolveHarmony = false
        config.harmonyEnabled = false
        config.handChannels[0].expressionGate = .leftEye
        config.handChannels[0].expressionGateWhenAbove = true
        config.handChannels[1].expressionGate = .leftEye
        config.handChannels[1].expressionGateWhenAbove = false

        let left = TrackedHandState(detected: true, screenPosition: SIMD2<Float>(0.2, 0.5), distanceMeters: 0.3)
        let right = TrackedHandState(detected: true, screenPosition: SIMD2<Float>(0.8, 0.5), distanceMeters: 0.5)
        let hands = HandTrackingSnapshot(primaryHand: left, secondaryHand: right, hands: [left, right], handCount: 2)
        var eyesOpen = ExpressionState()
        eyesOpen.detected = true
        eyesOpen.faceTracked = true
        eyesOpen.leftEyeOpenness = 0.9
        eyesOpen.eyesTracked = true
        let openOutput = SoundscapeMappingBuilder.buildControlPacket(
            config: config,
            motion: MotionAnalysisSnapshot(),
            hands: hands,
            orchestraVoices: [],
            expression: eyesOpen,
            impulseID: 1
        ).packet
        XCTAssertTrue(openOutput.voice0.active)
        XCTAssertFalse(openOutput.voice1.active)

        var eyesClosed = eyesOpen
        eyesClosed.leftEyeOpenness = 0.1
        let closedOutput = SoundscapeMappingBuilder.buildControlPacket(
            config: config,
            motion: MotionAnalysisSnapshot(),
            hands: hands,
            orchestraVoices: [],
            expression: eyesClosed,
            impulseID: 2
        ).packet
        XCTAssertFalse(closedOutput.voice0.active)
        XCTAssertTrue(closedOutput.voice1.active)
    }

    func testHandChannelInterplayDistributesChordPatterns() {
        var config = SoundscapeMappingBuilder.ConfigSnapshot()
        config.mode = .dualHandTheremin
        config.handChannelCount = 2
        config.autoEvolveHarmony = false
        config.arpeggiator.enabled = true
        config.arpeggiator.interplayEnabled = true
        config.handChannels[0].octaveOffset = 0
        config.handChannels[1].octaveOffset = 0
        config.handChannels[1].chordDegree = config.handChannels[0].chordDegree

        let left = TrackedHandState(detected: true, screenPosition: SIMD2<Float>(0.25, 0.5), distanceMeters: 0.3, heightNormalized: 0.6)
        let right = TrackedHandState(detected: true, screenPosition: SIMD2<Float>(0.75, 0.5), distanceMeters: 0.3, heightNormalized: 0.6)
        let hands = HandTrackingSnapshot(primaryHand: right, secondaryHand: left, hands: [left, right], handCount: 2)
        let interwoven = SoundscapeMappingBuilder.buildControlPacket(
            config: config, motion: MotionAnalysisSnapshot(), hands: hands, orchestraVoices: [], sessionElapsed: 0.15, impulseID: 1
        ).packet

        config.arpeggiator.interplayEnabled = false
        let aligned = SoundscapeMappingBuilder.buildControlPacket(
            config: config, motion: MotionAnalysisSnapshot(), hands: hands, orchestraVoices: [], sessionElapsed: 0.15, impulseID: 2
        ).packet

        XCTAssertNotEqual(interwoven.voice0.frequencyHz, interwoven.voice1.frequencyHz)
        XCTAssertEqual(aligned.voice0.frequencyHz, aligned.voice1.frequencyHz, accuracy: 0.01)
        XCTAssertFalse(interwoven.voice7.active, "Magic should interweave selected hand voices without adding a fifth sound")
    }

    func testTwoHandSpreadIsOptInAndCanBeMappedToLevel() {
        var config = SoundscapeMappingBuilder.ConfigSnapshot()
        config.mode = .dualHandTheremin
        config.handChannelCount = 2
        config.autoEvolveHarmony = false
        let left = TrackedHandState(detected: true, screenPosition: SIMD2<Float>(0.25, 0.5), distanceMeters: 0.3)
        let right = TrackedHandState(detected: true, screenPosition: SIMD2<Float>(0.75, 0.5), distanceMeters: 0.3)
        let closeHands = HandTrackingSnapshot(primaryHand: left, secondaryHand: right, hands: [left, right], handCount: 2, twoHandSpread: 0.1)
        let wideHands = HandTrackingSnapshot(primaryHand: left, secondaryHand: right, hands: [left, right], handCount: 2, twoHandSpread: 0.9)

        let defaultClose = SoundscapeMappingBuilder.buildControlPacket(
            config: config, motion: MotionAnalysisSnapshot(), hands: closeHands, orchestraVoices: [], impulseID: 1
        ).packet
        let defaultWide = SoundscapeMappingBuilder.buildControlPacket(
            config: config, motion: MotionAnalysisSnapshot(), hands: wideHands, orchestraVoices: [], impulseID: 2
        ).packet
        XCTAssertEqual(defaultClose.voice0.gain, defaultWide.voice0.gain, accuracy: 0.001)

        config.gestureMapping.twoHandSpreadTarget = .volume
        let mappedClose = SoundscapeMappingBuilder.buildControlPacket(
            config: config, motion: MotionAnalysisSnapshot(), hands: closeHands, orchestraVoices: [], impulseID: 3
        ).packet
        let mappedWide = SoundscapeMappingBuilder.buildControlPacket(
            config: config, motion: MotionAnalysisSnapshot(), hands: wideHands, orchestraVoices: [], impulseID: 4
        ).packet
        XCTAssertGreaterThan(mappedWide.voice0.gain, mappedClose.voice0.gain)
    }

    func testThereminSupportsFourVoicesAndPerVoiceArpeggiation() {
        var config = SoundscapeMappingBuilder.ConfigSnapshot()
        config.mode = .theremin
        config.autoEvolveHarmony = false
        config.synthVoices = SynthVoiceConfig.defaultVoices.map { voice in
            var voice = voice
            voice.enabled = true
            voice.arpeggiatorEnabled = voice.id == 2
            return voice
        }
        let hands = HandTrackingSnapshot(
            primaryHand: TrackedHandState(detected: true, distanceMeters: 0.24, heightNormalized: 0.7),
            handCount: 1
        )

        let output = SoundscapeMappingBuilder.buildControlPacket(
            config: config,
            motion: MotionAnalysisSnapshot(),
            hands: hands,
            orchestraVoices: [],
            sessionElapsed: 0.2,
            impulseID: 1
        )

        XCTAssertTrue(output.packet.voice0.active)
        XCTAssertTrue(output.packet.voice1.active)
        XCTAssertTrue(output.packet.voice2.active)
        XCTAssertTrue(output.packet.voice3.active)
        XCTAssertNotNil(output.arpeggiatorFrequencyHz)
        XCTAssertNotNil(output.arpeggiatorStepID)
        XCTAssertFalse(output.packet.voice7.active, "Selected Theremin voices should carry the arpeggiator without an extra voice")
    }

    func testExpressionModeSmileMajorFrownMinorAndMouthFilter() {
        var cfg = SoundscapeMappingBuilder.ConfigSnapshot()
        cfg.mode = .expression
        cfg.autoEvolveHarmony = true
        cfg.synthVoices[3].enabled = true

        let smilingClosed = ExpressionState(
            detected: true,
            source: .frontTrueDepth,
            smileAmount: 0.85,
            frownAmount: 0.0,
            mouthOpenAmount: 0.05,
            browRaiseAmount: 0.2,
            headTilt: 0.0,
            distanceMeters: 0.45,
            armSpread: 0,
            armHeight: 0.5,
            bodyEnergy: 0.3,
            moodLabel: "Radiant · Major"
        )
        let frowningOpen = ExpressionState(
            detected: true,
            source: .frontTrueDepth,
            smileAmount: 0.0,
            frownAmount: 0.85,
            mouthOpenAmount: 0.90,
            browRaiseAmount: 0.1,
            headTilt: 0.0,
            distanceMeters: 0.45,
            armSpread: 0,
            armHeight: 0.5,
            bodyEnergy: 0.4,
            moodLabel: "Dramatic · Minor"
        )

        let outSmile = SoundscapeMappingBuilder.buildControlPacket(
            config: cfg,
            motion: MotionAnalysisSnapshot(),
            hands: HandTrackingSnapshot(),
            orchestraVoices: [],
            expression: smilingClosed,
            sessionElapsed: 0,
            touchPrimary: nil,
            touchSecondary: nil,
            impulseID: 1
        )
        let outFrown = SoundscapeMappingBuilder.buildControlPacket(
            config: cfg,
            motion: MotionAnalysisSnapshot(),
            hands: HandTrackingSnapshot(),
            orchestraVoices: [],
            expression: frowningOpen,
            sessionElapsed: 0,
            touchPrimary: nil,
            touchSecondary: nil,
            impulseID: 2
        )

        XCTAssertTrue(outSmile.chordName.contains("maj"), "Smiling should select a bright Major chord (\(outSmile.chordName))")
        XCTAssertTrue(outFrown.chordName.contains("m9") || outFrown.chordName.contains("m"), "Frowning should shift into Minor harmony (\(outFrown.chordName))")
        XCTAssertTrue(outSmile.packet.voice0.active && outSmile.packet.voice1.active, "Face mode should start with two playable sounds")
        XCTAssertGreaterThan(outFrown.packet.voice1.cutoffHz, outSmile.packet.voice1.cutoffHz * 2.0, "Open mouth should sweep vocal filter cutoff significantly wider")
        XCTAssertGreaterThan(outFrown.packet.voice1.gain, outSmile.packet.voice1.gain, "Open mouth should swell expression volume")
        XCTAssertTrue(outFrown.packet.voice3.active, "Frown should activate deep minor drone voice")
    }

    func testExpressionRouteAndMagicArpeggiatorCanTargetOneSound() {
        var config = SoundscapeMappingBuilder.ConfigSnapshot()
        config.mode = .expression
        config.autoEvolveHarmony = false
        config.synthVoices[2].enabled = true
        config.gestureMapping.smileTarget = .filterCutoff
        config.gestureMapping.soundDestinations[.smile] = .sound3

        var expression = ExpressionState()
        expression.detected = true
        expression.faceTracked = true
        expression.source = .frontTrueDepth
        expression.smileAmount = 0.9

        let routed = SoundscapeMappingBuilder.buildControlPacket(
            config: config,
            motion: MotionAnalysisSnapshot(),
            hands: HandTrackingSnapshot(),
            orchestraVoices: [],
            expression: expression,
            sessionElapsed: 0.05,
            impulseID: 1
        )
        XCTAssertGreaterThan(routed.packet.voice2.cutoffHz, routed.packet.voice1.cutoffHz * 2)

        config.arpeggiator.enabled = true
        config.arpeggiator.pattern = .up
        config.arpeggiator.soundDestination = .sound3
        config.arpeggiator.noteCount = 1
        let singleNoteFirst = SoundscapeMappingBuilder.buildControlPacket(
            config: config,
            motion: MotionAnalysisSnapshot(),
            hands: HandTrackingSnapshot(),
            orchestraVoices: [],
            expression: expression,
            sessionElapsed: 0.05,
            impulseID: 2
        ).packet
        let singleNoteLater = SoundscapeMappingBuilder.buildControlPacket(
            config: config,
            motion: MotionAnalysisSnapshot(),
            hands: HandTrackingSnapshot(),
            orchestraVoices: [],
            expression: expression,
            sessionElapsed: 0.35,
            impulseID: 3
        ).packet
        XCTAssertEqual(singleNoteFirst.voice2.frequencyHz, singleNoteLater.voice2.frequencyHz, accuracy: 0.01)

        config.arpeggiator.noteCount = 2
        let firstStep = SoundscapeMappingBuilder.buildControlPacket(
            config: config,
            motion: MotionAnalysisSnapshot(),
            hands: HandTrackingSnapshot(),
            orchestraVoices: [],
            expression: expression,
            sessionElapsed: 0.05,
            impulseID: 4
        ).packet
        let secondStep = SoundscapeMappingBuilder.buildControlPacket(
            config: config,
            motion: MotionAnalysisSnapshot(),
            hands: HandTrackingSnapshot(),
            orchestraVoices: [],
            expression: expression,
            sessionElapsed: 0.35,
            impulseID: 5
        ).packet

        XCTAssertEqual(firstStep.voice0.frequencyHz, secondStep.voice0.frequencyHz, accuracy: 0.01)
        XCTAssertNotEqual(firstStep.voice2.frequencyHz, secondStep.voice2.frequencyHz)
    }

    func testExpressionVoicesUseIndependentSoundsGatesAndMagicArpeggiation() {
        var config = SoundscapeMappingBuilder.ConfigSnapshot()
        config.mode = .expression
        config.autoEvolveHarmony = false
        config.synthVoices[0].engine = .ambientPad
		config.synthVoices[0].magicArpeggiatorEnabled = true
        config.synthVoices[0].expressionGate = .leftEye
        config.synthVoices[0].expressionGateWhenAbove = true
        config.synthVoices[0].expressionGateThreshold = 0.6
        config.synthVoices[1].enabled = true
        config.synthVoices[1].engine = .physicalModeling
        config.synthVoices[1].expressionGate = .leftEye
        config.synthVoices[1].expressionGateWhenAbove = false
        config.synthVoices[1].expressionGateThreshold = 0.4
        config.synthVoices[2].enabled = false
        config.synthVoices[3].enabled = false
        config.arpeggiator.enabled = true
        config.arpeggiator.interplayEnabled = true

        var expression = ExpressionState()
        expression.detected = true
        expression.faceTracked = true
        expression.leftEyeOpenness = 0.9
        expression.eyesTracked = true
        let hands = HandTrackingSnapshot(
            primaryHand: TrackedHandState(detected: true, distanceMeters: 0.3, heightNormalized: 0.8),
            hands: [TrackedHandState(detected: true, distanceMeters: 0.3, heightNormalized: 0.8)],
            handCount: 1
        )
        let openOutput = SoundscapeMappingBuilder.buildControlPacket(
            config: config,
            motion: MotionAnalysisSnapshot(),
            hands: hands,
            orchestraVoices: [],
            expression: expression,
            sessionElapsed: 0.3,
            impulseID: 1
        )
        XCTAssertTrue(openOutput.packet.voice0.active)
        XCTAssertFalse(openOutput.packet.voice1.active)
        XCTAssertEqual(openOutput.packet.voice0.engine.rawValue, SynthEngineType.ambientPad.rawValue)
        XCTAssertNotNil(openOutput.arpeggiatorFrequencyHz)
        XCTAssertFalse(openOutput.packet.voice7.active, "Face voices should carry Magic without adding an extra sound")
        XCTAssertFalse(openOutput.packet.voice4.active, "Face mode should not add unselected hand sounds")

        expression.leftEyeOpenness = 0.1
        let closedOutput = SoundscapeMappingBuilder.buildControlPacket(
            config: config,
            motion: MotionAnalysisSnapshot(),
            hands: hands,
            orchestraVoices: [],
            expression: expression,
            sessionElapsed: 0.3,
            impulseID: 2
        )
        XCTAssertFalse(closedOutput.packet.voice0.active)
        XCTAssertTrue(closedOutput.packet.voice1.active)
        XCTAssertEqual(closedOutput.packet.voice1.engine.rawValue, SynthEngineType.physicalModeling.rawValue)
    }

    func testMagicArpeggiatorOnlyRunsOnVoicesMarkedForMagic() {
        var config = SoundscapeMappingBuilder.ConfigSnapshot()
        config.mode = .expression
        config.autoEvolveHarmony = false
        config.arpeggiator.enabled = true
        config.arpeggiator.pattern = .up
        config.arpeggiator.noteCount = 3
        config.arpeggiator.interplayEnabled = false
        config.synthVoices[0].magicArpeggiatorEnabled = true
        config.synthVoices[1].magicArpeggiatorEnabled = false

        var expression = ExpressionState()
        expression.detected = true
        expression.faceTracked = true
        let hands = HandTrackingSnapshot()
        let first = SoundscapeMappingBuilder.buildControlPacket(
            config: config,
            motion: MotionAnalysisSnapshot(),
            hands: hands,
            orchestraVoices: [],
            expression: expression,
            sessionElapsed: 0.05,
            impulseID: 1
        ).packet
        let later = SoundscapeMappingBuilder.buildControlPacket(
            config: config,
            motion: MotionAnalysisSnapshot(),
            hands: hands,
            orchestraVoices: [],
            expression: expression,
            sessionElapsed: 0.25,
            impulseID: 2
        ).packet

        XCTAssertNotEqual(first.voice0.frequencyHz, later.voice0.frequencyHz)
        XCTAssertEqual(first.voice1.frequencyHz, later.voice1.frequencyHz, accuracy: 0.01)
    }

    func testEyeOpennessCanBendTheDefaultFaceVoicePitch() {
        var config = SoundscapeMappingBuilder.ConfigSnapshot()
        config.mode = .expression
        config.autoEvolveHarmony = false
        let openEyes = ExpressionState(
            detected: true,
            faceTracked: true,
            eyeOpenness: 0.9,
            leftEyeOpenness: 0.9,
            rightEyeOpenness: 0.9,
            eyesTracked: true
        )
        let closedEyes = ExpressionState(
            detected: true,
            faceTracked: true,
            eyeOpenness: 0.1,
            leftEyeOpenness: 0.1,
            rightEyeOpenness: 0.1,
            eyesTracked: true
        )

        let openOutput = SoundscapeMappingBuilder.buildControlPacket(
            config: config,
            motion: MotionAnalysisSnapshot(),
            hands: HandTrackingSnapshot(),
            orchestraVoices: [],
            expression: openEyes,
            impulseID: 1
        )
        let closedOutput = SoundscapeMappingBuilder.buildControlPacket(
            config: config,
            motion: MotionAnalysisSnapshot(),
            hands: HandTrackingSnapshot(),
            orchestraVoices: [],
            expression: closedEyes,
            impulseID: 2
        )

        XCTAssertTrue(openOutput.packet.voice0.active && closedOutput.packet.voice0.active)
        XCTAssertGreaterThan(openOutput.packet.voice0.frequencyHz, closedOutput.packet.voice0.frequencyHz)
    }

    func testFourHandAutoDetectControlsFourSweepingChannelsAndFaceHarmony() {
        var cfg = SoundscapeMappingBuilder.ConfigSnapshot()
        cfg.mode = .dualHandTheremin
        cfg.handChannelCount = 4
        cfg.useFrontTrueDepthForHands = true
        cfg.autoEvolveHarmony = true
        cfg.thereminNearMeters = 0.06
        cfg.thereminFarMeters = 0.36

        let fourHands: [TrackedHandState] = [
            TrackedHandState(slotIndex: 0, detected: true, screenPosition: SIMD2<Float>(0.12, 0.70), distanceMeters: 0.30, heightNormalized: 0.30, velocity: 0.3, acceleration: 1.0, pinchOpenness: 0.4),
            TrackedHandState(slotIndex: 1, detected: true, screenPosition: SIMD2<Float>(0.38, 0.45), distanceMeters: 0.24, heightNormalized: 0.55, velocity: 0.5, acceleration: 1.4, pinchOpenness: 0.6),
            TrackedHandState(slotIndex: 2, detected: true, screenPosition: SIMD2<Float>(0.64, 0.30), distanceMeters: 0.18, heightNormalized: 0.70, velocity: 0.8, acceleration: 2.0, pinchOpenness: 0.7),
            TrackedHandState(slotIndex: 3, detected: true, screenPosition: SIMD2<Float>(0.88, 0.20), distanceMeters: 0.12, heightNormalized: 0.80, velocity: 1.1, acceleration: 2.5, pinchOpenness: 0.9)
        ]

        let snapshot = HandTrackingSnapshot(
            primaryHand: fourHands[3],
            secondaryHand: fourHands[0],
            hands: fourHands,
            handCount: 4,
            usedDepthFallback: false
        )

        let smilingExpr = ExpressionState(
            detected: true,
            source: .frontTrueDepth,
            smileAmount: 0.80,
            frownAmount: 0.0,
            mouthOpenAmount: 0.75,
            browRaiseAmount: 0.2,
            headTilt: 0.0,
            distanceMeters: 0.45,
            armSpread: 0,
            armHeight: 0.5,
            bodyEnergy: 0.5,
            moodLabel: "Joyful Chorus · Major"
        )

        let out = SoundscapeMappingBuilder.buildControlPacket(
            config: cfg,
            motion: MotionAnalysisSnapshot(),
            hands: snapshot,
            orchestraVoices: [],
            expression: smilingExpr,
            sessionElapsed: 0,
            impulseID: 7
        )

        XCTAssertTrue(out.chordName.contains("maj"), "TrueDepth smile during 4-hand performance should select Major harmony")
        XCTAssertTrue(out.packet.voice0.active && out.packet.voice1.active && out.packet.voice2.active && out.packet.voice3.active,
                      "All 4 auto-detected hands must drive 4 simultaneous synth channels")
        XCTAssertFalse(out.packet.voice4.active, "Hand mode should only produce the selected hand channels")
        XCTAssertEqual(out.packet.voice0.engine, SynthEngineType.ambientPad)
        XCTAssertEqual(out.packet.voice1.engine, SynthEngineType.choir)
        XCTAssertEqual(out.packet.voice2.engine, SynthEngineType.wavetable)
        XCTAssertEqual(out.packet.voice3.engine, SynthEngineType.granularSynth)
        XCTAssertLessThan(out.packet.voice0.pan, -0.35, "Left-most hand should pan left")
        XCTAssertGreaterThan(out.packet.voice3.pan, 0.35, "Right-most hand should pan right")

        cfg.handChannelCount = 2
        let twoChannelOut = SoundscapeMappingBuilder.buildControlPacket(
            config: cfg,
            motion: MotionAnalysisSnapshot(),
            hands: snapshot,
            orchestraVoices: [],
            expression: smilingExpr,
            sessionElapsed: 0,
            impulseID: 8
        )
        XCTAssertTrue(twoChannelOut.packet.voice0.active && twoChannelOut.packet.voice1.active)
        XCTAssertFalse(twoChannelOut.packet.voice2.active || twoChannelOut.packet.voice3.active,
                       "The selected channel count should limit active hand instruments")

        let dsp = MultiVoiceSoundscapeDSP(sampleRate: 44100.0)
        dsp.updateControl(out.packet)
        let frameCount = 2048
        var left = [Float](repeating: 0, count: frameCount)
        var right = [Float](repeating: 0, count: frameCount)
        left.withUnsafeMutableBufferPointer { lPtr in
            right.withUnsafeMutableBufferPointer { rPtr in
                dsp.render(frameCount: frameCount, left: lPtr.baseAddress!, right: rPtr.baseAddress!)
            }
        }
        let peak = max(left.map { abs($0) }.max() ?? 0, right.map { abs($0) }.max() ?? 0)
        XCTAssertGreaterThan(peak, 0.02, "4-hand multi-channel mix must produce clear audio output")
        XCTAssertLessThanOrEqual(peak, 1.0, "4-hand multi-channel mix must stay bounded without clipping")
    }

    func testBodyPoseAngleCalculationAndStanceClassification() {
        // Wide Wings / T-pose: arms extended horizontally (~90 deg from body, straight elbows ~180 deg)
        let wingsSkeleton = BodySkeletonJoints(
            neck: SIMD2<Float>(0.50, 0.25),
            root: SIMD2<Float>(0.50, 0.65),
            leftShoulder: SIMD2<Float>(0.42, 0.30),
            leftElbow: SIMD2<Float>(0.25, 0.30),
            leftWrist: SIMD2<Float>(0.10, 0.30),
            leftHip: SIMD2<Float>(0.44, 0.65),
            rightShoulder: SIMD2<Float>(0.58, 0.30),
            rightElbow: SIMD2<Float>(0.75, 0.30),
            rightWrist: SIMD2<Float>(0.90, 0.30),
            rightHip: SIMD2<Float>(0.56, 0.65)
        )
        let wings = ExpressionTracker.computeBodyAngles(skeleton: wingsSkeleton)
        XCTAssertTrue(wings.valid)
        XCTAssertEqual(wings.leftArmToBodyDeg, 90.0, accuracy: 8.0)
        XCTAssertEqual(wings.rightArmToBodyDeg, 90.0, accuracy: 8.0)
        XCTAssertEqual(wings.leftElbowBendDeg, 180.0, accuracy: 5.0)
        XCTAssertEqual(wings.stance, .wideWings)

        // Skyward Lift: arms raised upward (~150-180 deg from downward torso)
        let skySkeleton = BodySkeletonJoints(
            leftShoulder: SIMD2<Float>(0.42, 0.45),
            leftElbow: SIMD2<Float>(0.36, 0.28),
            leftWrist: SIMD2<Float>(0.32, 0.14),
            leftHip: SIMD2<Float>(0.44, 0.78),
            rightShoulder: SIMD2<Float>(0.58, 0.45),
            rightElbow: SIMD2<Float>(0.64, 0.28),
            rightWrist: SIMD2<Float>(0.68, 0.14),
            rightHip: SIMD2<Float>(0.56, 0.78)
        )
        let sky = ExpressionTracker.computeBodyAngles(skeleton: skySkeleton)
        XCTAssertGreaterThan(sky.leftArmToBodyDeg, 140.0)
        XCTAssertEqual(sky.stance, .skyward)

        // Conductor bent elbows (~90 deg elbow bend)
        let conductorSkeleton = BodySkeletonJoints(
            leftShoulder: SIMD2<Float>(0.42, 0.40),
            leftElbow: SIMD2<Float>(0.28, 0.48),
            leftWrist: SIMD2<Float>(0.28, 0.30),
            leftHip: SIMD2<Float>(0.44, 0.75),
            rightShoulder: SIMD2<Float>(0.58, 0.40),
            rightElbow: SIMD2<Float>(0.72, 0.48),
            rightWrist: SIMD2<Float>(0.72, 0.30),
            rightHip: SIMD2<Float>(0.56, 0.75)
        )
        let conductor = ExpressionTracker.computeBodyAngles(skeleton: conductorSkeleton)
        XCTAssertLessThan(conductor.leftElbowBendDeg, 105.0)
        XCTAssertEqual(conductor.stance, .conductor)
    }

    func testDirectionalSwishSweepsStereoPanLeftToRightAndRightToLeft() {
        func measureSwishStart(direction: Float) -> (leftStart: Float, rightStart: Float, leftEnd: Float, rightEnd: Float) {
            let dsp = MultiVoiceSoundscapeDSP(sampleRate: 44100.0)
            var packet = DSPControlPacket()
            packet.bypassEffectsForRawMode = true
            packet.masterGain = 0.9
            packet.swishID = 42
            packet.swishDirection = direction
            packet.swishIntensity = 0.95
            packet.swishBaseFreqHz = 360.0
            dsp.updateControl(packet)

            // Total duration ~0.34s (~15,000 samples); measure early half vs late half RMS
            let total = 14000
            var left = [Float](repeating: 0, count: total)
            var right = [Float](repeating: 0, count: total)
            left.withUnsafeMutableBufferPointer { lPtr in
                right.withUnsafeMutableBufferPointer { rPtr in
                    dsp.render(frameCount: total, left: lPtr.baseAddress!, right: rPtr.baseAddress!)
                }
            }

            func rms(_ slice: ArraySlice<Float>) -> Float {
                let s = slice.reduce(Float(0)) { $0 + $1 * $1 }
                return sqrtf(s / Float(max(1, slice.count)))
            }
            return (
                rms(left[400..<4500]),
                rms(right[400..<4500]),
                rms(left[9000..<13500]),
                rms(right[9000..<13500])
            )
        }

        let lr = measureSwishStart(direction: 1.0)
        XCTAssertGreaterThan(lr.leftStart, lr.rightStart * 1.4, "Left->Right swish must start louder in Left ear")
        XCTAssertGreaterThan(lr.rightEnd, lr.leftEnd * 1.4, "Left->Right swish must finish louder in Right ear")

        let rl = measureSwishStart(direction: -1.0)
        XCTAssertGreaterThan(rl.rightStart, rl.leftStart * 1.4, "Right->Left swish must start louder in Right ear")
        XCTAssertGreaterThan(rl.leftEnd, rl.rightEnd * 1.4, "Right->Left swish must finish louder in Left ear")
    }

    func testArpeggiatorCyclesChordNotesWithSweepingFilter() {
        let arp = ArpeggiatorConfig(
            enabled: true,
            pattern: .shimmer,
            bpm: 120.0,
            engine: .analogSynth,
            volume: 0.7,
            filterSweepRateHz: 0.5,
            filterSweepDepth: 0.9,
            filterResonance: 0.65
        )
        let chord = HarmonicProgressionEngine.currentChord(
            at: 0,
            autoEvolve: false,
            mood: .brightMajor,
            baseRoot: 0,
            lockedScale: .major
        )

        var seenFreqs = Set<Int>()
        var minCut: Float = .greatestFiniteMagnitude
        var maxCut: Float = 0

        for step in 0..<16 {
            let t = Double(step) * 0.125 // 8th/16th steps across 2 seconds (full 0.5 Hz sweep)
            let eval = ArpeggiatorEngine.evaluate(
                at: t,
                config: arp,
                chord: chord,
                motionMod: 0.25,
                elbowSharpness: 0.3
            )
            seenFreqs.insert(Int(eval.frequencyHz.rounded()))
            minCut = min(minCut, eval.cutoffHz)
            maxCut = max(maxCut, eval.cutoffHz)
        }

        XCTAssertGreaterThanOrEqual(seenFreqs.count, 3, "Arpeggiator must step across multiple chord tones")
        XCTAssertGreaterThan(maxCut, minCut * 2.5, "Sweep filter cutoff must span a wide musical range")

        var cfg = SoundscapeMappingBuilder.ConfigSnapshot()
        cfg.mode = .motionSonification
        cfg.sonificationStyle = .musical
        cfg.arpeggiator = arp

        let out = SoundscapeMappingBuilder.buildControlPacket(
            config: cfg,
            motion: MotionAnalysisSnapshot(),
            hands: HandTrackingSnapshot(),
            orchestraVoices: [],
            sessionElapsed: 0.35,
            impulseID: 1
        )
        XCTAssertTrue(out.packet.voice7.active, "Voice 7 should host the sweeping-filter arpeggiator when enabled")
        XCTAssertGreaterThan(out.packet.voice7.resonance, 0.5)
    }

    func testVoiceInterplayStaggersEnabledInstrumentPatterns() {
        var config = SoundscapeMappingBuilder.ConfigSnapshot()
        config.mode = .theremin
        config.scale = .chromatic
        config.autoEvolveHarmony = false
        config.arpeggiator.enabled = true
        config.arpeggiator.interplayEnabled = true
        config.synthVoices[1].enabled = true

        let hand = TrackedHandState(detected: true, distanceMeters: 0.42, heightNormalized: 0.7)
        let output = SoundscapeMappingBuilder.buildControlPacket(
            config: config,
            motion: MotionAnalysisSnapshot(),
            hands: HandTrackingSnapshot(primaryHand: hand, handCount: 1),
            orchestraVoices: [],
            sessionElapsed: 0.15,
            impulseID: 1
        )

        XCTAssertTrue(output.packet.voice0.active && output.packet.voice1.active)
        XCTAssertNotEqual(output.packet.voice0.frequencyHz, output.packet.voice1.frequencyHz,
                          "Interplay should distribute different voice patterns across the chord")
    }

    func testEchoEffectAndDistinctSynthAuditionAndReachHeight() {
        let dsp = MultiVoiceSoundscapeDSP(sampleRate: 44100)
        var fx = AudioEffectsRack()
        fx.echo = AudioEffectSlot(enabled: true, amount: 0.85, motionMod: 0.5)
        fx.delay.enabled = false
        fx.reverb.enabled = false

        var packet = DSPControlPacket()
        packet.effects = fx
        packet.voice0.active = true
        packet.voice0.engine = .choir
        packet.voice0.frequencyHz = 440
        packet.voice0.gain = 0.75
        packet.voice0.timbre = 0.45
        dsp.updateControl(packet)

        var left = [Float](repeating: 0, count: 2048)
        var right = [Float](repeating: 0, count: 2048)
        for _ in 0..<8 {
            dsp.render(frameCount: 2048, left: &left, right: &right)
        }
        // Cut dry voice and render past 0.34s to verify Echo wet tail keeps ringing
        packet.voice0.active = false
        packet.voice0.gain = 0.0
        dsp.updateControl(packet)

        var echoEnergy: Float = 0
        for _ in 0..<8 {
            dsp.render(frameCount: 2048, left: &left, right: &right)
            for s in 0..<2048 {
                XCTAssertTrue(left[s].isFinite && right[s].isFinite)
                echoEnergy += abs(left[s]) + abs(right[s])
            }
        }
        XCTAssertGreaterThan(echoEnergy, 0.5, "Multi-tap Echo should produce audible stereo repeats after dry note stops")

        // Verify Person reachHeight low vs high spans multi-octave range
        var cfg = SoundscapeMappingBuilder.ConfigSnapshot()
        cfg.mode = .expression
        cfg.selectedEngine = .bell
        cfg.auditionEngine = .choir

        let lowReach = ExpressionState(detected: true, source: .rearPerson, reachHeight: 0.05, horizontalPos: -0.8, bodyEnergy: 0.4)
        let highReach = ExpressionState(detected: true, source: .rearPerson, reachHeight: 0.95, horizontalPos: 0.8, bodyEnergy: 0.4)

        let outLow = SoundscapeMappingBuilder.buildControlPacket(config: cfg, motion: MotionAnalysisSnapshot(), hands: HandTrackingSnapshot(), orchestraVoices: [], expression: lowReach, impulseID: 1)
        let outHigh = SoundscapeMappingBuilder.buildControlPacket(config: cfg, motion: MotionAnalysisSnapshot(), hands: HandTrackingSnapshot(), orchestraVoices: [], expression: highReach, impulseID: 2)

        XCTAssertTrue(outLow.packet.voice6.active && outLow.packet.voice6.engine == .choir, "Voice 6 should host audition preview when selected")
        XCTAssertGreaterThan(outHigh.packet.voice1.frequencyHz, outLow.packet.voice1.frequencyHz * 2.5, "Reaching high vs crouch low should lift Person pitch across octaves")
        XCTAssertGreaterThan(outHigh.packet.voice1.cutoffHz, outLow.packet.voice1.cutoffHz * 2.0, "Sweeping Left->Right should sweep filter cutoff open")

        cfg.auditionVoiceIndex = 2
        cfg.isMuted = true
        let selectedVoicePreview = SoundscapeMappingBuilder.buildControlPacket(
            config: cfg,
            motion: MotionAnalysisSnapshot(),
            hands: HandTrackingSnapshot(),
            orchestraVoices: [],
            expression: lowReach,
            impulseID: 3
        )
        XCTAssertTrue(selectedVoicePreview.packet.voice2.active)
        XCTAssertEqual(selectedVoicePreview.packet.voice2.engine, .choir)
        XCTAssertFalse(selectedVoicePreview.packet.isMuted, "Explicit audition should play briefly even while output is paused")
    }

    func testTrueDepthFaceUpdatesExpireAfterTheTrackerStalls() {
        XCTAssertFalse(
            ExpressionTracker.faceUpdateIsStale(lastUpdate: 10, now: 10.44, timeout: 0.45),
            "Recent TrueDepth updates should remain live"
        )
        XCTAssertTrue(
            ExpressionTracker.faceUpdateIsStale(lastUpdate: 10, now: 10.46, timeout: 0.45),
            "Stopped TrueDepth updates should not leave a frozen expression active"
        )
    }

    func testMIDIMappingRuleShapingAndBipolarDeadzone() {
        var rule = MIDIMappingRule(
            source: .smile,
            outputType: .cc,
            channel: 1,
            midiNumber: 74,
            scale: 1.0,
            inverted: false,
            curve: .exponential,
            deadZone: 0.10,
            minValue: 0.2,
            maxValue: 0.8
        )
        XCTAssertEqual(rule.shape(rawValue: 0.05, isBipolar: false), 0.2, accuracy: 0.001)
        XCTAssertEqual(rule.shape(rawValue: 1.0, isBipolar: false), 0.8, accuracy: 0.001)
        rule.inverted = true
        XCTAssertEqual(rule.shape(rawValue: 1.0, isBipolar: false), 0.2, accuracy: 0.001)

        let yawRule = MIDIMappingRule(
            source: .headYaw,
            outputType: .pitchBend,
            curve: .linear,
            deadZone: 0.1,
            minValue: 0.0,
            maxValue: 1.0
        )
        XCTAssertEqual(yawRule.shape(rawValue: 0.05, isBipolar: true), 0.5, accuracy: 0.001)
        XCTAssertEqual(yawRule.shape(rawValue: 1.0, isBipolar: true), 1.0, accuracy: 0.001)
        XCTAssertEqual(yawRule.shape(rawValue: -1.0, isBipolar: true), 0.0, accuracy: 0.001)
    }

    func testOSCChangeDetectionSuppressesRepeatedUnchangedValues() {
        XCTAssertTrue(ExternalOutputBridge.shouldEmitOSC(newValue: 0.50, lastValue: nil, deadband: 0.015))
        XCTAssertFalse(ExternalOutputBridge.shouldEmitOSC(newValue: 0.505, lastValue: 0.50, deadband: 0.015))
        XCTAssertTrue(ExternalOutputBridge.shouldEmitOSC(newValue: 0.52, lastValue: 0.50, deadband: 0.015))
    }

    func testNeutralExpressionStartsWithLowCutoffAndLowResonance() {
        var cfg = SoundscapeMappingBuilder.ConfigSnapshot()
        cfg.mode = .expression
        cfg.autoEvolveHarmony = false
        let neutral = ExpressionState(detected: true, faceTracked: true, source: .frontTrueDepth)
        let out = SoundscapeMappingBuilder.buildControlPacket(
            config: cfg,
            motion: MotionAnalysisSnapshot(),
            hands: HandTrackingSnapshot(),
            orchestraVoices: [],
            expression: neutral,
            impulseID: 1
        )
        XCTAssertLessThan(out.packet.voice0.cutoffHz, 400.0)
        XCTAssertLessThan(out.packet.voice1.cutoffHz, 400.0)
        XCTAssertLessThan(out.packet.voice0.resonance, 0.15)
        XCTAssertLessThan(out.packet.voice1.resonance, 0.15)
    }

    func testAcidAndEvolvingArpeggiatorMultiOctaveAndSlides() {
        var cfg = ArpeggiatorConfig()
        cfg.enabled = true
        cfg.bpm = 136
        cfg.pattern = .acid303
        cfg.octaveSpan = 3
        cfg.noteCount = 5
        cfg.acidSlideEnabled = true
        cfg.filterCutoffHz = 550
        cfg.filterResonance = 0.50

        let chord = ChordVoicing(name: "Cm9", rootSemitone: 0, chordIntervals: [0, 3, 7, 10, 14], scale: .minor, mood: .deepMinor)
        var minFreq: Float = 99999
        var maxFreq: Float = 0
        var sawSlide = false
        var sawAccent = false

        let stepDur = 60.0 / (136.0 * 4.0)
        for s in 0..<16 {
            let eval = ArpeggiatorEngine.evaluateStep(at: Double(s) * stepDur + 0.01, config: cfg, chord: chord)
            minFreq = min(minFreq, eval.frequencyHz)
            maxFreq = max(maxFreq, eval.frequencyHz)
            if eval.isSlide { sawSlide = true }
            if eval.isAccent {
                sawAccent = true
                XCTAssertGreaterThan(eval.resonance, cfg.filterResonance)
            }
        }
        XCTAssertGreaterThan(maxFreq / max(1, minFreq), 1.9, "Acid arp should span multiple octaves")
        XCTAssertTrue(sawSlide)
        XCTAssertTrue(sawAccent)

        cfg.pattern = .evolvingLead
        cfg.evolveAmount = 0.9
        let bar0 = ArpeggiatorEngine.evaluateStep(at: 0.01, config: cfg, chord: chord)
        let bar1 = ArpeggiatorEngine.evaluateStep(at: 16.0 * stepDur + 0.01, config: cfg, chord: chord)
        XCTAssertNotEqual(bar0.frequencyHz, bar1.frequencyHz, "Evolving EDM arp should mutate across bars")
    }

    func testQuantizedMIDINoteLocksToScaleWithHysteresis() {
        XCTAssertEqual(ExternalOutputBridge.midiNoteName(60), "C4")
        let note = ExternalOutputBridge.quantizedMIDINote(value: 0.5, low: 48, high: 72, scale: .pentatonic, previous: nil)
        let pentatonicPitchClasses: Set<Int> = [0, 2, 4, 7, 9]
        XCTAssertTrue(pentatonicPitchClasses.contains(Int(note) % 12))
    }

    func testUpgradedSupersawAndSpaceyEchoReverbStayFinite() {
        let dsp = MultiVoiceSoundscapeDSP(sampleRate: 44100.0)
        var packet = DSPControlPacket()
        packet.effects = .musicalDefault
        packet.voice0 = VoiceControlTarget(active: true, engine: .analogSynth, frequencyHz: 220, gain: 0.75, cutoffHz: 900, resonance: 0.45, timbre: 0.65, impulseID: 1, impulseStrength: 0.9)
        dsp.updateControl(packet)

        var left = [Float](repeating: 0, count: 1024)
        var right = [Float](repeating: 0, count: 1024)
        for _ in 0..<8 {
            left.withUnsafeMutableBufferPointer { lb in
                right.withUnsafeMutableBufferPointer { rb in
                    dsp.render(frameCount: 1024, left: lb.baseAddress!, right: rb.baseAddress!)
                }
            }
        }
        XCTAssertTrue(left.allSatisfy(\.isFinite) && right.allSatisfy(\.isFinite))
        XCTAssertGreaterThan(left.map(abs).max() ?? 0, 0.01)
    }

    func testSurgeXTOSCEncodingMatchesOfficialSpec() {
        let noteOn = ExternalOutputBridge.surgeOSCPacket(forMIDI: [0x90, 60, 100])
        XCTAssertEqual(noteOn?.address, "/mnote")
        XCTAssertEqual(noteOn?.floats, [60.0, 100.0])

        let cc = ExternalOutputBridge.surgeOSCPacket(forMIDI: [0xB0, 74, 96])
        XCTAssertEqual(cc?.address, "/cc")
        XCTAssertEqual(cc?.floats, [0.0, 74.0, 96.0])

        let bend = ExternalOutputBridge.surgeOSCPacket(forMIDI: [0xE0, 0, 64])
        XCTAssertEqual(bend?.address, "/pbend")
        XCTAssertEqual(bend?.floats.first, 0.0)
        XCTAssertEqual(bend?.floats.last ?? 1.0, 0.0, accuracy: 0.01)
    }
}
