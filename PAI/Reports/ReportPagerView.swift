import PAIKit
import SwiftUI
import UIKit

/// The reader's pages side by side, as Photos lays them out: a paging
/// `UIScrollView` holding the newer, current and older report, recycled as the pager settles.
/// Left is the newer report (the row above in the list), right the older one, so a swipe to the
/// left moves on down the list.
///
/// Who gets a drag:
/// - At rest zoom a horizontal drag is the pager's; a vertical one scrolls the page (directional
///   lock on both scroll views).
/// - While the current page is zoomed the pager refuses its pan outright and the drag pans the
///   page; only a drag that began with the page pinned at an edge and carries on past it hands
///   over to the pager (``ZoomEdgeHandoff``).
/// - A two-finger pinch never starts a page drag.
/// - The screen-edge back swipe wins over the pager; the full-width back swipe is off while there
///   is a path to page through, since a rightward drag anywhere means "newer report" here.
struct ReportPagerView: UIViewControllerRepresentable {
    let reader: ReportReader
    let handle: ReportPagerHandle
    let onOpenLink: (URL) -> Void

    func makeUIViewController(context: Context) -> ReportPagerController {
        let controller = ReportPagerController(reader: reader, onOpenLink: onOpenLink)
        handle.controller = controller
        return controller
    }

    func updateUIViewController(_ controller: ReportPagerController, context: Context) {
        controller.onOpenLink = onOpenLink
    }
}

/// How the screen reaches the pager for moves it starts itself (an archive, an arrow key).
@MainActor
final class ReportPagerHandle {
    weak var controller: ReportPagerController?
}

/// The pager's scroll view. Its pan is refused outright while the current page is zoomed, so a
/// zoomed page's drags always pan the page.
final class ReportPagerScrollView: UIScrollView {
    var allowsPaging: () -> Bool = { true }

    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer === panGestureRecognizer, !allowsPaging() {
            ReportPagerLog.line("pager-pan-refused page is zoomed")
            return false
        }
        return super.gestureRecognizerShouldBegin(gestureRecognizer)
    }
}

@MainActor
final class ReportPagerController: UIViewController, UIScrollViewDelegate, ReportPageViewDelegate {
    private let reader: ReportReader
    var onOpenLink: (URL) -> Void
    private let pager = ReportPagerScrollView()
    private var pageViews: [ReportPageView] = []
    private var slots: [String] = []
    private var slotPages: [ReportPageView] = []
    private var currentIndex = 0

    private enum Turn {
        case settle(direction: ReportPagingDirection, via: String, resettingZoomOf: ReportPageView?)
        /// The reader has already moved (an archive): only the slide is left to do.
        case slide
        case returnToRest
    }

    private var turnInFlight: Turn?
    /// Which turn a deadline belongs to, so a late one never ends the next.
    private var turnToken = 0
    /// Longer than any animated scroll takes; past it a turn the scroll view never reported ends
    /// anyway.
    private static let turnDeadline: Duration = .seconds(1)
    private var savedContentPopEnabled: Bool?
    private var requiresEdgePopToFail = false

    private static let gap: CGFloat = 20

    private var paging: ReportPagingStore { reader.paging }
    private var stride: CGFloat { view.bounds.width + Self.gap }
    private var currentPage: ReportPageView? {
        slotPages.indices.contains(currentIndex) ? slotPages[currentIndex] : nil
    }

