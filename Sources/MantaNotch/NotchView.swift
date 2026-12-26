import SwiftUI

/// Notch con angoli superiori svasati e inferiori arrotondati, oppure isola staccata dal bordo.
struct NotchShape: Shape {
    var topRadius: CGFloat
    var bottomRadius: CGFloat
    var isIsland = false

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(topRadius, bottomRadius) }
        set { topRadius = newValue.first; bottomRadius = newValue.second }
    }

    func path(in r: CGRect) -> Path {
        var p = outline(in: r)
        p.closeSubpath()
        return p
    }

    /// Dove comincia il contorno: in alto a sinistra per il notch, a metà del lato sinistro per l'isola.
    func start(in r: CGRect) -> CGPoint {
        isIsland ? CGPoint(x: r.minX, y: r.midY) : CGPoint(x: r.minX - topRadius, y: r.minY)
    }

    /// Solo il contorno visibile: il notch non ha il lato sul bordo dello schermo.
    func outline(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: start(in: r))
        addOutline(to: &p, in: r)
        return p
    }

    /// Raggio in basso, ridotto se la forma è piccola.
    func bottom(in r: CGRect) -> CGFloat {
        isIsland ? max(0, min(bottomRadius, r.height / 2, r.width / 2)) : min(bottomRadius, r.height - topRadius)
    }

    /// Continua un percorso già arrivato al punto di partenza.
    func addOutline(to p: inout Path, in r: CGRect) {
        let b = bottom(in: r)
        if isIsland {
            let topLeft = CGPoint(x: r.minX, y: r.minY), topRight = CGPoint(x: r.maxX, y: r.minY)
            let bottomLeft = CGPoint(x: r.minX, y: r.maxY), bottomRight = CGPoint(x: r.maxX, y: r.maxY)
            p.addArc(tangent1End: bottomLeft, tangent2End: bottomRight, radius: b)
            p.addArc(tangent1End: bottomRight, tangent2End: topRight, radius: b)
            p.addArc(tangent1End: topRight, tangent2End: topLeft, radius: b)
            p.addArc(tangent1End: topLeft, tangent2End: bottomLeft, radius: b)
            p.addLine(to: start(in: r))
            return
        }
        let t = topRadius
        p.addQuadCurve(to: CGPoint(x: r.minX, y: r.minY + t), control: CGPoint(x: r.minX, y: r.minY))
        p.addLine(to: CGPoint(x: r.minX, y: r.maxY - b))
        p.addQuadCurve(to: CGPoint(x: r.minX + b, y: r.maxY), control: CGPoint(x: r.minX, y: r.maxY))
        p.addLine(to: CGPoint(x: r.maxX - b, y: r.maxY))
        p.addQuadCurve(to: CGPoint(x: r.maxX, y: r.maxY - b), control: CGPoint(x: r.maxX, y: r.maxY))
        p.addLine(to: CGPoint(x: r.maxX, y: r.minY + t))
        p.addQuadCurve(to: CGPoint(x: r.maxX + t, y: r.minY), control: CGPoint(x: r.maxX, y: r.minY))
    }

    /// Come `addOutline`, ma si ferma in basso al centro.
    func addHalfOutline(to p: inout Path, in r: CGRect) {
        let b = bottom(in: r)
        if !isIsland {
            p.addQuadCurve(to: CGPoint(x: r.minX, y: r.minY + topRadius), control: CGPoint(x: r.minX, y: r.minY))
        }
        p.addLine(to: CGPoint(x: r.minX, y: r.maxY - b))
        p.addQuadCurve(to: CGPoint(x: r.minX + b, y: r.maxY), control: CGPoint(x: r.minX, y: r.maxY))
        p.addLine(to: CGPoint(x: r.midX, y: r.maxY))
    }
}

/// Il contenuto emerge dal notch: cresce dall'alto e passa da sfocato a nitido.
struct Reveal: ViewModifier {
    let progress: Double

