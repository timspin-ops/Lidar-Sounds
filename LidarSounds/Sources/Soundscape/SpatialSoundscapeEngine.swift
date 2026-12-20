import ARKit
import AVFoundation
import Combine
import CoreMotion
import Foundation
import UIKit
import Vision
import simd

// MARK: - Testable Mapping Builder (All 6 Modes + Evolving Harmony + Expression)

enum SoundscapeMappingBuilder {
    struct ConfigSnapshot: Sendable {
        var mode: SoundscapeMode = .motionSonification
        var lidarTracksDistance: Bool = false
        var sonificationStyle: SonificationStyle = .musical
        var selectedEngine: SynthEngineType = .analogSynth
        var scale: MusicalScale = .pentatonic
        var rootSemitone: Int = 0
        var customPitchClasses: Set<Int> = [0, 2, 4, 7, 9]
        var pitchQuantizeAmount: Float = 0
        var thereminNearMeters: Float = 0.20
        var thereminFarMeters: Float = 0.85
        var thereminMinFrequencyHz: Float = 110
        var thereminResonance: Float = 0.08
        var motionSmoothing: Float = 0.84
        var trackingSmoothing: Float = 0.68
        var sensorResponseRate: SensorResponseRate = .medium
        var closerRaisesPitch: Bool = true
        var holdHandWhenLost: Bool = false
        var handChannelCount: Int = 2
        var autoEvolveHarmony: Bool = true
        var expressionCameraSource: ExpressionCameraSource = .frontTrueDepth
        var useFrontTrueDepthForHands: Bool = true
        var handChannels: [HandChannelConfig] = HandChannelConfig.defaultChannels
        var synthVoices: [SynthVoiceConfig] = SynthVoiceConfig.defaultVoices
        var harmonyEnabled: Bool = true
        var layers: [SoundscapeLayerConfig] = SoundscapeLayerConfig.defaultLayers
        var effects: AudioEffectsRack = .musicalDefault
        var arpeggiator = ArpeggiatorConfig()
        var swishEnabled: Bool = false
        var gestureMapping = GestureMappingConfig()
        var trackAllExpressions: Bool = true
        var expressionPitchMonitor: Bool = false
        var expressionMonitorControl: ExpressionControl = .smile
        var useFrontTrueDepthGlobal: Bool = true
        var isUpsideDown: Bool = false
        var auditionEngine: SynthEngineType? = nil
        var auditionVoiceIndex: Int = 6
        var isMuted: Bool = false
    }

    private struct GestureModState {
        var pitchBias: Float = 0
        var cutoffHz: Float
        var gain: Float
        var resonance: Float
        var vibrato: Float
        var echoAmt: Float
        var reverbAmt: Float
        var arpSpeedNorm: Float? = nil
        var engineOverride: SynthEngineType? = nil
        var keyShiftSemitones: Int = 0
        var expressionAmount: Float = 0.5
    }

    private struct RoutedGestureChange {
        let control: ExpressionControl
        let target: GestureEffectTarget
        let value: Float
        let destination: SoundDestination
    }

    private static func applyRoutedGestureTarget(
        _ target: GestureEffectTarget,
        value: Float,
        control: ExpressionControl,
        mapping: GestureMappingConfig,
        mod: inout GestureModState,
        routedChanges: inout [RoutedGestureChange]
    ) {
        let destination = mapping.soundDestination(for: control)
        if destination == .all {
            applyGestureTarget(target, value: value, mod: &mod)
        } else {
            routedChanges.removeAll { $0.control == control }
            routedChanges.append(RoutedGestureChange(control: control, target: target, value: value, destination: destination))
        }
    }

    private static func applyEyeOpennessTarget(
        _ expression: ExpressionState,
        mapping: GestureMappingConfig,
        mod: inout GestureModState,
        routedChanges: inout [RoutedGestureChange]
    ) {
        let leftTarget = mapping.effectiveLeftEyeTarget()
        let rightTarget = mapping.effectiveRightEyeTarget()
        let leftDestination = mapping.soundDestination(for: .leftEye)
        let rightDestination = mapping.soundDestination(for: .rightEye)
        if leftTarget == rightTarget && leftDestination == rightDestination {
            applyRoutedGestureTarget(
                leftTarget,
                value: (expression.leftEyeOpenness + expression.rightEyeOpenness) * 0.5,
                control: .leftEye,
                mapping: mapping,
                mod: &mod,
                routedChanges: &routedChanges
            )
        } else {
            applyRoutedGestureTarget(
                leftTarget,
                value: expression.leftEyeOpenness,
                control: .leftEye,
                mapping: mapping,
                mod: &mod,
                routedChanges: &routedChanges
            )
            applyRoutedGestureTarget(
                rightTarget,
                value: expression.rightEyeOpenness,
                control: .rightEye,
                mapping: mapping,
                mod: &mod,
                routedChanges: &routedChanges
            )
        }
    }

    private static func applyGestureTarget(
        _ target: GestureEffectTarget,
        value: Float,
        mod: inout GestureModState
    ) {
        let v = max(0, min(1, value))
        switch target {
        case .off:
            break
        case .pitch:
            mod.pitchBias += (v - 0.5) * 1.0
        case .expression:
            mod.expressionAmount = v
        case .filterCutoff:
            mod.cutoffHz = 180.0 + powf(v, 1.4) * 8200.0
        case .volume:
            mod.gain = max(0.08, min(0.95, 0.10 + v * 0.85))
        case .resonance:
            mod.resonance = max(0.06, min(0.84, 0.08 + v * 0.72))
        case .echo:
            mod.echoAmt = max(0.08, min(0.88, 0.08 + v * 0.80))
        case .reverb:
            mod.reverbAmt = max(0.12, min(0.92, 0.12 + v * 0.80))
        case .vibrato:
            mod.vibrato = max(mod.vibrato, v * 1.35)
        case .arpSpeed:
            mod.arpSpeedNorm = v
        case .synthEngine:
            let pool: [SynthEngineType] = [.analogSynth, .ambientPad, .physicalModeling, .granularSynth, .drone]
            let idx = min(pool.count - 1, max(0, Int(v * Float(pool.count) * 0.999)))
            mod.engineOverride = pool[idx]
        case .musicalKey:
            mod.keyShiftSemitones = Int(roundf(v * 11.0))
        }
    }

    private static func applyGestureTarget(
        _ target: GestureEffectTarget,
        value: Float,
        voice: inout VoiceControlTarget,
        effects: inout AudioEffectsRack
    ) {
        let v = max(0, min(1, value))
        switch target {
        case .off:
            break
        case .pitch:
            voice.frequencyHz *= powf(2.0, (v - 0.5) * 1.5)
        case .expression:
            voice.timbre = max(0.08, min(0.98, 0.15 + v * 0.78))
        case .filterCutoff:
            voice.cutoffHz = 180.0 + powf(v, 1.4) * 8200.0
        case .volume:
            voice.gain = max(0, min(1, voice.gain * (v * 2.0)))
        case .resonance:
            voice.resonance = max(0.06, min(0.84, 0.08 + v * 0.72))
        case .echo:
            effects.echo.amount = max(0.08, min(0.88, 0.08 + v * 0.80))
        case .reverb:
            effects.reverb.amount = max(0.12, min(0.92, 0.12 + v * 0.80))
        case .vibrato:
            voice.vibratoDepth = v * 1.35
        case .arpSpeed:
            break
        case .synthEngine:
            let pool: [SynthEngineType] = [.analogSynth, .ambientPad, .physicalModeling, .granularSynth, .drone]
            let idx = min(pool.count - 1, max(0, Int(v * Float(pool.count) * 0.999)))
            voice.engine = pool[idx]
        case .musicalKey:
            let semitones = Int(roundf(v * 11.0)) - 5
            voice.frequencyHz = MusicalPitchMapper.midiToFrequency(
                MusicalPitchMapper.frequencyToMIDI(voice.frequencyHz) + Float(semitones)
            )
        }
    }

    private static func routedArpeggiatorBPM(
        voiceIndex: Int,
        changes: [RoutedGestureChange]
    ) -> Float? {
        guard let change = changes.last(where: {
            $0.target == .arpSpeed && $0.destination.voiceIndex == Optional(voiceIndex)
        }) else { return nil }
        return 55.0 + max(0, min(1, change.value)) * 135.0
    }

    struct MappingOutput {
        let packet: DSPControlPacket
        let activeFrequencyHz: Float
        let activeNoteLabel: String
        let chordName: String
        let conductingLabel: String
        let arpeggiatorFrequencyHz: Float?
        let arpeggiatorStepID: UInt32?
    }

    static func normalizedHandDistance(
        _ distance: Float,
        near: Float,
        far: Float,
        closerRaisesPitch: Bool
    ) -> Float {
        let near = max(0.06, near)
        let far = max(near + 0.05, far)
        let closeness = max(0, min(1, (far - distance) / (far - near)))
        return closerRaisesPitch ? closeness : 1 - closeness
    }

    private static func arpDegree(for step: Int, pattern: ArpPattern, count: Int) -> Int {
        let count = max(1, count)
        switch pattern {
        case .up:
            return step % count
        case .down:
            return count - 1 - (step % count)
        case .upDown:
            let cycle = max(1, count * 2 - 2)
            let position = step % cycle
            return position < count ? position : cycle - position
        case .counterpoint:
            return [0, 2, 1, 3, 2, 4, 1, 3][step % 8] % count
        case .callAndResponse:
            return [0, 1, 3, 2, 4, 3, 1, 2][step % 8] % count
        case .shimmer:
            return [0, 2, 1, 3, 2, 0, 3, 1][step % 8] % count
        case .sparkle:
            return [0, 3, 1, 4, 2, 5, 3, 6][step % 8] % count
        case .acid303:
            return [0, 0, 5, 0, 2, 0, 7, 3, 0, 4, 5, 0, 2, 6, 4, 7][step % 16] % count
        case .tranceGate:
            return [0, 0, 2, 4, 0, 5, 2, 4, 1, 1, 3, 5, 2, 6, 4, 7][step % 16] % count
        case .technoRumble:
            return [0, 0, 0, 2, 0, 0, 3, 0, 0, 4, 0, 2, 0, 5, 3, 1][step % 16] % count
        case .polyrhythm:
            return ([0, 2, 4, 1, 5][step % 5] + [0, 3, 1, 5, 2, 6, 4][step % 7]) % count
        case .evolvingLead:
            return [0, 2, 4, 5, 3, 4, 6, 7, 2, 5, 4, 8, 6, 3, 5, 7][step % 16] % count
        case .acidBounce:
            return [0, 5, 2, 7, 0, 4, 6, 2, 1, 6, 3, 8, 0, 5, 7, 3][step % 16] % count
        case .spaceCascade:
            return [0, 2, 4, 6, 7, 5, 3, 8, 4, 6, 9, 7, 5, 8, 6, 10][step % 16] % count
        }
    }

    private static func expressionGateIsOpen(
        control: ExpressionControl?,
        whenAbove: Bool,
        threshold: Float,
        state: ExpressionState
    ) -> Bool {
        guard let control else { return true }
        guard state.detected else { return false }
        switch control {
        case .smile, .frown, .mouth, .leftBrow, .rightBrow, .leftEye, .rightEye:
            guard state.faceTracked else { return false }
            if (control == .leftEye || control == .rightEye) && !state.eyesTracked {
                return false
            }
        case .reach, .armSpread, .horizontal:
            guard state.bodyTracked else { return false }
        case .headTiltLeft, .headTiltRight:
            guard state.faceTracked || state.bodyTracked else { return false }
        }
        let value = state.value(for: control)
        return whenAbove ? value >= threshold : value <= threshold
    }

    private static func expressionGateIsOpen(for channel: HandChannelConfig, state: ExpressionState) -> Bool {
        expressionGateIsOpen(
            control: channel.expressionGate,
            whenAbove: channel.expressionGateWhenAbove,
            threshold: channel.expressionGateThreshold,
            state: state
        )
    }

    private static func expressionGateIsOpen(for voice: SynthVoiceConfig, state: ExpressionState) -> Bool {
        expressionGateIsOpen(
            control: voice.expressionGate,
            whenAbove: voice.expressionGateWhenAbove,
            threshold: voice.expressionGateThreshold,
            state: state
        )
    }

    private static func configuredVoiceFrequency(
        _ baseFrequencyHz: Float,
        voice: SynthVoiceConfig,
        chordIntervals: [Int],
        harmonyEnabled: Bool
    ) -> Float {
        let degree = min(max(0, voice.chordDegree), max(0, chordIntervals.count - 1))
        let chordOffset = harmonyEnabled && !chordIntervals.isEmpty ? chordIntervals[degree] : 0
        let octaveOffset = max(-3, min(3, voice.octaveOffset))
        return MusicalPitchMapper.midiToFrequency(
            MusicalPitchMapper.frequencyToMIDI(baseFrequencyHz) + Float(chordOffset + octaveOffset * 12)
        )
    }

    private static func arpeggiatedVoice(
        _ baseFrequencyHz: Float,
        voice: SynthVoiceConfig,
        voiceIndex: Int,
        config: ConfigSnapshot,
        chordIntervals: [Int],
        sessionElapsed: TimeInterval,
        bpmOverride: Float? = nil,
        motionMod: Float = 0,
        expressionMod: Float = 0
    ) -> (frequencyHz: Float, gainScale: Float, stepID: UInt32?, cutoffHz: Float?, resonance: Float?, glideRate: Float?, isAccent: Bool) {
        let useGlobal = config.arpeggiator.enabled
            && voice.magicArpeggiatorEnabled
            && config.arpeggiator.soundDestination.includes(voiceIndex: voiceIndex)
        guard (useGlobal || voice.arpeggiatorEnabled || bpmOverride != nil), !chordIntervals.isEmpty else {
            return (baseFrequencyHz, 1, nil, nil, nil, nil, false)
        }

        var arpCfg = config.arpeggiator
        arpCfg.acidSlideEnabled = false
        arpCfg.bpm = max(55, min(195, bpmOverride ?? (useGlobal ? config.arpeggiator.bpm : voice.arpeggiatorBPM)))
        if !useGlobal {
            arpCfg.pattern = voice.arpeggiatorPattern
            arpCfg.noteCount = chordIntervals.count
        }
        let interplay = useGlobal && config.arpeggiator.interplayEnabled
        let synthChord = ChordVoicing(
            name: "Arp",
            rootSemitone: 0,
            chordIntervals: chordIntervals,
            scale: config.scale,
            mood: .neutral
        )
        let stepEval = ArpeggiatorEngine.evaluateStep(
            at: sessionElapsed,
            config: arpCfg,
            chord: synthChord,
            voiceIndex: voiceIndex,
            interplay: interplay,
            motionMod: motionMod,
            expressionMod: expressionMod
        )
        let refOctave = voiceIndex == 0 ? 2 : 3
        let refBase = HarmonicProgressionEngine.chordFrequency(chord: synthChord, degreeIndex: 0, octave: refOctave)
        let semiDelta = MusicalPitchMapper.frequencyToMIDI(stepEval.frequencyHz) - MusicalPitchMapper.frequencyToMIDI(refBase)
        let frequencyHz = MusicalPitchMapper.midiToFrequency(
            MusicalPitchMapper.frequencyToMIDI(baseFrequencyHz) + semiDelta
        )
        let stepID = stepEval.stepIndex &+ UInt32(voiceIndex * 10000) &+ 1
        var gainScale = max(0.05, stepEval.gateGain / max(0.05, arpCfg.volume))

        // True Magic Arpeggiator: when 2+ sounds are selected, swap between them step-by-step up and down the scale
        if interplay {
            let selectedIndices = config.synthVoices.indices.filter {
                config.synthVoices[$0].enabled && config.synthVoices[$0].magicArpeggiatorEnabled
            }
            if selectedIndices.count > 1, let slotPos = selectedIndices.firstIndex(of: voiceIndex) {
                let activeSlot = Int(stepEval.stepIndex) % selectedIndices.count
                if activeSlot != slotPos {
                    gainScale = 0.0
                }
            }
        }
        return (
            frequencyHz,
            gainScale,
            stepID,
            stepEval.cutoffHz,
            stepEval.resonance,
            stepEval.glideRate,
            gainScale > 0.001 && stepEval.isAccent
        )
    }

