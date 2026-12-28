import AVFoundation
import NuiCore
import Observation
import Speech

/// Drives dictation for the composer: live words while speaking, a final
/// transcript when done, and cancel that leaves the field as it was.
@MainActor
@Observable
final class DictationController {
    enum State: Equatable {
        case idle
        case starting
        case listening
        case transcribing
        case failed(String)
    }

    private(set) var state: State = .idle
    private(set) var liveText = ""
    private(set) var level: Double = 0
    /// Recent input levels, oldest first, for the waveform.
    private(set) var levelHistory: [Double] = []

    var onPartial: ((String) -> Void)?
    var onFinish: ((String) -> Void)?
    var onCancel: (() -> Void)?

    private var session: (any DictationSession)?

    var isActive: Bool {
        switch state {
        case .starting, .listening, .transcribing: true
        case .idle, .failed: false
        }
    }

    var isFailed: Bool {
        if case .failed = state { return true }
        return false
    }

    /// Loads the on-device speech model ahead of the first press, so the first
    /// mic tap doesn't stall behind a silent multi-minute install. Safe to call
    /// repeatedly; a no-op once installed.
    func prepare() {
        DotScopeRenderer.prewarm()
        #if !targetEnvironment(simulator)
        if #available(iOS 26.0, macOS 26.0, *), Speech.SpeechTranscriber.isAvailable {
            Task { await DictationModelStore.shared.prepare() }
        }
        #endif
    }

    func start() async {
        guard !isActive else { return }
        liveText = ""
        level = 0
        levelHistory = []
        DictationLevels.shared.set(0)
        state = .starting

        let session = Self.makeSession(
            onPartial: { [weak self] text in
                self?.liveText = text
                self?.onPartial?(text)
            },
            onLevel: { [weak self] value in
                guard let self else { return }
                self.level = value
                self.levelHistory.append(value)
                if self.levelHistory.count > 120 {
                    self.levelHistory.removeFirst(self.levelHistory.count - 120)
                }
            },
            onFailure: { [weak self] message in
                self?.fail(message)
            }
        )
        self.session = session

        do {
            try await session.start()
            guard state == .starting else {
                // Cancelled while the engine was starting.
                await session.cancel()
                return
            }
            state = .listening
        } catch {
            fail(Self.message(for: error))
        }
    }

    @discardableResult
    func finish() async -> String? {
        guard let session else { return nil }
        state = .transcribing
        do {
            let text = try await session.stop()
            self.session = nil
            state = .idle
            liveText = ""
            level = 0
            levelHistory = []
            DictationLevels.shared.set(0)
            onFinish?(text)
            return text
        } catch {
            fail(Self.message(for: error))
            return nil
        }
    }

    func cancel() async {
        await session?.cancel()
        session = nil
        state = .idle
        liveText = ""
        level = 0
        levelHistory = []
        DictationLevels.shared.set(0)
        onCancel?()
    }

    private func fail(_ message: String) {
        Task { await session?.cancel() }
        session = nil
        state = .failed(message.isEmpty ? "Dictation could not start." : message)
        liveText = ""
        level = 0
        DictationLevels.shared.set(0)
    }

    private static func message(for error: Error) -> String {
        if let error = error as? DictationError {
            return error.message
        }
        if error is URLError {
            return DictationError.modelDownload.message
        }
        return (error as? LocalizedError)?.errorDescription
            ?? "Dictation could not start."
    }

    private static func makeSession(
        onPartial: @escaping (String) -> Void,
        onLevel: @escaping (Double) -> Void,
        onFailure: @escaping (String) -> Void
    ) -> any DictationSession {
        #if targetEnvironment(simulator)
        if ProcessInfo.processInfo.arguments.contains("--dictation-replay") {
            return ReplayDictationSession(
                onPartial: onPartial,
                onLevel: onLevel,
                onFailure: onFailure
            )
        }
        #endif
        #if targetEnvironment(simulator)
        // The simulator has no on-device speech assets; fall back to the
        // server-backed recognizer so real dictation works there too.
        return LegacyDictationSession(
            onPartial: onPartial,
            onLevel: onLevel,
            onFailure: onFailure
        )
        #else
        if #available(iOS 26.0, macOS 26.0, *), Speech.SpeechTranscriber.isAvailable {
            return AppleDictationSession(
                locale: Locale.current,
                onPartial: onPartial,
                onLevel: onLevel,
                onFailure: onFailure
            )
        }
        return LegacyDictationSession(
            onPartial: onPartial,
            onLevel: onLevel,
            onFailure: onFailure
        )
        #endif
    }
}

