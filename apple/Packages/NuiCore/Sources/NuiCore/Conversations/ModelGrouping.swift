import Foundation

/// One section of the model picker: favorites, or the models served by one
/// inference provider.
public struct ModelSourceGroup: Identifiable, Equatable, Sendable {
    public let id: String
    public let title: String
    public let models: [ChatModel]

    public init(id: String, title: String, models: [ChatModel]) {
        self.id = id
        self.title = title
        self.models = models
    }

    public var isFavorites: Bool { id == "favorites" }
}

/// Groups models the same way the React Native picker does: by the source that
/// serves them (Open WebUI prefixes ids with the connection name), with the
/// pinned models repeated in a Favorites section and sorted first inside each
/// provider.
public enum ModelGrouping {
    private static let sourceNames: [String: String] = [
        "ollama": "Ollama",
        "opencode": "OpenCode",
        "openai": "OpenAI",
        "openrouter": "OpenRouter",
        "anthropic": "Anthropic",
        "groq": "Groq",
        "zen": "Zen",
        "google": "Google",
        "mistral": "Mistral",
        "hermes": "Hermes"
    ]

    /// Resolves a model's provider. Open WebUI ids look like
    /// `connection.model`; a dotted version (`gpt-4.1`) is not a source.
    public static func source(for model: ChatModel) -> (key: String, title: String) {
        let owner = model.ownedBy.trimmingCharacters(in: .whitespacesAndNewlines)
        let lowerOwner = owner.lowercased()

        if lowerOwner == "ollama" {
            return ("source:ollama", "Ollama")
        }

        if let dot = model.id.firstIndex(of: ".") {
            let prefix = String(model.id[..<dot])
            let rest = model.id[model.id.index(after: dot)...]
            if let first = prefix.first, first.isLetter,
               let next = rest.first, next.isLetter {
                let key = prefix.lowercased()
                return ("source:\(key)", displayName(for: key))
            }
        }

        if !owner.isEmpty, lowerOwner != "openai" {
            return ("source:\(lowerOwner)", displayName(for: owner))
        }
        return ("server", "Server models")
    }

    public static func displayName(for source: String) -> String {
        let key = source.lowercased()
        if let known = sourceNames[key] { return known }
        return source
            .replacingOccurrences(of: "_", with: " ")
            .replacingOccurrences(of: "-", with: " ")
            .capitalized
    }

    public static func matches(_ model: ChatModel, query: String) -> Bool {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !needle.isEmpty else { return true }
        let source = source(for: model)
        return [model.name, model.id, model.ownedBy, source.title]
            .contains { $0.lowercased().contains(needle) }
    }

    /// Builds the picker sections: Favorites first (when any pinned model is in
    /// the filtered set), then one section per provider, sorted by title.
    public static func sections(
        models: [ChatModel],
        query: String,
        pinnedIDs: [String]
    ) -> [ModelSourceGroup] {
        let filtered = models.filter { matches($0, query: query) }

        var sections: [ModelSourceGroup] = []
        let favorites = pinnedIDs.compactMap { id in
            filtered.first { $0.id == id }
        }
        if !favorites.isEmpty {
            sections.append(
                ModelSourceGroup(id: "favorites", title: "Favorites", models: favorites)
            )
        }

        var groups: [String: (title: String, models: [ChatModel])] = [:]
        for model in filtered {
            let source = source(for: model)
            groups[source.key, default: (source.title, [])].models.append(model)
        }

        let pinOrder = Dictionary(
            uniqueKeysWithValues: pinnedIDs.enumerated().map { ($1, $0) }
        )
        let orderedKeys = groups.keys.sorted {
            (groups[$0]?.title ?? "").localizedStandardCompare(groups[$1]?.title ?? "")
                == .orderedAscending
        }
        for key in orderedKeys {
            guard let group = groups[key] else { continue }
            let sorted = group.models.sorted { lhs, rhs in
                let left = pinOrder[lhs.id] ?? Int.max
                let right = pinOrder[rhs.id] ?? Int.max
                if left != right { return left < right }
                return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
            }
            sections.append(ModelSourceGroup(id: key, title: group.title, models: sorted))
        }
        return sections
    }
}
