import ARKit
import CoreVideo
import Foundation
import Vision
import simd

/// Tracks human facial expressions via Front TrueDepth (`ARFaceAnchor`) or full-body + facial
/// gestures via Rear Camera + LiDAR (`VNDetectHumanBodyPoseRequest` + `VNDetectFaceLandmarksRequest`).
final class ExpressionTracker: @unchecked Sendable {
    private let visionQueue = DispatchQueue(label: "com.timspinops.lidarsounds.expression", qos: .userInteractive)
    private let lock = NSLock()

    private var state = ExpressionState()
    private var calibration = FaceCalibrationConfig()
    private var latestRawValues: [ExpressionControl: Float] = [:]
    private var latestRawMouth: Float = 0
    private var latestRawSmile: Float = 0
    private var latestRawBrow: Float = 0
    private var latestRawTilt: Float = 0
    private var isProcessingRear = false
    private var previousWristCenter: SIMD2<Float>?
    private var previousLeftFootY: Float?
    private var previousRightFootY: Float?
    private var lastLeftStompTime: TimeInterval = 0
    private var lastRightStompTime: TimeInterval = 0
    private var leftStompCounter: UInt32 = 0
    private var rightStompCounter: UInt32 = 0
    private var leftStompVel: Float = 0
    private var rightStompVel: Float = 0
    private var previousTimestamp: TimeInterval = 0
    private var generation: UInt64 = 0
    private var smoothingRetention: Float = 0.72
    private var lastRearSubmissionTimestamp: TimeInterval = 0
    private let faceUpdateTimeout: TimeInterval
    private var lastFaceUpdateTimestamp: TimeInterval = 0

    init(faceUpdateTimeout: TimeInterval = 1.2) {
        self.faceUpdateTimeout = faceUpdateTimeout
    }

    static func faceUpdateIsStale(lastUpdate: TimeInterval, now: TimeInterval, timeout: TimeInterval) -> Bool {
        lastUpdate > 0 && now - lastUpdate > timeout
    }

    func setCalibration(_ cal: FaceCalibrationConfig) {
        lock.lock()
        calibration = cal
        lock.unlock()
    }

    func setSmoothingRetention(_ value: Float) {
        lock.lock()
        smoothingRetention = max(0, min(0.95, value))
        lock.unlock()
    }

    func captureNeutral() -> FaceCalibrationConfig {
        lock.lock()
        calibration.neutralMouth = min(0.45, latestRawMouth)
        calibration.neutralSmile = min(0.45, latestRawSmile)
        calibration.neutralBrow = min(0.45, latestRawBrow)
        calibration.neutralTilt = latestRawTilt
        if calibration.maxMouth < calibration.neutralMouth + 0.15 {
            calibration.maxMouth = min(1.0, calibration.neutralMouth + 0.35)
        }
        // Update per-control calibration ranges used by FaceCalibrationConfig.normalized(_:for:)
        let zeroControls: [ExpressionControl] = [.smile, .frown, .mouth, .leftBrow, .rightBrow]
        for control in zeroControls {
            if let raw = latestRawValues[control] {
                var range = calibration.ranges[control] ?? control.defaultRange
                range.neutral = min(0.75, raw + 0.015)
                if range.active < range.neutral + 0.18 {
                    range.active = min(1.0, range.neutral + 0.45)
                }
                calibration.ranges[control] = range
            }
        }
        // Zero head tilt ranges around neutralTilt and immediately zero smoothed output
        calibration.ranges[.headTiltLeft] = ExpressionCalibrationRange(neutral: 0.02, active: 0.45)
        calibration.ranges[.headTiltRight] = ExpressionCalibrationRange(neutral: 0.02, active: 0.45)
        state.smileAmount = 0
        state.frownAmount = 0
        state.mouthOpenAmount = 0
        state.browRaiseAmount = 0
        state.leftBrowRaise = 0
        state.rightBrowRaise = 0
        state.headTilt = 0
        let updated = calibration
        lock.unlock()
        return updated
    }

    func captureWideMax() -> FaceCalibrationConfig {
        lock.lock()
        calibration.maxMouth = max(calibration.neutralMouth + 0.15, latestRawMouth)
        calibration.maxSmile = max(calibration.neutralSmile + 0.15, max(calibration.maxSmile, latestRawSmile))
        calibration.maxBrow = max(calibration.neutralBrow + 0.15, max(calibration.maxBrow, latestRawBrow))
        let updated = calibration
        lock.unlock()
        return updated
    }

    func reset() {
        lock.lock()
        defer { lock.unlock() }
        state = ExpressionState()
        previousWristCenter = nil
        previousTimestamp = 0
        latestRawMouth = 0
        latestRawSmile = 0
        latestRawBrow = 0
        latestRawTilt = 0
        latestRawValues.removeAll()
        lastFaceUpdateTimestamp = 0
        generation &+= 1
        isProcessingRear = false
        lastRearSubmissionTimestamp = 0
    }