    static func buildControlPacket(
        config: ConfigSnapshot,
        motion: MotionAnalysisSnapshot,
        hands: HandTrackingSnapshot,
        orchestraVoices: [OrchestraVoiceTelemetry],
        expression: ExpressionState = ExpressionState(),
        sessionElapsed: TimeInterval = 0,
        touchPrimary: TrackedHandState? = nil,
        touchSecondary: TrackedHandState? = nil,
        touchHands: [TrackedHandState] = [],
        impulseID: UInt32,
        swishID: UInt32 = 0,
        swishDirection: Float = 0,
        swishIntensity: Float = 0,
        previousLeadHz: Float? = nil
    ) -> MappingOutput {
        var packet = DSPControlPacket()
        packet.effects = config.effects
        packet.isMuted = config.isMuted
        packet.motionIntensity = max(motion.motionMagnitude, expression.bodyEnergy)
        packet.motionDirectionX = motion.motionDirection.x
        packet.kickID = expression.leftStompID
        packet.kickVelocity = expression.leftStompVelocity
        packet.snareID = expression.rightStompID
        packet.snareVelocity = expression.rightStompVelocity
        packet.masterGain = 0.85
        if config.swishEnabled && swishIntensity > 0.08 {
            packet.swishID = swishID
            packet.swishDirection = swishDirection
            packet.swishIntensity = swishIntensity
        }

        // Select harmonic mood dynamically from facial/body expression or sweeping motion
        let mood: HarmonyMood
        if expression.detected && (config.mode == .expression || (config.mode == .dualHandTheremin && config.useFrontTrueDepthForHands)) {
            if expression.smileAmount > expression.frownAmount + 0.10 || expression.poseAngles.stance == .skyward {
                mood = .brightMajor
            } else if expression.frownAmount > expression.smileAmount + 0.10 {
                mood = .deepMinor
            } else {
                mood = .neutral
            }
        } else if motion.motionMagnitude > 0.52 && motion.motionSmoothness > 0.62 {
            mood = .brightMajor
        } else {
            mood = .neutral
        }

        let chord = HarmonicProgressionEngine.currentChord(
            at: sessionElapsed,
            autoEvolve: config.autoEvolveHarmony,
            mood: mood,
            baseRoot: config.rootSemitone,
            lockedScale: config.scale
        )
        let activeScale = config.autoEvolveHarmony ? chord.scale : config.scale
        let activeRoot = config.autoEvolveHarmony ? chord.rootSemitone : config.rootSemitone

        var headlineFreq: Float = 0
        var conductingLabel = ""
        var gestureArpSpeedNorm: Float? = nil
        var gestureKeyShift: Int = 0
        var gestureEngineOverride: SynthEngineType? = nil
        var midiArpeggiatorFrequencyHz: Float?
        var midiArpeggiatorStepID: UInt32?
        var routedGestureChanges: [RoutedGestureChange] = []

        switch config.mode {
        case .motionSonification:
            let isRaw = (config.sonificationStyle == .rawReality)
            packet.bypassEffectsForRawMode = isRaw

            if isRaw {
                let proxNorm = max(0, min(1, 1.0 - (motion.proximityMeters - 0.25) / 3.55))
                let rawHz = MusicalPitchMapper.exponentialFrequency(normalized: proxNorm, minHz: 73.42, octaves: 3.5)
                let speedGain = config.lidarTracksDistance && !config.useFrontTrueDepthGlobal
                    ? proxNorm * 0.24
                    : min(0.92, motion.rawMagnitude * 1.45 + motion.motionSpeed * 0.28)
                let cutoff = 300.0 + motion.motionSmoothness * 7500.0

                var v0 = VoiceControlTarget()
                v0.active = speedGain > 0.015
                v0.engine = config.selectedEngine
                v0.frequencyHz = rawHz
                v0.gain = speedGain
                v0.cutoffHz = cutoff
                v0.resonance = 0.12
                v0.timbre = max(0.08, min(0.95, motion.harmonicComplexity))
                v0.pan = max(-0.92, min(0.92, motion.motionDirection.x))
                v0.distanceMeters = motion.proximityMeters
                v0.pitchGlideRate = 0.0025
                v0.impulseID = impulseID
                v0.impulseStrength = min(1.0, motion.motionMagnitude * 1.3)
                packet[0] = v0
                headlineFreq = rawHz
            } else {
                // Musical Motion Mode: silent at rest; awakens on motion, touch, hands, or face expression
                let touchEnergy: Float = (touchPrimary?.detected == true) ? 0.58 : 0.0
                let handEnergy: Float = hands.handCount > 0 ? max(0.30, hands.primaryHand.heightNormalized * 0.65) : 0.0
                let faceEnergy: Float = expression.detected ? max(0.18, max(expression.mouthOpenAmount, expression.smileAmount) * 0.85) : 0.0
                let distanceNorm = max(0, min(1, 1.0 - (motion.proximityMeters - 0.25) / 3.55))
                let motionEnergy = config.lidarTracksDistance && !config.useFrontTrueDepthGlobal
                    ? distanceNorm * 0.28
                    : max(motion.motionMagnitude, min(1.0, motion.motionSpeed * 0.45))
                let energy = max(motionEnergy, max(touchEnergy, max(handEnergy, faceEnergy)))

                if energy < 0.035 && !expression.detected && hands.handCount == 0 && touchPrimary?.detected != true {
                    headlineFreq = 0
                } else {
                    // Layer A: Warm tonal foundation anchored in the selected engine family
                    let padHz = HarmonicProgressionEngine.chordFrequency(chord: chord, degreeIndex: 0, octave: 3)
                    var v0 = VoiceControlTarget()
                    v0.active = true
                    v0.engine = config.selectedEngine
                    v0.frequencyHz = padHz
                    v0.gain = min(0.42, energy * 0.45)
                    v0.cutoffHz = 320.0 + motion.motionSmoothness * 1100.0 + energy * 1400.0 + (expression.detected ? expression.mouthOpenAmount * 3600.0 : 0)
                    v0.resonance = 0.24
                    v0.timbre = max(0.22, min(0.85, 0.32 + motion.harmonicComplexity * 0.45))
                    v0.pan = max(-0.45, min(0.45, -motion.motionDirection.x * 0.38))
                    v0.pitchGlideRate = 0.00035
                    v0.releaseRate = 0.00007
                    packet[0] = v0

                    // Layer B: Expressive motion / touch / face lead
                    let heightNorm = max(0, min(1, touchPrimary?.heightNormalized ?? (hands.primaryHand.detected ? hands.primaryHand.heightNormalized : motion.verticalCenter)))
                    let proxNorm = max(0, min(1, 1.0 - (motion.proximityMeters - 0.35) / 3.2))
                    let panNorm = max(0, min(1, (touchPrimary.map { ($0.screenPosition.x - 0.5) * 2.0 } ?? motion.motionDirection.x) * 0.5 + 0.5))
                    let motifStep = Float(Int(floor(sessionElapsed * 1.4)) % 4) * 0.075
                    let motionPitchNorm: Float
                    if config.lidarTracksDistance && !config.useFrontTrueDepthGlobal {
                        motionPitchNorm = proxNorm
                    } else {
                        motionPitchNorm = max(
                            0,
                            min(
                                1,
                                heightNorm * 0.46
                                + motion.motionMagnitude * 0.24
                                + proxNorm * 0.16
                                + panNorm * 0.14
                                + motifStep
                            )
                        )
                    }
                    let rawLead = MusicalPitchMapper.exponentialFrequency(normalized: motionPitchNorm, minHz: 130.81, octaves: 2.2)
                    let tunedLead = MusicalPitchMapper.mapFrequency(
                        rawLead,
                        scale: activeScale,
                        rootSemitone: activeRoot,
                        customPitchClasses: config.customPitchClasses,
                        quantizeAmount: max(0.82, config.pitchQuantizeAmount)
                    )
                    let leadGain = min(0.82, energy * 0.85)
                    var v1 = VoiceControlTarget()
                    v1.active = leadGain > 0.02
                    v1.engine = config.selectedEngine
                    v1.frequencyHz = tunedLead
                    v1.gain = leadGain
                    v1.cutoffHz = 360.0 + motion.motionSmoothness * 2200.0 + heightNorm * 1400.0 + (expression.detected ? powf(expression.mouthOpenAmount, 1.2) * 5200.0 : 0)
                    v1.resonance = 0.34
                    v1.timbre = max(0.20, min(0.95, motion.harmonicComplexity * 0.7 + heightNorm * 0.3))
                    v1.vibratoDepth = min(0.85, motion.motionSpeed * 0.22)
                    v1.pan = max(-0.88, min(0.88, motion.motionDirection.x))
                    v1.distanceMeters = motion.proximityMeters
                    v1.pitchGlideRate = 0.0014
                    v1.releaseRate = 0.00008
                    v1.impulseID = impulseID
                    v1.impulseStrength = min(1.0, energy * 1.2)
                    packet[1] = v1
                    headlineFreq = leadGain > 0.06 ? tunedLead : padHz

                    // Layer C: Soft upper-9th granular bloom during active sweeps
                    let sparkleGain = max(0, min(0.24, (energy - 0.12) * 0.45))
                    if sparkleGain > 0.02 {
                        var v2 = VoiceControlTarget()
                        v2.active = true
                        v2.engine = .granularSynth
                        v2.frequencyHz = HarmonicProgressionEngine.chordFrequency(chord: chord, degreeIndex: 4, octave: 4)
                        v2.gain = sparkleGain
                        v2.cutoffHz = 2200
                        v2.timbre = min(0.95, 0.35 + energy * 0.5)
                        v2.pan = -v1.pan * 0.5
                        v2.pitchGlideRate = 0.00035
                        v2.releaseRate = 0.00006
                        packet[2] = v2
                    }

                    // Layer D: Periodic FFT harmonic chime
                    if motion.periodicityConfidence > 0.35 && motion.dominantMotionHz > 0.2 && energy > 0.05 {
                        let fftNote = MusicalPitchMapper.frequencyFromPeriodicRate(
                            motion.dominantMotionHz,
                            scale: activeScale,
                            rootSemitone: activeRoot,
                            customPitchClasses: config.customPitchClasses,
                            musical: true
                        )
                        var v3 = VoiceControlTarget()
                        v3.active = true
                        v3.engine = .bell
                        v3.frequencyHz = fftNote
                        v3.gain = min(0.24, energy * motion.periodicityConfidence * 0.50)
                        v3.cutoffHz = 2400
                        v3.timbre = 0.58
                        v3.pan = -v1.pan * 0.65
                        v3.impulseID = impulseID
                        v3.impulseStrength = motion.periodicityConfidence
                        packet[3] = v3
                    }
                }
            }

        case .multiLayer:
            packet.bypassEffectsForRawMode = false
            for (slotIdx, layer) in config.layers.prefix(DSPControlPacket.maxVoices).enumerated() {
                guard layer.enabled else { continue }
                let metrics = motion.zones[layer.zone] ?? ZoneMotionMetrics()
                let degreeIdx = layer.id % 5
                let baseOctave = max(2, min(6, 4 + layer.octaveOffset))
                let chordBase = HarmonicProgressionEngine.chordFrequency(chord: chord, degreeIndex: degreeIdx, octave: baseOctave)

                // Subtle height/proximity melodic inflection inside each spatial zone, snapped to evolving chord scale
                let melodicLift = powf(2.0, (metrics.verticalCenter - 0.5) * 0.6)
                let tunedHz = MusicalPitchMapper.mapFrequency(
                    chordBase * melodicLift,
                    scale: activeScale,
                    rootSemitone: activeRoot,
                    customPitchClasses: config.customPitchClasses,
                    quantizeAmount: 1.0
                )

                let baseIdle: Float = 0.0
                let layerGain = min(0.75, (baseIdle + metrics.energy * 0.85) * layer.volume)
                var v = VoiceControlTarget()
                v.active = layerGain > 0.015
                v.engine = layer.engine
                v.frequencyHz = tunedHz
                v.gain = layerGain
                v.cutoffHz = 420.0 + metrics.velocity * 2600.0 + motion.motionSmoothness * 1600.0
                v.resonance = 0.24
                v.timbre = max(0.18, min(0.95, 0.30 + metrics.energy * 0.62))
                v.pan = layer.zone.defaultPan
                v.distanceMeters = metrics.proximityMeters
                v.pitchGlideRate = 0.00035
                v.releaseRate = 0.00007
                v.impulseID = impulseID
                v.impulseStrength = metrics.energy
                packet[slotIdx] = v

                if headlineFreq == 0 || metrics.energy > 0.18 {
                    headlineFreq = tunedHz
                }
            }

        case .theremin:
            packet.bypassEffectsForRawMode = false
            let activeHand = (touchPrimary?.detected == true) ? touchPrimary! : hands.primaryHand
            let volumeHand: TrackedHandState?
            if let touchSecondary, touchSecondary.detected {
                volumeHand = touchSecondary
            } else {
                volumeHand = hands.secondaryHand.detected ? hands.secondaryHand : nil
            }
            let maxD = max(config.thereminNearMeters + 0.05, config.thereminFarMeters)

            if activeHand.detected {
                let distNorm = normalizedHandDistance(
                    activeHand.distanceMeters,
                    near: config.thereminNearMeters,
                    far: maxD,
                    closerRaisesPitch: config.closerRaisesPitch
                )
                let heightNorm = activeHand.heightNormalized
                let volumeNorm = volumeHand?.heightNormalized ?? heightNorm
                let fingersNorm = max(0, min(1, Float(activeHand.fingerCount) / 5.0))
                let sizeNorm = max(0, min(1, activeHand.handSize))

                var mod = GestureModState(
                    cutoffHz: 220.0 + powf(max(0, min(1, activeHand.pinchOpenness)), 1.35) * 5800.0 + heightNorm * 1200.0,
                    gain: max(0.08, min(0.92, volumeNorm * 0.92)),
                    resonance: config.thereminResonance,
                    vibrato: min(1.35, activeHand.velocity * 0.42),
                    echoAmt: packet.effects.echo.amount,
                    reverbAmt: packet.effects.reverb.amount
                )

                applyGestureTarget(config.gestureMapping.fingerCountTarget, value: fingersNorm, mod: &mod)
                applyGestureTarget(config.gestureMapping.handSizeTarget, value: sizeNorm, mod: &mod)
                if hands.handCount >= 2 {
                    applyGestureTarget(config.gestureMapping.twoHandSpreadTarget, value: hands.twoHandSpread, mod: &mod)
                }

                if expression.detected {
                    applyRoutedGestureTarget(
                        config.gestureMapping.mouthOpenTarget,
                        value: expression.mouthOpenAmount,
                        control: .mouth,
                        mapping: config.gestureMapping,
                        mod: &mod,
                        routedChanges: &routedGestureChanges
                    )
                    applyRoutedGestureTarget(
                        config.gestureMapping.smileTarget,
                        value: expression.smileAmount,
                        control: .smile,
                        mapping: config.gestureMapping,
                        mod: &mod,
                        routedChanges: &routedGestureChanges
                    )
                    applyRoutedGestureTarget(
                        config.gestureMapping.frownTarget,
                        value: expression.frownAmount,
                        control: .frown,
                        mapping: config.gestureMapping,
                        mod: &mod,
                        routedChanges: &routedGestureChanges
                    )
                    applyRoutedGestureTarget(
                        config.gestureMapping.effectiveLeftBrowTarget(),
                        value: expression.leftBrowRaise,
                        control: .leftBrow,
                        mapping: config.gestureMapping,
                        mod: &mod,
                        routedChanges: &routedGestureChanges
                    )
                    applyRoutedGestureTarget(
                        config.gestureMapping.effectiveRightBrowTarget(),
                        value: expression.rightBrowRaise,
                        control: .rightBrow,
                        mapping: config.gestureMapping,
                        mod: &mod,
                        routedChanges: &routedGestureChanges
                    )
                    let tiltControl: ExpressionControl = expression.headTilt < 0 ? .headTiltLeft : .headTiltRight
                    applyRoutedGestureTarget(
                        config.gestureMapping.headTiltTarget,
                        value: 0.5 + 0.5 * expression.headTilt,
                        control: tiltControl,
                        mapping: config.gestureMapping,
                        mod: &mod,
                        routedChanges: &routedGestureChanges
                    )
                    if expression.eyesTracked {
                        applyEyeOpennessTarget(expression, mapping: config.gestureMapping, mod: &mod, routedChanges: &routedGestureChanges)
                    }
                }

                packet.effects.echo.amount = mod.echoAmt
                packet.effects.reverb.amount = mod.reverbAmt
                gestureArpSpeedNorm = mod.arpSpeedNorm
                gestureKeyShift = mod.keyShiftSemitones
                gestureEngineOverride = mod.engineOverride

                let finalPitchNorm = max(0, min(1, distNorm + mod.pitchBias * 0.35))
                let rawHz = MusicalPitchMapper.exponentialFrequency(
                    normalized: finalPitchNorm,
                    minHz: config.thereminMinFrequencyHz,
                    octaves: 3.0
                )
                let tunedHz = MusicalPitchMapper.mapFrequency(
                    rawHz,
                    scale: activeScale,
                    rootSemitone: (activeRoot + mod.keyShiftSemitones) % 12,
                    customPitchClasses: config.customPitchClasses,
                    quantizeAmount: config.pitchQuantizeAmount
                )

                let fxDrive = min(1.0, activeHand.acceleration * 0.12)
                packet.motionIntensity = max(packet.motionIntensity, fxDrive)

                var v0 = VoiceControlTarget()
                v0.active = true
                v0.engine = mod.engineOverride ?? config.selectedEngine
                v0.frequencyHz = tunedHz
                v0.gain = mod.gain
                v0.cutoffHz = mod.cutoffHz
                v0.resonance = mod.resonance
                v0.timbre = max(0.15, min(0.95, 0.25 + sizeNorm * 0.45 + fingersNorm * 0.30 + (mod.expressionAmount - 0.5) * 0.24))
                v0.vibratoDepth = mod.vibrato
                v0.vibratoRateHz = 5.2
                v0.pan = (activeHand.screenPosition.x - 0.5) * 1.4
                v0.distanceMeters = activeHand.distanceMeters
                v0.pitchGlideRate = 0.00075
                v0.releaseRate = 0.00010
                v0.impulseID = impulseID
                v0.impulseStrength = mod.gain
                headlineFreq = tunedHz

                let chordIntervals = chord.chordIntervals
                for (voiceIndex, voiceConfig) in config.synthVoices.prefix(4).enumerated() where voiceConfig.enabled {
                    let degree = min(max(0, voiceConfig.chordDegree), max(0, chordIntervals.count - 1))
                    let harmonyInterval = config.harmonyEnabled && !chordIntervals.isEmpty
                        ? chordIntervals[degree]
                        : 0
                    let baseMidi = MusicalPitchMapper.frequencyToMIDI(tunedHz)
                    let octaveOffset = max(-3, min(3, voiceConfig.octaveOffset))
                    let voiceMidi = baseMidi + Float(harmonyInterval + octaveOffset * 12)
                    var frequencyHz = MusicalPitchMapper.midiToFrequency(voiceMidi)
                    var gain = mod.gain * max(0, min(1, voiceConfig.volume))
                    var stepID: UInt32?
                    var stepCutoff: Float?
                    var stepResonance: Float?
                    var stepGlide: Float?
                    var stepAccent = false

                    let useGlobalArpeggiator = config.arpeggiator.enabled
                        && voiceConfig.magicArpeggiatorEnabled
                        && config.arpeggiator.soundDestination.includes(voiceIndex: voiceIndex)
                    let useInterplay = useGlobalArpeggiator && config.arpeggiator.interplayEnabled
                    let mappedBPM = routedArpeggiatorBPM(voiceIndex: voiceIndex, changes: routedGestureChanges)
                        ?? gestureArpSpeedNorm.map { 65.0 + $0 * 115.0 }
                    if (voiceConfig.arpeggiatorEnabled || useGlobalArpeggiator || mappedBPM != nil) && !chordIntervals.isEmpty {
                        var stepCfg = config.arpeggiator
                        stepCfg.bpm = mappedBPM ?? (useGlobalArpeggiator ? config.arpeggiator.bpm : voiceConfig.arpeggiatorBPM)
                        if !useGlobalArpeggiator {
                            stepCfg.pattern = voiceConfig.arpeggiatorPattern
                            stepCfg.noteCount = chordIntervals.count
                        }
                        let synthChord = ChordVoicing(
                            name: "ThereminArp",
                            rootSemitone: 0,
                            chordIntervals: config.harmonyEnabled ? chordIntervals : [0],
                            scale: activeScale,
                            mood: mood
                        )
                        let eval = ArpeggiatorEngine.evaluateStep(
                            at: sessionElapsed,
                            config: stepCfg,
                            chord: synthChord,
                            voiceIndex: voiceIndex,
                            interplay: useInterplay,
                            motionMod: packet.motionIntensity,
                            expressionMod: mod.expressionAmount
                        )
                        let refBase = HarmonicProgressionEngine.chordFrequency(chord: synthChord, degreeIndex: 0, octave: voiceIndex == 0 ? 2 : 3)
                        let semiDelta = MusicalPitchMapper.frequencyToMIDI(eval.frequencyHz) - MusicalPitchMapper.frequencyToMIDI(refBase)
                        frequencyHz = MusicalPitchMapper.midiToFrequency(baseMidi + semiDelta + Float(octaveOffset * 12))
                        gain *= max(0.05, eval.gateGain / max(0.05, stepCfg.volume))
                        stepID = eval.stepIndex &+ UInt32(voiceIndex * 10000) &+ 1
                        stepCutoff = eval.cutoffHz
                        stepResonance = eval.resonance
                        stepGlide = eval.glideRate
                        stepAccent = eval.isAccent
                        if midiArpeggiatorFrequencyHz == nil {
                            midiArpeggiatorFrequencyHz = frequencyHz
                            midiArpeggiatorStepID = stepID
                        }
                    }

                    var synthVoice = v0
                    synthVoice.active = true
                    synthVoice.engine = voiceConfig.engine
                    synthVoice.pureTheremin = (stepID == nil)
                    synthVoice.frequencyHz = frequencyHz
                    synthVoice.gain = gain
                    synthVoice.cutoffHz = stepCutoff.map { max($0, v0.cutoffHz * 0.4 + $0 * 0.6) } ?? v0.cutoffHz
                    synthVoice.resonance = stepResonance.map { max(v0.resonance, $0) } ?? v0.resonance
                    synthVoice.vibratoDepth = stepID == nil ? max(0.32, mod.vibrato) : mod.vibrato
                    synthVoice.pan = max(-0.82, min(0.82, v0.pan + (Float(voiceIndex) - 1.5) * 0.16))
                    synthVoice.pitchGlideRate = stepGlide ?? 0.0014
                    if let stepID {
                        synthVoice.impulseID = stepID
                        synthVoice.impulseStrength = stepAccent ? min(1.0, gain * 1.35) : gain
                    }
                    packet[voiceIndex] = synthVoice
                }
            }

        case .dualHandTheremin:
            packet.bypassEffectsForRawMode = false

            let resolvedHands: [TrackedHandState]
            if !touchHands.isEmpty {
                resolvedHands = Array(touchHands.filter(\.detected).prefix(4))
            } else if touchPrimary?.detected == true {
                resolvedHands = [touchPrimary, touchSecondary].compactMap { $0 }.filter(\.detected)
            } else if !hands.hands.isEmpty {
                resolvedHands = Array(hands.hands.filter(\.detected).prefix(4))
            } else {
                resolvedHands = [hands.primaryHand, hands.secondaryHand].filter(\.detected)
            }

            let xSorted = resolvedHands.sorted { $0.screenPosition.x < $1.screenPosition.x }
            let channelCount = max(1, min(4, config.handChannelCount))
            let mouthFilterBoost: Float = expression.detected ? expression.mouthOpenAmount * 2400.0 : 0.0
            var maxAccel: Float = 0
            var topGain: Float = -1

            for (channelIndex, hand) in xSorted.prefix(channelCount).enumerated() {
                guard channelIndex < config.handChannels.count else { continue }
                let channel = config.handChannels[channelIndex]
                guard channel.enabled, expressionGateIsOpen(for: channel, state: expression) else { continue }

                let distanceNorm = normalizedHandDistance(
                    hand.distanceMeters,
                    near: config.thereminNearMeters,
                    far: config.thereminFarMeters,
                    closerRaisesPitch: config.closerRaisesPitch
                )
                let heightNorm = max(0, min(1, hand.heightNormalized))
                let spreadNorm = xSorted.count > 1 ? max(0, min(1, hands.twoHandSpread)) : 0.5
                var mod = GestureModState(
                    cutoffHz: 1500.0 + mouthFilterBoost,
                    gain: 0.14 + heightNorm * 0.78,
                    resonance: 0.25,
                    vibrato: min(1.3, hand.velocity * 0.30),
                    echoAmt: packet.effects.echo.amount,
                    reverbAmt: packet.effects.reverb.amount
                )
                if xSorted.count > 1 {
                    applyGestureTarget(config.gestureMapping.twoHandSpreadTarget, value: spreadNorm, mod: &mod)
                }
                if expression.detected {
                    applyRoutedGestureTarget(
                        config.gestureMapping.mouthOpenTarget,
                        value: expression.mouthOpenAmount,
                        control: .mouth,
                        mapping: config.gestureMapping,
                        mod: &mod,
                        routedChanges: &routedGestureChanges
                    )
                    applyRoutedGestureTarget(
                        config.gestureMapping.smileTarget,
                        value: expression.smileAmount,
                        control: .smile,
                        mapping: config.gestureMapping,
                        mod: &mod,
                        routedChanges: &routedGestureChanges
                    )
                    applyRoutedGestureTarget(
                        config.gestureMapping.frownTarget,
                        value: expression.frownAmount,
                        control: .frown,
                        mapping: config.gestureMapping,
                        mod: &mod,
                        routedChanges: &routedGestureChanges
                    )
                    applyRoutedGestureTarget(
                        config.gestureMapping.effectiveLeftBrowTarget(),
                        value: expression.leftBrowRaise,
                        control: .leftBrow,
                        mapping: config.gestureMapping,
                        mod: &mod,
                        routedChanges: &routedGestureChanges
                    )
                    applyRoutedGestureTarget(
                        config.gestureMapping.effectiveRightBrowTarget(),
                        value: expression.rightBrowRaise,
                        control: .rightBrow,
                        mapping: config.gestureMapping,
                        mod: &mod,
                        routedChanges: &routedGestureChanges
                    )
                    let tiltControl: ExpressionControl = expression.headTilt < 0 ? .headTiltLeft : .headTiltRight
                    applyRoutedGestureTarget(
                        config.gestureMapping.headTiltTarget,
                        value: 0.5 + 0.5 * expression.headTilt,
                        control: tiltControl,
                        mapping: config.gestureMapping,
                        mod: &mod,
                        routedChanges: &routedGestureChanges
                    )
                    if expression.eyesTracked {
                        applyEyeOpennessTarget(expression, mapping: config.gestureMapping, mod: &mod, routedChanges: &routedGestureChanges)
                    }
                }
                packet.effects.echo.amount = mod.echoAmt
                packet.effects.reverb.amount = mod.reverbAmt
                gestureArpSpeedNorm = mod.arpSpeedNorm
                gestureKeyShift = mod.keyShiftSemitones
                gestureEngineOverride = mod.engineOverride

                let rawHz = MusicalPitchMapper.exponentialFrequency(
                    normalized: distanceNorm,
                    minHz: 130.81,
                    octaves: 2.8
                ) * powf(2.0, Float(channel.octaveOffset))
                let mappedHz = MusicalPitchMapper.mapFrequency(
                    rawHz,
                    scale: activeScale,
                    rootSemitone: activeRoot,
                    customPitchClasses: config.customPitchClasses,
                    quantizeAmount: config.pitchQuantizeAmount
                )
                let pitchWithMod = mappedHz * powf(2.0, mod.pitchBias * 0.5)
                let tunedHz = (abs(mod.pitchBias) > 0.05 || mod.keyShiftSemitones != 0)
                    ? MusicalPitchMapper.mapFrequency(
                        pitchWithMod,
                        scale: activeScale,
                        rootSemitone: (activeRoot + mod.keyShiftSemitones) % 12,
                        customPitchClasses: config.customPitchClasses,
                        quantizeAmount: config.pitchQuantizeAmount
                    )
                    : mappedHz
                let chordIntervals = chord.chordIntervals
                let degree = min(max(0, channel.chordDegree), max(0, chordIntervals.count - 1))
                var chordOffsetFloat = Float(config.harmonyEnabled && !chordIntervals.isEmpty ? chordIntervals[degree] : 0)
                let useGlobalArpeggiator = config.arpeggiator.enabled
                    && channel.magicArpeggiatorEnabled
                    && config.arpeggiator.soundDestination.includes(voiceIndex: channelIndex)
                let requestedBPM = routedArpeggiatorBPM(voiceIndex: channelIndex, changes: routedGestureChanges)
                    ?? gestureArpSpeedNorm.map { 65.0 + $0 * 115.0 }
                if (useGlobalArpeggiator || channel.arpeggiatorEnabled || requestedBPM != nil) && !chordIntervals.isEmpty {
                    var stepCfg = config.arpeggiator
                    stepCfg.bpm = max(55, min(195, requestedBPM
                        ?? (useGlobalArpeggiator ? config.arpeggiator.bpm : channel.arpeggiatorBPM)))
                    if !useGlobalArpeggiator {
                        stepCfg.pattern = channel.arpeggiatorPattern
                        stepCfg.noteCount = chordIntervals.count
                    }
                    let useInterplay = useGlobalArpeggiator && config.arpeggiator.interplayEnabled
                    let evalVoiceIdx = useInterplay ? channelIndex : 0
                    let synthChord = ChordVoicing(
                        name: "DualHandArp",
                        rootSemitone: 0,
                        chordIntervals: chordIntervals,
                        scale: activeScale,
                        mood: mood
                    )
                    let eval = ArpeggiatorEngine.evaluateStep(
                        at: sessionElapsed,
                        config: stepCfg,
                        chord: synthChord,
                        voiceIndex: evalVoiceIdx,
                        interplay: useInterplay,
                        motionMod: packet.motionIntensity,
                        expressionMod: mod.expressionAmount
                    )
                    let refBase = HarmonicProgressionEngine.chordFrequency(chord: synthChord, degreeIndex: 0, octave: evalVoiceIdx == 0 ? 2 : 3)
                    chordOffsetFloat = MusicalPitchMapper.frequencyToMIDI(eval.frequencyHz) - MusicalPitchMapper.frequencyToMIDI(refBase)
                }
                let frequency = MusicalPitchMapper.midiToFrequency(
                    MusicalPitchMapper.frequencyToMIDI(tunedHz) + chordOffsetFloat
                )
                let gain = max(0, min(0.88, mod.gain * channel.volume))

                var voice = VoiceControlTarget()
                voice.active = true
                voice.engine = mod.engineOverride ?? channel.engine
                voice.frequencyHz = frequency
                voice.gain = gain
                voice.cutoffHz = mod.cutoffHz
                voice.resonance = mod.resonance
                voice.timbre = max(0.15, min(0.95, 0.5 + (mod.expressionAmount - 0.5) * 0.24))
                voice.vibratoDepth = mod.vibrato
                voice.vibratoRateHz = 5.2
                voice.pan = max(-0.95, min(0.95, (hand.screenPosition.x - 0.5) * 1.9))
                voice.distanceMeters = hand.distanceMeters
                voice.pitchGlideRate = 0.00045
                voice.releaseRate = 0.00008
                voice.impulseID = impulseID
                voice.impulseStrength = gain
                packet[channelIndex] = voice

                maxAccel = max(maxAccel, hand.acceleration)
                if gain > topGain {
                    topGain = gain
                    headlineFreq = frequency
                }
            }
            packet.motionIntensity = max(packet.motionIntensity, min(1.0, maxAccel * 0.09))

        case .environmentalOrchestra:
            packet.bypassEffectsForRawMode = false
            // Deduplicated, spotlight-conducted voices strictly locked to the evolving chord progression
            for (idx, voice) in orchestraVoices.prefix(DSPControlPacket.maxVoices).enumerated() {
                let isSpotlight = (idx == 0)
                let roleGain = isSpotlight
                    ? min(0.72, 0.18 + voice.energy * 0.65)
                    : min(0.26, max(0, voice.energy - 0.14) * 0.35)

                guard roleGain > 0.015 else { continue }

                let tunedHz = HarmonicProgressionEngine.chordFrequency(
                    chord: chord,
                    degreeIndex: voice.role.chordDegreeIndex,
                    octave: voice.role.chordOctave
                )

                var v = VoiceControlTarget()
                v.active = true
                v.engine = voice.role.defaultEngine
                v.frequencyHz = tunedHz
                v.gain = roleGain
                v.cutoffHz = isSpotlight ? (900.0 + voice.energy * 4200.0) : 1400.0
                v.resonance = 0.22
                v.timbre = max(0.22, min(0.90, voice.energy * 0.85))
                v.pan = max(-0.92, min(0.92, voice.azimuth))
                v.azimuth = voice.azimuth
                v.distanceMeters = voice.distanceMeters
                v.pitchGlideRate = 0.0003
                v.releaseRate = 0.00006
                v.impulseID = impulseID
                v.impulseStrength = voice.energy
                packet[idx] = v

                if isSpotlight {
                    headlineFreq = tunedHz
                    conductingLabel = voice.label
                }
            }

        case .expression:
            packet.bypassEffectsForRawMode = false

            // Combine TrueDepth / Rear body expression with optional touch-play fallback
            var activeExpr = expression
            if let tp = touchPrimary, tp.detected {
                activeExpr.detected = true
                activeExpr.smileAmount = tp.screenPosition.x > 0.55 ? (tp.screenPosition.x - 0.55) * 2.1 : 0
                activeExpr.frownAmount = tp.screenPosition.x < 0.45 ? (0.45 - tp.screenPosition.x) * 2.1 : 0
                activeExpr.mouthOpenAmount = tp.heightNormalized
                activeExpr.browRaiseAmount = tp.heightNormalized * 0.8
                activeExpr.headTilt = (tp.screenPosition.x - 0.5) * 1.4
                activeExpr.armSpread = 0.5
            }

            let mouth = activeExpr.mouthOpenAmount
            let brow = activeExpr.browRaiseAmount
            let smile = activeExpr.smileAmount
            let frown = activeExpr.frownAmount
            let yaw = activeExpr.headYaw
            let pitch = activeExpr.headPitch
            let presence: Float = activeExpr.detected ? 1.0 : 0.35

            // Body Pose Angles -> expressive musical lift, stereo spread & resonance
            let angles = activeExpr.poseAngles
            let avgArmDeg = angles.valid ? 0.5 * (angles.leftArmToBodyDeg + angles.rightArmToBodyDeg) : 0
            let armLiftNorm = min(1.0, avgArmDeg / 150.0)
            let minElbowDeg = angles.valid ? min(angles.leftElbowBendDeg, angles.rightElbowBendDeg) : 180.0
            let elbowSharpness = angles.valid ? max(0, min(1, (165.0 - minElbowDeg) / 110.0)) : 0
            let stanceAsymPan: Float = angles.valid
                ? max(-0.85, min(0.85, (angles.rightArmToBodyDeg - angles.leftArmToBodyDeg) / 95.0))
                : max(-0.85, min(0.85, activeExpr.headTilt * 0.45 + yaw * 0.50))

            // Deadpan-to-Drop EDM curve: neutral face delivers a solid 303/EDM baseline;
            // any facial or head deviation builds tension and opens into a full drop.
            let rawDeviation = max(
                mouth * 1.15,
                max(smile, frown) * 0.95,
                brow * 0.90,
                max(abs(pitch), abs(yaw)) * 0.85,
                abs(activeExpr.headTilt) * 0.70,
                armLiftNorm * 0.90
            )
            let faceDeviation = max(0.0, min(1.0, rawDeviation))
            let buildCurve = powf(faceDeviation, 1.35)
            let dropBoost = max(0.0, min(1.0, (faceDeviation - 0.60) / 0.40))
            let dropCurve = dropBoost * dropBoost

            // Voice 0: Solid EDM chord foundation pad (always present at deadpan, swells on build/drop)
            let voice0Config = config.synthVoices[0]
            let padFreq = configuredVoiceFrequency(
                HarmonicProgressionEngine.chordFrequency(chord: chord, degreeIndex: 0, octave: 2),
                voice: voice0Config,
                chordIntervals: chord.chordIntervals,
                harmonyEnabled: config.harmonyEnabled
            )
            var v0 = VoiceControlTarget()
            v0.active = voice0Config.enabled && expressionGateIsOpen(for: voice0Config, state: activeExpr)
            v0.engine = voice0Config.engine
            v0.frequencyHz = padFreq
            v0.gain = min(0.72, (0.42 + buildCurve * 0.24 + dropCurve * 0.14) * presence * max(0.45, voice0Config.volume * 1.45))
            v0.cutoffHz = 520.0 + buildCurve * 2600.0 + dropCurve * 2200.0 + max(0, pitch) * 700.0 + activeExpr.armSpread * 1200.0
            v0.resonance = min(0.84, 0.34 + buildCurve * 0.28 + elbowSharpness * 0.18 + dropCurve * 0.10)
            v0.timbre = max(0.28, min(0.98, 0.40 + buildCurve * 0.38 + dropCurve * 0.20 + smile * 0.12))
            v0.pan = stanceAsymPan * 0.55
            v0.pitchGlideRate = 0.00035
            v0.releaseRate = 0.00008
            packet[0] = v0

            // Voice 1: Expressive Vocal Choir / Stance & Vertical Reach Lead
            // Reach high overhead = sparkling upper octaves; reach toward floor = deep bass/baritone
            let reach = max(0, min(1, activeExpr.reachHeight))
            let horiz = max(-1, min(1, activeExpr.horizontalPos))
            let horizNorm = 0.5 + 0.5 * horiz

            let choirFreq: Float
            if activeExpr.source == .rearPerson {
                let rawReachHz = MusicalPitchMapper.exponentialFrequency(normalized: reach, minHz: 110.0, octaves: 3.0)
                choirFreq = MusicalPitchMapper.mapFrequency(
                    rawReachHz,
                    scale: activeScale,
                    rootSemitone: activeRoot,
                    customPitchClasses: config.customPitchClasses,
                    quantizeAmount: max(0.85, config.pitchQuantizeAmount)
                )
            } else {
                let choirDeg: Int
                switch angles.stance {
                case .skyward: choirDeg = 4
                case .wideWings: choirDeg = 2
                case .conductor: choirDeg = 3
                case .asymmetric: choirDeg = angles.leftArmToBodyDeg > angles.rightArmToBodyDeg ? 1 : 3
                case .calm: choirDeg = smile > frown ? 1 : (frown > 0.2 ? 3 : 2)
                }
                let choirOct = (angles.valid && avgArmDeg > 110) ? 4 : 3
                choirFreq = HarmonicProgressionEngine.chordFrequency(chord: chord, degreeIndex: choirDeg, octave: choirOct)
                    * powf(2.0, pitch * 0.25)
            }

            var v1 = VoiceControlTarget()
            let voice1Config = config.synthVoices[1]
            v1.active = voice1Config.enabled
                && expressionGateIsOpen(for: voice1Config, state: activeExpr)
            let rearBoost: Float = activeExpr.source == .rearPerson ? (0.44 + reach * 0.28 + activeExpr.bodyEnergy * 0.22) : 0
            let horizFilter = activeExpr.source == .rearPerson ? (480.0 + horizNorm * 5800.0 + reach * 1200.0) : 0
            let baseCutoff: Float = 640.0 + buildCurve * 2800.0 + dropCurve * 2800.0 + max(0, pitch) * 900.0 + armLiftNorm * 1100.0
            let baseRes: Float = min(0.88, 0.46 + buildCurve * 0.24 + dropCurve * 0.14 + elbowSharpness * 0.18)
            var mod = GestureModState(
                cutoffHz: max(horizFilter, baseCutoff),
                gain: min(0.94, max(rearBoost, (0.46 + buildCurve * 0.26 + dropCurve * 0.18) * presence)),
                resonance: max(baseRes, activeExpr.source == .rearPerson ? (0.38 + (1.0 - abs(horiz)) * 0.24) : 0),
                vibrato: min(0.95, 0.12 + activeExpr.bodyEnergy * 0.42 + smile * 0.22 + elbowSharpness * 0.22 + abs(yaw) * 0.15),
                echoAmt: max(packet.effects.echo.amount, min(0.92, 0.72 + buildCurve * 0.12 + dropCurve * 0.08)),
                reverbAmt: max(packet.effects.reverb.amount, min(0.96, 0.84 + buildCurve * 0.07 + dropCurve * 0.05))
            )

            if activeExpr.detected && activeExpr.source == .frontTrueDepth {
                applyRoutedGestureTarget(
                    config.gestureMapping.mouthOpenTarget,
                    value: mouth,
                    control: .mouth,
                    mapping: config.gestureMapping,
                    mod: &mod,
                    routedChanges: &routedGestureChanges
                )
                applyRoutedGestureTarget(
                    config.gestureMapping.smileTarget,
                    value: smile,
                    control: .smile,
                    mapping: config.gestureMapping,
                    mod: &mod,
                    routedChanges: &routedGestureChanges
                )
                applyRoutedGestureTarget(
                    config.gestureMapping.frownTarget,
                    value: frown,
                    control: .frown,
                    mapping: config.gestureMapping,
                    mod: &mod,
                    routedChanges: &routedGestureChanges
                )
                applyRoutedGestureTarget(
                    config.gestureMapping.effectiveLeftBrowTarget(),
                    value: activeExpr.leftBrowRaise,
                    control: .leftBrow,
                    mapping: config.gestureMapping,
                    mod: &mod,
                    routedChanges: &routedGestureChanges
                )
                applyRoutedGestureTarget(
                    config.gestureMapping.effectiveRightBrowTarget(),
                    value: activeExpr.rightBrowRaise,
                    control: .rightBrow,
                    mapping: config.gestureMapping,
                    mod: &mod,
                    routedChanges: &routedGestureChanges
                )
                // If hands enter Face mode, blend thumb-index pinch -> Cutoff, fingers, and height into synth expression
                if hands.handCount > 0 && hands.primaryHand.detected {
                    let pinch = max(0, min(1, hands.primaryHand.pinchOpenness))
                    let pinchCutoff = 220.0 + powf(pinch, 1.35) * 6200.0
                    mod.cutoffHz = max(mod.cutoffHz, pinchCutoff)
                    let fingerNorm = Float(hands.primaryHand.fingerCount) / 5.0
                    applyGestureTarget(config.gestureMapping.fingerCountTarget, value: fingerNorm, mod: &mod)
                    applyGestureTarget(config.gestureMapping.handSizeTarget, value: hands.primaryHand.handSize, mod: &mod)
                    if hands.handCount >= 2 {
                        applyGestureTarget(config.gestureMapping.twoHandSpreadTarget, value: hands.twoHandSpread, mod: &mod)
                    }
                    mod.gain = max(mod.gain, min(1.0, 0.35 + hands.primaryHand.heightNormalized * 0.55))
                }
                let tiltControl: ExpressionControl = activeExpr.headTilt < 0 ? .headTiltLeft : .headTiltRight
                applyRoutedGestureTarget(
                    config.gestureMapping.headTiltTarget,
                    value: 0.5 + 0.5 * activeExpr.headTilt,
                    control: tiltControl,
                    mapping: config.gestureMapping,
                    mod: &mod,
                    routedChanges: &routedGestureChanges
                )
                if activeExpr.eyesTracked {
                    applyEyeOpennessTarget(activeExpr, mapping: config.gestureMapping, mod: &mod, routedChanges: &routedGestureChanges)
                }
            }
            if activeExpr.detected && activeExpr.source == .rearPerson && activeExpr.eyesTracked {
                applyEyeOpennessTarget(activeExpr, mapping: config.gestureMapping, mod: &mod, routedChanges: &routedGestureChanges)
            }
            if activeExpr.detected && activeExpr.source == .rearPerson {
                applyRoutedGestureTarget(
                    config.gestureMapping.reachTarget,
                    value: reach,
                    control: .reach,
                    mapping: config.gestureMapping,
                    mod: &mod,
                    routedChanges: &routedGestureChanges
                )
                applyRoutedGestureTarget(
                    config.gestureMapping.armSpreadTarget,
                    value: activeExpr.armSpread,
                    control: .armSpread,
                    mapping: config.gestureMapping,
                    mod: &mod,
                    routedChanges: &routedGestureChanges
                )
                applyRoutedGestureTarget(
                    config.gestureMapping.horizontalTarget,
                    value: horizNorm,
                    control: .horizontal,
                    mapping: config.gestureMapping,
                    mod: &mod,
                    routedChanges: &routedGestureChanges
                )
            }
            if hands.primaryHand.detected {
                let h = hands.primaryHand
                applyGestureTarget(config.gestureMapping.fingerCountTarget, value: Float(h.fingerCount) / 5.0, mod: &mod)
                applyGestureTarget(config.gestureMapping.handSizeTarget, value: h.handSize, mod: &mod)
            }
            if hands.handCount >= 2 {
                applyGestureTarget(config.gestureMapping.twoHandSpreadTarget, value: hands.twoHandSpread, mod: &mod)
            }
            packet.effects.echo.amount = mod.echoAmt
            packet.effects.reverb.amount = mod.reverbAmt
            gestureArpSpeedNorm = mod.arpSpeedNorm
            gestureKeyShift = mod.keyShiftSemitones
            gestureEngineOverride = mod.engineOverride

            // Direct, unmistakable Cutoff & Resonance sweep from Face/Hand gestures (never crushed by arp default)
            v0.cutoffHz = max(140.0, min(6200.0, mod.cutoffHz))
            v0.resonance = max(0.06, min(0.72, mod.resonance))
            if abs(mod.pitchBias) > 0.05 || mod.keyShiftSemitones != 0 {
                v0.frequencyHz = MusicalPitchMapper.mapFrequency(
                    padFreq * powf(2.0, mod.pitchBias * 0.75),
                    scale: activeScale,
                    rootSemitone: (activeRoot + mod.keyShiftSemitones) % 12,
                    customPitchClasses: config.customPitchClasses,
                    quantizeAmount: max(0.82, config.pitchQuantizeAmount),
                    previousHz: previousLeadHz
                )
            }
            let voice0Arp = arpeggiatedVoice(
                v0.frequencyHz,
                voice: voice0Config,
                voiceIndex: 0,
                config: config,
                chordIntervals: chord.chordIntervals,
                sessionElapsed: sessionElapsed,
                bpmOverride: routedArpeggiatorBPM(voiceIndex: 0, changes: routedGestureChanges)
                    ?? gestureArpSpeedNorm.map { 65.0 + $0 * 115.0 },
                motionMod: packet.motionIntensity,
                expressionMod: max(mouth, brow)
            )
            v0.frequencyHz = voice0Arp.frequencyHz
            v0.gain = min(0.65, max(0, mod.gain * 0.58 * voice0Config.volume)) * voice0Arp.gainScale
            if let arpCut = voice0Arp.cutoffHz {
                // Blend user gesture cutoff on top so Mouth/Frown Cutoff sweep is always dramatic
                v0.cutoffHz = max(140.0, min(6200.0, v0.cutoffHz * 0.72 + arpCut * 0.28))
            }
            if let arpRes = voice0Arp.resonance {
                v0.resonance = max(v0.resonance, arpRes * 0.65)
            }
            if let arpGlide = voice0Arp.glideRate {
                v0.pitchGlideRate = arpGlide
                v0.releaseRate = 0.0022
            }
            if let stepID = voice0Arp.stepID {
                v0.impulseID = stepID
                v0.impulseStrength = voice0Arp.isAccent ? min(1.0, v0.gain * 1.35) : v0.gain
                if v0.active {
                    midiArpeggiatorFrequencyHz = voice0Arp.frequencyHz
                    midiArpeggiatorStepID = stepID
                }
            }
            packet[0] = v0

            let exprRoot = (activeRoot + mod.keyShiftSemitones) % 12
            let finalChoirFreq = (abs(mod.pitchBias) > 0.05 || mod.keyShiftSemitones != 0)
                ? MusicalPitchMapper.mapFrequency(choirFreq * powf(2.0, mod.pitchBias * 0.75), scale: activeScale, rootSemitone: exprRoot, customPitchClasses: config.customPitchClasses, quantizeAmount: max(0.82, config.pitchQuantizeAmount))
                : choirFreq

            v1.engine = mod.engineOverride ?? voice1Config.engine
            v1.frequencyHz = configuredVoiceFrequency(
                finalChoirFreq,
                voice: voice1Config,
                chordIntervals: chord.chordIntervals,
                harmonyEnabled: config.harmonyEnabled
            )
            let voice1Arp = arpeggiatedVoice(
                v1.frequencyHz,
                voice: voice1Config,
                voiceIndex: 1,
                config: config,
                chordIntervals: chord.chordIntervals,
                sessionElapsed: sessionElapsed,
                bpmOverride: routedArpeggiatorBPM(voiceIndex: 1, changes: routedGestureChanges)
                    ?? gestureArpSpeedNorm.map { 65.0 + $0 * 115.0 },
                motionMod: packet.motionIntensity,
                expressionMod: max(mouth, brow)
            )
            v1.frequencyHz = voice1Arp.frequencyHz
            v1.gain = mod.gain * voice1Config.volume * voice1Arp.gainScale
            if v1.active, let stepID = voice1Arp.stepID {
                v1.impulseID = stepID
                v1.impulseStrength = voice1Arp.isAccent ? min(1.0, v1.gain * 1.35) : v1.gain
                if midiArpeggiatorFrequencyHz == nil {
                    midiArpeggiatorFrequencyHz = voice1Arp.frequencyHz
                    midiArpeggiatorStepID = stepID
                }
            }
            v1.cutoffHz = voice1Arp.cutoffHz.map { max($0, mod.cutoffHz * 0.45 + $0 * 0.55) } ?? mod.cutoffHz
            v1.resonance = voice1Arp.resonance.map { max(mod.resonance, $0) } ?? mod.resonance
            v1.timbre = max(
                0.12,
                min(
                    0.95,
                    mouth * 0.72 + smile * 0.18 + elbowSharpness * 0.22
                        + (activeExpr.source == .rearPerson ? reach * 0.45 : 0)
                        + (mod.expressionAmount - 0.5) * 0.24
                )
            )
            v1.vibratoDepth = mod.vibrato
            v1.pan = activeExpr.source == .rearPerson ? horiz * 0.90 : stanceAsymPan
            v1.pitchGlideRate = voice1Arp.glideRate ?? (activeExpr.source == .rearPerson ? 0.0015 : 0.0004)
            v1.releaseRate = 0.00008
            packet[1] = v1

            // Voice 2: Upper-octave shimmer bells lifted by raised eyebrows, Skyward stance, or arm lift
            let shimmerEnergy = max(brow, max(armLiftNorm > 0.6 ? (armLiftNorm - 0.6) * 2.2 : 0, activeExpr.armHeight > 0.55 ? (activeExpr.armHeight - 0.55) * 2.0 : 0))
            let voice2Config = config.synthVoices[2]
            if voice2Config.enabled && expressionGateIsOpen(for: voice2Config, state: activeExpr) {
                var v2 = VoiceControlTarget()
                v2.active = true
                v2.engine = voice2Config.engine
                v2.frequencyHz = configuredVoiceFrequency(
                    HarmonicProgressionEngine.chordFrequency(chord: chord, degreeIndex: 0, octave: 5),
                    voice: voice2Config,
                    chordIntervals: chord.chordIntervals,
                    harmonyEnabled: config.harmonyEnabled
                )
                let voice2Arp = arpeggiatedVoice(
                    v2.frequencyHz,
                    voice: voice2Config,
                    voiceIndex: 2,
                    config: config,
                    chordIntervals: chord.chordIntervals,
                    sessionElapsed: sessionElapsed,
                    bpmOverride: routedArpeggiatorBPM(voiceIndex: 2, changes: routedGestureChanges)
                        ?? gestureArpSpeedNorm.map { 65.0 + $0 * 115.0 },
                    motionMod: packet.motionIntensity,
                    expressionMod: max(mouth, brow)
                )
                v2.frequencyHz = voice2Arp.frequencyHz
                v2.gain = min(0.42, mod.gain) * voice2Config.volume * voice2Arp.gainScale
                if let stepID = voice2Arp.stepID, midiArpeggiatorFrequencyHz == nil {
                    v2.impulseID = stepID
                    v2.impulseStrength = voice2Arp.isAccent ? min(1.0, v2.gain * 1.35) : v2.gain
                    midiArpeggiatorFrequencyHz = voice2Arp.frequencyHz
                    midiArpeggiatorStepID = stepID
                }
                v2.cutoffHz = voice2Arp.cutoffHz ?? 5200
                v2.resonance = voice2Arp.resonance ?? 0.25
                if let arpGlide = voice2Arp.glideRate { v2.pitchGlideRate = arpGlide }
                v2.timbre = 0.65
                v2.pan = -stanceAsymPan * 0.6
                if voice2Arp.stepID == nil {
                    v2.impulseID = impulseID
                    v2.impulseStrength = shimmerEnergy
                } else {
                    v2.impulseID = voice2Arp.stepID!
                    v2.impulseStrength = max(shimmerEnergy, v2.gain)
                }
                packet[2] = v2
            }

            // Voice 3: Deep minor/sadness cello drone foundation when frowning
            let voice3Config = config.synthVoices[3]
            if voice3Config.enabled && expressionGateIsOpen(for: voice3Config, state: activeExpr) {
                var v3 = VoiceControlTarget()
                v3.active = true
                v3.engine = voice3Config.engine
                v3.frequencyHz = configuredVoiceFrequency(
                    HarmonicProgressionEngine.chordFrequency(chord: chord, degreeIndex: 0, octave: 2),
                    voice: voice3Config,
                    chordIntervals: chord.chordIntervals,
                    harmonyEnabled: config.harmonyEnabled
                )
                let voice3Arp = arpeggiatedVoice(
                    v3.frequencyHz,
                    voice: voice3Config,
                    voiceIndex: 3,
                    config: config,
                    chordIntervals: chord.chordIntervals,
                    sessionElapsed: sessionElapsed,
                    bpmOverride: routedArpeggiatorBPM(voiceIndex: 3, changes: routedGestureChanges)
                        ?? gestureArpSpeedNorm.map { 65.0 + $0 * 115.0 },
                    motionMod: packet.motionIntensity,
                    expressionMod: max(mouth, brow)
                )
                v3.frequencyHz = voice3Arp.frequencyHz
                v3.gain = min(0.48, mod.gain) * voice3Config.volume * voice3Arp.gainScale
                if let stepID = voice3Arp.stepID, midiArpeggiatorFrequencyHz == nil {
                    v3.impulseID = stepID
                    v3.impulseStrength = v3.gain
                    midiArpeggiatorFrequencyHz = voice3Arp.frequencyHz
                    midiArpeggiatorStepID = stepID
                }
                v3.cutoffHz = voice3Arp.cutoffHz ?? (480 + mouth * 1200)
                v3.resonance = voice3Arp.resonance ?? 0.22
                if let arpGlide = voice3Arp.glideRate { v3.pitchGlideRate = arpGlide }
                v3.timbre = min(0.7, frown * 0.8)
                if let stepID = voice3Arp.stepID { v3.impulseID = stepID; v3.impulseStrength = v3.gain }
                packet[3] = v3
            }

            if config.expressionPitchMonitor {
                for slot in 0...6 {
                    packet[slot] = VoiceControlTarget()
                }
                if activeExpr.detected {
                    let pitchNorm = activeExpr.value(for: config.expressionMonitorControl)
                    var monitorVoice = VoiceControlTarget()
                    monitorVoice.active = true
                    monitorVoice.engine = .analogSynth
                    monitorVoice.frequencyHz = MusicalPitchMapper.exponentialFrequency(
                        normalized: pitchNorm,
                        minHz: 130.81,
                        octaves: 2.0
                    )
                    monitorVoice.gain = 0.24
                    monitorVoice.cutoffHz = 2600
                    monitorVoice.resonance = 0.08
                    monitorVoice.pitchGlideRate = 0.00035
                    packet[6] = monitorVoice
                    headlineFreq = monitorVoice.frequencyHz
                }
            }

            headlineFreq = activeExpr.detected ? choirFreq : padFreq
            if config.expressionPitchMonitor && activeExpr.detected, packet.voice6.active {
                headlineFreq = packet.voice6.frequencyHz
            }
        }

        for change in routedGestureChanges {
            guard let voiceIndex = change.destination.voiceIndex,
                  (0..<4).contains(voiceIndex),
                  packet[voiceIndex].active else { continue }
            var voice = packet[voiceIndex]
            applyGestureTarget(change.target, value: change.value, voice: &voice, effects: &packet.effects)
            packet[voiceIndex] = voice
        }

        // The global Magic arpeggiator uses a dedicated layer unless a single sound is selected.
        let isRawMotionOnly = (config.mode == .motionSonification && config.sonificationStyle == .rawReality)
        let arpeggiatesSelectedVoices = config.mode == .theremin
            || config.mode == .dualHandTheremin
            || config.mode == .expression
        let gestureWantsArp = (gestureArpSpeedNorm ?? 0) > 0.12
        if (config.arpeggiator.enabled || gestureWantsArp) && !isRawMotionOnly && !arpeggiatesSelectedVoices {
            let elbowSharp: Float = expression.poseAngles.valid
                ? max(0, min(1, (165.0 - min(expression.poseAngles.leftElbowBendDeg, expression.poseAngles.rightElbowBendDeg)) / 110.0))
                : 0
            let modAmount = max(motion.motionMagnitude, max(expression.mouthOpenAmount, expression.bodyEnergy))
            var arpCfg = config.arpeggiator
            if let arpNorm = gestureArpSpeedNorm {
                arpCfg.bpm = 65.0 + arpNorm * 115.0
            }
            if let eng = gestureEngineOverride {
                arpCfg.engine = eng
            }
            var arpChord = chord
            if gestureKeyShift != 0 {
                arpChord = ChordVoicing(
                    name: chord.name,
                    rootSemitone: (chord.rootSemitone + gestureKeyShift) % 12,
                    chordIntervals: chord.chordIntervals,
                    scale: chord.scale,
                    mood: chord.mood
                )
            }
            let arpStep = ArpeggiatorEngine.evaluateStep(
                at: sessionElapsed,
                config: arpCfg,
                chord: arpChord,
                voiceIndex: 0,
                interplay: config.arpeggiator.interplayEnabled,
                motionMod: modAmount,
                expressionMod: elbowSharp
            )

            var arpVoice = VoiceControlTarget()
            arpVoice.active = true
            arpVoice.engine = arpCfg.engine
            arpVoice.frequencyHz = arpStep.frequencyHz
            arpVoice.gain = arpStep.gateGain
            arpVoice.cutoffHz = arpStep.cutoffHz
            arpVoice.resonance = arpStep.resonance
            arpVoice.timbre = max(0.25, min(0.92, 0.45 + modAmount * 0.45))
            arpVoice.pan = sinf(Float(sessionElapsed) * 0.9) * 0.42
            arpVoice.pitchGlideRate = arpStep.glideRate
            arpVoice.releaseRate = 0.00022
            arpVoice.impulseID = arpStep.stepIndex
            arpVoice.impulseStrength = arpStep.isAccent ? 1.0 : 0.72
            let arpVoiceIndex = config.arpeggiator.soundDestination.voiceIndex ?? 7
            packet[arpVoiceIndex] = arpVoice
            midiArpeggiatorFrequencyHz = arpStep.frequencyHz
            midiArpeggiatorStepID = arpStep.stepIndex

            if headlineFreq < 16 {
                headlineFreq = arpStep.frequencyHz
            }
        }
        if let audEngine = config.auditionEngine {
            let previewVoiceIndex = (0..<DSPControlPacket.maxVoices).contains(config.auditionVoiceIndex)
                ? config.auditionVoiceIndex
                : 6
            let synthVoiceConfig = config.synthVoices.first { $0.id == previewVoiceIndex }
            let handChannelConfig = config.handChannels.first { $0.id == previewVoiceIndex }
            let degree = synthVoiceConfig?.chordDegree ?? handChannelConfig?.chordDegree ?? 2
            let octaveOffset = synthVoiceConfig?.octaveOffset ?? handChannelConfig?.octaveOffset ?? 0
            let octave = 4 + octaveOffset
            let previewFreq = HarmonicProgressionEngine.chordFrequency(
                chord: chord,
                degreeIndex: degree,
                octave: octave
            )
            var audVoice = VoiceControlTarget()
            audVoice.active = true
            audVoice.engine = audEngine
            audVoice.frequencyHz = previewFreq
            audVoice.gain = 0.58
            audVoice.cutoffHz = 4600
            audVoice.resonance = 0.28
            audVoice.timbre = 0.68
            audVoice.pitchGlideRate = 0.005
            audVoice.releaseRate = 0.00018
            audVoice.impulseID = impulseID &+ 901
            audVoice.impulseStrength = 0.95
            packet[previewVoiceIndex] = audVoice
            packet.isMuted = false
            if headlineFreq < 16 {
                headlineFreq = previewFreq
            }
        }
        packet.swishBaseFreqHz = max(180.0, HarmonicProgressionEngine.chordFrequency(chord: chord, degreeIndex: 2, octave: 4))

        let note = headlineFreq > 16 ? MusicalPitchMapper.noteName(for: headlineFreq) : "—"
        return MappingOutput(
            packet: packet,
            activeFrequencyHz: headlineFreq,
            activeNoteLabel: note,
            chordName: chord.name,
            conductingLabel: conductingLabel,
            arpeggiatorFrequencyHz: midiArpeggiatorFrequencyHz,
            arpeggiatorStepID: midiArpeggiatorStepID
        )
    }
}