    func body(content: Content) -> some View {
        content
            .scaleEffect(0.7 + 0.3 * progress, anchor: .top)
            .blur(radius: 14 * (1 - progress))
            .opacity(progress)
    }
}

/// Passaggio da una frase all'altra del testo: verso l'alto, verso sinistra o verso destra.
struct LyricSlide: ViewModifier {
    /// Da dove arriva la frase; zero quando è al suo posto.
    var offset = CGSize.zero
    var isLeaving = false

    private static let up = CGSize(width: 0, height: 14)
    private static let left = CGSize(width: 60, height: 0)
    private static let right = CGSize(width: -60, height: 0)
    private static let order = [up, left, right, up, right, left]

    static func path(_ line: Int) -> CGSize {
        // Con "Riduci movimento" la frase cambia solo sfumando.
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? CGSize(width: 0, height: 0.01) : order[line % order.count]
    }

    func body(content: Content) -> some View {
        let isMoved = offset != .zero, side: CGFloat = isLeaving ? -1 : 1
        content
            .offset(x: offset.width * side, y: offset.height * side)
            .blur(radius: isMoved ? 4 : 0)
            .opacity(isMoved ? 0 : 1)
    }
}

/// Passaggio da una pagina all'altra.
struct PageFade: ViewModifier {
    let progress: Double
    var side: CGFloat = 0
    var shrink = 0.0

    func body(content: Content) -> some View {
        content
            .scaleEffect(1 - shrink * (1 - progress))
            .offset(x: side * (1 - progress))
            .blur(radius: 10 * (1 - progress))
            .opacity(progress)
    }
}

struct NotchView: View {
    @ObservedObject var state: AppState
    @ObservedObject private var settings: Settings
    @ObservedObject private var music: MusicModel
    @ObservedObject private var timer: TimerModel
    @ObservedObject private var battery: BatteryModel
    @ObservedObject private var share: ShareModel
    /// Icona di pagina sotto il mouse.
    @StateObject private var hoveredPage = Local<Page?>(nil)
    /// Dov'era il mouse all'ultimo cambio di pagina, e quando.
    @StateObject private var lastSwitch = Local(CGPoint.zero)
    @StateObject private var switchDate = Local(Date.distantPast)

    init(state: AppState) {
        self.state = state
        settings = state.settings
        music = state.music
        timer = state.timer
        battery = state.battery
        share = state.share
    }

    var body: some View {
        notch
            .onChange(of: heardPlayer, initial: true) { _, player in state.sound.follow(player) }
            .task(id: state.wantsLyric ? [music.title, music.artist, "\(Int(music.length))"] : []) {
                guard state.wantsLyric, music.length > 0 else { return }
                await state.lyrics.load(title: music.title, artist: music.artist, duration: music.length)
            }
            .task(id: state.wantsLyric && !state.isOpen && !state.isConcealed) {
                guard state.wantsLyric, !state.isOpen, !state.isConcealed else { return }
                await state.followLyric()
            }
    }

