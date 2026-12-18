import Foundation

/// Builds and merges the `meta.voice` payload persisted alongside Realtime
/// chat messages, matching the Open WebUI voice contract. Unknown existing
/// metadata fields are preserved on every merge.
public enum VoiceMetadata {
    public static let key = "voice"

    public static func user(
        callID: String?,
        inputItemID: String?,
        model: String?
    ) -> JSONObject {
        patch(
            [
                "call_id": callID.map(JSONValue.string) ?? .null,
                "input_item_id": inputItemID.map(JSONValue.string) ?? .null,
                "model": model.map(JSONValue.string) ?? .null,
                "voice": .bool(true),
            ]
        )
    }

    public static func assistant(
        callID: String?,
        inputItemID: String?,
        model: String?,
        status: String?,
        superseded: Bool = false
    ) -> JSONObject {
        var voice: JSONObject = [
            "call_id": callID.map(JSONValue.string) ?? .null,
            "input_item_id": inputItemID.map(JSONValue.string) ?? .null,
            "model": model.map(JSONValue.string) ?? .null,
            "function": .string("generate_chat_completion"),
            "task": status.map(JSONValue.string) ?? .null,
            "voice": .bool(true),
        ]
        if superseded {
            voice["superseded"] = .bool(true)
        }
        return patch(voice)
    }

    /// Records spoken text by item ID without dropping earlier speech segments.
    public static func withSpeech(
        _ base: JSONObject?,
        itemID: String,
        text: String
    ) -> JSONObject {
        var speech = (voiceObject(base)?["speech"]?.objectValue) ?? [:]
        speech[itemID] = .string(text)
        return merge(base, patch: patch(["speech": .object(speech)]))
    }

    /// Shallow merge of the `voice` object; all other metadata keys are retained.
    public static func merge(_ base: JSONObject?, patch: JSONObject) -> JSONObject {
        var root = base ?? [:]
        var voice = root[key]?.objectValue ?? [:]
        for (name, value) in patch[key]?.objectValue ?? [:] {
            voice[name] = value
        }
        root[key] = .object(voice)
        return root
    }

    public static func voiceObject(_ meta: JSONObject?) -> JSONObject? {
        meta?[key]?.objectValue
    }

    public static func callID(_ meta: JSONObject?) -> String? {
        voiceObject(meta)?["call_id"]?.stringValue
    }

    public static func isSuperseded(_ meta: JSONObject?) -> Bool {
        voiceObject(meta)?["superseded"]?.boolValue == true
    }

    public static func speechItemIDs(_ meta: JSONObject?) -> [String] {
        (voiceObject(meta)?["speech"]?.objectValue ?? [:]).map(\.key)
    }

    public static func speechText(_ meta: JSONObject?, itemID: String) -> String? {
        voiceObject(meta)?["speech"]?.objectValue?[itemID]?.stringValue
    }

    private static func patch(_ voice: JSONObject) -> JSONObject {
        [key: .object(voice)]
    }
}
