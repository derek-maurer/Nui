import AVFoundation
import Foundation
import NuiCore
import Observation
import Speech

#if os(iOS)
import MediaPlayer
import UIKit
#endif

private final class SpeechRequestBox: @unchecked Sendable {
    private let lock = NSLock()
    private var request: SFSpeechAudioBufferRecognitionRequest?

    func set(_ request: SFSpeechAudioBufferRecognitionRequest?) {
        lock.lock()
        self.request = request
        lock.unlock()
    }

    func append(_ buffer: AVAudioPCMBuffer) {
        lock.lock()
        let request = self.request
        lock.unlock()
        request?.append(buffer)
    }
}

@MainActor
@Observable
final class SpeechTranscriber {
    private(set) var isRecording = false
    private(set) var status = "Tap the microphone to dictate"
    private let recognizer = SFSpeechRecognizer(locale: Locale.current)
    private let audioEngine = AVAudioEngine()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var tapInstalled = false
    private var sessionActive = false
    private var sessionLease: VoiceAudioSession.Lease?
    private var lifecycle = 0
    private var endSessionTask: Task<Void, Never>?
    private var requestBox: SpeechRequestBox?

    var onText: ((String) -> Void)?
    var onFinal: ((String) -> Void)?
    var onFailure: (() -> Void)?
    var onLevel: ((Double) -> Void)?
    private var lastTranscript = ""

    func toggle() async {
        if isRecording {
            stop()
        } else {
            await start()
        }
    }

    func start() async {
        guard await requestPermissions() else {
            #if DEBUG
            print("[NuiVoice] transcriber permissions denied")
            #endif
            status = "Microphone or speech recognition permission was denied."
            endSession()
            onFailure?()
            return
        }
        guard let recognizer, recognizer.isAvailable else {
            #if DEBUG
            print("[NuiVoice] recognizer unavailable")
            #endif
            status = "Speech recognition is unavailable."
            endSession()
            onFailure?()
            return
        }

        stop()
        let startingSession = !sessionActive
        let token = lifecycle
        do {
            if startingSession {
                try activateSession()
                try startAudioEngine()
            }
            guard token == lifecycle, sessionActive else { return }
            if startingSession {
                // The route is active once the engine is running; the request
                // is attached after the cue so recognition never sees it.
                await VoiceCuePlayer.play(.started)
                guard token == lifecycle, sessionActive else { return }
            }
            let request = SFSpeechAudioBufferRecognitionRequest()
            request.shouldReportPartialResults = true
            // Match the dictation path: prefer on-device recognition, but do
            // not force it when the recognizer/model does not support it.
            request.requiresOnDeviceRecognition = false
            if recognizer.supportsOnDeviceRecognition {
                request.requiresOnDeviceRecognition = true
            }
            self.request = request
            requestBox?.set(request)
            isRecording = true
            status = "Listening…"
            #if DEBUG
            print("[NuiVoice] transcriber request started")
            #endif

            task = recognizer.recognitionTask(with: request) { [weak self] result, error in
                Task { @MainActor in
                    guard let self, self.request === request else { return }
                    if let result {
                        let text = result.bestTranscription.formattedString
                        self.lastTranscript = text
                        self.onText?(text)
                        if result.isFinal {
                            self.onFinal?(text)
                            self.stop()
                            self.status = "Transcription complete"
                        }
                    }
                    if error != nil {
                        #if DEBUG
                        print("[NuiVoice] transcriber task error: \(error!.localizedDescription)")
                        #endif
                        let pending = self.lastTranscript
                        self.stop()
                        self.status = "Dictation stopped"
                        if !pending.isEmpty {
                            self.onFinal?(pending)
                        } else {
                            self.onFailure?()
                        }
                    }
                }
            }
        } catch {
            #if DEBUG
            print("[NuiVoice] transcriber start failed: \(error.localizedDescription)")
            #endif
            abortSession()
            status = "Dictation could not start."
            onFailure?()
        }
    }

