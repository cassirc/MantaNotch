import SwiftUI
import AppKit
import ServiceManagement
import UniformTypeIdentifiers

enum SettingsPage: String, CaseIterable, Identifiable {
    case general, pages, style, effects, shelf, music, calendar, timer, clipboard, notes, about
    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: return tr("Generali", "General")
        case .pages: return tr("Ordine e sezioni", "Layout")
        case .style: return tr("Stile", "Style")
        case .effects: return tr("Avvisi ed effetti", "Alerts and effects")
        case .shelf: return tr("File e AirDrop", "Files and AirDrop")
        case .music: return tr("Musica", "Music")
        case .calendar: return tr("Calendario", "Calendar")
        case .timer: return "Timer"
        case .clipboard: return tr("Appunti", "Clipboard")
        case .notes: return tr("Attività", "Tasks")
        case .about: return tr("Informazioni e guida", "About and guide")
        }
    }

    var icon: String {
        switch self {
        case .general: return "gearshape.fill"
        case .pages: return "rectangle.stack.fill"
        case .style: return "paintpalette.fill"
        case .effects: return "bolt.fill"
        case .shelf: return "tray.full.fill"
        case .music: return "music.note"
        case .calendar: return "calendar"
        case .timer: return "timer"
        case .clipboard: return "doc.on.clipboard.fill"
        case .notes: return "checklist"
        case .about: return "info.circle.fill"
        }
    }

    var color: Color {
        switch self {
        case .general: return Color(white: 0.55)
        case .pages: return .indigo
        case .style: return .purple
        case .effects: return Color(red: 0.93, green: 0.66, blue: 0.1)
        case .shelf: return .teal
        case .music: return .pink
        case .calendar: return .red
        case .timer: return .orange
        case .clipboard: return .brown
        case .notes: return .green
        case .about: return .blue
        }
    }

    static let main: [SettingsPage] = [.general, .pages, .style, .effects]
    /// Hanno una pagina intera nel notch. La musica sta anche nella pagina principale.
    static let fullPages: [SettingsPage] = [.shelf, .clipboard, .music]
    /// Stanno solo nella pagina principale.
    static let homeSections: [SettingsPage] = [.calendar, .timer, .notes]
}

/// Icona bianca su un riquadro colorato, come in Impostazioni di Sistema.
struct SettingsIcon: View {
    let icon: String
    let color: Color

    var body: some View {
        Image(systemName: icon)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 22, height: 22)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(color.gradient))
    }
}

struct SettingsView: View {
    let state: AppState
    @ObservedObject var settings: Settings
    @StateObject private var selection = Local<SettingsPage?>(.general)
    @StateObject private var demo = Local<EffectDemo?>(nil)

    private var page: SettingsPage { selection.value ?? .general }

    var body: some View {
        NavigationSplitView {
            List(selection: $selection.value) {
                Section { ForEach(SettingsPage.main) { row($0) } }
                Section(tr("Pagine", "Pages")) { ForEach(SettingsPage.fullPages) { row($0) } }
                Section(tr("Pagina principale", "Home page")) { ForEach(SettingsPage.homeSections) { row($0) } }
                Section { row(.about) }
            }
            .navigationSplitViewColumnWidth(210)
            .tint(Color(white: 0.55))
        } detail: {
            VStack(spacing: 0) {
                // Nell'ultima pagina, al posto dell'anteprima, c'è il logo.
                if page != .about {
                    NotchPreview(page: page, state: state, settings: settings, demo: page == .effects ? demo.value : nil)
                        .frame(height: 188)
                        .padding(.horizontal, 20)
                        .padding(.top, 8)
                }
                Form { content }
                    .formStyle(.grouped)
                    .scrollContentBackground(.hidden)
                    .id(page)   // ogni sezione riparte dall'alto
                    .transition(.opacity)
            }
            .animation(.easeInOut(duration: 0.2), value: page)
            .background(Color(nsColor: .windowBackgroundColor).ignoresSafeArea(edges: .top))
            .toolbarBackground(.hidden, for: .windowToolbar)
            .navigationTitle(page.title)
            .tint(.blue)   // acceso blu, spento grigio, come in macOS
        }
        .frame(minWidth: 780, minHeight: 600)
    }

    private func row(_ page: SettingsPage) -> some View {
        Label { Text(page.title) } icon: { SettingsIcon(icon: page.icon, color: page.color) }
            .padding(.vertical, 2)
            .tag(page)
    }

    /// Le prove restano nelle impostazioni: non toccano lo schermo vero.
    private func play(_ kind: EffectDemo.Kind) {
        let new = EffectDemo(kind: kind)
        demo.value = new
        Task {
            try? await Task.sleep(for: .seconds(new.duration))
            if demo.value?.id == new.id { demo.value = nil }
        }
    }

    @ViewBuilder private var content: some View {
        switch page {
        case .general: GeneralSettings(settings: settings, state: state)
        case .pages: PagesSettings(settings: settings, hasBattery: state.battery.hasBattery)
        case .style: StyleSettings(settings: settings)
        case .effects: EffectsSettings(settings: settings, battery: state.battery, demo: demo.value, play: play)
        case .shelf: ShelfSettings(settings: settings, shelf: state.shelf)
        case .music: MusicSettings(settings: settings, music: state.music)
        case .calendar: CalendarSettings(settings: settings, calendar: state.calendar)
        case .timer: TimerSettings(settings: settings, stats: state.stats)
        case .clipboard: ClipboardSettings(settings: settings, clipboard: state.clipboard)
        case .notes: NotesSettings(settings: settings, notes: state.notes)
        case .about: AboutSettings(settings: settings, state: state, calendar: state.calendar, music: state.music, updates: state.updates)
        }
    }
}