// MARK: - Non-Isolated Pipeline Bridge (Thread-Safe Real-Time ARKit -> DSP)

private final class SoundscapePipelineBridge: @unchecked Sendable {
    let lock = NSLock()
    let dsp: MultiVoiceSoundscapeDSP
    let motionAnalyzer = LiDARMotionAnalyzer()
    let handTracker = HandThereminTracker()
    let expressionTracker = ExpressionTracker()
    let personQueue = DispatchQueue(label: "com.timspinops.lidarsounds.personcheck", qos: .utility)

    var configSnapshot = SoundscapeMappingBuilder.ConfigSnapshot()
    var auditionUntilWallTime: TimeInterval = 0
    var auditionEngine: SynthEngineType?
    var auditionVoiceIndex: Int = 6
    var sharedTinyBoost: Float = 1.8
    var sessionStartTime: TimeInterval = Date().timeIntervalSinceReferenceDate
    var lastCameraPosition: SIMD3<Float>?
    var lastCameraTransform: simd_float4x4 = matrix_identity_float4x4
    var lastHandSubmitTime: TimeInterval = 0
    var latestMotion = MotionAnalysisSnapshot()
    var latestOrchestra: [OrchestraVoiceTelemetry] = []
    var latestAnchors: [UUID: LiDARMotionAnalyzer.RawOrchestraAnchor] = [:]
    var latestHeadlineFreq: Float = 0
    var latestHeadlineNote: String = "—"
    var latestArpeggiatorFrequencyHz: Float?
    var latestArpeggiatorStepID: UInt32?
    var latestChordName: String = "Cmaj9"
    var latestConductingLabel: String = ""
    var impulseCounter: UInt32 = 1
    var lastImpulseAt: TimeInterval = 0
    var swishCounter: UInt32 = 0
    var lastSwishAt: TimeInterval = 0
    var lastSwishWallTime: TimeInterval = 0
    var lastSwishDir: Float = 0
    var lastSwishIntensity: Float = 0
    var previousHandX: Float?
    var previousHandTime: TimeInterval = 0
    var lastOrchestraUpdate: TimeInterval = 0
    var lastPersonCheckAt: TimeInterval = 0
    var detectedPersonAnchor: LiDARMotionAnalyzer.RawOrchestraAnchor?
    var isCheckingPerson = false
    var touchPrimary: TrackedHandState?
    var touchSecondary: TrackedHandState?
    var touchHands: [TrackedHandState] = []
    var isTrueDepthSupportedFlag = false

