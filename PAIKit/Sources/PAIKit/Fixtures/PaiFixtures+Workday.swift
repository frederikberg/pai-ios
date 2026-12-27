#if DEBUG

    import Foundation

    /// A session as long as a full working day: about 10,000 messages in 122 turns, most of them a
    /// question, a few steps and an answer, one with 2,400 tool calls and one with 450 between a
    /// question and its answer, ending in a turn still running. What a list does with a long
    /// conversation shows nowhere else: the ordinary corpus is 902 short messages without a run of
    /// work. Served instead of it under `-PaiFixtureTranscript workday`.
    extension PaiFixtures {

        /// Every message, oldest first, ids from 1. `nonisolated(unsafe)`: `Any` cannot be proven
        /// `Sendable`, and this is written once by its own initialization.
        static nonisolated(unsafe) let workday: [[String: Any]] = {
            var day = Workday()
            for turn in 0..<60 { day.addTurn(steps: Workday.shortTurns[turn % Workday.shortTurns.count]) }
            day.addTurn(steps: 2400)
            for turn in 0..<40 { day.addTurn(steps: Workday.shortTurns[(turn + 3) % Workday.shortTurns.count]) }
            day.addTurn(steps: 450)
            for turn in 0..<19 { day.addTurn(steps: Workday.shortTurns[(turn + 5) % Workday.shortTurns.count]) }
            day.addTurn(steps: 6, answered: false)
            return day.messages
        }()

        /// What a running turn delivers next: `count` messages after `id`, an answer among them every
        /// `answerEvery`.
        public static func workdayArrivals(after id: Int, count: Int, answerEvery: Int = 12) -> [Message] {
            var day = Workday(nextId: id + 1)
            while day.messages.count < count {
                for _ in 0..<answerEvery / 2 { day.addStep() }
                day.addAnswer()
            }
            return decoded(day.messages.prefix(count))
        }

        /// The running turn's answer and length after `id`, the next question, and the first steps of it.
        public static func workdayNextTurn(after id: Int, steps: Int) -> [Message] {
            var day = Workday(nextId: id + 1)
            day.addAnswer()
            day.addLength(seconds: 185)
            day.addTurn(steps: steps, answered: false)
            return decoded(day.messages[...])
        }

        private static func decoded(_ messages: ArraySlice<[String: Any]>) -> [Message] {
            messages.compactMap { fields in
                (try? JSONSerialization.data(withJSONObject: fields)).flatMap {
                    try? JSONDecoder().decode(Message.self, from: $0)
                }
            }
        }

        private struct Workday {
            static let shortTurns = [6, 14, 0, 31, 3, 9, 1, 22, 40, 12]

            private(set) var messages: [[String: Any]] = []
            private var nextId: Int
            private var turn = 0
            private var step = 0
            private var now = Date(timeIntervalSince1970: 1_798_264_800)

            init(nextId: Int = 1) { self.nextId = nextId }

            mutating func addTurn(steps: Int, answered: Bool = true) {
                turn += 1
                // A break every few turns, which is what a time above a row marks.
                now += turn.isMultiple(of: 5) ? 25 * 60 : 40
                add("user", ["content": question])
                let began = now
                for _ in 0..<steps { addStep() }
                guard answered else { return }
                addAnswer()
                addLength(seconds: Int(now.timeIntervalSince(began)))
            }

            mutating func addLength(seconds: Int) {
                add("system", ["subtype": "duration", "content": "\(seconds).0s"])
            }

            mutating func addStep() {
                step += 1
                if step.isMultiple(of: 4) {
                    add("assistant", ["thinking": "The hinge sits lower than the plan says: step \(step) checks it."])
                }
                let call = "call-\(nextId)"
                let (name, input, output) = tool
                let failed = step.isMultiple(of: 37)
                add("assistant", ["tool_calls": [["id": call, "name": name, "input": input] as [String: Any]]])
                add(
                    "tool_result",
                    [
                        "tool_result": [
                            "tool_use_id": call, "tool_name": name, "content": failed ? "no such door" : output,
                            "is_error": failed,
                        ] as [String: Any]
                    ])
            }

            mutating func addAnswer() { add("assistant", ["content": answer]) }

            private var tool: (String, [String: Any], String) {
                let file = "/work/shed/plans/part-\(step % 23).ts"
                switch step % 5 {
                case 0:
                    return (
                        "Edit",
                        [
                            "file_path": file, "old_string": "width = \(step)\nheight = 200",
                            "new_string": "width = \(step + 1)\nheight = 200\ndepth = 4",
                        ], "Updated \(file)"
                    )
                case 1:
                    let boards = (1...12).map { "\($0)\tboard \($0)" }
                    return ("Read", ["file_path": file], boards.joined(separator: "\n"))
                case 2: return ("Grep", ["pattern": "hinge", "path": "/work/shed"], "\(file):3: hinge")
                default:
                    return (
                        "Bash", ["command": "measure --door --part \(step % 23)"],
                        (0..<(step % 7 + 1)).map { "part \($0): 90 cm" }.joined(separator: "\n")
                    )
                }
            }

            private var question: String {
                switch turn % 4 {
                case 0:
                    """
                    stt-rec: Can you look at the shed door again, it still scrapes when it rains, and I would like \
                    to know whether planing it is enough or the frame has moved. This is question \(turn).
                    """
                case 1: "Is part \(turn) done?"
                case 2:
                    """
                    Two things for turn \(turn): stt-rec: first the hinge, and then stt-rec: the paint, which has \
                    to dry before Friday.
                    """
                default:
                    """
                    Please check the measurements in the plan against the ones on the door.

                    The plan is from spring, so some of them are out of date. Turn \(turn).
                    """
                }
            }

            private var answer: String {
                switch (turn + messages.count) % 4 {
                case 0: "Done, part \(turn) fits."
                case 1:
                    """
                    **The frame has not moved.** The door is 4 mm wider than in spring, so planing it is enough.

                    - Plane the lower edge by 3 mm
                    - Oil the hinge
                    - Paint it once it is dry

                    Turn \(turn) is finished with that.
                    """
                case 2:
                    """
                    The measurements agree except for two:

                    | Part | Plan | Door |
                    |---|---|---|
                    | Width | 90 cm | 90.4 cm |
                    | Hinge | 20 cm | 18 cm |

                    I corrected the plan for turn \(turn).
                    """
                default:
                    """
                    Here is what I ran:

                    ```bash
                    measure --door --all
                    plane --edge lower --by 3mm
                    ```

                    It took two passes. The wood was damp at the bottom, which is why the door scrapes after rain \
                    and not on a dry day, and it will do so again next autumn unless the edge is sealed. Turn \(turn).
                    """
                }
            }

            private mutating func add(_ type: String, _ fields: [String: Any]) {
                now += 3
                messages.append(
                    [
                        "id": nextId, "session_id": PaiFixtureLaunch.sessionID, "type": type,
                        "timestamp": now.ISO8601Format(),
                    ].merging(fields) { $1 })
                nextId += 1
            }
        }
    }

#endif