/// Cursore con il valore scritto accanto.
struct ValueSlider: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double
    var unit = " pt"
    var factor = 1.0
    var signed = false

    var body: some View {
        let number = Int((value * factor).rounded())
        LabeledContent(title) {
            HStack(spacing: 10) {
                Slider(value: $value, in: range, step: step) { Text(title) }
                    .labelsHidden()
                Text((signed && number >= 0 ? "+" : "") + "\(number)" + unit)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .frame(width: 62, alignment: .trailing)
            }
            .frame(width: 290)
        }
    }
}

private struct WidgetToggle: View {
    @ObservedObject var settings: Settings
    let widget: HomeWidget

    var body: some View {
        Toggle(tr("Mostra nella pagina principale", "Show on the home page"), isOn: Binding(
            get: { settings.enabledWidgets.contains(widget) },
            set: { on in
                guard let i = settings.config.widgets.firstIndex(where: { $0.item == widget }) else { return }
                settings.config.widgets[i].enabled = on
            }))
    }
}

// MARK: - Generali

private struct GeneralSettings: View {
    @ObservedObject var settings: Settings
    @ObservedObject var state: AppState
    @StateObject private var confirmReset = Local(false)
    @StateObject private var launchAtLogin = Local(SMAppService.mainApp.status == .enabled)

    var body: some View {
        Section(tr("Sistema", "System")) {
            Toggle(tr("Apri al login", "Open at login"), isOn: $launchAtLogin.value)
                .onChange(of: launchAtLogin.value) { _, on in
                    do {
                        if on { try SMAppService.mainApp.register() }
                        else { try SMAppService.mainApp.unregister() }
                    } catch {
                        launchAtLogin.value = SMAppService.mainApp.status == .enabled
                    }
                }
        }
        Section {
            Picker(tr("Forma", "Shape"), selection: $settings.config.islandWithoutNotch) {
                Text("Dynamic Island").tag(true)
                Text("Notch").tag(false)
            }
            .pickerStyle(.segmented)
            Toggle(tr("Nascondi l'isola quando è vuota", "Hide the island when it's empty"),
                   isOn: $settings.config.hideEmptyIsland)
        } header: {
            Text(tr("Schermi senza notch", "Displays without a notch"))
        } footer: {
            Text(state.hasRealNotch
                 ? tr("Questo schermo ha un notch vero, quindi qui non cambia nulla. La forma si vede nell'anteprima in alto, oppure su un monitor esterno scelto in Stile, Schermo.",
                      "This display has a real notch, so nothing changes here. The shape shows in the preview above, or on an external monitor chosen under Style, Display.")
                 : tr("Vale per i Mac e i monitor senza notch.", "For Macs and monitors without a notch."))
        }
        Section {
            Toggle(tr("Apri passando con il mouse", "Open on hover"), isOn: $settings.config.openOnHover)
            if settings.config.openOnHover {
                ValueSlider(title: tr("Attesa prima di aprire", "Delay before opening"), value: $settings.config.openDelay,
                            range: 0...1, step: 0.05, unit: " ms", factor: 1000)
            }
            Toggle(tr("Cambia pagina passando sull'icona", "Switch page by hovering its icon"), isOn: $settings.config.pagesOnHover)
            Toggle(tr("Cambia pagina scorrendo con due dita", "Switch page with a two-finger swipe"), isOn: $settings.config.pagesOnSwipe)
            Toggle(tr("Nascondi a schermo intero", "Hide in full screen"), isOn: $settings.config.hideInFullScreen)
            if settings.config.hideInFullScreen {
                Toggle(state.hasRealNotch
                       ? tr("A schermo intero, apri con un clic sul notch", "In full screen, open with a click on the notch")
                       : tr("A schermo intero, apri con un doppio clic in alto al centro", "In full screen, open with a double-click at the top center"),
                       isOn: $settings.config.clickInFullScreen)
                Toggle(tr("A schermo intero, mostra gli avvisi importanti", "In full screen, show important alerts"),
                       isOn: $settings.config.alertsInFullScreen)
                    .help(tr("Ricarica, batteria scarica, cuffie, eventi e fine del timer", "Charging, low battery, headphones, events and timer end"))
            }
            Toggle(tr("Vibrazione del trackpad", "Trackpad haptics"), isOn: $settings.config.haptics)
            ValueSlider(title: tr("Rimbalzo", "Bounce"), value: $settings.config.bounce,
                        range: 0...0.5, step: 0.05, unit: "%", factor: 100)
        } header: {
            Text(tr("Comportamento", "Behavior"))
        } footer: {
            Text(tr("Se spegni l'apertura con il mouse, il notch si apre con un clic.", "If you turn off opening on hover, click the notch to open it."))
        }
        Section {
            Button(tr("Ripristina tutte le impostazioni…", "Reset all settings…"), role: .destructive) { confirmReset.value = true }
                .confirmationDialog(tr("Riportare tutte le impostazioni ai valori iniziali?", "Reset all settings to their defaults?"), isPresented: $confirmReset.value) {
                    Button(tr("Ripristina", "Reset"), role: .destructive) { settings.config = Config() }
                }
        }
    }
}

