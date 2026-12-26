import Foundation

/// The corpus for what goes along with a new session (`-PaiFixtureGoesAlong 1|3`) and for a report
/// that is not in a running session (`-PaiFixtureReportOwner none|slot|closed`).
extension PaiFixtures {

    private static func object(_ json: String) -> [String: Any] {
        (try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any]) ?? [:]
    }

    private static func data(object: [String: Any]) -> Data {
        (try? JSONSerialization.data(withJSONObject: object)) ?? Data()
    }

    private static func owner(_ kind: String) -> [String: Any] {
        switch kind {
        case "closed":
            // A session no route serves, so the report's own word on it counts.
            [
                "kind": "session", "session_id": "305df4d3-0000-4fc3-be04-39a354a9e000",
                "session_title": "Launch planning", "session_state": "closed",
            ]
        case "slot": ["kind": "new"]
        default: ["kind": "none"]
        }
    }

    /// The report's detail with another owner than its running session.
    static func dynamicReportDetail(owner kind: String) -> Data {
        var response = object(dynamicReportDetail)
        var report = response["report"] as? [String: Any] ?? [:]
        report["owner"] = owner(kind)
        if kind != "closed" {
            report["session_id"] = NSNull()
            report["session_title"] = NSNull()
        }
        response["report"] = report
        return data(object: response)
    }

    private static let slotTitles = ["Launch plan: three decisions", "Garden before spring"]

    /// `GET /api/dynamic-reports?owner=new`: one report, or two beside one free question.
    static func slotReports(things: Int) -> Data {
        let rows = (object(dynamicReports)["reports"] as? [[String: Any]]) ?? []
        let count = things >= 3 ? 2 : min(things, 1)
        let slot: [[String: Any]] = slotTitles.prefix(count).enumerated().compactMap { index, title in
            guard var row = rows.first else { return nil }
            if index > 0 { row["id"] = "5d3f7b20-0000-4a6e-9c1d-7e5a2b6f0d79" }
            row["title"] = title
            row["owner"] = owner("slot")
            return row
        }
        return data(object: ["reports": slot])
    }

    /// `GET /api/open-items` with the slot holding what ``slotReports(things:)`` lists.
    static func slotOpenItems(things: Int) -> Data {
        var response = object(openItems)
        var items = (response["items"] as? [[String: Any]]) ?? []
        items = items.map { item in
            var item = item
            item["owner"] = owner("slot")
            return item
        }
        if things >= 3, var question = items.first {
            question["id"] = "7c1f0c3e-52b1-4b3a-9a60-0c2b6f1d8a09"
            question["label"] = "D5"
            question["number"] = 5
            question["title"] = "Which colour for the invitation?"
            question["report"] = NSNull()
            question["report_key"] = NSNull()
            question["came_from"] = ["session_id": "s-gift", "session_title": "Gift ideas"]
            items.append(question)
        }
        response["items"] = things == 0 ? [] : items
        return data(object: response)
    }
}
