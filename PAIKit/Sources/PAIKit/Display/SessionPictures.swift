import Foundation

/// Which way the full-screen viewer steps through a session's pictures.
public enum PictureStepDirection: Sendable {
    /// Towards older messages.
    case previous
    /// Towards newer messages.
    case next
}

/// One picture where the transcript draws it: a path in one message. A path shown by several
/// messages is several pictures, so a step always lands beside the picture it left.
public struct SessionPicture: Equatable, Sendable {
    public let messageID: Int
    public let path: String

    public init(messageID: Int, path: String) {
        self.messageID = messageID
        self.path = path
    }
}

/// The pictures of a session's loaded messages, in the order a reader meets them, for stepping
/// from one to the next in the full-screen viewer.
public enum SessionPictures {

    /// Every picture the messages draw: files a user attached and images a reply's `pai-file:`
    /// lines name, in transcript order, once per message that shows them. Only what is in
    /// `messages` counts, so a picture in older history that was never loaded is not reachable.
    public static func pictures(in messages: [Message]) -> [SessionPicture] {
        var result: [SessionPicture] = []
        for message in messages {
            var seen = Set<String>()
            for path in imagePaths(of: message) where seen.insert(path).inserted {
                result.append(SessionPicture(messageID: message.id, path: path))
            }
        }
        return result
    }

    /// For each picture path, the id of the latest message showing it. A file rewritten and sent
    /// again under the same path gets a newer id, which is what tells a cached copy of the earlier
    /// bytes apart from the current ones.
    public static func versions(in messages: [Message]) -> [String: Int] {
        var result: [String: Int] = [:]
        for message in messages {
            for path in imagePaths(of: message) { result[path] = message.id }
        }
        return result
    }

    /// The key an in-memory copy of a session picture is kept under: the same path shown by a newer
    /// message is another key, so it is fetched again instead of drawn from the earlier copy.
    public static func cacheKey(sessionID: String, path: String, version: Int?) -> String {
        "\(sessionID)\n\(path)\n\(version.map(String.init) ?? "")"
    }

    /// The indices a step from the picture at `index` can land on among `count` pictures, nearest
    /// first: everything older for ``PictureStepDirection/previous``, everything newer for
    /// ``PictureStepDirection/next``. A caller whose nearest picture fails to load tries the next.
    public static func neighbours(of index: Int, count: Int, direction: PictureStepDirection) -> [Int] {
        guard index >= 0, index < count else { return [] }
        switch direction {
        case .previous: return Array((0..<index).reversed())
        case .next: return Array((index + 1)..<count)
        }
    }

    private static func imagePaths(of message: Message) -> [String] {
        let candidates: [String]
        switch MessageRouting.route(for: message) {
        case .user(_, let paths), .resentUser(_, let paths), .command(_, _, let paths):
            candidates = paths
        case .assistant:
            candidates = FileMarkers.split(message.content ?? "").compactMap {
                if case .file(let path) = $0 { return path }
                return nil
            }
        default:
            candidates = []
        }
        return candidates.filter(isImageAttachmentPath)
    }
}