// MARK: - Pagine

private struct PagesSettings: View {
    @ObservedObject var settings: Settings
    /// Falso sui Mac da scrivania.
    let hasBattery: Bool

    var body: some View {
        Section {
            List {
                ForEach($settings.config.widgets) { $entry in
                    Toggle(isOn: $entry.enabled) { tile(entry.item.title, entry.item.icon, entry.item.settingsPage.color) }
                }
                .onMove { settings.config.widgets.move(fromOffsets: $0, toOffset: $1) }
            }
            .frame(height: 185)
        } header: {
            Text(tr("Sezioni della pagina principale", "Home page sections"))
        } footer: {
            Text(tr("Trascina per cambiare l'ordine. I dispositivi Bluetooth, con la loro batteria, compaiono nel punto scelto solo quando sono collegati.",
                    "Drag to reorder. Bluetooth devices, with their battery, appear where you put them, only while connected."))
        }
        Section {
            tile(Page.home.title, Page.home.icon, SettingsPage.general.color)
            List {
                ForEach(Array(settings.pages.dropFirst())) { page in
                    tile(page.title, page.icon, page.settingsPage.color)
                }
                .onMove { from, to in
                    var order = Array(settings.pages.dropFirst())
                    order.move(fromOffsets: from, toOffset: to)
                    settings.config.pageOrder = order
                }
            }
            .frame(height: 114)
        } header: {
            Text(tr("Ordine delle pagine", "Page order"))
        } footer: {
            Text(tr("Trascina per cambiare l'ordine. La pagina principale resta sempre la prima.", "Drag to reorder. The home page always comes first."))
        }
        Section {
            Toggle(isOn: $settings.config.alwaysShowTabs) { tile(tr("Icone delle pagine sempre visibili", "Page icons always visible"), "square.grid.2x2.fill", .indigo) }
            Toggle(isOn: $settings.config.showPin) { tile(tr("Puntina", "Pin"), "pin.fill", .orange) }
            if hasBattery { Toggle(isOn: $settings.config.showBattery) { tile(tr("Batteria", "Battery"), "battery.75percent", .green) } }
            Toggle(isOn: $settings.config.showButtons) { tile(tr("Impostazioni", "Settings"), "gearshape.fill", SettingsPage.general.color) }
            Toggle(isOn: $settings.config.showClose) { tile(tr("Disattiva", "Turn off"), "power", .red) }
        } header: {
            Text(tr("Barra in alto", "Top bar"))
        } footer: {
            Text(tr("Se nascondi le icone delle pagine, ricompaiono passando il mouse in alto. Senza ingranaggio, le impostazioni si aprono dall'icona nella barra dei menu.",
                    "If you hide the page icons, they come back when you hover the top. Without the gear, open the settings from the icon in the menu bar."))
        }
    }

    private func tile(_ title: String, _ icon: String, _ color: Color) -> some View {
        Label { Text(title) } icon: { SettingsIcon(icon: icon, color: color) }
    }
}

private extension HomeWidget {
    var settingsPage: SettingsPage {
        switch self {
        case .devices: return .pages
        case .calendar: return .calendar
        case .timer: return .timer
        case .notes: return .notes
        case .music: return .music
        }
    }
}

private extension Page {
    var settingsPage: SettingsPage {
        switch self {
        case .home: return .general
        case .files: return .shelf
        case .clipboard: return .clipboard
        case .music: return .music
        }
    }
}

// MARK: - Stile

private struct StyleSettings: View {
    @ObservedObject var settings: Settings