    init(sampleRate: Double = 44100.0) {
        self.dsp = MultiVoiceSoundscapeDSP(sampleRate: sampleRate)
    }
}

// MARK: - Spatial Soundscape Engine Coordinator

@MainActor
final class SpatialSoundscapeEngine: NSObject, ObservableObject, ARSessionDelegate {
    // Instrument Controls
    @Published var mode: SoundscapeMode = .expression {
        didSet {
            syncConfigSnapshot()
            if oldValue != mode && !isApplyingPerformanceSelection {
                reconfigureARSessionForCurrentMode()
            }
        }
    }
    @Published var sonificationStyle: SonificationStyle = .musical { didSet { syncConfigSnapshot() } }
    @Published var selectedEngine: SynthEngineType = .analogSynth {
        didSet {
            if oldValue != selectedEngine {
                triggerSynthAuditionPreview()
            } else {
                syncConfigSnapshot()
            }
        }
    }
    @Published var scale: MusicalScale = .pentatonic { didSet { syncConfigSnapshot() } }
    @Published var rootSemitone: Int = 0 { didSet { syncConfigSnapshot() } }
    @Published var customPitchClasses: Set<Int> = [0, 2, 4, 7, 9] { didSet { syncConfigSnapshot() } }
    @Published var pitchQuantizeAmount: Float = 0 { didSet { syncConfigSnapshot() } }
    @Published var thereminNearMeters: Float = 0.20 {
        didSet {
            if thereminNearMeters >= thereminFarMeters {
                thereminFarMeters = min(2.0, thereminNearMeters + 0.08)
            }
            syncConfigSnapshot()
        }
    }
    @Published var thereminFarMeters: Float = 0.85 {
        didSet {
            if thereminFarMeters <= thereminNearMeters {
                thereminNearMeters = max(0.06, thereminFarMeters - 0.08)
            }
            syncConfigSnapshot()
        }
    }
    @Published var thereminMinFrequencyHz: Float = 110 { didSet { syncConfigSnapshot() } }
    @Published var thereminResonance: Float = 0.08 { didSet { syncConfigSnapshot() } }
    @Published var closerRaisesPitch: Bool = true { didSet { syncConfigSnapshot() } }
    @Published var holdHandWhenLost: Bool = false { didSet { syncConfigSnapshot() } }
    @Published var autoEvolveHarmony: Bool = true { didSet { syncConfigSnapshot() } }
    @Published var harmonyEnabled: Bool = true { didSet { syncConfigSnapshot() } }
    @Published var synthVoices: [SynthVoiceConfig] = SynthVoiceConfig.defaultVoices { didSet { syncConfigSnapshot() } }
    @Published private(set) var selectedVibe: SynthVibe?
    @Published var trackAllExpressions: Bool = true { didSet { syncConfigSnapshot() } }
    @Published var expressionPitchMonitor: Bool = false { didSet { syncConfigSnapshot() } }
    @Published var expressionMonitorControl: ExpressionControl = .smile { didSet { syncConfigSnapshot() } }
    @Published var sensorSource: SensorSourceMode = .frontTrueDepth {
        didSet {
            let isFront = (sensorSource == .frontTrueDepth)
            if useFrontTrueDepthForHands != isFront { useFrontTrueDepthForHands = isFront }
            let exprSrc: ExpressionCameraSource = isFront ? .frontTrueDepth : .rearPerson
            if expressionCameraSource != exprSrc { expressionCameraSource = exprSrc }
            syncConfigSnapshot()
            if oldValue != sensorSource && !isApplyingPerformanceSelection {
                reconfigureARSessionForCurrentMode()
            }
        }
    }
    @Published var lidarTracksDistance = false { didSet { syncConfigSnapshot() } }
    @Published var calibrationFeedback: String = ""
    @Published var expressionCameraSource: ExpressionCameraSource = .frontTrueDepth {
        didSet {
            syncConfigSnapshot()
            if mode == .expression && oldValue != expressionCameraSource && !isApplyingPerformanceSelection {
                reconfigureARSessionForCurrentMode()
            }
        }
    }
    @Published var useFrontTrueDepthForHands: Bool = true {
        didSet {
            syncConfigSnapshot()
            if (mode == .dualHandTheremin || mode == .theremin)
                && oldValue != useFrontTrueDepthForHands
                && !isApplyingPerformanceSelection {
                reconfigureARSessionForCurrentMode()
            }
        }
    }
    @Published var handChannels: [HandChannelConfig] = HandChannelConfig.defaultChannels { didSet { syncConfigSnapshot() } }
    @Published var handChannelCount: Int = 2 { didSet { syncConfigSnapshot() } }
    @Published var arpeggiator = ArpeggiatorConfig() { didSet { syncConfigSnapshot() } }
    @Published var swishEnabled: Bool = false { didSet { syncConfigSnapshot() } }
    @Published var gestureMapping = GestureMappingConfig() { didSet { syncConfigSnapshot() } }
    @Published var faceCalibration = FaceCalibrationConfig() {
        didSet {
            bridge.expressionTracker.setCalibration(faceCalibration)
        }
    }
    @Published var lastSwishDirection: Float = 0
    @Published var tinyMovementBoost: Float = 2.0 { didSet { syncTinyBoost() } }
    @Published var motionSmoothing: Float = 0.84 { didSet { syncConfigSnapshot() } }
    @Published var trackingSmoothing: Float = 0.78 {
        didSet {
            bridge.expressionTracker.setSmoothingRetention(trackingSmoothing)
            syncConfigSnapshot()
        }
    }
    @Published var sensorResponseRate: SensorResponseRate = .medium {
        didSet {
            trackingSmoothing = sensorResponseRate.smoothingRetention
            externalOutput.outputRateHz = sensorResponseRate.midiRateHz
            syncConfigSnapshot()
        }
    }
    @Published var layers: [SoundscapeLayerConfig] = SoundscapeLayerConfig.defaultLayers { didSet { syncConfigSnapshot() } }
    @Published var effects: AudioEffectsRack = .musicalDefault { didSet { syncConfigSnapshot() } }

