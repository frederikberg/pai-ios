import PAIKit
import SwiftUI

/// A day: the quick choices, then any day of a month.
struct TodoDayPickerScreen: View {
    let title: String
    let today: String
    var maxDate: String?
    /// Nil means "none".
    var clearLabel: String?
    let onPick: (String?) -> Void

    @State private var picked = Date()

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(TodoWords.quickDays(today).filter { maxDate == nil || $0.date <= maxDate! }, id: \.date) {
                        quick in
                        Button {
                            onPick(quick.date)
                        } label: {
                            HStack {
                                Text(quick.label)
                                Spacer()
                                Text(TodoWords.dayHeading(quick.date, today: today).label)
                                    .foregroundStyle(PaiPalette.Semantic.textMuted)
                            }
                        }
                    }
                    if let clearLabel {
                        Button(clearLabel, role: .destructive) { onPick(nil) }
                    }
                }
                Section {
                    DatePicker("Day", selection: $picked, displayedComponents: .date)
                        .datePickerStyle(.graphical)
                    Button("Choose this day") { onPick(Self.iso(picked)) }
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    static func iso(_ date: Date) -> String {
        let parts = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    /// The day `iso` writes, as noon of it on this phone's calendar; nil for anything else.
    static func date(_ day: String) -> Date? {
        let parts: [Int] = day.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return Calendar.current.date(
            from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: 12))
    }
}
