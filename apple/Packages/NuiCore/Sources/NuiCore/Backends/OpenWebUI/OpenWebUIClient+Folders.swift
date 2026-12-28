import Foundation

public extension OpenWebUIClient {
    func listFolders() async throws -> [Folder] {
        let response = try await request(
            path: "/api/v1/folders/",
            method: "GET",
            bearerToken: token
        )
        do {
            return try JSONDecoder.nui.decode([Folder].self, from: response.data)
        } catch {
            throw NuiError.decoding("The folder list could not be read.")
        }
    }

    func folder(id: String) async throws -> Folder {
        let response = try await request(
            path: "/api/v1/folders/\(try encodedFolderID(id))",
            method: "GET",
            bearerToken: token
        )
        return try JSONDecoder.nui.decode(Folder.self, from: response.data)
    }

    func createFolder(name: String) async throws -> Folder {
        let body = try JSONEncoder.nui.encode(
            JSONValue.object(["name": .string(name)])
        )
        let response = try await request(
            path: "/api/v1/folders/",
            method: "POST",
            body: body,
            bearerToken: token
        )
        return try JSONDecoder.nui.decode(Folder.self, from: response.data)
    }

    func renameFolder(id: String, name: String) async throws -> Folder {
        let body = try JSONEncoder.nui.encode(
            JSONValue.object(["name": .string(name)])
        )
        let response = try await request(
            path: "/api/v1/folders/\(try encodedFolderID(id))/update",
            method: "POST",
            body: body,
            bearerToken: token
        )
        return try JSONDecoder.nui.decode(Folder.self, from: response.data)
    }

    func updateFolderData(id: String, data: FolderData) async throws -> Folder {
        let payload = JSONValue.object([
            "data": .object(data.jsonObject),
        ])
        let response = try await request(
            path: "/api/v1/folders/\(try encodedFolderID(id))/update",
            method: "POST",
            body: try JSONEncoder.nui.encode(payload),
            bearerToken: token
        )
        return try JSONDecoder.nui.decode(Folder.self, from: response.data)
    }

    func deleteFolder(id: String) async throws {
        _ = try await request(
            path: "/api/v1/folders/\(try encodedFolderID(id))",
            method: "DELETE",
            bearerToken: token
        )
    }

    func assignChat(id: String, folderID: String?) async throws {
        let payload: JSONValue = .object([
            "folder_id": folderID.map(JSONValue.string) ?? .null,
        ])
        _ = try await request(
            path: "/api/v1/chats/\(try encodedConversationID(id))/folder",
            method: "POST",
            body: try JSONEncoder.nui.encode(payload),
            bearerToken: token
        )
    }

    func conversationsInFolder(id: String) async throws -> [ConversationSummary] {
        let response = try await request(
            path: "/api/v1/chats/folder/\(try encodedFolderID(id))",
            method: "GET",
            bearerToken: token
        )
        guard let roots = try? JSONDecoder.nui.decode(JSONValue.self, from: response.data).arrayValue else {
            throw NuiError.decoding("The folder conversations could not be read.")
        }
        return roots.compactMap { value in
            guard let object = value.objectValue,
                  let conversationID = object["id"]?.stringValue
            else { return nil }
            let chat = object["chat"]?.objectValue
            let title = object["title"]?.stringValue
                ?? chat?["title"]?.stringValue
                ?? "New Chat"
            let models = chat?["models"]?.arrayValue?.compactMap(\.stringValue) ?? []
            return ConversationSummary(
                id: conversationID,
                title: title,
                createdAt: object["created_at"]?.intValue ?? 0,
                updatedAt: object["updated_at"]?.intValue ?? 0,
                model: models.first,
                folderID: object["folder_id"]?.stringValue ?? id,
                pinned: object["pinned"]?.boolValue ?? false,
                archived: object["archived"]?.boolValue ?? false,
                lastReadAt: object["last_read_at"]?.intValue,
                active: object["active"]?.boolValue ?? false
            )
        }
    }

    private func encodedFolderID(_ id: String) throws -> String {
        guard !id.isEmpty,
              let encoded = id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
              !encoded.contains("/")
        else {
            throw NuiError.invalidConfiguration("The folder identifier is invalid.")
        }
        return encoded
    }

    private func encodedConversationID(_ id: String) throws -> String {
        guard !id.isEmpty,
              let encoded = id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
              !encoded.contains("/")
        else {
            throw NuiError.invalidConfiguration("The conversation identifier is invalid.")
        }
        return encoded
    }
}

private extension FolderData {
    var jsonObject: JSONObject {
        var object = extra
        if let systemPrompt {
            object["system_prompt"] = .string(systemPrompt)
        }
        if let files {
            object["files"] = .array(files)
        }
        return object
    }
}
