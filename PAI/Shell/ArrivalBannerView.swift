import PAIKit
import SwiftUI

/// The small banner a notification arriving while the app is open shows at the top, for a moment:
/// the app's own stand-in for the push it did not get. A tap opens Notifications; Back returns to
/// where it was.
///
/// A ringing alarm takes the same place and stays while it rings; a tap opens the Alarm app, which
/// stops it. Nothing shows on the Alarm screen itself, which stops the ring on its own.
struct ArrivalBannerView: View {
    let store: ArrivalBannerStore
    let alarms: RingingAlarmsStore
    let isOnAlarmScreen: Bool
    let onOpen: () -> Void
    let onOpenAlarm: () -> Void

    private var alarmTitle: String? { isOnAlarmScreen ? nil : alarms.bannerTitle }

    var body: some View {
        VStack {
            if let title = alarmTitle {
                banner(id: "alarm", title: title, symbol: "alarm.fill", label: "Alarm ringing") {
                    alarms.clear()
                    onOpenAlarm()
                }
            } else if let banner = store.current {
                self.banner(id: banner.id, title: banner.title, symbol: "bell.fill", label: "New notification") {
                    store.dismiss()
                    onOpen()
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.top, 6)
        .padding(.horizontal, 16)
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
        .transition(.move(edge: .top).combined(with: .opacity))
        .id(id)
    }
}
