import Foundation
@testable import NuiCore
import XCTest

/// Opt-in live validation against a real Open WebUI server. Runs only when
/// NUI_LIVE_BASE_URL / NUI_LIVE_EMAIL / NUI_LIVE_PASSWORD are set.
final class LiveOpenWebUITests: XCTestCase {
    private func environment() throws -> (base: String, email: String, password: String) {
        let env = ProcessInfo.processInfo.environment
        guard let base = env["NUI_LIVE_BASE_URL"], !base.isEmpty,
              let email = env["NUI_LIVE_EMAIL"], !email.isEmpty,
              let password = env["NUI_LIVE_PASSWORD"], !password.isEmpty
        else {
            throw XCTSkip("Live Open WebUI credentials are not configured.")
        }
        return (base, email, password)
    }

    func testLiveOpenWebUISmoke() async throws {
        let config = try environment()
        let signIn = try await OpenWebUIClient.signIn(
            baseURL: config.base,
            email: config.email,
            password: config.password
        )
        let client = try OpenWebUIClient(baseURL: config.base, token: signIn.token)
        let user = try await client.validateSession()
        print("LIVE signin ok role=\(user.role) name=\(user.name)")

        let models = try await client.listModels()
        print("LIVE models=\(models.count) ids=\(models.map(\.id).joined(separator: ","))")

        let marker = "nui-live-\(UUID().uuidString.prefix(8))"
        let note = try await client.createNote(title: marker, markdown: "live note")
        let updated = try await client.updateNote(
            id: note.id,
            title: marker,
            markdown: "live note updated"
        )
        XCTAssertTrue(updated.title.contains(marker))
        _ = try await client.toggleNotePin(id: note.id)
        try await client.deleteNote(id: note.id)
        print("LIVE notes CRUD ok")

        let folder = try await client.createFolder(name: "\(marker) folder")
        _ = try await client.renameFolder(id: folder.id, name: "\(marker) renamed")
        try await client.deleteFolder(id: folder.id)
        print("LIVE folders CRUD ok")

        let audioClient = try client.makeServerAudioClient()
        let voices = try await audioClient.listVoices()
        XCTAssertFalse(voices.isEmpty)
        let audio = try await audioClient.synthesize(
            input: "Hello from Nui live test",
            voice: voices.first?.id
        )
        XCTAssertFalse(audio.data.isEmpty)
        print("LIVE speech ok voices=\(voices.count) bytes=\(audio.data.count) mime=\(audio.mimeType)")

        let chat = try await client.saveChat(
            conversationID: nil,
            title: marker,
            model: "smoke",
            messages: [
                ChatMessage(
                    id: UUID().uuidString.lowercased(),
                    role: "user",
                    content: "Smoke",
                    parentID: nil,
                    timestamp: Int64(Date().timeIntervalSince1970),
                    model: nil,
                    done: true,
                    raw: [:]
                ),
            ],
            rawChat: nil
        )
        let loaded = try await client.loadChat(id: chat)
        XCTAssertEqual(loaded.title, marker)
        try await client.deleteConversation(id: chat)
        print("LIVE chat save/load/delete ok id=\(chat)")

        do {
            _ = try await client.listAutomations()
            print("LIVE automations list ok")
        } catch let error as NuiError {
            if case .remote(_, let code) = error {
                print("LIVE automations status=\(code ?? -1) (expected 403 for non-admin)")
            } else {
                print("LIVE automations error=\(error.userMessage)")
            }
        }

        let socket = try await client.makeSocketClient()
        try await socket.connect()
        let socketSession = await socket.sessionID
        XCTAssertFalse(socketSession?.isEmpty ?? true)
        await socket.close()
        print("LIVE Socket.IO handshake ok")

        if models.isEmpty {
            print("LIVE chat streaming skipped: no models are assigned to this account")
        } else {
            var text = ""
            for try await event in client.streamChat(
                model: models[0].id,
                messages: [
                    ChatMessage(
                        id: UUID().uuidString.lowercased(),
                        role: "user",
                        content: "Reply with the single word pong.",
                        parentID: nil,
                        timestamp: Int64(Date().timeIntervalSince1970),
                        model: models[0].id,
                        done: true,
                        raw: [:]
                    ),
                ]
            ) {
                if case .text(let delta) = event { text += delta }
                if text.count > 200 { break }
            }
            print("LIVE SSE ok chars=\(text.count)")
        }
    }
}
