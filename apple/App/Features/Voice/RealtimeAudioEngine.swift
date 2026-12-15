import AVFoundation
import Foundation
import NuiCore

#if os(iOS)
import UIKit
#endif

#if DEBUG
private final class RealtimeDebugCounter: @unchecked Sendable {
    var value = 0
}
#endif

private final class RealtimeInputGate: @unchecked Sendable {
    private let lock = NSLock()
    private var suppressed = false

    func set(_ value: Bool) {
        lock.lock()
        suppressed = value
        lock.unlock()
    }

    func isSuppressed() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return suppressed
    }
}

@MainActor
final class RealtimeAudioEngine {
    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private let outputFormat = AVAudioFormat(
        commonFormat: .pcmFormatInt16,
        sampleRate: 24_000,
        channels: 1,
        interleaved: true
    )!
    private var running = false
    private var tapInstalled = false
    private var pendingPlayerBuffers = 0
    private let inputGate = RealtimeInputGate()
    private var sessionLease: VoiceAudioSession.Lease?
    private(set) var renderedSamples: Int64 = 0
    private(set) var isPlayingAudio = false

    var onPCM: ((Data) -> Void)?
    var onError: ((String) -> Void)?
    var onInputLevel: ((Double) -> Void)?
    var onOutputLevel: ((Double) -> Void)?
    var onPlaybackDrained: (() -> Void)?

    func start() async -> Bool {
        guard !running else { return true }
        guard await requestPermission() else {
            #if DEBUG
            print("[NuiVoice] realtime mic permission denied")
            #endif
            onError?("Microphone permission is required.")
            return false
        }
        do {
            sessionLease = try VoiceAudioSession.acquire(.realtime)

            engine.attach(player)
            engine.connect(player, to: engine.mainMixerNode, format: outputFormat)

            let input = engine.inputNode
            let inputFormat = input.outputFormat(forBus: 0)
            #if DEBUG
            #if os(iOS)
            let route = AVAudioSession.sharedInstance().currentRoute
            print(
                "[NuiVoice] realtime input format=\(inputFormat.sampleRate)Hz " +
                "ch=\(inputFormat.channelCount) routeIn=" +
                "\(route.inputs.map(\.portName).joined(separator: ",")) " +
                "routeOut=\(route.outputs.map(\.portName).joined(separator: ","))"
            )
            #endif
            #endif
            guard let converter = AVAudioConverter(from: inputFormat, to: outputFormat) else {
                #if DEBUG
                print("[NuiVoice] realtime converter failed")
                #endif
                onError?("The microphone format could not be converted.")
                return false
            }
            nonisolated(unsafe) let unsafeConverter = converter
            nonisolated(unsafe) let unsafeOutput = outputFormat
            nonisolated(unsafe) let unsafePCM = onPCM
            nonisolated(unsafe) let levelHandler = onInputLevel
            #if DEBUG
            nonisolated(unsafe) let debugCounter = RealtimeDebugCounter()
            #endif
            let gate = inputGate
            input.installTap(
                onBus: 0,
                bufferSize: 1_024,
                format: inputFormat
            ) { @Sendable buffer, _ in
                guard !gate.isSuppressed() else { return }
                #if DEBUG
                debugCounter.value += 1
                let tapCount = debugCounter.value
                #endif
                guard let converted = Self.convert(
                    buffer,
                    converter: unsafeConverter,
                    outputFormat: unsafeOutput
                ) else {
                    #if DEBUG
                    if tapCount <= 3 {
                        print("[NuiVoice] realtime convert failed at tap=\(tapCount)")
                    }
                    #endif
                    return
                }
                let level = Self.normalizedLevel(buffer)
                #if DEBUG
                if tapCount == 1 {
                    print(
                        "[NuiVoice] realtime first tap " +
                        "frames=\(buffer.frameLength) level=\(level) bytes=\(converted.count)"
                    )
                }
                #endif
                Task { @MainActor in
                    levelHandler?(level)
                    unsafePCM?(converted)
                }
            }
            tapInstalled = true

            engine.prepare()
            try engine.start()
            player.play()
            running = true
            #if DEBUG
            print("[NuiVoice] realtime engine started")
            #endif
            return true
        } catch {
            #if DEBUG
            print("[NuiVoice] realtime engine failed: \(error.localizedDescription)")
            #endif
            stop()
            onError?(error.localizedDescription)
            return false
        }
    }

