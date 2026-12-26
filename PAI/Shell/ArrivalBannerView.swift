import PAIKit
import SwiftUI

/// The small banner a notification arriving while the app is open shows at the top, for a moment:
/// the app's own stand-in for the push it did not get. A tap opens Notifications; Back returns to
/// where it was.
///
/// A ringing alarm takes the same place and stays while it rings; a tap opens the Alarm app, which
/// stops it. Nothing shows on the Alarm screen itself, which stops the ring on its own.
///
/// It stands just under the navigation bar (and the search field attached to it), over the first
/// content row for the moment it is up, never over a control of the bar, and moves nothing: it is
/// an overlay, placed from the bar's measured bottom edge.
struct ArrivalBannerView: View {
    let store: ArrivalBannerStore
    let alarms: RingingAlarmsStore
    let isOnAlarmScreen: Bool
    let onOpen: () -> Void
    let onOpenAlarm: () -> Void

    /// Where the navigation bar ends, measured from the top of this view.
    @State private var barBottom: CGFloat = 0
    /// The gap between the bar and the pill.
    private static let gapBelowBar: CGFloat = 6

    private var alarmTitle: String? { isOnAlarmScreen ? nil : alarms.bannerTitle }

    var body: some View {
        VStack {
            if let title = alarmTitle {
                banner(id: "alarm", title: title, symbol: Sign.alarm.filled, label: "Alarm ringing") {
                    alarms.clear()
                    onOpenAlarm()
                }
            } else if let banner = store.current {
                self.banner(id: banner.id, title: banner.title, symbol: Sign.bell.filled, label: "New notification") {
                    store.dismiss()
                    onOpen()
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.top, barBottom + Self.gapBelowBar)
        .padding(.horizontal, 16)
        .background(NavigationBarBottomReader { bottom in barBottom = bottom }.allowsHitTesting(false))
        .fixtureFact(
            "arrivalBannerTop",
            alarmTitle != nil || store.current != nil ? String(Int(barBottom + Self.gapBelowBar)) : "idle"
        )
        .animation(.easeOut(duration: 0.2), value: store.current)
        .allowsHitTesting(store.current != nil || alarmTitle != nil)
    }

    private func banner(
        id: String, title: String, symbol: String, label: String, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: symbol)
                    .foregroundStyle(PaiPalette.primary400)
                Text(title)
                    .font(PaiTypography.captionEmphasized.font)
                    .foregroundStyle(.white)
                    .lineLimit(1)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(Capsule().fill(Color.black.opacity(0.85)))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(label): \(title)")
        .accessibilityIdentifier("arrival-banner")
        .transition(.offset(y: -Self.gapBelowBar).combined(with: .opacity))
        .id(id)
    }
}
