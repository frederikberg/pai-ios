import Foundation

/// What the screens say about a picture that goes to the model as the text read from it, in one
/// place so the composer's chip, the viewer's panel and the sent picture's line use the same
/// words as the web.
public enum ImageTextDisplay {
    /// The mark on a composer chip, with the line that explains it when the picture will go as a
    /// picture after all.
    public struct Mark: Equatable, Sendable {
        public let label: String
        public let problem: String?
    }

    /// The pictures a reading can be asked for: the types OCR reads. Decided from the filename
    /// alone, like ``AttachmentPreviewKind``.
    public static func isReadable(filename: String) -> Bool {
        let ext = (attachmentFilename(filename) as NSString).pathExtension.lowercased()
        return ["jpg", "jpeg", "png", "gif", "webp"].contains(ext)
    }

    /// The chip mark for a draft attachment, or `nil` for one that goes as the file it is.
    public static func mark(for row: DraftAttachment?) -> Mark? {
        guard let row, row.readAs == "text" else { return nil }
        switch row.textState {
        case "ready": return Mark(label: "Text", problem: nil)
        case "empty": return Mark(label: "No text", problem: "No text found — it goes as a picture")
        case "failed": return Mark(label: "Not read", problem: "Could not be read as text — it goes as a picture")
        default: return Mark(label: "Reading…", problem: nil)
        }
    }

    /// Whether the row is asked to go as text and its reading is still under way.
    public static func isBeingRead(_ row: DraftAttachment) -> Bool {
        mark(for: row)?.label == "Reading…"
    }

    /// What a sent picture says about itself: `state` is the reading's state as the message
    /// carries it (see ``MessageRouting/imageTexts(of:)``).
    public static func sentLabel(state: String) -> String? {
        switch state {
        case "ready": return "Sent as text"
        case "empty": return "No text found — sent as a picture"
        case "failed": return "Not read as text — sent as a picture"
        default: return nil
        }
    }

    /// The sentence in a sent picture's viewer for a reading that did not send text.
    public static func notSentSentence(state: String) -> String? {
        switch state {
        case "empty": return "No text was found in this picture, so it went as a picture."
        case "failed": return "This picture could not be read as text, so it went as a picture."
        default: return nil
        }
    }

    /// The line under the composer viewer's switch.
    public static func switchCaption(asText: Bool, mark: Mark?) -> String {
        guard asText else { return "The model gets the picture itself." }
        return mark?.problem
            ?? "The model gets this text instead of the picture, and opens the picture only when exact characters matter."
    }

    /// The sent picture's viewer, for a reading asked for now.
    public static func readNowSentence(state: String) -> String {
        state == "empty" ? "No text found in this picture." : "The text could not be read right now."
    }
}