    var body: some View {
        Section {
            Picker(tr("Testo e pannello", "Text and panel"), selection: $settings.config.size) {
                ForEach(PanelSize.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            Picker(tr("Sfondo", "Background"), selection: $settings.config.background) {
                ForEach(PanelBackground.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            ColorPicker(tr("Colore", "Color"), selection: $settings.accent, supportsOpacity: false)
        } header: {
            Text(tr("Aspetto", "Appearance"))
        } footer: {
            Text(tr("Il nero è uguale al notch vero. Gli altri sfondi si vedono solo quando è aperto.", "Black matches the real notch. Other backgrounds only show when it's open."))
        }
        Section {
            Toggle(tr("Ombra", "Shadow"), isOn: $settings.config.showShadow)
            Toggle(tr("Linee tra le sezioni", "Lines between sections"), isOn: $settings.config.showSeparators)
        } header: {
            Text(tr("Cosa si vede", "What's visible"))
        }
        Section {
            ValueSlider(title: tr("Larghezza pannello", "Panel width"), value: $settings.config.width, range: 740...900, step: 20)
            ValueSlider(title: tr("Altezza pannello", "Panel height"), value: $settings.config.height, range: 140...240, step: 5)
            ValueSlider(title: tr("Margine dai bordi", "Edge margin"), value: $settings.config.edgePadding, range: 8...48, step: 2)
            ValueSlider(title: tr("Spazio tra le sezioni", "Space between sections"), value: $settings.config.contentPadding, range: 8...32, step: 2)
            ValueSlider(title: tr("Angoli bassi", "Bottom corners"), value: $settings.config.cornerRadius, range: 12...40, step: 2)
            ValueSlider(title: tr("Angoli alti (concavi)", "Top corners (concave)"), value: $settings.config.topRadius, range: 0...30, step: 1)
            ValueSlider(title: tr("Larghezza da chiuso", "Closed width"), value: $settings.config.closedWidth,
                        range: -50...50, step: 5, signed: true)
            ValueSlider(title: tr("Altezza da chiuso", "Closed height"), value: $settings.config.closedHeight,
                        range: -10...10, step: 1, signed: true)
            Button(tr("Ripristina le misure", "Reset sizes")) { resetSizes() }
        } header: {
            Text(tr("Misure", "Sizes"))
        } footer: {
            Text(tr("Le misure da chiuso servono per far combaciare la barra con il notch vero.", "Use the closed sizes to match the bar to the real notch."))
        }
        Section(tr("Schermo", "Display")) {
            Picker(tr("Mostra su", "Show on"), selection: $settings.config.display) {
                Text(tr("Automatico", "Automatic")).tag("")
                ForEach(names, id: \.self) { Text($0).tag($0) }
            }
        }
    }

    private func resetSizes() {
        let base = Config()
        var config = settings.config
        config.width = base.width
        config.height = base.height
        config.edgePadding = base.edgePadding
        config.contentPadding = base.contentPadding
        config.cornerRadius = base.cornerRadius
        config.topRadius = base.topRadius
        config.closedWidth = base.closedWidth
        config.closedHeight = base.closedHeight
        settings.config = config
    }

    /// Tiene in elenco anche lo schermo scelto quando è scollegato.
    private var names: [String] {
        var list: [String] = []
        for name in NSScreen.screens.map(\.localizedName) + [settings.config.display]
        where !name.isEmpty && !list.contains(name) { list.append(name) }
        return list
    }
}

// MARK: - Avvisi ed effetti

private struct EffectsSettings: View {
    @ObservedObject var settings: Settings
    /// Falso sui Mac da scrivania.
    @ObservedObject var battery: BatteryModel
    let demo: EffectDemo?
    let play: (EffectDemo.Kind) -> Void

    var body: some View {
        Section {
            Toggle(tr("Avvisi brevi", "Brief alerts"), isOn: $settings.config.sneakActivity)
            LabeledContent(tr("Prova", "Try it")) { show(.alert) }
        } header: {
            Text(tr("Avvisi", "Alerts"))
        } footer: {
            Text(tr("Mostrano per qualche secondo il cambio di brano e l'andamento del timer.", "They show song changes and timer progress for a few seconds."))
        }
        if battery.hasBattery { batterySection }
        Section {
            Toggle(tr("Avviso quando colleghi le cuffie", "Alert when headphones connect"), isOn: $settings.config.headphones)
            tests(tr("Prova con la batteria al", "Try with battery at"), [15, 80]) { .headphones($0) }
        } header: {
            Text(tr("Cuffie", "Headphones"))
        } footer: {
            Text(tr("Mostra anche la batteria, se le cuffie la comunicano al Mac. Con due auricolari vale il più scarico. Dal 20% in giù la scritta è rossa, senza bagliore. Esce qualche secondo dopo quello di macOS, che non si può spegnere.",
                    "Also shows the battery, if the headphones report it to the Mac. With two earbuds, the lower one counts. At 20% or less the text is red, with no glow. It comes a few seconds after the macOS one, which can't be turned off."))
        }
    }

    private var batterySection: some View {
        Section {
            Toggle(tr("Luce quando colleghi la corrente", "Light when you plug in"), isOn: $settings.config.chargeEffect)
            tests(tr("Prova la ricarica al", "Try charging at"), [10, 20, 40, 80]) { .charge($0) }
            Toggle(tr("Avvisi al 20% e al 10%", "Alerts at 20% and 10%"), isOn: $settings.config.lowBattery)
            tests(tr("Prova l'avviso al", "Try the alert at"), [10, 20]) { $0 == 10 ? .critical : .low }
            Toggle(tr("Avviso a carica completa", "Alert when fully charged"), isOn: $settings.config.fullBattery)
            tests(tr("Prova la carica completa al", "Try fully charged at"), [battery.limit]) { .full($0) }
                .onAppear { battery.reloadLimit() }
                // Tornando da Impostazioni di Sistema il limite può essere cambiato.
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                    battery.reloadLimit()
                }
            limitNotice
            ScreenDemo(demo: demo?.isBattery == true ? demo : nil)
        } header: {
            Text(tr("Batteria", "Battery"))
        } footer: {
            Text(tr("Luce e percentuale sono rosse sotto il 25%, gialle sotto il 50% e poi verdi. Fino al 10% partono due luci rosse con la scia gialla. A carica completa, o al limite scelto in macOS, i bordi lampeggiano una volta di verde. Le prove si vedono solo qui e nel notch in alto.",
                    "Light and percentage are red below 25%, yellow below 50%, then green. Up to 10%, two red lights run with a yellow trail. When fully charged, or at the limit set in macOS, the edges blink green once. Tests only show here and in the notch above."))
        }
    }

    /// Da dove viene il limite, e quando l'app non può vederlo.
    private var limitNotice: some View {
        let hasLimit = battery.limit < 100
        return HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: hasLimit ? "info.circle" : "exclamationmark.triangle.fill")
                .foregroundStyle(hasLimit ? Color.secondary : Color.orange)
            Text(hasLimit
                 ? tr("Il \(battery.limit)% è il limite di carica impostato sul tuo Mac: l'avviso arriva lì, non al 100%.",
                      "\(battery.limit)% is the charge limit set on your Mac: the alert comes there, not at 100%.")
                 : tr("Nessun limite di carica trovato: l'avviso arriva al 100%. I limiti si leggono da macOS 26.4 in poi; quelli di altre app, come AlDente, non si vedono.",
                      "No charge limit found: the alert comes at 100%. Limits can be read from macOS 26.4 on; those set by other apps, like AlDente, are not visible."))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            Button(tr("Cambia…", "Change…")) {
                if let url = URL(string: "x-apple.systempreferences:com.apple.Battery-Settings.extension") {
                    NSWorkspace.shared.open(url)
                }
            }
            .controlSize(.small)
        }
        .font(.callout)
    }

    /// Un tasto per ogni percentuale: il notch di prova mostra proprio quella.
    private func tests(_ title: String, _ percents: [Int], _ kind: @escaping (Int) -> ChargeEffect.Kind) -> some View {
        LabeledContent(title) {
            HStack {
                ForEach(percents, id: \.self) { percent in
                    Button("\(percent)%") { play(.light(kind(percent))) }
                }
            }
            .controlSize(.small)
        }
    }

    private func show(_ kind: EffectDemo.Kind) -> some View {
        Button(tr("Mostra", "Show")) { play(kind) }.controlSize(.small)
    }
}

// MARK: - File

private struct ShelfSettings: View {
    @ObservedObject var settings: Settings
    @ObservedObject var shelf: ShelfModel

