import Foundation
import Testing
@testable import NuiCore

@Suite("Chat media previews")
struct ChatMediaPreviewTests {
    @Test func findsBareYouTubeLinks() {
        let previews = ChatMediaExtractor.previews(
            in: "Watch this: https://youtu.be/dQw4w9WgXcQ."
        )
        #expect(previews.count == 1)
        #expect(previews[0].kind == .youTube)
        #expect(previews[0].id == "youtube:dQw4w9WgXcQ")
        #expect(
            previews[0].url.absoluteString
                == "https://youtu.be/dQw4w9WgXcQ"
        )
        #expect(
            previews[0].imageURL?.absoluteString
                == "https://i.ytimg.com/vi/dQw4w9WgXcQ/hqdefault.jpg"
        )
        #expect(previews[0].title == nil)
    }

    @Test func canonicalizesYouTubeURLForms() {
        let urls = [
            "https://www.youtube.com/watch?v=dQw4w9WgXcQ&t=42s",
            "https://m.youtube.com/watch?v=dQw4w9WgXcQ",
            "https://music.youtube.com/watch?v=dQw4w9WgXcQ",
            "https://youtube.com/shorts/dQw4w9WgXcQ",
            "https://www.youtube.com/embed/dQw4w9WgXcQ",
            "https://www.youtube.com/live/dQw4w9WgXcQ",
        ]
        for raw in urls {
            let previews = ChatMediaExtractor.previews(in: raw)
            #expect(previews.count == 1, "\(raw)")
            #expect(
                previews.first?.id == "youtube:dQw4w9WgXcQ",
                "\(raw)"
            )
        }
    }

    @Test func keepsYouTubeStartTimes() {
        let previews = ChatMediaExtractor.previews(
            in: "https://www.youtube.com/watch?v=dQw4w9WgXcQ&t=42s"
        )
        #expect(previews.count == 1)
        #expect(previews[0].url.absoluteString.contains("t=42s"))
    }

    @Test func nonVideoYouTubeLinksAreIgnored() {        #expect(
            ChatMediaExtractor.previews(
                in: "https://www.youtube.com/@somechannel/videos"
            ).isEmpty
        )
        #expect(
            ChatMediaExtractor.previews(
                in: "https://www.youtube.com/watch?v=short"
            ).isEmpty
        )
    }

    @Test func markdownLabelsBecomeTitles() {
        let previews = ChatMediaExtractor.previews(
            in: "[Great talk](https://www.youtube.com/watch?v=dQw4w9WgXcQ)"
        )
        #expect(previews.count == 1)
        #expect(previews[0].kind == .youTube)
        #expect(previews[0].title == "Great talk")
    }

    @Test func markdownImagesBecomeImageCards() {
        let previews = ChatMediaExtractor.previews(
            in: #"Here: ![A cat](https://example.com/cat.png "Cat photo")"#
        )
        #expect(previews.count == 1)
        #expect(previews[0].kind == .image)
        #expect(previews[0].title == "A cat")
        #expect(
            previews[0].imageURL?.absoluteString
                == "https://example.com/cat.png"
        )
    }

    @Test func bareImageExtensionsBecomeImageCards() {
        let previews = ChatMediaExtractor.previews(
            in: "Photo: https://example.com/photo.jpg?size=large"
        )
        #expect(previews.count == 1)
        #expect(previews[0].kind == .image)
        #expect(
            previews[0].url.absoluteString
                == "https://example.com/photo.jpg?size=large"
        )
    }

    @Test func knownImageHostsDoNotNeedAnExtension() {
        let previews = ChatMediaExtractor.previews(
            in: "https://pbs.twimg.com/media/ABC123"
        )
        #expect(previews.count == 1)
        #expect(previews[0].kind == .image)
    }

    @Test func plainWebLinksStayText() {
        #expect(
            ChatMediaExtractor.previews(
                in: "Read more at https://example.com/article."
            ).isEmpty
        )
    }

    @Test func codeIsNeverPromoted() {
        let content = """
        ```
        https://youtu.be/dQw4w9WgXcQ
        ```
        Inline `https://example.com/photo.jpg` stays code.
        """
        #expect(ChatMediaExtractor.previews(in: content).isEmpty)
    }

    @Test func duplicateMediaIsDedupedInOrder() {
        let content = """
        First https://youtu.be/dQw4w9WgXcQ
        Again https://www.youtube.com/watch?v=dQw4w9WgXcQ
        Then ![pic](https://example.com/pic.png)
        """
        let previews = ChatMediaExtractor.previews(in: content)
        #expect(previews.count == 2)
        #expect(previews[0].kind == .youTube)
        #expect(previews[1].kind == .image)
    }

    @Test func limitCapsTheCards() {
        let content = (0..<6)
            .map { "https://example.com/\($0).png" }
            .joined(separator: "\n")
        #expect(ChatMediaExtractor.previews(in: content, limit: 3).count == 3)
    }

    @Test func youTubeDestinationWinsOverImageSyntax() {
        let previews = ChatMediaExtractor.previews(
            in: "![video](https://youtu.be/dQw4w9WgXcQ)"
        )
        #expect(previews.count == 1)
        #expect(previews[0].kind == .youTube)
    }

    @Test func punctuationAndBalancedBracketsAreTrimmed() {
        let previews = ChatMediaExtractor.previews(
            in: "(https://example.com/photo.png)."
        )
        #expect(previews.count == 1)
        #expect(
            previews[0].url.absoluteString == "https://example.com/photo.png"
        )
    }
}
