import SwiftUI
import AppKit

/// Quanto è carica la batteria. Da qui prendono il colore luce, bagliore, icona e percentuale.
enum ChargeLevel {
    /// Fino al 10%, sotto il 25%, sotto il 50%, e tutto il resto.
    case critical, low, medium, high

    init(_ percent: Int) {
        switch percent {
        case ...10: self = .critical
        case ..<25: self = .low
        case ..<50: self = .medium
        default: self = .high
        }
    }

    var color: Color {
        switch self {
        case .critical, .low: return .red
        case .medium: return .yellow
        case .high: return .green
        }
    }
}

/// Quando si collega la corrente: una luce sale dall'angolo in basso a sinistra,
/// percorre il bordo dello schermo, gira attorno al notch e lo accende; poi tutto si spegne piano.
@MainActor
final class ChargeEffect {
    enum Kind: Equatable {
        /// Corrente collegata, con la percentuale della batteria.
        case charge(Int)
        /// Batteria al 20%, batteria al 10%.
        case low, critical
        /// Cuffie collegate, con la batteria se si conosce.
        case headphones(Int?)
        /// Carica arrivata al massimo.
        case full(Int)

        var duration: Double {
            switch self {
            case .charge(let percent): return ChargeLevel(percent) == .critical ? 3.6 : 3.2
            case .low: return 3 + wait
            case .critical: return 3.2 + wait
            case .full: return 2.2 + wait
            case .headphones: return 2.2 + wait
            }
        }

        /// Gli avvisi allargano il notch: la luce aspetta che si sia fermato, altrimenti il contorno
        /// acceso resterebbe staccato mentre il nero lo raggiunge.
        var wait: Double {
            if case .charge = self { return 0 }
            return 0.45
        }
    }

    private var panel: NotchPanel?
    private var end: Task<Void, Never>?

    func play(on screen: NSScreen, state: AppState, kind: Kind, below level: NSWindow.Level) {
        stop()
        // Finestra trasparente a tutto schermo: esiste solo durante l'animazione e lascia passare i clic.
        let panel = NotchPanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel],
                               backing: .buffered, defer: false)
        panel.level = NSWindow.Level(rawValue: level.rawValue - 1)
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.ignoresMouseEvents = true
        panel.animationBehavior = .none
        let reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let host = NSHostingView(rootView: ChargeView(state: state, start: Date(), kind: kind, moves: !reduced))
        host.sizingOptions = []
        host.safeAreaRegions = []
        panel.contentView = host
        panel.setFrame(screen.frame, display: true)
        panel.orderFrontRegardless()
        self.panel = panel
        end = Task { [weak self] in
            try? await Task.sleep(for: .seconds(kind.duration))
            if !Task.isCancelled { self?.stop() }
        }
    }

    private func stop() {
        end?.cancel()
        end = nil
        panel?.orderOut(nil)
        panel = nil
    }
}

/// Le luci sullo schermo vero: seguono la forma del notch in quel momento.
private struct ChargeView: View {
    @ObservedObject var state: AppState
    let start: Date
    let kind: ChargeEffect.Kind
    let moves: Bool

    var body: some View {
        LightCanvas(start: start, kind: kind, shape: state.shape, bar: state.currentSize, gap: state.topGap,
                    offset: state.isOpen ? 0 : state.closedOffset, moves: moves)
    }
}

/// Disegna le luci attorno a un notch in alto al centro. Serve anche alle prove nelle impostazioni.
struct LightCanvas: View {
    let start: Date
    let kind: ChargeEffect.Kind
    let shape: NotchShape
    let bar: CGSize
    var gap: CGFloat = 0
    var offset: CGFloat = 0
    var moves = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion

    /// Secondi dalla partenza alla fine del giro attorno al notch.
    private static let travel = 1.5
    /// Ritardo della coda sulla testa: la scia si allunga quando la luce accelera.
    private static let lag = 0.42
    private static let green = Tone(0.19, 0.9, 0.4)
    private static let red = Tone(1, 0.27, 0.23)
    private static let yellow = Tone(1, 0.8, 0.1)
    private static let white = Tone(1, 1, 1)

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 120)) { timeline in
            let time = max(0, timeline.date.timeIntervalSince(start) - kind.wait)
            let notch = shape
            Canvas { context, size in
                let rect = CGRect(x: size.width / 2 + offset - bar.width / 2, y: gap, width: bar.width, height: bar.height)
                switch kind {
                case .charge(let percent):
                    if moves, ChargeLevel(percent) == .critical {
                        drawTwinLights(context, size, notch, rect, time)
                    } else if moves {
                        drawLight(context, LightRoute(size: size, notch: notch, rect: rect), Self.tone(percent), time)
                    } else {
                        // Con "Riduci movimento" resta solo il bagliore.
                        drawGlow(context, notch.outline(in: rect), Self.tone(percent), Self.envelope(time, rise: 0.4, hold: 1.6, fall: 1.2))
                    }
                case .low:
                    // Due pulsazioni lente.
                    let wave = time < 3 ? sin(time / 1.5 * .pi) : 0
                    drawGlow(context, notch.outline(in: rect), Self.red, wave * wave)
                case .critical:
                    let strength = moves ? Self.blink(time) : Self.envelope(time, rise: 0.4, hold: 2, fall: 1)
                    for border in LightRoute.border(size: size, notch: notch, rect: rect) {
                        drawGlow(context, border, Self.red, strength)
                    }
                case .full:
                    // Un solo lampeggio, su tutto il bordo.
                    for border in LightRoute.border(size: size, notch: notch, rect: rect) {
                        drawGlow(context, border, Self.green, Self.envelope(time, rise: 0.45, hold: 0.8, fall: 1.3))
                    }
                case .headphones(let percent):
                    // Scariche: nessuna luce.
                    if let percent, percent <= HeadphonesModel.lowPercent { break }
                    drawGlow(context, notch.outline(in: rect), Tone(1, 1, 1),
                             Self.envelope(time, rise: 0.4, hold: 0.8, fall: 1.2) * 0.6)
                }
            }
        }
        .allowsHitTesting(false)
    }

    private static func tone(_ percent: Int) -> Tone {
        switch ChargeLevel(percent) {
        case .critical, .low: return red
        case .medium: return yellow
        case .high: return green
        }
    }

    // MARK: Curve

    /// Parte e arriva senza scatti.
    private static func ease(_ value: Double) -> Double {
        let u = min(1, max(0, value))
        return u * u * u * (u * (6 * u - 15) + 10)
    }

    /// Sale, resta acceso e si spegne piano.
    private static func envelope(_ time: Double, rise: Double, hold: Double, fall: Double) -> Double {
        ease(time / rise) * (1 - ease((time - hold) / fall))
    }

    /// Tre lampeggi lenti, poco più di uno al secondo: si accendono in fretta e si spengono piano.
    private static func blink(_ time: Double) -> Double {
        let turn = (time - 0.15) / 0.95
        guard turn >= 0, turn < 3 else { return 0 }
        let part = turn - turn.rounded(.down)
        return ease(part / 0.32) * (1 - ease((part - 0.32) / 0.68))
    }

    // MARK: Luce

    /// Una sola luce corre lungo il bordo, gira attorno al notch e lo lascia acceso.
    private func drawLight(_ context: GraphicsContext, _ route: LightRoute, _ tone: Tone, _ time: Double) {
        let head = route.length * Self.ease(time / Self.travel)
        let tail = route.length * Self.ease((time - Self.lag) / Self.travel)
        if head > route.edge {
            // Il contorno si accende dove la luce è già passata.
            drawGlow(context, route.part(route.edge, head), tone, 1 - Self.ease((time - 2.05) / 1.05))
        }
        drawTrails(context, [Trail(route: route, tail: tail, head: head)], from: tone, to: tone)
    }

    /// Secondi per arrivare al notch, con due luci.
    private static let approach = 1.55

    private struct Trail {
        let route: LightRoute
        let tail: Double
        let head: Double
    }

    /// Batteria critica: due luci partono insieme dall'angolo, una per il lato corto e una per quello lungo.
    ///
    /// Un percorso è il doppio dell'altro, ma arrivano al notch nello stesso istante e alla stessa
    /// velocità, poi ne percorrono metà ciascuna e si chiudono al centro.
    private func drawTwinLights(_ context: GraphicsContext, _ size: CGSize, _ notch: NotchShape, _ rect: CGRect, _ time: Double) {
        let routes = [false, true].map { LightRoute(size: size, notch: notch, rect: rect, isLong: $0) }
        // Nei riquadri di prova il notch è grande rispetto allo schermo: serve un arrivo più morbido.
        let isTight = routes[0].edge < 6 * (routes[0].length - routes[0].edge)
        let trails = routes.map {
            Trail(route: $0, tail: Self.twin(time - Self.lag, $0, isTight), head: Self.twin(time, $0, isTight))
        }
        let glow = 1 - Self.ease((time - 2.45) / 1.05)
        if notch.isIsland {
            // Dell'isola le luci toccano solo la metà bassa: il contorno si accende intero.
            drawGlow(context, notch.outline(in: rect), Self.red, glow * Self.ease((time - Self.approach) / 0.6))
        } else {
            for trail in trails where trail.head > trail.route.edge {
                drawGlow(context, trail.route.part(trail.route.edge, trail.head), Self.red, glow)
            }
        }
        // Testa rossa e scia gialla; con meno bianco, perché il rosso si veda.
        drawTrails(context, trails, from: Self.yellow, to: Self.red, whiteness: 0.12)
    }

    /// Strada fatta da una delle due luci. Il giro del notch è identico per entrambe; prima, una curva
    /// che parte da ferma e ci si aggancia con la stessa velocità e la stessa accelerazione: niente strappi.
    private static func twin(_ time: Double, _ route: LightRoute, _ isTight: Bool) -> Double {
        guard time > 0 else { return 0 }
        let half = route.length - route.edge
        let closing = isTight ? 0.9 : 0.6
        let power: Double = isTight ? 2 : 3
        if time >= approach {
            let u = min(1, (time - approach) / closing)
            return route.edge + half * (1 - pow(1 - u, power))
        }
        let u = time / approach
        if isTight {
            let speed = min(power * half / closing * approach, 3 * route.edge)
            return u * u * (3 * route.edge - speed + u * (speed - 2 * route.edge))
        }
        let speed = 3 * half / closing * approach
        let slowing = -6 * half / (closing * closing) * approach * approach
        let a: Double = 10 * route.edge - 4 * speed + slowing / 2
        let b: Double = -15 * route.edge + 7 * speed - slowing
        let c: Double = 6 * route.edge - 3 * speed + slowing / 2
        return u * u * u * (a + u * (b + u * c))
    }

    /// Scie da un punto all'altro dei percorsi, dal colore della coda a quello della testa, schiarita verso il bianco.
    private func drawTrails(_ context: GraphicsContext, _ trails: [Trail], from tailTone: Tone, to headTone: Tone, whiteness: Double = 0.92) {
        let visible = trails.filter { $0.head - $0.tail > 0.5 }
        guard !visible.isEmpty else { return }
        // Alone largo, alone stretto, linea nitida con la testa quasi bianca.
        let layers: [(blur: CGFloat, width: Double, alpha: Double, whitens: Bool)] =
            [(22, 22, 0.05, false), (6, 6, 0.08, false), (0, 2.2, 0.13, true)]
        // Tratti sempre più corti, uno sull'altro: si sommano verso la testa e la scia sfuma da sola.
        let steps = 28
        let parts: [[Path]] = visible.map { trail in
            (0..<steps).map { trail.route.part(trail.tail + (trail.head - trail.tail) * Double($0) / Double(steps), trail.head) }
        }
        for layer in layers {
            var soft = context
            if layer.blur > 0 { soft.addFilter(.blur(radius: layer.blur)) }
            soft.drawLayer { inner in
                for i in 0..<steps {
                    let k = Double(i) / Double(steps)
                    var tone = tailTone.mixed(with: headTone, (k - 0.12) * 2.6)
                    if layer.whitens { tone = tone.mixed(with: Self.white, min(whiteness, (k - 0.35) * 2)) }
                    let style = StrokeStyle(lineWidth: layer.width * (0.35 + 0.65 * k), lineCap: .round)
                    for trail in parts {
                        inner.stroke(trail[i], with: .color(tone.color.opacity(layer.alpha)), style: style)
                    }
                }
            }
        }
    }

    private func drawGlow(_ context: GraphicsContext, _ line: Path, _ tone: Tone, _ strength: Double) {
        guard strength > 0 else { return }
        let layers: [(blur: CGFloat, width: CGFloat, color: Color, alpha: Double)] =
            [(24, 20, tone.color, 0.55), (8, 7, tone.color, 0.7), (0, 1.4, tone.mixed(with: Self.white, 0.45).color, 0.95)]
        for layer in layers {
            var soft = context
            if layer.blur > 0 { soft.addFilter(.blur(radius: layer.blur)) }
            soft.stroke(line, with: .color(layer.color.opacity(layer.alpha * strength)), lineWidth: layer.width)
        }
    }
}