enum DictationError: Error {
    case permission
    case unavailable
    case empty
    case localeUnsupported
    case modelDownload

    var message: String {
        switch self {
        case .permission: "Microphone access is off. Enable it in Settings to dictate."
        case .unavailable: "Speech recognition isn't available on this device."
        case .empty: "No speech was heard."
        case .localeUnsupported: "Dictation isn't available for your language yet."
        case .modelDownload: "Couldn't download the dictation model."
        }
    }
}

/// Permission prompts called from any isolation. `SFSpeechRecognizer` invokes
/// its callback on a TCC queue; a main-actor-isolated closure there traps in
/// `dispatch_assert_queue`, so these stay nonisolated.
nonisolated enum SpeechPermissions {
    static func requestSpeech() async -> Bool {
        if SFSpeechRecognizer.authorizationStatus() == .authorized { return true }
        return await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { status in
                continuation.resume(returning: status == .authorized)
            }
        }
    }

    static func requestMicrophone() async -> Bool {
        #if os(iOS)
        if AVAudioApplication.shared.recordPermission == .granted { return true }
        return await AVAudioApplication.requestRecordPermission()
        #else
        if AVCaptureDevice.authorizationStatus(for: .audio) == .authorized { return true }
        return await AVCaptureDevice.requestAccess(for: .audio)
        #endif
    }
}

@MainActor
protocol DictationSession: AnyObject {
    func start() async throws
    /// Stops capture and returns the final transcript.
    func stop() async throws -> String
    func cancel() async
}

// MARK: - Apple Speech (iOS/macOS 26+)

/// Microphone audio on its way to the speech analyzer. The mic starts before
/// the model is ready, so buffers wait here (copied, bounded) until `connect`;
/// from then on each is converted and handed straight on.
@available(iOS 26.0, macOS 26.0, *)
private final class DictationInput: @unchecked Sendable {
    /// About thirty seconds of 48 kHz mono Float32 bounds what waits for a
    /// model that never loads.
    private static let maxPendingBytes = 48_000 * 30 * MemoryLayout<Float>.size
    private let lock = NSLock()
    private var pending: [AVAudioPCMBuffer] = []
    private var pendingBytes = 0
    private var continuation: AsyncStream<AnalyzerInput>.Continuation?
    private var converter: AVAudioConverter?
    private var targetFormat: AVAudioFormat?
    private var ended = false
    private var discarded = false

    func append(_ buffer: AVAudioPCMBuffer) {
        lock.lock()
        if discarded || ended {
            lock.unlock()
            return
        }
        if let continuation, let format = targetFormat {
            let inputs = Self.analyzerInputs(from: buffer, converter: converter, format: format)
            for input in inputs { continuation.yield(input) }
            lock.unlock()
            return
        }
        guard let copy = Self.copy(buffer) else {
            lock.unlock()
            return
        }
        pending.append(copy)
        pendingBytes += Self.byteCount(copy)
        while pendingBytes > Self.maxPendingBytes, pending.count > 1 {
            let removed = pending.removeFirst()
            pendingBytes -= Self.byteCount(removed)
        }
        lock.unlock()
    }

    /// Hands over the audio heard so far, then everything that follows.
    func connect(
        converter: AVAudioConverter?,
        format: AVAudioFormat,
        continuation: AsyncStream<AnalyzerInput>.Continuation
    ) {
        lock.lock()
        guard !discarded, !ended else {
            lock.unlock()
            continuation.finish()
            return
        }
        self.converter = converter
        self.targetFormat = format
        self.continuation = continuation
        let pending = self.pending
        self.pending.removeAll()
        self.pendingBytes = 0
        for buffer in pending {
            for input in Self.analyzerInputs(from: buffer, converter: converter, format: format) {
                continuation.yield(input)
            }
        }
        lock.unlock()
    }

