import SwiftUI
import AppKit
import Combine

final class NotchPanel: NSPanel {
    /// Solo da aperto: i controlli rapidi non devono rubare la tastiera.
    var allowsKey = false
    override var canBecomeKey: Bool { allowsKey }
    override var canBecomeMain: Bool { false }

    // L'app non ha un menu Modifica: qui funzionano copia, incolla e annulla nelle note.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
        let action: Selector?
        switch (flags, event.charactersIgnoringModifiers?.lowercased()) {
        case (.command, "c"): action = #selector(NSText.copy(_:))
        case (.command, "x"): action = #selector(NSText.cut(_:))
        case (.command, "v"): action = #selector(NSText.paste(_:))
        case (.command, "a"): action = #selector(NSText.selectAll(_:))
        case (.command, "z"): action = Selector(("undo:"))
        case ([.command, .shift], "z"): action = Selector(("redo:"))
        default: action = nil
        }
        if let action, NSApplication.shared.sendAction(action, to: nil, from: self) { return true }
        return super.performKeyEquivalent(with: event)
    }

    // Permette alla finestra di stare sopra la barra dei menu.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// Posiziona la finestra sul notch e decide quando aprirla e chiuderla.
@MainActor
final class NotchController {
    private let state: AppState
    private let panel: NotchPanel
    private var monitors: [Any] = []
    private var displayChange: AnyCancellable?
    private var screenshotChange: AnyCancellable?
    private var shotTimer: Timer?
    private var swipe = Swipe()
    private var shotEnd = Date()
    private var clickTimer: Timer?
    private var controlsTimer: Timer?
    /// Dopo una chiusura a mano non si riapre finché il mouse non esce.
    private var waitsForExit = false
    private let charge = ChargeEffect()
    private var screen: NSScreen?
    private var pendingOpen: DispatchWorkItem?
    private var fullScreenChange: AnyCancellable?
    /// Altezza della barra dei menu, quando si vede.
    private var menuBar: CGFloat = 0
    private var pausedForSleep = false
    /// Vero solo se macOS porta la finestra anche negli spazi a schermo intero.
    private var followsFullScreen = false
    private var panelAlpha: CGFloat = 1
    private var fullScreenChecks: Task<Void, Never>?
    /// Falso se macOS non permette di scegliere le scrivanie.
    private var canChooseSpaces = true
    /// Portato sopra un'app a schermo intero: aperto con un clic, o chiuso per un avviso.
    private var isSummoned = false {
        didSet { state.isOverFullScreen = isSummoned }
    }
    /// Fin quando resta fuori per un avviso.
    private var peekUntil = Date.distantPast
    private var peekEnd: Task<Void, Never>?
    private var fullScreenClickTimer: Timer?
    private var seenClicks: UInt32 = 0
    private var firstClick = Date.distantPast
    private var closeTimer: Timer?
    private var holdUntil = Date.distantPast
    private var dragCount = NSPasteboard(name: .drag).changeCount
    private var top = CGPoint.zero   // centro del bordo superiore dello schermo

    init(state: AppState) {
        self.state = state
        panel = NotchPanel(contentRect: NSRect(x: 0, y: 0, width: 1400, height: 420),
                           styleMask: [.borderless, .nonactivatingPanel],
                           backing: .buffered, defer: false)
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 3)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.isMovable = false
        panel.hidesOnDeactivate = false
        panel.animationBehavior = .none   // niente dissolvenza di sistema
        panel.ignoresMouseEvents = true

        let host = FirstMouseHostingView(rootView: NotchView(state: state))
        host.sizingOptions = []
        host.safeAreaRegions = []
        panel.contentView = host

        applyFullScreenChoice(state.settings.config.hideInFullScreen)
        place()
        panel.orderFrontRegardless()
        watchWorkspace()
        checkFullScreenSoon()

        NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.place() }
        }
        state.close = { [weak self] in
            self?.close()
            self?.waitsForExit = true
        }
        state.playEffect = { [weak self] kind in
            guard let self, !self.state.isOff else { return }
            self.peek(kind.duration)
            guard !self.state.isConcealed, let screen = self.screen else { return }
            self.charge.play(on: screen, state: self.state, kind: kind, below: self.panel.level)
        }
        state.peek = { [weak self] in self?.peek($0) }
        state.closeShot = { [weak self] in self?.hideShot() }
        state.screenshots.onNew = { [weak self] in self?.showShot($0) }
        // Il permesso per la cartella si chiede dopo la guida al primo avvio.
        screenshotChange = state.settings.$config.map(\.screenshots)
            .combineLatest(state.$allowsScreenshots) { $0 && $1 }.removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak state] isOn in
                MainActor.assumeIsolated {
                    if isOn { state?.screenshots.start() } else { state?.screenshots.stop() }
                }
            }
        state.timer.onFinish = { [weak self] in self?.announceTimer() }
        displayChange = state.settings.$config.map { "\($0.display)|\($0.islandWithoutNotch)" }.removeDuplicates().dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.place() } }
        startMonitors()

        // Se la musica suona già, mostra subito copertina e colore.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
            MainActor.assumeIsolated { self?.state.music.refresh() }
        }
    }

    // MARK: Schermo intero e stop

    private func watchWorkspace() {
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.activeSpaceDidChangeNotification, NSWorkspace.didActivateApplicationNotification] {
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.checkFullScreenSoon() }
            }
        }
        center.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                if self.state.timer.pauseForSleep() { self.pausedForSleep = true }
            }
        }
        center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.pausedForSleep else { return }
                self.pausedForSleep = false
                DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
                    MainActor.assumeIsolated {
                        _ = self?.state.announce("timer", tr("Timer in pausa: il Mac era in stop", "Timer paused while your Mac slept"),
                                                 seconds: 5, isImportant: true, waits: true)
                    }
                }
            }
        }
        fullScreenChange = state.settings.$config.map(\.hideInFullScreen).removeDuplicates().dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] hides in
                MainActor.assumeIsolated {
                    self?.applyFullScreenChoice(hides)
                    self?.checkFullScreenSoon()
                }
            }
    }

    private func applyFullScreenChoice(_ hides: Bool) {
        panel.collectionBehavior = hides
            ? [.canJoinAllSpaces, .stationary, .ignoresCycle]
            : [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        keepOnDesktops()
    }

    /// Con `canJoinAllSpaces` il notch comparirebbe per un attimo anche a schermo intero:
    /// qui sta solo nelle scrivanie, scelte una per una. Va ripetuto quando ne nasce una nuova.
    private func keepOnDesktops() {
        guard state.settings.config.hideInFullScreen, canChooseSpaces, !isSummoned,
              let screen, panel.isVisible else { return }
        if panel.collectionBehavior.contains(.canJoinAllSpaces) { panel.collectionBehavior = [.stationary, .ignoresCycle] }
        if !Spaces.keepOnDesktops(panel, screen) {
            canChooseSpaces = false
            panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        }
    }

    /// Subito, e di nuovo quando il passaggio animato tra gli spazi è finito.
    private func checkFullScreenSoon() {
        fullScreenChecks?.cancel()   // un passaggio nuovo annulla i controlli di quello prima
        checkFullScreen(isSettled: false)
        fullScreenChecks = Task { [weak self] in
            for (pause, isSettled) in [(0.15, false), (0.3, false), (0.9, true), (0.8, true)] {
                try? await Task.sleep(for: .seconds(pause))
                guard !Task.isCancelled else { return }
                self?.checkFullScreen(isSettled: isSettled)
            }
        }
    }

    /// `isSettled`: il passaggio animato è finito di sicuro.
    private func checkFullScreen(isSettled: Bool) {
        let isFullScreen = screen.flatMap { Spaces.isFullScreen($0) } ?? (!panel.isOnActiveSpace || coversScreen())
        if isSummoned {
            if isFullScreen { return }   // resta finché non si chiude
            isSummoned = false
            applyFullScreenChoice(state.settings.config.hideInFullScreen)
        }
        let conceals = state.settings.config.hideInFullScreen && isFullScreen
        // Con la puntina segue anche sopra un'app a schermo intero.
        if conceals, state.isOpen, state.isHeld {
            bringOverFullScreen()
            return
        }
        keepOnDesktops()
        if conceals, isSettled, !followsFullScreen, isPanelOnScreen { followsFullScreen = true }
        // Di solito la finestra resta sulla scrivania e scivola via e torna insieme a lei: nasconderla
        // la farebbe ricomparire in ritardo. Serve solo se macOS la porta anche a schermo intero.
        setVisible(!(conceals && followsFullScreen))
        guard conceals != state.isConcealed else { return }
        if conceals {
            pendingOpen?.cancel()
            pendingOpen = nil
            close()
            hideShot()
            hideControls()
            waitsForExit = false
        }
        state.isConcealed = conceals
        if !conceals { state.showWaiting() }
    }

    private func setVisible(_ isVisible: Bool) {
        let alpha: CGFloat = isVisible ? 1 : 0
        guard panelAlpha != alpha else { return }
        fade(to: alpha, duration: isVisible ? 0.25 : 0)   // a schermo intero sparisce subito
    }

    private func fade(to alpha: CGFloat, duration: Double) {
        panelAlpha = alpha
        NSAnimationContext.runAnimationGroup { context in
            context.duration = duration
            self.panel.animator().alphaValue = alpha
        }
    }

    // MARK: Apertura a schermo intero

    private var isMouseOnNotch: Bool {
        let size = state.notchSize
        let area = NSRect(x: top.x - size.width / 2, y: top.y - state.topGap - size.height,
                          width: size.width, height: state.topGap + size.height + 10)
        return area.contains(NSEvent.mouseLocation)
    }

    /// Finché il mouse è sul notch nascosto, conta i clic: lì dietro non sempre arrivano come eventi.
    private func waitForFullScreenClick() {
        guard !state.isOff, fullScreenClickTimer == nil, state.settings.config.clickInFullScreen, isMouseOnNotch else { return }
        seenClicks = Self.clicks()
        firstClick = .distantPast
        let t = Timer(timeInterval: 0.03, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                guard self.state.isConcealed, self.isMouseOnNotch else { return self.stopFullScreenClick() }
                let now = Self.clicks()
                guard now != self.seenClicks else { return }
                let isDouble = now &- self.seenClicks > 1
                    || Date().timeIntervalSince(self.firstClick) < NSEvent.doubleClickInterval
                self.seenClicks = now
                self.firstClick = Date()
                // Senza un notch vero lì ci sono le schede del browser e altri comandi: serve un doppio clic.
                if self.state.hasRealNotch || isDouble {
                    self.stopFullScreenClick()
                    self.summon()
                }
            }
        }
        RunLoop.main.add(t, forMode: .common)
        fullScreenClickTimer = t
    }

    /// Quanti clic ha contato macOS finora.
    private static func clicks() -> UInt32 {
        CGEventSource.counterForEventType(.combinedSessionState, eventType: .leftMouseDown)
    }

    private func stopFullScreenClick() {
        fullScreenClickTimer?.invalidate()
        fullScreenClickTimer = nil
    }

    /// Porta il notch sopra l'app a schermo intero e lo apre.
    private func summon() {
        guard !isSummoned else { return }
        bringOverFullScreen()
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated { self?.open(.home) }
        }
    }

    private func bringOverFullScreen() {
        isSummoned = true
        state.isConcealed = false
        panel.alphaValue = 0
        panelAlpha = 0
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        panel.orderFrontRegardless()
        setVisible(true)
    }

    /// Un avviso importante a schermo intero: il notch esce chiuso, poi sparisce da solo.
    private func peek(_ seconds: Double) {
        guard !state.isOff, state.settings.config.alertsInFullScreen, state.isConcealed || isSummoned, !state.isOpen else { return }
        peekUntil = max(peekUntil, Date().addingTimeInterval(seconds + 0.3))
        if isSummoned { setVisible(true) } else { bringOverFullScreen() }
        peekEnd?.cancel()
        peekEnd = Task { [weak self] in
            guard let wait = self?.peekUntil.timeIntervalSinceNow else { return }
            try? await Task.sleep(for: .seconds(max(0, wait)))
            if !Task.isCancelled { self?.dismissSoon() }
        }
    }

    /// Falso se intanto è stato aperto o è arrivato un altro avviso.
    private var canDismiss: Bool { isSummoned && !state.isOpen && Date() >= peekUntil }

    /// Dopo la chiusura sfuma via e torna nelle sole scrivanie.
    private func dismissSoon() {
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(0.35))
            guard let self, self.canDismiss else { return }
            self.fade(to: 0, duration: 0.18)
            try? await Task.sleep(for: .seconds(0.22))
            guard self.canDismiss else { return }
            self.isSummoned = false
            if !self.canChooseSpaces { self.followsFullScreen = true }   // allora resta trasparente
            self.applyFullScreenChoice(self.state.settings.config.hideInFullScreen)
            self.checkFullScreenSoon()
        }
    }

    private var isPanelOnScreen: Bool {
        let info = CGWindowListCopyWindowInfo([.optionIncludingWindow], CGWindowID(panel.windowNumber)) as? [[String: Any]]
        return info?.first?[kCGWindowIsOnscreen as String] as? Bool ?? false
    }

    /// Vero se una finestra dell'app in uso occupa anche la zona della barra dei menu.
    private func coversScreen() -> Bool {
        guard menuBar > 0, let screen, let app = NSWorkspace.shared.frontmostApplication, let main = NSScreen.screens.first,
              let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]] else { return false }
        // Qui le coordinate partono dall'angolo in alto a sinistra dello schermo principale.
        let area = CGRect(x: screen.frame.minX, y: main.frame.maxY - screen.frame.maxY,
                          width: screen.frame.width, height: screen.frame.height)
        let owner = Int(app.processIdentifier)
        return list.contains { window in
            guard window[kCGWindowLayer as String] as? Int == 0, window[kCGWindowOwnerPID as String] as? Int == owner,
                  let bounds = window[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: bounds as CFDictionary) else { return false }
            return abs(frame.minX - area.minX) < 1 && abs(frame.width - area.width) < 1
                && frame.maxY >= area.maxY - 1 && frame.minY < area.minY + menuBar - 0.5
        }
    }

    private func place() {
        guard let screen = NSScreen.screens.first(where: { $0.localizedName == state.settings.config.display })
                ?? NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 }) ?? NSScreen.main
        else { return }
        measure(screen)
        self.screen = screen
        let bar = screen.frame.maxY - screen.visibleFrame.maxY
        if bar > 0 { menuBar = bar }
        top = CGPoint(x: screen.frame.midX, y: screen.frame.maxY)
        let size = CGSize(width: min(1400, screen.frame.width), height: 420)
        state.maxWidth = size.width - 60   // spazio per l'ombra
        panel.setFrame(NSRect(x: top.x - size.width / 2, y: top.y - size.height,
                              width: size.width, height: size.height), display: true)
        keepOnDesktops()
    }

    /// Riconosce cosa c'è in cima allo schermo: notch, Dynamic Island di Apple o nulla.
    private func measure(_ screen: NSScreen) {
        let menuBar = screen.frame.maxY - screen.visibleFrame.maxY
        var hasRealNotch = false
        defer { state.hasRealNotch = hasRealNotch }
        if let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea, screen.safeAreaInsets.top > 0 {
            let camera = CGSize(width: screen.frame.width - left.width - right.width, height: screen.safeAreaInsets.top)
            // Il notch è largo quasi sei volte la sua altezza, l'isola meno di due.
            if camera.width > camera.height * 3 {
                state.housing = .notch
                state.topGap = 0
                state.notchSize = camera
                hasRealNotch = true
            } else {
                // L'isola è staccata dal bordo di quanto la barra dei menu avanza sotto di lei.
                let inset = menuBar > camera.height ? min(menuBar - camera.height, 10) : 5
                let gap = max(1, inset - 3)
                state.housing = .appleIsland
                state.topGap = gap
                // Quella di Apple si allarga da sola fino a circa 140 pt: i nostri contenuti stanno fuori.
                state.notchSize = CGSize(width: max(camera.width + 20, 150), height: camera.height + 3 - gap)
            }
        } else if state.settings.config.islandWithoutNotch {
            let height = menuBar > 0 ? min(max(menuBar - 2, 24), 32) : 26
            state.housing = .island
            state.topGap = max(2, (menuBar - height) / 2)
            state.notchSize = CGSize(width: 110, height: height)
        } else {
            state.housing = .notch
            state.topGap = 0
            state.notchSize = CGSize(width: 190, height: 32)
        }
    }

    private func startMonitors() {
        let mask: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged, .leftMouseDown]
        if let m = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] event in
            let type = event.type
            MainActor.assumeIsolated { self?.mouse(type) }
        }) { monitors.append(m) }
        if let m = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { [weak self] event in
            let type = event.type
            MainActor.assumeIsolated { self?.mouse(type) }
            return event
        }) { monitors.append(m) }
        // Esc arriva qui solo se hai fatto clic nel notch: altrimenti la tastiera è dell'app che stai usando.
        if let m = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { [weak self] event in
            guard event.keyCode == 53 else { return event }
            let isUsed = MainActor.assumeIsolated { () -> Bool in
                guard let self, self.state.isOpen, event.window === self.panel else { return false }
                self.state.close()
                return true
            }
            return isUsed ? nil : event
        }) { monitors.append(m) }
        if let m = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel, handler: { [weak self] event in
            let isUsed = MainActor.assumeIsolated { self?.scroll(event) ?? false }
            return isUsed ? nil : event
        }) { monitors.append(m) }
    }

    // MARK: Scorrimento tra le pagine

    /// Quanto devono scorrere le dita, in punti, per cambiare pagina e per cambiare fase del timer.
    private static let pageSwipe: CGFloat = 80
    private static let phaseSwipe: CGFloat = 110

    /// Un gesto con due dita, dall'inizio a quando si alzano.
    private struct Swipe {
        var x: CGFloat = 0
        var y: CGFloat = 0
        /// Elenco orizzontale sotto il cursore: ha la precedenza finché può scorrere.
        var list: NSScrollView?
        var isDone = false
        /// Cominciato sul timer: cambia la fase invece della pagina.
        var isOnTimer = false
    }

    /// Restituisce true quando l'evento è servito a cambiare pagina, o fase del timer.
    private func scroll(_ event: NSEvent) -> Bool {
        guard state.isOpen, event.window === panel else { return false }
        if event.phase == .began {
            swipe = Swipe()
            // A timer partito la fase non si cambia scorrendo: si perderebbe il tempo fatto.
            swipe.isOnTimer = state.isOverTimer && !state.timer.isActive
            swipe.list = swipe.isOnTimer ? nil : horizontalList(at: event.locationInWindow)
        }
        guard swipe.isOnTimer || state.settings.config.pagesOnSwipe else { return false }
        // Solo le dita sul trackpad: niente inerzia e niente rotella del mouse.
        guard event.phase == .began || event.phase == .changed else {
            // Dopo un cambio di pagina l'inerzia non deve muovere la pagina nuova.
            return swipe.isDone && event.momentumPhase != []
        }
        if swipe.isDone { return true }
        swipe.x += event.scrollingDeltaX
        swipe.y += event.scrollingDeltaY
        if swipe.isOnTimer {
            changePhase()
            return true
        }
        guard abs(swipe.x) > Self.pageSwipe, abs(swipe.x) > abs(swipe.y) * 1.5 else { return false }

        let goesForward = swipe.x < 0
        if let list = swipe.list, canScroll(list, forward: goesForward) { return false }
        swipe.isDone = true
        let pages = state.settings.pages
        guard let index = pages.firstIndex(of: state.page) else { return true }
        let next = index + (goesForward ? 1 : -1)
        guard pages.indices.contains(next) else { return true }
        withAnimation(state.settings.animation) { state.show(pages[next]) }
        if state.settings.config.haptics {
            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        }
        return true
    }

    /// Serve uno scorrimento deciso e dritto. Uno per gesto.
    private func changePhase() {
        let x = abs(swipe.x), y = abs(swipe.y)
        guard max(x, y) > Self.phaseSwipe, max(x, y) > min(x, y) * 2 else { return }
        swipe.isDone = true
        let goesForward = (x > y ? swipe.x : swipe.y) < 0
        let timer = state.timer
        let hasChanged = withAnimation(.easeInOut(duration: 0.25)) { () -> Bool in
            if goesForward {
                timer.skip()
                return true
            }
            return timer.goBack()
        }
        if hasChanged, state.settings.config.haptics {
            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        }
    }

    private func horizontalList(at point: NSPoint) -> NSScrollView? {
        var view = panel.contentView?.hitTest(point)
        while let current = view {
            if let list = current as? NSScrollView, let content = list.documentView,
               content.frame.width > list.contentView.bounds.width + 1 { return list }
            view = current.superview
        }
        return nil
    }

    /// Vero se l'elenco ha ancora qualcosa da mostrare in quella direzione.
    private func canScroll(_ list: NSScrollView, forward: Bool) -> Bool {
        guard let content = list.documentView else { return false }
        let visible = list.contentView.bounds
        return forward ? visible.maxX < content.frame.maxX - 2 : visible.minX > content.frame.minX + 2
    }

    private func mouse(_ type: NSEvent.EventType) {
        if state.isConcealed {
            waitForFullScreenClick()
            return
        }
        guard !state.isOpen, !isSummoned, state.shot == nil else { return }
        if state.isOff {
            // Senza un notch vero lì ci sono altri comandi: si riattiva solo dalla barra dei menu.
            guard state.hasRealNotch else { return }
            waitForClick()
            if !state.showsPower, isMouseInside(margin: 0) { state.showsPower = true }
            if type == .leftMouseDown, isMouseInside(margin: 0) {
                waitsForExit = false
                state.turnOn()
                open(.home)
            }
            return
        }
        if waitsForExit {
            if isMouseInside(margin: 0) { return }
            waitsForExit = false
        }
        let pasteboard = NSPasteboard(name: .drag)
        if type == .leftMouseDown {
            dragCount = pasteboard.changeCount
            if !state.settings.config.openOnHover, !state.showControls, isMouseInside(margin: 0) { open(.home) }
            return
        }
        // Trascinare una finestra non apre il notch: serve un vero drag di file.
        let isDrag = type == .leftMouseDragged
        if isDrag, pasteboard.changeCount == dragCount { return }

        if !isDrag, isMouseOnMusicSide {
            pendingOpen?.cancel()
            pendingOpen = nil
            showControls()
            return
        }
        if !isDrag, !state.settings.config.openOnHover {
            waitForClick()
            return
        }

        guard isMouseInside(margin: isDrag ? 30 : 0) else {
            pendingOpen?.cancel()
            pendingOpen = nil
            return
        }
        guard pendingOpen == nil else { return }
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.pendingOpen = nil
                if self.state.showControls { return }
                if self.isMouseInside(margin: isDrag ? 30 : 0) {
                    self.open(isDrag ? .files : .home)
                }
            }
        }
        pendingOpen = work
        DispatchQueue.main.asyncAfter(deadline: .now() + (isDrag ? 0 : state.settings.config.openDelay), execute: work)
    }

    /// Con l'apertura a clic la finestra riceve il mouse solo mentre è sopra il notch.
    private func waitForClick() {
        guard isMouseInside(margin: 0) else { return }
        panel.ignoresMouseEvents = false
        guard clickTimer == nil else { return }
        let t = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                if !self.state.isOpen, self.isMouseInside(margin: 0) { return }
                if !self.state.isOpen { self.panel.ignoresMouseEvents = true }
                if self.state.showsPower { self.state.showsPower = false }
                self.clickTimer?.invalidate()
                self.clickTimer = nil
            }
        }
        RunLoop.main.add(t, forMode: .common)
        clickTimer = t
    }

    /// A destra della fotocamera, quando il notch chiuso mostra la musica.
    private var isMouseOnMusicSide: Bool {
        !state.isOpen && state.activity.showsMusic && isMouseInside(margin: 0)
            && NSEvent.mouseLocation.x > top.x + state.notchSize.width / 2
    }

    /// Mostra lo screenshot per qualche secondo; con il mouse sopra resta.
    private func showShot(_ shot: Screenshot) {
        guard !state.isOff, !state.isOpen, !state.isConcealed, !isSummoned else { return }
        pendingOpen?.cancel()
        pendingOpen = nil
        hideControls()
        state.interruptSneak()
        withAnimation(state.settings.animation) { state.shot = shot }
        shotEnd = Date().addingTimeInterval(6)
        shotTimer?.invalidate()
        let t = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                let inside = self.isMouseInside(margin: 4)
                let isPressed = NSEvent.pressedMouseButtons != 0
                if inside || !isPressed { self.panel.ignoresMouseEvents = !inside }
                // Durante il trascinamento la miniatura non deve sparire.
                if inside || (isPressed && !self.panel.ignoresMouseEvents) {
                    self.shotEnd = max(self.shotEnd, Date().addingTimeInterval(2))
                }
                if Date() > self.shotEnd { self.hideShot() }
            }
        }
        RunLoop.main.add(t, forMode: .common)
        shotTimer = t
    }

    private func hideShot() {
        shotTimer?.invalidate()
        shotTimer = nil
        guard state.shot != nil else { return }
        withAnimation(state.settings.animation) { state.shot = nil }
        panel.ignoresMouseEvents = true
        waitsForExit = true   // il mouse è ancora lì: non deve aprirsi il pannello
        showWaitingSoon()
    }

    private func showControls() {
        guard !state.showControls else { return }
        withAnimation(state.settings.animation) { state.showControls = true }
        panel.ignoresMouseEvents = false
        let t = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, !self.isMouseOnMusicSide else { return }
                self.hideControls()
                // Se il mouse è passato al centro, il notch si apre come al solito.
                self.mouse(.mouseMoved)
            }
        }
        RunLoop.main.add(t, forMode: .common)
        controlsTimer = t
    }

    private func hideControls() {
        controlsTimer?.invalidate()
        controlsTimer = nil
        guard state.showControls else { return }
        withAnimation(state.settings.animation) { state.showControls = false }
        if !state.isOpen {
            panel.ignoresMouseEvents = true
        }
    }

    /// Restituisce la tastiera all'app che stavi usando.
    private func releaseKeyboard() {
        guard panel.isKeyWindow else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, !self.state.isOpen, self.panel.isKeyWindow else { return }
                self.panel.orderOut(nil)
                self.panel.orderFrontRegardless()
                self.keepOnDesktops()
            }
        }
    }

    private func isMouseInside(margin: CGFloat) -> Bool {
        let size = state.hoverSize
        let center = top.x + (state.isOpen ? 0 : state.closedOffset)
        let rect = NSRect(x: center - size.width / 2 - margin,
                          y: top.y - state.topGap - size.height - margin,
                          width: size.width + margin * 2,
                          height: state.topGap + size.height + margin + 10)
        if state.isOpen, state.showBattery {
            // Il riquadro della batteria può uscire sotto il pannello.
            let box = NSRect(x: top.x + size.width / 2 - state.headerInset - AppState.batteryInset - BatteryView.size.width,
                             y: top.y - state.topGap - state.headerHeight - BatteryView.size.height,
                             width: BatteryView.size.width, height: BatteryView.size.height)
            if box.insetBy(dx: -margin, dy: -margin).contains(NSEvent.mouseLocation) { return true }
        }
        return rect.contains(NSEvent.mouseLocation)
    }

    private func open(_ page: Page) {
        guard !state.isOpen, !state.isOff else { return }
        state.show(page)
        state.notes.cleanUp(days: state.settings.config.deleteDoneDays)
        if state.settings.config.haptics {
            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        }
        state.endSneak()
        hideShot()
        hideControls()
        panel.allowsKey = true
        withAnimation(state.settings.animation) { state.isOpen = true }
        state.devices.start()
        panel.ignoresMouseEvents = false

        let t = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.closeIfNeeded() }
        }
        RunLoop.main.add(t, forMode: .common)
        closeTimer = t

        state.calendar.showToday()
        // Dopo l'animazione, perché AppleScript può impiegare qualche istante.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { [weak self] in
            MainActor.assumeIsolated { self?.state.music.refresh() }
        }
    }

    private func closeIfNeeded() {
        let mouse = NSEvent.mouseLocation
        let over = isMouseInside(margin: 0) && mouse.y > top.y - state.topGap - state.headerHeight - 10
        if over != state.isOverHeader { state.isOverHeader = over }
        guard state.isOpen else { return }

        // Fuori dal pannello i clic devono arrivare alle altre app.
        let inside = isMouseInside(margin: 10)
        if inside || NSEvent.pressedMouseButtons == 0, panel.ignoresMouseEvents == inside {
            panel.ignoresMouseEvents = !inside
        }

        // Musica e codice QR restano aperti mentre lavori: non deve tenere la tastiera.
        let isPinned = state.isPinned
        panel.allowsKey = !isPinned
        if isPinned {
            if panel.isKeyWindow {
                panel.orderOut(nil)
                panel.orderFrontRegardless()
                keepOnDesktops()
            }
            return
        }

        guard Date() > holdUntil, NSEvent.pressedMouseButtons == 0, !inside else { return }
        // Mentre scrivi resta aperto; si chiude quando fai clic altrove.
        if state.isEditing, panel.isKeyWindow { return }
        if state.isHeld { return }
        close()
    }

    private func close() {
        guard state.isOpen else { return }
        state.isHeld = false
        state.devices.stop()
        closeTimer?.invalidate()
        closeTimer = nil
        panel.ignoresMouseEvents = true
        withAnimation(state.settings.animation) {
            state.isOpen = false
            state.showBattery = false
        }

        panel.allowsKey = false
        releaseKeyboard()
        showWaitingSoon()
        if isSummoned { dismissSoon() }
    }

    /// Lascia finire l'animazione di chiusura.
    private func showWaitingSoon() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
            MainActor.assumeIsolated {
                self?.state.showWaiting()
            }
        }
    }

    /// A fine sessione il notch si apre da solo. Se non può, o disturberebbe, resta una riga di avviso.
    private func announceTimer() {
        guard !state.isOff else { return }   // restano suono e notifica
        let isBusy = state.isConcealed || (isSummoned && !state.isOpen) || (state.isOpen && (state.isPinned || state.isHeld))
        if isBusy || !state.settings.enabledWidgets.contains(.timer) {
            state.announce("timer", tr("Tempo scaduto. Ora: \(state.timer.title)", "Time's up. Now: \(state.timer.title)"),
                           seconds: 6, isImportant: true, waits: true)
            return
        }
        holdUntil = Date().addingTimeInterval(4)
        if state.isOpen { state.show(.home) } else { open(.home) }
    }
}
