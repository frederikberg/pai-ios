import Foundation

/// How wide text and rows may get in a window wider than a phone, in points.
public enum ReadableWidth {
    /// A transcript and the composer under it: around ninety characters of body text to a line.
    public static let transcript: Double = 760
    /// A page of rows, cards or form fields.
    public static let page: Double = 760
    /// The start screen's grid of tiles.
    public static let tiles: Double = 1160

    /// The margin on each side that centres a column of at most `cap` in `width`, never less than
    /// `minimum`.
    public static func margin(in width: Double, cap: Double, minimum: Double = 0) -> Double {
        max(minimum, (width - cap) / 2)
    }
}
