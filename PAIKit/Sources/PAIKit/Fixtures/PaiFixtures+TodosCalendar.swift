import Foundation

/// The calendar sync's routes for fixture mode, answering in the wire's shapes. Which state the
/// section starts in is `-PaiFixtureTodosCalendar`: `empty`, `connected`, `held`, `refused`,
/// `broken`, `closing`, `undone` (a capture taken back, its events offered as todos) or `unused`
/// (an account no link uses); a `connect-N` state with the suffix `-earlier` lists a calendar an
/// earlier connection left events of the person's todos in. The answers do not change between
/// calls: a sign-in is accepted whatever is typed, and every step answers as the first run would.
/// The caller's role makes no difference: a guest has the same calendar section.
extension PaiFixtures {

    static let calendarAccountId = "0190f000-0000-7000-8000-00000000ca01"
    static let calendarLinkId = "0190f000-0000-7000-8000-00000000cb01"
    static let calendarUrl = "https://cloud.example.org/remote.php/dav/calendars/sam/todos/"
    private static let calendarNow = "2026-11-26T07:30:00.000001+00:00"

    /// A title as long as a pasted paragraph, for the states that show how rows hold one.
    private static let calendarLongTitle =
        "Ask the landlord whether the bike cellar gets a second key before the new tenants move in, "
        + "and whether the heating bill for the last two winters can be split by floor area instead of by head, "
        + "because the attic flat was empty for most of that time and nobody read the meters in March"