    var body: some View {
        Section {
            Toggle(tr("Mostra gli screenshot nel notch", "Show screenshots in the notch"), isOn: $settings.config.screenshots)
            Toggle(tr("Mostra le estensioni dei file", "Show file extensions"), isOn: $settings.config.showExtensions)
            LabeledContent(tr("Elementi nel ripiano", "Items on the shelf"), value: "\(shelf.files.count)")
            Button(tr("Svuota il ripiano", "Clear the shelf")) { shelf.clear() }.disabled(shelf.files.isEmpty)
        } footer: {
            Text(tr("Il ripiano tiene solo un riferimento: i file originali non vengono copiati né spostati.", "The shelf only keeps a reference: your original files are never copied or moved."))
        }
        Section {
            Toggle(tr("Mostra il tasto LocalSend", "Show the LocalSend button"), isOn: $settings.config.nearby)
            Button(tr("Scarica LocalSend", "Download LocalSend")) {
                if let url = URL(string: "https://localsend.org") { NSWorkspace.shared.open(url) }
            }
        } header: {
            Text("LocalSend")
        } footer: {
            Text(tr("Per inviare a Windows, Mac, Linux e telefoni. Chi riceve deve avere LocalSend aperto, sulla stessa rete. Durante la ricerca il nome di questo Mac è visibile sulla rete locale.", "Send to Windows, Mac, Linux and phones. The receiver needs LocalSend open on the same network. While searching, this Mac's name is visible on the local network."))
        }
    }
}

// MARK: - Musica

private struct MusicSettings: View {
    @ObservedObject var settings: Settings
    @ObservedObject var music: MusicModel

