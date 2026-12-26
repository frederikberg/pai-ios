import Foundation
import XCTest

@testable import PAIKit

#if canImport(AppKit)
    import AppKit
#endif

/// Holds ``Sign`` to the shared vocabulary (`Resources/signs.json`) and keeps its SF Symbols from
/// being spelled out anywhere else.
final class SignsTests: XCTestCase {
    private static let repoRoot =
        URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()

    private struct Shared: Decodable {
        struct Entry: Decodable {
            let id: String
            let name: String
            let short: String?
            let ios: String?
            let hue: String
        }
        struct Pair: Decodable {
            let light: String
            let dark: String
        }
        let hues: [String: Pair]
        let signs: [Entry]
    }

    private static func shared() throws -> Shared {
        let url = repoRoot.appendingPathComponent("PAIKit/Tests/PAIKitTests/Resources/signs.json")
        return try JSONDecoder().decode(Shared.self, from: Data(contentsOf: url))
    }

    func testTheTableIsTheSharedVocabulary() throws {
        let entries = try Self.shared().signs.filter { $0.ios != nil }
        XCTAssertEqual(Set(Sign.allCases.map(\.rawValue)), Set(entries.map(\.id)))
        for entry in entries {
            guard let sign = Sign(rawValue: entry.id) else { continue }
            XCTAssertEqual(
                sign.entry, Sign.Entry(entry.name, entry.short, entry.ios ?? "", try hue(entry.hue)), entry.id)
        }
    }

    private func hue(_ name: String) throws -> SignHue {
        try XCTUnwrap(SignHue(rawValue: name), "no hue \(name)")
    }

