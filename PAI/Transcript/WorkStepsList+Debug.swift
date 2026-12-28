#if DEBUG

    import PAIKit
    import SwiftUI
    import UIKit

    // MARK: - Debug bridge

    extension WorkStepsController {

        /// The list of steps as it stands on screen.
        struct Reading: Encodable, Sendable {
            let entries: Int
            /// Rows laid out, which is fewer in a long run.
            let laidOut: Int
            let firstRow: Int?
            let topRow: Int?
            let topOffset: Double
            let distanceFromEnd: Double
            let isFollowing: Bool
            /// How far below the top of the list what a search or a link led to stands.
            let heldAt: Double?
            /// Where the list stands in the window.
            let y: Double
            let height: Double
            let width: Double
        }

        func reading() -> Reading {
            let top = topVisibleRowId()
            let frame = view.convert(view.bounds, to: nil)
            return Reading(
                entries: shown?.content.entries.count ?? 0, laidOut: rows.count, firstRow: rows.first?.id, topRow: top,
                topOffset: top.flatMap(placeOnScreen)?.offset ?? 0,
                distanceFromEnd: Double(maxContentOffsetY() - collectionView.contentOffset.y),
                isFollowing: edgeFollow.isPinned,
                heldAt: held.flatMap(offset(of:)).map { Double($0 - collectionView.contentOffset.y) },
                y: Double(frame.minY), height: Double(frame.height),
                width: Double(frame.width))
        }

        /// Scrolls as a finger does: through the delegate calls a drag makes.
        func readerScroll(to offset: CGFloat) {
            scrollViewWillBeginDragging(collectionView)
            collectionView.setContentOffset(
                CGPoint(x: 0, y: max(0, min(maxContentOffsetY(), offset))), animated: false)
            scrollViewDidEndDragging(collectionView, willDecelerate: false)
        }

        /// Reading through the steps by most of a screen at a time.
        struct Walk: Encodable, Sendable {
            let moves: Int
            let worstGapMs: Double
            /// The furthest the row at the top moved after a move of the reader had ended.
            let worstShift: Double
            let laidOut: Int
            let end: Reading
        }

        func walk(moves: Int, down: Bool) async -> Walk {
            var worstGap = 0.0
            var worstShift = 0.0
            var made = 0
            for _ in 0..<moves {
                let from = collectionView.contentOffset.y
                let gaps = DebugFrames.Gaps()
                readerScroll(to: from + (down ? 1 : -1) * view.bounds.height * 0.8)
                let top = topVisibleRowId().flatMap(placeOnScreen)
                for _ in 0..<8 { _ = await DebugFrames.next() }
                worstGap = max(worstGap, gaps.stop() * 1000)
                if let top, let now = placeOnScreen(ofRow: top.messageId) {
                    worstShift = max(worstShift, abs(now.offset - top.offset))
                }
                made += 1
                if collectionView.contentOffset.y == from { break }
            }
            return Walk(
                moves: made, worstGapMs: worstGap, worstShift: worstShift, laidOut: rows.count, end: reading())
        }

        func rowAgreementReport() -> [TranscriptCollectionViewController.RowAgreement] {
            let width = measurementWidth()
            guard width > 0 else { return [] }
            return rows.compactMap { (row: TranscriptRow) -> TranscriptCollectionViewController.RowAgreement? in
                guard let content = self.content(of: row) else { return nil }
                return TranscriptCollectionViewController.RowAgreement(
                    messageId: row.id, measured: row.height,
                    rendered: Self.drawnHeight(
                        content.frame(width: width).environment(store).environment(AppEnvironment.shared),
                        width: width))
            }
        }
    }

    extension TranscriptCollectionViewController {

        /// The steps and the conversation behind them, after a step of the bridge.
        struct StepsReading: Encodable, Sendable {
            let isOpen: Bool
            let lines: [Int]
            let steps: Int
            let isOnward: Bool
            let isEnded: Bool
            let ending: String?
            let latestLine: Int?
            let isLooking: Bool
            let list: WorkStepsController.Reading?
            let conversation: Place
            /// How far the conversation moved since before the step: the line of the steps where it is on
            /// screen, otherwise the row at the top. `nil` at the end of a list that took another width, which
            /// stays at its end.
            let conversationMoved: Double?
            /// Until two frames after the step, and the longest time without a frame while it settled.
            let ms: Double
            let worstGapMs: Double
        }

        private var stepsList: WorkStepsController? { steps.isOpen ? WorkStepsController.current : nil }

        /// Does `work` and reads both lists before and after.
        func stepsReading(after work: () async -> Void) async -> StepsReading {
            let before = place()
            let width = measurementWidth()
            let wasFollowing = edgeFollow.isPinned
            let linesBefore = steps.openLines
            let stood = readableRows()
            let gaps = DebugFrames.Gaps()
            let began = CACurrentMediaTime()
            await work()
            for _ in 0..<2 { _ = await DebugFrames.next() }
            let ms = (CACurrentMediaTime() - began) * 1000
            try? await Task.sleep(for: .milliseconds(700))
            let after = place()
            let lines = steps.openLines.isEmpty ? linesBefore : steps.openLines
            let held = stood.first { lines.contains($0.messageId) }
            var moved = (held?.messageId ?? before.row).flatMap { placeOnScreen(ofRow: $0) }
                .map { $0.offset - (held?.offset ?? before.offset) }
            if measurementWidth() != width, wasFollowing, edgeFollow.isPinned { moved = nil }
            let shown = steps.steps
            return StepsReading(
                isOpen: steps.isOpen, lines: shown?.content.lineIds ?? [], steps: shown?.summary.steps ?? 0,
                isOnward: shown?.isOnward ?? false, isEnded: shown?.content.isEnded ?? false, ending: shown?.ending,
                latestLine: shown?.latestLine, isLooking: steps.look != nil, list: stepsList?.reading(),
                conversation: after, conversationMoved: moved, ms: ms, worstGapMs: gaps.stop() * 1000)
        }

        /// The lines there are, first to last, and the one with the most messages.
        private var lines: [(id: Int, count: Int)] {
            rows.compactMap { row in
                if case .work(let messages, _) = row.content { (row.id, messages.count) } else { nil }
            }
        }

        /// `line` counts from the end; `longest` takes the line with the most messages instead.
        func pressLine(_ line: Int, longest: Bool) {
            let lines = lines
            let id = longest ? lines.max { $0.count < $1.count }?.id : lines.dropLast(line).last?.id
            if let id { press(id) }
        }

        /// What arriving messages do to the steps and to the conversation behind them.
        struct StepsArrivals: Encodable, Sendable {
            let count: Int
            let meanMs: Double
            let worstMs: Double
            let worstGapMs: Double
            /// The furthest the row at the top of the steps moved; 0 while they are followed, where it has to.
            let worstShift: Double
            /// The same of the conversation, read while it does not follow either.
            let conversationShift: Double
            let steps: StepsReading
        }

        func receiveWithSteps(_ messages: [Message]) async -> StepsArrivals {
            let gaps = DebugFrames.Gaps()
            var times: [Double] = []
            var worstShift = 0.0
            var conversationShift = 0.0
            let conversationTop = edgeFollow.isPinned ? nil : topVisibleRowId().flatMap(placeOnScreen)
            for message in messages {
                let list = stepsList
                let top =
                    list?.edgeFollow.isPinned == false
                    ? list?.topVisibleRowId().flatMap { list?.placeOnScreen(ofRow: $0) } : nil
                let began = CACurrentMediaTime()
                applySseBatch(SseBatchEvent(entries: [message], sessionTokens: nil))
                times.append((CACurrentMediaTime() - began) * 1000)
                for _ in 0..<4 { _ = await DebugFrames.next() }
                if let top, let now = list?.placeOnScreen(ofRow: top.messageId) {
                    worstShift = max(worstShift, abs(now.offset - top.offset))
                }
                if let conversationTop, let now = placeOnScreen(ofRow: conversationTop.messageId) {
                    conversationShift = max(conversationShift, abs(now.offset - conversationTop.offset))
                }
            }
            let gap = gaps.stop() * 1000
            return StepsArrivals(
                count: times.count, meanMs: times.reduce(0, +) / Double(max(times.count, 1)), worstMs: times.max() ?? 0,
                worstGapMs: gap, worstShift: worstShift, conversationShift: conversationShift,
                steps: await stepsReading {})
        }

        /// The bridge's `POST /transcript/steps`: `do` says what to do through the calls the screen makes.
        func stepsProbe(_ step: String, count: Int, query: [String: String]) async -> DebugRouter.Response? {
            let newest = store.maxMessageId(for: sessionID) ?? 0
            switch step {
            case "state": return .encoding(await stepsReading {})
            case "press":
                let line = query["line"] ?? "0"
                return .encoding(await stepsReading { pressLine(Int(line) ?? 0, longest: line == "longest") })
            case "close": return .encoding(await stepsReading { steps.close() })
            case "latest": return .encoding(await stepsReading { steps.followLatest() })
            case "in-place": return .encoding(await stepsReading { steps.showInPlace() })
            case "back": return .encoding(await stepsReading { steps.endLook() })
            case "scroll":
                let to = query["to"].flatMap(Double.init) ?? 0.5
                return .encoding(
                    await stepsReading {
                        if let list = stepsList { list.readerScroll(to: list.maxContentOffsetY() * CGFloat(to)) }
                    })
            case "walk": return .encoding(await stepsList?.walk(moves: count, down: query["to"] != "up"))
            case "rows": return .encoding(stepsList?.rowAgreementReport() ?? [])
            case "receive":
                return .encoding(
                    await receiveWithSteps(PaiFixtures.workdayArrivals(after: newest, count: count, answerEvery: count))
                )
            case "next-turn":
                return .encoding(await receiveWithSteps(PaiFixtures.workdayNextTurn(after: newest, steps: count)))
            case "turn":
                let fields = #"{"status":"active","display_state":"\#(query["to"] ?? "blocked")"}"#
                guard let event = try? JSONDecoder().decode(SseStatusEvent.self, from: Data(fields.utf8)) else {
                    return nil
                }
                return .encoding(await stepsReading { store.applySseStatus(sessionId: sessionID, event: event) })
            default: return nil
            }
        }

        /// `-PaiFixtureLive`: turns go on by themselves, a message at a time, for whoever has a finger on
        /// the screen meanwhile.
        func deliverLiveTurns() {
            guard PaiFixtureLaunch.deliversLiveTurns() else { return }
            Task { [weak self] in
                while let self {
                    let newest = self.store.maxMessageId(for: self.sessionID) ?? 0
                    let turn =
                        PaiFixtures.workdayArrivals(after: newest, count: 24, answerEvery: 400)
                        + PaiFixtures.workdayNextTurn(after: newest + 24, steps: 2)
                    for message in turn {
                        try? await Task.sleep(for: .milliseconds(700))
                        self.applySseBatch(SseBatchEvent(entries: [message], sessionTokens: nil))
                    }
                }
            }
        }
    }

    extension TranscriptListController {
        /// How tall `view` lays itself out at `width`.
        static func drawnHeight(_ view: some View, width: Double) -> Double {
            let size = CGSize(width: width, height: .greatestFiniteMagnitude)
            return Double(UIHostingController(rootView: view).sizeThatFits(in: size).height)
        }
    }

#endif