    /// The mic stopped: once connected, the analyzer's input ends.
    func end() {
        lock.lock()
        ended = true
        continuation?.finish()
        continuation = nil
        pending.removeAll()
        pendingBytes = 0
        lock.unlock()
    }

    /// Cancelled: nothing heard so far, or from now on, reaches the analyzer.
    func discard() {
        lock.lock()
        discarded = true
        continuation?.finish()
        continuation = nil
        pending.removeAll()
        pendingBytes = 0
        lock.unlock()
    }

    private static func byteCount(_ buffer: AVAudioPCMBuffer) -> Int {
        Int(buffer.frameLength) * Int(buffer.format.channelCount) * MemoryLayout<Float>.size
    }

    private static func copy(_ buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        guard let copy = AVAudioPCMBuffer(pcmFormat: buffer.format, frameCapacity: buffer.frameLength) else {
            return nil
        }
        copy.frameLength = buffer.frameLength
        let frames = Int(buffer.frameLength)
        let channels = Int(buffer.format.channelCount)
        if let source = buffer.floatChannelData, let destination = copy.floatChannelData {
            if buffer.format.isInterleaved {
                memcpy(destination[0], source[0], frames * channels * MemoryLayout<Float>.size)
            } else {
                for channel in 0..<channels {
                    memcpy(destination[channel], source[channel], frames * MemoryLayout<Float>.size)
                }
            }
        } else if let source = buffer.int16ChannelData, let destination = copy.int16ChannelData {
            if buffer.format.isInterleaved {
                memcpy(destination[0], source[0], frames * channels * MemoryLayout<Int16>.size)
            } else {
                for channel in 0..<channels {
                    memcpy(destination[channel], source[channel], frames * MemoryLayout<Int16>.size)
                }
            }
        } else if let source = buffer.int32ChannelData, let destination = copy.int32ChannelData {
            if buffer.format.isInterleaved {
                memcpy(destination[0], source[0], frames * channels * MemoryLayout<Int32>.size)
            } else {
                for channel in 0..<channels {
                    memcpy(destination[channel], source[channel], frames * MemoryLayout<Int32>.size)
                }
            }
        } else {
            return nil
        }
        return copy
    }

    /// Converts a hardware-format tap buffer into the analyzer's format.
    private static func analyzerInputs(
        from buffer: AVAudioPCMBuffer,
        converter: AVAudioConverter?,
        format: AVAudioFormat
    ) -> [AnalyzerInput] {
        guard let converter else {
            guard let copy = Self.copy(buffer) else { return [] }
            return [AnalyzerInput(buffer: copy)]
        }
        let ratio = format.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount(
            (Double(buffer.frameLength) * ratio).rounded(.up)
        ) + 32
        guard let output = AVAudioPCMBuffer(
            pcmFormat: format,
            frameCapacity: capacity
        ) else {
            return []
        }
        var error: NSError?
        var supplied = false
        let status = converter.convert(to: output, error: &error) { _, inputStatus in
            if supplied {
                inputStatus.pointee = .noDataNow
                return nil
            }
            supplied = true
            inputStatus.pointee = .haveData
            return buffer
        }
        guard status == .haveData || status == .inputRanDry,
              output.frameLength > 0
        else {
            return []
        }
        return [AnalyzerInput(buffer: output)]
    }
}

@available(iOS 26.0, macOS 26.0, *)
@MainActor
private final class AppleDictationSession: DictationSession {
    private let locale: Locale
    private let onPartial: (String) -> Void
    private let onLevel: (Double) -> Void
    private let onFailure: (String) -> Void

    private let engine = AVAudioEngine()
    private var model: DictationModelStore.Loaded?
    private var input: DictationInput?
    private var continuation: AsyncStream<AnalyzerInput>.Continuation?
    private var resultsTask: Task<Void, Never>?
    private var analysisTask: Task<Void, Never>?
    private var finalized = ""
    private var volatileText = ""
    private var isRunning = false
    private var stopRequested = false
    private var cancelRequested = false
    private var lastLevelReport = Date.distantPast