    // Session & UX Toggles
    @Published var isMuted: Bool = false {
        didSet {
            syncConfigSnapshot()
            if isMuted { externalOutput.allNotesOff() }
        }
    }
    @Published private(set) var isSynthPreviewActive = false
    @Published var controllerOnly: Bool = false { didSet { syncConfigSnapshot() } }
    @Published var isAudioRunning: Bool = false
    @Published var showCameraFeed: Bool = true
    @Published var autoFlipThereminEnabled: Bool = true
    @Published var isUpsideDownThereminActive: Bool = false {
        didSet {
            syncConfigSnapshot()
            if oldValue != isUpsideDownThereminActive {
                reconfigureARSessionForCurrentMode()
            }
        }
    }
    @Published var statusBanner: String = "Sweep or wave in space — chords & layers evolve with you"
    @Published var trackingDiagnostic: String?

    // Live UI Telemetry (refreshed at 20 Hz from the real-time pipeline)
    @Published var motionSnapshot = MotionAnalysisSnapshot()
    @Published var handSnapshot = HandTrackingSnapshot()
    @Published var orchestraVoices: [OrchestraVoiceTelemetry] = []
    @Published var expressionState = ExpressionState()
    @Published var activeFrequencyHz: Float = 0
    @Published var activeNoteLabel: String = "—"
    @Published var currentChordLabel: String = "Cmaj9"
    @Published var conductingLabel: String = ""
    @Published var waveformSamples: [Float] = Array(repeating: 0, count: 64)
    @Published var meterLeft: Float = 0
    @Published var meterRight: Float = 0
    @Published var loopState: AudioLoopRecorder.State = .idle
    @Published var isRecordingWAV: Bool = false
    @Published var lastRecordingURL: URL? = nil
    @Published var activePresetName: String = "Obsidian VA"
    @Published var userPresets: [AuralisPreset] = AuralisPresetStore.load()
    @Published var activeTouchNormalized: CGPoint? = nil

    let isLiDARSupported: Bool = {
        #if !targetEnvironment(simulator)
        return ARWorldTrackingConfiguration.supportsFrameSemantics(.sceneDepth)
            || ARWorldTrackingConfiguration.supportsFrameSemantics(.smoothedSceneDepth)
        #else
        return false
        #endif
    }()

    let isTrueDepthSupported: Bool = {
        #if !targetEnvironment(simulator)
        return ARFaceTrackingConfiguration.isSupported
        #else
        return false
        #endif
    }()

    let arSession = ARSession()
    let externalOutput = ExternalOutputBridge()
    let store = AuralisStore()
    nonisolated let loopRecorder = AudioLoopRecorder(sampleRate: 44100.0)
    nonisolated private let bridge = SoundscapePipelineBridge(sampleRate: 44100.0)

    private var synthPreviewGeneration: UInt64 = 0
    private var audioEngine: AVAudioEngine?
    private var sourceNode: AVAudioSourceNode?
    private var wavFile: AVAudioFile?
    private var wavTempURL: URL?
    private let motionManager = CMMotionManager()
    private var isRunningSession = false
    private var isApplyingPerformanceSelection = false

    // CoreMotion flip hysteresis
    private var previousModeBeforeFlip: SoundscapeMode?
    private var upsideDownSince: TimeInterval?
    private var uprightSince: TimeInterval?
    private var uiRefreshTimer: Timer?

    override init() {
        super.init()
        bridge.isTrueDepthSupportedFlag = isTrueDepthSupported
        bridge.expressionTracker.setSmoothingRetention(trackingSmoothing)
        syncTinyBoost()
        arSession.delegate = self
        syncConfigSnapshot()
    }