    func currentState() -> ExpressionState {
        lock.lock()
        defer { lock.unlock() }
        expireStaleFaceStateIfNeeded()
        return state
    }

    func currentRawValue(for control: ExpressionControl) -> Float? {
        lock.lock()
        defer { lock.unlock() }
        expireStaleFaceStateIfNeeded()
        return latestRawValues[control]
    }

    func markFaceLost() {
        lock.lock()
        defer { lock.unlock() }
        guard state.source == .frontTrueDepth else { return }
        var lost = ExpressionState(source: .frontTrueDepth, moodLabel: "Waiting for face")
        lost.eyeOpenness = 0
        lost.leftEyeOpenness = 0
        lost.rightEyeOpenness = 0
        state = lost
        latestRawValues.removeAll()
        latestRawMouth = 0
        latestRawSmile = 0
        latestRawBrow = 0
        latestRawTilt = 0
        lastFaceUpdateTimestamp = 0
    }

    private func expireStaleFaceStateIfNeeded() {
        guard state.source == .frontTrueDepth,
              state.detected,
              Self.faceUpdateIsStale(
                lastUpdate: lastFaceUpdateTimestamp,
                now: Date.timeIntervalSinceReferenceDate,
                timeout: faceUpdateTimeout
              ) else { return }
        var lost = ExpressionState(source: .frontTrueDepth, moodLabel: "Waiting for face")
        lost.eyeOpenness = 0
        lost.leftEyeOpenness = 0
        lost.rightEyeOpenness = 0
        state = lost
        latestRawValues.removeAll()
        latestRawMouth = 0
        latestRawSmile = 0
        latestRawBrow = 0
        latestRawTilt = 0
        lastFaceUpdateTimestamp = 0
    }

    func captureCalibration(_ control: ExpressionControl, atActive: Bool) -> FaceCalibrationConfig? {
        lock.lock()
        defer { lock.unlock() }
        guard let raw = latestRawValues[control] else { return nil }
        var range = calibration.ranges[control] ?? control.defaultRange
        if atActive {
            range.active = raw
        } else {
            range.neutral = raw
        }
        guard abs(range.active - range.neutral) >= 0.04 else { return nil }
        calibration.ranges[control] = range
        return calibration
    }

