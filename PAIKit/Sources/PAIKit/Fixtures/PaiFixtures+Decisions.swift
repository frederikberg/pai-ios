import Foundation

extension PaiFixtures {

    /// `GET /api/open-items?owner=<session>&state=all` — the fixture session's items in every
    /// state: D1 answered, and the open D3 and S4 of ``openItems`` (the same ids, so a pick in the
    /// pin shows in the reply). The transcript draws a closed line where a reply embeds D1 and the
    /// open item card where one embeds D3 or S4.
    public static let sessionOpenItems = #"""
        {
          "items": [
            {"id": "5b0e3a91-0d3c-4f7a-9c1e-8a2f4b6d1c03", "kind": "decision", "label": "D1", "number": 1,
             "title": "Keep the fixture corpus in the package", "context": "",
             "recommendation": "yes", "options": ["yes", "no"], "blocks": false, "state": "answered",
             "answer": "yes", "pick": null, "picked_at": null, "todo_id": null,
             "owner": {"kind": "session", "session_id": "305df4d3-1554-4fc3-be04-39a354a9e619",
                       "session_title": "Launch planning", "session_state": "ready", "task_name": null,
                       "last_activity_at": "2026-11-26T18:45:00+00:00"},
             "report": null, "report_key": null, "moved_to": null, "message_id": null, "message_position": null,
             "created_at": "2026-08-29T07:10:00+00:00", "updated_at": "2026-08-29T07:40:12+00:00",
             "resolved_at": "2026-08-29T07:40:12+00:00"},
            {"id": "7c1f0c3e-52b1-4b3a-9a60-0c2b6f1d8a01", "kind": "decision", "label": "D3", "number": 3,
             "title": "Merge the release branch and tag it", "context": "Tagging ships it.",
             "recommendation": "yes", "options": ["yes", "no"], "blocks": true, "state": "open",
             "answer": null, "pick": null, "picked_at": null, "todo_id": null,
             "owner": {"kind": "session", "session_id": "305df4d3-1554-4fc3-be04-39a354a9e619",
                       "session_title": "Launch planning", "session_state": "ready", "task_name": null,
                       "last_activity_at": "2026-11-26T18:45:00+00:00"},
             "report": null, "report_key": null, "moved_to": null, "message_id": null, "message_position": null,
             "created_at": "2026-11-26T18:30:00+00:00", "updated_at": "2026-11-26T18:45:00+00:00",
             "resolved_at": null},
            {"id": "7c1f0c3e-52b1-4b3a-9a60-0c2b6f1d8a02", "kind": "act", "label": "S4", "number": 4,
             "title": "Warm the build cache before the rollout", "context": "A cold cache doubles the first build.",
             "recommendation": "Do it", "options": ["Do it"], "blocks": false, "state": "open",
             "answer": null, "pick": null, "picked_at": null, "todo_id": null,
             "owner": {"kind": "session", "session_id": "305df4d3-1554-4fc3-be04-39a354a9e619",
                       "session_title": "Launch planning", "session_state": "ready", "task_name": null,
                       "last_activity_at": "2026-11-26T18:45:00+00:00"},
             "report": null, "report_key": null, "moved_to": null, "message_id": null, "message_position": null,
             "created_at": "2026-11-26T18:30:00+00:00", "updated_at": "2026-11-26T18:45:00+00:00",
             "resolved_at": null}
          ],
          "counts": {"decisions": 1, "acts": 1}
        }
        """#
}