    func start() {
        guard !isRunningSession else { return }
        UIApplication.shared.isIdleTimerDisabled = true
        bridge.lock.lock()
        bridge.sessionStartTime = Date().timeIntervalSinceReferenceDate
        bridge.lock.unlock()
        bridge.motionAnalyzer.reset()
        bridge.handTracker.reset()
        bridge.expressionTracker.reset()
        isRunningSession = true
        startAudioEngine()
        reconfigureARSessionForCurrentMode()
        startCoreMotion()
        startUITimer()
    }

    func stop() {
        isRunningSession = false
        uiRefreshTimer?.invalidate()
        uiRefreshTimer = nil
        motionManager.stopDeviceMotionUpdates()
        arSession.pause()
        stopAudioEngine()
        externalOutput.allNotesOff()
        UIApplication.shared.isIdleTimerDisabled = false
    }

    func toggleMute() {
        isMuted.toggle()
        if isMuted {
            clearLoop()
        }
    }

    func selectPerformance(mode: SoundscapeMode, sensor: SensorSourceMode) {
        guard self.mode != mode || sensorSource != sensor else { return }
        isApplyingPerformanceSelection = true
        sensorSource = sensor
        self.mode = mode
        isApplyingPerformanceSelection = false
        reconfigureARSessionForCurrentMode()
    }

    func randomizeSetup() {
        let warmEngines: [SynthEngineType] = [.ambientPad, .analogSynth, .physicalModeling, .granularSynth, .drone, .choir]
        if let eng = warmEngines.randomElement() { selectedEngine = eng }
        let scales: [MusicalScale] = [.pentatonic, .major, .minor, .dorian, .lydian]
        if let sc = scales.randomElement() { scale = sc }
        rootSemitone = Int.random(in: 0..<12)
        effects.echo.amount = Float.random(in: 0.25...0.65)
        effects.reverb.amount = Float.random(in: 0.40...0.78)
        effects.chorus.amount = Float.random(in: 0.20...0.60)

        let fxPool: [GestureEffectTarget] = [.filterCutoff, .pitch, .echo, .reverb, .resonance, .vibrato, .synthEngine, .musicalKey]
        gestureMapping.fingerCountTarget = fxPool.randomElement() ?? .filterCutoff
        gestureMapping.handSizeTarget = fxPool.randomElement() ?? .resonance
        gestureMapping.twoHandSpreadTarget = .off
        gestureMapping.mouthOpenTarget = fxPool.randomElement() ?? .filterCutoff
        gestureMapping.smileTarget = fxPool.randomElement() ?? .echo
        gestureMapping.browRaiseTarget = fxPool.randomElement() ?? .reverb
        calibrationFeedback = "Shuffled: \(selectedEngine.rawValue) · \(scale.rawValue)"
        statusBanner = calibrationFeedback
    }

    func applyVibe(_ vibe: SynthVibe) {
        var rack = AudioEffectsRack()
        var voices = synthVoices
        var channelEngines: [SynthEngineType]
        for index in voices.indices {
            voices[index].arpeggiatorEnabled = false
        }
        arpeggiator.acidSlideEnabled = false
        switch vibe {
        case .warm:
            channelEngines = [.analogSynth, .ambientPad, .fmSynth, .bell]
            selectedEngine = .analogSynth
            voices[0].engine = .analogSynth
            voices[0].enabled = true
            voices[0].octaveOffset = -1
            voices[1].engine = .ambientPad
            voices[1].enabled = true
            voices[1].octaveOffset = -1
            voices[2].engine = .fmSynth
            voices[2].enabled = false
            voices[3].engine = .bell
            rack.reverb = AudioEffectSlot(enabled: true, amount: 0.78, motionMod: 0.20)
            rack.echo = AudioEffectSlot(enabled: true, amount: 0.62, motionMod: 0.16)
            rack.chorus = AudioEffectSlot(enabled: true, amount: 0.28, motionMod: 0.10)
            rack.tapeSaturation = AudioEffectSlot(enabled: false, amount: 0.0, motionMod: 0.0)
            arpeggiator.enabled = false
            arpeggiator.pattern = .upDown
            arpeggiator.bpm = 104
            arpeggiator.filterCutoffHz = 420
            arpeggiator.filterResonance = 0.20
            arpeggiator.interplayEnabled = false
        case .space:
            channelEngines = [.ambientPad, .choir, .bell, .fmSynth]
            selectedEngine = .ambientPad
            voices[0].engine = .ambientPad
            voices[0].enabled = true
            voices[0].octaveOffset = -1
            voices[1].engine = .choir
            voices[1].enabled = true
            voices[1].octaveOffset = -1
            voices[2].engine = .bell
            voices[2].enabled = false
            voices[3].engine = .fmSynth
            rack.reverb = AudioEffectSlot(enabled: true, amount: 0.88, motionMod: 0.18)
            rack.echo = AudioEffectSlot(enabled: true, amount: 0.74, motionMod: 0.16)
            rack.chorus = AudioEffectSlot(enabled: true, amount: 0.30, motionMod: 0.10)
            rack.tapeSaturation = AudioEffectSlot(enabled: false, amount: 0.0, motionMod: 0.0)
            arpeggiator.enabled = false
            arpeggiator.pattern = .spaceCascade
            arpeggiator.bpm = 96
            arpeggiator.filterCutoffHz = 380
            arpeggiator.filterResonance = 0.18
            arpeggiator.interplayEnabled = false
        case .glass:
            channelEngines = [.fmSynth, .bell, .ambientPad, .choir]
            selectedEngine = .fmSynth
            voices[0].engine = .fmSynth
            voices[0].enabled = true
            voices[0].octaveOffset = -1
            voices[1].engine = .bell
            voices[1].enabled = true
            voices[1].octaveOffset = 0
            voices[2].engine = .ambientPad
            voices[2].enabled = true
            voices[3].engine = .choir
            rack.reverb = AudioEffectSlot(enabled: true, amount: 0.78, motionMod: 0.18)
            rack.echo = AudioEffectSlot(enabled: true, amount: 0.66, motionMod: 0.15)
            rack.chorus = AudioEffectSlot(enabled: true, amount: 0.28, motionMod: 0.10)
            rack.tapeSaturation = AudioEffectSlot(enabled: false, amount: 0.0, motionMod: 0.0)
            arpeggiator.enabled = false
            arpeggiator.pattern = .shimmer
            arpeggiator.bpm = 112
            arpeggiator.filterCutoffHz = 520
            arpeggiator.filterResonance = 0.20
            arpeggiator.interplayEnabled = false
        case .pulse:
            // Smooth Lush Trance Showcase (zero chainsaw/distortion)
            channelEngines = [.analogSynth, .ambientPad, .bell, .fmSynth]
            selectedEngine = .analogSynth
            voices[0].engine = .analogSynth
            voices[0].enabled = true
            voices[0].octaveOffset = -1
            voices[1].engine = .ambientPad
            voices[1].enabled = true
            voices[1].octaveOffset = -1
            voices[2].engine = .bell
            voices[2].enabled = true
            voices[3].engine = .fmSynth
            rack.reverb = AudioEffectSlot(enabled: true, amount: 0.74, motionMod: 0.18)
            rack.echo = AudioEffectSlot(enabled: true, amount: 0.64, motionMod: 0.16)
            rack.chorus = AudioEffectSlot(enabled: true, amount: 0.24, motionMod: 0.10)
            rack.tapeSaturation = AudioEffectSlot(enabled: false, amount: 0.0, motionMod: 0.0)
            arpeggiator.enabled = true
            arpeggiator.interplayEnabled = true
            arpeggiator.pattern = .tranceGate
            arpeggiator.bpm = 124
            arpeggiator.filterCutoffHz = 480
            arpeggiator.filterResonance = 0.24
            arpeggiator.octaveSpan = 1
            arpeggiator.evolveAmount = 0.0
        case .acid:
            // Deep Smooth Sub-Bass Groove (zero gritty distortion)
            channelEngines = [.drone, .analogSynth, .fmSynth, .bell]
            selectedEngine = .drone
            voices[0].engine = .drone
            voices[0].enabled = true
            voices[0].octaveOffset = -1
            voices[1].engine = .analogSynth
            voices[1].enabled = true
            voices[1].octaveOffset = -1
            voices[2].engine = .fmSynth
            voices[2].enabled = false
            voices[3].engine = .bell
            rack.reverb = AudioEffectSlot(enabled: true, amount: 0.68, motionMod: 0.16)
            rack.echo = AudioEffectSlot(enabled: true, amount: 0.64, motionMod: 0.16)
            rack.chorus = AudioEffectSlot(enabled: true, amount: 0.22, motionMod: 0.10)
            rack.tapeSaturation = AudioEffectSlot(enabled: false, amount: 0.0, motionMod: 0.0)
            arpeggiator.enabled = true
            arpeggiator.pattern = .acid303
            arpeggiator.bpm = 122
            arpeggiator.filterCutoffHz = 420
            arpeggiator.filterResonance = 0.34
            arpeggiator.acidSlideEnabled = false
            arpeggiator.interplayEnabled = false
        case .dream:
            // Pure Lush Chillout Pad + Soft Rhodes + Smooth Choir (zero arpeggiator/distortion)
            channelEngines = [.ambientPad, .fmSynth, .choir, .bell]
            selectedEngine = .ambientPad
            voices[0].engine = .ambientPad
            voices[0].enabled = true
            voices[0].octaveOffset = -1
            voices[1].engine = .fmSynth
            voices[1].enabled = true
            voices[1].octaveOffset = -1
            voices[2].engine = .choir
            voices[2].enabled = true
            voices[2].octaveOffset = -1
            voices[3].engine = .bell
            rack.reverb = AudioEffectSlot(enabled: true, amount: 0.86, motionMod: 0.18)
            rack.echo = AudioEffectSlot(enabled: true, amount: 0.72, motionMod: 0.16)
            rack.chorus = AudioEffectSlot(enabled: true, amount: 0.28, motionMod: 0.10)
            rack.tapeSaturation = AudioEffectSlot(enabled: false, amount: 0.0, motionMod: 0.0)
            arpeggiator.enabled = false
            arpeggiator.pattern = .polyrhythm
            arpeggiator.bpm = 104
            arpeggiator.filterCutoffHz = 420
            arpeggiator.filterResonance = 0.18
            arpeggiator.interplayEnabled = false
        }
        var channels = handChannels
        for index in channels.indices where index < channelEngines.count {
            channels[index].engine = channelEngines[index]
        }
        handChannels = channels
        synthVoices = voices
        effects = rack
        selectedVibe = vibe
        statusBanner = "\(vibe.rawValue) vibe"
    }

    /// Enables interactive 1–4 finger touch control (works in Simulator and tactile on-device play).
    func updateTouches(_ points: [CGPoint], canvasSize: CGSize) {
        let w = max(1, Float(canvasSize.width))
        let h = max(1, Float(canvasSize.height))
        let minRange = max(0.06, thereminNearMeters)
        let maxRange = max(minRange + 0.05, thereminFarMeters)

        let mapped: [TrackedHandState] = points.prefix(4).enumerated().map { idx, pt in
            let nx = max(0, min(1, Float(pt.x) / w))
            let ny = max(0, min(1, Float(pt.y) / h))
            let dist = minRange + (1.0 - nx) * (maxRange - minRange)
            return TrackedHandState(
                slotIndex: idx,
                detected: true,
                screenPosition: SIMD2<Float>(nx, ny),
                distanceMeters: dist,
                heightNormalized: max(0, min(1, 1.0 - ny)),
                velocity: 0.45,
                acceleration: 1.2,
                pinchOpenness: max(0, min(1, 1.0 - ny))
            )
        }

        bridge.lock.lock()
        bridge.touchHands = mapped
        bridge.touchPrimary = mapped.first
        bridge.touchSecondary = mapped.count > 1 ? mapped[1] : nil
        bridge.lock.unlock()

        if let first = mapped.first {
            activeTouchNormalized = CGPoint(x: CGFloat(first.screenPosition.x), y: CGFloat(first.screenPosition.y))
        } else {
            activeTouchNormalized = nil
        }

        if !isLiDARSupported || !mapped.isEmpty {
            pushTouchFallbackAudio()
        }
    }

    // MARK: - Studio Performance Actions (Calibration, Looper, WAV, Presets)

    func calibrateSensors() {
        bridge.motionAnalyzer.reset()
        bridge.handTracker.reset()
        bridge.expressionTracker.reset()
        calibrationFeedback = "Motion & hands zeroed"
        statusBanner = calibrationFeedback
    }

    func calibrateFaceNeutral() {
        if sensorSource != .frontTrueDepth {
            sensorSource = .frontTrueDepth
        }
        faceCalibration = bridge.expressionTracker.captureNeutral()
        calibrationFeedback = "Neutral captured (mouth \(Int(faceCalibration.neutralMouth * 100))%)"
        statusBanner = calibrationFeedback
    }

    func calibrateFaceWide() {
        if sensorSource != .frontTrueDepth {
            sensorSource = .frontTrueDepth
        }
        faceCalibration = bridge.expressionTracker.captureWideMax()
        calibrationFeedback = "Wide mouth range set (max \(Int(faceCalibration.maxMouth * 100))%)"
        statusBanner = calibrationFeedback
    }

    func calibrateHandNear() {
        let distances = handSnapshot.hands.filter(\.detected).map(\.distanceMeters)
        let detectedDistances = distances.isEmpty
            ? [handSnapshot.primaryHand, handSnapshot.secondaryHand].filter(\.detected).map(\.distanceMeters)
            : distances
        guard let distance = detectedDistances.min() else {
            calibrationFeedback = "Hold a hand in view before setting NEAR"
            return
        }
        thereminNearMeters = max(0.06, distance)
        calibrationFeedback = String(format: "NEAR set · %.2f m", thereminNearMeters)
        statusBanner = calibrationFeedback
    }

    func calibrateHandFar() {
        let distances = handSnapshot.hands.filter(\.detected).map(\.distanceMeters)
        let detectedDistances = distances.isEmpty
            ? [handSnapshot.primaryHand, handSnapshot.secondaryHand].filter(\.detected).map(\.distanceMeters)
            : distances
        guard let distance = detectedDistances.max() else {
            calibrationFeedback = "Hold a hand in view before setting FAR"
            return
        }
        thereminFarMeters = max(thereminNearMeters + 0.08, distance)
        calibrationFeedback = String(format: "FAR set · %.2f m", thereminFarMeters)
        statusBanner = calibrationFeedback
    }

    func calibrateExpression(_ control: ExpressionControl, atActive: Bool) {
        guard let calibration = bridge.expressionTracker.captureCalibration(control, atActive: atActive) else {
            calibrationFeedback = "Hold \(control.rawValue.lowercased()) steady, then try again"
            return
        }
        faceCalibration = calibration
        calibrationFeedback = "\(control.rawValue) \(atActive ? "active" : "rest") captured"
        statusBanner = calibrationFeedback
    }

    func currentRawExpressionValue(for control: ExpressionControl) -> Float? {
        bridge.expressionTracker.currentRawValue(for: control)
    }

    func cycleLoop() {
        loopState = loopRecorder.cycleAction()
    }

    func clearLoop() {
        loopState = loopRecorder.clear()
    }

