import Foundation

/// Takes the markers of dictated text (``VoiceRecordingResult/sttPrefix``) out of a sent message,
/// for a bubble that draws each as a microphone.
///
/// A marker counts at the start of the text or after white space, and outside a fenced code block;
/// anywhere else it was typed. The same rule as the web's `splitSttMarkers`.
public enum DictationMarkers {

    public enum Segment: Equatable, Sendable {
        case text(String)
        case dictated
    }

    /// The text segments joined read exactly as the message without its markers, which is the text a
    /// search counts in and marks.
    public static func split(_ text: String) -> [Segment] {
        guard !text.isEmpty else { return [] }
        guard text.contains(VoiceRecordingResult.sttPrefix) else { return [.text(text)] }
        let whole = text as NSString
        var segments: [Segment] = []
        func add(_ from: Int, _ to: Int) {
            if from < to { segments.append(.text(whole.substring(with: NSRange(location: from, length: to - from)))) }
        }
        func splitOutsideFence(_ from: Int, _ to: Int) {
            var last = from
            for match in marker.matches(in: text, range: NSRange(location: from, length: to - from)) {
                let at = match.range(at: 1).upperBound
                add(last, at)
                segments.append(.dictated)
                last = match.range.upperBound
            }
            add(last, to)
        }
        var last = 0
        for fence in codeFence.matches(in: text, range: NSRange(location: 0, length: whole.length)) {
            splitOutsideFence(last, fence.range.location)
            add(fence.range.location, fence.range.upperBound)
            last = fence.range.upperBound
        }
        splitOutsideFence(last, whole.length)
        return segments
    }

    /// The message as a bubble lays it out: its words, and an empty ``InlineStyle/dictated`` run
    /// for each marker.
    public static func inline(_ text: String) -> InlineText {
        InlineText(
            runs: split(text).map { segment in
                switch segment {
                case .text(let words): InlineRun(text: words)
                case .dictated: InlineRun(text: "", style: .dictated)
                }
            })
    }

    private static let codeFence = try! NSRegularExpression(pattern: #"`{3,}[\s\S]*?`{3,}"#)
    private static let marker = try! NSRegularExpression(
        pattern: #"(^|\s)"# + NSRegularExpression.escapedPattern(for: VoiceRecordingResult.sttPrefix))
}