    var body: some View {
        Section {
            Picker(tr("App da controllare", "App to control"), selection: $settings.config.player) {
                ForEach(PlayerChoice.allCases) { Text($0.title).tag($0) }
            }
            Toggle(tr("Mostra i testi delle canzoni", "Show song lyrics"), isOn: $settings.config.showLyrics)
        } header: {
            Text(tr("Ovunque", "Everywhere"))
        } footer: {
            Text(tr("I testi arrivano da lrclib.net, che riceve titolo, artista e durata quando apri il notch su una pagina con la musica, o a ogni canzone se li mostri anche sotto il notch chiuso. Con i testi spenti non parte niente.\n\nL'archivio è scritto da volontari e capita un testo sbagliato o fuori tempo: fai clic destro sul testo nel notch per anticiparlo, ritardarlo o cercarne un altro.",
                    "Lyrics come from lrclib.net, which receives the title, artist and duration when you open the notch on a page with music, or for every song if you also show them below the closed notch. With lyrics off, nothing is sent.\n\nThe archive is written by volunteers and some lyrics are wrong or out of sync: right-click the lyrics in the notch to move them earlier or later, or to find others."))
        }
        Section {
            WidgetToggle(settings: settings, widget: .music)
        } header: {
            Text(tr("Pagina principale", "Home page"))
        } footer: {
            Text(tr("Vale solo per la sezione accanto a calendario, timer e attività. La pagina Musica e il notch chiuso restano come sono.",
                    "Only for the section next to calendar, timer and tasks. The Music page and the closed notch stay as they are."))
        }
        Section {
            Toggle(tr("Mostra copertina e barre", "Show artwork and bars"), isOn: $settings.config.musicActivity)
            Toggle(tr("Mostra la frase cantata", "Show the line being sung"), isOn: $settings.config.closedLyrics)
                .disabled(!settings.config.showLyrics || !settings.config.musicActivity)
            Toggle(tr("Le barre seguono la musica", "Bars follow the music"), isOn: $settings.config.liveBars)
                .disabled(!SoundMeter.isSupported || !settings.config.musicActivity)
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: "lock.fill").foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 4) {
                    Text(tr("Privacy", "Privacy")).fontWeight(.medium)
                    Group {
                        Text(tr("L'app misura solo quanto è forte il suono di Spotify o Musica. Non lo salva e non lo invia. Non usa il microfono.",
                                "The app only measures how loud Spotify or Music is. Nothing is saved or sent. The microphone is not used."))
                        Text(tr("macOS lo chiama comunque registrazione: chiede il permesso e mostra un pallino viola mentre l'app ascolta. Il permesso vale per tutto l'audio del Mac, ma MantaNotch ascolta solo quelle due app.",
                                "macOS still calls it recording: it asks for permission and shows a purple dot while the app listens. The permission covers all audio on the Mac, but MantaNotch only listens to those two apps."))
                        Text(tr("Con cuffie o casse Bluetooth l'app non ascolta e le barre si muovono da sole: altrimenti i comandi sugli AirPods non funzionerebbero.",
                                "With Bluetooth headphones or speakers the app doesn't listen and the bars move on their own: otherwise the AirPods controls would stop working."))
                    }
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    Button(tr("Gestisci il permesso…", "Manage permission…")) { openPrivacy("Privacy_ScreenCapture") }
                        .controlSize(.small)
                        .padding(.top, 2)
                }
            }
            .font(.callout)
        } header: {
            Text(tr("Notch chiuso", "Closed notch"))
        } footer: {
            Text(tr("La frase cantata c'è solo per le canzoni con il testo a tempo, e serve \"Mostra i testi delle canzoni\". Le barre seguono il suono vero da macOS 14.4 in poi; senza permesso si muovono da sole.",
                    "The line being sung is only there for songs with timed lyrics, and needs \"Show song lyrics\". Bars follow the real sound from macOS 14.4 on; without permission they move on their own."))
        }
        Section {
            LabeledContent(tr("Accesso", "Access"), value: music.canScript ? tr("Consentito", "Allowed") : tr("Da verificare", "Not checked yet"))
            Button(tr("Verifica ora", "Check now")) { music.refresh() }
            Button(tr("Apri i permessi di automazione", "Open automation permissions")) { openPrivacy("Privacy_Automation") }
        } header: {
            Text(tr("Permessi", "Permissions"))
        } footer: {
            Text(tr("Per la verifica, Spotify o Musica deve essere aperta con un brano caricato.", "To check, Spotify or Music must be open with a song loaded."))
        }
    }
}

@MainActor private func openPrivacy(_ pane: String) {
    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") {
        NSWorkspace.shared.open(url)
    }
}

// MARK: - Calendario

private struct CalendarSettings: View {
    @ObservedObject var settings: Settings
    @ObservedObject var calendar: CalendarModel

    var body: some View {
        Section(tr("Generali", "General")) {
            WidgetToggle(settings: settings, widget: .calendar)
            access(tr("Accesso al calendario", "Calendar access"), calendar.access, pane: "Privacy_Calendars") { calendar.connect() }
        }
        Section {
            Toggle(tr("Avvisa prima degli eventi", "Alert before events"), isOn: $settings.config.eventAlerts)
            if settings.config.eventAlerts {
                Picker(tr("Anticipo", "Lead time"), selection: $settings.config.eventLead) {
                    ForEach([5, 10, 15, 30, 60], id: \.self) { Text(tr("\($0) minuti", "\($0) minutes")).tag($0) }
                }
            }
        } header: {
            Text(tr("Avvisi", "Alerts"))
        } footer: {
            Text(tr("Il notch si allarga con il nome dell'evento. Gli eventi di tutto il giorno non avvisano.", "The notch expands with the event name. All-day events don't trigger alerts."))
        }
        ForEach(sources, id: \.self) { source in
            Section(source) {
                ForEach(calendar.calendars.filter { $0.source == source }) { info in
                    Toggle(isOn: visible(info.id)) {
                        HStack(spacing: 8) {
                            Circle().fill(info.color).frame(width: 9, height: 9)
                            Text(info.title)
                        }
                    }
                }
            }
        }
        Section {
            Toggle(tr("Mostra i promemoria", "Show reminders"), isOn: $settings.config.showReminders)
                .onChange(of: settings.config.showReminders) { calendar.refresh() }
            if settings.config.showReminders {
                access(tr("Accesso ai promemoria", "Reminders access"), calendar.remindersAccess, pane: "Privacy_Reminders") {
                    calendar.connectReminders()
                }
            }
        } header: {
            Text(tr("Promemoria", "Reminders"))
        } footer: {
            Text(tr("I promemoria del giorno compaiono sotto gli eventi e si possono spuntare dal notch.", "The day's reminders appear below events, and you can check them off from the notch."))
        }
    }

    private var sources: [String] {
        var list: [String] = []
        for c in calendar.calendars where !list.contains(c.source) { list.append(c.source) }
        return list
    }

