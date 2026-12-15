import AVFoundation
import CoreBluetooth
import Foundation
import HealthKit

// MARK: - Presets

struct AuralisPreset: Codable, Identifiable, Equatable, Sendable {
    var id: UUID = UUID()
    var name: String
    var modeRaw: String
    var engineRaw: String
    var scaleRaw: String
    var rootSemitone: Int
    var arpEnabled: Bool
    var echoAmount: Float
    var reverbAmount: Float
    var chorusAmount: Float
    var delayAmount: Float
    var tapeAmount: Float

    static let factoryPresets: [AuralisPreset] = [
        AuralisPreset(
            name: "Obsidian VA",
            modeRaw: SoundscapeMode.motionSonification.rawValue,
            engineRaw: SynthEngineType.analogSynth.rawValue,
            scaleRaw: MusicalScale.pentatonic.rawValue,
            rootSemitone: 0,
            arpEnabled: false,
            echoAmount: 0.36,
            reverbAmount: 0.54,
            chorusAmount: 0.38,
            delayAmount: 0.34,
            tapeAmount: 0.32
        ),
        AuralisPreset(
            name: "Juno Drift",
            modeRaw: SoundscapeMode.expression.rawValue,
            engineRaw: SynthEngineType.ambientPad.rawValue,
            scaleRaw: MusicalScale.major.rawValue,
            rootSemitone: 0,
            arpEnabled: false,
            echoAmount: 0.42,
            reverbAmount: 0.65,
            chorusAmount: 0.55,
            delayAmount: 0.30,
            tapeAmount: 0.35
        ),
        AuralisPreset(
            name: "Glass Harp",
            modeRaw: SoundscapeMode.dualHandTheremin.rawValue,
            engineRaw: SynthEngineType.physicalModeling.rawValue,
            scaleRaw: MusicalScale.lydian.rawValue,
            rootSemitone: 5,
            arpEnabled: false,
            echoAmount: 0.30,
            reverbAmount: 0.62,
            chorusAmount: 0.22,
            delayAmount: 0.48,
            tapeAmount: 0.18
        ),
        AuralisPreset(
            name: "Deep Drone",
            modeRaw: SoundscapeMode.motionSonification.rawValue,
            engineRaw: SynthEngineType.drone.rawValue,
            scaleRaw: MusicalScale.minor.rawValue,
            rootSemitone: 2,
            arpEnabled: false,
            echoAmount: 0.45,
            reverbAmount: 0.78,
            chorusAmount: 0.32,
            delayAmount: 0.28,
            tapeAmount: 0.45
        ),
        AuralisPreset(
            name: "Neon Arp",
            modeRaw: SoundscapeMode.theremin.rawValue,
            engineRaw: SynthEngineType.analogSynth.rawValue,
            scaleRaw: MusicalScale.pentatonic.rawValue,
            rootSemitone: 9,
            arpEnabled: true,
            echoAmount: 0.46,
            reverbAmount: 0.48,
            chorusAmount: 0.35,
            delayAmount: 0.46,
            tapeAmount: 0.25
        )
    ]
}

enum AuralisPresetStore {
    private static let key = "auralis.userPresets.v1"

    static func load() -> [AuralisPreset] {
        guard let data = UserDefaults.standard.data(forKey: key),
              let decoded = try? JSONDecoder().decode([AuralisPreset].self, from: data) else {
            return []
        }
        return decoded
    }

    static func save(_ presets: [AuralisPreset]) {
        if let data = try? JSONEncoder().encode(presets) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }
}

// MARK: - Zero-Allocation Stereo Audio Looper (8-second max loop)

final class AudioLoopRecorder: @unchecked Sendable {
    enum State: String, Equatable, Sendable {
        case idle = "IDLE"
        case recording = "REC"
        case playing = "PLAY"
        case overdubbing = "OVERDUB"
    }

    private let lock = UnfairLock()
    private let maxFrames: Int
    private var bufL: [Float]
    private var bufR: [Float]
    private var state: State = .idle
    private var writeIndex: Int = 0
    private var playIndex: Int = 0
    private var loopLength: Int = 0