    #if !targetEnvironment(simulator)
    func updateFromFaceAnchor(_ faceAnchor: ARFaceAnchor, cameraTransform: simd_float4x4) {
        guard faceAnchor.isTracked else {
            markFaceLost()
            return
        }
        let shapes = faceAnchor.blendShapes
        let smileL = shapes[.mouthSmileLeft]?.floatValue ?? 0
        let smileR = shapes[.mouthSmileRight]?.floatValue ?? 0
        let frownL = shapes[.mouthFrownLeft]?.floatValue ?? 0
        let frownR = shapes[.mouthFrownRight]?.floatValue ?? 0
        let browDownL = shapes[.browDownLeft]?.floatValue ?? 0
        let browDownR = shapes[.browDownRight]?.floatValue ?? 0
        let jawOpen = shapes[.jawOpen]?.floatValue ?? 0
        let tongueOut = shapes[.tongueOut]?.floatValue ?? 0
        let browUp = shapes[.browInnerUp]?.floatValue ?? 0
        let blinkL = max(0, min(1, shapes[.eyeBlinkLeft]?.floatValue ?? 0))
        let blinkR = max(0, min(1, shapes[.eyeBlinkRight]?.floatValue ?? 0))
        let eyeOpenLeft = 1.0 - blinkL
        let eyeOpenRight = 1.0 - blinkR
        let eyeOpen = 0.5 * (eyeOpenLeft + eyeOpenRight)
        let rawNoseWrinkle = max(0, min(1, 0.5 * ((shapes[.noseSneerLeft]?.floatValue ?? 0) + (shapes[.noseSneerRight]?.floatValue ?? 0))))
        let rawCheekRaise = max(0, min(1, 0.5 * ((shapes[.cheekSquintLeft]?.floatValue ?? 0) + (shapes[.cheekSquintRight]?.floatValue ?? 0))))

        let rawSmileBase = 0.5 * (smileL + smileR)
        let rawFrown = min(1.0, max(0.5 * (frownL + frownR) * 1.45, 0.5 * (browDownL + browDownR) * 0.95))
        let rawMouthBase = min(1.0, max(jawOpen, jawOpen * 0.65 + tongueOut * 0.85))
        let browOuterLeft = shapes[.browOuterUpLeft]?.floatValue ?? 0
        let browOuterRight = shapes[.browOuterUpRight]?.floatValue ?? 0
        let rawBrowLeft = max(browUp, browOuterLeft)
        let rawBrowRight = max(browUp, browOuterRight)
        let rawBrowBase = 0.5 * (rawBrowLeft + rawBrowRight)

        let facePos = SIMD3<Float>(
            faceAnchor.transform.columns.3.x,
            faceAnchor.transform.columns.3.y,
            faceAnchor.transform.columns.3.z
        )
        let camPos = SIMD3<Float>(
            cameraTransform.columns.3.x,
            cameraTransform.columns.3.y,
            cameraTransform.columns.3.z
        )
        let dist = max(0.18, min(2.0, simd_length(facePos - camPos)))
        let rawTilt = max(-1.0, min(1.0, faceAnchor.transform.columns.0.y * 2.2))
        let rel = simd_inverse(cameraTransform) * faceAnchor.transform
        let rawYaw = max(-1.0, min(1.0, atan2f(rel.columns.2.x, rel.columns.2.z) / 0.65))
        let rawPitch = max(-1.0, min(1.0, asinf(max(-1.0, min(1.0, -rel.columns.2.y))) / 0.55))

        lock.lock()
        defer { lock.unlock() }
        lastFaceUpdateTimestamp = Date.timeIntervalSinceReferenceDate

        latestRawMouth = rawMouthBase
        latestRawSmile = rawSmileBase
        latestRawBrow = rawBrowBase
        latestRawTilt = rawTilt

        let cal = calibration
        latestRawValues = [
            .smile: rawSmileBase,
            .frown: rawFrown,
            .mouth: rawMouthBase,
            .leftBrow: rawBrowLeft,
            .rightBrow: rawBrowRight,
            .leftEye: eyeOpenLeft,
            .rightEye: eyeOpenRight,
            .headTiltLeft: max(0, -rawTilt),
            .headTiltRight: max(0, rawTilt)
        ]
        let rawSmile = cal.normalized(rawSmileBase, for: .smile)
        let rawFrownNorm = cal.normalized(rawFrown, for: .frown)
        let rawMouth = cal.normalized(rawMouthBase, for: .mouth)
        let rawBrow = 0.5 * (
            cal.normalized(rawBrowLeft, for: .leftBrow)
            + cal.normalized(rawBrowRight, for: .rightBrow)
        )
        let rawBrowL = cal.normalized(rawBrowLeft, for: .leftBrow)
        let rawBrowR = cal.normalized(rawBrowRight, for: .rightBrow)
        let eyeL = cal.normalized(eyeOpenLeft, for: .leftEye)
        let eyeR = cal.normalized(eyeOpenRight, for: .rightEye)
        let centeredTilt = max(-1.0, min(1.0, rawTilt - cal.neutralTilt))
        let rollTilt = max(
            -1.0,
            min(
                1.0,
                cal.normalized(max(0, centeredTilt), for: .headTiltRight)
                    - cal.normalized(max(0, -centeredTilt), for: .headTiltLeft)
            )
        )

        let a = 1 - smoothingRetention
        let s = state.detected ? (state.smileAmount * (1 - a) + rawSmile * a) : rawSmile
        let f = state.detected ? (state.frownAmount * (1 - a) + rawFrownNorm * a) : rawFrownNorm
        let m = state.detected ? (state.mouthOpenAmount * (1 - a) + rawMouth * a) : rawMouth
        let b = state.detected ? (state.browRaiseAmount * (1 - a) + rawBrow * a) : rawBrow
        let bL = state.detected ? (state.leftBrowRaise * (1 - a) + rawBrowL * a) : rawBrowL
        let bR = state.detected ? (state.rightBrowRaise * (1 - a) + rawBrowR * a) : rawBrowR
        let smoothEyeL = state.detected ? (state.leftEyeOpenness * (1 - a) + eyeL * a) : eyeL
        let smoothEyeR = state.detected ? (state.rightEyeOpenness * (1 - a) + eyeR * a) : eyeR
        let eyes = state.detected ? (state.eyeOpenness * (1 - a) + 0.5 * (eyeL + eyeR) * a) : 0.5 * (eyeL + eyeR)
        let t = state.detected ? (state.headTilt * (1 - a) + rollTilt * a) : rollTilt
        let d = state.detected ? (state.distanceMeters * (1 - a) + dist * a) : dist
        let jaw = state.detected ? (state.jawOpen * (1 - a) + jawOpen * a) : jawOpen
        let blL = state.detected ? (state.blinkLeft * (1 - a) + blinkL * a) : blinkL
        let blR = state.detected ? (state.blinkRight * (1 - a) + blinkR * a) : blinkR
        let noseW = state.detected ? (state.noseWrinkle * (1 - a) + rawNoseWrinkle * a) : rawNoseWrinkle
        let cheekR = state.detected ? (state.cheekRaise * (1 - a) + rawCheekRaise * a) : rawCheekRaise
        let yaw = state.detected ? (state.headYaw * (1 - a) + rawYaw * a) : rawYaw
        let pitch = state.detected ? (state.headPitch * (1 - a) + rawPitch * a) : rawPitch

        state = ExpressionState(
            detected: faceAnchor.isTracked,
            faceTracked: faceAnchor.isTracked,
            source: .frontTrueDepth,
            smileAmount: s,
            frownAmount: f,
            mouthOpenAmount: m,
            browRaiseAmount: b,
            eyeOpenness: max(0, min(1, eyes)),
            leftEyeOpenness: max(0, min(1, smoothEyeL)),
            rightEyeOpenness: max(0, min(1, smoothEyeR)),
            leftBrowRaise: bL,
            rightBrowRaise: bR,
            leftBrowTracked: faceAnchor.isTracked,
            rightBrowTracked: faceAnchor.isTracked,
            eyesTracked: faceAnchor.isTracked,
            headTilt: t,
            jawOpen: max(0, min(1, jaw)),
            blinkLeft: max(0, min(1, blL)),
            blinkRight: max(0, min(1, blR)),
            noseWrinkle: max(0, min(1, noseW)),
            cheekRaise: max(0, min(1, cheekR)),
            headYaw: yaw,
            headPitch: pitch,
            distanceMeters: d,
            armSpread: 0,
            armHeight: 0.5,
            reachHeight: max(0.0, min(1.0, 0.5 + (0.5 - Float(faceAnchor.transform.columns.3.y)) * 0.4)),
            horizontalPos: max(-1.0, min(1.0, rollTilt)),
            bodyEnergy: max(m, max(s, f)),
            moodLabel: Self.describeMood(smile: s, frown: f, mouth: m, brow: b, spread: 0)
        )
    }
    #endif