    init(reader: ReportReader, onOpenLink: @escaping (URL) -> Void) {
        self.reader = reader
        self.onOpenLink = onOpenLink
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("not used")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        pager.isPagingEnabled = true
        pager.showsHorizontalScrollIndicator = false
        pager.showsVerticalScrollIndicator = false
        pager.alwaysBounceHorizontal = paging.hasPath
        pager.isDirectionalLockEnabled = true
        pager.contentInsetAdjustmentBehavior = .never
        pager.scrollsToTop = false
        pager.delegate = self
        // A two-finger pinch must never start a page drag.
        pager.panGestureRecognizer.maximumNumberOfTouches = 1
        pager.allowsPaging = { [weak self] in !(self?.currentPage?.isZoomed ?? false) }
        view.addSubview(pager)

        pageViews = (0..<3).map { _ in
            let page = ReportPageView()
            page.delegate = self
            pager.addSubview(page)
            return page
        }
        rebindSlots()
        ReportPagerLog.line(
            "open id=\(paging.currentId) path=\(paging.rows.count) view=\(paging.view?.rawValue ?? "none") "
                + "older=\(paging.olderId ?? "-") newer=\(paging.newerId ?? "-")")
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        layoutPages()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard let navigation = navigationController else {
            ReportPagerLog.line("back-swipe no navigation controller found; back gestures left as they are")
            return
        }
        // The full-width back swipe recognises a rightward pan anywhere: exactly "the newer
        // report" here. Off while there is a path to page through; the edge swipe still goes back.
        if paging.hasPath, let contentPop = navigation.interactiveContentPopGestureRecognizer {
            if savedContentPopEnabled == nil { savedContentPopEnabled = contentPop.isEnabled }
            contentPop.isEnabled = false
        }
        if !requiresEdgePopToFail, let edgePop = navigation.interactivePopGestureRecognizer {
            pager.panGestureRecognizer.require(toFail: edgePop)
            requiresEdgePopToFail = true
        }
        let contentPop = navigation.interactiveContentPopGestureRecognizer
        let contentPopState = contentPop == nil ? "absent" : (contentPop?.isEnabled == true ? "on" : "off")
        let edgePopState = navigation.interactivePopGestureRecognizer == nil ? "absent" : "pager waits for it"
        ReportPagerLog.line("back-swipe contentPop=\(contentPopState) edgePop=\(edgePopState)")
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        if let saved = savedContentPopEnabled {
            navigationController?.interactiveContentPopGestureRecognizer?.isEnabled = saved
            savedContentPopEnabled = nil
        }
    }

    // MARK: Slots

    /// Lays the pages out for the path's current position, reusing the page already showing a
    /// report wherever it has moved to, so settling never reloads the page landed on. Every page,
    /// the neighbours too, has its web view as soon as its report is fetched, so a swipe lands on a
    /// page that is already drawn.
    private func rebindSlots() {
        guard turnInFlight == nil else { return }
        var desired: [String] = []
        if let newer = paging.newerId { desired.append(newer) }
        desired.append(paging.currentId)
        let current = desired.count - 1
        if let older = paging.olderId { desired.append(older) }

        var available = pageViews
        var assigned = [ReportPageView?](repeating: nil, count: desired.count)
        for (index, id) in desired.enumerated() {
            if let match = available.firstIndex(where: { $0.reportID == id }) {
                assigned[index] = available.remove(at: match)
            }
        }
        for index in assigned.indices where assigned[index] == nil {
            assigned[index] = available.removeFirst()
        }
        for page in available {
            page.isHidden = true
            page.bind(nil, live: false)
        }

        slots = desired
        slotPages = assigned.compactMap { $0 }
        currentIndex = current
        for (index, (page, id)) in zip(slotPages, slots).enumerated() {
            page.isHidden = false
            if index != current { page.resetZoom() }
            page.bind(reader.store(for: id), live: true)
        }
        layoutPages()
        updatePagingEnabled()
        Task { [reader] in
            await reader.prepare(reader.paging.currentId)
            await reader.prepareNeighbours()
        }
    }

