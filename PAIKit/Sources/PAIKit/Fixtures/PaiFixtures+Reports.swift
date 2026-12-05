import Foundation

/// The Reports app: a list with one Session report and one PAI report, the detail of the Session
/// report with a decision (the fixture session's D3, a real card) and a could-act item, the open
/// could-act items, and a page that speaks the host protocol (`ReportProtocol`): it asks for
/// `init`, draws each item's state from `init` and `items`, and posts `pick`, `act` and `vote`, so
/// the screenshot workflow photographs the web view and the bridge works end to end. Its session
/// is the fixture session, so the composer is there.
extension PaiFixtures {

    /// The report every fixture report route answers under, whatever id is asked for.
    public static let reportFixtureID = "5d3f7b20-0000-4a6e-9c1d-7e5a2b6f0d77"

    private static let sessionReportRow = #"""
        "id": "5d3f7b20-0000-4a6e-9c1d-7e5a2b6f0d77",
        "title": "Launch plan: three decisions",
        "session_id": "305df4d3-1554-4fc3-be04-39a354a9e619",
        "session_title": "Launch planning",
        "owner": {"kind": "session", "session_id": "305df4d3-1554-4fc3-be04-39a354a9e619",
                  "session_title": "Launch planning", "session_state": "ready", "task_name": null,
                  "last_activity_at": "2026-11-26T18:45:00+00:00"},
        "writer_session_id": "305df4d3-1554-4fc3-be04-39a354a9e619",
        "writer_session_title": "Launch planning",
        "archived": false,
        "url": "https://pai.example.invalid/apps/reports/5d3f7b20-0000-4a6e-9c1d-7e5a2b6f0d77",
        "answers": {},
        "decisions": {"answered": 0, "total": 1},
        "created_at": "2026-11-26T18:30:00+00:00",
        "updated_at": "2026-11-26T18:45:00+00:00",
        "kind": "session", "format": "content", "slug": null, "family": null,
        "summary": "Which rollout, and whether to warm the cache first.",
        "version": 1, "unread": true, "read_at": null, "read_minutes": 3,
        "open_items": {"decisions": 1, "acts": 1}
        """#

    public static let dynamicReports = #"""
        {
          "reports": [
            {
        """# + sessionReportRow + #"""
                },
                {
                  "id": "5d3f7b20-0000-4a6e-9c1d-7e5a2b6f0d78",
                  "title": "Security digest",
                  "session_id": null,
                  "session_title": null,
                  "owner": {"kind": "none", "session_id": null, "session_title": null, "session_state": null,
                            "task_name": null, "last_activity_at": null},
                  "writer_session_id": null, "writer_session_title": null, "archived": false,
                  "url": "https://pai.example.invalid/apps/reports/5d3f7b20-0000-4a6e-9c1d-7e5a2b6f0d78",
                  "answers": {},
                  "decisions": {"answered": 0, "total": 0},
                  "created_at": "2026-11-20T09:00:00+00:00",
                  "updated_at": "2026-11-20T09:00:00+00:00",
                  "kind": "pai", "format": "markdown", "slug": "security-digest", "family": "security",
                  "summary": "Two advisories touch your setup; one is already patched.",
                  "version": 1, "unread": false, "read_at": "2026-11-20T10:00:00+00:00", "read_minutes": 6,
                  "open_items": {"decisions": 0, "acts": 0}
                }
              ],
              "facets": {
                "unread": 1, "archived": 0,
                "kinds": {"session": 1, "pai": 1},
                "families": [{"family": "security", "total": 1, "unread": 0}]
              }
            }
            """#

    private static let actItem = #"""
        {
          "key": "warm-cache", "kind": "act", "title": "Warm the build cache before the rollout",
          "detail": "A cold cache doubles the first build.", "options": null, "blocks": false,
          "state": "open", "pick": null, "other": false, "vote": 0, "decision": null, "todo_id": null,
          "present": true, "updated_at": "2026-11-26T18:45:00+00:00"
        }
        """#

    public static let dynamicReportDetail = #"""
        {
          "report": {
        """# + sessionReportRow + #"""
            ,
                "seen": null,
                "items": [
                  {
                    "key": "rollout", "kind": "decision", "title": "Merge the release branch and tag it",
                    "detail": "", "options": null, "blocks": true, "state": "open", "pick": null, "other": false,
                    "vote": 0, "todo_id": null, "present": true, "updated_at": "2026-11-26T18:45:00+00:00",
                    "decision": {
                      "id": "7c1f0c3e-52b1-4b3a-9a60-0c2b6f1d8a01",
                      "session_id": "305df4d3-1554-4fc3-be04-39a354a9e619",
                      "session_title": "Fixture session", "number": 3,
                      "title": "Merge the release branch and tag it", "context": "", "recommendation": "yes",
                      "options": ["yes", "no"], "blocks": true, "state": "open", "answer": null,
                      "created_at": "2026-09-01T08:15:00.506812+00:00",
                      "updated_at": "2026-09-01T08:15:00.506812+00:00", "resolved_at": null,
                      "report_id": "5d3f7b20-0000-4a6e-9c1d-7e5a2b6f0d77", "report_title": "Launch plan: three decisions"
                    }
                  },
            """# + actItem + #"""
                ]
              }
            }
            """#

    public static let openReportItems = #"""
        {
          "items": [
            {
              "report": {
                "id": "5d3f7b20-0000-4a6e-9c1d-7e5a2b6f0d77", "title": "Launch plan: three decisions",
                "kind": "session", "slug": null, "created_at": "2026-11-26T18:30:00+00:00",
                "url": "https://pai.example.invalid/apps/reports/5d3f7b20-0000-4a6e-9c1d-7e5a2b6f0d77",
                "session_id": "305df4d3-1554-4fc3-be04-39a354a9e619"
              },
              "item":
        """# + actItem + #"""
                }
              ]
            }
            """#

    private static let fixtureOwner = #"""
        {"kind": "session", "session_id": "305df4d3-1554-4fc3-be04-39a354a9e619",
         "session_title": "Launch planning", "session_state": "ready", "task_name": null,
         "last_activity_at": "2026-11-26T18:45:00+00:00"}
        """#

    private static let fixtureItemReport = #"""
        {"id": "5d3f7b20-0000-4a6e-9c1d-7e5a2b6f0d77", "title": "Launch plan: three decisions",
         "created_at": "2026-11-26T18:30:00+00:00"}
        """#

    /// `GET /api/open-items`: the report's decision (D3) and suggestion (S4), both owned by the
    /// fixture session.
    public static let openItems = #"""
        {
          "items": [
            {"id": "7c1f0c3e-52b1-4b3a-9a60-0c2b6f1d8a01", "kind": "decision", "label": "D3", "number": 3,
             "title": "Merge the release branch and tag it", "context": "Tagging ships it.",
             "recommendation": "yes", "options": ["yes", "no"], "blocks": true, "state": "open",
             "answer": null, "pick": null, "picked_at": null, "todo_id": null,
             "owner": 
        """# + fixtureOwner + #"""
            , "report":
        """# + fixtureItemReport + #"""
            , "report_key": "rollout", "moved_to": null, "message_id": null, "message_position": null,
             "created_at": "2026-11-26T18:30:00+00:00", "updated_at": "2026-11-26T18:45:00+00:00",
             "resolved_at": null},
            {"id": "7c1f0c3e-52b1-4b3a-9a60-0c2b6f1d8a02", "kind": "act", "label": "S4", "number": 4,
             "title": "Warm the build cache before the rollout", "context": "A cold cache doubles the first build.",
             "recommendation": "Do it", "options": ["Do it"], "blocks": false, "state": "open",
             "answer": null, "pick": null, "picked_at": null, "todo_id": null,
             "owner":
        """# + fixtureOwner + #"""
            , "report":
        """# + fixtureItemReport + #"""
            , "report_key": "warm-cache", "moved_to": null, "message_id": null, "message_position": null,
             "created_at": "2026-11-26T18:30:00+00:00", "updated_at": "2026-11-26T18:45:00+00:00",
             "resolved_at": null}
          ],
          "counts": {"decisions": 1, "acts": 1}
        }
        """#

    public static let reportItemWritten = #"{"item": "# + actItem + "}"

    public static let reportContinuation = #"""
        {"working_dir": "/home/fixture/launch", "text": "Continuing the report \"Launch plan: three decisions\"."}
        """#

    /// What `GET .../page` serves: a small stand-in for the report kit.
    public static let dynamicReportPage = #"""
        <!doctype html>
        <html><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
        <title>Launch plan: three decisions</title>
        <style>
          body { font: 16px -apple-system, sans-serif; margin: 16px; color: #1c2430; }
          .card { border: 1px solid #c7d0dc; border-radius: 10px; padding: 12px; margin: 12px 0; }
          .card.picked { border-color: #d39b1c; background: #fdf4e1; }
          .card.answered { border-color: #2f9d5a; background: #e6f6ec; }
          button { font: inherit; padding: 8px 12px; border-radius: 8px; border: 1px solid #c7d0dc; background: #fff; margin: 4px 4px 0 0; }
          .state { font-size: 13px; color: #6b7686; margin-top: 6px; }
        </style></head>
        <body>
          <h1>Launch plan</h1>
          <div class="card" id="rollout"><b>D3</b> Merge the release branch and tag it<br>
            <button data-answer="yes">yes</button><button data-answer="no">no</button>
            <div class="state"></div></div>
          <div class="card" id="warm-cache"><b>You could</b> Warm the build cache before the rollout<br>
            <button data-answer="do it">Do it</button><button data-act="todo">Todo</button><button data-act="dismiss">Dismiss</button>
            <div class="state"></div></div>
          <script>
            function post(m) {
              m.protocol = 'pai-report'; m.version = 2;
              window.webkit.messageHandlers.paiReport.postMessage(JSON.stringify(m));
            }
            var items = {};
            function draw() {
              Object.keys(items).forEach(function (key) {
                var el = document.getElementById(key); if (!el) return;
                var s = items[key];
                el.className = 'card ' + (s.pick ? 'picked' : s.state);
                el.querySelector('.state').textContent = s.pick ? (s.in_message ? 'In your message: ' : 'Picked: ') + s.pick
                  : s.state === 'answered' ? 'Answered: ' + s.answer : s.state;
              });
            }
            document.querySelectorAll('[data-answer]').forEach(function (b) {
              b.onclick = function () {
                var key = b.closest('.card').id, s = items[key] || {};
                post({type: 'pick', key: key, answer: s.pick === b.dataset.answer ? null : b.dataset.answer});
              };
            });
            document.querySelectorAll('[data-act]').forEach(function (b) {
              b.onclick = function () { post({type: 'act', key: b.closest('.card').id, action: b.dataset.act, note: null}); };
            });
            window.addEventListener('message', function (e) {
              var m = e.data;
              if (e.source !== window || !m || m.protocol !== 'pai-report' || m.version !== 2) return;
              if (m.type === 'init' || m.type === 'items') { items = m.items || {}; draw(); }
              if (m.type === 'init') post({type: 'blocks', blocks: ['a1', 'b2', 'c3']});
            });
            post({type: 'ready'});
          </script>
        </body></html>
        """#
}