    func submitRearPersonFrame(
        pixelBuffer: CVPixelBuffer,
        depthBuffer: CVPixelBuffer?,
        timestamp: TimeInterval,
        trackAllExpressions: Bool = true,
        selectedControl: ExpressionControl = .smile
    ) {
        lock.lock()
        if isProcessingRear || (lastRearSubmissionTimestamp > 0 && timestamp - lastRearSubmissionTimestamp < 0.10) {
            lock.unlock()
            return
        }
        isProcessingRear = true
        lastRearSubmissionTimestamp = timestamp
        let jobGeneration = generation
        lock.unlock()

        visionQueue.async { [weak self] in
            guard let self else { return }
            defer {
                self.lock.lock()
                if self.generation == jobGeneration {
                    self.isProcessingRear = false
                }
                self.lock.unlock()
            }

            let bodyReq = VNDetectHumanBodyPoseRequest()
            let faceReq = VNDetectFaceLandmarksRequest()
            var requests: [VNRequest] = []
            if trackAllExpressions || selectedControl.isBodyControl {
                requests.append(bodyReq)
            }
            if trackAllExpressions || !selectedControl.isBodyControl {
                requests.append(faceReq)
            }
            let handler = VNImageRequestHandler(cvPixelBuffer: pixelBuffer, orientation: .right, options: [:])
            do {
                try handler.perform(requests)
            } catch {
                return
            }

            var detected = false
            var bodyTracked = false
            var faceTracked = false
            var armSpread: Float = 0
            var armHeight: Float = 0.5
            var reachHeight: Float = 0.5
            var horizontalPos: Float = 0.0
            var bodyEnergy: Float = 0
            var leftArmHeight: Float = 0
            var rightArmHeight: Float = 0
            var leftLegLift: Float = 0
            var rightLegLift: Float = 0
            var headTilt: Float = 0
            var swipeVelX: Float = 0
            var subjectCenter = SIMD2<Float>(0.5, 0.5)
            var skeleton = BodySkeletonJoints()
            var poseAngles = BodyPoseAngles()

            if let body = bodyReq.results?.first,
               let pts = try? body.recognizedPoints(.all) {
                detected = true
                bodyTracked = true

                func jointPt(_ name: VNHumanBodyPoseObservation.JointName, minConf: Float = 0.10) -> SIMD2<Float>? {
                    guard let j = pts[name], j.confidence > minConf else { return nil }
                    return SIMD2<Float>(Float(j.location.x), Float(1.0 - j.location.y))
                }

                skeleton.neck = jointPt(.neck)
                skeleton.root = jointPt(.root)
                skeleton.leftShoulder = jointPt(.leftShoulder)
                skeleton.leftElbow = jointPt(.leftElbow)
                skeleton.leftWrist = jointPt(.leftWrist, minConf: 0.08)
                skeleton.leftHip = jointPt(.leftHip)
                skeleton.rightShoulder = jointPt(.rightShoulder)
                skeleton.rightElbow = jointPt(.rightElbow)
                skeleton.rightWrist = jointPt(.rightWrist, minConf: 0.08)
                skeleton.rightHip = jointPt(.rightHip)

                let lShoulder = pts[.leftShoulder]
                let rShoulder = pts[.rightShoulder]
                let lWrist = pts[.leftWrist]
                let rWrist = pts[.rightWrist]
                let lAnkle = pts[.leftAnkle]
                let rAnkle = pts[.rightAnkle]
                let lKnee = pts[.leftKnee]
                let rKnee = pts[.rightKnee]
                let nose = pts[.nose]

                // Independent Left / Right Arm height (0 = hip/low, 1 = overhead)
                if let lw = lWrist, lw.confidence > 0.08 {
                    leftArmHeight = max(0, min(1, (Float(lw.location.y) - 0.18) / 0.72))
                }
                if let rw = rWrist, rw.confidence > 0.08 {
                    rightArmHeight = max(0, min(1, (Float(rw.location.y) - 0.18) / 0.72))
                }

                // Independent Left / Right Leg lift + Stomp detection (Left = Kick, Right = Snare)
                let lFootY: Float? = (lAnkle?.confidence ?? 0) > 0.08
                    ? Float(lAnkle!.location.y)
                    : ((lKnee?.confidence ?? 0) > 0.08 ? Float(lKnee!.location.y) : nil)
                let rFootY: Float? = (rAnkle?.confidence ?? 0) > 0.08
                    ? Float(rAnkle!.location.y)
                    : ((rKnee?.confidence ?? 0) > 0.08 ? Float(rKnee!.location.y) : nil)

                if let ly = lFootY {
                    leftLegLift = max(0, min(1, (ly - 0.06) / 0.42))
                }
                if let ry = rFootY {
                    rightLegLift = max(0, min(1, (ry - 0.06) / 0.42))
                }

                self.lock.lock()
                let stompDt = max(1.0 / 60.0, Float(timestamp - self.previousTimestamp))
                if let ly = lFootY {
                    if let prevY = self.previousLeftFootY {
                        let downVel = (prevY - ly) / stompDt // Vision Y decreases downward
                        if downVel > 0.55 && timestamp - self.lastLeftStompTime > 0.22 {
                            self.leftStompCounter &+= 1
                            self.leftStompVel = min(1.0, max(0.35, downVel * 0.65))
                            self.lastLeftStompTime = timestamp
                        }
                    }
                    self.previousLeftFootY = ly
                }
                if let ry = rFootY {
                    if let prevY = self.previousRightFootY {
                        let downVel = (prevY - ry) / stompDt
                        if downVel > 0.55 && timestamp - self.lastRightStompTime > 0.22 {
                            self.rightStompCounter &+= 1
                            self.rightStompVel = min(1.0, max(0.35, downVel * 0.65))
                            self.lastRightStompTime = timestamp
                        }
                    }
                    self.previousRightFootY = ry
                }
                self.lock.unlock()

                let shoulderSpan: Float
                if let ls = lShoulder, let rs = rShoulder, ls.confidence > 0.12, rs.confidence > 0.12 {
                    shoulderSpan = max(0.08, hypotf(Float(ls.location.x - rs.location.x), Float(ls.location.y - rs.location.y)))
                    headTilt = max(-1, min(1, Float(ls.location.y - rs.location.y) * 5.0))
                    subjectCenter = SIMD2<Float>(
                        0.5 * Float(ls.location.x + rs.location.x),
                        1.0 - 0.5 * Float(ls.location.y + rs.location.y)
                    )
                } else {
                    shoulderSpan = 0.22
                }

                poseAngles = Self.computeBodyAngles(skeleton: skeleton)

                // Compute intuitive reachHeight (0.0 = low crouch / floor, 1.0 = high overhead reach)
                // Vision normalized location.y is 0 at bottom, 1 at top
                let upperYValues: [Float] = [lWrist, rWrist, pts[.leftElbow], pts[.rightElbow], lShoulder, rShoulder, nose]
                    .compactMap { pt in
                        guard let pt, pt.confidence > 0.08 else { return nil }
                        return Float(pt.location.y)
                    }
                if let peakVisionY = upperYValues.max() {
                    let scaled = (peakVisionY - 0.12) / 0.78
                    reachHeight = max(0.0, min(1.0, scaled))
                    armHeight = reachHeight
                } else {
                    reachHeight = max(0.0, min(1.0, 1.0 - subjectCenter.y))
                    armHeight = reachHeight
                }

                let trackedWrists = [lWrist, rWrist].compactMap { w in
                    (w != nil && w!.confidence > 0.08) ? w : nil
                }
                if trackedWrists.count == 2 {
                    let lw = trackedWrists[0]
                    let rw = trackedWrists[1]
                    let span = hypotf(Float(lw.location.x - rw.location.x), Float(lw.location.y - rw.location.y))
                    armSpread = max(0, min(1, (span / shoulderSpan - 0.6) / 2.2))

                    let wCen = SIMD2<Float>(0.5 * Float(lw.location.x + rw.location.x), 0.5 * Float(lw.location.y + rw.location.y))
                    horizontalPos = max(-1.0, min(1.0, (wCen.x - 0.5) * 2.2))
                    self.lock.lock()
                    let dt = max(1.0 / 60.0, Float(timestamp - self.previousTimestamp))
                    self.previousTimestamp = timestamp
                    if let prev = self.previousWristCenter {
                        let dx = wCen.x - prev.x
                        swipeVelX = dx / dt
                        let speed = simd_length(wCen - prev) / dt
                        bodyEnergy = min(1.0, speed * 1.4)
                    }
                    self.previousWristCenter = wCen
                    self.lock.unlock()
                } else if let solo = trackedWrists.first {
                    let soloPos = SIMD2<Float>(Float(solo.location.x), Float(solo.location.y))
                    horizontalPos = max(-1.0, min(1.0, (soloPos.x - 0.5) * 2.2))
                    self.lock.lock()
                    let dt = max(1.0 / 60.0, Float(timestamp - self.previousTimestamp))
                    self.previousTimestamp = timestamp
                    if let prev = self.previousWristCenter {
                        swipeVelX = (soloPos.x - prev.x) / dt
                        let speed = simd_length(soloPos - prev) / dt
                        bodyEnergy = min(1.0, speed * 1.4)
                    }
                    self.previousWristCenter = soloPos
                    self.lock.unlock()
                } else {
                    horizontalPos = max(-1.0, min(1.0, (subjectCenter.x - 0.5) * 2.2))
                    if let n = nose, n.confidence > 0.12 {
                        subjectCenter = SIMD2<Float>(Float(n.location.x), Float(1.0 - n.location.y))
                    }
                    self.lock.lock()
                    let dt = max(1.0 / 60.0, Float(timestamp - self.previousTimestamp))
                    self.previousTimestamp = timestamp
                    if let prev = self.previousWristCenter {
                        swipeVelX = (subjectCenter.x - prev.x) / dt
                        bodyEnergy = min(1.0, abs(swipeVelX) * 1.1)
                    }
                    self.previousWristCenter = subjectCenter
                    self.lock.unlock()
                }
                poseAngles.swipeVelocityX = swipeVelX
            }

            var smile: Float = 0
            var frown: Float = 0
            var mouthOpen: Float = 0
            var eyeOpenness: Float = 1
            var leftEyeOpenness: Float = 1
            var rightEyeOpenness: Float = 1
            var eyesTracked = false
            if let face = faceReq.results?.first {
                detected = true
                faceTracked = true
                func eyeOpenAmount(_ eye: VNFaceLandmarkRegion2D?) -> Float? {
                    guard let eye, eye.pointCount >= 4 else { return nil }
                    let points = eye.normalizedPoints
                    let xs = points.map(\.x)
                    let ys = points.map(\.y)
                    guard let minX = xs.min(), let maxX = xs.max(),
                          let minY = ys.min(), let maxY = ys.max() else { return nil }
                    let width = max(0.001, Float(maxX - minX))
                    let height = Float(maxY - minY)
                    return max(0, min(1, (height / width - 0.08) / 0.28))
                }
                let leftEye = eyeOpenAmount(face.landmarks?.leftEye)
                let rightEye = eyeOpenAmount(face.landmarks?.rightEye)
                leftEyeOpenness = leftEye ?? rightEye ?? 1
                rightEyeOpenness = rightEye ?? leftEye ?? 1
                let eyeValues = [leftEye, rightEye].compactMap { $0 }
                if !eyeValues.isEmpty {
                    eyeOpenness = eyeValues.reduce(0, +) / Float(eyeValues.count)
                    eyesTracked = true
                }
                if let lips = face.landmarks?.outerLips, lips.pointCount >= 6 {
                    let normPts = lips.normalizedPoints
                    var minY: CGFloat = 1, maxY: CGFloat = 0
                    var minX: CGFloat = 1, maxX: CGFloat = 0
                    var leftPt = normPts[0], rightPt = normPts[0]
                    for p in normPts {
                        minY = min(minY, p.y); maxY = max(maxY, p.y)
                        if p.x < minX { minX = p.x; leftPt = p }
                        if p.x > maxX { maxX = p.x; rightPt = p }
                    }
                    let lipW = max(0.01, Float(maxX - minX))
                    let lipH = Float(maxY - minY)
                    mouthOpen = max(0, min(1, (lipH / lipW - 0.22) / 0.55))

                    let midY = 0.5 * Float(minY + maxY)
                    let cornerAvgY = 0.5 * Float(leftPt.y + rightPt.y)
                    let curve = (cornerAvgY - midY) / lipW
                    if curve > 0.04 {
                        smile = min(1.0, (curve - 0.04) * 5.0)
                    } else if curve < -0.04 {
                        frown = min(1.0, (-curve - 0.04) * 5.0)
                    }
                }
            }

            let dist = self.sampleCenterDepth(atScreenPoint: subjectCenter, depthBuffer: depthBuffer) ?? 1.4

            self.lock.lock()
            guard self.generation == jobGeneration else {
                self.lock.unlock()
                return
            }
            let rawHorizontal = max(0, min(1, 0.5 + 0.5 * horizontalPos))
            let rawTiltLeft = max(0, -headTilt)
            let rawTiltRight = max(0, headTilt)
            var rawValues: [ExpressionControl: Float] = [:]
            if faceTracked {
                rawValues[.smile] = smile
                rawValues[.frown] = frown
                rawValues[.mouth] = mouthOpen
                if eyesTracked {
                    rawValues[.leftEye] = leftEyeOpenness
                    rawValues[.rightEye] = rightEyeOpenness
                }
            }
            if bodyTracked {
                rawValues[.headTiltLeft] = rawTiltLeft
                rawValues[.headTiltRight] = rawTiltRight
                rawValues[.reach] = reachHeight
                rawValues[.armSpread] = armSpread
                rawValues[.horizontal] = rawHorizontal
            }
            self.latestRawValues = rawValues
            let cal = self.calibration
            let calibratedSmile = cal.normalized(smile, for: .smile)
            let calibratedFrown = cal.normalized(frown, for: .frown)
            let calibratedMouth = cal.normalized(mouthOpen, for: .mouth)
            let calibratedLeftEye = cal.normalized(leftEyeOpenness, for: .leftEye)
            let calibratedRightEye = cal.normalized(rightEyeOpenness, for: .rightEye)
            let calibratedTilt = max(
                -1,
                min(
                    1,
                    cal.normalized(rawTiltRight, for: .headTiltRight)
                        - cal.normalized(rawTiltLeft, for: .headTiltLeft)
                )
            )
            let calibratedReach = cal.normalized(reachHeight, for: .reach)
            let calibratedSpread = cal.normalized(armSpread, for: .armSpread)
            let calibratedHorizontal = 2 * cal.normalized(rawHorizontal, for: .horizontal) - 1
            let a = 1 - self.smoothingRetention
            let prev = self.state
            let s = prev.detected ? (prev.smileAmount * (1 - a) + calibratedSmile * a) : calibratedSmile
            let f = prev.detected ? (prev.frownAmount * (1 - a) + calibratedFrown * a) : calibratedFrown
            let m = prev.detected ? (prev.mouthOpenAmount * (1 - a) + calibratedMouth * a) : calibratedMouth
            let eyes = prev.detected ? (prev.eyeOpenness * (1 - a) + 0.5 * (calibratedLeftEye + calibratedRightEye) * a) : 0.5 * (calibratedLeftEye + calibratedRightEye)
            let sp = prev.detected ? (prev.armSpread * (1 - a) + calibratedSpread * a) : calibratedSpread
            let ah = prev.detected ? (prev.armHeight * (1 - a) + calibratedReach * a) : calibratedReach
            let rh = prev.detected ? (prev.reachHeight * (1 - a) + calibratedReach * a) : calibratedReach
            let hp = prev.detected ? (prev.horizontalPos * (1 - a) + calibratedHorizontal * a) : calibratedHorizontal
            let be = prev.detected ? (prev.bodyEnergy * (1 - a) + bodyEnergy * a) : bodyEnergy
            let la = prev.detected ? (prev.leftArmHeight * (1 - a) + leftArmHeight * a) : leftArmHeight
            let ra = prev.detected ? (prev.rightArmHeight * (1 - a) + rightArmHeight * a) : rightArmHeight
            let ll = prev.detected ? (prev.leftLegLift * (1 - a) + leftLegLift * a) : leftLegLift
            let rl = prev.detected ? (prev.rightLegLift * (1 - a) + rightLegLift * a) : rightLegLift
            let ht = prev.detected ? (prev.headTilt * (1 - a) + calibratedTilt * a) : calibratedTilt

            self.state = ExpressionState(
                detected: detected,
                faceTracked: faceTracked,
                bodyTracked: bodyTracked,
                source: .rearPerson,
                smileAmount: s,
                frownAmount: f,
                mouthOpenAmount: m,
                browRaiseAmount: ah,
                eyeOpenness: eyes,
                leftEyeOpenness: calibratedLeftEye,
                rightEyeOpenness: calibratedRightEye,
                eyesTracked: eyesTracked,
                headTilt: ht,
                distanceMeters: dist,
                armSpread: sp,
                armHeight: ah,
                reachHeight: rh,
                horizontalPos: hp,
                bodyEnergy: max(be, sp * 0.65),
                leftArmHeight: la,
                rightArmHeight: ra,
                leftLegLift: ll,
                rightLegLift: rl,
                leftStompID: self.leftStompCounter,
                leftStompVelocity: self.leftStompVel,
                rightStompID: self.rightStompCounter,
                rightStompVelocity: self.rightStompVel,
                moodLabel: detected
                    ? (poseAngles.valid ? "\(poseAngles.stance.rawValue) · \(Int(((poseAngles.leftArmToBodyDeg + poseAngles.rightArmToBodyDeg) * 0.5).rounded()))°" : Self.describeMood(smile: s, frown: f, mouth: m, brow: ah, spread: sp))
                    : "Point camera at a person",
                poseAngles: poseAngles,
                skeleton: skeleton
            )
            self.lock.unlock()
        }
    }

