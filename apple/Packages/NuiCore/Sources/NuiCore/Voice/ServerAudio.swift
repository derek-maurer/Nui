import Foundation

public struct ServerVoice: Sendable, Equatable, Identifiable, Hashable {
    public var id: String
    public var name: String

    public init(id: String, name: String) {
        self.id = id
        self.name = name
    }
}

public struct ServerSpeechAudio: Sendable, Equatable {
    public var data: Data
    public var mimeType: String

    public init(data: Data, mimeType: String) {
        self.data = data
        self.mimeType = mimeType
    }
}

/// Open WebUI server speech endpoints: voice catalog, TTS, and STT.
public struct ServerAudioClient: Sendable {
    public static let requestTimeout: TimeInterval = 30

    let baseURL: String
    let token: String?
    let customHeaders: [String: String]
    let session: URLSession

    public init(
        baseURL: String,
        token: String?,
        customHeaders: [String: String] = [:],
        session: URLSession? = nil
    ) throws {
        self.baseURL = try ConnectionValidator.normalizedBaseURL(baseURL)
        self.token = token
        try ConnectionValidator.validateHeaders(customHeaders)
        self.customHeaders = customHeaders
        if let session {
            self.session = session
        } else {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.timeoutIntervalForRequest = Self.requestTimeout
            configuration.timeoutIntervalForResource = Self.requestTimeout
            configuration.httpCookieStorage = nil
            configuration.httpCookieAcceptPolicy = .never
            configuration.urlCache = nil
            configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
            self.session = URLSession(
                configuration: configuration,
                delegate: OpenWebUINoRedirectDelegate(),
                delegateQueue: nil
            )
        }
    }

    public func listVoices() async throws -> [ServerVoice] {
        let response = try await perform(
            try makeRequest(path: "/api/v1/audio/voices", method: "GET", body: nil, contentType: nil)
        )
        guard let root = try? JSONDecoder.nui.decode(JSONValue.self, from: response.data) else {
            throw NuiError.decoding("The server returned an invalid voice catalog.")
        }
        let rows = root.arrayValue ?? root["voices"]?.arrayValue ?? []
        let voices = rows.compactMap(Self.decodeVoice)
        return voices
    }

