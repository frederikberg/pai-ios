import Observation
import PAIKit
import UIKit
import WebKit

/// One line in the diagnostics log (Settings, History, Voice Diagnostics Log) for every decision
/// the report pager takes about a gesture, so a test on the phone returns what happened.
@MainActor
enum ReportPagerLog {
    static func line(_ text: String) {
        AppVoiceDiagnosticsLog.shared.log(.info, "report-pager", text)
    }
}

@MainActor
protocol ReportPageViewDelegate: AnyObject {
    func pageZoomWillBegin(_ page: ReportPageView)
    func pageZoomDidChange(_ page: ReportPageView)
    /// A drag on a zoomed page carried on past the edge it was pinned to; `edge == nil` means the
    /// drag came back and the pager returns to rest.
    func page(_ page: ReportPageView, handoffMoved distance: CGFloat, edge: ZoomEdgeHandoff.Edge?)
    func page(
        _ page: ReportPageView, handoffEndedAt distance: CGFloat, edge: ZoomEdgeHandoff.Edge, velocity: CGFloat,
        completed: Bool)
    /// A link the reader tapped in the page, to confirm before it opens outside the app.
    func page(_ page: ReportPageView, openLink url: URL)
    /// An arrow key pressed in the page.
    func page(_ page: ReportPageView, nav direction: ReportNavDirection)
}

/// One report's page in a web view that gives its scripts none of the app's powers
/// (``ReportSandbox`` says how and why). The page arrives as a string, fetched by the app with the
/// token and loaded with no base URL, so its origin is opaque and the token is nowhere a script
/// can reach. The page posts to the one script message handler; the store answers, and the answer
/// is posted back into the page.
///
/// The web view exists only while the page is live (on screen, or about to slide in): a neighbour
/// shows a spinner until a drag begins, and loses its web view again once the pager settles.
///
/// Pinch zoom works whatever the page's viewport tag says, which is what a figure needs. The page
/// reports zoom so the pager can stand still while it is zoomed, and tracks a zoomed drag that runs
/// past the content's edge for the Photos-style hand-off (``ZoomEdgeHandoff``).
@MainActor
final class ReportPageView: UIView, WKNavigationDelegate, WKUIDelegate, UIScrollViewDelegate {
    weak var delegate: ReportPageViewDelegate?

    private(set) var store: ReportViewerStore?
    private(set) var webView: WKWebView?
    private var loadedHTML: String?
    /// The last `items` message posted, so a draft keystroke that changes no item posts nothing.
    private var deliveredItems: String?
    private var isLive = false
    private var observationGeneration = 0
    private let placeholder = UIActivityIndicatorView(style: .medium)
    private let failureLabel = UILabel()
    private var pinnedEdges: Set<ZoomEdgeHandoff.Edge> = []
    private var handoff: (edge: ZoomEdgeHandoff.Edge, distance: CGFloat)?