    /// Acquires the conversation's session before the microphone engine starts,
    /// so the start cue plays before the mic can pick it up or recognition can
    /// see it.
    private func activateSession() throws {
        endSessionTask?.cancel()
        endSessionTask = nil
        let lease = try VoiceAudioSession.acquire(.standardVoice)
        sessionLease = lease
        sessionActive = true
    }

    /// Keeps one play-and-record session and one input tap alive for the whole
    /// hands-free loop. While a request exists its buffers go to the recognizer;
    /// between requests the engine keeps running (and the app alive in the
    /// background) without delivering audio anywhere.
    private func startAudioEngine() throws {
        let box = SpeechRequestBox()
        requestBox = box
        let input = audioEngine.inputNode
        let format = input.outputFormat(forBus: 0)
        #if DEBUG
        print(
            "[NuiVoice] transcriber session format=\(format.sampleRate)Hz ch=\(format.channelCount)"
        )
        #endif
        input.removeTap(onBus: 0)
        // The tap runs on the realtime audio thread, outside the main actor.
        nonisolated(unsafe) let levelHandler = onLevel
        input.installTap(onBus: 0, bufferSize: 1_024, format: format) { @Sendable buffer, _ in
            box.append(buffer)
            let level = Self.normalizedLevel(buffer)
            Task { @MainActor in levelHandler?(level) }
        }
        tapInstalled = true
        audioEngine.prepare()
        try audioEngine.start()
        #if DEBUG
        print("[NuiVoice] transcriber session started")
        #endif
    }

    /// Stops recognition but leaves the audio engine and session running, so a
    /// backgrounded hands-free turn can keep thinking, speak, and re-arm.
    func stop(finalize: Bool = false) {
        requestBox?.set(nil)
        request?.endAudio()
        isRecording = false
        lastTranscript = ""
        if finalize {
            // Leave the recognition task alive so it can deliver its final result.
            return
        }
        task?.cancel()
        request = nil
        task = nil
    }

    /// Releases the microphone session at the end of the whole voice session.
    /// The microphone engine stops immediately; the end cue then plays through
    /// the still-active session before the lease is released.
    func endSession() {
        let owned = sessionActive || tapInstalled || sessionLease != nil
        stop(finalize: false)
        guard owned else { return }
        lifecycle += 1
        stopMicrophone()
        sessionActive = false
        guard let lease = sessionLease else { return }
        sessionLease = nil
        endSessionTask?.cancel()
        let reservation = VoiceCuePlayer.reserve()
        endSessionTask = Task { @MainActor in
            if !Task.isCancelled {
                await VoiceCuePlayer.play(.ended, reservation: reservation)
            }
            VoiceAudioSession.release(lease)
        }
    }

    private func abortSession() {
        let owned = sessionActive || tapInstalled || sessionLease != nil
        stop(finalize: false)
        guard owned else { return }
        lifecycle += 1
        stopMicrophone()
        sessionActive = false
        if let lease = sessionLease {
            sessionLease = nil
            VoiceAudioSession.release(lease)
        }
        endSessionTask?.cancel()
        endSessionTask = nil
    }

    private func stopMicrophone() {
        if tapInstalled {
            audioEngine.stop()
            audioEngine.inputNode.removeTap(onBus: 0)
            tapInstalled = false
        }
        requestBox = nil
    }

    private func requestPermissions() async -> Bool {
        guard await SpeechPermissions.requestSpeech() else { return false }
        return await SpeechPermissions.requestMicrophone()
    }

    /// Fast-attack normalized RMS for the hands-free dock meter.
    nonisolated private static func normalizedLevel(_ buffer: AVAudioPCMBuffer) -> Double {
        guard let channel = buffer.floatChannelData?[0], buffer.frameLength > 0 else {
            return 0
        }
        let count = Int(buffer.frameLength)
        var sum: Double = 0
        for index in 0..<count {
            let sample = Double(channel[index])
            sum += sample * sample
        }
        let rms = (sum / Double(count)).squareRoot()
        return min(1, max(0, rms * 7))
    }
}
