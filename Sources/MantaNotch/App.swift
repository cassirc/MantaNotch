import SwiftUI
import AppKit

@main
struct MantaNotchApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        MenuBarExtra("MantaNotch", systemImage: "rectangle.topthird.inset.filled") {
            Button(tr("Impostazioni…", "Settings…")) { delegate.showSettings() }
            PowerItem(state: delegate.state)
            UpdateItem(updates: delegate.state.updates)
            Divider()
            Button(tr("Esci da MantaNotch", "Quit MantaNotch")) { NSApplication.shared.terminate(nil) }
        }
    }
}

/// Voce del menu che disattiva e riattiva il notch.
private struct PowerItem: View {
    @ObservedObject var state: AppState

    var body: some View {
        Button(state.isOff ? tr("Riattiva il notch", "Turn the notch on") : tr("Disattiva il notch", "Turn the notch off")) {
            if state.isOff { state.turnOn() } else { state.turnOff() }
        }
    }
}

/// Voce del menu per gli aggiornamenti.
private struct UpdateItem: View {
    @ObservedObject var updates: UpdatesModel

    var body: some View {
        if updates.isReady {
            Button(updates.available.map { tr("Aggiorna a \($0)…", "Update to \($0)…") } ?? tr("Cerca aggiornamenti…", "Check for updates…")) { updates.check() }
                .disabled(!updates.canCheck)
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    let state = AppState()
    private var controller: NotchController?
    private var settingsWindow: NSWindow?
    private var welcomeWindow: NSWindow?
    private var keyMonitor: Any?
    private var quitSignal: DispatchSourceSignal?

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard isOnlyCopy() else {
            NSApplication.shared.terminate(nil)
            return
        }
        state.openSettings = { [weak self] in self?.showSettings() }
        state.openWelcome = { [weak self] in self?.showWelcome() }
        controller = NotchController(state: state)
        state.updates.start()

        // build.sh chiude l'app con un segnale: così esce con calma e salva il timer.
        signal(SIGTERM, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        source.setEventHandler { MainActor.assumeIsolated { NSApplication.shared.terminate(nil) } }
        source.resume()
        quitSignal = source

        // L'app non ha un menu Finestra: qui funziona Comando-W.
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard event.modifierFlags.intersection([.command, .shift, .option, .control]) == .command,
                  event.charactersIgnoringModifiers?.lowercased() == "w" else { return event }
            let isUsed = MainActor.assumeIsolated { () -> Bool in
                guard let self, let window = event.window,
                      window === self.settingsWindow || window === self.welcomeWindow else { return false }
                window.performClose(nil)
                return true
            }
            return isUsed ? nil : event
        }
        if !state.isWelcomed { showWelcome() }
    }

    func applicationWillTerminate(_ notification: Notification) {
        // Una seconda copia che si chiude subito non deve toccare i dati della prima.
        guard controller != nil else { return }
        state.timer.prepareToQuit()
        Storage.flush()
    }

    /// Un clic sull'app già aperta mostra le impostazioni.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showSettings()
        return false
    }

    /// Due copie si sovrapporrebbero sul notch: resta solo l'ultima aperta.
    private func isOnlyCopy() -> Bool {
        let me = NSRunningApplication.current
        guard let id = Bundle.main.bundleIdentifier else { return true }
        let others = NSRunningApplication.runningApplications(withBundleIdentifier: id)
            .filter { $0.processIdentifier != me.processIdentifier && !$0.isTerminated }
        let start = me.launchDate ?? Date()
        // Aperte quasi insieme: decide l'ora di avvio, così non si chiudono a vicenda.
        if others.contains(where: { ($0.launchDate ?? .distantPast) > start }) { return false }
        for other in others {
            other.terminate()
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                if !other.isTerminated { other.forceTerminate() }
            }
        }
        return true
    }

    func showWelcome() {
        if welcomeWindow == nil {
            let view = WelcomeView(state: state) { [weak self] in self?.welcomeWindow?.close() }
            let window = NSWindow(contentViewController: NSHostingController(rootView: view))
            window.title = "MantaNotch"
            window.styleMask = [.titled, .closable]
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.center()
            welcomeWindow = window
        }
        NSApplication.shared.activate(ignoringOtherApps: true)
        welcomeWindow?.makeKeyAndOrderFront(nil)
    }

    /// Chiudere la guida, anche a metà, vale come averla vista.
    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, window === welcomeWindow else { return }
        welcomeWindow = nil
        state.finishWelcome()
    }

    func showSettings() {
        if settingsWindow == nil {
            let window = NSWindow(contentViewController: NSHostingController(rootView: SettingsView(state: state, settings: state.settings)))
            window.title = "MantaNotch"
            window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
            window.isReleasedWhenClosed = false
            // Senza sfondo e riga propri, la barra del titolo segue il bordo tra le due colonne.
            window.titlebarAppearsTransparent = true
            window.titlebarSeparatorStyle = .none
            window.acceptsMouseMovedEvents = true
            window.setContentSize(NSSize(width: 840, height: 720))
            window.center()
            settingsWindow = window
        }
        NSApplication.shared.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
    }
}