    @ViewBuilder private var notch: some View {
        let size = state.currentSize
        let shape = state.shape
        let background = state.isOpen ? settings.config.background : .black
        ZStack(alignment: .top) {
            surface(background, shape)
            if state.isOpen {
                openContent
                    .frame(width: state.openSize.width, height: state.openSize.height)
                    .transition(.modifier(active: Reveal(progress: 0), identity: Reveal(progress: 1)))
            } else {
                VStack(spacing: 0) {
                    closedContent.frame(height: state.sneak == nil && state.lyric == nil && state.shot == nil ? size.height : state.notchSize.height)
                    if let shot = state.shot {
                        ScreenshotView(shot: shot, shelf: state.shelf) { state.closeShot() }
                    } else if let sneak = state.sneak {
                        sneakLine(sneak)
                    } else if let lyric = state.lyric {
                        ZStack { lyricLine(lyric) }
                            .frame(width: AppState.sneakWidth, height: AppState.sneakHeight - 4)
                            .transition(.opacity)
                    }
                }
                    .frame(width: size.width, height: size.height, alignment: .top)
                    .transition(.opacity)
            }
        }
        .frame(width: size.width, height: size.height)
        .clipShape(shape)
        .background {
            // Dietro satinato e vetro il nero si vedrebbe.
            if background == .black {
                shape.fill(Color.black)
                    .shadow(color: .black.opacity(state.isOpen && settings.config.showShadow ? 0.55 : 0), radius: 14, y: 5)
            }
        }
        .overlay(alignment: .topTrailing) {
            if state.isOpen, state.showBattery {
                ZStack(alignment: .topTrailing) {
                    // Un clic fuori dal riquadro lo chiude.
                    Color.clear
                        .contentShape(Rectangle())
                        .onTapGesture { withAnimation(settings.animation) { state.showBattery = false } }
                        .frame(width: size.width, height: size.height)
                    BatteryView(battery: battery, arrow: batteryArrow)
                        .padding(.trailing, AppState.batteryInset + state.headerInset)
                        .padding(.top, state.headerHeight)
                }
                .transition(.scale(scale: 0.9, anchor: .topTrailing).combined(with: .opacity))
            }
        }
        .opacity(state.isHidden ? 0 : 1)
        .offset(x: state.isOpen ? 0 : state.closedOffset)
        .padding(.top, state.topGap)
        .animation(settings.animation, value: state.activity)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .foregroundStyle(.white)
        .tint(settings.accent)
        .environment(\.colorScheme, .dark)
    }