    public func synthesize(
        input: String,
        voice: String? = nil,
        speed: Double? = nil
    ) async throws -> ServerSpeechAudio {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw NuiError.invalidConfiguration("There is no text to read aloud.")
        }
        do {
            return try await requestSpeech(input: trimmed, voice: voice, speed: speed)
        } catch let error as NuiError {
            guard case .remote(_, let code) = error,
                  code == 400 || code == 422,
                  let speed,
                  abs(speed - 1.0) > 0.0001
            else {
                throw error
            }
            // Rate is unsupported: retry once with neutral speed and no scaling.
            return try await requestSpeech(input: trimmed, voice: voice, speed: nil)
        }
    }

    public func transcribe(
        audio: Data,
        filename: String = "utterance.wav",
        mimeType: String = "audio/wav",
        language: String? = nil
    ) async throws -> String {
        guard !audio.isEmpty else {
            throw NuiError.invalidConfiguration("There is no audio to transcribe.")
        }
        let boundary = "NuiBoundary-\(UUID().uuidString)"
        var body = Data()
        body.append(Data("--\(boundary)\r\n".utf8))
        let safeName = filename.replacingOccurrences(of: "\"", with: "")
        body.append(
            Data(
                "Content-Disposition: form-data; name=\"file\"; filename=\"\(safeName)\"\r\n".utf8
            )
        )
        body.append(Data("Content-Type: \(mimeType)\r\n\r\n".utf8))
        body.append(audio)
        if let language, !language.isEmpty {
            body.append(Data("\r\n--\(boundary)\r\n".utf8))
            body.append(
                Data("Content-Disposition: form-data; name=\"language\"\r\n\r\n".utf8)
            )
            body.append(Data(language.utf8))
        }
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))

        let response = try await perform(
            try makeRequest(
                path: "/api/v1/audio/transcriptions",
                method: "POST",
                body: body,
                contentType: "multipart/form-data; boundary=\(boundary)"
            )
        )
        guard let root = try? JSONDecoder.nui.decode(JSONValue.self, from: response.data),
              let text = root["text"]?.stringValue
        else {
            throw NuiError.decoding("The transcription response did not include text.")
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func requestSpeech(
        input: String,
        voice: String?,
        speed: Double?
    ) async throws -> ServerSpeechAudio {
        var payload: [String: Any] = ["input": input]
        if let voice, !voice.isEmpty { payload["voice"] = voice }
        if let speed, abs(speed - 1.0) > 0.0001 { payload["speed"] = speed }
        let body = try JSONSerialization.data(withJSONObject: payload)
        let response = try await perform(
            try makeRequest(
                path: "/api/v1/audio/speech",
                method: "POST",
                body: body,
                contentType: "application/json",
                accept: "audio/*, application/json"
            )
        )
        let mime = response.response.value(forHTTPHeaderField: "Content-Type")
            ?? "audio/mpeg"
        if mime.lowercased().hasPrefix("audio/") {
            return ServerSpeechAudio(data: response.data, mimeType: mime)
        }
        guard let root = try? JSONDecoder.nui.decode(JSONValue.self, from: response.data) else {
            throw NuiError.decoding("The server returned invalid speech audio.")
        }
        let encoded = root["audio"]?.stringValue
            ?? root["audio_base64"]?.stringValue
            ?? root["data"]?.stringValue
        guard let encoded, !encoded.isEmpty else {
            throw NuiError.decoding("The server did not return speech audio.")
        }
        let payloadMime = root["mime_type"]?.stringValue
            ?? root["type"]?.stringValue
            ?? mime
        guard let data = Self.decodeAudio(encoded) else {
            throw NuiError.decoding("The server returned invalid speech audio.")
        }
        return ServerSpeechAudio(data: data, mimeType: payloadMime)
    }

    private static func decodeVoice(_ element: JSONValue) -> ServerVoice? {
        if let value = element.stringValue {
            let trimmed = value.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { return nil }
            return ServerVoice(id: trimmed, name: trimmed)
        }
        guard let object = element.objectValue else { return nil }
        let id = object["id"]?.stringValue
            ?? object["voice"]?.stringValue
            ?? object["value"]?.stringValue
        guard let id, !id.isEmpty else { return nil }
        let name = object["name"]?.stringValue
            ?? object["label"]?.stringValue
            ?? id
        return ServerVoice(id: id, name: name)
    }

    private static func decodeAudio(_ value: String) -> Data? {
        if let comma = value.firstIndex(of: ","),
           value[..<comma].lowercased().contains("base64") {
            return Data(base64Encoded: String(value[value.index(after: comma)...]))
        }
        return Data(base64Encoded: value)
    }

    private func makeRequest(
        path: String,
        method: String,
        body: Data?,
        contentType: String?,
        accept: String = "application/json"
    ) throws -> URLRequest {
        guard let url = URL(string: baseURL + path) else {
            throw NuiError.invalidConfiguration("The audio request URL is invalid.")
        }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = Self.requestTimeout
        request.setValue(accept, forHTTPHeaderField: "Accept")
        if let contentType {
            request.setValue(contentType, forHTTPHeaderField: "Content-Type")
        }
        for (name, value) in customHeaders {
            request.setValue(value, forHTTPHeaderField: name)
        }
        if let token, !token.isEmpty {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        request.httpBody = body
        return request
    }

    private func perform(
        _ request: URLRequest
    ) async throws -> (data: Data, response: HTTPURLResponse) {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch let error as URLError {
            if error.code == .cancelled { throw NuiError.cancelled }
            if error.code == .timedOut {
                throw NuiError.timeout("The server did not respond in time.")
            }
            throw NuiError.network("The server could not be reached.")
        } catch {
            throw NuiError.network("The server could not be reached.")
        }
        guard let http = response as? HTTPURLResponse else {
            throw NuiError.decoding("The server returned a non-HTTP response.")
        }
        guard (200..<300).contains(http.statusCode) else {
            let detail = (try? JSONDecoder.nui.decode(JSONValue.self, from: data))?["detail"]?.stringValue
            if http.statusCode == 401 || http.statusCode == 403 {
                throw NuiError.unauthenticated(detail ?? "The server rejected this account.")
            }
            throw NuiError.remote(
                detail ?? "The server returned HTTP \(http.statusCode).",
                code: http.statusCode
            )
        }
        return (data, http)
    }
}