    private func layoutPages() {
        guard view.bounds.width > 0 else { return }
        let size = view.bounds.size
        pager.frame = view.bounds.insetBy(dx: -Self.gap / 2, dy: 0)
        pager.contentSize = CGSize(width: CGFloat(slots.count) * stride, height: size.height)
        for (index, page) in slotPages.enumerated() {
            page.frame = CGRect(x: CGFloat(index) * stride + Self.gap / 2, y: 0, width: size.width, height: size.height)
        }
        // Re-laid out by slot index, never derived from the old offset: a rotation lands on the
        // same page.
        if !pager.isDragging, !pager.isDecelerating, turnInFlight == nil {
            UIView.performWithoutAnimation {
                pager.contentOffset = CGPoint(x: CGFloat(currentIndex) * stride, y: 0)
            }
        }
    }

    /// A report opened with no path never pages; a zoomed page pans instead.
    private func updatePagingEnabled() {
        pager.isScrollEnabled = paging.hasPath && !(currentPage?.isZoomed ?? false)
    }

    // MARK: Settling and turning

    private func settled() {
        rebindSlots()
    }

    private func neighbourIndex(_ direction: ReportPagingDirection) -> Int? {
        let index = direction == .older ? currentIndex + 1 : currentIndex - 1
        return slots.indices.contains(index) ? index : nil
    }

    /// An arrow key: works while zoomed, unzooming the page it leaves.
    func turn(_ direction: ReportPagingDirection, via: String) {
        guard turnInFlight == nil, let target = neighbourIndex(direction) else {
            ReportPagerLog.line("turn refused dir=\(direction.rawValue) via=\(via) inFlight=\(turnInFlight != nil)")
            return
        }
        animate(to: target, then: .settle(direction: direction, via: via, resettingZoomOf: currentPage))
    }

    /// The reader has already moved (an archive, a delete): slide to the page now current, which
    /// sat on that side.
    func slideToCurrent(from direction: ReportPagingDirection) {
        guard let target = neighbourIndex(direction), slots[target] == paging.currentId else {
            ReportPagerLog.line("slide without animation dir=\(direction.rawValue)")
            turnInFlight = nil
            settled()
            return
        }
        animate(to: target, then: .slide)
    }

    private func animate(to index: Int, then turn: Turn) {
        turnInFlight = turn
        turnToken += 1
        let token = turnToken
        let x = CGFloat(index) * stride
        if abs(pager.contentOffset.x - x) < 0.5 {
            finishTurn()
            return
        }
        pager.setContentOffset(CGPoint(x: x, y: 0), animated: true)
        // UIKit reports an animated scroll's end only when nothing interrupted it. A turn that
        // never hears of its end would refuse every later swipe, so it ends at the deadline.
        Task { [weak self] in
            try? await Task.sleep(for: Self.turnDeadline)
            guard let self, self.turnToken == token, self.turnInFlight != nil else { return }
            ReportPagerLog.line("turn-deadline the scroll view never reported the end; finishing it")
            self.finishTurn()
        }
    }

    /// A finger came down on a turn still animating: UIKit stops the animation where it is and
    /// never reports its end. What the turn would have done is settled here, so the drag that
    /// follows starts from a pager that is at rest.
    private func interruptTurn() {
        guard let turn = turnInFlight else { return }
        turnInFlight = nil
        switch turn {
        case .settle(_, let via, let outgoing):
            // The path has not moved yet; the drag decides from where the animation stopped.
            outgoing?.resetZoom()
            ReportPagerLog.line("turn-interrupted via=\(via) the drag decides")
        case .slide:
            // The reader already moved: the pages follow it, and the pager rests on the new one.
            ReportPagerLog.line("turn-interrupted slide")
            settled()
            UIView.performWithoutAnimation {
                pager.contentOffset = CGPoint(x: CGFloat(currentIndex) * stride, y: 0)
            }
        case .returnToRest:
            ReportPagerLog.line("turn-interrupted return")
            updatePagingEnabled()
        }
    }

    private func finishTurn() {
        guard let turn = turnInFlight else { return }
        turnInFlight = nil
        switch turn {
        case .settle(let direction, let via, let outgoing):
            outgoing?.resetZoom()
            reader.move(direction, via: via)
            settled()
        case .slide:
            settled()
        case .returnToRest:
            updatePagingEnabled()
        }
    }