    @ViewBuilder private func surface(_ background: PanelBackground, _ shape: NotchShape) -> some View {
        switch background {
        case .black:
            shape.fill(Color.black)
        case .frosted:
            FrostedView().overlay(Color.black.opacity(0.35))
        case .glass:
            if #available(macOS 26.0, *) {
                Color.clear.glassEffect(.regular, in: shape)
            } else {
                FrostedView().overlay(Color.black.opacity(0.2))
            }
        }
    }

    // MARK: Chiuso

    @ViewBuilder private var closedContent: some View {
        HStack(spacing: 0) {
            ZStack {
                switch state.activity {
                case .music: Artwork(image: music.artwork, size: state.closedArtwork, radius: 7)
                case .musicAndTimer:
                    HStack(spacing: 6) {
                        Artwork(image: music.artwork, size: state.closedArtwork, radius: 7)
                        songBars
                    }
                case .timer: Image(systemName: "timer")
                case .charging, .full: Image(systemName: battery.icon).foregroundStyle(ChargeLevel(battery.percent).color)
                case .critical: Image(systemName: "battery.0percent").foregroundStyle(.red)
                case .none, .power: EmptyView()
                }
            }
            .frame(width: state.leftWidth)
            Spacer(minLength: 0)
            ZStack {
                switch state.activity {
                case .music, .musicAndTimer:
                    if state.showControls {
                        quickControls.transition(.opacity.combined(with: .scale(scale: 0.7, anchor: .leading)))
                    } else if state.activity == .musicAndTimer {
                        timerLabel.transition(.opacity)
                    } else {
                        songBars.transition(.opacity)
                    }
                case .timer: timerLabel
                case .charging, .full: Text("\(battery.percent)%").monospacedDigit().foregroundStyle(ChargeLevel(battery.percent).color)
                case .critical: Text("\(battery.percent)%").monospacedDigit().foregroundStyle(.red)
                case .power: Image(systemName: "power").foregroundStyle(.white)
                case .none: EmptyView()
                }
            }
            .frame(width: state.rightWidth)
        }
        .font(.system(size: 11, weight: .semibold))
        .foregroundStyle(settings.accent)
        .opacity(state.activity == .none ? 0 : 1)
    }

    /// Più tenue quando il timer è in pausa.
    private var timerLabel: some View {
        Text(timer.label).monospacedDigit().lineLimit(1).fixedSize().opacity(timer.isRunning ? 1 : 0.5)
    }

    /// Colore della copertina, spento come nelle barre di macOS.
    private var songColor: Color { music.softTint ?? Color(white: 0.7) }

    /// Il player da ascoltare: solo con l'opzione accesa e le barre visibili.
    private var heardPlayer: Player? {
        guard settings.config.liveBars, music.isPlaying, state.activity.showsMusic, !state.isOpen, !state.isConcealed else { return nil }
        return music.player
    }

    private var songBars: some View {
        Bars(playing: music.isPlaying && !state.isConcealed, colors: music.barColors,
             levels: settings.config.liveBars ? state.sound.levels : nil)
            .foregroundStyle(songColor)
    }

    private var quickControls: some View {
        HStack(spacing: 5) {
            quickButton("backward.fill", tr("Precedente", "Previous")) { music.previous() }
            quickButton(music.isPlaying ? "pause.fill" : "play.fill",
                        music.isPlaying ? tr("Pausa", "Pause") : tr("Riproduci", "Play")) { music.playPause() }
            quickButton("forward.fill", tr("Successivo", "Next")) { music.next() }
        }
    }

    private var buttonSize: CGFloat { min(27, state.notchSize.height - 4) }

    private func quickButton(_ icon: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(songColor)
                .frame(width: buttonSize, height: buttonSize)
                .contentTransition(.symbolEffect(.replace))
                .animation(.easeOut(duration: 0.2), value: icon)
        }
        .buttonStyle(NotchButton(color: songColor, rest: 0.16))
        .accessibilityLabel(label)
    }

    private func sneakLine(_ sneak: AppState.Sneak) -> some View {
        HStack(spacing: 5) {
            Image(systemName: sneak.icon).foregroundStyle(sneak.color ?? settings.accent)
            Text(sneak.text).lineLimit(1)
                .foregroundStyle(sneak.colorsText ? AnyShapeStyle(sneak.color ?? .red) : AnyShapeStyle(.foreground))
        }
        .font(.system(size: 10, weight: .medium))
        .padding(.horizontal, 12)
        .frame(height: AppState.sneakHeight - 4)
        .transition(.opacity)
    }

    /// Una frase del testo, grande come l'avviso del brano. Entra da un lato sempre diverso
    /// e spinge via la precedente nella stessa direzione.
    private func lyricLine(_ line: LyricLine) -> some View {
        Text(line.text)
            .lineLimit(1)
            .minimumScaleFactor(0.75)
            .font(.system(size: 10, weight: .medium))
            .padding(.horizontal, 12)
            .id(line.id)
            .transition(.asymmetric(
                insertion: .modifier(active: LyricSlide(offset: LyricSlide.path(line.id)), identity: LyricSlide()),
                removal: .modifier(active: LyricSlide(offset: LyricSlide.path(line.id + 1), isLeaving: true), identity: LyricSlide())))
    }

    // MARK: Aperto

    private var openContent: some View {
        VStack(spacing: 0) {
            header.padding(.horizontal, state.headerInset)
            ZStack {
                switch state.page {
                case .home: HomeView(state: state, settings: settings, widgets: state.homeWidgets, devices: state.devices).transition(slide)
                case .files: ShelfView(shelf: state.shelf, nearby: state.nearby, share: state.share, showNearby: settings.config.nearby, showExtensions: settings.config.showExtensions).transition(slide)
                case .clipboard: ClipboardView(clipboard: state.clipboard, state: state).transition(slide)
                case .music:
                    MusicPage(music: music, lyrics: state.lyrics, showLyrics: settings.config.showLyrics).transition(slide)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(.horizontal, settings.config.edgePadding)
        .padding(.bottom, 6)
        .contentShape(Rectangle())
        // Musica, codice QR e puntina tengono aperto: si chiude con un clic fuori dai comandi.
        .gesture(TapGesture().onEnded { state.close() }, including: state.isPinned || state.isHeld ? .all : .subviews)
    }

    /// La pagina nuova arriva dal lato in cui si va e si mette a fuoco; la vecchia svanisce sul posto.
    private var slide: AnyTransition {
        let side: CGFloat = state.movesForward ? 70 : -70
        return .asymmetric(
            insertion: .modifier(active: PageFade(progress: 0, side: side), identity: PageFade(progress: 1, side: side)),
            removal: .modifier(active: PageFade(progress: 0, shrink: 0.05), identity: PageFade(progress: 1, shrink: 0.05))
                .animation(.easeOut(duration: 0.16)))
    }

    /// Allinea la punta del riquadro al centro della percentuale.
    private var batteryArrow: CGFloat {
        let buttons: CGFloat = (settings.config.showButtons ? 32 : 0) + (settings.config.showClose ? 32 : 0)
        let arrow = CGFloat(settings.config.edgePadding) + buttons + 37 - AppState.batteryInset
        return min(max(arrow, 28), BatteryView.size.width - 28)
    }

    /// Pagine a sinistra della fotocamera, comandi a destra.
    private var header: some View {
        HStack(spacing: 6) {
            tabs
                .opacity(settings.config.alwaysShowTabs || state.isOverHeader ? 1 : 0)
                .animation(.easeOut(duration: 0.2), value: state.isOverHeader)
            Spacer(minLength: state.notchSize.width)
            if settings.config.showPin {
                Button { withAnimation(.easeOut(duration: 0.15)) { state.isHeld.toggle() } } label: {
                    Image(systemName: state.isHeld ? "pin.fill" : "pin")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(state.isHeld ? Color.black : Color.white)
                        .frame(width: 26, height: 26)
                }
                .buttonStyle(NotchButton(rest: state.isHeld ? 0.9 : 0.12))
                .help(state.isHeld ? tr("Non tenere più aperto", "Stop keeping open") : tr("Tieni aperto: si chiude con un clic sul notch", "Keep open: click the notch to close it"))
                .accessibilityLabel(tr("Tieni aperto", "Keep open"))
                .accessibilityAddTraits(state.isHeld ? .isSelected : [])
            }
            if settings.config.showBattery, battery.hasBattery {
                Button {
                    withAnimation(settings.animation) { state.showBattery.toggle() }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: battery.icon)
                        Text("\(battery.percent)%").monospacedDigit()
                    }
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(battery.needsCharge ? Color.red : Color.white)
                    .frame(width: 74, height: 26)
                }
                .buttonStyle(NotchButton(rest: state.showBattery ? 0.24 : 0.12))
                .help(tr("Dettagli batteria", "Battery details"))
            }
            if settings.config.showButtons {
                headerButton("gearshape.fill", tr("Impostazioni", "Settings")) {
                    state.close()
                    state.openSettings()
                }
            }
            if settings.config.showClose {
                headerButton("power", state.hasRealNotch
                             ? tr("Disattiva: fai clic sul notch per riattivarla", "Turn off: click the notch to turn it back on")
                             : tr("Disattiva: si riattiva dalla barra dei menu", "Turn off: turn it back on from the menu bar")) { state.turnOff() }
            }
        }
        .frame(height: state.headerHeight)
        .padding(.top, 2)
    }

    private func headerButton(_ icon: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .semibold))
                .frame(width: 26, height: 26)
        }
        .buttonStyle(NotchButton(rest: 0.12))
        .help(label)
        .accessibilityLabel(label)
    }

    private var tabs: some View {
        let pages = settings.pages
        return HStack(spacing: 6) {
            ForEach(pages) { page in
                let active = page == state.page
                Button {
                    withAnimation(settings.animation) { state.show(page) }
                } label: {
                    Image(systemName: page.icon)
                        .font(.system(size: 12, weight: .semibold))
                        .frame(width: 44, height: 24)
                        .foregroundStyle(active ? settings.accent : Color.white.opacity(0.5))
                        .scaleEffect(active ? 1.08 : 1)
                }
                .buttonStyle(NotchButton())
                .onHover { hover(page, inside: $0) }
                .help(page.title)
                .accessibilityLabel(page.title)
            }
        }
        // Una sola pastiglia che scivola sotto la pagina scelta (icone da 44 pt, distanza 6).
        .background(alignment: .leading) {
            Capsule().fill(Color.white.opacity(0.14))
                .frame(width: 44, height: 24)
                .offset(x: CGFloat(pages.firstIndex(of: state.page) ?? 0) * 50)
        }
    }

    /// Cambia pagina dopo una breve sosta, così attraversare le icone non le apre tutte.
    private func hover(_ page: Page, inside: Bool) {
        guard inside else {
            if hoveredPage.value == page { hoveredPage.value = nil }
            return
        }
        hoveredPage.value = page
        guard settings.config.pagesOnHover, page != state.page else { return }
        // Se il mouse è fermo si è spostata l'icona, non lui: non è una scelta.
        let mouse = NSEvent.mouseLocation
        let last = lastSwitch.value
        if Date().timeIntervalSince(switchDate.value) < 0.8, hypot(mouse.x - last.x, mouse.y - last.y) < 2 { return }
        Task {
            try? await Task.sleep(nanoseconds: 180_000_000)
            guard hoveredPage.value == page, state.isOpen else { return }
            lastSwitch.value = NSEvent.mouseLocation
            switchDate.value = Date()
            withAnimation(settings.animation) { state.show(page) }
        }
    }
}