    init(
        locale: Locale,
        onPartial: @escaping (String) -> Void,
        onLevel: @escaping (Double) -> Void,
        onFailure: @escaping (String) -> Void
    ) {
        self.locale = locale
        self.onPartial = onPartial
        self.onLevel = onLevel
        self.onFailure = onFailure
    }

    func start() async throws {
        guard await Self.requestMicrophone() else { throw DictationError.permission }

        #if os(iOS)
        let audioSession = AVAudioSession.sharedInstance()
        try audioSession.setCategory(.record, mode: .measurement, options: [.duckOthers])
        try audioSession.setActive(true, options: .notifyOthersOnDeactivation)
        #endif

        // The mic goes live first: the scope moves and the first words are
        // captured while the model finishes loading. `DictationInput` holds
        // the audio until the analyzer is ready.
        let input = DictationInput()
        self.input = input
        let hardwareFormat = engine.inputNode.outputFormat(forBus: 0)
        guard hardwareFormat.channelCount > 0 else {
            throw DictationError.unavailable
        }

        engine.inputNode.removeTap(onBus: 0)
        engine.inputNode.installTap(onBus: 0, bufferSize: 4_096, format: hardwareFormat) { @Sendable [weak self] buffer, _ in
            DictationLevels.shared.update(buffer)
            input.append(buffer)
            // Rough level for the meter; reporting is throttled on the main actor.
            let level = Double(DictationLevels.level(of: buffer))
            Task { @MainActor [weak self] in
                self?.reportLevel(level)
            }
        }
        engine.prepare()
        try engine.start()

        let model: DictationModelStore.Loaded
        do {
            model = try await DictationModelStore.shared.take(locale: locale)
        } catch {
            stopCapture()
            deactivateAudioSession()
            await DictationModelStore.shared.prewarm()
            throw error
        }
        guard !stopRequested, !cancelRequested else {
            stopCapture()
            deactivateAudioSession()
            await DictationModelStore.shared.prewarm()
            return
        }
        self.model = model
        let analyzerFormat = model.format
        let converter = hardwareFormat == analyzerFormat
            ? nil
            : AVAudioConverter(from: hardwareFormat, to: analyzerFormat)
        let (stream, continuation) = AsyncStream<AnalyzerInput>.makeStream()
        self.continuation = continuation
        input.connect(converter: converter, format: analyzerFormat, continuation: continuation)

        resultsTask = Task { @MainActor [weak self] in
            do {
                for try await result in model.transcriber.results {
                    guard let self else { return }
                    let text = String(result.text.characters)
                    if result.isFinal {
                        self.finalized = Self.join(self.finalized, text)
                        self.volatileText = ""
                    } else {
                        self.volatileText = text
                    }
                    self.onPartial(Self.join(self.finalized, self.volatileText))
                }
            } catch is CancellationError {
                // Stopped.
            } catch {
                self?.onFailure(error.localizedDescription)
            }
        }

        analysisTask = Task { [analyzer = model.analyzer] in
            do {
                try await analyzer.start(inputSequence: stream)
            } catch is CancellationError {
                // Stopped.
            } catch {
                await MainActor.run { [weak self] in
                    self?.onFailure(error.localizedDescription)
                }
            }
        }
        isRunning = true
    }

    func stop() async throws -> String {
        stopRequested = true
        guard isRunning else {
            stopCapture()
            deactivateAudioSession()
            await DictationModelStore.shared.prewarm()
            return ""
        }
        stopCapture()
        continuation?.finish()
        continuation = nil
        if let analyzer = model?.analyzer {
            do {
                try await analyzer.finalizeAndFinishThroughEndOfInput()
            } catch {
                // The results already finalized are still usable.
            }
        }
        await analysisTask?.value
        analysisTask = nil
        await resultsTask?.value
        resultsTask = nil
        model = nil
        isRunning = false
        deactivateAudioSession()
        await DictationModelStore.shared.prewarm()

        let text = Self.join(finalized, volatileText)
        finalized = ""
        volatileText = ""
        guard !text.isEmpty else { throw DictationError.empty }
        return text
    }

