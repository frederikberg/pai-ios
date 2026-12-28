#if DEBUG

    import PAIKit
    import SwiftUI
    import UIKit

    // MARK: - Debug bridge: the cells on screen, and changes of view as the screen makes them

    /// What the passes over a list's rows cost since it was last reset: making and measuring the rows,
    /// applying them, and how many cells that were there already were drawn again, on screen or kept ready
    /// beside it, and how many of those although their row had not changed.
    struct PassCost: Encodable, Sendable {
        var passes = 0
        var buildMs = 0.0
        var applyMs = 0.0
        var redrawn = 0
        var redrawnAsTheyWere = 0
    }

    extension TranscriptCollectionViewController {

        /// A cell the list holds beside the row it stands for. A cell is drawn when it is made and when it
        /// is asked to draw again; a row that changed without either shows what it held before.
        struct CellReading: Encodable, Sendable {
            let rowId: Int
            let kind: String
            let isOnScreen: Bool
            /// The row it was last drawn from is the row as it is now.
            let isCurrent: Bool
            let rowHeight: Double
            let cellHeight: Double
            /// How tall what the cell holds lays itself out at the cell's width.
            let fittedHeight: Double
            /// Below the top of the list.
            let y: Double
            /// What a line says by the row it stands for.
            let words: String?
        }

        /// The cells on screen, and those the list keeps ready around it.
        func cellReadings() -> [CellReading] {
            let onScreen = Set(collectionView.indexPathsForVisibleItems)
            guard let first = onScreen.map(\.item).min(), let last = onScreen.map(\.item).max() else { return [] }
            let near: [Int] = Array(max(0, first - 60)...(last + 60)).filter { rows.indices.contains($0) }
            return near.compactMap { (item: Int) -> CellReading? in
                let path = IndexPath(item: item, section: 0)
                guard let cell = collectionView.cellForItem(at: path) else { return nil }
                let row: TranscriptRow = rows[item]
                let fitted: CGSize = cell.contentView.systemLayoutSizeFitting(
                    CGSize(width: cell.bounds.width, height: UIView.layoutFittingCompressedSize.height),
                    withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel)
                var words: String?
                if case .work(let messages, let state) = row.content {
                    words = state.spoken(WorkSummary(of: messages))
                }
                return CellReading(
                    rowId: row.id, kind: words == nil ? "message" : "line", isOnScreen: onScreen.contains(path),
                    isCurrent: drawnRows[ObjectIdentifier(cell)] == row, rowHeight: row.height,
                    cellHeight: Double(cell.bounds.height), fittedHeight: Double(fitted.height),
                    y: Double(cell.frame.minY - collectionView.contentOffset.y), words: words)
            }
        }

        struct Growth: Encodable, Sendable {
            let count: Int
            let ms: Double
            let end: Place
        }

        /// The running turn does `count` messages of work at once.
        func grow(by count: Int) async -> Growth {
            let arrivals = PaiFixtures.workdayArrivals(
                after: store.maxMessageId(for: sessionID) ?? 0, count: count, answerEvery: count * 4)
            let ms = milliseconds { applySseBatch(SseBatchEvent(entries: arrivals, sessionTokens: nil)) }
            await settle()
            return Growth(count: arrivals.count, ms: ms, end: place())
        }

        // MARK: - The view changed by the screen

        /// One change of view and back, made through what the screen is drawn from, so everything the
        /// screen changes with it changes too: on a wide iPad the list also takes another width.
        struct ScreenSwitch: Encodable, Sendable {
            let from: Place
            let there: Place
            let back: Place
            let width: Double
            let widthThere: Double
            let widthBack: Double
            /// How tall the list is, which is what the composer leaves it.
            let height: Double
            let heightBack: Double
            /// How far the message moved that the other view is to keep in its place; 0 where it has none.
            let keptMessage: Int?
            let keptMoved: Double
            /// How far the row at the top of the screen is from where it was after there and back.
            let backMoved: Double
            let endDistanceThere: Double
            let endDistanceBack: Double
        }

        /// Changes the view and back from `count` places spread over what is loaded and from the end:
        /// by the setting, or by a look at the full view from the steps of a line. `scrolling` reads on
        /// in the view changed to before the way back.
        func switchByScreen(places count: Int, looking: Bool, scrolling: Bool) async -> [ScreenSwitch] {
            var readings: [ScreenSwitch] = []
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
                if looking {
                    guard let line = lineOnScreen else { continue }
                    steps.open(line)
                    try? await Task.sleep(for: .milliseconds(600))
                }
                let from = place()
                let width = measurementWidth()
                let height = Double(collectionView.bounds.height)
                let folded = conversation ?? Conversation(of: store.messages[sessionID] ?? [])
                let kept = looking || from.isFollowing ? nil : readableRows().first { folded.isRow($0.messageId) }

                if looking {
                    steps.showInPlace()
                    await screenShows(other)
                } else {
                    await setBySetting(other)
                }
                let there = place()
                let widthThere = measurementWidth()
                let endThere = distanceFromEnd
                let keptMoved = kept.map { moved($0) } ?? 0
                // Only a look keeps the way back through the reader's own scrolling.
                if looking, scrolling {
                    readerScroll(to: collectionView.contentOffset.y - 700)
                    await settle()
                }

                if looking {
                    steps.endLook()
                    await screenShows(first)
                } else {
                    await setBySetting(first)
                }
                let backMoved = from.row.map { moved(TranscriptRowPosition(messageId: $0, offset: from.offset)) } ?? 0
                readings.append(
                    ScreenSwitch(
                        from: from, there: there, back: place(), width: width, widthThere: widthThere,
                        widthBack: measurementWidth(), height: height,
                        heightBack: Double(collectionView.bounds.height), keptMessage: kept?.messageId,
                        keptMoved: keptMoved, backMoved: backMoved, endDistanceThere: endThere,
                        endDistanceBack: distanceFromEnd))
                if looking { steps.close() }
                await settle()
            }
            return readings
        }

        private var distanceFromEnd: Double { Double(maxContentOffsetY() - collectionView.contentOffset.y) }

        /// How far a row's content is from where it stood; far too much for one that is gone.
        private func moved(_ place: TranscriptRowPosition) -> Double {
            placeOnScreen(ofRow: place.messageId).map { $0.offset - place.offset } ?? 1_000_000
        }

        /// The view switched as the row in the session's menu does it.
        func setBySetting(_ wanted: TranscriptView) async {
            settings.setConversationOnly(wanted == .conversation)
            await screenShows(wanted)
        }

        /// The first line of which all is on screen.
        private var lineOnScreen: Int? {
            let height = Double(collectionView.bounds.height)
            return rows.first { (row: TranscriptRow) -> Bool in
                guard case .work = row.content, let at = placeOnScreen(ofRow: row.id) else { return false }
                return at.offset >= 0 && at.offset + row.height < height
            }?.id
        }

        /// Until the view asked for is on screen and the layout around it has come to rest.
        private func screenShows(_ wanted: TranscriptView) async {
            for _ in 0..<300 where shownView != wanted { _ = await DebugFrames.next() }
            try? await Task.sleep(for: .milliseconds(500))
            await settle()
        }

        // MARK: - Where the list stands

        /// Where the reader is, and where a row they were at earlier is now.
        struct Stand: Encodable, Sendable {
            let row: Int?
            let offset: Double
            let isFollowing: Bool
            let endDistance: Double
            let width: Double
            let height: Double
            let contentHeight: Double
            let rowHeight: Double?
            let askedOffset: Double?
        }

        /// Reads on to `at` as a finger does, if there is one: a fraction of what is loaded, `nearEnd` for a
        /// place just above it, `tallest` for the middle of the tallest row, or `end` by the button.
        func stand(at: String?, asking asked: Int?) async -> Stand {
            switch at {
            case nil: break
            case "end":
                jumpToLatestTapped()
                try? await Task.sleep(for: .seconds(1))
            case "nearEnd": readerScroll(to: maxContentOffsetY() - 90)
            case "tallest":
                let tallest: TranscriptRow? = rows.max { $0.height < $1.height }
                if let tallest, let top = layout.offsetTop(forRowId: tallest.id) {
                    readerScroll(to: top + CGFloat(tallest.height * 0.6))
                }
            case let part?: readerScroll(to: maxContentOffsetY() * CGFloat(Double(part) ?? 0.5))
            }
            await settle()
            let here = place()
            return Stand(
                row: here.row, offset: here.offset, isFollowing: here.isFollowing, endDistance: distanceFromEnd,
                width: Double(collectionView.bounds.width), height: Double(collectionView.bounds.height),
                contentHeight: Double(collectionView.contentSize.height),
                rowHeight: rows.first { $0.id == here.row }?.height,
                askedOffset: asked.flatMap { placeOnScreen(ofRow: $0)?.offset })
        }

        // MARK: - A turn that ends

        /// `-PaiFixtureAnswer`: a few seconds after the session opened, the running turn does some steps
        /// and answers, and nothing follows: no length of the turn, no next message.
        func deliverAnswer() {
            guard PaiFixtureLaunch.deliversAnswer() else { return }
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(6))
                guard let self else { return }
                let newest = self.store.maxMessageId(for: self.sessionID) ?? 0
                let arrivals: [Message] = PaiFixtures.workdayArrivals(after: newest, count: 40, answerEvery: 8)
                let end = arrivals.firstIndex { (message: Message) -> Bool in
                    message.type == .assistant && message.content?.isEmpty == false
                }
                guard let end else { return }
                for message in arrivals[...end] {
                    try? await Task.sleep(for: .milliseconds(500))
                    self.applySseBatch(SseBatchEvent(entries: [message], sessionTokens: nil))
                }
            }
        }
    }

#endif
