import SwiftUI

/// Disegno del notch in cima alle impostazioni: segue subito cursori e interruttori.
/// È una copia semplificata con dati di esempio; solo la canzone è quella che stai ascoltando.
struct NotchPreview: View {
    let page: SettingsPage
    @ObservedObject var state: AppState
    @ObservedObject var settings: Settings
    /// Prova in corso nella pagina degli avvisi.
    let demo: EffectDemo?
    /// Si apre e si chiude da solo, per la guida iniziale.
    let plays: Bool
    @ObservedObject private var music: MusicModel
    @StateObject private var showsClosed = Local(false)

    init(page: SettingsPage, state: AppState, settings: Settings, demo: EffectDemo? = nil, plays: Bool = false) {
        self.plays = plays
        self.demo = demo
        self.page = page
        self.state = state
        self.settings = settings
        music = state.music
    }

    private var config: Config { settings.config }

    /// Sui Mac con il notch fa vedere l'isola degli schermi senza, se è la forma scelta in Generali.
    private var simulates: Bool { config.islandWithoutNotch && state.hasRealNotch && page == .general }
    private var isIsland: Bool { simulates || state.isIsland }
    private var topGap: CGFloat { simulates ? 3 : state.topGap }
    private var headerHeight: CGFloat { simulates ? 38 : state.headerHeight }
    private var closedArtwork: CGFloat { min(24, notch.height - 6) }
    private var notch: CGSize {
        simulates ? CGSize(width: 110, height: 28) : state.notchSize
    }

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .top) {
                LinearGradient(colors: [page.color.opacity(0.75), page.color.opacity(0.3)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                    .background(Color(white: 0.12))
                // Durante una prova si vede il notch chiuso, che è dove compaiono avvisi e luci.
                if showsClosed.value || demo != nil {
                    if let demo, let light = demo.light {
                        LightCanvas(start: demo.start, kind: light, shape: closedShape(Self.closedScale),
                                    bar: CGSize(width: closedSize.width * Self.closedScale, height: closedSize.height * Self.closedScale),
                                    gap: topGap * Self.closedScale)
                            .id(demo.id)
                    }
                    closed.padding(.top, topGap).scaleEffect(Self.closedScale, anchor: .top).transition(.opacity)
                } else {
                    open.padding(.top, topGap).scaleEffect(scale(for: geo.size), anchor: .top).transition(.opacity)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .top)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .overlay(alignment: .bottomTrailing) { if !plays { modePicker } }
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .animation(settings.animation, value: config)
        .animation(.easeInOut(duration: 0.25), value: showsClosed.value)
        .animation(settings.animation, value: demo)
        .task {
            guard plays else { return }
            showsClosed.value = true
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(showsClosed.value ? 1.4 : 3))
                if !Task.isCancelled { showsClosed.value.toggle() }
            }
        }
    }

    private var modePicker: some View {
        HStack(spacing: 2) {
            if state.hasRealNotch, page == .general {
                // È la stessa scelta di "Forma": cambiando uno cambia anche l'altra.
                modeButton(tr("Senza notch", "No notch"), isOn: config.islandWithoutNotch, color: .blue) {
                    settings.config.islandWithoutNotch.toggle()
                }
            }
            modeButton(tr("Aperto", "Open"), isOn: !showsClosed.value) { showsClosed.value = false }
            modeButton(tr("Chiuso", "Closed"), isOn: showsClosed.value) { showsClosed.value = true }
        }
        .padding(2)
        .background(Capsule().fill(Color.black.opacity(0.45)))
        .foregroundStyle(.white)
        .padding(8)
    }

    private func modeButton(_ title: String, isOn: Bool, color: Color = .white, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.system(size: 11, weight: .medium)).padding(.horizontal, 10).frame(height: 20)
        }
        .buttonStyle(NotchButton(color: isOn ? color : .white, rest: isOn ? (color == .white ? 0.34 : 1) : 0, hover: 0.05))
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    /// Quelli veri, oppure un esempio se non c'è niente di collegato.
    private var devices: [BluetoothDevice] {
        guard state.devices.list.isEmpty else { return state.devices.list }
        return [BluetoothDevice(id: "1", name: "Magic Mouse", kind: "Mouse", percent: 80),
                BluetoothDevice(id: "2", name: "Magic Keyboard", kind: "Keyboard", percent: 45),
                BluetoothDevice(id: "3", name: "AirPods Pro", kind: "Headphones", percent: 15)]
    }

    private var showsDevices: Bool { shownPage == .home && settings.enabledWidgets.contains(.devices) }

    private var openSize: CGSize {
        CGSize(width: px(CGFloat(config.width) + (showsDevices ? settings.devicesWidth : 0)), height: headerHeight + px(config.height))
    }

    /// Fissa finché il notch ci sta, così si vede cambiare la larghezza.
    private func scale(for space: CGSize) -> CGFloat {
        min((space.width - 40) / 1000, (space.width - 40) / openSize.width, (space.height - 34) / openSize.height)
    }

    // MARK: Chiuso

    private static let closedScale: CGFloat = 1.4

    private var side: CGFloat {
        page == .timer || isIsland || demo?.percent != nil
            ? AppState.sideWidth : max(28, (AppState.musicWidth - notch.width) / 2)
    }

    private var batteryColor: Color { ChargeLevel(demo?.percent ?? 100).color }

    /// Icona e testo dell'avviso di prova, come quelli veri.
    private var notice: (icon: String, text: String, color: Color?)? {
        guard let demo else { return nil }
        switch demo.light {
        case .charge: return nil
        case .critical: return ("bolt.slash.fill", tr("Batteria critica, collega il caricatore", "Critical battery, plug in the charger"), Color.red)
        case .low: return ("battery.25percent", tr("Batteria al 20%", "Battery at 20%"), Color.red)
        case .full(let percent): return ("checkmark.circle.fill", BatteryModel.fullText(percent), Color.green)
        case .headphones(let percent):
            let percent = percent ?? 80
            return ("airpodspro", "AirPods Pro · \(percent)%", percent <= HeadphonesModel.lowPercent ? Color.red : nil)
        default:
            let title = music.title.isEmpty ? tr("Titolo del brano", "Song title") : music.title
            let artist = music.title.isEmpty ? tr("Artista", "Artist") : music.artist
            return ("music.note", "\(title) · \(artist)", nil)
        }
    }

    /// Solo per le cuffie scariche si colora anche la scritta.
    private var colorsNotice: Bool {
        if case .headphones? = demo?.light { return true }
        return false
    }

    private var closedSize: CGSize {
        let width = max(notch.width + CGFloat(config.closedWidth), notch.width) + side * 2
        let height = max(10, notch.height + CGFloat(config.closedHeight))
        guard notice != nil else { return CGSize(width: width, height: height) }
        return CGSize(width: max(width, AppState.sneakWidth), height: max(height, notch.height) + AppState.sneakHeight)
    }

    private func closedShape(_ scale: CGFloat) -> NotchShape {
        isIsland ? NotchShape(topRadius: 0, bottomRadius: 24 * scale, isIsland: true)
            : NotchShape(topRadius: min(5, CGFloat(config.topRadius)) * scale, bottomRadius: 10 * scale)
    }

    private var closed: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                Group {
                    if demo?.percent != nil {
                        Image(systemName: demo?.light == .critical ? "battery.0percent" : "battery.100percent.bolt").foregroundStyle(batteryColor)
                    } else if page == .timer {
                        Image(systemName: "timer")
                    } else {
                        Artwork(image: music.artwork, size: closedArtwork, radius: 7)
                    }
                }
                .frame(width: side)
                Spacer(minLength: 0)
                Group {
                    if let percent = demo?.percent {
                        Text("\(percent)%").monospacedDigit().foregroundStyle(batteryColor)
                    } else if page == .timer {
                        Text(minutes).monospacedDigit()
                    } else {
                        Bars(playing: false, colors: music.barColors)
                    }
                }
                .frame(width: side)
            }
            .font(.system(size: 11, weight: .semibold))
            .frame(maxHeight: .infinity)
            if let notice {
                HStack(spacing: 5) {
                    Image(systemName: notice.icon).foregroundStyle(notice.color ?? settings.accent)
                    Text(notice.text).lineLimit(1).foregroundStyle(colorsNotice ? notice.color ?? .white : .white)
                }
                .font(.system(size: 10, weight: .medium))
                .padding(.horizontal, 12)
                .frame(height: AppState.sneakHeight - 4)
                .padding(.bottom, 4)
                .transition(.opacity)
            }
        }
        .foregroundStyle(settings.accent)
        .frame(width: closedSize.width, height: closedSize.height)
        .background(closedShape(1).fill(Color.black))
        .clipShape(closedShape(1))
    }

    private var minutes: String { String(format: "%02d:00", config.focusMinutes) }

    // MARK: Aperto

    private var open: some View {
        let shape = isIsland ? NotchShape(topRadius: 0, bottomRadius: config.cornerRadius + 10, isIsland: true)
            : NotchShape(topRadius: config.topRadius, bottomRadius: config.cornerRadius)
        return VStack(spacing: 0) {
            header.padding(.horizontal, showsDevices ? px(settings.devicesWidth) / 2 : 0)
            pageContent.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(.horizontal, config.edgePadding)
        .padding(.bottom, 10)
        .frame(width: openSize.width, height: openSize.height)
        .background {
            if config.background == .black {
                shape.fill(Color.black)
                    .shadow(color: .black.opacity(config.showShadow ? 0.55 : 0), radius: 14, y: 5)
            } else {
                shape.fill(.ultraThinMaterial)
                shape.fill(Color.black.opacity(config.background == .frosted ? 0.35 : 0.1))
            }
        }
        .foregroundStyle(.white)
        .tint(settings.accent)
        .environment(\.colorScheme, .dark)
    }

    private var shownPage: Page {
        switch page {
        case .shelf: return .files
        case .clipboard: return .clipboard
        case .music: return .music
        default: return .home
        }
    }

    private var header: some View {
        HStack(spacing: 6) {
            if config.alwaysShowTabs {
                ForEach(settings.pages) { item in
                    let active = item == shownPage
                    Image(systemName: item.icon)
                        .frame(width: 44, height: 24)
                        .foregroundStyle(active ? settings.accent : Color.white.opacity(0.5))
                        .background(Capsule().fill(Color.white.opacity(active ? 0.14 : 0)))
                }
            }
            Spacer(minLength: notch.width)
            if config.showPin { roundIcon("pin") }
            if config.showBattery, state.battery.hasBattery {
                Label("80%", systemImage: "battery.75percent")
                    .frame(width: 74, height: 26)
                    .background(Capsule().fill(Color.white.opacity(0.12)))
            }
            if config.showButtons { roundIcon("gearshape.fill") }
            if config.showClose { roundIcon("power") }
        }
        .font(.system(size: 12, weight: .semibold))
        .frame(height: headerHeight)
        .padding(.top, 2)
    }

    private func roundIcon(_ name: String) -> some View {
        Image(systemName: name)
            .frame(width: 26, height: 26)
            .background(Circle().fill(Color.white.opacity(0.12)))
    }

    @ViewBuilder private var pageContent: some View {
        switch shownPage {
        case .home: home
        case .files: files
        case .clipboard: clips
        case .music: song.padding(.horizontal, 10)
        }
    }

    private var home: some View {
        HStack(alignment: .top, spacing: px(config.contentPadding)) {
            ForEach(Array(settings.enabledWidgets.enumerated()), id: \.element) { index, widget in
                if index > 0, config.showSeparators { SectionLine() }
                Group {
                    switch widget {
                    case .devices: DevicesView(devices: devices).frame(width: px(DevicesView.width))
                    case .calendar: calendar.frame(width: px(155))
                    case .timer: timer.frame(width: px(135))
                    case .notes: notes
                    case .music: song
                    }
                }
                .frame(maxHeight: .infinity, alignment: .top)
                .opacity(isDimmed(widget) ? 0.3 : 1)
            }
        }
        .padding(.top, 8)
    }

    /// Nella pagina di una sezione le altre si attenuano.
    private func isDimmed(_ widget: HomeWidget) -> Bool {
        switch page {
        case .calendar: return widget != .calendar
        case .timer: return widget != .timer
        case .notes: return widget != .notes
        default: return false
        }
    }

    private var calendar: some View {
        VStack(alignment: .leading, spacing: 8) {
            text(tr("Oggi", "Today"), 13, .semibold)
            event(tr("Riunione", "Meeting"), "09:00", .red)
            event(tr("Palestra", "Gym"), "17:30", .orange)
            Spacer(minLength: 0)
            HStack(spacing: 2) {
                ForEach(24..<29, id: \.self) { day in
                    text("\(day)", 13, .semibold)
                        .frame(maxWidth: .infinity)
                        .frame(height: px(30))
                        .background(box(day == 26 ? 0.16 : 0, 9))
                }
            }
        }
    }

    private func event(_ title: String, _ time: String, _ color: Color) -> some View {
        HStack(spacing: 7) {
            Capsule().fill(color).frame(width: 3, height: px(24))
            VStack(alignment: .leading, spacing: 0) {
                text(title, 12, .medium)
                text(time, 11).opacity(0.6)
            }
        }
    }

    private var timer: some View {
        VStack(spacing: 6) {
            text("Focus (1/\(config.sprints))", 12, .medium).foregroundStyle(.tint)
            HStack(spacing: 0) {
                symbol("minus", 10).opacity(0.6).frame(width: px(20))
                Text(minutes)
                    .font(.system(size: px(36), weight: .medium, design: .rounded))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .contentTransition(.numericText())
                    .frame(maxWidth: .infinity)
                symbol("plus", 10).opacity(0.6).frame(width: px(20))
            }
            ProgressBar(value: 0.4).foregroundStyle(.tint)
            Spacer(minLength: 0)
            HStack(spacing: px(20)) {
                symbol("arrow.counterclockwise", 14)
                symbol("play.fill", 22)
                symbol("forward.end.fill", 14)
            }
        }
    }

    private var notes: some View {
        VStack(alignment: .leading, spacing: 8) {
            text(tr("Nuova attività", "New task"), 13).opacity(0.5)
                .padding(.horizontal, 10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .frame(height: px(30))
                .background(box(0.1, 9))
            note(tr("Fare la spesa", "Buy groceries"))
            note(tr("Finire la presentazione", "Finish the presentation"))
        }
    }

    private func note(_ title: String) -> some View {
        HStack(spacing: 8) {
            symbol("circle", 13)
                .foregroundStyle(NotesModel.colors[min(max(config.noteColor, 0), NotesModel.colors.count - 1)])
            VStack(alignment: .leading, spacing: 1) {
                text(title, 13)
                if config.noteTimestamps { text(tr("26 dic, 10:24", "26 Dec, 10:24"), 10).opacity(0.6) }
            }
        }
    }

    private var song: some View {
        HStack(spacing: 14) {
            Artwork(image: music.artwork, size: px(104), radius: px(16))
            VStack(alignment: .leading, spacing: 3) {
                text(music.title.isEmpty ? tr("Titolo del brano", "Song title") : music.title, 14, .semibold)
                text(music.title.isEmpty ? tr("Artista", "Artist") : music.artist, 12).opacity(0.8)
                Spacer(minLength: 0)
                ProgressBar(value: 0.35)
                HStack(spacing: px(20)) {
                    symbol("backward.fill", 16)
                    symbol("play.fill", 24)
                    symbol("forward.fill", 16)
                }
                .frame(maxWidth: .infinity)
                .padding(.top, 8)
            }
        }
        .frame(minWidth: px(235), maxHeight: .infinity)
    }

    private var files: some View {
        HStack(spacing: 12) {
            HStack(spacing: 6) {
                tile("AirDrop", "dot.radiowaves.left.and.right")
                tile(tr("Codice QR", "QR code"), "qrcode")
            }
            SectionLine()
            VStack(spacing: 8) {
                symbol("tray.and.arrow.down", 28)
                text(tr("Lascia qui file, cartelle e link", "Drop files, folders and links here"), 13, .semibold)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(box(0.06, 16))
            .overlay(alignment: .bottomTrailing) {
                if config.nearby {
                    symbol("laptopcomputer.and.iphone", 11)
                        .opacity(0.75)
                        .frame(width: px(26), height: px(24))
                        .background(box(0.12, 100))
                        .padding(8)
                }
            }
        }
        .padding(.top, 8)
    }

    private func tile(_ title: String, _ icon: String) -> some View {
        VStack(spacing: 8) {
            symbol(icon, 26).frame(height: px(32))
            text(title, 13, .semibold)
        }
        .frame(width: px(78))
        .frame(maxHeight: .infinity)
        .background(box(0.06, 16))
    }

    private var clips: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                symbol("magnifyingglass", 13)
                text(tr("Cerca negli appunti", "Search the clipboard"), 13)
                Spacer()
            }
            .opacity(0.5)
            .padding(.horizontal, 12)
            .frame(height: px(30))
            .background(box(0.1, 100))
            HStack(spacing: 8) {
                ForEach([tr("Un testo copiato", "Some copied text"), tr("Un link", "A link"), tr("Una citazione", "A quote")], id: \.self) { sample in
                    text(sample, 12)
                        .padding(10)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        .background(box(0.08, 12))
                }
            }
        }
        .padding(.top, 8)
    }

    private func text(_ value: String, _ size: CGFloat, _ weight: Font.Weight = .regular) -> some View {
        Text(value).font(.system(size: px(size), weight: weight)).lineLimit(1)
    }

    private func symbol(_ name: String, _ size: CGFloat) -> some View {
        Image(systemName: name).font(.system(size: px(size), weight: .semibold))
    }

    private func box(_ opacity: Double, _ radius: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: radius, style: .continuous).fill(Color.white.opacity(opacity))
    }
}