    func cancel() async {
        cancelRequested = true
        if engine.isRunning {
            engine.stop()
        }
        engine.inputNode.removeTap(onBus: 0)
        input?.discard()
        input = nil
        continuation?.finish()
        continuation = nil
        resultsTask?.cancel()
        resultsTask = nil
        analysisTask?.cancel()
        analysisTask = nil
        if let analyzer = model?.analyzer {
            await analyzer.cancelAndFinishNow()
        }
        model = nil
        isRunning = false
        finalized = ""
        volatileText = ""
        DictationLevels.shared.set(0)
        deactivateAudioSession()
        await DictationModelStore.shared.prewarm()
    }

    private func stopCapture() {
        if engine.isRunning {
            engine.stop()
        }
        engine.inputNode.removeTap(onBus: 0)
        input?.end()
        input = nil
        DictationLevels.shared.set(0)
    }

    private func reportLevel(_ value: Double) {
        let now = Date()
        guard now.timeIntervalSince(lastLevelReport) > 0.08 else { return }
        lastLevelReport = now
        onLevel(value)
    }

    private func deactivateAudioSession() {
        #if os(iOS)
        try? AVAudioSession.sharedInstance().setActive(
            false,
            options: .notifyOthersOnDeactivation
        )
        #endif
    }

    private static func join(_ first: String, _ second: String) -> String {
        let left = first.trimmingCharacters(in: .whitespacesAndNewlines)
        let right = second.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !left.isEmpty else { return right }
        guard !right.isEmpty else { return left }
        return left + (left.hasSuffix(" ") ? "" : " ") + right
    }

    static func requestMicrophone() async -> Bool {
        #if os(iOS)
        if AVAudioApplication.shared.recordPermission == .granted { return true }
        return await AVAudioApplication.requestRecordPermission()
        #else
        if AVCaptureDevice.authorizationStatus(for: .audio) == .authorized { return true }
        return await AVCaptureDevice.requestAccess(for: .audio)
        #endif
    }
}

