#if DEBUG
    import PAIKit
    import SwiftUI
    import UIKit

    /// The window of a fixture run: its size for a check to read, turning it, and drawing the app
    /// as in a window that shares the screen.
    @MainActor
    enum FixtureWindow {
        struct Facts: Encodable {
            let width: Double
            let height: Double
            let landscape: Bool
            let widthClass: String
            let idiom: String
            /// Why the system refused the last turn, if it did.
            let turnError: String?
        }

        private static var turnError: String?

        private static var scene: UIWindowScene? {
            UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        }

        static func facts() -> Facts {
            let bounds: CGRect = scene?.coordinateSpace.bounds ?? .zero
            let traits: UITraitCollection? = scene?.traitCollection
            return Facts(
                width: Double(bounds.width), height: Double(bounds.height), landscape: bounds.width > bounds.height,
                widthClass: traits?.horizontalSizeClass == .regular ? "regular" : "compact",
                idiom: DeviceKind.isPad ? "pad" : "phone", turnError: turnError)
        }

        static func turn(landscape: Bool) {
            turnError = nil
            let wanted: UIInterfaceOrientationMask = landscape ? .landscapeRight : .portrait
            scene?.requestGeometryUpdate(.iOS(interfaceOrientations: wanted)) { error in
                let text: String = error.localizedDescription
                Task { @MainActor in FixtureWindow.turnError = text }
            }
        }
    }

    extension View {
        /// `-PaiFixtureWindowWidth <points>`: the app in a column that wide with the narrow size
        /// class, as a window beside another app gets it. The system's own window is not resized.
        @ViewBuilder
        func fixtureWindow() -> some View {
            if PaiFixtureLaunch.isEnabled(), let width = PaiFixtureLaunch.requestedWindowWidth() {
                environment(\.horizontalSizeClass, .compact)
                    .frame(width: CGFloat(width))
                    .frame(maxWidth: .infinity)
                    .background(Color.gray.ignoresSafeArea())
            } else {
                self
            }
        }
    }
#endif
