import NuiCore
import XCTest

final class BackendCapabilitiesTests: XCTestCase {
    func testOpenWebUIRemainsTheOnlyServerFeatureSurface() {
        let capabilities = BackendKind.openWebUI.capabilities
        XCTAssertTrue(capabilities.signIn)
        XCTAssertTrue(capabilities.serverConversations)
        XCTAssertTrue(capabilities.folders)
        XCTAssertTrue(capabilities.notes)
        XCTAssertTrue(capabilities.automations)
        XCTAssertTrue(capabilities.attachments)
        XCTAssertTrue(capabilities.realtimeVoice)
        XCTAssertTrue(capabilities.toolApprovals)
    }

    func testDirectProvidersExposeOnlyChatAndDiscovery() {
        for kind in [BackendKind.openAI, .openRouter, .ollama] {
            let capabilities = kind.capabilities
            XCTAssertFalse(capabilities.signIn, kind.rawValue)
            XCTAssertTrue(capabilities.modelDiscovery, kind.rawValue)
            XCTAssertTrue(capabilities.chatStreaming, kind.rawValue)
            XCTAssertFalse(capabilities.serverConversations, kind.rawValue)
            XCTAssertFalse(capabilities.folders, kind.rawValue)
            XCTAssertFalse(capabilities.notes, kind.rawValue)
            XCTAssertFalse(capabilities.automations, kind.rawValue)
            XCTAssertFalse(capabilities.attachments, kind.rawValue)
            XCTAssertFalse(capabilities.toolApprovals, kind.rawValue)
            XCTAssertTrue(kind.isDirectProvider, kind.rawValue)
            XCTAssertTrue(kind.isImplemented, kind.rawValue)
        }
    }

    func testUnimplementedBackendsAreFlagged() {
        XCTAssertTrue(BackendKind.hermes.isImplemented)
        XCTAssertTrue(BackendKind.hermes.isDirectProvider)
        XCTAssertTrue(BackendKind.hermesDesktop.isImplemented)
        XCTAssertTrue(BackendKind.hermesDesktop.isDirectProvider)
    }

    func testFactoryReturnsMatchingDirectClient() throws {
        let openAI = ConnectionProfile(
            name: "OpenAI",
            kind: .openAI,
            baseURL: "https://api.openai.test/v1"
        )
        let openRouter = ConnectionProfile(
            name: "OpenRouter",
            kind: .openRouter,
            baseURL: "https://openrouter.test/api/v1"
        )
        let ollama = ConnectionProfile(
            name: "Ollama",
            kind: .ollama,
            baseURL: "http://127.0.0.1:11434"
        )
        let hermes = ConnectionProfile(
            name: "Hermes",
            kind: .hermes,
            baseURL: "https://hermes.test"
        )
        let webUI = ConnectionProfile(
            name: "WebUI",
            kind: .openWebUI,
            baseURL: "https://webui.test"
        )
        let gateway = ConnectionProfile(
            name: "Gateway",
            kind: .hermesDesktop,
            baseURL: "https://gateway.test"
        )

        XCTAssertTrue(try DirectClientFactory.make(profile: openAI, token: "k") is OpenAICompatibleClient)
        XCTAssertTrue(try DirectClientFactory.make(profile: openRouter, token: "k") is OpenAICompatibleClient)
        XCTAssertTrue(try DirectClientFactory.make(profile: ollama, token: nil) is OllamaClient)
        XCTAssertTrue(try DirectClientFactory.make(profile: hermes, token: "k") is HermesDirectChatAdapter)
        XCTAssertTrue(
            try DirectClientFactory.make(profile: gateway, token: "k")
                is HermesGatewayDirectChatAdapter
        )
        XCTAssertNil(try DirectClientFactory.make(profile: webUI, token: "k"))
    }
}