/// The on-device SpeechAnalyzer model, installed once and kept warm for the
/// next press. The session starts the mic first, and `DictationInput` holds
/// the audio while this loads.
@available(iOS 26.0, macOS 26.0, *)
private actor DictationModelStore {
    static let shared = DictationModelStore()

    /// One loaded speech model, used for one recording.
    final class Loaded: @unchecked Sendable {
        let transcriber: Speech.SpeechTranscriber
        let analyzer: SpeechAnalyzer
        let format: AVAudioFormat

        init(transcriber: Speech.SpeechTranscriber, analyzer: SpeechAnalyzer, format: AVAudioFormat) {
            self.transcriber = transcriber
            self.analyzer = analyzer
            self.format = format
        }
    }

    private var locale: Locale?
    private var format: AVAudioFormat?
    /// One shared install: every load joins it instead of racing duplicate
    /// AssetInventory requests and downloads. Reset on failure so a later
    /// attempt retries.
    private var installTask: Task<Void, Error>?
    /// The next press's model, loading or loaded.
    private var warm: Task<Loaded, Error>?

    /// Loads the next press's model, or joins the load under way. Never
    /// touches the audio session.
    func prepare() async {
        _ = try? await warmModel(locale: Locale.current).value
    }

    /// Takes the warm model, or waits for it to load.
    func take(locale requested: Locale) async throws -> Loaded {
        let task = warmModel(locale: requested)
        do {
            let model = try await task.value
            if warm == task { warm = nil }
            return model
        } catch {
            // A failed load must not be handed to the next press.
            if warm == task { warm = nil }
            throw error
        }
    }

    /// Starts loading the next press's model. Called when a recording ends.
    func prewarm() {
        _ = warmModel(locale: Locale.current)
    }

    private func warmModel(locale requested: Locale) -> Task<Loaded, Error> {
        if let warm { return warm }
        let task = Task { try await self.load(locale: requested) }
        warm = task
        // A failed load is forgotten, so the next attempt retries.
        Task { [weak self] in
            if case .failure = await task.result {
                await self?.forget(task)
            }
        }
        return task
    }

    private func forget(_ task: Task<Loaded, Error>) {
        if warm == task { warm = nil }
    }

    private func load(locale requested: Locale) async throws -> Loaded {
        let resolved = try await resolvedLocale(requested)
        let transcriber = Speech.SpeechTranscriber(
            locale: resolved,
            transcriptionOptions: [],
            // fastResults trades a little accuracy in the volatile tail for
            // much earlier feedback; finals correct it.
            reportingOptions: [.volatileResults, .fastResults],
            attributeOptions: []
        )
        try await installIfNeeded(for: transcriber, locale: resolved)
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        let format = try await analyzerFormat(for: transcriber)
        // Loads the model now rather than when the audio arrives.
        try await analyzer.prepareToAnalyze(in: format)
        return Loaded(transcriber: transcriber, analyzer: analyzer, format: format)
    }

    private func resolvedLocale(_ requested: Locale) async throws -> Locale {
        if let locale { return locale }
        let supported = await Speech.SpeechTranscriber.supportedLocales
        if let exact = supported.first(where: {
            $0.identifier(.bcp47) == requested.identifier(.bcp47)
        }) {
            locale = exact
            return exact
        }
        if let sameLanguage = supported.first(where: {
            $0.language.languageCode == requested.language.languageCode
        }) {
            locale = sameLanguage
            return sameLanguage
        }
        guard let english = supported.first(where: { $0.identifier(.bcp47) == "en-US" }) else {
            throw DictationError.localeUnsupported
        }
        locale = english
        return english
    }

    private func analyzerFormat(for transcriber: Speech.SpeechTranscriber) async throws -> AVAudioFormat {
        if let format { return format }
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else {
            throw DictationError.unavailable
        }
        self.format = format
        return format
    }

    private func installIfNeeded(for transcriber: Speech.SpeechTranscriber, locale: Locale) async throws {
        let task = installTask ?? Task {
            try await Self.makeRoomForLocale(of: transcriber)
            _ = try? await AssetInventory.reserve(locale: locale)
            if let installation = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
                try await installation.downloadAndInstall()
            }
        }
        installTask = task
        do {
            try await task.value
        } catch {
            if installTask == task { installTask = nil }
            throw error
        }
    }

    /// An app may reserve only `AssetInventory.maximumReservedLocales`
    /// speech locales. Installing one more fails with "Too many locales,
    /// maximum 5", so when the reservations are full, release the ones the
    /// transcriber doesn't need before asking for its assets.
    private static func makeRoomForLocale(of transcriber: Speech.SpeechTranscriber) async throws {
        let needed = Set(transcriber.selectedLocales.map { $0.identifier(.bcp47) })
        let reserved = await AssetInventory.reservedLocales
        guard reserved.count >= AssetInventory.maximumReservedLocales else { return }
        for locale in reserved where !needed.contains(locale.identifier(.bcp47)) {
            _ = await AssetInventory.release(reservedLocale: locale)
        }
    }
}

// MARK: - SFSpeechRecognizer (older systems)

@MainActor
private final class LegacyDictationSession: DictationSession {
    private let onPartial: (String) -> Void
    private let onLevel: (Double) -> Void
    private let onFailure: (String) -> Void

    private let engine = AVAudioEngine()
    private let recognizer = SFSpeechRecognizer(locale: Locale.current)
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var transcript = ""
    private var recognitionFinished = false
    private var lastLevelReport = Date.distantPast

    init(
        onPartial: @escaping (String) -> Void,
        onLevel: @escaping (Double) -> Void,
        onFailure: @escaping (String) -> Void
    ) {
        self.onPartial = onPartial
        self.onLevel = onLevel
        self.onFailure = onFailure
    }

    func start() async throws {
        guard await Self.requestPermissions() else { throw DictationError.permission }
        guard let recognizer, recognizer.isAvailable else { throw DictationError.unavailable }

        #if os(iOS)
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.record, mode: .measurement, options: [.duckOthers])
        try session.setActive(true, options: .notifyOthersOnDeactivation)
        #endif

        transcript = ""
        recognitionFinished = false
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        #if targetEnvironment(simulator)
        request.requiresOnDeviceRecognition = false
        #else
        if recognizer.supportsOnDeviceRecognition {
            request.requiresOnDeviceRecognition = true
        }
        #endif
        self.request = request

        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        input.removeTap(onBus: 0)
        nonisolated(unsafe) let audioRequest = request
        input.installTap(onBus: 0, bufferSize: 1_024, format: format) { @Sendable [weak self] buffer, _ in
            audioRequest.append(buffer)
            DictationLevels.shared.update(buffer)
            let level = Double(DictationLevels.level(of: buffer))
            Task { @MainActor in self?.reportLevel(level) }
        }
        engine.prepare()
        try engine.start()