    func toggleWAVRecording() {
        if isRecordingWAV {
            stopWAVRecording()
            return
        }
        guard let engine = audioEngine, isAudioRunning else {
            statusBanner = "Audio not running"
            return
        }
        let mixer = engine.mainMixerNode
        let format = mixer.outputFormat(forBus: 0)
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("SoundJester_\(Int(Date().timeIntervalSince1970)).wav")
        do {
            let file = try AVAudioFile(forWriting: url, settings: format.settings)
            wavFile = file
            wavTempURL = url
            mixer.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
                try? file.write(from: buffer)
            }
            isRecordingWAV = true
            statusBanner = "Recording stereo WAV..."
        } catch {
            statusBanner = "WAV record failed: \(error.localizedDescription)"
        }
    }

    private func stopWAVRecording() {
        guard isRecordingWAV else { return }
        audioEngine?.mainMixerNode.removeTap(onBus: 0)
        wavFile = nil
        isRecordingWAV = false
        if let url = wavTempURL {
            lastRecordingURL = url
            statusBanner = "Recording ready to share"
        }
    }

    func applyPreset(_ preset: AuralisPreset) {
        if let m = SoundscapeMode(rawValue: preset.modeRaw) { mode = m }
        if let eng = SynthEngineType(rawValue: preset.engineRaw) { selectedEngine = eng }
        if let sc = MusicalScale(rawValue: preset.scaleRaw) { scale = sc }
        rootSemitone = preset.rootSemitone
        arpeggiator.enabled = preset.arpEnabled
        effects.echo.amount = preset.echoAmount
        effects.reverb.amount = preset.reverbAmount
        effects.chorus.amount = preset.chorusAmount
        effects.delay.amount = preset.delayAmount
        effects.tapeSaturation.amount = preset.tapeAmount
        activePresetName = preset.name
        statusBanner = "Preset: \(preset.name)"
    }

    func saveCurrentPreset(name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let preset = AuralisPreset(
            name: trimmed,
            modeRaw: mode.rawValue,
            engineRaw: selectedEngine.rawValue,
            scaleRaw: scale.rawValue,
            rootSemitone: rootSemitone,
            arpEnabled: arpeggiator.enabled,
            echoAmount: effects.echo.amount,
            reverbAmount: effects.reverb.amount,
            chorusAmount: effects.chorus.amount,
            delayAmount: effects.delay.amount,
            tapeAmount: effects.tapeSaturation.amount
        )
        userPresets.removeAll { $0.name.caseInsensitiveCompare(trimmed) == .orderedSame }
        userPresets.insert(preset, at: 0)
        AuralisPresetStore.save(userPresets)
        activePresetName = trimmed
    }

    func deleteUserPreset(_ preset: AuralisPreset) {
        userPresets.removeAll { $0.id == preset.id }
        AuralisPresetStore.save(userPresets)
    }

    func setSynthVoiceEngine(id: Int, engine: SynthEngineType) {
        updateSynthVoice(id: id) { $0.engine = engine }
        triggerSynthAuditionPreview(engine: engine, voiceIndex: id)
    }

    func updateSynthVoice(id: Int, _ update: (inout SynthVoiceConfig) -> Void) {
        guard let index = synthVoices.firstIndex(where: { $0.id == id }) else { return }
        var voices = synthVoices
        update(&voices[index])
        synthVoices = voices
    }

    func previewSynthVoice(id: Int) {
        guard let voice = synthVoices.first(where: { $0.id == id }) else { return }
        triggerSynthAuditionPreview(engine: voice.engine, voiceIndex: id)
    }

    func previewHandChannel(id: Int) {
        guard let channel = handChannels.first(where: { $0.id == id }) else { return }
        triggerSynthAuditionPreview(engine: channel.engine, voiceIndex: id)
    }

    func selectMainSynthEngine(_ engine: SynthEngineType) {
        selectedEngine = engine
        triggerSynthAuditionPreview(engine: engine)
    }

    func setSynthVoiceGate(id: Int, control: ExpressionControl?) {
        guard let index = synthVoices.firstIndex(where: { $0.id == id }) else { return }
        var voices = synthVoices
        voices[index].expressionGate = control
        synthVoices = voices
    }

    func setHandChannelGate(id: Int, control: ExpressionControl?) {
        guard let index = handChannels.firstIndex(where: { $0.id == id }) else { return }
        var channels = handChannels
        channels[index].expressionGate = control
        handChannels = channels
    }

    func setHandChannelEngine(id: Int, engine: SynthEngineType) {
        updateHandChannel(id: id) { $0.engine = engine }
        triggerSynthAuditionPreview(engine: engine, voiceIndex: id)
    }

    func updateHandChannel(id: Int, _ update: (inout HandChannelConfig) -> Void) {
        guard let index = handChannels.firstIndex(where: { $0.id == id }) else { return }
        var channels = handChannels
        update(&channels[index])
        handChannels = channels
    }

    func setGestureTarget(_ target: GestureEffectTarget, for control: ExpressionControl) {
        var mapping = gestureMapping
        switch control {
        case .smile: mapping.smileTarget = target
        case .frown: mapping.frownTarget = target
        case .mouth: mapping.mouthOpenTarget = target
        case .leftBrow: mapping.leftBrowTarget = target
        case .rightBrow: mapping.rightBrowTarget = target
        case .leftEye: mapping.leftEyeTarget = target
        case .rightEye: mapping.rightEyeTarget = target
        case .headTiltLeft, .headTiltRight: mapping.headTiltTarget = target
        case .reach: mapping.reachTarget = target
        case .armSpread: mapping.armSpreadTarget = target
        case .horizontal: mapping.horizontalTarget = target
        }
        gestureMapping = mapping
    }

    func setSupplementalGestureTarget(_ target: GestureEffectTarget, for id: String) {
        var mapping = gestureMapping
        switch id {
        case "fingers": mapping.fingerCountTarget = target
        case "size": mapping.handSizeTarget = target
        case "spread": mapping.twoHandSpreadTarget = target
        default: return
        }
        gestureMapping = mapping
    }

    func setGestureSoundDestination(_ destination: SoundDestination, for control: ExpressionControl) {
        var mapping = gestureMapping
        mapping.soundDestinations[control] = destination
        gestureMapping = mapping
    }

    func updateArpeggiator(_ update: (inout ArpeggiatorConfig) -> Void) {
        var config = arpeggiator
        update(&config)
        arpeggiator = config
    }

    // MARK: - Private Sync Helpers

    private func syncConfigSnapshot() {
        var snap = SoundscapeMappingBuilder.ConfigSnapshot(
            mode: mode,
            lidarTracksDistance: lidarTracksDistance,
            sonificationStyle: sonificationStyle,
            selectedEngine: selectedEngine,
            scale: scale,
            rootSemitone: rootSemitone,
            customPitchClasses: customPitchClasses,
            pitchQuantizeAmount: pitchQuantizeAmount,
            thereminNearMeters: thereminNearMeters,
            thereminFarMeters: thereminFarMeters,
            thereminMinFrequencyHz: thereminMinFrequencyHz,
            thereminResonance: thereminResonance,
            motionSmoothing: motionSmoothing,
            trackingSmoothing: trackingSmoothing,
            sensorResponseRate: sensorResponseRate,
            closerRaisesPitch: closerRaisesPitch,
            holdHandWhenLost: holdHandWhenLost,
            handChannelCount: handChannelCount,
            autoEvolveHarmony: autoEvolveHarmony,
            expressionCameraSource: expressionCameraSource,
            useFrontTrueDepthForHands: useFrontTrueDepthForHands,
            handChannels: handChannels,
            synthVoices: synthVoices,
            harmonyEnabled: harmonyEnabled,
            layers: layers,
            effects: effects,
            arpeggiator: arpeggiator,
            swishEnabled: swishEnabled,
            gestureMapping: gestureMapping,
            trackAllExpressions: trackAllExpressions,
            expressionPitchMonitor: expressionPitchMonitor,
            expressionMonitorControl: expressionMonitorControl,
            useFrontTrueDepthGlobal: sensorSource == .frontTrueDepth,
            isUpsideDown: isUpsideDownThereminActive,
            isMuted: isMuted || (controllerOnly && !expressionPitchMonitor)
        )
        bridge.lock.lock()
        let audActive = CFAbsoluteTimeGetCurrent() < bridge.auditionUntilWallTime
        snap.auditionEngine = audActive ? bridge.auditionEngine : nil
        snap.auditionVoiceIndex = bridge.auditionVoiceIndex
        bridge.configSnapshot = snap
        bridge.lock.unlock()

        if !isLiDARSupported {
            pushTouchFallbackAudio()
        }
    }

    private func triggerSynthAuditionPreview(engine: SynthEngineType? = nil, voiceIndex: Int = 6) {
        synthPreviewGeneration &+= 1
        let generation = synthPreviewGeneration
        isSynthPreviewActive = true
        bridge.lock.lock()
        bridge.auditionEngine = engine ?? selectedEngine
        bridge.auditionVoiceIndex = voiceIndex
        bridge.auditionUntilWallTime = CFAbsoluteTimeGetCurrent() + 0.55
        bridge.impulseCounter &+= 1
        bridge.lock.unlock()
        syncConfigSnapshot()
        pushTouchFallbackAudio()

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.58) { [weak self] in
            guard let self, self.synthPreviewGeneration == generation else { return }
            self.isSynthPreviewActive = false
            self.syncConfigSnapshot()
        }
    }

    private func syncTinyBoost() {
        bridge.lock.lock()
        bridge.sharedTinyBoost = tinyMovementBoost
        bridge.lock.unlock()
    }

    private func pushTouchFallbackAudio() {
        bridge.lock.lock()
        let tp = bridge.touchPrimary
        let ts = bridge.touchSecondary
        let th = bridge.touchHands
        let startTime = bridge.sessionStartTime
        bridge.lock.unlock()

        let elapsed = max(0, Date().timeIntervalSinceReferenceDate - startTime)
        var motion = MotionAnalysisSnapshot()
        if let tp, tp.detected {
            motion.motionMagnitude = 0.65
            motion.rawMagnitude = 0.55
            motion.motionSpeed = 0.9
            motion.motionSmoothness = 0.85
            motion.proximityMeters = tp.distanceMeters
            motion.motionDirection = SIMD2<Float>((tp.screenPosition.x - 0.5) * 2.0, (0.5 - tp.screenPosition.y) * 2.0)
            motion.harmonicComplexity = 0.65
            let targetZone: SpatialZone = tp.screenPosition.x < 0.35 ? .left : (tp.screenPosition.x > 0.65 ? .right : .center)
            for z in SpatialZone.allCases {
                let isHit = (z == targetZone) || (z == .near && tp.distanceMeters < 0.22) || (z == .far && tp.distanceMeters >= 0.22)
                motion.zones[z] = ZoneMotionMetrics(
                    energy: isHit ? 0.78 : 0.06,
                    proximityMeters: tp.distanceMeters,
                    velocity: isHit ? 1.1 : 0.1,
                    verticalCenter: tp.heightNormalized,
                    centroid: tp.screenPosition
                )
            }
        }

        let syntheticOrchestra: [OrchestraVoiceTelemetry] = [
            OrchestraVoiceTelemetry(id: "sim-desk", role: .desk, label: "Desk · Bell Tones", screenPosition: SIMD2<Float>(0.50, 0.58), azimuth: 0.0, distanceMeters: 1.1, energy: tp != nil ? 0.78 : 0.42, frequencyHz: OrchestraRole.desk.baseFrequencyHz),
            OrchestraVoiceTelemetry(id: "sim-wall", role: .wall, label: "Wall · Ambient Pad", screenPosition: SIMD2<Float>(0.20, 0.42), azimuth: -0.6, distanceMeters: 2.1, energy: 0.24, frequencyHz: OrchestraRole.wall.baseFrequencyHz),
            OrchestraVoiceTelemetry(id: "sim-chair", role: .chair, label: "Chair · Warm Bass", screenPosition: SIMD2<Float>(0.78, 0.55), azimuth: 0.55, distanceMeters: 1.6, energy: 0.18, frequencyHz: OrchestraRole.chair.baseFrequencyHz)
        ]

        bridge.lock.lock()
        let cfg = bridge.configSnapshot
        bridge.impulseCounter &+= 1
        let imp = bridge.impulseCounter
        bridge.latestMotion = motion
        if cfg.mode == .environmentalOrchestra && bridge.latestOrchestra.isEmpty {
            bridge.latestOrchestra = syntheticOrchestra
        }
        let orch = bridge.latestOrchestra
        let prevFreq: Float? = bridge.latestHeadlineFreq > 20 ? bridge.latestHeadlineFreq : nil
        bridge.lock.unlock()

        let mapped = SoundscapeMappingBuilder.buildControlPacket(
            config: cfg,
            motion: motion,
            hands: bridge.handTracker.currentSnapshot(),
            orchestraVoices: orch,
            expression: bridge.expressionTracker.currentState(),
            sessionElapsed: elapsed,
            touchPrimary: tp,
            touchSecondary: ts,
            touchHands: th,
            impulseID: imp,
            previousLeadHz: prevFreq
        )
        bridge.dsp.updateControl(mapped.packet)
        bridge.lock.lock()
        bridge.latestHeadlineFreq = mapped.activeFrequencyHz
        bridge.latestHeadlineNote = mapped.activeNoteLabel
        bridge.latestChordName = mapped.chordName
        bridge.latestConductingLabel = mapped.conductingLabel
        bridge.latestArpeggiatorFrequencyHz = mapped.arpeggiatorFrequencyHz
        bridge.latestArpeggiatorStepID = mapped.arpeggiatorStepID
        bridge.lock.unlock()
        activeFrequencyHz = mapped.activeFrequencyHz
        activeNoteLabel = mapped.activeNoteLabel
        currentChordLabel = mapped.chordName
        conductingLabel = mapped.conductingLabel
        if cfg.mode == .environmentalOrchestra {
            orchestraVoices = orch
        }
    }

    // MARK: - AVAudioEngine Low-Latency Setup

    private func startAudioEngine() {
        stopAudioEngine()

        do {
            let avSession = AVAudioSession.sharedInstance()
            try avSession.setCategory(.playback, mode: .default, options: [.mixWithOthers])
            try avSession.setPreferredSampleRate(44100.0)
            try avSession.setPreferredIOBufferDuration(0.01)
            try avSession.setActive(true)
        } catch {
            statusBanner = "Audio setup note: \(error.localizedDescription)"
        }

        let engine = AVAudioEngine()
        let hwFormat = engine.outputNode.outputFormat(forBus: 0)
        let targetSR = (hwFormat.sampleRate > 8000 && abs(hwFormat.sampleRate - Double(bridge.dsp.sampleRate)) < 100)
            ? hwFormat.sampleRate
            : Double(bridge.dsp.sampleRate)

        guard let renderFormat = AVAudioFormat(standardFormatWithSampleRate: targetSR, channels: 2) else {
            return
        }

        let dspRef = bridge.dsp
        let loopRef = loopRecorder
        let node = AVAudioSourceNode(format: renderFormat) { _, _, frameCount, audioBufferList -> OSStatus in
            let abl = UnsafeMutableAudioBufferListPointer(audioBufferList)
            guard abl.count >= 2,
                  let leftPtr = abl[0].mData?.assumingMemoryBound(to: Float.self),
                  let rightPtr = abl[1].mData?.assumingMemoryBound(to: Float.self) else {
                if let first = abl.first?.mData?.assumingMemoryBound(to: Float.self) {
                    memset(first, 0, Int(frameCount) * MemoryLayout<Float>.stride)
                }
                return noErr
            }
            dspRef.render(frameCount: Int(frameCount), left: leftPtr, right: rightPtr)
            loopRef.processAudio(frameCount: Int(frameCount), left: leftPtr, right: rightPtr)
            return noErr
        }

        engine.attach(node)
        engine.connect(node, to: engine.mainMixerNode, format: renderFormat)
        engine.mainMixerNode.outputVolume = 1.0

        do {
            try engine.start()
            self.audioEngine = engine
            self.sourceNode = node
            self.isAudioRunning = true
        } catch {
            self.isAudioRunning = false
            statusBanner = "Audio engine failed: \(error.localizedDescription)"
        }
    }

    private func stopAudioEngine() {
        stopWAVRecording()
        audioEngine?.stop()
        if let node = sourceNode {
            audioEngine?.detach(node)
        }
        sourceNode = nil
        audioEngine = nil
        isAudioRunning = false
    }

    // MARK: - ARKit Dynamic Switching (World LiDAR vs Front TrueDepth)

    private func reconfigureARSessionForCurrentMode() {
        guard isRunningSession else { return }
        trackingDiagnostic = nil
        externalOutput.allNotesOff()
        bridge.motionAnalyzer.reset()
        bridge.expressionTracker.reset()
        bridge.handTracker.reset()
        bridge.lock.lock()
        bridge.latestMotion = MotionAnalysisSnapshot()
        bridge.latestOrchestra.removeAll(keepingCapacity: true)
        bridge.latestAnchors.removeAll(keepingCapacity: true)
        bridge.detectedPersonAnchor = nil
        bridge.previousHandX = nil
        bridge.lastOrchestraUpdate = 0
        bridge.lock.unlock()
        var silentPacket = DSPControlPacket()
        silentPacket.isMuted = true
        bridge.dsp.updateControl(silentPacket)
        motionSnapshot = MotionAnalysisSnapshot()
        handSnapshot = HandTrackingSnapshot()
        expressionState = ExpressionState()
        orchestraVoices = []
        activeFrequencyHz = 0
        activeNoteLabel = "—"
        conductingLabel = ""

        #if !targetEnvironment(simulator)
        let wantsFrontFace = (sensorSource == .frontTrueDepth && !isUpsideDownThereminActive) && isTrueDepthSupported

        if wantsFrontFace {
            let faceConfig = ARFaceTrackingConfiguration()
            faceConfig.maximumNumberOfTrackedFaces = 1
            arSession.run(faceConfig, options: [.resetTracking, .removeExistingAnchors])
            statusBanner = "Front TrueDepth Active — face + hands control \(mode.shortLabel)"
            return
        }

        guard ARWorldTrackingConfiguration.isSupported else {
            statusBanner = "Touch the glowing field to play Spatial Soundscape"
            return
        }

        let config = ARWorldTrackingConfiguration()
        if ARWorldTrackingConfiguration.supportsFrameSemantics(.smoothedSceneDepth) {
            config.frameSemantics.insert(.smoothedSceneDepth)
        } else if ARWorldTrackingConfiguration.supportsFrameSemantics(.sceneDepth) {
            config.frameSemantics.insert(.sceneDepth)
        }
        if ARWorldTrackingConfiguration.supportsSceneReconstruction(.meshWithClassification) {
            config.sceneReconstruction = .meshWithClassification
        }
        config.planeDetection = [.horizontal, .vertical]
        config.environmentTexturing = .none
        arSession.run(config, options: [.resetTracking, .removeExistingAnchors])

        if mode == .expression {
            statusBanner = "Point rear camera at someone — arms, posture & smile shape the music"
        } else {
            statusBanner = mode.subtitle
        }
        #else
        statusBanner = "Simulator Pad Active — drag 1 or 2 fingers on canvas to perform"
        #endif
    }

    // MARK: - CoreMotion Upside-Down Theremin Detection

    private func startCoreMotion() {
        guard motionManager.isDeviceMotionAvailable else { return }
        motionManager.deviceMotionUpdateInterval = 0.08
        motionManager.startDeviceMotionUpdates(to: .main) { [weak self] data, _ in
            MainActor.assumeIsolated {
                guard let self, let data else { return }
                let now = data.timestamp
                let gy = data.gravity.y // +1.0 = phone held upside down

                guard self.autoFlipThereminEnabled, self.mode != .expression else {
                    if self.isUpsideDownThereminActive {
                        self.isUpsideDownThereminActive = false
                        if let prev = self.previousModeBeforeFlip {
                            self.mode = prev
                            self.previousModeBeforeFlip = nil
                        }
                    }
                    return
                }

                if gy > 0.72 {
                    self.uprightSince = nil
                    if !self.isUpsideDownThereminActive {
                        if let since = self.upsideDownSince {
                            if now - since > 0.35 {
                                if self.mode != .theremin && self.mode != .dualHandTheremin {
                                    self.previousModeBeforeFlip = self.mode
                                    self.mode = .theremin
                                }
                                self.isUpsideDownThereminActive = true
                                self.statusBanner = "Upside-Down Theremin Active — play within 1 ft of LiDAR"
                            }
                        } else {
                            self.upsideDownSince = now
                        }
                    }
                } else if gy < 0.32 {
                    self.upsideDownSince = nil
                    if self.isUpsideDownThereminActive {
                        if let since = self.uprightSince {
                            if now - since > 0.50 {
                                self.isUpsideDownThereminActive = false
                                if let prev = self.previousModeBeforeFlip {
                                    self.mode = prev
                                    self.previousModeBeforeFlip = nil
                                }
                                self.statusBanner = "Returned to \(self.mode.rawValue) Mode"
                            }
                        } else {
                            self.uprightSince = now
                        }
                    }
                }
            }
        }
    }

    // MARK: - 20 Hz UI Telemetry Pump

    private func startUITimer() {
        uiRefreshTimer?.invalidate()
        uiRefreshTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 15.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                let (m, orch, freq, note, chord, conduct, swishDir, arpFrequency, arpStep) = self.bridge.lock.withLock {
                    let sd: Float = (CFAbsoluteTimeGetCurrent() - self.bridge.lastSwishWallTime) < 0.45
                        ? self.bridge.lastSwishDir
                        : 0
                    return (
                        self.bridge.latestMotion,
                        self.bridge.latestOrchestra,
                        self.bridge.latestHeadlineFreq,
                        self.bridge.latestHeadlineNote,
                        self.bridge.latestChordName,
                        self.bridge.latestConductingLabel,
                        sd,
                        self.bridge.latestArpeggiatorFrequencyHz,
                        self.bridge.latestArpeggiatorStepID
                    )
                }

                let audioTel = self.bridge.dsp.snapshotTelemetry()
                self.motionSnapshot = m
                self.handSnapshot = self.bridge.handTracker.currentSnapshot()
                self.expressionState = self.bridge.expressionTracker.currentState()
                self.orchestraVoices = orch
                self.activeFrequencyHz = freq
                self.activeNoteLabel = note
                self.currentChordLabel = chord
                self.conductingLabel = conduct
                self.lastSwishDirection = swishDir
                self.waveformSamples = audioTel.waveform
                self.meterLeft = audioTel.meterLeft
                self.meterRight = audioTel.meterRight
                let ls = self.loopRecorder.currentState()
                if self.loopState != ls { self.loopState = ls }

                if !self.isLiDARSupported && self.arpeggiator.enabled {
                    self.pushTouchFallbackAudio()
                }

                if !self.isMuted && (self.externalOutput.midiEnabled || self.externalOutput.oscEnabled) {
                    let hand = self.handSnapshot.primaryHand
                    let handDistance = max(0.06, hand.distanceMeters)
                    let handDistanceNorm = SoundscapeMappingBuilder.normalizedHandDistance(
                        handDistance,
                        near: self.thereminNearMeters,
                        far: self.thereminFarMeters,
                        closerRaisesPitch: self.closerRaisesPitch
                    )
                    let isRearLiDARActive = self.sensorSource == .rearLiDAR && self.isLiDARSupported
                    let lidarDistanceNorm = max(0, min(1, 1.0 - (m.proximityMeters - 0.25) / 3.55))
                    let lidarValue = self.lidarTracksDistance && isRearLiDARActive
                        ? lidarDistanceNorm
                        : m.motionMagnitude
                    self.externalOutput.processTrackingFrame(
                        expr: self.expressionState,
                        hands: self.handSnapshot,
                        handDistanceNormalized: handDistanceNorm,
                        lidarMotion: lidarValue,
                        isRearLiDARActive: isRearLiDARActive
                    )
                }
            }
        }
    }

    // MARK: - ARSessionDelegate (nonisolated, real-time)

    nonisolated func session(_ session: ARSession, didAdd anchors: [ARAnchor]) {
        updateAnchorRegistry(anchors)
    }

    nonisolated func session(_ session: ARSession, didUpdate anchors: [ARAnchor]) {
        updateAnchorRegistry(anchors)
    }

    nonisolated func session(_ session: ARSession, didRemove anchors: [ARAnchor]) {
        var removedFace = false
        bridge.lock.lock()
        for a in anchors {
            bridge.latestAnchors.removeValue(forKey: a.identifier)
            #if !targetEnvironment(simulator)
            if a is ARFaceAnchor {
                removedFace = true
            }
            #endif
        }
        bridge.lock.unlock()
        if removedFace {
            bridge.expressionTracker.markFaceLost()
        }
    }

    nonisolated func session(_ session: ARSession, didFailWithError error: Error) {
        let message = error.localizedDescription
        Task { @MainActor [weak self] in
            self?.trackingDiagnostic = "CAMERA / TRACKING ERROR · \(message)"
        }
    }

    nonisolated func sessionWasInterrupted(_ session: ARSession) {
        Task { @MainActor [weak self] in
            self?.trackingDiagnostic = "CAMERA INTERRUPTED · Return to the app to resume tracking"
        }
    }

    nonisolated func sessionInterruptionEnded(_ session: ARSession) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.trackingDiagnostic = nil
            self.reconfigureARSessionForCurrentMode()
        }
    }

    nonisolated func session(_ session: ARSession, cameraDidChangeTrackingState camera: ARCamera) {
        let diagnostic: String?
        switch camera.trackingState {
        case .normal:
            diagnostic = nil
        case .notAvailable:
            diagnostic = "CAMERA TRACKING UNAVAILABLE"
        case .limited(let reason):
            switch reason {
            case .initializing: diagnostic = "CAMERA STARTING · Hold still briefly"
            case .excessiveMotion: diagnostic = "TRACKING LIMITED · Hold the device steadier"
            case .insufficientFeatures: diagnostic = "TRACKING LIMITED · Aim at a well-lit, detailed scene"
            case .relocalizing: diagnostic = "TRACKING LIMITED · Reacquiring the scene"
            @unknown default: diagnostic = "CAMERA TRACKING LIMITED"
            }
        }
        Task { @MainActor [weak self] in
            self?.trackingDiagnostic = diagnostic
        }
    }

    nonisolated private func updateAnchorRegistry(_ anchors: [ARAnchor]) {
        bridge.lock.lock()
        let camTransform = bridge.lastCameraTransform
        bridge.lock.unlock()

        var additions: [UUID: LiDARMotionAnalyzer.RawOrchestraAnchor] = [:]
        for anchor in anchors {
            #if !targetEnvironment(simulator)
            if let face = anchor as? ARFaceAnchor {
                bridge.expressionTracker.updateFromFaceAnchor(face, cameraTransform: camTransform)
                continue
            }
            #endif

            if let plane = anchor as? ARPlaneAnchor {
                let role: OrchestraRole
                switch plane.classification {
                case .wall, .window, .door: role = .wall
                case .floor, .ceiling: role = .floor
                case .table: role = .desk
                case .seat: role = .chair
                default: role = .object
                }
                let c4 = plane.transform * SIMD4<Float>(plane.center.x, plane.center.y, plane.center.z, 1.0)
                additions[plane.identifier] = LiDARMotionAnalyzer.RawOrchestraAnchor(
                    id: plane.identifier,
                    role: role,
                    label: "\(role.rawValue) · \(role.instrumentLabel)",
                    worldCenter: SIMD3<Float>(c4.x, c4.y, c4.z),
                    extent: SIMD3<Float>(plane.planeExtent.width, 0.05, plane.planeExtent.height)
                )
            } else if let mesh = anchor as? ARMeshAnchor {
                let pos = SIMD3<Float>(mesh.transform.columns.3.x, mesh.transform.columns.3.y, mesh.transform.columns.3.z)
                if additions[mesh.identifier] == nil {
                    additions[mesh.identifier] = LiDARMotionAnalyzer.RawOrchestraAnchor(
                        id: mesh.identifier,
                        role: .object,
                        label: "Object · \(OrchestraRole.object.instrumentLabel)",
                        worldCenter: pos,
                        extent: SIMD3<Float>(0.5, 0.5, 0.5)
                    )
                }
            }
        }
        guard !additions.isEmpty else { return }
        bridge.lock.lock()
        for (k, v) in additions {
            bridge.latestAnchors[k] = v
        }
        bridge.lock.unlock()
    }

    nonisolated func session(_ session: ARSession, didUpdate frame: ARFrame) {
        let depthData = frame.smoothedSceneDepth ?? frame.sceneDepth
        let camTransform = frame.camera.transform
        let camPos = SIMD3<Float>(camTransform.columns.3.x, camTransform.columns.3.y, camTransform.columns.3.z)
        let camForward = -SIMD3<Float>(camTransform.columns.2.x, camTransform.columns.2.y, camTransform.columns.2.z)

        #if !targetEnvironment(simulator)
        for anchor in frame.anchors {
            if let face = anchor as? ARFaceAnchor {
                bridge.expressionTracker.updateFromFaceAnchor(face, cameraTransform: camTransform)
                break
            }
        }
        #endif

        bridge.lock.lock()
        let cfg = bridge.configSnapshot
        let boost = bridge.sharedTinyBoost
        let elapsed = max(0, Date().timeIntervalSinceReferenceDate - bridge.sessionStartTime)
        bridge.lastCameraTransform = camTransform
        let camDelta: Float
        if let prev = bridge.lastCameraPosition {
            camDelta = simd_dot(camPos - prev, camForward)
        } else {
            camDelta = 0
        }
        bridge.lastCameraPosition = camPos
        bridge.lock.unlock()

        let grid: [Float]
        if let depthData {
            grid = bridge.motionAnalyzer.extractPortraitDepthGrid(
                from: depthData.depthMap,
                confidenceBuffer: depthData.confidenceMap
            )
        } else {
            grid = []
        }

        let motion = bridge.motionAnalyzer.processDepthGrid(
            grid,
            width: bridge.motionAnalyzer.gridWidth,
            height: bridge.motionAnalyzer.gridHeight,
            timestamp: frame.timestamp,
            cameraForwardDelta: -camDelta,
            tinyMovementGain: boost,
            smoothingRetention: cfg.motionSmoothing
        )

        let isFrontFace = (cfg.useFrontTrueDepthGlobal && !cfg.isUpsideDown) && bridge.isTrueDepthSupportedFlag

        if isFrontFace || cfg.mode == .expression || cfg.mode == .theremin || cfg.mode == .dualHandTheremin {
            let scanInterval = cfg.sensorResponseRate.handScanInterval
            if frame.timestamp - bridge.lastHandSubmitTime >= scanInterval {
                bridge.lastHandSubmitTime = frame.timestamp
                bridge.handTracker.submitFrame(
                    pixelBuffer: frame.capturedImage,
                    depthBuffer: depthData?.depthMap,
                    capturedDepthData: isFrontFace ? frame.capturedDepthData : nil,
                    fallbackGrid: grid,
                    gridWidth: bridge.motionAnalyzer.gridWidth,
                    gridHeight: bridge.motionAnalyzer.gridHeight,
                    timestamp: frame.timestamp,
                    maxHandCount: 2,
                    isFrontCamera: isFrontFace,
                    maxRangeMeters: cfg.thereminFarMeters + 0.12,
                    holdWhenLost: cfg.holdHandWhenLost,
                    smoothingRetention: cfg.trackingSmoothing
                )
            }
        }
        if cfg.mode == .expression && !isFrontFace {
            bridge.expressionTracker.submitRearPersonFrame(
                pixelBuffer: frame.capturedImage,
                depthBuffer: depthData?.depthMap,
                timestamp: frame.timestamp,
                trackAllExpressions: cfg.trackAllExpressions,
                selectedControl: cfg.expressionMonitorControl
            )
        }

        var orchVoices: [OrchestraVoiceTelemetry] = []
        if cfg.mode == .environmentalOrchestra {
            submitPersonDetectionIfNeeded(
                pixelBuffer: frame.capturedImage,
                camTransform: camTransform,
                proximity: motion.proximityMeters,
                timestamp: frame.timestamp
            )

            bridge.lock.lock()
            let dt = Float(max(1.0 / 60.0, frame.timestamp - bridge.lastOrchestraUpdate))
            bridge.lastOrchestraUpdate = frame.timestamp
            var anchorList = Array(bridge.latestAnchors.values)
            if let person = bridge.detectedPersonAnchor {
                anchorList.append(person)
            } else if motion.motionMagnitude > 0.16 && motion.proximityMeters < 2.2 {
                let inFront = camPos + camForward * motion.proximityMeters
                anchorList.append(
                    LiDARMotionAnalyzer.RawOrchestraAnchor(
                        id: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!,
                        role: .person,
                        label: "Person · Lead Choir",
                        worldCenter: inFront,
                        extent: SIMD3<Float>(0.5, 1.4, 0.4)
                    )
                )
            }
            bridge.lock.unlock()

            orchVoices = bridge.motionAnalyzer.updateOrchestraAnchors(anchorList, cameraTransform: camTransform, dt: dt)
        }

        let hands = bridge.handTracker.currentSnapshot()
        let expr = bridge.expressionTracker.currentState()

        bridge.lock.lock()
        let handSwipeX: Float
        if hands.primaryHand.detected {
            let nowT = frame.timestamp
            if let prevX = bridge.previousHandX {
                let hdt = max(1.0 / 60.0, Float(nowT - bridge.previousHandTime))
                handSwipeX = (hands.primaryHand.screenPosition.x - prevX) / hdt
            } else {
                handSwipeX = 0
            }
            bridge.previousHandX = hands.primaryHand.screenPosition.x
            bridge.previousHandTime = nowT
        } else {
            bridge.previousHandX = nil
            handSwipeX = 0
        }

        if motion.motionMagnitude > 0.28 && (frame.timestamp - bridge.lastImpulseAt) > 0.14 {
            bridge.impulseCounter &+= 1
            bridge.lastImpulseAt = frame.timestamp
        }

        // Detect crisp fast horizontal whip movement only (prevents swish spam while panning room)
        let lidarSwipeX = motion.motionSpeed > 1.35 ? motion.motionDirection.x * motion.motionSpeed : 0
        let bodySwipeX = expr.poseAngles.swipeVelocityX
        let strongestSwipe: Float
        if abs(bodySwipeX) >= abs(handSwipeX) && abs(bodySwipeX) >= abs(lidarSwipeX) {
            strongestSwipe = bodySwipeX
        } else if abs(handSwipeX) >= abs(lidarSwipeX) {
            strongestSwipe = handSwipeX
        } else {
            strongestSwipe = lidarSwipeX
        }

        if cfg.swishEnabled && abs(strongestSwipe) > 2.35 && (frame.timestamp - bridge.lastSwishAt) > 1.15 {
            bridge.swishCounter &+= 1
            bridge.lastSwishAt = frame.timestamp
            bridge.lastSwishWallTime = CFAbsoluteTimeGetCurrent()
            bridge.lastSwishDir = strongestSwipe >= 0 ? 1.0 : -1.0
            bridge.lastSwishIntensity = min(1.0, (abs(strongestSwipe) - 2.0) / 2.2)
        }
        let sID = bridge.swishCounter
        let sDir = bridge.lastSwishDir
        let sInt = bridge.lastSwishIntensity

        let imp = bridge.impulseCounter
        bridge.latestMotion = motion
        if cfg.mode == .environmentalOrchestra {
            bridge.latestOrchestra = orchVoices
        }
        let tp = bridge.touchPrimary
        let ts = bridge.touchSecondary
        let th = bridge.touchHands
        let prevFreq: Float? = bridge.latestHeadlineFreq > 20 ? bridge.latestHeadlineFreq : nil
        bridge.lock.unlock()

        let mapped = SoundscapeMappingBuilder.buildControlPacket(
            config: cfg,
            motion: motion,
            hands: hands,
            orchestraVoices: orchVoices,
            expression: expr,
            sessionElapsed: elapsed,
            touchPrimary: tp,
            touchSecondary: ts,
            touchHands: th,
            impulseID: imp,
            swishID: sID,
            swishDirection: sDir,
            swishIntensity: sInt,
            previousLeadHz: prevFreq
        )
        bridge.dsp.updateControl(mapped.packet)

        bridge.lock.lock()
        bridge.latestHeadlineFreq = mapped.activeFrequencyHz
        bridge.latestHeadlineNote = mapped.activeNoteLabel
        bridge.latestArpeggiatorFrequencyHz = mapped.arpeggiatorFrequencyHz
        bridge.latestArpeggiatorStepID = mapped.arpeggiatorStepID
        bridge.latestChordName = mapped.chordName
        bridge.latestConductingLabel = mapped.conductingLabel
        bridge.lock.unlock()
    }

    nonisolated private func submitPersonDetectionIfNeeded(
        pixelBuffer: CVPixelBuffer,
        camTransform: simd_float4x4,
        proximity: Float,
        timestamp: TimeInterval
    ) {
        bridge.lock.lock()
        if bridge.isCheckingPerson || (timestamp - bridge.lastPersonCheckAt) < 0.22 {
            bridge.lock.unlock()
            return
        }
        bridge.isCheckingPerson = true
        bridge.lastPersonCheckAt = timestamp
        bridge.lock.unlock()

        let camPos = SIMD3<Float>(camTransform.columns.3.x, camTransform.columns.3.y, camTransform.columns.3.z)
        let camForward = -SIMD3<Float>(camTransform.columns.2.x, camTransform.columns.2.y, camTransform.columns.2.z)
        let camRight = SIMD3<Float>(camTransform.columns.0.x, camTransform.columns.0.y, camTransform.columns.0.z)
        let clampedDist = max(0.6, min(3.2, proximity))
        let fixedID = UUID(uuidString: "11111111-1111-1111-1111-111111111111")!
        let bridgeRef = bridge

        bridge.personQueue.async {
            defer {
                bridgeRef.lock.lock()
                bridgeRef.isCheckingPerson = false
                bridgeRef.lock.unlock()
            }

            let req = VNDetectHumanRectanglesRequest()
            let handler = VNImageRequestHandler(cvPixelBuffer: pixelBuffer, orientation: .right, options: [:])
            do {
                try handler.perform([req])
                if let first = req.results?.first {
                    let midX = Float(first.boundingBox.midX)
                    let panOffset = (midX - 0.5) * 1.4
                    let worldPos = camPos + camForward * clampedDist + camRight * (panOffset * clampedDist)
                    bridgeRef.lock.lock()
                    bridgeRef.detectedPersonAnchor = LiDARMotionAnalyzer.RawOrchestraAnchor(
                        id: fixedID,
                        role: .person,
                        label: "Person · Lead Choir",
                        worldCenter: worldPos,
                        extent: SIMD3<Float>(0.55, 1.65, 0.45)
                    )
                    bridgeRef.lock.unlock()
                    return
                }
            } catch {
                // Ignore transient Vision error
            }

            bridgeRef.lock.lock()
            bridgeRef.detectedPersonAnchor = nil
            bridgeRef.lock.unlock()
        }
    }
}