    // MARK: - Anatomical Angle & Stance Analysis (Testable)

    static func computeBodyAngles(skeleton s: BodySkeletonJoints) -> BodyPoseAngles {
        @inline(__always)
        func angleDegrees(_ u: SIMD2<Float>, _ v: SIMD2<Float>) -> Float {
            let lu = simd_length(u)
            let lv = simd_length(v)
            guard lu > 1e-4, lv > 1e-4 else { return 0 }
            let c = max(-1.0, min(1.0, simd_dot(u / lu, v / lv)))
            return acosf(c) * (180.0 / Float.pi)
        }

        // Portrait normalized coords have +Y pointing downward
        let defaultDown = SIMD2<Float>(0, 1)

        var valid = false
        var leftArmDeg: Float = 0
        var rightArmDeg: Float = 0
        var leftElbowDeg: Float = 180
        var rightElbowDeg: Float = 180

        if let ls = s.leftShoulder, let le = s.leftElbow {
            valid = true
            let torsoDown = (s.leftHip.map { $0 - ls }) ?? defaultDown
            leftArmDeg = angleDegrees(le - ls, torsoDown)
            if let lw = s.leftWrist {
                leftElbowDeg = angleDegrees(ls - le, lw - le)
            }
        }
        if let rs = s.rightShoulder, let re = s.rightElbow {
            valid = true
            let torsoDown = (s.rightHip.map { $0 - rs }) ?? defaultDown
            rightArmDeg = angleDegrees(re - rs, torsoDown)
            if let rw = s.rightWrist {
                rightElbowDeg = angleDegrees(rs - re, rw - re)
            }
        }

        let avgArm = 0.5 * (leftArmDeg + rightArmDeg)
        let avgElbow = 0.5 * (leftElbowDeg + rightElbowDeg)
        let minElbow = min(leftElbowDeg, rightElbowDeg)

        let stance: BodyStance
        if !valid {
            stance = .calm
        } else if leftArmDeg >= 122 && rightArmDeg >= 122 {
            stance = .skyward
        } else if leftArmDeg >= 62 && leftArmDeg <= 128 && rightArmDeg >= 62 && rightArmDeg <= 128 && avgElbow >= 125 {
            stance = .wideWings
        } else if avgArm >= 35 && minElbow <= 114 {
            stance = .conductor
        } else if abs(leftArmDeg - rightArmDeg) >= 36 {
            stance = .asymmetric
        } else {
            stance = .calm
        }

        return BodyPoseAngles(
            valid: valid,
            leftArmToBodyDeg: leftArmDeg,
            rightArmToBodyDeg: rightArmDeg,
            leftElbowBendDeg: leftElbowDeg,
            rightElbowBendDeg: rightElbowDeg,
            stance: stance,
            swipeVelocityX: 0
        )
    }