    func play(_ pcm: Data) {
        guard running, !pcm.isEmpty else { return }
        let frames = pcm.count / 2
        guard frames > 0,
              let buffer = AVAudioPCMBuffer(
                pcmFormat: outputFormat,
                frameCapacity: AVAudioFrameCount(frames)
              ),
              let channel = buffer.int16ChannelData?[0]
        else { return }
        buffer.frameLength = AVAudioFrameCount(frames)
        pcm.withUnsafeBytes { raw in
            if let base = raw.baseAddress {
                channel.update(from: base.assumingMemoryBound(to: Int16.self), count: frames)
            }
        }
        pendingPlayerBuffers += 1
        isPlayingAudio = true
        player.scheduleBuffer(buffer) { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                self.pendingPlayerBuffers = max(0, self.pendingPlayerBuffers - 1)
                if self.pendingPlayerBuffers == 0 {
                    self.isPlayingAudio = false
                    self.onPlaybackDrained?()
                }
            }
        }
        renderedSamples += Int64(frames)
        onOutputLevel?(Self.normalizedLevel(pcm: pcm))
        if !player.isPlaying {
            player.play()
        }
    }

    func interrupt() {
        player.stop()
        pendingPlayerBuffers = 0
        isPlayingAudio = false
        renderedSamples = 0
        onOutputLevel?(0)
        if running {
            player.play()
        }
    }

    func setInputSuppressed(_ suppressed: Bool) {
        inputGate.set(suppressed)
    }

    /// Ends an active call: the microphone and engine stop immediately, then
    /// the end cue plays through the still-active session before it is released.
    func finish(playEndCue: Bool) {
        let lease = sessionLease
        sessionLease = nil
        stopEngine()
        inputGate.set(false)
        guard let lease else { return }
        guard playEndCue else {
            VoiceAudioSession.release(lease)
            return
        }
        let reservation = VoiceCuePlayer.reserve()
        Task { @MainActor in
            await VoiceCuePlayer.play(.ended, reservation: reservation)
            VoiceAudioSession.release(lease)
        }
    }

    func stop() {
        stopEngine()
        inputGate.set(false)
        if let lease = sessionLease {
            sessionLease = nil
            VoiceAudioSession.release(lease)
        }
    }

    private func stopEngine() {
        #if DEBUG
        if running || tapInstalled {
            print("[NuiVoice] realtime engine stop")
        }
        #endif
        if tapInstalled {
            engine.inputNode.removeTap(onBus: 0)
            tapInstalled = false
        }
        player.stop()
        engine.stop()
        running = false
        pendingPlayerBuffers = 0
        isPlayingAudio = false
        renderedSamples = 0
    }

    private func requestPermission() async -> Bool {
        #if os(iOS)
        let session = AVAudioSession.sharedInstance()
        switch session.recordPermission {
        case .granted:
            return true
        case .denied:
            return false
        default:
            return await withCheckedContinuation { continuation in
                session.requestRecordPermission { granted in
                    continuation.resume(returning: granted)
                }
            }
        }
        #else
        return await AVCaptureDevice.requestAccess(for: .audio)
        #endif
    }

    nonisolated private static func convert(
        _ buffer: AVAudioPCMBuffer,
        converter: AVAudioConverter,
        outputFormat: AVAudioFormat
    ) -> Data? {
        let ratio = outputFormat.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 16
        guard let converted = AVAudioPCMBuffer(
            pcmFormat: outputFormat,
            frameCapacity: capacity
        ) else { return nil }
        var error: NSError?
        var consumed = false
        let status = converter.convert(to: converted, error: &error) { _, outStatus in
            if consumed {
                // `.endOfStream` would end the converter permanently; this is
                // just the end of this buffer, not the end of the call.
                outStatus.pointee = .noDataNow
                return nil
            }
            consumed = true
            outStatus.pointee = .haveData
            return buffer
        }
        guard status != .error,
              converted.frameLength > 0,
              let channel = converted.int16ChannelData?[0]
        else { return nil }
        return Data(
            bytes: channel,
            count: Int(converted.frameLength) * MemoryLayout<Int16>.size
        )
    }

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
        return min(1, max(0, (sum / Double(count)).squareRoot() * 7))
    }

    nonisolated private static func normalizedLevel(pcm: Data) -> Double {
        let count = pcm.count / MemoryLayout<Int16>.size
        guard count > 0 else { return 0 }
        var sum: Double = 0
        pcm.withUnsafeBytes { raw in
            guard let base = raw.baseAddress?.assumingMemoryBound(to: Int16.self) else { return }
            for index in 0..<count {
                let sample = Double(base[index]) / Double(Int16.max)
                sum += sample * sample
            }
        }
        return min(1, max(0, (sum / Double(count)).squareRoot() * 5))
    }
}
