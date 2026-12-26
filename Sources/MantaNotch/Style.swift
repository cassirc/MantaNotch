import SwiftUI

/// Tasto del notch: si illumina sotto il mouse e si stringe quando lo premi.
struct NotchButton: ButtonStyle {
    var color = Color.white
    /// Opacità dello sfondo quando il mouse è altrove.
    var rest = 0.0
    /// Luce aggiunta sotto il mouse; con 0 resta solo l'effetto della pressione.
    var hover = 0.1
    /// Un raggio grande dà una pastiglia o un cerchio.
    var radius: CGFloat = 100
    /// Stringe lo sfondo rispetto all'area che riceve il clic.
    var inset: CGFloat = 0
    var squeeze: CGFloat = 0.93

    func makeBody(configuration: Configuration) -> some View {
        Face(style: self, configuration: configuration)
    }

    private struct Face: View {
        let style: NotchButton
        let configuration: ButtonStyleConfiguration
        @Environment(\.isEnabled) private var isEnabled
        @StateObject private var hovered = Local(false)

        var body: some View {
            let isLit = hovered.value && isEnabled
            configuration.label
                .background {
                    RoundedRectangle(cornerRadius: style.radius, style: .continuous)
                        .fill(style.color.opacity(style.rest + (isLit ? style.hover : 0)))
                        .padding(style.inset)
                }
                .contentShape(Rectangle())
                .opacity(isEnabled ? 1 : 0.4)
                .scaleEffect(configuration.isPressed ? style.squeeze : 1)
                .animation(.easeOut(duration: 0.15), value: isLit)
                .animation(.spring(response: 0.25, dampingFraction: 0.6), value: configuration.isPressed)
                .onHover { hovered.value = $0 }
        }
    }
}

/// Linea tra due sezioni, che svanisce alle estremità.
struct SectionLine: View {
    var body: some View {
        Rectangle()
            .fill(LinearGradient(stops: [.init(color: .clear, location: 0),
                                         .init(color: .white.opacity(0.16), location: 0.2),
                                         .init(color: .white.opacity(0.16), location: 0.8),
                                         .init(color: .clear, location: 1)],
                                 startPoint: .top, endPoint: .bottom))
            .frame(width: 1)
    }
}

struct ProgressBar: View {
    let value: Double
    var height: CGFloat = 5

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.18))
                Capsule().frame(width: geo.size.width * min(max(value, 0), 1))
            }
        }
        .frame(height: height)
    }
}

/// Barra della canzone: si ingrossa sotto il mouse, un clic sposta il punto di ascolto.
struct SeekBar: View {
    let music: MusicModel
    let elapsed: TimeInterval
    @StateObject private var hovered = Local(false)

    var body: some View {
        GeometryReader { geo in
            ProgressBar(value: music.length > 0 ? elapsed / music.length : 0, height: hovered.value ? 8 : 5)
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .onTapGesture { point in music.seek(to: point.x / geo.size.width) }
        }
        .animation(.easeOut(duration: 0.15), value: hovered.value)
        .onHover { hovered.value = $0 }
    }
}

/// Minuti e secondi, come "3:07".
func clockText(_ time: TimeInterval) -> String {
    let seconds = Int(time)
    return String(format: "%d:%02d", seconds / 60, seconds % 60)
}