    private static func calendarJSON(_ value: Any) -> Data {
        (try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys])) ?? Data()
    }

    private static func calendarAccount(state: String = "ok", crowded: Bool = false) -> [String: Any] {
        let host: String = crowded ? "nextcloud.family-and-friends-shared-hosting.example.org" : "cloud.example.org"
        let username: String = crowded ? "samantha.alexandra.longname@example.org" : "sam"
        return [
            "id": calendarAccountId, "label": "Nextcloud", "server_url": "https://\(host)",
            "username": username, "state": state,
            "last_error": state == "ok" ? NSNull() : "The server refused the sign-in.",
            "hosts": [host], "created_at": calendarNow,
        ]
    }

    private static func calendarGroup(_ reason: String, _ count: Int, _ items: [(String, String?)]) -> [String: Any] {
        [
            "reason": reason, "count": count,
            "items": items.enumerated().map { index, item -> [String: Any] in
                [
                    "uid": "uid-\(reason)-\(index)", "title": item.0, "day": item.1 as Any? ?? NSNull(),
                    "importable": ["existing_at_start", "capture_undone", "import_off"].contains(reason),
                ]
            },
        ]
    }

    private static func calendarLeftAlone() -> [[String: Any]] {
        [
            calendarGroup("repeat", 3, [("Standup", "2026-11-27"), ("Pilates", nil)]),
            calendarGroup("guests", 1, [("Dinner with Kim", "2026-11-28")]),
            calendarGroup(
                "existing_at_start", 14,
                [("Dentist", "2026-12-03"), (calendarLongTitle, "2027-01-10"), ("", nil)]),
        ]
    }

    static func calendarPreview(fresh: Bool = false) -> [String: Any] {
        var effects: [[String: Any]] = [
            [
                "kind": "move", "todo_id": "0190f000-0000-7000-8000-00000000c012", "todo_number": 12,
                "title": "Call the plumber", "text": "Moves to Fri 27 Nov 17:00.",
            ],
            [
                "kind": "import", "todo_id": "0190f000-0000-7000-8000-00000000c013", "todo_number": NSNull(),
                "title": "Dentist", "text": "A new todo from the event on 3 Dec.",
            ],
        ]
        if fresh {
            effects.append([
                "kind": "delete", "todo_id": "0190f000-0000-7000-8000-00000000c014", "todo_number": 14,
                "title": calendarLongTitle, "text": "Deleted, because its event was removed.",
            ])
        }
        let other: Any = fresh ? NSNull() : ["count": 3, "newest": "2026-11-01T08:00:00+00:00"] as [String: Any]
        let limit: Any = fresh ? "12 todos would change at once" : NSNull()
        let previewId: String = fresh ? "preview-2" : "preview-1"
        let creates: Int = fresh ? 41 : 40
        let total: Int = fresh ? 12 : 2
        return [
            "id": previewId, "link_id": calendarLinkId, "creates": creates,
            "updates": 0, "removes": 0, "paired": 2,
            "effects": effects,
            "effects_total": total, "importable": 5, "left_alone": calendarLeftAlone(),
            "other_connection": other,
            "timezone": "Europe/Berlin", "zone_warning": "The calendar says Europe/London.", "shared_with": 2,
            "guard": limit,
        ]
    }

    static func calendarLink(_ state: String = "active", crowded: Int = 0) -> [String: Any] {
        let stopped = state == "held"
        let working = state == "active" || state == "paused"
        let long = crowded == 1
        let id = crowded > 1 ? "0190f000-0000-7000-8000-00000000cb0\(crowded)" : calendarLinkId
        let tag: Any = long ? "home/garden" : NSNull()
        let lastError: Any = crowded == 3 ? "The calendar server took too long to answer." : NSNull()
        var name: String = long ? "Todos and errands of the whole household, shared with the neighbours" : "Todos"
        var url: String = calendarUrl
        if crowded > 1 {
            name = "Todos \(crowded)"
            url += "\(crowded)/"
        }
        let listId: String = crowded == 2 ? todosGroceriesList : todosPersonalList
        let heldTitle: String = long ? calendarLongTitle : "Call the plumber"
        let waiting: Int = long ? 3 : 0
        return [
            "id": id, "account_id": calendarAccountId, "calendar_url": url,
            "calendar_name": name,
            "list_id": listId,
            "tag": tag,
            "options": ["keep_done": true, "on_deleted": "unschedule", "import_new": true],
            "state": state,
            "hold": stopped
                ? [
                    "reason": "guard", "message": "Eleven events disappeared at once, so nothing was written.",
                    "since": calendarNow, "preview": calendarPreview(),
                ] : NSNull(),
            "broken": state == "broken" ? "list_gone" : NSNull(),
            "counts": [
                "synced": state == "preview" ? 0 : 38, "held": working ? 1 : 0, "left_alone": working ? 18 : 0,
                "frozen": 6, "waiting": waiting,
            ],
            "held_pairs": working
                ? [
                    [
                        "uid": "pai-todos-aaaaaaaa", "todo_id": "0190f000-0000-7000-8000-00000000c012",
                        "todo_number": 12, "title": heldTitle, "reason": "repeat",
                        "lift": "Remove the repeat in the calendar.", "since": calendarNow,
                    ]
                ] : [[String: Any]](),
            "left_alone": working ? calendarLeftAlone() : [[String: Any]](),
            "closing_left": state == "closing" ? 140 : NSNull(),
            "session_id": "0190f000-0000-7000-8000-00000000cd01",
            "last_pass_at": state == "preview" ? NSNull() : "2026-11-26T07:29:20.000001+00:00",
            "last_ok_at": state == "preview" ? NSNull() : "2026-11-26T07:29:20.000001+00:00",
            "last_error": lastError,
            "created_at": calendarNow,
        ]
    }

    /// A running link whose capture was undone: the events stay, and each can be made a todo again.
    private static func calendarUndone(_ link: [String: Any]) -> [String: Any] {
        var link = link
        link["held_pairs"] = [[String: Any]]()
        link["left_alone"] = [
            calendarGroup("capture_undone", 2, [("Pick up the parcel", "2026-12-18"), ("Return the ladder", nil)]),
            calendarGroup("import_off", 1, [("Choir rehearsal", "2026-12-19")]),
        ]
        return link
    }

    /// A running link whose last good pass was a night ago: with the error the last try met, or
    /// with none (the sync itself did not run).
    private static func calendarStalled(_ link: [String: Any], failed: Bool) -> [String: Any] {
        var link = link
        link["stalled_since"] = "2026-11-25T21:30:00.000001+00:00"
        link["last_ok_at"] = "2026-11-25T19:30:00.000001+00:00"
        if failed { link["last_error"] = "The calendar server took too long to answer." }
        return link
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
        case "undone":
            accounts = [calendarAccount()]
            links = [calendarUndone(calendarLink("active"))]
        case "stalled", "stalled-quiet":
            accounts = [calendarAccount()]
            links = [calendarStalled(calendarLink("active"), failed: mode == "stalled")]
        case "crowded":
            accounts = [calendarAccount(crowded: true)]
            links = [
                calendarLink("active", crowded: 1), calendarLink("paused", crowded: 2),
                calendarLink("active", crowded: 3), calendarLink("preview", crowded: 4),
            ]
        default: break
        }
        return [
            "accounts": accounts, "links": links,
            "limits": ["accounts": 3, "links": 10, "calendar_items": 5000],
            "suggested_hosts": ["cloud.example.org"], "timezone": "Europe/Berlin",
        ]
    }

    private static func calendarChoice(
        _ name: String, items: Int?, shared: Int, writable: Bool = true, linked: Bool = false, tooLarge: Bool = false,
        todoEvents: Int = 0, url: String
    ) -> [String: Any] {
        [
            "url": url, "name": name, "color": NSNull(), "items": items as Any? ?? NSNull(), "shared_with": shared,
            "writable": writable, "holds_events": true, "linked": linked, "too_large": tooLarge,
            "todo_events": todoEvents,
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
        case ("POST", "/accounts"):
            if mode.hasSuffix("-refused") {
                return (400, calendarJSON(["error": "calendar_sign_in", "message": "The server refused the sign-in."]))
            }
            return ok(calendarAccount())
        case ("POST", "/links"): return ok(calendarLink("preview"))
        default: break
        }
        if tail.hasPrefix("/accounts/"), tail.hasSuffix("/calendars") {
            let earlier = mode.hasSuffix("-earlier")
            if method == "POST" {
                return ok(calendarChoice("Todos", items: 0, shared: 0, url: calendarUrl))
            }
            return ok([
                "calendars": [
                    calendarChoice(
                        "Personal", items: earlier ? 4 : 123, shared: 0, todoEvents: earlier ? 3 : 0,
                        url: "https://cloud.example.org/remote.php/dav/calendars/sam/personal/"),
                    calendarChoice(
                        "Family", items: nil, shared: 2,
                        url: "https://cloud.example.org/remote.php/dav/calendars/sam/family/"),
                    calendarChoice(
                        "Work (read-only)", items: 40, shared: 0, writable: false,
                        url: "https://cloud.example.org/remote.php/dav/calendars/sam/work/"),
                    calendarChoice(
                        "Archive", items: 6200, shared: 0, tooLarge: true,
                        url: "https://cloud.example.org/remote.php/dav/calendars/sam/archive/"),
                    calendarChoice(
                        "Old todos", items: 12, shared: 0, linked: true,
                        url: "https://cloud.example.org/remote.php/dav/calendars/sam/old/"),
                    calendarChoice(
                        "Birthdays, anniversaries and school holidays of everyone in both families", items: 1,
                        shared: 0, url: "https://cloud.example.org/remote.php/dav/calendars/sam/birthdays/"),
                ]
            ])
        }
        if tail.hasPrefix("/accounts/"), method == "PATCH" || method == "DELETE" { return ok(calendarAccount()) }
        guard tail.hasPrefix("/links/") else { return nil }
        let action = tail.split(separator: "/").dropFirst(2).first.map(String.init) ?? ""
        switch (method, action) {
        case ("POST", "preview"): return ok(calendarPreview(fresh: mode.hasSuffix("-stale")))
        case ("POST", "start") where mode.hasSuffix("-stale"):
            var moved = calendarPreview(fresh: true)
            moved["id"] = "preview-3"
            moved["creates"] = 44
            return (
                409,
                calendarJSON(["error": "preview_stale", "message": "The preview is out of date.", "preview": moved])
            )
        case ("POST", "start"), ("POST", "resolve"), ("POST", "sync"):
            return ok(["status": "ran", "link": calendarLink("active")])
        case ("PATCH", ""): return ok(calendarLink(mode == "connected" ? "paused" : "active"))
        case ("GET", "activity"):
            var extra: [[String: Any]] = []
            if mode == "crowded" {
                for index in 0..<6 {
                    let number: Int = 20 + index
                    let seq: Int = 4100 + index
                    let lineId: String = "0190f000-0000-7000-8000-00000000ce1\(index)"
                    let changeId: String = "0190f000-0000-7000-8000-00000000cf1\(index)"
                    let at: String = "2026-11-26T07:1\(index):00.000001+00:00"
                    var text: String = "Todo T-\(number) “Water the plants” moved to Sat 28 Nov in the calendar."
                    if index == 0 { text = "Todo T-20 “\(calendarLongTitle)” renamed in the calendar." }
                    var line: [String: Any] = [:]
                    line["id"] = lineId
                    line["at"] = at
                    line["kind"] = "rename"
                    line["todo_number"] = number
                    line["text"] = text
                    line["change_id"] = changeId
                    line["seq_before"] = seq
                    line["undone"] = false
                    extra.append(line)
                }
            }
            let standing: [[String: Any]] = [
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
            let lines: [[String: Any]] = extra + standing
            return ok(["lines": lines])
        case ("POST", "undo"): return ok(["changes": 6, "todos": 5, "removes_todos": 1, "result": NSNull()])
        case ("DELETE", ""): return ok(["removed": false, "events": 40, "link": NSNull()])
        default: return nil
        }
    }
}