    // MARK: UIScrollViewDelegate

    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        interruptTurn()
        let point = scrollView.panGestureRecognizer.location(in: view)
        let hit = view.hitTest(point, with: nil)
        // Hypothesis: a sideways-scrolling block in the page (a wide table) keeps its own drags.
        // A drag that began over one and still paged refutes it; so does a page whose content is
        // wider than the screen at rest zoom yet pages.
        ReportPagerLog.line(
            "drag-begin zoom=\(String(format: "%.2f", currentPage?.zoomScale ?? 1)) "
                + "pagerEnabled=\(pager.isScrollEnabled) overflowsSideways=\(currentPage?.overflowsSideways ?? false) "
                + "under=\(hit.map { String(describing: type(of: $0)) } ?? "nil")")
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        userDidSettle()
    }

    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        if !decelerate { userDidSettle() }
    }

    func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) {
        finishTurn()
    }

    private func userDidSettle() {
        guard stride > 0, turnInFlight == nil else { return }
        let index = Int((pager.contentOffset.x / stride).rounded())
        guard index != currentIndex, slots.indices.contains(index) else {
            ReportPagerLog.line("drag-end stayed id=\(paging.currentId)")
            settled()
            return
        }
        let direction: ReportPagingDirection = index < currentIndex ? .newer : .older
        currentPage?.resetZoom()
        reader.move(direction, via: "swipe")
        settled()
    }

    // MARK: ReportPageViewDelegate

    func pageZoomWillBegin(_ page: ReportPageView) {
        if page === currentPage { pager.isScrollEnabled = false }
    }

    func pageZoomDidChange(_ page: ReportPageView) {
        if page === currentPage, turnInFlight == nil { updatePagingEnabled() }
    }

    func page(_ page: ReportPageView, handoffMoved distance: CGFloat, edge: ZoomEdgeHandoff.Edge?) {
        guard page === currentPage, turnInFlight == nil else { return }
        let rest = CGFloat(currentIndex) * stride
        guard let edge else {
            pager.contentOffset.x = rest
            return
        }
        let direction = ZoomEdgeHandoff.direction(for: edge)
        // Past the end of the path the pager only gives a little, like a bounce.
        let travel = neighbourIndex(direction) != nil ? min(distance, stride) : distance * 0.3
        pager.contentOffset.x = direction == .newer ? rest - travel : rest + travel
    }

    func page(
        _ page: ReportPageView, handoffEndedAt distance: CGFloat, edge: ZoomEdgeHandoff.Edge, velocity: CGFloat,
        completed: Bool
    ) {
        guard page === currentPage, turnInFlight == nil else { return }
        let direction = ZoomEdgeHandoff.direction(for: edge)
        let commits = ZoomEdgeHandoff.shouldCommit(
            distance: Double(distance), velocityX: Double(velocity), edge: edge, pageWidth: Double(view.bounds.width))
        ReportPagerLog.line(
            "handoff-end edge=\(edge.rawValue) distance=\(Int(distance)) velocity=\(Int(velocity)) "
                + "completed=\(completed) commits=\(commits) neighbour=\(neighbourIndex(direction) != nil)")
        if completed, commits, let target = neighbourIndex(direction) {
            animate(to: target, then: .settle(direction: direction, via: "handoff", resettingZoomOf: page))
        } else {
            animate(to: currentIndex, then: .returnToRest)
        }
    }

    func page(_ page: ReportPageView, openLink url: URL) {
        onOpenLink(url)
    }

    func page(_ page: ReportPageView, nav direction: ReportNavDirection) {
        guard page === currentPage else { return }
        ReportPagerLog.line("nav key=\(direction.rawValue)")
        turn(direction == .prev ? .newer : .older, via: "key")
    }
}
