import XCTest
@testable import NuiCore

final class ModelGroupingTests: XCTestCase {
    private func model(
        _ id: String,
        name: String? = nil,
        ownedBy: String = "openai"
    ) -> ChatModel {
        ChatModel(id: id, name: name ?? id, ownedBy: ownedBy)
    }

    func testSplitsOllamaAndOpenCodeIntoProviderSections() {
        let models = [
            model("ollama.deepseek-v4.1-flash:1017", ownedBy: "ollama"),
            model("ollama.glm-5.3-flash", ownedBy: "ollama"),
            model("opencode.qwen3-coder", ownedBy: "opencode"),
            model("opencode.kimi-k2", ownedBy: "opencode")
        ]

        let sections = ModelGrouping.sections(
            models: models,
            query: "",
            pinnedIDs: []
        )

        XCTAssertEqual(sections.map(\.title), ["Ollama", "OpenCode"])
        XCTAssertEqual(sections[0].models.map(\.id), [
            "ollama.deepseek-v4.1-flash:1017",
            "ollama.glm-5.3-flash"
        ])
        XCTAssertEqual(sections[1].models.map(\.id), [
            "opencode.kimi-k2",
            "opencode.qwen3-coder"
        ])
    }

    func testVersionDotsAreNotTreatedAsProviders() {
        XCTAssertEqual(ModelGrouping.source(for: model("gpt-4.1")).title, "Server models")
        XCTAssertEqual(ModelGrouping.source(for: model("qwen3.5")).title, "Server models")
    }

    func testFavoritesAreRepeatedAndSortedFirst() {
        let models = [
            model("ollama.a", name: "A", ownedBy: "ollama"),
            model("ollama.b", name: "B", ownedBy: "ollama"),
            model("opencode.c", name: "C", ownedBy: "opencode")
        ]

        let sections = ModelGrouping.sections(
            models: models,
            query: "",
            pinnedIDs: ["opencode.c", "ollama.b"]
        )

        XCTAssertEqual(sections.first?.title, "Favorites")
        XCTAssertEqual(sections.first?.models.map(\.id), ["opencode.c", "ollama.b"])
        XCTAssertEqual(sections[1].title, "Ollama")
        XCTAssertEqual(sections[1].models.map(\.id), ["ollama.b", "ollama.a"])
    }

    func testSearchMatchesProviderNames() {
        let models = [
            model("ollama.a", ownedBy: "ollama"),
            model("opencode.c", ownedBy: "opencode")
        ]
        let sections = ModelGrouping.sections(
            models: models,
            query: "open",
            pinnedIDs: []
        )
        XCTAssertEqual(sections.map(\.title), ["OpenCode"])
    }
}
