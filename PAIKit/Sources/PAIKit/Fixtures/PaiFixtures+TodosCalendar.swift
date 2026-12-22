import Foundation

/// The calendar sync's routes for fixture mode, answering in the wire's shapes. Which state the
/// section starts in is `-PaiFixtureTodosCalendar`: `empty`, `connected`, `held`, `refused`,
/// `broken`, `closing` or `unused` (an account no link uses). The answers do not change between calls: a sign-in is accepted
/// whatever is typed, and every step answers as the first run would. The caller's role makes no
/// difference: a guest has the same calendar section.
extension PaiFixtures {

    static let calendarAccountId = "0190f000-0000-7000-8000-00000000ca01"
    static let calendarLinkId = "0190f000-0000-7000-8000-00000000cb01"
    static let calendarUrl = "https://cloud.example.org/remote.php/dav/calendars/sam/todos/"
    private static let calendarNow = "2026-11-26T07:30:00.000001+00:00"

    private static func calendarJSON(_ value: Any) -> Data {
        (try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys])) ?? Data()
    }

    private static func calendarAccount(state: String = "ok") -> [String: Any] {
        [
            "id": calendarAccountId, "label": "Nextcloud", "server_url": "https://cloud.example.org",
            "username": "sam", "state": state,
            "last_error": state == "ok" ? NSNull() : "The server refused the sign-in.",
            "hosts": ["cloud.example.org"], "created_at": calendarNow,
        ]
    }

    private static func calendarGroup(_ reason: String, _ count: Int, _ items: [(String, String?)]) -> [String: Any] {
        [
            "reason": reason, "count": count,
            "items": items.enumerated().map { index, item -> [String: Any] in
                [
                    "uid": "uid-\(reason)-\(index)", "title": item.0, "day": item.1 as Any? ?? NSNull(),
                    "importable": reason == "existing_at_start",
                ]
            },
        ]
    }

    private static func calendarLeftAlone() -> [[String: Any]] {
        [
            calendarGroup("repeat", 3, [("Standup", "2026-11-27"), ("Pilates", nil)]),
            calendarGroup("guests", 1, [("Dinner with Kim", "2026-11-28")]),
            calendarGroup("existing_at_start", 2, [("Dentist", "2026-12-03"), ("Tax papers", "2026-12-10")]),
        ]
    }

    static func calendarPreview() -> [String: Any] {
        [
            "id": "preview-1", "link_id": calendarLinkId, "creates": 40, "updates": 0, "removes": 0, "paired": 2,
            "effects": [
                [
                    "kind": "move", "todo_id": "0190f000-0000-7000-8000-00000000c012", "todo_number": 12,
                    "title": "Call the plumber", "text": "Moves to Fri 27 Nov 17:00.",
                ],
                [
                    "kind": "import", "todo_id": "0190f000-0000-7000-8000-00000000c013", "todo_number": NSNull(),
                    "title": "Dentist", "text": "A new todo from the event on 3 Dec.",
                ],
            ],
            "effects_total": 2, "importable": 5, "left_alone": calendarLeftAlone(),
            "other_connection": ["count": 3, "newest": "2026-11-01T08:00:00+00:00"],
            "timezone": "Europe/Berlin", "zone_warning": "The calendar says Europe/London.", "shared_with": 2,
            "guard": NSNull(),
        ]
    }

    static func calendarLink(_ state: String = "active") -> [String: Any] {
        let stopped = state == "held"
        let working = state == "active" || state == "paused"
        return [
            "id": calendarLinkId, "account_id": calendarAccountId, "calendar_url": calendarUrl,
            "calendar_name": "Todos", "list_id": todosPersonalList, "tag": NSNull(),
            "options": ["keep_done": true, "on_deleted": "unschedule", "import_new": true],
            "state": state,
            "hold": stopped
                ? [
                    "reason": "guard", "message": "Eleven events disappeared at once, so nothing was written.",
                    "since": calendarNow, "preview": calendarPreview(),
                ] : NSNull(),
            "broken": state == "broken" ? "list_gone" : NSNull(),
            "counts": [
                "synced": state == "preview" ? 0 : 38, "held": working ? 1 : 0, "left_alone": working ? 6 : 0,
                "frozen": 6, "waiting": 0,
            ],
            "held_pairs": working
                ? [
                    [
                        "uid": "pai-todos-aaaaaaaa", "todo_id": "0190f000-0000-7000-8000-00000000c012",
                        "todo_number": 12, "title": "Call the plumber", "reason": "repeat",
                        "lift": "Remove the repeat in the calendar.", "since": calendarNow,
                    ]
                ] : [[String: Any]](),
            "left_alone": working ? calendarLeftAlone() : [[String: Any]](),
            "closing_left": state == "closing" ? 140 : NSNull(),
            "session_id": "0190f000-0000-7000-8000-00000000cd01",
            "last_pass_at": state == "preview" ? NSNull() : "2026-11-26T07:29:20.000001+00:00",
            "last_ok_at": state == "preview" ? NSNull() : "2026-11-26T07:29:20.000001+00:00",
            "last_error": NSNull(), "created_at": calendarNow,
        ]
    }

    static func calendarAnswer(_ mode: String) -> [String: Any] {
        var accounts: [[String: Any]] = []
        var links: [[String: Any]] = []
        switch mode {
        case "unused":
            accounts = [calendarAccount()]
        case "connected":
            accounts = [calendarAccount()]
            links = [calendarLink("active")]
        case "held":
            accounts = [calendarAccount()]
            links = [calendarLink("held")]
        case "refused":
            accounts = [calendarAccount(state: "sign_in_refused")]
            links = [calendarLink("active")]
        case "broken":
            accounts = [calendarAccount()]
            links = [calendarLink("broken")]
        case "closing":
            accounts = [calendarAccount()]
            links = [calendarLink("closing")]
        default: break
        }
        return [
            "accounts": accounts, "links": links,
            "limits": ["accounts": 3, "links": 10, "calendar_items": 5000],
            "suggested_hosts": ["cloud.example.org"], "timezone": "Europe/Berlin",
        ]
    }

    private static func calendarChoice(_ name: String, items: Int?, shared: Int, url: String) -> [String: Any] {
        [
            "url": url, "name": name, "color": NSNull(), "items": items as Any? ?? NSNull(), "shared_with": shared,
            "writable": true, "holds_events": true, "linked": false, "too_large": false,
        ]
    }

    /// Answers a `/api/todos/calendar...` request; nil for a path the section has no answer for.
    static func todosCalendarRoute(method: String, rest: String) -> (status: Int, body: Data)? {
        guard rest == "/calendar" || rest.hasPrefix("/calendar/") else { return nil }
        #if DEBUG
            let mode = PaiFixtureLaunch.requestedTodosCalendar() ?? "empty"
        #else
            let mode = "empty"
        #endif
        let tail = String(rest.dropFirst("/calendar".count))
        let ok = { (value: Any) -> (status: Int, body: Data)? in (200, calendarJSON(value)) }
        switch (method, tail) {
        case ("GET", ""): return ok(calendarAnswer(mode))
        case ("POST", "/accounts"): return ok(calendarAccount())
        case ("POST", "/links"): return ok(calendarLink("preview"))
        default: break
        }
        if tail.hasPrefix("/accounts/"), tail.hasSuffix("/calendars") {
            if method == "POST" {
                return ok(calendarChoice("Todos", items: 0, shared: 0, url: calendarUrl))
            }
            return ok([
                "calendars": [
                    calendarChoice(
                        "Personal", items: 123, shared: 0,
                        url: "https://cloud.example.org/remote.php/dav/calendars/sam/personal/"),
                    calendarChoice(
                        "Family", items: nil, shared: 2,
                        url: "https://cloud.example.org/remote.php/dav/calendars/sam/family/"),
                ]
            ])
        }
        if tail.hasPrefix("/accounts/"), method == "PATCH" || method == "DELETE" { return ok(calendarAccount()) }
        guard tail.hasPrefix("/links/") else { return nil }
        let action = tail.split(separator: "/").dropFirst(2).first.map(String.init) ?? ""
        switch (method, action) {
        case ("POST", "preview"): return ok(calendarPreview())
        case ("POST", "start"), ("POST", "resolve"), ("POST", "sync"):
            return ok(["status": "ran", "link": calendarLink("active")])
        case ("PATCH", ""): return ok(calendarLink(mode == "connected" ? "paused" : "active"))
        case ("GET", "activity"):
            return ok([
                "lines": [
                    [
                        "id": "0190f000-0000-7000-8000-00000000ce01", "at": "2026-11-26T07:20:00.000001+00:00",
                        "kind": "move", "todo_number": 12, "text": "Moved to Fri 27 Nov 17:00 in the calendar.",
                        "change_id": "0190f000-0000-7000-8000-00000000cf01", "seq_before": 4120, "undone": false,
                    ],
                    [
                        "id": "0190f000-0000-7000-8000-00000000ce03", "at": "2026-11-26T07:19:00.000001+00:00",
                        "kind": "rename", "todo_number": 14, "text": "Todo T-14 “Pay rent” renamed in the calendar.",
                        "change_id": "0190f000-0000-7000-8000-00000000cf02", "seq_before": 4118, "undone": true,
                    ],
                    [
                        "id": "0190f000-0000-7000-8000-00000000ce02", "at": "2026-11-26T07:21:00.000001+00:00",
                        "kind": "left_alone", "todo_number": NSNull(), "text": "Left alone: Standup repeats.",
                        "change_id": NSNull(), "seq_before": NSNull(), "undone": false,
                    ],
                ]
            ])
        case ("POST", "undo"): return ok(["changes": 6, "todos": 5, "removes_todos": 1, "result": NSNull()])
        case ("DELETE", ""): return ok(["removed": false, "events": 40, "link": NSNull()])
        default: return nil
        }
    }
}