    private func visible(_ id: String) -> Binding<Bool> {
        Binding(
            get: { !settings.config.hiddenCalendars.contains(id) },
            set: { on in
                settings.config.hiddenCalendars.removeAll { $0 == id }
                if !on { settings.config.hiddenCalendars.append(id) }
                calendar.refresh()
            })
    }

    private func access(_ title: String, _ value: CalendarModel.Access, pane: String,
                        ask: @escaping () -> Void) -> some View {
        LabeledContent(title) {
            switch value {
            case .granted: Label(tr("Consentito", "Allowed"), systemImage: "checkmark.circle.fill").foregroundStyle(.green)
            case .notAsked: Button(tr("Consenti", "Allow"), action: ask)
            case .denied: Button(tr("Apri Impostazioni", "Open Settings")) { openPrivacy(pane) }
            }
        }
    }
}

// MARK: - Timer

private struct TimerSettings: View {
    @ObservedObject var settings: Settings
    @ObservedObject var stats: FocusStats
    private static let sounds = ["Glass", "Ping", "Hero", "Submarine", "Funk", "Purr", "Blow", "Tink"]

    var body: some View {
        Section(tr("Generali", "General")) {
            WidgetToggle(settings: settings, widget: .timer)
            Toggle(tr("Mostra il timer nel notch chiuso", "Show the timer in the closed notch"), isOn: $settings.config.timerActivity)
                .disabled(!settings.enabledWidgets.contains(.timer))
        }
        Section(tr("Statistiche", "Statistics")) {
            LabeledContent(tr("Oggi", "Today"), value: FocusStats.text(stats.week[6].seconds))
            LabeledContent(tr("Ultimi 7 giorni", "Last 7 days"), value: FocusStats.text(stats.week.reduce(0) { $0 + $1.seconds }))
            LabeledContent(tr("In totale", "Total"), value: FocusStats.text(stats.days.values.reduce(0, +)))
            Button(tr("Azzera le statistiche", "Reset statistics"), role: .destructive) { stats.clear() }.disabled(stats.days.isEmpty)
        }
        Section {
            ValueSlider(title: tr("Concentrazione", "Focus"), value: minutes(\.focusMinutes), range: 5...120, step: 5, unit: " min")
            ValueSlider(title: tr("Pausa", "Break"), value: minutes(\.breakMinutes), range: 1...30, step: 1, unit: " min")
            ValueSlider(title: tr("Pausa lunga", "Long break"), value: minutes(\.longBreakMinutes), range: 5...60, step: 5, unit: " min")
            ValueSlider(title: tr("Sessioni", "Sessions"), value: minutes(\.sprints), range: 1...8, step: 1, unit: "")
        } header: {
            Text(tr("Durata", "Duration"))
        } footer: {
            Text(tr("Si cambia anche dal notch, con − e + accanto al tempo. Scorrendo deciso con due dita sul timer fermo passi da concentrazione a pausa e viceversa.",
                    "You can also change it in the notch, with − and + next to the time. A firm two-finger swipe on the stopped timer moves between focus and break."))
        }
        Section {
            Toggle(tr("Notifica a fine sessione", "Notify when a session ends"), isOn: $settings.config.notifications)
                .onChange(of: settings.config.notifications) { _, on in
                    if on { Notifier.requestAccess() }
                }
            Toggle(tr("Suono", "Sound"), isOn: $settings.config.sounds)
            if settings.config.sounds {
                Picker(tr("Tipo di suono", "Sound type"), selection: $settings.config.timerSound) {
                    ForEach(Self.sounds, id: \.self) { Text($0).tag($0) }
                }
                .onChange(of: settings.config.timerSound) { _, name in NSSound(named: name)?.play() }
            }
        } header: {
            Text(tr("Avvisi", "Alerts"))
        } footer: {
            Text(tr("Se le notifiche non arrivano, controlla MantaNotch in Impostazioni di Sistema, Notifiche.", "If notifications don't arrive, check MantaNotch in System Settings, Notifications."))
        }
    }

    private func minutes(_ path: WritableKeyPath<Config, Int>) -> Binding<Double> {
        Binding(get: { Double(settings.config[keyPath: path]) },
                set: { settings.config[keyPath: path] = Int($0.rounded()) })
    }
}

// MARK: - Appunti

private struct ClipboardSettings: View {
    @ObservedObject var settings: Settings
    @ObservedObject var clipboard: ClipboardModel
    @StateObject private var confirmHistory = Local(false)
    @StateObject private var confirmPinned = Local(false)

