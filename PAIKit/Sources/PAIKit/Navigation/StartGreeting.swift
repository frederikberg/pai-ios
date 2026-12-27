import Foundation

/// The words the start screen greets with: the time of day, and the person's first name once the
/// server has said who they are.
public enum StartGreeting {
    public static func words(hour: Int, displayName: String?) -> String {
        let greeting =
            switch hour {
            case 5..<12: "Good morning"
            case 12..<18: "Good afternoon"
            default: "Good evening"
            }
        guard let name = firstName(displayName) else { return greeting }
        return "\(greeting), \(name)"
    }

    static func firstName(_ displayName: String?) -> String? {
        displayName?.split(whereSeparator: \.isWhitespace).first.map(String.init)
    }
}
