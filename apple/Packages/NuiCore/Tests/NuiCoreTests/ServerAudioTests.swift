import Foundation
@testable import NuiCore
import XCTest

final class ServerAudioTests: XCTestCase {
    override func tearDown() {
        AudioMockURLProtocol.handler = nil
        super.tearDown()
    }

    func testVoicesAcceptArrayAndObjectForms() async throws {
        AudioMockURLProtocol.handler = { request in
            XCTAssertEqual(request.url?.path, "/api/v1/audio/voices")
            XCTAssertEqual(request.httpMethod, "GET")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer token-1")
            XCTAssertEqual(request.timeoutInterval, 30, accuracy: 0.001)
            return (
                serverAudioResponse(request, status: 200),
                Data(
                    """
                    {"voices":[
                      "alloy",
                      {"id":"verse","name":"Verse"},
                      {"voice":"nova","label":"Nova"}
                    ]}
                    """.utf8
                )
            )
        }
        let client = try ServerAudioClient(
            baseURL: "https://example.test",
            token: "token-1",
            session: serverAudioSession()
        )
        let voices = try await client.listVoices()
        XCTAssertEqual(
            voices,
            [
                ServerVoice(id: "alloy", name: "alloy"),
                ServerVoice(id: "verse", name: "Verse"),
                ServerVoice(id: "nova", name: "Nova"),
            ]
        )
    }

    func testSpeechSendsVoiceAndSpeedAndAcceptsRawAudio() async throws {
        AudioMockURLProtocol.handler = { request in
            XCTAssertEqual(request.url?.path, "/api/v1/audio/speech")
            XCTAssertEqual(request.httpMethod, "POST")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer token-1")
            XCTAssertEqual(request.timeoutInterval, 30, accuracy: 0.001)
            XCTAssertTrue(
                request.value(forHTTPHeaderField: "Accept")?.contains("audio/") == true
            )
            let body = try XCTUnwrap(serverAudioRequestBody(request))
            let json = try XCTUnwrap(
                JSONSerialization.jsonObject(with: body) as? [String: Any]
            )
            XCTAssertEqual(json["input"] as? String, "Hello there")
            XCTAssertEqual(json["voice"] as? String, "verse")
            XCTAssertEqual(json["speed"] as? Double, 1.4)
            var http = serverAudioResponse(request, status: 200)
            http = HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: "HTTP/1.1",
                headerFields: ["Content-Type": "audio/wav"]
            )!
            return (http, Data([0x52, 0x49, 0x46, 0x46]))
        }
        let client = try ServerAudioClient(
            baseURL: "https://example.test",
            token: "token-1",
            session: serverAudioSession()
        )
        let audio = try await client.synthesize(
            input: "  Hello there  ",
            voice: "verse",
            speed: 1.4
        )
        XCTAssertEqual(audio.mimeType, "audio/wav")
        XCTAssertEqual(audio.data, Data([0x52, 0x49, 0x46, 0x46]))
    }

    func testSpeechAcceptsJSONBase64AndDataURLMime() async throws {
        AudioMockURLProtocol.handler = { request in
            (
                serverAudioResponse(request, status: 200),
                Data(
                    """
                    {"audio":"data:audio/ogg;base64,AAAA","mime_type":"audio/ogg"}
                    """.utf8
                )
            )
        }
        let client = try ServerAudioClient(
            baseURL: "https://example.test",
            token: "token-1",
            session: serverAudioSession()
        )
        let audio = try await client.synthesize(input: "Hello")
        XCTAssertEqual(audio.data, Data([0, 0, 0]))
        XCTAssertEqual(audio.mimeType, "audio/ogg")
    }

    func testSpeechRetriesOnceWithoutSpeedOn422() async throws {
        let attempts = AttemptBox()
        AudioMockURLProtocol.handler = { request in
            attempts.append(try XCTUnwrap(serverAudioRequestBody(request)))
            if attempts.count == 1 {
                return (
                    serverAudioResponse(request, status: 422),
                    Data("{\"detail\":\"speed unsupported\"}".utf8)
                )
            }
            return (
                HTTPURLResponse(
                    url: request.url!,
                    statusCode: 200,
                    httpVersion: "HTTP/1.1",
                    headerFields: ["Content-Type": "audio/mpeg"]
                )!,
                Data([1, 2, 3])
            )
        }
        let client = try ServerAudioClient(
            baseURL: "https://example.test",
            token: "token-1",
            session: serverAudioSession()
        )
        let audio = try await client.synthesize(input: "Hello", speed: 1.5)
        XCTAssertEqual(audio.data, Data([1, 2, 3]))
        XCTAssertEqual(attempts.count, 2)
        let first = try XCTUnwrap(
            JSONSerialization.jsonObject(with: attempts.values[0]) as? [String: Any]
        )
        let second = try XCTUnwrap(
            JSONSerialization.jsonObject(with: attempts.values[1]) as? [String: Any]
        )
        XCTAssertEqual(first["speed"] as? Double, 1.5)
        XCTAssertNil(second["speed"])
    }

    func testTranscribeMultipartWithLanguageAndTrimmedText() async throws {
        AudioMockURLProtocol.handler = { request in
            XCTAssertEqual(request.url?.path, "/api/v1/audio/transcriptions")
            XCTAssertEqual(request.httpMethod, "POST")
            XCTAssertEqual(request.timeoutInterval, 30, accuracy: 0.001)
            let type = try XCTUnwrap(request.value(forHTTPHeaderField: "Content-Type"))
            XCTAssertTrue(type.hasPrefix("multipart/form-data; boundary="))
            let body = try XCTUnwrap(serverAudioRequestBody(request))
            let text = String(decoding: body, as: UTF8.self)
            XCTAssertTrue(text.contains("name=\"file\"; filename=\"utterance.wav\""))
            XCTAssertTrue(text.contains("Content-Type: audio/wav"))
            XCTAssertTrue(text.contains("name=\"language\""))
            XCTAssertTrue(text.contains("en-US"))
            return (
                serverAudioResponse(request, status: 200),
                Data("{\"text\":\"  hello world  \"}".utf8)
            )
        }
        let client = try ServerAudioClient(
            baseURL: "https://example.test",
            token: "token-1",
            session: serverAudioSession()
        )
        let transcript = try await client.transcribe(
            audio: Data([0, 1, 2]),
            language: "en-US"
        )
        XCTAssertEqual(transcript, "hello world")
    }

    func testUnauthorizedMapsToAuthenticationError() async throws {
        AudioMockURLProtocol.handler = { request in
            (
                serverAudioResponse(request, status: 401),
                Data("{\"detail\":\"bad token\"}".utf8)
            )
        }
        let client = try ServerAudioClient(
            baseURL: "https://example.test",
            token: "token-1",
            session: serverAudioSession()
        )
        do {
            _ = try await client.listVoices()
            XCTFail("Expected an authentication error")
        } catch let error as NuiError {
            XCTAssertTrue(error.isAuthenticationRejection)
        }
    }

}

