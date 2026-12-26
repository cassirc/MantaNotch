import SwiftUI

/// Prova di un avviso o di una luce: si vede solo nelle impostazioni, mai sullo schermo vero.
struct EffectDemo: Equatable {
    enum Kind: Equatable {
        case light(ChargeEffect.Kind)
        /// Avviso breve, come al cambio di brano.
        case alert
    }

    let id = UUID()
    let start = Date()
    let kind: Kind

    var light: ChargeEffect.Kind? {
        if case .light(let kind) = kind { return kind }
        return nil
    }

    /// Percentuale mostrata ai lati del notch.
    var percent: Int? {
        switch light {
        case .charge(let percent), .full(let percent): return percent
        case .critical: return 10
        default: return nil
        }
    }

    /// Ricarica, batteria scarica e carica completa: le sole prove che si vedono sullo schermo in miniatura.
    var isBattery: Bool {
        switch light {
        case .charge, .low, .critical, .full: return true
        default: return false
        }
    }

    var duration: Double { max(3, light?.duration ?? 0) }
}

/// Uno schermo in miniatura, sempre visibile, su cui girano le prove della batteria.
struct ScreenDemo: View {
    let demo: EffectDemo?

    /// Schermo disegnato in grande e poi rimpicciolito, con le proporzioni di un MacBook Pro.
    private static let size = CGSize(width: 756, height: 491)
    private static let width: CGFloat = 250
    private static let shape = NotchShape(topRadius: 3, bottomRadius: 7)

    /// Con una prova in corso il notch si allarga, come quando mostra qualcosa ai lati.
    private var notch: CGSize { CGSize(width: demo == nil ? 94 : 138, height: 18) }

    var body: some View {
        let scale = Self.width / Self.size.width
        ZStack(alignment: .top) {
            LinearGradient(colors: [Color(red: 0.3, green: 0.36, blue: 0.62), Color(red: 0.13, green: 0.14, blue: 0.26)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            Color.black.opacity(0.18).frame(height: 18)
            HStack(spacing: 7) {
                ForEach(0..<7, id: \.self) { _ in
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(Color.white.opacity(0.22))
                        .frame(width: 28, height: 28)
                }
            }
            .padding(7)
            .background(RoundedRectangle(cornerRadius: 13, style: .continuous).fill(Color.white.opacity(0.14)))
            .padding(.bottom, 8)
            .frame(maxHeight: .infinity, alignment: .bottom)

            if let demo, let light = demo.light {
                LightCanvas(start: demo.start, kind: light, shape: Self.shape, bar: notch).id(demo.id)
            }
            Self.shape.fill(Color.black).frame(width: notch.width, height: notch.height)
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .padding(9)
        .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Color.black))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(Color.white.opacity(0.2), lineWidth: 2))
        .scaleEffect(scale)
        .frame(width: Self.width + 18 * scale, height: (Self.size.height + 18) * scale)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 6)
        .animation(.spring(response: 0.42, dampingFraction: 0.75), value: demo)
        .accessibilityHidden(true)
    }
}
