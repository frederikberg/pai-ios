#if DEBUG

    import QuartzCore
    import UIKit

    /// What a bench asks of the display: the next frame, and the longest time without one.
    @MainActor
    enum DebugFrames {

        static func next() async -> CFTimeInterval {
            await Waiter().next()
        }

        private final class Waiter: NSObject {
            private var continuation: CheckedContinuation<CFTimeInterval, Never>?

            func next() async -> CFTimeInterval {
                await withCheckedContinuation { continuation in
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

        /// Records the gaps between frames from its creation until ``stop()``.
        final class Gaps: NSObject {
            private var link: CADisplayLink?
            private var last: CFTimeInterval?
            private var longest: CFTimeInterval = 0

            override init() {
                super.init()
                link = CADisplayLink(target: self, selector: #selector(tick(_:)))
                link?.add(to: .main, forMode: .common)
            }

            /// The longest gap in seconds.
            func stop() -> CFTimeInterval {
                link?.invalidate()
                return longest
            }

            @objc private func tick(_ link: CADisplayLink) {
                let now = CACurrentMediaTime()
                if let last { longest = max(longest, now - last) }
                last = now
            }
        }
    }

#endif
