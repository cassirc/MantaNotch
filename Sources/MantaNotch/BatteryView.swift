import SwiftUI

/// Riquadro con i dettagli della batteria, sotto la percentuale.
struct BatteryView: View {
    @ObservedObject var battery: BatteryModel
    /// Distanza della punta dal bordo destro.
    let arrow: CGFloat

    static let size = CGSize(width: 240, height: 200)

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Group {
                    Image(systemName: battery.icon).font(.system(size: 17))
                    Text("\(battery.percent)%").font(.system(size: 17, weight: .semibold))
                }
                .foregroundStyle(battery.needsCharge ? Color.red : Color.white)
                Spacer()
                Text(battery.status)
                    .font(.system(size: 12, weight: battery.needsCharge ? .semibold : .regular))
                    .foregroundStyle(battery.needsCharge ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary))
            }
            Rectangle().fill(Color.white.opacity(0.15)).frame(height: 1).padding(.vertical, 10)
            VStack(spacing: 7) {
                row(tr("Alimentazione", "Power source"), battery.isPlugged ? tr("Rete elettrica", "Power adapter") : tr("Batteria", "Battery"))
                row(battery.isPlugged ? tr("Tempo alla carica", "Time to full") : tr("Tempo rimasto", "Time left"), battery.timeText)
                row(tr("Cicli", "Cycles"), battery.details.map { "\($0.cycles)" } ?? "—")
                row(tr("Tensione", "Voltage"), battery.details.map { number($0.volts, digits: 2) + " V" } ?? "—")
                row(tr("Potenza", "Power"), battery.details.map { power($0) } ?? "—")
            }
        }
        .monospacedDigit()
        .padding(.horizontal, 16)
        .padding(.top, Bubble.arrowHeight)
        .frame(width: Self.size.width, height: Self.size.height)
        .background(Bubble(arrow: arrow).fill(Color(white: 0.13)))
        .overlay(Bubble(arrow: arrow).stroke(Color.white.opacity(0.18), lineWidth: 1))
        .shadow(color: .black.opacity(0.5), radius: 12, y: 4)
        .contentShape(Rectangle())
        .task {
            // Aggiorna i dati solo mentre il riquadro è visibile.
            while !Task.isCancelled {
                battery.refresh()
                battery.refreshDetails()
                try? await Task.sleep(nanoseconds: 2_000_000_000)
            }
        }
    }

    private func row(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title).foregroundStyle(.secondary)
            Spacer()
            Text(value).fontWeight(.semibold)
        }
        .font(.system(size: 12))
    }

    private func power(_ d: BatteryModel.Details) -> String {
        let arrow = d.watts < -0.05 ? "↓ " : d.watts > 0.05 ? "↑ " : ""
        return arrow + number(abs(d.watts), digits: 1) + " W"
    }

    private func number(_ value: Double, digits: Int) -> String {
        value.formatted(.number.precision(.fractionLength(digits)))
    }
}

/// Rettangolo arrotondato con la punta verso l'alto.
struct Bubble: Shape {
    static let arrowHeight: CGFloat = 8
    let arrow: CGFloat

    func path(in r: CGRect) -> Path {
        let top = r.minY + Self.arrowHeight, radius: CGFloat = 16, x = r.maxX - arrow
        var p = Path()
        p.move(to: CGPoint(x: x - 9, y: top))
        p.addLine(to: CGPoint(x: x, y: r.minY))
        p.addLine(to: CGPoint(x: x + 9, y: top))
        p.addArc(tangent1End: CGPoint(x: r.maxX, y: top), tangent2End: CGPoint(x: r.maxX, y: r.maxY), radius: radius)
        p.addArc(tangent1End: CGPoint(x: r.maxX, y: r.maxY), tangent2End: CGPoint(x: r.minX, y: r.maxY), radius: radius)
        p.addArc(tangent1End: CGPoint(x: r.minX, y: r.maxY), tangent2End: CGPoint(x: r.minX, y: top), radius: radius)
        p.addArc(tangent1End: CGPoint(x: r.minX, y: top), tangent2End: CGPoint(x: x - 9, y: top), radius: radius)
        p.closeSubpath()
        return p
    }
}
