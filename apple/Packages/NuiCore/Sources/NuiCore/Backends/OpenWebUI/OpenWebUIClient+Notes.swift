import Foundation

public extension OpenWebUIClient {
    func listNotes() async throws -> [Note] {
        let response = try await request(
            path: "/api/v1/notes/",
            method: "GET",
            bearerToken: token
        )
        return try decodeNotes(response.data)
    }

    func listPinnedNotes() async throws -> [Note] {
        let response = try await request(
            path: "/api/v1/notes/pinned",
            method: "GET",
            bearerToken: token
        )
        return try decodeNotes(response.data)
    }

    func note(id: String) async throws -> Note {
        let response = try await request(
            path: "/api/v1/notes/\(try encodedNoteID(id))",
            method: "GET",
            bearerToken: token
        )
        return try JSONDecoder.nui.decode(Note.self, from: response.data)
    }

    func createNote(title: String = "Untitled", markdown: String = "") async throws -> Note {
        let body = try JSONEncoder.nui.encode(
            NoteWriteBody(title: title, data: .init(content: canonical(markdown)))
        )
        let response = try await request(
            path: "/api/v1/notes/create",
            method: "POST",
            body: body,
            bearerToken: token
        )
        return try JSONDecoder.nui.decode(Note.self, from: response.data)
    }

    func updateNote(id: String, title: String, markdown: String) async throws -> Note {
        let body = try JSONEncoder.nui.encode(
            NoteWriteBody(title: title, data: .init(content: canonical(markdown)))
        )
        let response = try await request(
            path: "/api/v1/notes/\(try encodedNoteID(id))/update",
            method: "POST",
            body: body,
            bearerToken: token
        )
        return try JSONDecoder.nui.decode(Note.self, from: response.data)
    }

    func deleteNote(id: String) async throws {
        _ = try await request(
            path: "/api/v1/notes/\(try encodedNoteID(id))/delete",
            method: "DELETE",
            bearerToken: token
        )
    }

    func toggleNotePin(id: String) async throws -> Note {
        let response = try await request(
            path: "/api/v1/notes/\(try encodedNoteID(id))/pin",
            method: "POST",
            body: Data("{}".utf8),
            bearerToken: token
        )
        return try JSONDecoder.nui.decode(Note.self, from: response.data)
    }

    private func decodeNotes(_ data: Data) throws -> [Note] {
        do {
            return try JSONDecoder.nui.decode([Note].self, from: data)
        } catch {
            throw NuiError.decoding("The note list could not be read.")
        }
    }

    private func canonical(_ markdown: String) -> NoteContent {
        NoteContent(json: .null, html: "", md: markdown)
    }

    private func encodedNoteID(_ id: String) throws -> String {
        guard !id.isEmpty,
              let encoded = id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
              !encoded.contains("/")
        else {
            throw NuiError.invalidConfiguration("The note identifier is invalid.")
        }
        return encoded
    }
}

private struct NoteWriteBody: Encodable {
    let title: String
    let data: NoteData
}