    init(sampleRate: Double = 44100.0) {
        let frames = max(44100, Int(sampleRate * 8.0))
        self.maxFrames = frames
        self.bufL = [Float](repeating: 0, count: frames)
        self.bufR = [Float](repeating: 0, count: frames)
    }

    func currentState() -> State {
        lock.lock()
        let s = state
        lock.unlock()
        return s
    }

    @discardableResult
    func cycleAction() -> State {
        lock.lock()
        switch state {
        case .idle:
            writeIndex = 0
            playIndex = 0
            loopLength = 0
            state = .recording
        case .recording:
            if writeIndex >= 2048 {
                loopLength = writeIndex
                playIndex = 0
                state = .playing
            } else {
                loopLength = 0
                state = .idle
            }
        case .playing:
            state = .overdubbing
        case .overdubbing:
            state = .playing
        }
        let next = state
        lock.unlock()
        return next
    }

    @discardableResult
    func clear() -> State {
        lock.lock()
        state = .idle
        writeIndex = 0
        playIndex = 0
        loopLength = 0
        lock.unlock()
        return .idle
    }

    /// Real-time audio thread processing (zero heap allocations).
    func processAudio(
        frameCount: Int,
        left: UnsafeMutablePointer<Float>,
        right: UnsafeMutablePointer<Float>
    ) {
        guard lock.tryLock() else { return }
        defer { lock.unlock() }

        switch state {
        case .idle:
            return

        case .recording:
            for i in 0..<frameCount {
                if writeIndex < maxFrames {
                    bufL[writeIndex] = left[i]
                    bufR[writeIndex] = right[i]
                    writeIndex += 1
                } else {
                    loopLength = maxFrames
                    playIndex = 0
                    state = .playing
                    break
                }
            }

        case .playing:
            guard loopLength > 0 else { return }
            for i in 0..<frameCount {
                left[i] = tanhf(left[i] + bufL[playIndex] * 0.85)
                right[i] = tanhf(right[i] + bufR[playIndex] * 0.85)
                playIndex += 1
                if playIndex >= loopLength { playIndex = 0 }
            }

        case .overdubbing:
            guard loopLength > 0 else { return }
            for i in 0..<frameCount {
                let mixedL = tanhf(bufL[playIndex] * 0.90 + left[i])
                let mixedR = tanhf(bufR[playIndex] * 0.90 + right[i])
                bufL[playIndex] = mixedL
                bufR[playIndex] = mixedR
                left[i] = tanhf(left[i] + mixedL * 0.85)
                right[i] = tanhf(right[i] + mixedR * 0.85)
                playIndex += 1
                if playIndex >= loopLength { playIndex = 0 }
            }
        }
    }
}

// MARK: - Live Heartbeat -> MIDI Clock Engine (BLE 0x180D + Apple Watch HealthKit + Crash-Proof Camera PPG)

enum HeartRateSource: String, CaseIterable, Identifiable, Sendable {
    case bleHeartRate = "BLE Watch / Strap"
    case appleWatchHealthKit = "Apple Watch (Health)"
    case cameraFingerPPG = "Camera Finger PPG"

    var id: String { rawValue }
}

enum HeartRateTrackingState: String, Sendable {
    case idle = "IDLE"
    case searching = "SEARCHING"
    case settling = "SETTLING"
    case locked = "LOCKED"
    case holdFreewheel = "HOLD (FREEWHEEL)"
}

/// Crash-proof live heart rate tracker & 24-PPQN MIDI Clock generator.
/// Supports BLE Heart Rate (0x180D), Apple Watch HealthKit live workout stream,
/// and Rear-Camera Finger PPG with automatic Hold/Freewheel when finger is lifted.
@MainActor
final class HeartRateClockEngine: NSObject, ObservableObject {
    @Published var source: HeartRateSource = .bleHeartRate
    @Published var isRunning: Bool = false
    @Published var clockEnabled: Bool = true
    @Published var syncArpeggiator: Bool = true
    @Published var tempoMultiplier: Double = 1.0 // 1.0 or 2.0
    @Published var targetBaseBPM: Double = 120.0
    @Published var calibratedRestingHR: Double? = nil
    @Published private(set) var hasLiveReading: Bool = false
    @Published private(set) var detectedBeatsCount: Int = 0
    @Published private(set) var pulseWaveform: [Float] = Array(repeating: 0, count: 44)
    @Published private(set) var liveBPM: Double = 0
    @Published private(set) var effectiveBPM: Double = 120.0
    @Published private(set) var trackingState: HeartRateTrackingState = .idle
    @Published private(set) var statusMessage: String = "Select a source and tap START"
    @Published private(set) var connectedDeviceName: String = ""
    @Published private(set) var beatFlash: Bool = false
    @Published private(set) var fingerDetected: Bool = false
    @Published private(set) var redSignalLevel: Double = 0