    var reportID: String? { store?.reportID }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .systemBackground
        placeholder.hidesWhenStopped = true
        addSubview(placeholder)
        failureLabel.numberOfLines = 0
        failureLabel.textAlignment = .center
        failureLabel.textColor = .secondaryLabel
        failureLabel.isHidden = true
        addSubview(failureLabel)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("not used")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        webView?.frame = bounds
        placeholder.center = CGPoint(x: bounds.midX, y: bounds.midY)
        failureLabel.frame = bounds.insetBy(dx: 32, dy: 32)
    }

    var zoomScale: CGFloat { webView?.scrollView.zoomScale ?? 1 }
    var isZoomed: Bool { ZoomEdgeHandoff.isZoomed(Double(zoomScale)) }

    /// Whether the page's content is wider than the page at rest zoom: then the web view's own
    /// scroll view pans sideways and can take a swipe meant for the pager.
    var overflowsSideways: Bool {
        guard let scrollView = webView?.scrollView else { return false }
        return scrollView.contentSize.width > scrollView.bounds.width + 1
    }

    // MARK: Binding

    /// Shows `store`'s report on this page, or nothing. Binding the report it already shows
    /// changes nothing.
    func bind(_ store: ReportViewerStore?, live: Bool) {
        if store !== self.store {
            tearDownWebView()
            self.store?.onNav = nil
            self.store = store
            observationGeneration += 1
            if store != nil { observeStore(generation: observationGeneration) }
        }
        setLive(live)
    }

    /// A live page has its web view; any other only its spinner.
    func setLive(_ live: Bool) {
        isLive = live
        if live {
            showStore()
        } else {
            tearDownWebView()
            placeholder.startAnimating()
        }
    }

    func resetZoom() {
        guard let scrollView = webView?.scrollView, isZoomed else { return }
        scrollView.setZoomScale(scrollView.minimumZoomScale, animated: false)
    }

    private func observeStore(generation: Int) {
        guard let store else { return }
        withObservationTracking {
            _ = store.pageHTML
            _ = store.errorMessage
            _ = store.itemsMessage
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, generation == self.observationGeneration else { return }
                self.showStore()
                self.observeStore(generation: generation)
            }
        }
    }

    private func showStore() {
        guard let store else {
            placeholder.startAnimating()
            return
        }
        store.onNav = { [weak self] direction in
            guard let self else { return }
            self.delegate?.page(self, nav: direction)
        }
        if let error = store.errorMessage {
            tearDownWebView()
            placeholder.stopAnimating()
            failureLabel.text = error
            failureLabel.isHidden = false
            return
        }
        failureLabel.isHidden = true
        guard isLive, let html = store.pageHTML else {
            if webView == nil { placeholder.startAnimating() }
            return
        }
        if webView == nil || loadedHTML != html {
            makeWebView(html: html)
        } else {
            // Every change of an item's state, whoever caused it (a tap here, an answer from
            // another device, a send), reaches the page.
            let message = store.itemsMessage
            guard message != deliveredItems else { return }
            deliveredItems = message
            store.deliver?(message)
        }
    }

    // MARK: The web view

    private func makeWebView(html: String) {
        tearDownWebView()
        let configuration = WKWebViewConfiguration()
        // Nothing is shared with anything else: no cookies, no cache, no storage on disk.
        configuration.websiteDataStore = .nonPersistent()
        configuration.ignoresViewportScaleLimits = true
        configuration.userContentController.add(
            WeakScriptMessageHandler(self), name: ReportSandbox.messageHandlerName)
        let webView = WKWebView(frame: bounds, configuration: configuration)
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.allowsBackForwardNavigationGestures = false
        webView.isOpaque = false
        webView.backgroundColor = .systemBackground
        let scrollView = webView.scrollView
        scrollView.delegate = self
        scrollView.isDirectionalLockEnabled = true
        scrollView.panGestureRecognizer.addTarget(self, action: #selector(handleContentPan(_:)))
        scrollView.pinchGestureRecognizer?.addTarget(self, action: #selector(handlePinch(_:)))
        addSubview(webView)
        self.webView = webView
        loadedHTML = html
        store?.deliver = { [weak webView] json in
            webView?.evaluateJavaScript(ReportSandbox.deliveryScript(messageJSON: json), completionHandler: nil)
        }
        Task { await load(html, into: webView) }
    }

    /// Installs the network rules, then loads the page. A page is never loaded without them:
    /// when they cannot be compiled the reader gets the failure instead of an open page.
    private func load(_ html: String, into webView: WKWebView) async {
        do {
            let list: WKContentRuleList? = try await WKContentRuleListStore.default()
                .compileContentRuleList(
                    forIdentifier: "pai-report-sandbox", encodedContentRuleList: ReportSandbox.contentRules)
            guard let list else { throw CocoaError(.coderInvalidValue) }
            guard webView === self.webView else { return }
            webView.configuration.userContentController.add(list)
        } catch {
            tearDownWebView()
            failureLabel.text = "The page could not be opened safely."
            failureLabel.isHidden = false
            return
        }
        webView.loadHTMLString(html, baseURL: nil)
    }

    private func tearDownWebView() {
        guard let webView else { return }
        webView.configuration.userContentController.removeScriptMessageHandler(
            forName: ReportSandbox.messageHandlerName)
        webView.scrollView.delegate = nil
        webView.stopLoading()
        webView.removeFromSuperview()
        self.webView = nil
        loadedHTML = nil
        deliveredItems = nil
        store?.deliver = nil
        handoff = nil
        pinnedEdges = []
    }

    fileprivate func receive(_ message: WKScriptMessage) {
        guard message.name == ReportSandbox.messageHandlerName, let json = message.body as? String,
            let reply = store?.receive(json: json)
        else { return }
        webView?.evaluateJavaScript(ReportSandbox.deliveryScript(messageJSON: reply), completionHandler: nil)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        placeholder.stopAnimating()
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction) async
        -> WKNavigationActionPolicy
    {
        switch ReportSandbox.decide(
            url: navigationAction.request.url, isTappedLink: navigationAction.navigationType == .linkActivated)
        {
        case .allow: return .allow
        case .confirmOpening(let url):
            delegate?.page(self, openLink: url)
            return .cancel
        case .cancel: return .cancel
        }
    }

    /// `target="_blank"` and `window.open`: never a second web view, only the confirmed link.
    func webView(
        _ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        if case .confirmOpening(let url) = ReportSandbox.decide(url: navigationAction.request.url, isTappedLink: true) {
            delegate?.page(self, openLink: url)
        }
        return nil
    }

    // MARK: Zoom and the zoomed-edge hand-off

    func scrollViewWillBeginZooming(_ scrollView: UIScrollView, with view: UIView?) {
        delegate?.pageZoomWillBegin(self)
    }

    func scrollViewDidZoom(_ scrollView: UIScrollView) {
        delegate?.pageZoomDidChange(self)
    }

    func scrollViewDidEndZooming(_ scrollView: UIScrollView, with view: UIView?, atScale scale: CGFloat) {
        ReportPagerLog.line(
            "zoom-end scale=\(String(format: "%.2f", scale)) zoomed=\(isZoomed) "
                + "contentW=\(Int(scrollView.contentSize.width)) boundsW=\(Int(scrollView.bounds.width))")
        delegate?.pageZoomDidChange(self)
    }

    /// While the pager follows a hand-off, the content stays pinned at its edge instead of
    /// rubber-banding under the finger.
    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard let handoff else { return }
        let bounds = horizontalBounds(scrollView)
        let x = handoff.edge == .leading ? bounds.min : bounds.max
        if scrollView.contentOffset.x != x {
            scrollView.contentOffset.x = x
        }
    }

    @objc private func handlePinch(_ pinch: UIPinchGestureRecognizer) {
        switch pinch.state {
        case .began:
            delegate?.pageZoomWillBegin(self)
        case .ended, .cancelled, .failed:
            // The rubber band settles after the fingers lift.
            Task { [weak self] in
                try? await Task.sleep(nanoseconds: 400_000_000)
                guard let self else { return }
                self.delegate?.pageZoomDidChange(self)
            }
        default:
            break
        }
    }

    @objc private func handleContentPan(_ pan: UIPanGestureRecognizer) {
        guard let scrollView = webView?.scrollView else { return }
        switch pan.state {
        case .began:
            let bounds = horizontalBounds(scrollView)
            pinnedEdges = ZoomEdgeHandoff.pinnedEdges(
                zoomScale: Double(scrollView.zoomScale), offsetX: Double(scrollView.contentOffset.x),
                minOffsetX: Double(bounds.min), maxOffsetX: Double(bounds.max))
            handoff = nil
            if isZoomed {
                // Hypothesis: a zoomed drag is the page's own and pages only from a pinned edge.
                // A drag that began pinned and still never hands off shows up as a begin with
                // edges and no handoff-start after it.
                ReportPagerLog.line(
                    "zoomed-pan-begin scale=\(String(format: "%.2f", scrollView.zoomScale)) "
                        + "offsetX=\(Int(scrollView.contentOffset.x)) range=\(Int(bounds.min))...\(Int(bounds.max)) "
                        + "pinned=\(pinnedEdges.map(\.rawValue).sorted())")
            }
        case .changed:
            guard !pinnedEdges.isEmpty else { return }
            // In window coordinates: the page itself moves while the pager follows.
            let translation = pan.translation(in: nil)
            if let found = ZoomEdgeHandoff.handoff(
                pinned: pinnedEdges, translationX: Double(translation.x), translationY: Double(translation.y))
            {
                if handoff == nil { ReportPagerLog.line("handoff-start edge=\(found.edge.rawValue)") }
                handoff = (found.edge, CGFloat(found.distance))
                delegate?.page(self, handoffMoved: CGFloat(found.distance), edge: found.edge)
            } else if handoff != nil {
                handoff = nil
                ReportPagerLog.line("handoff-cancel drag came back")
                delegate?.page(self, handoffMoved: 0, edge: nil)
            }
        case .ended, .cancelled, .failed:
            if let handoff {
                delegate?.page(
                    self, handoffEndedAt: handoff.distance, edge: handoff.edge, velocity: pan.velocity(in: nil).x,
                    completed: pan.state == .ended)
            }
            handoff = nil
            pinnedEdges = []
        default:
            break
        }
    }

    private func horizontalBounds(_ scrollView: UIScrollView) -> (min: CGFloat, max: CGFloat) {
        let inset = scrollView.adjustedContentInset
        let minX = -inset.left
        return (minX, max(minX, scrollView.contentSize.width - scrollView.bounds.width + inset.right))
    }
}

/// The user content controller keeps its message handler alive; this keeps the page from being
/// kept alive by it.
@MainActor
private final class WeakScriptMessageHandler: NSObject, WKScriptMessageHandler {
    weak var page: ReportPageView?

    init(_ page: ReportPageView) {
        self.page = page
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        page?.receive(message)
    }
}
