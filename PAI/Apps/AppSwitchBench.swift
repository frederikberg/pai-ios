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

    /// Drives and times app switching for the debug bridge, through the calls the screens make:
    /// `POST /apps/step` takes one step a person takes and answers which app is open,
    /// `POST /apps/switch-bench` times switching between two apps the way the Apps list does it.
    @MainActor
    enum AppSwitchBench {
        private static var appearances = 0
        private static var lastAppeared: Route?

        static func appeared(_ route: Route) {
            appearances += 1
            lastAppeared = route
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

        struct Report: Encodable, Sendable {
            let rounds: Int
            /// From the switch to the second display frame after the destination's top screen
            /// appeared, which is the first frame that can show it.
            let thereMs: NoteEditorBench.Timing
            let backMs: NoteEditorBench.Timing
            /// Switches whose screen was not shown within two seconds.
            let missed: Int
        }

        /// Switches from `from` to `to` and back, `rounds` times, as a pick in the Apps list does,
        /// with a pause after each switch for the screen's own loading to settle. Stops early at
        /// 40 seconds, inside the bridge's own wait, and reports the rounds it finished.
        static func run(rounds: Int, from: String, to: String) async -> Report? {
            let environment = AppEnvironment.shared
            let apps = environment.arrangedApps.all
            guard let first = apps.first(where: { $0.id == from }), let second = apps.first(where: { $0.id == to })
            else { return nil }
            environment.appPlaces.isShowingApps = false
            environment.open(first)
            try? await Task.sleep(for: .seconds(1))
            var there: [Double] = []
            var back: [Double] = []
            var missed = 0
            var finished = 0
            let began = CACurrentMediaTime()
            for _ in 0..<rounds where CACurrentMediaTime() - began < 40 {
                if let ms = await switchOnce(to: second) { there.append(ms) } else { missed += 1 }
                try? await Task.sleep(for: .milliseconds(500))
                if let ms = await switchOnce(to: first) { back.append(ms) } else { missed += 1 }
                try? await Task.sleep(for: .milliseconds(500))
                finished += 1
            }
            return Report(
                rounds: finished, thereMs: NoteEditorBench.Timing(there), backMs: NoteEditorBench.Timing(back),
                missed: missed)
        }

        private static func switchOnce(to entry: AppEntry) async -> Double? {
            let environment = AppEnvironment.shared
            let seen = appearances
            let start = CACurrentMediaTime()
            environment.open(entry)
            let shown: [Route] = StackPath.shown(for: environment.router.path, asleep: environment.router.isAsleep)
            guard let expected = shown.last else { return nil }
            let frames = FrameWaiter()
            while CACurrentMediaTime() - start < 2 {
                _ = await frames.next()
                guard appearances > seen, lastAppeared == expected else { continue }
                let drawn = await frames.next()
                return (drawn - start) * 1000
            }
            return nil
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
