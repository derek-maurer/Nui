import Foundation
import NuiCore

@MainActor
final class TranscriberVoiceInput: StandardVoiceInputPort {
    private let transcriber: SpeechTranscriber

    init(_ transcriber: SpeechTranscriber) {
        self.transcriber = transcriber
    }

    func start(onLevel: @escaping (Double) -> Void) async -> Bool {
        transcriber.onLevel = onLevel
        await transcriber.start()
        return transcriber.isRecording
    }

    func stop(finalize: Bool) {
        transcriber.stop(finalize: finalize)
    }

    func endSession() {
        transcriber.endSession()
    }
}

@MainActor
final class ReadAloudVoiceSpeech: StandardVoiceSpeechPort {
    private let speaker: ReadAloudSpeaker
    private let server: () -> ServerAudioClient?
    private let voice: () -> String?
    private let speed: () -> Double

    init(
        speaker: ReadAloudSpeaker,
        server: @escaping () -> ServerAudioClient?,
        voice: @escaping () -> String?,
        speed: @escaping () -> Double
    ) {
        self.speaker = speaker
        self.server = server
        self.voice = voice
        self.speed = speed
    }

    func speak(_ text: String) async {
        speaker.speak(
            text,
            server: server(),
            voice: voice(),
            speed: speed()
        )
        while speaker.isSpeaking {
            try? await Task.sleep(for: .milliseconds(80))
        }
    }

    func stop() {
        speaker.stop()
    }
}

@MainActor
final class AppModelVoiceChat: StandardVoiceChatPort {
    weak var model: AppModel?

    init(model: AppModel) {
        self.model = model
    }

    func send(_ text: String) async throws -> StandardVoiceReply {
        guard let model else {
            throw NuiError.network("The chat is unavailable.")
        }
        return await model.sendVoiceTurn(text)
    }

    func cancel() {
        model?.stopStreaming()
    }
}
