import PAIKit
import SwiftUI

/// The transcript message whose content a view draws, for a picture to know where it stands among
/// the session's pictures: one path can be shown by several messages. Set by the transcript row;
/// `nil` everywhere else.
private struct TranscriptMessageIDKey: EnvironmentKey {
    static let defaultValue: Int? = nil
}

extension EnvironmentValues {
    var transcriptMessageID: Int? {
        get { self[TranscriptMessageIDKey.self] }
        set { self[TranscriptMessageIDKey.self] = newValue }
    }
}

/// Walks the full-screen viewer through the pictures of one session's loaded messages. Built when
/// a transcript picture is tapped, from the messages as they are at that moment, starting at the
/// picture tapped (its message as well as its path); the pictures a session gains while the
/// viewer is open are not part of it.
///
/// A picture that is gone or does not decode is skipped, and skipped again without a second
/// request on later steps.
@MainActor
final class PictureStepper {
    private let sessionID: String
    private let apiClient: PaiApiClient
    private let pictures: [SessionPicture]
    private var index: Int
    private let versions: [String: Int]
    private var unavailable: Set<Int> = []

    private init(
        sessionID: String, apiClient: PaiApiClient, pictures: [SessionPicture], versions: [String: Int], index: Int
    ) {
        self.sessionID = sessionID
        self.apiClient = apiClient
        self.pictures = pictures
        self.versions = versions
        self.index = index
    }

    /// The stepping for the picture `path` drawn by message `messageID`, or `nil` when the loaded
    /// messages hold no other picture to step to (or no such picture, as for a view outside a
    /// transcript row, which has no message).
    static func stepping(
        from path: String, messageID: Int?, sessionID: String, messages: [Message], apiClient: PaiApiClient
    ) -> FilePreviewTarget.Stepping? {
        guard let messageID else { return nil }
        let pictures = SessionPictures.pictures(in: messages)
        guard pictures.count > 1,
            let index = pictures.firstIndex(of: SessionPicture(messageID: messageID, path: path))
        else { return nil }
        let stepper = PictureStepper(
            sessionID: sessionID, apiClient: apiClient, pictures: pictures,
            versions: SessionPictures.versions(in: messages), index: index)
        return stepper.stepping
    }

    private var stepping: FilePreviewTarget.Stepping {
        FilePreviewTarget.Stepping(
            position: FilePreviewTarget.Position(index: index, count: pictures.count),
            step: { direction in await self.stepped(direction) })
    }

    private func stepped(_ direction: PictureStepDirection) async -> FilePreviewTarget? {
        for candidate in SessionPictures.neighbours(of: index, count: pictures.count, direction: direction)
        where !unavailable.contains(candidate) {
            if let data = await data(for: pictures[candidate].path) {
                let previous = index
                index = candidate
                var target = FilePreviewTarget(
                    data: data, filename: attachmentFilename(pictures[candidate].path), stepping: stepping)
                target.textPanel = ImageTextPanelTarget.forSentPicture(
                    sessionID: sessionID, messageID: pictures[candidate].messageID, path: pictures[candidate].path)
                if case .image = target.content { return target }
                index = previous
            }
            unavailable.insert(candidate)
        }
        return nil
    }

    /// The picture's bytes from the transcript's thumbnail cache when it holds them, else from the
    /// attachment route.
    private func data(for path: String) async -> Data? {
        let key = SessionPictures.cacheKey(sessionID: sessionID, path: path, version: versions[path])
        if let entry = SessionInlineImageCache.shared.entry(for: key) { return entry.data }
        guard let result = try? await apiClient.getAttachment(sessionId: sessionID, path: path),
            case .ok(let bytes, _) = result
        else { return nil }
        return bytes
    }
}
