import Foundation

public struct ChatAttachment: Identifiable, Sendable, Equatable {
    public var id: String
    public var name: String
    public var mimeType: String
    public var size: Int
    public var data: Data
    public var serverID: String?
    public var dataURL: String?
    public var width: Int?
    public var height: Int?

    public init(
        id: String = UUID().uuidString.lowercased(),
        name: String,
        mimeType: String,
        data: Data,
        serverID: String? = nil,
        dataURL: String? = nil,
        width: Int? = nil,
        height: Int? = nil
    ) {
        self.id = id
        self.name = name
        self.mimeType = mimeType
        self.size = data.count
        self.data = data
        self.serverID = serverID
        self.dataURL = dataURL
        self.width = width
        self.height = height
    }

    public var isImage: Bool {
        mimeType.lowercased().hasPrefix("image/")
    }

    public var persistedFileReference: JSONObject {
        var object: JSONObject = [
            "id": .string(id),
            "name": .string(name),
            "size": .number(Decimal(size)),
            "status": .string("ready"),
            "type": .string(isImage ? "image" : "file"),
            "mimeType": .string(mimeType),
        ]
        if isImage {
            object["content_type"] = .string(mimeType)
            if let url = serverID ?? dataURL {
                object["url"] = .string(url)
            }
        }
        return object
    }
}
