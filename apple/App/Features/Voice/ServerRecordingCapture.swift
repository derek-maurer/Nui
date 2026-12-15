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
        // The conversation's VoiceAudioSession lease keeps a play-and-record
        // session active for the whole hands-free loop. This recorder must not
        // change the category or deactivate it between utterances.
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

}

/// Keeps a play-and-record engine running between Server STT utterances, so a
/// backgrounded Standard voice turn can think, speak, and re-arm after the
/// recorder closes its file. The conversation's session lease is owned by
/// `ServerSTTVoiceInput`; this keeper only holds the microphone engine alive.
@MainActor
final class ServerVoiceSessionKeeper {
    private let engine = AVAudioEngine()
    private var tapInstalled = false
    private var active = false

    func start() {
        guard !active else { return }
        do {
            let input = engine.inputNode
            let format = input.outputFormat(forBus: 0)
            input.removeTap(onBus: 0)
            input.installTap(onBus: 0, bufferSize: 1_024, format: format) { _, _ in }
            tapInstalled = true
            engine.prepare()
            try engine.start()
            active = true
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
    }
}

@MainActor
final class ServerSTTVoiceInput: StandardVoiceInputPort {
    private let capture: any ServerAudioCapturePort
    private let client: ServerAudioClient
    private let preferences: StandardVoicePreferences
    private let keeper = ServerVoiceSessionKeeper()
    private var controller: ServerRecordingController?
    private var sessionLease: VoiceAudioSession.Lease?
    private var endSessionTask: Task<Void, Never>?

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
        let startingConversation = sessionLease == nil
        if startingConversation {
            endSessionTask?.cancel()
            endSessionTask = nil
            do {
                let lease = try VoiceAudioSession.acquire(.standardVoice)
                sessionLease = lease
                await VoiceCuePlayer.play(.started)
                guard sessionLease?.id == lease.id else { return false }
            } catch {
                onFailure?()
                return false
            }
        }
        do {
            // A per-turn recording no longer configures the session itself, so
            // reassert activation after interruptions between utterances.
            try VoiceAudioSession.ensureActive()
        } catch {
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
            if startingConversation {
                releaseSession(playCue: false)
            }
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
        controller?.cancel()
        controller = nil
        keeper.stop()
        releaseSession(playCue: true)
    }

    private func releaseSession(playCue: Bool) {
        guard let lease = sessionLease else { return }
        sessionLease = nil
        endSessionTask?.cancel()
        if playCue {
            let reservation = VoiceCuePlayer.reserve()
            endSessionTask = Task { @MainActor in
                if !Task.isCancelled {
                    await VoiceCuePlayer.play(.ended, reservation: reservation)
                }
                VoiceAudioSession.release(lease)
            }
        } else {
            VoiceAudioSession.release(lease)
            endSessionTask = nil
        }
    }

    private static func requestMicrophone() async -> Bool {
        #if os(iOS)
        return await AVAudioApplication.requestRecordPermission()
        #else
        return await AVCaptureDevice.requestAccess(for: .audio)
        #endif
    }
}
