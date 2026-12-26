import SwiftUI

/// Tempo di concentrazione per giorno, salvato solo su questo Mac.
@MainActor
final class FocusStats: ObservableObject {
    /// Secondi per giorno, con chiave "2026-12-26".
    @Published private(set) var days: [String: Double] {
        didSet { Storage.save(days, to: "concentrazione.json") }
    }

    init() { days = Storage.load([String: Double].self, from: "concentrazione.json") ?? [:] }

    func add(_ seconds: TimeInterval) {
        guard seconds >= 1 else { return }
        days[Self.key(Date()), default: 0] += seconds
    }

    func clear() { days = [:] }

    /// Ultimi sette giorni, oggi per ultimo.
    var week: [(date: Date, seconds: Double)] {
        (-6...0).map { offset in
            let date = CalendarModel.date(offset)
            return (date, days[Self.key(date)] ?? 0)
        }
    }

    private static func key(_ date: Date) -> String {
        let c = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    static func text(_ seconds: Double) -> String {
        let minutes = Int(seconds / 60)
        return minutes < 60 ? "\(minutes) min" : "\(minutes / 60)h \(minutes % 60)m"
    }
}

/// Grafico della settimana, al posto del timer.
struct FocusChart: View {
    @ObservedObject var stats: FocusStats
    @ObservedObject var timer: TimerModel

    var body: some View {
        // Conta anche la sessione in corso.
        let week = stats.week.enumerated().map { $0.offset == 6 ? $0.element.seconds + timer.currentFocus : $0.element.seconds }
        let top = max(week.max() ?? 0, 1)
        VStack(alignment: .leading, spacing: 4) {
            Text(tr("Oggi", "Today")).font(.system(size: px(11))).foregroundStyle(.secondary)
            Text(FocusStats.text(week[6]))
                .font(.system(size: px(20), weight: .semibold, design: .rounded))
                .monospacedDigit()
            HStack(alignment: .bottom, spacing: 5) {
                ForEach(Array(stats.week.enumerated()), id: \.offset) { index, day in
                    VStack(spacing: 3) {
                        GeometryReader { geo in
                            Capsule()
                                .fill(Color.white.opacity(index == 6 ? 1 : 0.4))
                                .frame(height: max(3, geo.size.height * week[index] / top))
                                .frame(maxHeight: .infinity, alignment: .bottom)
                        }
                        Text(day.date, format: .dateTime.weekday(.narrow))
                            .font(.system(size: px(11), weight: .medium))
                            .foregroundStyle(Color.white.opacity(index == 6 ? 1 : 0.55))
                    }
                    .help("\(day.date.formatted(.dateTime.weekday(.wide).day())): \(FocusStats.text(week[index]))")
                }
            }
            .frame(maxHeight: .infinity)
            Text(tr("Settimana: \(FocusStats.text(week.reduce(0, +)))", "Week: \(FocusStats.text(week.reduce(0, +)))"))
                .font(.system(size: px(11)))
                .foregroundStyle(.secondary)
        }
        .lineLimit(1)
        .padding(.horizontal, 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }
}
