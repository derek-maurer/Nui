import AVFoundation
import Foundation
import NuiCore

/// AVAudioRecorder-based capture for server STT with dBFS metering.
@MainActor
final class RecorderServerAudioCapture: ServerAudioCapturePort {
    private var recorder: AVAudioRecorder?
    private var meterTimer: Timer?
    private var fileURL: URL?
    private var onLevel: (@Sendable (Double) -> Void)?

    func start(onLevel: @escaping @Sendable (Double) -> Void) throws {
        cancel()
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("nui-stt-\(UUID().uuidString).wav")
        let settings: [String: Any] = [
            AVFormatIDKey: Int(kAudioFormatLinearPCM),
            AVSampleRateKey: 16_000.0,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
        ]
        #if os(iOS)
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.record, mode: .measurement, options: [.duckOthers])
        try session.setActive(true)
        #endif
        let recorder = try AVAudioRecorder(url: url, settings: settings)
        recorder.isMeteringEnabled = true
        guard recorder.record() else {
            try? FileManager.default.removeItem(at: url)
            throw NuiError.network("Microphone recording could not start.")
        }
        self.recorder = recorder
        self.fileURL = url
        self.onLevel = onLevel

        meterTimer = Timer.scheduledTimer(withTimeInterval: 0.12, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.sample()
            }
        }
    }

    func stop() -> Data? {
        meterTimer?.invalidate()
        meterTimer = nil
        recorder?.stop()
        recorder = nil
        deactivateSession()
        guard let url = fileURL else { return nil }
        defer {
            try? FileManager.default.removeItem(at: url)
            fileURL = nil
        }
        return try? Data(contentsOf: url)
    }

    func cancel() {
        meterTimer?.invalidate()
        meterTimer = nil
        recorder?.stop()
        recorder = nil
        deactivateSession()
        if let url = fileURL {
            try? FileManager.default.removeItem(at: url)
        }
        fileURL = nil
    }

    private func sample() {
        guard let recorder else { return }
        recorder.updateMeters()
        onLevel?(Double(recorder.averagePower(forChannel: 0)))
    }

    private func deactivateSession() {
        #if os(iOS)
        try? AVAudioSession.sharedInstance().setActive(
            false,
            options: .notifyOthersOnDeactivation
        )
        #endif
    }
}

/// Keeps a play-and-record engine running between Server STT utterances, so a
/// backgrounded Standard voice turn can think, speak, and re-arm after the
/// recorder closes its file.
@MainActor
final class ServerVoiceSessionKeeper {
    private let engine = AVAudioEngine()
    private var tapInstalled = false
    private var active = false

    func start() {
        guard !active else { return }
        do {
            #if os(iOS)
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(
                .playAndRecord,
                mode: .default,
                options: [.defaultToSpeaker, .allowBluetooth, .mixWithOthers]
            )
            try session.setActive(true)
            #endif
            let input = engine.inputNode
            let format = input.outputFormat(forBus: 0)
            input.removeTap(onBus: 0)
            input.installTap(onBus: 0, bufferSize: 1_024, format: format) { _, _ in }
            tapInstalled = true
            engine.prepare()
            try engine.start()
            active = true
            NuiVoiceAudioSession.isActive = true
        } catch {
            stop()
        }
    }

    func stop() {
        let owned = active || tapInstalled
        guard owned else { return }
        if tapInstalled {
            engine.stop()
            engine.inputNode.removeTap(onBus: 0)
            tapInstalled = false
        }
        active = false
        NuiVoiceAudioSession.isActive = false
        #if os(iOS)
        try? AVAudioSession.sharedInstance().setActive(
            false,
            options: .notifyOthersOnDeactivation
        )
        #endif
    }
}

@MainActor
final class ServerSTTVoiceInput: StandardVoiceInputPort {
    private let capture: any ServerAudioCapturePort
    private let client: ServerAudioClient
    private let preferences: StandardVoicePreferences
    private let keeper = ServerVoiceSessionKeeper()
    private var controller: ServerRecordingController?

    var onFinal: ((String) -> Void)?
    var onFailure: (() -> Void)?
    var onLevel: ((Double) -> Void)?

    init(
        capture: any ServerAudioCapturePort,
        client: ServerAudioClient,
        preferences: StandardVoicePreferences
    ) {
        self.capture = capture
        self.client = client
        self.preferences = preferences
    }

    func start(onLevel: @escaping (Double) -> Void) async -> Bool {
        keeper.stop()
        self.onLevel = onLevel
        guard await Self.requestMicrophone() else {
            onFailure?()
            return false
        }
        let controller = ServerRecordingController(
            capture: capture,
            transcribe: { [client] audio, language in
                try await client.transcribe(audio: audio, language: language)
            },
            policy: ServerRecordingPolicy(
                silenceHoldMilliseconds: preferences.silenceHoldMilliseconds,
                thresholdDBFS: preferences.thresholdDBFS
            ),
            language: preferences.language
        )
        controller.onFinish = { [weak self] result in
            switch result {
            case .transcribed(let text):
                self?.onFinal?(text)
            case .cancelled:
                break
            case .failed:
                self?.onFailure?()
            }
        }
        controller.onLevel = { [weak self] level in
            // Server capture reports dBFS (-160…0); the dock wants 0…1.
            let normalized = max(0, min(1, (level + 60) / 60))
            self?.onLevel?(normalized)
        }
        do {
            try controller.start()
        } catch {
            onFailure?()
            return false
        }
        self.controller = controller
        return true
    }

    func stop(finalize: Bool) {
        let hadController = controller != nil
        if finalize {
            controller?.finish()
        } else {
            controller?.cancel()
            controller = nil
        }
        if hadController {
            keeper.start()
        }
    }

    func endSession() {
        keeper.stop()
    }

    private static func requestMicrophone() async -> Bool {
        #if os(iOS)
        return await AVAudioApplication.requestRecordPermission()
        #else
        return await AVCaptureDevice.requestAccess(for: .audio)
        #endif
    }
}