        task = recognizer.recognitionTask(with: request) { [weak self] result, error in
            Task { @MainActor in
                guard let self else { return }
                if let result {
                    self.transcript = result.bestTranscription.formattedString
                    self.onPartial(self.transcript)
                    if result.isFinal {
                        self.recognitionFinished = true
                    }
                }
                if error != nil {
                    self.recognitionFinished = true
                }
                if let error, self.transcript.isEmpty {
                    #if targetEnvironment(simulator)
                    self.onFailure(
                        "Dictation isn't available in the iOS Simulator. Test on a device."
                    )
                    #else
                    self.onFailure(
                        "Speech recognition failed: \(error.localizedDescription)"
                    )
                    #endif
                }
            }
        }
    }

    func stop() async throws -> String {
        if engine.isRunning {
            engine.stop()
            engine.inputNode.removeTap(onBus: 0)
        }
        request?.endAudio()
        // Give the recognizer a brief moment to deliver its final transcript
        // so release-to-send never drops the last words.
        let deadline = Date().addingTimeInterval(0.8)
        while !recognitionFinished, Date() < deadline {
            try? await Task.sleep(for: .milliseconds(25))
        }
        task?.cancel()
        request = nil
        task = nil
        deactivate()
        DictationLevels.shared.set(0)
        guard !transcript.isEmpty else { throw DictationError.empty }
        return transcript
    }

    func cancel() async {
        if engine.isRunning {
            engine.stop()
            engine.inputNode.removeTap(onBus: 0)
        }
        request?.endAudio()
        task?.cancel()
        request = nil
        task = nil
        transcript = ""
        recognitionFinished = true
        deactivate()
        DictationLevels.shared.set(0)
    }

    private func reportLevel(_ value: Double) {
        let now = Date()
        guard now.timeIntervalSince(lastLevelReport) > 0.08 else { return }
        lastLevelReport = now
        onLevel(value)
    }

    private func deactivate() {
        #if os(iOS)
        try? AVAudioSession.sharedInstance().setActive(
            false,
            options: .notifyOthersOnDeactivation
        )
        #endif
    }

    nonisolated static func requestPermissions() async -> Bool {
        guard await SpeechPermissions.requestSpeech() else { return false }
        return await SpeechPermissions.requestMicrophone()
    }
}

// MARK: - Simulator replay

#if targetEnvironment(simulator)
@MainActor
private final class ReplayDictationSession: DictationSession {
    private let onPartial: (String) -> Void
    private let onLevel: (Double) -> Void
    private var task: Task<Void, Never>?
    private var spoken = ""

    init(
        onPartial: @escaping (String) -> Void,
        onLevel: @escaping (Double) -> Void,
        onFailure: @escaping (String) -> Void
    ) {
        self.onPartial = onPartial
        self.onLevel = onLevel
        _ = onFailure
    }

    func start() async throws {
        task = Task { @MainActor [weak self] in
            var tick = 0
            for word in Self.progressWords {
                try? await Task.sleep(for: .milliseconds(150))
                guard let self, !Task.isCancelled else { return }
                self.spoken += (self.spoken.isEmpty ? "" : " ") + word
                tick += 1
                self.onPartial(self.spoken)
                let level = 0.3 + 0.5 * abs(sin(Double(tick) * 0.6))
                DictationLevels.shared.set(Float(level))
                self.onLevel(level)
            }
            DictationLevels.shared.set(0)
            self?.onLevel(0)
        }
    }

    private static let progressWords = [
        "Let's", "ship", "the", "native", "dictation", "bar", "with", "live",
        "words", "and", "a", "polished", "transcript"
    ]

    func stop() async throws -> String {
        task?.cancel()
        task = nil
        DictationLevels.shared.set(0)
        guard !spoken.isEmpty else { throw DictationError.empty }
        return spoken
    }

    func cancel() async {
        task?.cancel()
        task = nil
        DictationLevels.shared.set(0)
        spoken = ""
    }
}
#endif