/// Sfocatura di ciò che sta dietro la finestra.
struct FrostedView: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .hudWindow
        view.blendingMode = .behindWindow
        view.state = .active
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {}
}

/// Sei barre come quelle di macOS nella barra dei menu.
/// Solo misure intere: con le frazioni lo schermo arrotonda e le barre vengono diverse tra loro.
struct Bars: View {
    let playing: Bool
    /// Se manca la copertina le barre usano il colore di primo piano.
    var colors: [[Color]] = []
    /// La musica vera, se l'opzione è accesa e il permesso c'è.
    var levels: SoundLevels?
    private static let width: CGFloat = 2
    private static let gap: CGFloat = 1
    private static let shortest: CGFloat = 2
    private static let tallest: CGFloat = 16
    /// Altezze da ferme.
    private static let still: [CGFloat] = [4, 8, 12, 12, 8, 4]

    var body: some View {
        TimelineView(.animation(minimumInterval: levels == nil ? 0.05 : 1.0 / 30, paused: !playing)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            let heard = playing ? levels?.heights : nil
            HStack(spacing: Self.gap) {
                ForEach(0..<6, id: \.self) { i in
                    bar(i).frame(width: Self.width, height: heard.map { height(level: $0[i]) } ?? height(i, t))
                }
            }
            .frame(width: 17, height: Self.tallest)
            .animation(.easeOut(duration: 0.25), value: playing)
        }
    }

    @ViewBuilder private func bar(_ i: Int) -> some View {
        if colors.indices.contains(i) {
            Capsule().fill(LinearGradient(colors: colors[i], startPoint: .top, endPoint: .bottom))
        } else {
            Capsule()
        }
    }

    private func height(level: CGFloat) -> CGFloat {
        max(Self.shortest, (Self.tallest * level).rounded())
    }

    /// Senza la musica vera: un movimento tranquillo attorno alla forma da ferme.
    private func height(_ i: Int, _ t: Double) -> CGFloat {
        guard playing else { return Self.still[i] }
        let wave = abs(sin(t * (2.6 + Double(i % 3) * 0.8) + Double(i) * 1.3))
        return max(Self.shortest, (Self.still[i] * (0.4 + 0.85 * CGFloat(wave))).rounded())
    }
}

struct Artwork: View {
    let image: NSImage?
    let size: CGFloat
    let radius: CGFloat

    var body: some View {
        ZStack {
            if let image {
                Image(nsImage: image).resizable().scaledToFill()
            } else {
                Color.white.opacity(0.12)
                Image(systemName: "music.note").font(.system(size: size * 0.45))
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
    }
}
