import SwiftUI
import UIKit

/// Reports how far below its own top edge the root navigation stack's bar ends, so something drawn
/// over the stack can stand just under the bar instead of on it.
///
/// The bar is the platform's own: its height differs between an inline and a large title, grows
/// with a search field attached to it, shrinks in landscape and starts below the status bar or the
/// Dynamic Island, and an agent banner above the stack moves it down. Reading the real bar covers
/// all of that without a constant. Place the reader as the background of the view that is
/// laid over the stack, so its own top edge is the origin the answer is measured from. A hidden bar
/// reports 0.
struct NavigationBarBottomReader: UIViewRepresentable {
    let onChange: (CGFloat) -> Void

    func makeUIView(context: Context) -> ReaderView {
        let view = ReaderView()
        view.isUserInteractionEnabled = false
        view.onChange = onChange
        return view
    }

    func updateUIView(_ view: ReaderView, context: Context) {
        view.onChange = onChange
        // Whatever made SwiftUI update this (a banner appearing) may follow a bar change that no
        // observation saw, so read once more, outside the update pass.
        Task { @MainActor in view.refresh() }
    }

    final class ReaderView: UIView {
        var onChange: ((CGFloat) -> Void)?
        private var observations: [NSKeyValueObservation] = []
        private weak var observedBar: UINavigationBar?
        private var last: CGFloat?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            refresh()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            refresh()
        }

        func refresh() {
            guard let window else { return }
            let navigation = Self.rootNavigationController(in: window)
            guard let navigation else { return post(0) }
            let bar = navigation.navigationBar
            follow(bar)
            if navigation.isNavigationBarHidden || bar.isHidden { return post(0) }
            post(max(0, convert(bar.bounds, from: bar).maxY))
        }

        /// The navigation stack of the screen itself: the outermost controller in the window's own
        /// hierarchy, never one inside a sheet (those hang off `presentedViewController`, which is
        /// not walked).
        private static func rootNavigationController(in window: UIWindow) -> UINavigationController? {
            var queue = [window.rootViewController].compactMap { $0 }
            while !queue.isEmpty {
                let controller = queue.removeFirst()
                if let navigation = controller as? UINavigationController { return navigation }
                // Of two columns, the detail: its bar is the one what is laid over the screen meets.
                if let split = controller as? UISplitViewController, let detail = split.viewController(for: .secondary)
                {
                    queue.insert(detail, at: 0)
                    continue
                }
                queue += controller.children
            }
            return nil
        }

        /// The bar changes size by itself (a large title collapsing while a list scrolls, a
        /// rotation, a search field opening), with no layout of this view to hear it by.
        private func follow(_ bar: UINavigationBar) {
            guard bar !== observedBar else { return }
            observedBar = bar
            let changed: @Sendable (CALayer, NSKeyValueObservedChange<CGRect>) -> Void = { [weak self] _, _ in
                MainActor.assumeIsolated { self?.refresh() }
            }
            let moved: @Sendable (CALayer, NSKeyValueObservedChange<CGPoint>) -> Void = { [weak self] _, _ in
                MainActor.assumeIsolated { self?.refresh() }
            }
            observations = [
                bar.layer.observe(\.bounds, changeHandler: changed),
                bar.layer.observe(\.position, changeHandler: moved),
            ]
        }

        /// Delivered on the next turn of the run loop: a state write made while SwiftUI is laying
        /// out or updating is a purple warning and, at worst, a skipped update.
        private func post(_ value: CGFloat) {
            let rounded = (value * 2).rounded() / 2
            guard rounded != last else { return }
            last = rounded
            Task { @MainActor [weak self] in self?.onChange?(rounded) }
        }
    }
}