    func testEveryHueHasItsPairInTheAssetCatalog() throws {
        let hues = try Self.shared().hues
        XCTAssertEqual(Set(SignHue.allCases.map(\.rawValue)), Set(hues.keys).union(["neutral"]))
        for (name, pair) in hues {
            let asset = "hue" + name.split(separator: "-").map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined()
            let url = Self.repoRoot.appendingPathComponent(
                "PAI/Assets.xcassets/Colors/Hue/\(asset).colorset/Contents.json")
            let object = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any]
            let colors = object?["colors"] as? [[String: Any]] ?? []
            XCTAssertEqual(colors.map(hex), [pair.light, pair.dark], asset)
        }
    }

    private func hex(_ entry: [String: Any]) -> String {
        let color = entry["color"] as? [String: Any]
        let components = color?["components"] as? [String: String] ?? [:]
        let channels = ["red", "green", "blue"].map { Int(((Double(components[$0] ?? "") ?? 0) * 255).rounded()) }
        return "#" + channels.map { String(format: "%02X", $0) }.joined()
    }

    func testASessionTypeTakesTheServersSignElseTheOneItsIdStandsFor() {
        XCTAssertEqual(Sign.ofSessionType(id: "ultrafast", sign: nil), .ultrafast)
        XCTAssertEqual(Sign.ofSessionType(id: "custom", sign: nil), .folder)
        XCTAssertEqual(Sign.ofSessionType(id: "ns-anna", sign: nil), .session)
        XCTAssertEqual(Sign.ofSessionType(id: "fast", sign: "not-a-sign-yet"), .fast)
        XCTAssertEqual(Sign.ofSessionType(id: "research", sign: "kind:home"), .home)
        XCTAssertNil(Sign.ofSessionType(id: "research", sign: nil))
    }

    // MARK: - No symbol of a kind, an app or a state outside the table

    /// The signs whose symbols only the table may spell: kinds of session, apps, state marks, and
    /// the bolt, grid, triangle and question mark.
    private static let reserved: [Sign] = [
        .session, .ultrafast, .fast, .home, .folder, .computer, .trainer, .supervisor, .noMemory, .subagents,
        .terminal, .scheduled, .transfer, .apps, .quickActions, .todos, .newTodo, .bell, .notificationsApp,
        .reports, .openItems, .alarm, .weather, .usage, .me, .selfReport, .notes, .arc, .canteen, .browser,
        .settings, .help, .waiting, .attention, .warning, .question,
    ]

    /// Names that are also ids and words elsewhere, so only a line that draws a symbol counts.
    private static let alsoWords: Set<String> = [
        "alarm", "bell", "folder", "house", "leaf", "terminal", "checklist", "globe",
    ]

    /// Where a reserved symbol stands for something that is not in the vocabulary: the
    /// administration's pages, a shared list's people, and the mark of a hidden session (the same
    /// crossed eye as the web's, which is not a kind of session).
    private static let allowed: Set<String> = [
        "SettingsCategory.swift person.2.fill", "TodoSettingsScreen.swift person.2",
        "SessionActionsSheet.swift eye.slash", "SessionListView.swift eye.slash", "SessionLinksStrip.swift eye.slash",
    ]

    /// The glyphs a person picks for a list or a tag themselves are theirs, not the vocabulary's.
    private static let pickers: Set<String> = ["TodoLook.swift"]

    /// Files whose symbol names have to be literals at build time; each line says which sign it is.
    private static let literalFiles: Set<String> = ["OpenNoteIntent.swift", "PAIControls.swift"]

    private static func sources() throws -> [URL] {
        var found: [URL] = [repoRoot.appendingPathComponent("Config/Info.plist")]
        for folder in ["PAI", "PAIControls", "PAIShare", "PAIKit/Sources"] {
            let walker = FileManager.default.enumerator(
                at: repoRoot.appendingPathComponent(folder), includingPropertiesForKeys: nil)
            while let url = walker?.nextObject() as? URL {
                if url.pathExtension == "swift" { found.append(url) }
            }
        }
        return found
    }

    func testReservedSymbolsAreSpelledOnlyInTheTable() throws {
        let names = Set(Self.reserved.flatMap { [$0.symbol, $0.filled, $0.outline] })
        let quoted = try NSRegularExpression(pattern: #"(?:"|<string>)([a-z0-9]+(?:\.[a-z0-9]+)*)(?:"|</string>)"#)
        let draws = try NSRegularExpression(pattern: "systemImage|systemName|icon:|Image\\(")
        var offences: [String] = []
        var files = 0
        for url in try Self.sources() {
            let file = url.lastPathComponent
            guard file != "Sign.swift", file != "Info.plist", !Self.literalFiles.contains(file),
                !Self.pickers.contains(file),
                !url.path.contains("/Fixtures/")
            else { continue }
            files += 1
            let text = try String(contentsOf: url, encoding: .utf8)
            for (index, line) in text.components(separatedBy: "\n").enumerated() {
                let range = NSRange(line.startIndex..., in: line)
                for match in quoted.matches(in: line, range: range) {
                    guard let found = Range(match.range(at: 1), in: line) else { continue }
                    let name = String(line[found])
                    if !names.contains(name) || Self.allowed.contains("\(file) \(name)") { continue }
                    if Self.alsoWords.contains(name), draws.firstMatch(in: line, range: range) == nil { continue }
                    offences.append("\(file):\(index + 1) \(name)")
                }
            }
        }
        XCTAssertGreaterThan(files, 200, "the sources were not found under \(Self.repoRoot.path)")
        XCTAssertEqual(offences, [], "draw these through Sign")
    }

    func testBuildTimeLiteralsAreTheSymbolTheirLineNames() throws {
        var checked = 0
        for url in try Self.sources() where Self.literalFiles.contains(url.lastPathComponent) {
            let text = try String(contentsOf: url, encoding: .utf8)
            for line in text.components(separatedBy: "\n")
            where line.contains("systemImageName: \"") || line.contains("systemImage: \"") {
                let id = line.components(separatedBy: "// sign: ").dropFirst().first
                guard let id else { continue }
                let sign = try XCTUnwrap(Sign(rawValue: id), line)
                let literal = line.components(separatedBy: "\"").dropLast().last ?? ""
                XCTAssertTrue([sign.symbol, sign.filled].contains(literal), line)
                checked += 1
            }
        }
        XCTAssertGreaterThan(checked, 8)
    }

    func testTheHomeScreenItemsDrawTheirSigns() throws {
        let url = Self.repoRoot.appendingPathComponent("Config/Info.plist")
        let plist =
            try PropertyListSerialization.propertyList(from: Data(contentsOf: url), format: nil) as? [String: Any]
        let items = plist?["UIApplicationShortcutItems"] as? [[String: String]] ?? []
        XCTAssertEqual(
            items.compactMap { $0["UIApplicationShortcutItemIconSymbolName"] },
            [Sign.newTodo.symbol, Sign.findByMeaning.symbol])
    }

    #if canImport(AppKit)
        /// The only proof an SF Symbol name exists: the system draws it. Runs in the Mac job.
        func testEverySymbolExists() {
            for name in Sign.allSymbolNames.sorted() {
                XCTAssertNotNil(NSImage(systemSymbolName: name, accessibilityDescription: nil), name)
            }
        }
    #endif
}
