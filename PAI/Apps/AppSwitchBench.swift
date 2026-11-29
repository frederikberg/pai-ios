import PAIKit
import SwiftUI

extension View {
    /// Tells the app-switch bench that the screen for `route` is shown; nothing outside a Debug
    /// build. On a change of route too, not only on appearing: a path replaced by another of the
    /// same length can update the destination in place, and no appearance is reported then.
    func benchAppearance(_ route: Route) -> some View {
        #if DEBUG
            onChange(of: route, initial: true) { AppSwitchBench.appeared(route) }
        #else
            self
        #endif
    }
}

#if DEBUG
    import QuartzCore
    import UIKit

    /// Drives and times app switching for the debug bridge, through the calls the screens make:
    /// `POST /apps/step` takes one step a person takes and answers which app is open,
    /// `POST /apps/switch-bench` times switching between two apps the way the Apps list does it.
    @MainActor
    enum AppSwitchBench {
        private static var appearances = 0
        private static var lastAppeared: Route?
        private static var appearedAt: CFTimeInterval?

        static func appeared(_ route: Route) {
            appearances += 1
            lastAppeared = route
            appearedAt = CACurrentMediaTime()
        }

        /// Which app is open, the one before, and the path, as the Apps list reads them.
        static func state() -> [String: DebugValue] {
            let environment = AppEnvironment.shared
            return [
                "current": .string(environment.currentAppID ?? ""),
                "last": .string(environment.appPlaces.lastAppID ?? ""),
                "previous": .string(environment.appPlaces.previousAppID ?? ""),
                "appsShowing": .string(String(environment.appPlaces.isShowingApps)),
                "path": .strings(environment.router.path.map { String(describing: $0) }),
            ]
        }

        /// One step, by the code the screen runs for it: `banner` is a tap on the arrival banner,
        /// `session` a row of the notification centre, `apps` a tap on the Apps button, `before` the
        /// second tap of a double tap, `open:<app id>` a pick in the Apps list. `nil` for an
        /// unknown step.
        static func step(_ name: String) -> [String: DebugValue]? {
            let environment = AppEnvironment.shared
            switch name {
            case "banner": environment.router.surfaceInItsApp(.notifications)
            case "session": environment.router.push(.session(id: PaiFixtureLaunch.sessionID))
            case "apps":
                environment.appsButtonTaps.buttonTapped(time: ProcessInfo.processInfo.systemUptime)
                environment.appPlaces.isShowingApps = true
            case "before": environment.openAppBefore()
            default:
                guard name.hasPrefix("open:"),
                    let entry = environment.arrangedApps.all.first(where: { "open:\($0.id)" == name })
                else { return nil }
                environment.open(entry)
            }
            return state()
        }

        /// One direction of the switch, each phase measured from the call that switches.
        struct Phases: Encodable, Sendable {
            /// Until the destination's top screen reported itself, built and updated.
            let appearedMs: NoteEditorBench.Timing
            /// Until the second display frame after that, the first that can show it.
            let drawnMs: NoteEditorBench.Timing
            /// Until the first frame with no navigation transition running: the screen in place.
            let settledMs: NoteEditorBench.Timing
            /// The longest time between two display frames during the switch: the main thread busy.
            let longestFrameGapMs: NoteEditorBench.Timing
        }

        struct Report: Encodable, Sendable {
            let rounds: Int
            /// Whether the switch ran with the stack's push animation instead of as the app makes it.
            let animated: Bool
            let there: Phases
            let back: Phases
            /// Switches whose screen was not shown within two seconds.
            let missed: Int
        }

        private struct Sample {
            let appeared: Double
            let drawn: Double
            let settled: Double
            let longestGap: Double
        }

        /// Switches from `from` to `to` and back, `rounds` times, as a pick in the Apps list does,
        /// with a pause after each switch for the screen's own loading to settle. Stops early at
        /// 40 seconds, inside the bridge's own wait, and reports the rounds it finished.
        /// `animated` runs the switch with the navigation stack's push animation, for comparison.
        static func run(rounds: Int, from: String, to: String, animated: Bool) async -> Report? {
            let environment = AppEnvironment.shared
            let apps = environment.arrangedApps.all
            guard let first = apps.first(where: { $0.id == from }), let second = apps.first(where: { $0.id == to })
            else { return nil }
            environment.appPlaces.isShowingApps = false
            environment.open(first)
            try? await Task.sleep(for: .seconds(1))
            var there: [Sample] = []
            var back: [Sample] = []
            var missed = 0
            var finished = 0
            let began = CACurrentMediaTime()
            for _ in 0..<rounds where CACurrentMediaTime() - began < 40 {
                if let sample = await switchOnce(to: second, animated: animated) {
                    there.append(sample)
                } else {
                    missed += 1
                }
                try? await Task.sleep(for: .milliseconds(500))
                if let sample = await switchOnce(to: first, animated: animated) {
                    back.append(sample)
                } else {
                    missed += 1
                }
                try? await Task.sleep(for: .milliseconds(500))
                finished += 1
            }
            return Report(
                rounds: finished, animated: animated, there: phases(there), back: phases(back), missed: missed)
        }

        private static func phases(_ samples: [Sample]) -> Phases {
            Phases(
                appearedMs: NoteEditorBench.Timing(samples.map(\.appeared)),
                drawnMs: NoteEditorBench.Timing(samples.map(\.drawn)),
                settledMs: NoteEditorBench.Timing(samples.map(\.settled)),
                longestFrameGapMs: NoteEditorBench.Timing(samples.map(\.longestGap)))
        }

        private static func switchOnce(to entry: AppEntry, animated: Bool) async -> Sample? {
            let environment = AppEnvironment.shared
            let seen = appearances
            let start = CACurrentMediaTime()
            if animated {
                // The switch as `AppEnvironment.open` makes it, without its transaction.
                environment.router.open(entry, start: entry.route == .todos ? TodosEntry.route(environment) : nil)
            } else {
                environment.open(entry)
            }
            let shown: [Route] = StackPath.shown(for: environment.router.path, asleep: environment.router.isAsleep)
            guard let expected = shown.last else { return nil }
            let frames = FrameWaiter()
            var previous = start
            var longestGap = 0.0
            var appeared: Double?
            var drawn: Double?
            var framesAfterAppearing = 0
            while CACurrentMediaTime() - start < 2 {
                let frame = await frames.next()
                longestGap = max(longestGap, frame - previous)
                previous = frame
                if appeared == nil, appearances > seen, lastAppeared == expected {
                    appeared = appearedAt.map { $0 - start } ?? (frame - start)
                }
                guard let shownAt = appeared else { continue }
                framesAfterAppearing += 1
                if framesAfterAppearing == 2 { drawn = frame - start }
                if let drawnAt = drawn, !navigationTransitionRunning() {
                    return Sample(
                        appeared: shownAt * 1000, drawn: drawnAt * 1000, settled: (frame - start) * 1000,
                        longestGap: longestGap * 1000)
                }
            }
            return nil
        }

        /// Whether a navigation controller in the key window is in the middle of a transition.
        private static func navigationTransitionRunning() -> Bool {
            let windows = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }
            var controllers: [UIViewController] = windows.compactMap(\.rootViewController)
            while let controller = controllers.popLast() {
                if let navigation = controller as? UINavigationController, navigation.transitionCoordinator != nil {
                    return true
                }
                controllers += controller.children
                if let presented = controller.presentedViewController { controllers.append(presented) }
            }
            return false
        }
    }

    /// The time of the next display frame.
    @MainActor
    private final class FrameWaiter: NSObject {
        private var continuation: CheckedContinuation<CFTimeInterval, Never>?

        func next() async -> CFTimeInterval {
            await withCheckedContinuation { (continuation: CheckedContinuation<CFTimeInterval, Never>) in
                self.continuation = continuation
                CADisplayLink(target: self, selector: #selector(tick(_:))).add(to: .main, forMode: .common)
            }
        }

        @objc private func tick(_ link: CADisplayLink) {
            link.invalidate()
            continuation?.resume(returning: CACurrentMediaTime())
            continuation = nil
        }
    }
#endif
