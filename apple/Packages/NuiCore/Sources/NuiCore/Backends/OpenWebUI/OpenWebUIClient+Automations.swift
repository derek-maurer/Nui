import Foundation

public struct Channel: Codable, Identifiable, Sendable, Equatable {
    public var id: String
    public var name: String
    public var type: String?

    public init(id: String, name: String, type: String? = nil) {
        self.id = id
        self.name = name
        self.type = type
    }
}

public extension OpenWebUIClient {
    func listChannels() async throws -> [Channel] {
        let response = try await request(
            path: "/api/v1/channels/",
            method: "GET",
            bearerToken: token
        )
        return try JSONDecoder.nui.decode([Channel].self, from: response.data)
    }
}

public extension OpenWebUIClient {
    func listAutomations(
        query: String? = nil,
        status: String? = nil,
        folderID: String? = nil,
        page: Int? = nil
    ) async throws -> AutomationListResponse {
        var components: [String] = []
        if let query, !query.isEmpty {
            components.append("query=\(query.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? query)")
        }
        if let status, !status.isEmpty {
            components.append("status=\(status)")
        }
        if let folderID, !folderID.isEmpty {
            components.append("folder_id=\(folderID.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? folderID)")
        }
        if let page {
            components.append("page=\(page)")
        }
        let suffix = components.isEmpty ? "" : "?\(components.joined(separator: "&"))"
        let response = try await request(
            path: "/api/v1/automations/list\(suffix)",
            method: "GET",
            bearerToken: token
        )
        do {
            return try JSONDecoder.nui.decode(AutomationListResponse.self, from: response.data)
        } catch {
            throw NuiError.decoding("The automation list could not be read.")
        }
    }

    func automation(id: String) async throws -> Automation {
        let response = try await request(
            path: "/api/v1/automations/\(try encodedAutomationID(id))",
            method: "GET",
            bearerToken: token
        )
        return try JSONDecoder.nui.decode(Automation.self, from: response.data)
    }

    func createAutomation(
        name: String,
        prompt: String,
        modelID: String,
        rrule: String,
        folderID: String? = nil,
        target: AutomationTarget? = nil
    ) async throws -> Automation {
        let body = try JSONEncoder.nui.encode(
            automationForm(
                name: name,
                prompt: prompt,
                modelID: modelID,
                rrule: rrule,
                folderID: folderID,
                target: target,
                isActive: true
            )
        )
        let response = try await request(
            path: "/api/v1/automations/create",
            method: "POST",
            body: body,
            bearerToken: token
        )
        return try JSONDecoder.nui.decode(Automation.self, from: response.data)
    }

    func updateAutomation(
        id: String,
        name: String,
        prompt: String,
        modelID: String,
        rrule: String,
        folderID: String? = nil,
        target: AutomationTarget? = nil
    ) async throws -> Automation {
        let body = try JSONEncoder.nui.encode(
            automationForm(
                name: name,
                prompt: prompt,
                modelID: modelID,
                rrule: rrule,
                folderID: folderID,
                target: target,
                isActive: nil
            )
        )
        let response = try await request(
            path: "/api/v1/automations/\(try encodedAutomationID(id))/update",
            method: "POST",
            body: body,
            bearerToken: token
        )
        return try JSONDecoder.nui.decode(Automation.self, from: response.data)
    }

    func toggleAutomation(id: String) async throws -> Automation {
        let response = try await request(
            path: "/api/v1/automations/\(try encodedAutomationID(id))/toggle",
            method: "POST",
            body: Data("{}".utf8),
            bearerToken: token
        )
        return try JSONDecoder.nui.decode(Automation.self, from: response.data)
    }

    func runAutomation(id: String) async throws -> Automation {
        let response = try await request(
            path: "/api/v1/automations/\(try encodedAutomationID(id))/run",
            method: "POST",
            body: Data("{}".utf8),
            bearerToken: token
        )
        return try JSONDecoder.nui.decode(Automation.self, from: response.data)
    }

    func deleteAutomation(id: String) async throws {
        _ = try await request(
            path: "/api/v1/automations/\(try encodedAutomationID(id))/delete",
            method: "DELETE",
            bearerToken: token
        )
    }

    func automationRuns(id: String, skip: Int = 0, limit: Int = 50) async throws -> [AutomationRun] {
        let response = try await request(
            path: "/api/v1/automations/\(try encodedAutomationID(id))/runs?skip=\(skip)&limit=\(limit)",
            method: "GET",
            bearerToken: token
        )
        return try JSONDecoder.nui.decode([AutomationRun].self, from: response.data)
    }

    private func automationForm(
        name: String,
        prompt: String,
        modelID: String,
        rrule: String,
        folderID: String?,
        target: AutomationTarget? = nil,
        isActive: Bool?
    ) -> JSONValue {
        var data: JSONObject = [
            "prompt": .string(prompt),
            "model_id": .string(modelID),
            "rrule": .string(rrule),
        ]
        if let target {
            var targetObject: JSONObject = ["type": .string(target.type)]
            if let channelID = target.channelID {
                targetObject["channel_id"] = .string(channelID)
            }
            data["target"] = .object(targetObject)
        }
        var payload: JSONObject = [
            "name": .string(name),
            "folder_id": folderID.map(JSONValue.string) ?? .null,
            "data": .object(data),
        ]
        if let isActive {
            payload["is_active"] = .bool(isActive)
        }
        return .object(payload)
    }

    private func encodedAutomationID(_ id: String) throws -> String {
        guard !id.isEmpty,
              let encoded = id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
              !encoded.contains("/")
        else {
            throw NuiError.invalidConfiguration("The automation identifier is invalid.")
        }
        return encoded
    }
}
