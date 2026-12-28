#if DEBUG

    import PAIKit
    import SwiftUI
    import UIKit

    // MARK: - Debug bridge

    extension TranscriptCollectionViewController {

        /// What `GET /transcript/landing` reports. Computed from the exact same calls this
        /// controller's own scroll and ring logic reads (`topVisibleRowId()`, `searchState`,
        /// `highlightedMessageId`) — never a shortcut invented for this route, per this repo's own
        /// rule that a debug endpoint must call the code the UI calls or it can report health while
        /// the screen is broken.
        struct LandingSnapshot: Encodable {
            let topVisibleRowId: Int?
            let contentOffsetY: Double
            let currentMessageId: Int?
            let highlightedMessageId: Int?
            let deepLinkLandedMessageId: Int?
            /// `edgeFollow.isPinned` — whether the next live event would carry the reader to the
            /// bottom. `nil` with no transcript on top.
            let isFollowingLiveEdge: Bool?
            /// Which of the two views is on screen, and what is loaded for it.
            var view: String?
            var loadedMessages: Int?
            var rows: Int?
        }

        func landingSnapshot() -> LandingSnapshot {
            LandingSnapshot(
                topVisibleRowId: topVisibleRowId(), contentOffsetY: Double(collectionView.contentOffset.y),
                currentMessageId: searchState.currentMessageId, highlightedMessageId: highlightedMessageId,
                deepLinkLandedMessageId: lastDeepLinkLandingId, isFollowingLiveEdge: edgeFollow.isPinned,
                view: shownView.rawValue, loadedMessages: store.messages[sessionID]?.count, rows: rows.count)
        }

        /// One row's laid-out height against the height the view actually draws to.
        ///
        /// The transcript places every row from an analytic height and never asks a cell its
        /// size, so a disagreement is invisible to every other check here and shows up only as
        /// the reader being dragged around — the failure the no-jump rule
        /// exists to rule out. `/markdown/measure` proves this for a markdown block; this proves
        /// it for a whole row, which is where the register's own chrome, the visual clamp and the
        /// trailer live.
        struct RowAgreement: Encodable {
            let messageId: Int
            let measured: Double
            let rendered: Double
            /// Zero is the only value that means the row is neither too short (content clips)
            /// nor wastefully tall.
            let delta: Double

            init(messageId: Int, measured: Double, rendered: Double) {
                self.messageId = messageId
                self.measured = measured
                self.rendered = rendered
                self.delta = measured - rendered
            }
        }

        /// Every loaded row, measured both ways. Reads the controller's own width, environment,
        /// cache and reveal state rather than values invented for this route — a report built
        /// from anything else could read healthy while the screen is wrong.
        func rowAgreementReport(limit: Int) -> [RowAgreement] {
            let width = measurementWidth()
            guard width > 0 else { return [] }
            let environment = currentEnvironment()
            let metrics = Self.layoutMetrics(for: environment)

            return rows.prefix(limit).compactMap { (row: TranscriptRow) -> RowAgreement? in
                if let line = workLine(row) {
                    return RowAgreement(
                        messageId: row.id, measured: row.height,
                        rendered: Self.drawnHeight(line.frame(width: width), width: width))
                }
                guard let message = row.message,
                    let measured = TranscriptRowLayout.height(
                        for: message, width: width, environment: environment,
                        isRevealed: revealResolver(forMessageId: row.id), measurer: measurer, cache: cache,
                        metrics: metrics, hasTimeSeparator: row.timeSeparator != nil,
                        itemDisplays: row.openItems)
                else { return nil }

                let content = TranscriptRowContent(
                    message: message,
                    cards: measuredCards(for: row),
                    metrics: metrics,
                    sessionID: sessionID,
                    apiClient: apiClient,
                    onToggleReveal: { _ in },
                    timeSeparator: row.timeSeparator
                )
                return RowAgreement(
                    messageId: row.id, measured: measured,
                    rendered: Self.drawnHeight(
                        content.frame(width: width).environment(store).environment(AppEnvironment.shared),
                        width: width))
            }
        }

        // MARK: - What only a running list can say about the two views

        /// Where a row's content stood on screen.
        struct Place: Encodable, Sendable {
            let view: String
            let row: Int?
            let offset: Double
            let isFollowing: Bool
            let loadedMessages: Int
            let rows: Int
        }

        /// One change of view and back, from one place.
        struct ThereAndBack: Encodable, Sendable {
            let from: Place
            let there: Place
            let back: Place
            /// The first message of the outgoing screen that the other view draws, and how far it moved;
            /// `nil` when only work was on screen.
            let keptMessage: Int?
            let keptMoved: Double?
            /// How far the row at the top of the screen is from where it was, after there and back.
            let backMoved: Double?
            /// The call itself, layout included, and until two frames later.
            let thereMs: Double
            let thereDrawnMs: Double
            let backMs: Double
        }

        /// Reading back through the whole session in the view on screen, page by page.
        struct ReadingBack: Encodable, Sendable {
            let pages: Int
            let seconds: Double
            /// The longest time without a frame while each page came in, first page first.
            let frameGapsMs: [Double]
            /// The furthest the row on screen moved while a page joined above it.
            let worstShift: Double
            let end: Place
        }

        /// Messages arriving one at a time.
        struct Arrivals: Encodable, Sendable {
            let count: Int
            let meanMs: Double
            let worstMs: Double
            /// The furthest the row at the top of the screen moved; 0 while following, where it has to.
            let worstShift: Double
            let distanceFromEnd: Double
            let end: Place
            let cost: PassCost
            let cellsOnScreen: Int
        }

        func place() -> Place {
            let top = topVisibleRowId()
            return Place(
                view: shownView.rawValue, row: top, offset: top.flatMap(placeOnScreen)?.offset ?? 0,
                isFollowing: edgeFollow.isPinned, loadedMessages: store.messages[sessionID]?.count ?? 0,
                rows: rows.count)
        }

        /// Scrolls as a finger does: through the delegate calls a drag makes.
        func readerScroll(to offset: CGFloat) {
            scrollViewWillBeginDragging(collectionView)
            collectionView.setContentOffset(CGPoint(x: 0, y: max(0, min(maxContentOffsetY(), offset))), animated: false)
            scrollViewDidEndDragging(collectionView, willDecelerate: false)
        }

        /// Waits until no page is on its way and the list has been drawn since.
        func settle() async {
            var quiet = 0
            for _ in 0..<600 where quiet < 6 {
                _ = await DebugFrames.next()
                let window = store.window(for: sessionID)
                quiet = isLoadingOlder || window.loadingOlder || window.loadingNewer ? 0 : quiet + 1
            }
        }

        func milliseconds(_ work: () -> Void) -> Double {
            let began = CACurrentMediaTime()
            work()
            return (CACurrentMediaTime() - began) * 1000
        }

        /// Changes the view and back from `count` places spread over what is loaded, and from the end.
        func thereAndBack(places count: Int) async -> [ThereAndBack] {
            var readings: [ThereAndBack] = []
            let first = shownView
            let other: TranscriptView = first == .everything ? .conversation : .everything
            for index in 0...count {
                if index == count {
                    jumpToLatestTapped()
                    try? await Task.sleep(for: .seconds(1))
                } else {
                    readerScroll(to: maxContentOffsetY() * (CGFloat(index) + 0.5) / CGFloat(count))
                }
                await settle()
                let from = place()
                let folded = conversation ?? Conversation(of: store.messages[sessionID] ?? [])
                let kept = readableRows().first { folded.isRow($0.messageId) }

                let thereMs = milliseconds { show(other) }
                let there = place()
                let keptMoved = kept.flatMap { kept in
                    placeOnScreen(ofRow: kept.messageId).map { $0.offset - kept.offset }
                }
                let began = CACurrentMediaTime()
                _ = await DebugFrames.next()
                _ = await DebugFrames.next()
                let drawnMs = thereMs + (CACurrentMediaTime() - began) * 1000
                await settle()

                let backMs = milliseconds { show(first) }
                let backMoved = from.row.flatMap { placeOnScreen(ofRow: $0) }.map { $0.offset - from.offset }
                readings.append(
                    ThereAndBack(
                        from: from, there: there, back: place(), keptMessage: kept?.messageId, keptMoved: keptMoved,
                        backMoved: backMoved, thereMs: thereMs, thereDrawnMs: drawnMs, backMs: backMs))
                await settle()
            }
            return readings
        }

        func readBack() async -> ReadingBack {
            let began = CACurrentMediaTime()
            var frameGaps: [Double] = []
            var worstShift = 0.0
            while store.window(for: sessionID).hasOlder, CACurrentMediaTime() - began < 50 {
                let loaded = store.messages[sessionID]?.count ?? 0
                let gaps = DebugFrames.Gaps()
                readerScroll(to: 0)
                let top = topVisibleRowId().flatMap(placeOnScreen)
                await settle()
                let gap = gaps.stop() * 1000
                if let top, let now = placeOnScreen(ofRow: top.messageId) {
                    worstShift = max(worstShift, abs(now.offset - top.offset))
                }
                if store.messages[sessionID]?.count == loaded { break }
                frameGaps.append(gap)
            }
            return ReadingBack(
                pages: frameGaps.count, seconds: CACurrentMediaTime() - began, frameGapsMs: frameGaps,
                worstShift: worstShift, end: place())
        }

        /// Delivers `count` messages the way the stream does, to a reader at the end or halfway up.
        /// `oneRun` keeps them all in the running turn's work, with no answer between.
        func receive(_ count: Int, atEnd: Bool, oneRun: Bool = false) async -> Arrivals {
            if atEnd {
                jumpToLatestTapped()
            } else {
                readerScroll(to: maxContentOffsetY() / 2)
            }
            try? await Task.sleep(for: .seconds(1))
            await settle()
            let top = topVisibleRowId().flatMap(placeOnScreen)
            var times: [Double] = []
            var worstShift = 0.0
            let arrivals = PaiFixtures.workdayArrivals(
                after: store.maxMessageId(for: sessionID) ?? 0, count: count, answerEvery: oneRun ? count * 4 : 12)
            passCost = PassCost()
            for message in arrivals {
                let event = SseBatchEvent(entries: [message], sessionTokens: nil)
                times.append(milliseconds { applySseBatch(event) })
                _ = await DebugFrames.next()
                _ = await DebugFrames.next()
                if !atEnd, let top, let now = placeOnScreen(ofRow: top.messageId) {
                    worstShift = max(worstShift, abs(now.offset - top.offset))
                }
            }
            let cost = passCost
            try? await Task.sleep(for: .seconds(1))
            return Arrivals(
                count: times.count, meanMs: times.reduce(0, +) / Double(max(times.count, 1)), worstMs: times.max() ?? 0,
                worstShift: worstShift, distanceFromEnd: Double(maxContentOffsetY() - collectionView.contentOffset.y),
                end: place(), cost: cost, cellsOnScreen: collectionView.indexPathsForVisibleItems.count)
        }

        /// Sent bubbles with and without a microphone, measured and drawn at every width a phone or a
        /// split window gives them: the microphone is an image inside the words, and where the two
        /// layouts break a line around it is what could differ.
        struct BubbleAgreement: Encodable, Sendable {
            let text: String
            let lineHeight: Double
            /// How tall one line of the words is drawn, beside what the measurer takes it for.
            let drawnLineHeight: Double
            let widths: Int
            let disagreeing: Int
            let worstDelta: Double
            let worstWidth: Double
            /// The most a bubble is drawn taller than measured, which cuts its last words: negative.
            let mostCut: Double
        }

        func bubbleAgreement() -> [BubbleAgreement] {
            let environment = currentEnvironment()
            let metrics = Self.layoutMetrics(for: environment)
            let long = "the hinge sits lower than the plan says and the door still scrapes when it rains"
            let marker = VoiceRecordingResult.sttPrefix
            return [
                long, marker + long, "Two things: \(marker)first \(long), and then \(marker)\(long)",
                "typed line\n\(marker)\(long)\n\(marker)yes",
                (1...12).map { "\(marker)part \($0)" }.joined(separator: " "), marker + "ok",
            ].map { (text: String) -> BubbleAgreement in
                let message = Message.pendingBubble(sessionId: sessionID, index: 0, text: text)
                var deltas: [(width: Double, delta: Double)] = []
                for width in stride(from: 240.0, through: 480.0, by: 3) {
                    let cards = TranscriptRowLayout.measure(
                        for: message, width: width, environment: environment, isRevealed: { _ in false },
                        measurer: measurer, cache: cache, metrics: metrics)
                    let measured = TranscriptRowLayout.height(of: cards, hasTimeSeparator: false, metrics: metrics)
                    let content = TranscriptRowContent(
                        message: message, cards: cards, metrics: metrics, sessionID: sessionID, apiClient: apiClient,
                        onToggleReveal: { _ in })
                    let drawn = Self.drawnHeight(
                        content.frame(width: width).environment(store).environment(AppEnvironment.shared), width: width)
                    deltas.append((width, (measured ?? 0) - drawn))
                }
                let worst = deltas.max { abs($0.delta) < abs($1.delta) }
                return BubbleAgreement(
                    text: String(text.prefix(40)), lineHeight: metrics.proseLineHeight,
                    drawnLineHeight: Self.drawnHeight(Text("ok").font(PaiTypography.body.font), width: 400),
                    widths: deltas.count,
                    disagreeing: deltas.count { abs($0.delta) > 1 }, worstDelta: worst?.delta ?? 0,
                    worstWidth: worst?.width ?? 0, mostCut: deltas.map(\.delta).min() ?? 0)
            }
        }

        /// The font size rows are measured in at every text size there is, beside the length the same number
        /// scales to: where they differ, a row measured by the length is not as tall as it is drawn.
        struct LineAgreement: Encodable, Sendable {
            let category: String
            let style: String
            let fontSize: Double
            let scaledLength: Double
        }

        func lineAgreement() -> [LineAgreement] {
            let styles: [(String, PaiTypography.Style, UIFont.TextStyle)] = [
                ("body", PaiTypography.body, .subheadline), ("code", PaiTypography.markdownCodeBlock, .subheadline),
                ("caption", PaiTypography.caption, .caption1), ("heading", PaiTypography.markdownHeading2, .title2),
            ]
            let categories: [UIContentSizeCategory] = [
                .extraSmall, .small, .medium, .large, .extraLarge, .extraExtraLarge, .extraExtraExtraLarge,
                .accessibilityMedium, .accessibilityLarge, .accessibilityExtraLarge, .accessibilityExtraExtraLarge,
                .accessibilityExtraExtraExtraLarge,
            ]
            return categories.flatMap { category in
                styles.map { name, style, textStyle in
                    LineAgreement(
                        category: category.rawValue, style: name, fontSize: Double(style.pointSize(for: category)),
                        scaledLength: Double(
                            UIFontMetrics(forTextStyle: textStyle).scaledValue(
                                for: style.pointSize,
                                compatibleWith: UITraitCollection(preferredContentSizeCategory: category))))
                }
            }
        }
    }

#endif
