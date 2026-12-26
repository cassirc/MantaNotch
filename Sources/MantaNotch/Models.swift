import SwiftUI
import AppKit

enum LiveActivity: Equatable {
    case none, music, timer, musicAndTimer, charging, critical, full, power
    var showsMusic: Bool { self == .music || self == .musicAndTimer }
}

@MainActor
final class AppState: ObservableObject {
    /// Prima di tutto il resto: chi usava NotchLab ritrova le sue cose.
    private let hasMoved: Void = OldName.move()
    let settings = Settings()
    let music = MusicModel()
    let lyrics = LyricsModel()
    let sound = SoundMeter()
    let timer = TimerModel()
    let battery = BatteryModel()
    let shelf = ShelfModel()
    let nearby = NearbyModel()
    let share = ShareModel()
    let stats = FocusStats()
    let headphones = HeadphonesModel()
    let devices = DevicesModel()
    let screenshots = ScreenshotWatcher()
    let clipboard = ClipboardModel()
    let calendar = CalendarModel()
    let notes = NotesModel()
    let updates = UpdatesModel()

    var openSettings: @MainActor () -> Void = {}
    var openWelcome: @MainActor () -> Void = {}

    // Al primo avvio i permessi si chiedono dalla guida, che spiega a cosa servono.
    private static let welcomeKey = "welcomed"
    private(set) var isWelcomed = UserDefaults.standard.bool(forKey: AppState.welcomeKey)
    @Published private(set) var allowsScreenshots = UserDefaults.standard.bool(forKey: AppState.welcomeKey)
    @Published private(set) var allowsMusic = UserDefaults.standard.bool(forKey: AppState.welcomeKey)

    func allowScreenshots() { allowsScreenshots = true }

    func allowMusic() {
        allowsMusic = true
        music.refresh()
    }

    func finishWelcome() {
        guard !isWelcomed else { return }
        isWelcomed = true
        UserDefaults.standard.set(true, forKey: Self.welcomeKey)
        allowScreenshots()
        allowMusic()
    }
    var close: @MainActor () -> Void = {}
    /// Luce lungo il bordo e bagliori attorno al notch.
    var playEffect: @MainActor (ChargeEffect.Kind) -> Void = { _ in }

    struct Sneak: Equatable {
        var icon: String
        var text: String
        var color: Color?
        var battery: Battery?
        /// Colora anche la scritta, non solo l'icona.
        var colorsText = false
        enum Battery { case low, critical, full }
    }

    /// Disattivata dall'utente: niente aperture, musica né avvisi, finché non la riattiva o riapre l'app.
    /// Timer e appunti copiati vanno avanti lo stesso.
    @Published private(set) var isOff = false
    /// Da disattivata, col mouse sul notch: simbolo di accensione a destra.
    @Published var showsPower = false

    func turnOff() {
        close()
        waiting.removeAll()
        endSneak()
        withAnimation(settings.animation) { isOff = true }
    }

    func turnOn() {
        endSneak()
        withAnimation(settings.animation) {
            isOff = false
            showsPower = false
        }
    }

    /// Avviso breve sotto il notch chiuso.
    @Published private(set) var sneak: Sneak?
    private var sneakEnd: Task<Void, Never>?
    /// Mouse sulla fascia in alto: mostra le schede quando sono nascoste.
    @Published var isOverHeader = false
    /// Mouse sul titolo o sul numero del timer: lì lo scorrimento cambia fase, non pagina.
    var isOverTimer = false

    /// Un'app è a schermo intero e il notch si fa da parte.
    @Published var isConcealed = false
    /// A schermo intero fa uscire il notch, chiuso, per qualche secondo.
    var peek: @MainActor (Double) -> Void = { _ in }
    /// Uscito sopra un'app a schermo intero: lì compaiono solo gli avvisi importanti.
    var isOverFullScreen = false

    /// Avvisi importanti arrivati mentre non si potevano mostrare, in ordine.
    private var waiting: [Waiting] = []
    private struct Waiting {
        let sneak: Sneak
        let seconds: Double
        let date = Date()
    }
    private var isSneakImportant = false