private func serverAudioRequestBody(_ request: URLRequest) -> Data? {
    if let body = request.httpBody { return body }
    guard let stream = request.httpBodyStream else { return nil }
    stream.open()
    defer { stream.close() }
    var data = Data()
    var buffer = [UInt8](repeating: 0, count: 4_096)
    while stream.hasBytesAvailable {
        let count = stream.read(&buffer, maxLength: buffer.count)
        if count <= 0 { break }
        data.append(buffer, count: count)
    }
    return data
}

private func serverAudioResponse(_ request: URLRequest, status: Int) -> HTTPURLResponse {
    HTTPURLResponse(
        url: request.url!,
        statusCode: status,
        httpVersion: "HTTP/1.1",
        headerFields: ["Content-Type": "application/json"]
    )!
}

private func serverAudioSession() -> URLSession {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [AudioMockURLProtocol.self]
    configuration.httpCookieStorage = nil
    configuration.urlCache = nil
    return URLSession(configuration: configuration)
}

private final class AttemptBox: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [Data] = []

    func append(_ data: Data) {
        lock.lock()
        defer { lock.unlock() }
        storage.append(data)
    }

    var count: Int {
        lock.lock()
        defer { lock.unlock() }
        return storage.count
    }

    var values: [Data] {
        lock.lock()
        defer { lock.unlock() }
        return storage
    }
}

private final class AudioMockURLProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var handler: (@Sendable (URLRequest) throws -> (HTTPURLResponse, Data))?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let handler = Self.handler else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        do {
            let (response, data) = try handler(request)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}