    private func sampleCenterDepth(atScreenPoint pt: SIMD2<Float>, depthBuffer: CVPixelBuffer?) -> Float? {
        guard let depthBuffer else { return nil }
        CVPixelBufferLockBaseAddress(depthBuffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(depthBuffer, .readOnly) }

        guard let base = CVPixelBufferGetBaseAddress(depthBuffer) else { return nil }
        let w = CVPixelBufferGetWidth(depthBuffer)
        let h = CVPixelBufferGetHeight(depthBuffer)
        let floatsPerRow = CVPixelBufferGetBytesPerRow(depthBuffer) / MemoryLayout<Float>.stride
        let ptr = base.assumingMemoryBound(to: Float.self)

        let cx = min(w - 1, max(0, Int(pt.y * Float(w))))
        let cy = min(h - 1, max(0, Int((1.0 - pt.x) * Float(h))))

        var vals: [Float] = []
        vals.reserveCapacity(9)
        for dy in -1...1 {
            for dx in -1...1 {
                let d = ptr[min(h - 1, max(0, cy + dy)) * floatsPerRow + min(w - 1, max(0, cx + dx))]
                if d.isFinite && d > 0.25 && d < 4.5 {
                    vals.append(d)
                }
            }
        }
        guard !vals.isEmpty else { return nil }
        vals.sort()
        return vals[vals.count / 2]
    }

    private static func describeMood(
        smile: Float,
        frown: Float,
        mouth: Float,
        brow: Float,
        spread: Float
    ) -> String {
        if smile > frown + 0.14 {
            return mouth > 0.35 ? "Joyful Chorus · Major" : "Radiant · Major"
        }
        if frown > smile + 0.14 {
            return mouth > 0.35 ? "Dramatic · Minor" : "Introspective · Minor"
        }
        if mouth > 0.40 {
            return "Vocal Filter Bloom"
        }
        if spread > 0.45 {
            return "Wide Spatial Swell"
        }
        if brow > 0.45 {
            return "Upper Shimmer"
        }
        return "Warm Harmonic Presence"
    }
}