    var onClockByte: ((UInt8) -> Void)?
    var onEffectiveBPMChanged: ((Float) -> Void)?
    var onCameraRequested: (() -> Void)?
    var onCameraReleased: (() -> Void)?

    // MIDI Clock 24 PPQN timer
    private var clockTimer: DispatchSourceTimer?
    private let clockQueue = DispatchQueue(label: "com.soundjester.midiclock", qos: .userInteractive)
    private var currentTimerBPM: Double = 0
    private var clockTickCounter: Int = 0

    // BLE Heart Rate (0x180D / 0x2A37)
    private var centralManager: CBCentralManager?
    private var hrPeripheral: CBPeripheral?
    private static let hrServiceUUID = CBUUID(string: "180D")
    private static let hrMeasurementUUID = CBUUID(string: "2A37")

    // Apple Watch HealthKit live observer
    private let healthStore = HKHealthStore()
    private var healthQuery: HKAnchoredObjectQuery?

    // Crash-proof Camera Finger PPG
    private var captureSession: AVCaptureSession?
    private let captureQueue = DispatchQueue(label: "com.soundjester.ppg", qos: .userInitiated)
    private var ppgDelegate: FingerPPGDelegate?
    private var ppgLastContactTime: TimeInterval = 0
    private var ppgSettlingStart: TimeInterval = 0
    private var ppgBandpassPrevIn: Double = 0
    private var ppgBandpassPrevOut: Double = 0
    private var ppgMean: Double = 0
    private var ppgLastPeakTime: TimeInterval = 0
    private var ppgRecentIBIs: [Double] = []
    private var ppgPrevFiltered: Double = 0
    private var ppgWasRising: Bool = false
    private var ppgTorchIdleTimer: Timer?

    func start() {
        stop()
        isRunning = true
        hasLiveReading = false
        detectedBeatsCount = 0
        pulseWaveform = Array(repeating: 0, count: 44)
        trackingState = .searching
        switch source {
        case .bleHeartRate:
            startBLEHeartRate()
        case .appleWatchHealthKit:
            startHealthKitWatch()
        case .cameraFingerPPG:
            startCameraPPG()
        }
        if clockEnabled {
            onClockByte?(0xFA) // MIDI Start
            restartClockTimer(bpm: effectiveBPM)
        }
    }

    func stop() {
        let hadCamera = captureSession != nil
        isRunning = false
        stopClockTimer(sendStop: true)
        stopBLEHeartRate()
        stopHealthKitWatch()
        stopCameraPPG()
        trackingState = .idle
        statusMessage = "Stopped"
        connectedDeviceName = ""
        if hadCamera {
            onCameraReleased?()
        }
    }

    /// Releases the rear camera so Face/Hand/LiDAR tracking resumes while MIDI Clock holds the locked BPM.
    func holdAndResumeGestures() {
        guard isRunning, source == .cameraFingerPPG else { return }
        stopCameraPPG()
        if hasLiveReading {
            trackingState = .holdFreewheel
            statusMessage = String(format: "Holding %.0f BPM — Face/Hand/LiDAR active", effectiveBPM)
        } else {
            isRunning = false
            stopClockTimer(sendStop: true)
            trackingState = .idle
            statusMessage = "Camera closed — TrueDepth resumed"
        }
        onCameraReleased?()
    }

    func calibrateRestingHeartRate() {
        guard hasLiveReading, liveBPM >= 40 else { return }
        calibratedRestingHR = liveBPM
        applySmoothedBPM(liveBPM, immediate: true)
    }

    func clearCalibration() {
        calibratedRestingHR = nil
        if hasLiveReading {
            applySmoothedBPM(liveBPM, immediate: true)
        }
    }