/// Colore che si può sfumare in un altro.
private struct Tone {
    var red, green, blue: Double

    init(_ red: Double, _ green: Double, _ blue: Double) {
        self.red = red
        self.green = green
        self.blue = blue
    }

    var color: Color { Color(red: red, green: green, blue: blue) }

    func mixed(with other: Tone, _ amount: Double) -> Tone {
        let k = min(1, max(0, amount))
        return Tone(red + (other.red - red) * k, green + (other.green - green) * k, blue + (other.blue - blue) * k)
    }
}

/// Percorso della luce: dall'angolo in basso a sinistra, lungo il bordo dello schermo e poi attorno al notch.
private struct LightRoute {
    let path: Path
    /// Lunghezza fino all'inizio del notch.
    let edge: Double
    let length: Double

    private static let corner: CGFloat = 14   // angolo arrotondato dello schermo
    private static let inset: CGFloat = 0.7

    /// Una luce sola, che fa tutto il giro del notch.
    init(size: CGSize, notch: NotchShape, rect: CGRect) {
        let approach = Self.shortSide(size, notch, rect)
        var path = approach
        notch.addOutline(to: &path, in: rect)
        self.init(approach, path)
    }

    /// Una delle due luci, che si ferma a metà del notch. `isLong`: passa in basso e a destra.
    init(size: CGSize, notch: NotchShape, rect: CGRect, isLong: Bool) {
        // Il lato lungo è disegnato come il corto e poi riflesso rispetto al centro del notch.
        let approach = isLong ? Self.longSide(size, notch, rect) : Self.shortSide(size, notch, rect)
        var path = approach
        notch.addHalfOutline(to: &path, in: rect)
        let mirror = CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: 2 * rect.midX, ty: 0)
        self.init(approach, isLong ? path.applying(mirror) : path)
    }

    private init(_ approach: Path, _ path: Path) {
        self.path = path
        edge = Self.measure(approach)
        length = edge + Self.measure(path) - Self.measure(approach)
    }

    func part(_ from: Double, _ to: Double) -> Path {
        path.trimmedPath(from: min(1, max(0, from / length)), to: min(1, max(0, to / length)))
    }

    /// Tutto il bordo dello schermo, compreso il contorno del notch.
    static func border(size: CGSize, notch: NotchShape, rect: CGRect) -> [Path] {
        let frame = CGRect(origin: .zero, size: size).insetBy(dx: inset, dy: inset)
        if notch.isIsland {
            return [Path(roundedRect: frame, cornerRadius: corner), notch.path(in: rect)]
        }
        var path = Path()
        path.move(to: CGPoint(x: frame.minX, y: frame.maxY - corner))
        addTop(to: &path, left: frame.minX, notch, rect)
        notch.addOutline(to: &path, in: rect)
        path.addLine(to: CGPoint(x: frame.maxX - corner, y: frame.minY))
        path.addQuadCurve(to: CGPoint(x: frame.maxX, y: frame.minY + corner), control: CGPoint(x: frame.maxX, y: frame.minY))
        path.addLine(to: CGPoint(x: frame.maxX, y: frame.maxY - corner))
        path.addQuadCurve(to: CGPoint(x: frame.maxX - corner, y: frame.maxY), control: CGPoint(x: frame.maxX, y: frame.maxY))
        path.addLine(to: CGPoint(x: frame.minX + corner, y: frame.maxY))
        path.addQuadCurve(to: CGPoint(x: frame.minX, y: frame.maxY - corner), control: CGPoint(x: frame.minX, y: frame.maxY))
        path.closeSubpath()
        return [path]
    }

    /// Dal basso a sinistra, su per il lato e lungo il bordo alto fino al notch.
    private static func shortSide(_ size: CGSize, _ notch: NotchShape, _ rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: inset, y: size.height - inset))
        addTop(to: &path, left: inset, notch, rect)
        return path
    }

    /// Lungo il bordo basso e su per il lato destro, visto allo specchio.
    private static func longSide(_ size: CGSize, _ notch: NotchShape, _ rect: CGRect) -> Path {
        let left = 2 * rect.midX - size.width + inset
        let bottom = size.height - inset
        var path = Path()
        path.move(to: CGPoint(x: 2 * rect.midX - inset, y: bottom))
        path.addLine(to: CGPoint(x: left + corner, y: bottom))
        path.addQuadCurve(to: CGPoint(x: left, y: bottom - corner), control: CGPoint(x: left, y: bottom))
        addTop(to: &path, left: left, notch, rect)
        return path
    }

    /// Dal lato all'angolo in alto, e poi fino al punto in cui comincia il notch.
    private static func addTop(to path: inout Path, left: CGFloat, _ notch: NotchShape, _ rect: CGRect) {
        let first = notch.start(in: rect)
        // Verso l'isola la luce lascia il bordo con una curva; il notch invece lo tocca già.
        let turn: CGFloat = notch.isIsland ? 26 : 0
        path.addLine(to: CGPoint(x: left, y: corner))
        path.addQuadCurve(to: CGPoint(x: left + corner, y: inset), control: CGPoint(x: left, y: inset))
        path.addLine(to: CGPoint(x: max(first.x - turn, left + corner), y: inset))
        if notch.isIsland { path.addQuadCurve(to: first, control: CGPoint(x: first.x, y: inset)) }
    }

    /// Lunghezza di un percorso, con le curve misurate a piccoli tratti.
    private static func measure(_ path: Path) -> Double {
        var total = 0.0
        var last = CGPoint.zero
        func add(_ point: CGPoint) {
            total += Double(hypot(point.x - last.x, point.y - last.y))
            last = point
        }
        func curve(_ point: (CGFloat) -> CGPoint) {
            for i in 1...12 { add(point(CGFloat(i) / 12)) }
        }
        path.forEach { element in
            let from = last
            switch element {
            case .move(let to): last = to
            case .line(let to): add(to)
            case .quadCurve(let to, let c):
                curve { t in
                    let u = 1 - t
                    return CGPoint(x: u * u * from.x + 2 * u * t * c.x + t * t * to.x,
                                   y: u * u * from.y + 2 * u * t * c.y + t * t * to.y)
                }
            case .curve(let to, let c1, let c2):
                curve { t in
                    let u = 1 - t
                    let a = u * u * u, b = 3 * u * u * t, c = 3 * u * t * t, d = t * t * t
                    return CGPoint(x: a * from.x + b * c1.x + c * c2.x + d * to.x,
                                   y: a * from.y + b * c1.y + c * c2.y + d * to.y)
                }
            case .closeSubpath: break
            }
        }
        return total
    }
}