    /// Con `isImportant` compare anche se gli avvisi brevi sono spenti, e nessun avviso normale lo copre;
    /// con `waits`, se il notch è occupato, compare appena si libera. Dice se si è visto o si vedrà.
    @discardableResult
    func announce(_ icon: String, _ text: String, color: Color? = nil, seconds: Double = 3,
                  isImportant: Bool = false, waits: Bool = false, battery: Sneak.Battery? = nil, colorsText: Bool = false) -> Bool {
        guard !isOff, settings.config.sneakActivity || isImportant else { return false }
        let new = Sneak(icon: icon, text: text, color: color, battery: battery, colorsText: colorsText)
        if isImportant { peek(seconds) } else if isOverFullScreen { return false }
        guard !isOpen, !isConcealed, shot == nil else {
            if waits { wait(new, seconds) }
            return false
        }
        if sneak != nil, isSneakImportant {
            // Due avvisi importanti insieme: uno dopo l'altro.
            if isImportant { wait(new, seconds) }
            return isImportant
        }
        present(new, seconds, isImportant)
        return true
    }

    private func wait(_ new: Sneak, _ seconds: Double) {
        waiting.removeAll { $0.sneak == new }
        waiting.append(Waiting(sneak: new, seconds: seconds))
    }

    private func present(_ new: Sneak, _ seconds: Double, _ isImportant: Bool) {
        sneakEnd?.cancel()
        isSneakImportant = isImportant
        withAnimation(settings.animation) { sneak = new }
        sneakEnd = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            self?.endSneak()
            self?.showWaiting()
        }
    }

    /// Un nome lungo si accorcia al centro, per lasciare posto a quello che segue.
    private static func shortened(_ name: String) -> String {
        name.count <= 32 ? name : "\(name.prefix(18).trimmingCharacters(in: .whitespaces))…\(name.suffix(12).trimmingCharacters(in: .whitespaces))"
    }

    /// Mostra il prossimo avviso in attesa, se ha ancora senso.
    func showWaiting() {
        waiting.removeAll { Date().timeIntervalSince($0.date) > 300 }
        guard let next = waiting.first, !isOpen, shot == nil else { return }
        peek(next.seconds)
        guard !isConcealed, sneak == nil || !isSneakImportant else { return }
        waiting.removeFirst()
        present(next.sneak, next.seconds, true)
    }

    /// Collegando o staccando il caricatore, gli avvisi sulla batteria non valgono più.
    private func endBatteryAlerts() {
        waiting.removeAll { $0.sneak.battery != nil }
        guard sneak?.battery != nil else { return }
        endSneak()
        showWaiting()
    }

    /// Lascia il posto a uno screenshot; un avviso importante torna dopo.
    func interruptSneak() {
        if let sneak, isSneakImportant { waiting.insert(Waiting(sneak: sneak, seconds: 4), at: 0) }
        endSneak()
    }

    /// Frase cantata in questo momento, sotto il notch chiuso.
    @Published private(set) var lyric: LyricLine?

    /// Il testo serve anche a notch chiuso: solo con l'opzione accesa e la musica che suona.
    var wantsLyric: Bool {
        settings.config.closedLyrics && settings.config.showLyrics && settings.config.musicActivity
            && music.isPlaying && !isOff
    }

    /// Segue la canzone finché il compito non viene annullato.
    func followLyric() async {
        var lastSync = Date()
        while !Task.isCancelled {
            var line: LyricLine?
            // Sopra un'app a schermo intero il testo darebbe fastidio.
            if !isOverFullScreen, case .synced(let lines) = lyrics.content {
                let index = lines.current(at: music.elapsed(at: Date()) + lyrics.shift(title: music.title, artist: music.artist))
                if lines.indices.contains(index) { line = lines[index] }
                // Rimette in pari il tempo se sposti la canzone dal player.
                if Date().timeIntervalSince(lastSync) > 8 {
                    lastSync = Date()
                    music.syncPosition()
                }
            }
            show(line)
            try? await Task.sleep(for: .seconds(0.15))
        }
        show(nil)
    }

    private func show(_ line: LyricLine?) {
        guard line != lyric else { return }
        // Comparendo e sparendo cambia la forma del notch; tra una frase e l'altra solo il testo.
        withAnimation(line == nil || lyric == nil ? settings.animation : .easeInOut(duration: 0.4)) { lyric = line }
    }

    /// Screenshot appena fatto, sotto il notch chiuso.
    @Published var shot: Screenshot?
    static let shotWidth: CGFloat = 310
    static let shotHeight: CGFloat = 80
    var closeShot: @MainActor () -> Void = {}

    func endSneak() {
        guard sneak != nil else { return }
        sneakEnd?.cancel()
        withAnimation(settings.animation) { sneak = nil }
    }

    init() {
        music.onTrackChange = { [weak self] title, artist in
            guard let self else { return }
            self.announce("music.note", artist.isEmpty ? title : "\(title) · \(artist)")
        }
        timer.onUpdate = { [weak self] text in
            guard let self, self.settings.enabledWidgets.contains(.timer) else { return }
            self.announce("timer", text)
        }
        timer.sessions = { [settings] in settings.config.sprints }
        timer.onEnd = { [settings] ended, next in
            if settings.config.sounds { NSSound(named: settings.config.timerSound)?.play() }
            if settings.config.notifications { Notifier.send(tr("\(ended): finito", "\(ended): done"), tr("Ora: \(next)", "Now: \(next)")) }
        }
        music.isAllowed = { [weak self, settings] in self?.allowsMusic == true && settings.config.player.allows($0) }
        clipboard.isEnabled = { [settings] in settings.config.saveClipboard }
        clipboard.isIgnored = { [settings] in settings.config.ignoredApps.contains($0) }
        clipboard.onCopy = { [weak self] text in
            guard let self, self.settings.config.clipboardSneak else { return }
            let line = text.split(whereSeparator: \.isNewline).first.map(String.init) ?? text
            self.announce("doc.on.clipboard", String(line.prefix(80)))
        }
        nearby.onSent = { [weak self] text in self?.announce("paperplane.fill", text) }
        timer.onFocus = { [stats] in stats.add($0) }
        devices.isEnabled = { [settings] in settings.enabledWidgets.contains(.devices) }
        devices.isVisible = { [weak self] in self?.page == .home && self?.isHeld == false }
        devices.update = { [weak self] change in
            guard let self else { return }
            withAnimation(self.settings.animation) {
                change()
                self.hasDevices = !self.devices.list.isEmpty
            }
        }
        Task { [devices] in await devices.refresh() }
        headphones.onConnect = { [weak self] name, icon, percent in
            guard let self, self.settings.config.headphones else { return }
            let isLow = percent.map { $0 <= HeadphonesModel.lowPercent } ?? false
            let text = percent.map { "\(Self.shortened(name)) · \($0)%" } ?? name
            self.announce(icon, text, color: isLow ? .red : nil, seconds: 5, isImportant: true, waits: true, colorsText: isLow)
            // Cuffie scariche: basta la scritta rossa, senza bagliore.
            if !isLow { self.playEffect(.headphones(percent)) }
        }
        updates.onFound = { [weak self] version in
            self?.announce("arrow.down.circle.fill", tr("MantaNotch \(version) è disponibile", "MantaNotch \(version) is available"),
                           color: .blue, seconds: 6, isImportant: true, waits: true)
        }
        battery.onPlug = { [weak self] in
            guard let self else { return }
            self.endBatteryAlerts()
            self.peek(3)   // la percentuale si vede anche con la luce spenta
            guard self.settings.config.chargeEffect else { return }
            self.playEffect(.charge(self.battery.percent))
        }
        battery.onLow = { [weak self] percent in
            guard let self, self.settings.config.lowBattery else { return }
            if ChargeLevel(percent) == .critical {
                self.announce("bolt.slash.fill", tr("Batteria critica, collega il caricatore", "Critical battery, plug in the charger"),
                              color: .red, seconds: 6, isImportant: true, waits: true, battery: .critical)
                self.playEffect(.critical)
                return
            }
            self.announce("battery.25percent", tr("Batteria al \(percent)%", "Battery at \(percent)%"), color: .red, seconds: 5, isImportant: true, waits: true, battery: .low)
            self.playEffect(.low)
        }
        battery.onUnplug = { [weak self] in self?.endBatteryAlerts() }
        battery.onFull = { [weak self] percent in
            guard let self, self.settings.config.fullBattery else { return }
            self.announce("checkmark.circle.fill", BatteryModel.fullText(percent),
                          color: .green, seconds: 5, isImportant: true, waits: true, battery: .full)
            self.playEffect(.full(percent))
        }
        calendar.onSoon = { [weak self] title, minutes in
            guard let self else { return true }
            // Prima il tempo: con un titolo lungo la fine della riga non si vede.
            let when = minutes == 1 ? tr("Tra 1 minuto", "In 1 minute") : tr("Tra \(minutes) min", "In \(minutes) min")
            return self.announce("calendar", "\(when) · \(title)", seconds: 8, isImportant: true)
        }
        calendar.lead = { [settings] in settings.config.eventAlerts ? settings.config.eventLead : nil }
        calendar.isHidden = { [settings] in settings.config.hiddenCalendars.contains($0) }
        calendar.wantsReminders = { [settings] in settings.config.showReminders }
        calendar.refresh()
        notes.color = settings.config.noteColor
        timer.duration = { [settings] phase in
            switch phase {
            case .focus: return Double(settings.config.focusMinutes) * 60
            case .rest: return Double(settings.config.breakMinutes) * 60
            case .longRest: return Double(settings.config.longBreakMinutes) * 60
            }
        }
    }

    /// Vero mentre si scrive una nota: il notch resta aperto.
    var isEditing = false

    @Published var isOpen = false
    @Published private(set) var page = Page.home
    /// Verso in cui scorre la nuova pagina.
    private(set) var movesForward = true
    /// Zona occupata dalla fotocamera, o dall'isola disegnata dall'app.
    @Published var notchSize = CGSize(width: 190, height: 32)

    enum Housing {
        /// Notch vero, o disegnato dall'app sugli schermi senza.
        case notch
        /// Isola disegnata dall'app: dietro non c'è nessuna fotocamera.
        case island
        /// Dynamic Island di Apple: la nostra le sta attorno.
        case appleIsland
    }
    @Published var housing = Housing.notch
    /// Lo schermo ha un notch vero, che non si può spostare né cambiare.
    @Published var hasRealNotch = false
    var isIsland: Bool { housing != .notch }
    /// Distanza dal bordo alto dello schermo: 0 per il notch.
    @Published var topGap: CGFloat = 0
    /// Altezza della riga con le icone quando è aperto.
    var headerHeight: CGFloat { housing == .island ? 38 : notchSize.height }
    var closedArtwork: CGFloat { min(24, notchSize.height - 6) }

    /// L'isola vuota può sparire; attorno a quella di Apple non serve mai.
    var isHidden: Bool {
        guard isIsland, !isOpen, activity == .none, sneak == nil, lyric == nil, shot == nil else { return false }
        return isOff || housing == .appleIsland || settings.config.hideEmptyIsland
    }

    var shape: NotchShape {
        let config = settings.config
        if isIsland {
            return NotchShape(topRadius: 0, bottomRadius: isOpen ? config.cornerRadius + 10 : 24, isIsland: true)
        }
        return NotchShape(topRadius: isOpen ? config.topRadius : min(5, config.topRadius),
                          bottomRadius: isOpen ? config.cornerRadius : 10)
    }

    /// Riquadro con i dettagli della batteria.
    @Published var showBattery = false
    /// Distanza del riquadro dal bordo destro del pannello.
    static let batteryInset: CGFloat = 10

    /// Controlli rapidi della musica a destra del notch chiuso.
    @Published var showControls = false

    static let sideWidth: CGFloat = 44
    static let controlsWidth: CGFloat = 104
    /// Larghezza totale del notch chiuso con la musica: 248 pt = 496 pixel sullo schermo Retina.
    static let musicWidth: CGFloat = 248
    var leftWidth: CGFloat {
        switch activity {
        case .music where isIsland: return Self.sideWidth
        case .music: return max(28, (Self.musicWidth - notchSize.width) / 2)
        case .musicAndTimer: return 58   // copertina e barre
        case .power: return 0
        default: return Self.sideWidth
        }
    }
    var rightWidth: CGFloat {
        if showControls { return Self.controlsWidth }
        if activity == .power { return 34 }
        return activity == .musicAndTimer ? 50 : leftWidth
    }
    /// Quanto il notch chiuso sporge a sinistra e a destra dal centro della fotocamera.
    /// I due lati sono indipendenti: quando cambia uno, l'altro resta fermo.
    private var closedSides: (left: CGFloat, right: CGFloat) {
        let bar = notchSize.width + CGFloat(settings.config.closedWidth)
        var left = bar / 2, right = bar / 2
        if activity != .none {
            // I contenuti ai lati non devono finire dietro la fotocamera.
            let half = max(bar, notchSize.width) / 2
            left = half + leftWidth
            right = half + rightWidth
        }
        if shot != nil {
            left = max(left, Self.shotWidth / 2)
            right = max(right, Self.shotWidth / 2)
        } else if sneak != nil || lyric != nil {
            left = max(left, Self.sneakWidth / 2)
            right = max(right, Self.sneakWidth / 2)
        }
        return (left, right)
    }
    var closedOffset: CGFloat { (closedSides.right - closedSides.left) / 2 }
    static let sneakWidth: CGFloat = 264
    static let sneakHeight: CGFloat = 21
    /// Larghezza massima, decisa dallo schermo.
    var maxWidth: CGFloat = 1400

    /// Cosa mostrare ai lati del notch quando è chiuso.
    var activity: LiveActivity {
        if isOff { return showsPower ? .power : .none }
        let widgets = settings.enabledWidgets
        if battery.justPlugged { return .charging }
        if sneak?.battery == .critical { return .critical }
        if sneak?.battery == .full { return .full }
        let hasTimer = settings.config.timerActivity && timer.isActive && widgets.contains(.timer)
        // Mettendo in pausa dai controlli rapidi, la musica resta finché il mouse è lì.
        let hasMusic = settings.config.musicActivity
            && (music.isPlaying || (showControls && !music.title.isEmpty))
        if hasMusic { return hasTimer ? .musicAndTimer : .music }
        if hasTimer { return .timer }
        return .none
    }

    /// Resta aperto finché non si fa clic: musica, oppure un codice QR da inquadrare.
    var isPinned: Bool { page == .music || (page == .files && share.active != nil) }

    /// Tenuto aperto con la puntina, su qualunque pagina: si chiude con un clic in un punto vuoto.
    @Published var isHeld = false

    func show(_ new: Page) {
        guard new != page else { return }
        let pages = settings.pages
        movesForward = (pages.firstIndex(of: new) ?? 0) > (pages.firstIndex(of: page) ?? 0)
        page = new
    }

    var closedSize: CGSize {
        let sides = closedSides
        var height = max(10, notchSize.height + CGFloat(settings.config.closedHeight))
        if shot != nil {
            height = max(height, notchSize.height) + Self.shotHeight
        } else if sneak != nil || lyric != nil { height = max(height, notchSize.height) + Self.sneakHeight }
        return CGSize(width: sides.left + sides.right, height: height)
    }

    @Published private var hasDevices = false
    /// La sezione dei dispositivi esiste solo quando ce n'è almeno uno.
    var homeWidgets: [HomeWidget] { settings.enabledWidgets.filter { $0 != .devices || hasDevices } }

    var openSize: CGSize {
        let normal = CGFloat(settings.config.height)
        // La pagina della musica è appena più alta, per far stare i testi.
        let height = page == .music ? max(normal, 172) : normal
        // I dispositivi allargano la pagina principale, così le altre sezioni non si stringono.
        let extra = page == .home && homeWidgets.contains(.devices) ? settings.devicesWidth : 0
        return CGSize(width: min(px(CGFloat(settings.config.width) + extra), maxWidth), height: headerHeight + px(height))
    }

    /// Quanto la riga delle icone rientra dai bordi quando la pagina è più larga: le icone restano ferme
    /// cambiando pagina, altrimenti sotto il mouse ne finirebbe un'altra.
    var headerInset: CGFloat { max(0, openSize.width - min(px(CGFloat(settings.config.width)), maxWidth)) / 2 }

    var currentSize: CGSize { isOpen ? openSize : closedSize }

    /// Zona che apre il notch. La riga del testo non conta: resta lì a lungo e coprirebbe le finestre sotto.
    var hoverSize: CGSize {
        guard !isOpen, sneak == nil, shot == nil, lyric != nil else { return currentSize }
        return CGSize(width: currentSize.width, height: currentSize.height - Self.sneakHeight)
    }
}