    func setTargetBaseBPM(_ bpm: Double) {
        targetBaseBPM = max(60.0, min(180.0, bpm))
        if hasLiveReading, calibratedRestingHR != nil {
            applySmoothedBPM(liveBPM, immediate: true)
        }
    }

    func setMultiplier(_ mult: Double) {
        tempoMultiplier = mult
        calibratedRestingHR = nil
        if hasLiveReading {
            applySmoothedBPM(liveBPM, immediate: true)
        }
    }

    func setClockEnabled(_ enabled: Bool) {
        clockEnabled = enabled
        if isRunning {
            if enabled {
                onClockByte?(0xFA)
                restartClockTimer(bpm: effectiveBPM)
            } else {
                stopClockTimer(sendStop: true)
            }
        }
    }

    private func applySmoothedBPM(_ measured: Double, immediate: Bool = false) {
        let clamped = max(42.0, min(190.0, measured))
        if !hasLiveReading || immediate {
            liveBPM = clamped
        } else {
            liveBPM = liveBPM * 0.82 + clamped * 0.18
        }
        hasLiveReading = true
        let eff: Double
        if let restHR = calibratedRestingHR, restHR >= 40 {
            eff = max(45.0, min(195.0, targetBaseBPM * (liveBPM / restHR)))
        } else {
            eff = max(45.0, min(195.0, liveBPM * tempoMultiplier))
        }
        effectiveBPM = eff
        if syncArpeggiator {
            onEffectiveBPMChanged?(Float(eff))
        }
        if isRunning && clockEnabled && abs(eff - currentTimerBPM) >= 0.4 {
            restartClockTimer(bpm: eff)
        }
    }