    var body: some View {
        Section(tr("Generali", "General")) {
            Toggle(tr("Salva i testi copiati", "Save copied text"), isOn: $settings.config.saveClipboard)
            Toggle(tr("Avviso breve quando copi", "Brief alert when you copy"), isOn: $settings.config.clipboardSneak)
                .disabled(!settings.config.sneakActivity || !settings.config.saveClipboard)
                .help(tr("Funziona con gli Avvisi brevi accesi", "Works with Brief alerts turned on"))
        }
        Section {
            ForEach(settings.config.ignoredApps, id: \.self) { id in
                HStack(spacing: 10) {
                    let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)
                    if let app {
                        Image(nsImage: NSWorkspace.shared.icon(forFile: app.path)).resizable().frame(width: 24, height: 24)
                    }
                    Text(app?.deletingPathExtension().lastPathComponent ?? id)
                    Spacer()
                    Button(tr("Togli", "Remove")) { settings.config.ignoredApps.removeAll { $0 == id } }
                }
            }
            Button(tr("Aggiungi app…", "Add app…")) { addApp() }
        } header: {
            Text(tr("App ignorate", "Ignored apps"))
        } footer: {
            Text(tr("Ciò che copi mentre usi queste app non viene salvato. La cronologia è in un file non cifrato sul Mac.", "Anything you copy while using these apps isn't saved. The history is in an unencrypted file on your Mac."))
        }
        Section(tr("Dati", "Data")) {
            Button(tr("Elimina i testi fissati…", "Delete pinned text…"), role: .destructive) { confirmPinned.value = true }
                .disabled(!clipboard.items.contains(where: \.isPinned))
                .confirmationDialog(tr("Eliminare i testi fissati?", "Delete pinned text?"), isPresented: $confirmPinned.value) {
                    Button(tr("Elimina", "Delete"), role: .destructive) { clipboard.clearPinned() }
                }
            Button(tr("Svuota la cronologia…", "Clear history…"), role: .destructive) { confirmHistory.value = true }
                .disabled(clipboard.items.allSatisfy(\.isPinned))
                .confirmationDialog(tr("Svuotare la cronologia? I testi fissati restano.", "Clear the history? Pinned text is kept."), isPresented: $confirmHistory.value) {
                    Button(tr("Svuota", "Clear"), role: .destructive) { clipboard.clear() }
                }
        }
    }

    private func addApp() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.prompt = tr("Ignora", "Ignore")
        guard panel.runModal() == .OK, let url = panel.url,
              let id = Bundle(url: url)?.bundleIdentifier,
              !settings.config.ignoredApps.contains(id) else { return }
        settings.config.ignoredApps.append(id)
    }
}

// MARK: - Attività

private struct NotesSettings: View {
    @ObservedObject var settings: Settings
    @ObservedObject var notes: NotesModel
    @StateObject private var message = Local("")

    var body: some View {
        Section(tr("Generali", "General")) {
            WidgetToggle(settings: settings, widget: .notes)
            Picker(tr("Colore iniziale", "Default color"), selection: $settings.config.noteColor) {
                ForEach(NotesModel.colorNames.indices, id: \.self) { Text(NotesModel.colorNames[$0]).tag($0) }
            }
            .onChange(of: settings.config.noteColor) { _, color in notes.color = color }
            Toggle(tr("Mostra data e ora", "Show date and time"), isOn: $settings.config.noteTimestamps)
            Toggle(tr("Formatta con Markdown", "Format with Markdown"), isOn: $settings.config.noteMarkdown)
        }
        Section {
            Picker(tr("Ordine", "Order"), selection: $settings.config.newestFirst) {
                Text(tr("Prima le più recenti", "Newest first")).tag(true)
                Text(tr("Prima le più vecchie", "Oldest first")).tag(false)
            }
            Toggle(tr("Raggruppa le completate", "Group completed"), isOn: $settings.config.collapseDone)
            Picker(tr("Elimina le completate", "Delete completed"), selection: $settings.config.deleteDoneDays) {
                Text(tr("Mai", "Never")).tag(0)
                Text(tr("Dopo 1 giorno", "After 1 day")).tag(1)
                Text(tr("Dopo 7 giorni", "After 7 days")).tag(7)
                Text(tr("Dopo 30 giorni", "After 30 days")).tag(30)
            }
        } header: {
            Text(tr("Elenco", "List"))
        } footer: {
            Text(tr("L'eliminazione automatica è definitiva.", "Automatic deletion is permanent."))
        }
        Section {
            HStack {
                Button(tr("Esporta…", "Export…")) { export(markdown: false) }
                Button(tr("Esporta in Markdown…", "Export as Markdown…")) { export(markdown: true) }
                Spacer()
                Button(tr("Importa…", "Import…")) { importNotes() }
            }
        } header: {
            Text(tr("Copia di sicurezza", "Backup"))
        } footer: {
            Text(message.value.isEmpty ? tr("Il file JSON si può importare di nuovo. Il Markdown serve solo per leggere.", "The JSON file can be imported again. Markdown is only for reading.") : message.value)
        }
    }

    private func export(markdown: Bool) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = markdown ? tr("Attivita MantaNotch.md", "MantaNotch tasks.md") : tr("Attivita MantaNotch.json", "MantaNotch tasks.json")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let data = markdown ? Data(notes.markdown.utf8) : try JSONEncoder().encode(notes.items)
            try data.write(to: url, options: .atomic)
            message.value = tr("Esportazione completata.", "Export complete.")
        } catch {
            message.value = tr("Esportazione non riuscita: \(error.localizedDescription)", "Export failed: \(error.localizedDescription)")
        }
    }

    private func importNotes() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let found = try JSONDecoder().decode([NoteItem].self, from: Data(contentsOf: url))
            let count = notes.merge(found)
            message.value = tr("Attività importate: \(count).", "Tasks imported: \(count).")
        } catch {
            message.value = tr("Questo file non contiene attività di MantaNotch.", "This file doesn't contain MantaNotch tasks.")
        }
    }
}