    private func triggerRealBeatPulse() {
        detectedBeatsCount &+= 1
        beatFlash = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.11) { [weak self] in
            self?.beatFlash = false
        }
    }

    // MARK: - 24 PPQN MIDI Clock

    private func restartClockTimer(bpm: Double) {
        clockTimer?.cancel()
        let safeBPM = max(40.0, min(200.0, bpm))
        currentTimerBPM = safeBPM
        let intervalSec = 60.0 / (safeBPM * 24.0)
        let timer = DispatchSource.makeTimerSource(queue: clockQueue)
        timer.schedule(deadline: .now(), repeating: intervalSec, leeway: .milliseconds(1))
        timer.setEventHandler { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, self.isRunning, self.clockEnabled else { return }
                self.onClockByte?(0xF8)
                self.clockTickCounter &+= 1
                if self.clockTickCounter % 24 == 0 && !self.hasLiveReading {
                    self.beatFlash = false
                }
            }
        }
        clockTimer = timer
        timer.resume()
    }

    private func stopClockTimer(sendStop: Bool) {
        clockTimer?.cancel()
        clockTimer = nil
        currentTimerBPM = 0
        if sendStop {
            onClockByte?(0xFC) // MIDI Stop
        }
    }

    // MARK: - Source 1: BLE Heart Rate (0x180D)

    private func startBLEHeartRate() {
        statusMessage = "Scanning BLE Heart Rate (0x180D)..."
        if centralManager == nil {
            centralManager = CBCentralManager(delegate: self, queue: nil)
        } else if centralManager?.state == .poweredOn {
            centralManager?.scanForPeripherals(withServices: [Self.hrServiceUUID], options: nil)
        }
    }

    private func stopBLEHeartRate() {
        centralManager?.stopScan()
        if let p = hrPeripheral {
            centralManager?.cancelPeripheralConnection(p)
        }
        hrPeripheral = nil
    }

    // MARK: - Source 2: Apple Watch HealthKit Live Query

    private func startHealthKitWatch() {
        guard HKHealthStore.isHealthDataAvailable(),
              let hrType = HKObjectType.quantityType(forIdentifier: .heartRate) else {
            statusMessage = "HealthKit unavailable on this device"
            trackingState = .holdFreewheel
            return
        }
        statusMessage = "Requesting HealthKit access..."
        healthStore.requestAuthorization(toShare: nil, read: [hrType]) { [weak self] ok, error in
            Task { @MainActor [weak self] in
                guard let self, self.isRunning, self.source == .appleWatchHealthKit else { return }
                if !ok {
                    self.trackingState = .holdFreewheel
                    self.statusMessage = error?.localizedDescription
                        ?? "Enable HealthKit permission in iPhone Settings → Health"
                    return
                }
                self.statusMessage = "Waiting for Apple Watch (start a Workout on Watch for live 5s BPM)"
                let startWindow = Date().addingTimeInterval(-60)
                let pred = HKQuery.predicateForSamples(withStart: startWindow, end: nil, options: [])
                let query = HKAnchoredObjectQuery(
                    type: hrType,
                    predicate: pred,
                    anchor: nil,
                    limit: HKObjectQueryNoLimit
                ) { [weak self] _, samples, _, _, _ in
                    self?.consumeHealthSamples(samples)
                }
                query.updateHandler = { [weak self] _, samples, _, _, _ in
                    self?.consumeHealthSamples(samples)
                }
                self.healthQuery = query
                self.healthStore.execute(query)
            }
        }
    }

    private nonisolated func consumeHealthSamples(_ samples: [HKSample]?) {
        guard let latest = (samples as? [HKQuantitySample])?.last else { return }
        let unit = HKUnit.count().unitDivided(by: .minute())
        let bpm = latest.quantity.doubleValue(for: unit)
        Task { @MainActor [weak self] in
            guard let self, self.isRunning, self.source == .appleWatchHealthKit else { return }
            self.trackingState = .locked
            self.connectedDeviceName = "Apple Watch (Health)"
            self.statusMessage = String(format: "Watch live: %.0f BPM", bpm)
            self.triggerRealBeatPulse()
            self.applySmoothedBPM(bpm)
        }
    }

    private func stopHealthKitWatch() {
        if let q = healthQuery {
            healthStore.stop(q)
            healthQuery = nil
        }
    }

    // MARK: - Source 3: Crash-Proof Rear-Camera Finger PPG

    private func startCameraPPG() {
        #if targetEnvironment(simulator)
        trackingState = .holdFreewheel
        statusMessage = "Camera PPG unavailable in Simulator (holding BPM)"
        #else
        ppgRecentIBIs.removeAll()
        ppgMean = 0
        ppgBandpassPrevIn = 0
        ppgBandpassPrevOut = 0
        ppgLastPeakTime = 0
        ppgSettlingStart = 0
        fingerDetected = false
        redSignalLevel = 0
        statusMessage = "Cover the Main 1× lens (top-left, next to flash) lightly"

        // Pause ARKit first so iOS releases the camera hardware before AVCaptureSession opens
        onCameraRequested?()

        let session = AVCaptureSession()
        session.automaticallyConfiguresApplicationAudioSession = false
        session.usesApplicationAudioSession = false
        session.sessionPreset = .low
        guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
              let input = try? AVCaptureDeviceInput(device: device),
              session.canAddInput(input) else {
            trackingState = .holdFreewheel
            statusMessage = "Rear camera busy — TrueDepth resumed"
            onCameraReleased?()
            return
        }
        session.addInput(input)

        let output = AVCaptureVideoDataOutput()
        output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
        output.alwaysDiscardsLateVideoFrames = true
        let delegate = FingerPPGDelegate { [weak self] r, g, ts in
            Task { @MainActor [weak self] in
                self?.processPPGSample(red: r, green: g, timestamp: ts)
            }
        }
        output.setSampleBufferDelegate(delegate, queue: captureQueue)
        guard session.canAddOutput(output) else {
            trackingState = .holdFreewheel
            statusMessage = "Camera output unavailable — TrueDepth resumed"
            onCameraReleased?()
            return
        }
        session.addOutput(output)
        ppgDelegate = delegate
        captureSession = session

        // Wait briefly for ARKit pause to settle, start AVCaptureSession FIRST, then enable torch
        captureQueue.asyncAfter(deadline: .now() + 0.18) {
            session.startRunning()
            if device.hasTorch, device.isTorchAvailable {
                do {
                    try device.lockForConfiguration()
                    try device.setTorchModeOn(level: 0.60)
                    device.unlockForConfiguration()
                } catch {}
            }
        }
        #endif
    }

    private func stopCameraPPG() {
        ppgTorchIdleTimer?.invalidate()
        ppgTorchIdleTimer = nil
        if let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back) {
            setTorch(device: device, on: false)
        }
        let session = captureSession
        captureSession = nil
        ppgDelegate = nil
        captureQueue.async {
            session?.stopRunning()
        }
    }

    private func setTorch(device: AVCaptureDevice, on: Bool) {
        guard device.hasTorch, device.isTorchAvailable else { return }
        do {
            try device.lockForConfiguration()
            if on {
                try device.setTorchModeOn(level: 0.35)
            } else {
                device.torchMode = .off
            }
            device.unlockForConfiguration()
        } catch {
            // Safely ignore torch lock failures — never crash
        }
    }

    private func processPPGSample(red: Double, green: Double, timestamp: TimeInterval) {
        guard isRunning, source == .cameraFingerPPG else { return }
        redSignalLevel = red
        let fingerOn = red > 0.25 && red > green * 1.40
        fingerDetected = fingerOn

        if !fingerOn {
            if trackingState != .holdFreewheel {
                trackingState = .holdFreewheel
                statusMessage = hasLiveReading
                    ? String(format: "Finger lifted — HOLDING %.0f BPM (gestures resumed)", effectiveBPM)
                    : "Place fingertip over rear camera lens"
                ppgRecentIBIs.removeAll()
                ppgSettlingStart = 0
                ppgMean = 0
                ppgLastPeakTime = 0
                if hasLiveReading {
                    // Release rear camera immediately on finger lift so Face/Hand/LiDAR tracking resumes
                    stopCameraPPG()
                    onCameraReleased?()
                }
            }
            return
        }

        ppgTorchIdleTimer?.invalidate()
        ppgTorchIdleTimer = nil
        if ppgSettlingStart == 0 {
            ppgSettlingStart = timestamp
            trackingState = .settling
            statusMessage = "Finger detected — settling (1.5s)..."
            ppgMean = red
            ppgBandpassPrevIn = 0
            ppgBandpassPrevOut = 0
            if let dev = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back), dev.torchMode == .off {
                setTorch(device: dev, on: true)
            }
            return
        }
        if timestamp - ppgSettlingStart < 1.5 {
            ppgMean = ppgMean * 0.9 + red * 0.1
            return
        }

        ppgMean = ppgMean * 0.95 + red * 0.05
        let centered = red - ppgMean
        let filtered = ppgBandpassPrevOut * 0.72 + (centered - ppgBandpassPrevIn) * 0.28
        ppgBandpassPrevIn = centered
        ppgBandpassPrevOut = filtered

        // Push live filtered PPG sample into visible waveform ring
        let normWave = Float(max(-1.0, min(1.0, filtered * 120.0)))
        if pulseWaveform.count >= 44 { pulseWaveform.removeFirst() }
        pulseWaveform.append(normWave)

        let isRising = filtered > ppgPrevFiltered
        if ppgWasRising && !isRising && ppgPrevFiltered > 0.0012 {
            triggerRealBeatPulse()
            if ppgLastPeakTime > 0 {
                let ibi = timestamp - ppgLastPeakTime
                if ibi >= 0.33 && ibi <= 1.45 {
                    ppgRecentIBIs.append(ibi)
                    if ppgRecentIBIs.count > 7 { ppgRecentIBIs.removeFirst() }
                    if ppgRecentIBIs.count >= 3 {
                        let sorted = ppgRecentIBIs.sorted()
                        let medianIBI = sorted[sorted.count / 2]
                        let bpm = 60.0 / medianIBI
                        trackingState = .locked
                        connectedDeviceName = "Rear Camera PPG"
                        statusMessage = String(format: "Live pulse locked: %.0f BPM", bpm)
                        applySmoothedBPM(bpm)
                    } else {
                        statusMessage = "Reading real pulse (\(ppgRecentIBIs.count)/3 beats)..."
                    }
                }
            }
            ppgLastPeakTime = timestamp
        }
        ppgWasRising = isRising
        ppgPrevFiltered = filtered
        ppgLastContactTime = timestamp
    }
}

extension HeartRateClockEngine: CBCentralManagerDelegate, CBPeripheralDelegate {
    nonisolated func centralManagerDidUpdateState(_ central: CBCentralManager) {
        let state = central.state
        Task { @MainActor [weak self] in
            guard let self, self.isRunning, self.source == .bleHeartRate else { return }
            if state == .poweredOn {
                self.statusMessage = "Scanning for BLE Heart Rate / Watch..."
                central.scanForPeripherals(withServices: [Self.hrServiceUUID], options: nil)
            } else {
                self.statusMessage = "Bluetooth is off — holding BPM"
                self.trackingState = .holdFreewheel
            }
        }
    }

    nonisolated func centralManager(
        _ central: CBCentralManager,
        didDiscover peripheral: CBPeripheral,
        advertisementData: [String: Any],
        rssi RSSI: NSNumber
    ) {
        Task { @MainActor [weak self] in
            guard let self, self.isRunning, self.source == .bleHeartRate else { return }
            self.hrPeripheral = peripheral
            peripheral.delegate = self
            central.stopScan()
            self.statusMessage = "Connecting to \(peripheral.name ?? "Heart Rate")..."
            central.connect(peripheral, options: nil)
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.connectedDeviceName = peripheral.name ?? "BLE Heart Rate"
            self.statusMessage = "Connected to \(self.connectedDeviceName)"
            peripheral.discoverServices([Self.hrServiceUUID])
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        Task { @MainActor [weak self] in
            guard let self, self.isRunning, self.source == .bleHeartRate else { return }
            self.trackingState = .holdFreewheel
            self.statusMessage = String(format: "BLE disconnected — HOLDING %.0f BPM", self.effectiveBPM)
            central.scanForPeripherals(withServices: [Self.hrServiceUUID], options: nil)
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard let services = peripheral.services else { return }
        for svc in services where svc.uuid == Self.hrServiceUUID {
            peripheral.discoverCharacteristics([Self.hrMeasurementUUID], for: svc)
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard let chars = service.characteristics else { return }
        for ch in chars where ch.uuid == Self.hrMeasurementUUID {
            peripheral.setNotifyValue(true, for: ch)
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard characteristic.uuid == Self.hrMeasurementUUID,
              let data = characteristic.value, data.count >= 2 else { return }
        let flags = data[0]
        let is16Bit = (flags & 0x01) != 0
        let bpm: Double
        if is16Bit, data.count >= 3 {
            bpm = Double(UInt16(data[1]) | (UInt16(data[2]) << 8))
        } else {
            bpm = Double(data[1])
        }
        guard bpm >= 35 && bpm <= 220 else { return }
        Task { @MainActor [weak self] in
            guard let self, self.isRunning, self.source == .bleHeartRate else { return }
            self.trackingState = .locked
            self.statusMessage = String(format: "BLE live: %.0f BPM", bpm)
            self.triggerRealBeatPulse()
            self.applySmoothedBPM(bpm)
        }
    }
}

/// Computes mean (R, G) synchronously inside the capture callback so CVPixelBuffer is never retained across threads.
private final class FingerPPGDelegate: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    private let onSample: @Sendable (Double, Double, TimeInterval) -> Void

    init(onSample: @escaping @Sendable (Double, Double, TimeInterval) -> Void) {
        self.onSample = onSample
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let pb = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        CVPixelBufferLockBaseAddress(pb, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pb, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(pb) else { return }
        let width = CVPixelBufferGetWidth(pb)
        let height = CVPixelBufferGetHeight(pb)
        let bytesPerRow = CVPixelBufferGetBytesPerRow(pb)
        let ptr = base.assumingMemoryBound(to: UInt8.self)
        let stepX = max(1, width / 16)
        let stepY = max(1, height / 16)
        var sumR: Double = 0
        var sumG: Double = 0
        var count: Double = 0
        var y = 0
        while y < height {
            let row = ptr + y * bytesPerRow
            var x = 0
            while x < width {
                let offset = x * 4 // BGRA
                sumG += Double(row[offset + 1])
                sumR += Double(row[offset + 2])
                count += 1
                x += stepX
            }
            y += stepY
        }
        guard count > 0 else { return }
        let r = (sumR / count) / 255.0
        let g = (sumG / count) / 255.0
        let ts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer).seconds
        onSample(r, g, ts.isFinite ? ts : Date.timeIntervalSinceReferenceDate)
    }
}
