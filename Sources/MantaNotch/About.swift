import SwiftUI
import AppKit
import CoreServices
import UserNotifications

/// I permessi che nessun'altra parte dell'app conosce già. Si leggono senza far comparire richieste.
@MainActor
final class PermissionsModel: ObservableObject {
    enum Status { case granted, denied, notAsked, unused, unknown }

    @Published private(set) var music = Status.unknown
    @Published private(set) var screenshots = Status.unknown
    @Published private(set) var notifications = Status.unknown

    func refresh(readsScreenshots: Bool) async {
        music = await Task.detached(priority: .userInitiated) { PermissionsModel.automation() }.value
        // Leggere la cartella farebbe comparire la richiesta: solo se è già stata fatta.
        if readsScreenshots {
            screenshots = await Task.detached(priority: .userInitiated) { PermissionsModel.canReadScreenshots() }.value
        } else {
            screenshots = .unused
        }
        let reply = await UNUserNotificationCenter.current().notificationSettings()
        switch reply.authorizationStatus {
        case .denied: notifications = .denied
        case .notDetermined: notifications = .notAsked
        default: notifications = .granted
        }
    }

    /// macOS risponde solo per i player aperti: basta che uno sia consentito.
    nonisolated private static func automation() -> Status {
        var result = Status.unknown
        for player in Player.allCases {
            let target = NSAppleEventDescriptor(bundleIdentifier: player.rawValue)
            switch AEDeterminePermissionToAutomateTarget(target.aeDesc, typeWildCard, typeWildCard, false) {
            case noErr: return .granted
            case -1743: result = .denied
            case -1744: if result == .unknown { result = .notAsked }
            default: break   // player chiuso
            }
        }
        return result
    }

    nonisolated private static func canReadScreenshots() -> Status {
        (try? FileManager.default.contentsOfDirectory(atPath: ScreenshotWatcher.folder)) == nil ? .denied : .granted
    }
}

/// Ultima pagina delle impostazioni: che versione è, come si usa, cosa può vedere.
struct AboutSettings: View {
    @ObservedObject var settings: Settings
    @ObservedObject var state: AppState
    @ObservedObject var calendar: CalendarModel
    @ObservedObject var music: MusicModel
    @ObservedObject var updates: UpdatesModel
    @StateObject private var permissions = PermissionsModel()
    /// Argomento aperto, uno alla volta.
    @StateObject private var topic = Local<String?>(nil)

    var body: some View {
        about
        guide
        access
        facts
        thanks
    }

    private var about: some View {
        Section {
            if updates.isReady {
                Toggle(tr("Cerca aggiornamenti da sola", "Check for updates automatically"), isOn: $updates.isAutomatic)
                HStack {
                    if let version = updates.available {
                        Text(tr("È disponibile la versione \(version)", "Version \(version) is available"))
                    } else {
                        Text(tr("Cerca una versione nuova adesso", "Look for a new version now")).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 12)
                    Button(updates.available == nil ? tr("Cerca…", "Check…") : tr("Aggiorna…", "Update…")) { updates.check() }
                        .disabled(!updates.canCheck)
                }
            } else {
                LabeledContent(tr("Aggiornamenti automatici", "Automatic updates"), value: tr("Non attivi in questa copia", "Not active in this copy"))
            }
        } header: {
            logo
        }
    }

    private var guide: some View {
        Section {
            ForEach(topics) { item in row(item) }
        } header: {
            Text(tr("Come si usa", "How to use it"))
        } footer: {
            HStack {
                Text(tr("Fai clic su un argomento per leggerlo.", "Click a topic to read it."))
                Spacer()
                Button(tr("Rivedi la guida iniziale", "Show the welcome guide again")) { state.openWelcome() }
                    .controlSize(.small)
            }
        }
    }

    private var access: some View {
        Section {
            permission("calendar", .red, tr("Calendario", "Calendar"), tr("Eventi e avvisi prima che inizino", "Events, and alerts before they start"),
                       status(calendar.access), pane: "Privacy_Calendars") { calendar.connect() }
            permission("checklist", .orange, tr("Promemoria", "Reminders"), tr("I promemoria del giorno sotto gli eventi", "The day's reminders below events"),
                       reminders, pane: "Privacy_Reminders") { calendar.connectReminders() }
            permission("music.note", .pink, tr("Automazione", "Automation"), tr("Leggere e comandare il brano di Spotify o Musica", "Reading and controlling the song in Spotify or Music"),
                       automation, pane: "Privacy_Automation") { state.allowMusic() }
            permission("waveform", .purple, tr("Registrazione audio", "Audio recording"), tr("Barre che seguono la musica: il suono è solo misurato", "Bars that follow the music: sound is only measured"),
                       recording, pane: "Privacy_ScreenCapture")
            permission("camera.viewfinder", .indigo, tr("Cartella degli screenshot", "Screenshots folder"), tr("Mostrarli nel notch appena fatti", "Showing them in the notch right away"),
                       permissions.screenshots, pane: "Privacy_FilesAndFolders")
            permission("bell.badge.fill", Color(red: 0.93, green: 0.66, blue: 0.1), tr("Notifiche", "Notifications"), tr("Fine di una sessione del timer", "End of a timer session"),
                       notifications, pane: nil) { Notifier.requestAccess() }
            permission("network", .teal, tr("Rete locale", "Local network"), tr("Inviare file con LocalSend o codice QR", "Sending files with LocalSend or a QR code"),
                       .unknown, pane: "Privacy_LocalNetwork")
        } header: {
            Text(tr("Permessi", "Permissions"))
        } footer: {
            Text(tr("Nessuno è obbligatorio: senza un permesso manca solo quella funzione. macOS non dice all'app se rete locale e registrazione audio sono consentite, quindi quelle si controllano nelle sue impostazioni.",
                    "None is required: without one, only that feature is missing. macOS doesn't tell the app whether local network and audio recording are allowed, so check those in its settings."))
        }
    }

    private var facts: some View {
        Section {
            LabeledContent(tr("Licenza", "License"), value: tr("MIT, gratuita e a codice aperto", "MIT, free and open source"))
            LabeledContent(tr("Codice e segnalazioni", "Code and bug reports")) {
                if let url = URL(string: "https://github.com/cassirc/MantaNotch") { Link("GitHub", destination: url) }
            }
            LabeledContent(tr("I tuoi dati", "Your data"), value: tr("Restano su questo Mac", "Stay on this Mac"))
        } footer: {
            Text(tr("Per trovare i testi, lrclib.net riceve titolo, artista e durata. Con LocalSend e codice QR i file vanno solo a chi scegli, sulla tua rete. Per gli aggiornamenti l'app legge una pagina su GitHub, senza inviare dati su di te.",
                    "To find lyrics, lrclib.net receives the title, artist and duration. With LocalSend and QR codes, files only go to the person you choose, on your network. For updates the app reads a page on GitHub, without sending data about you."))
        }
    }

    private var thanks: some View {
        Section {
            thank("LRCLIB", tr("I testi delle canzoni, gratis e aperti a tutti", "Song lyrics, free and open to everyone"), "https://lrclib.net")
            thank("LocalSend", tr("Il sistema aperto per inviare file tra dispositivi vicini", "The open way to send files between nearby devices"), "https://localsend.org")
            thank("Sparkle", tr("Gli aggiornamenti automatici", "Automatic updates"), "https://sparkle-project.org")
        } header: {
            Text(tr("Ringraziamenti", "Thanks"))
        } footer: {
            Text(tr("E grazie agli amici che provano MantaNotch.", "And thanks to the friends who test MantaNotch."))
        }
    }

    private func thank(_ name: String, _ reason: String, _ link: String) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text(name)
                Text(reason).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 12)
            if let url = URL(string: link) { Link(tr("Sito", "Website"), destination: url) }
        }
    }

    private func refresh() async {
        await permissions.refresh(readsScreenshots: settings.config.screenshots && state.allowsScreenshots)
    }

    // MARK: Logo

    private var logo: some View {
        VStack(spacing: 4) {
            Image(nsImage: NSApplication.shared.applicationIconImage)
                .resizable()
                .frame(width: 112, height: 112)
                .accessibilityHidden(true)
            Text("MantaNotch").font(.system(size: 26, weight: .bold)).foregroundStyle(Color.primary)
            Text(version).font(.system(size: 13)).foregroundStyle(Color.secondary).textSelection(.enabled)
            Text(tr("Per macOS 14 o successivo", "For macOS 14 or later")).font(.system(size: 11)).foregroundStyle(Color.secondary)
            Text(verbatim: "MantaNotch © 2026 Cassi.").font(.system(size: 11)).foregroundStyle(Color.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 12)
        .task { await refresh() }
        // Tornando da Impostazioni di Sistema i permessi possono essere cambiati.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            calendar.refresh()
            Task { await refresh() }
        }
    }

    private var version: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return tr("Versione \(short) (\(build))", "Version \(short) (\(build))")
    }

    // MARK: Guida

    private struct Topic: Identifiable {
        let icon: String
        let color: Color
        let title: String
        let lines: [String]
        var id: String { icon }
    }

    private var topics: [Topic] {
        [
            Topic(icon: "cursorarrow.motionlines", color: .blue, title: tr("Aprire e cambiare pagina", "Opening and switching pages"), lines: [
                settings.config.openOnHover
                    ? tr("Porta il mouse in alto al centro: il notch si apre, e si chiude quando esci.", "Move the mouse to the top center: the notch opens, and closes when you leave.")
                    : tr("Fai clic in alto al centro: il notch si apre, e si chiude quando esci.", "Click at the top center: the notch opens, and closes when you leave."),
                tr("La puntina in alto lo tiene aperto mentre cambi app o scrivania. Un clic in un punto vuoto lo chiude.", "The pin at the top keeps it open while you switch app or desktop. Click an empty spot to close it."),
                state.hasRealNotch
                    ? tr("Il tasto di accensione disattiva tutto: niente aperture né avvisi. Un clic sul notch la riattiva.", "The power button turns everything off: no opening, no alerts. Click the notch to turn it back on.")
                    : tr("Il tasto di accensione disattiva tutto: niente aperture né avvisi. Si riattiva dall'icona nella barra dei menu.", "The power button turns everything off: no opening, no alerts. Turn it back on from the menu bar icon."),
                tr("Cambia pagina con le icone, oppure scorrendo con due dita.", "Switch page with the icons, or with a two-finger swipe."),
                state.hasRealNotch
                    ? tr("A schermo intero si nasconde: fai clic sul notch per riaprirlo.", "In full screen it hides: click the notch to open it.")
                    : tr("A schermo intero si nasconde: fai doppio clic in alto al centro per riaprirlo.", "In full screen it hides: double-click the top center to open it.")
            ]),
            Topic(icon: "house.fill", color: .gray, title: tr("Pagina principale", "Home page"), lines: [
                tr("Eventi, timer, attività e musica. Ordine e sezioni si scelgono in \"Ordine e sezioni\".", "Events, timer, tasks and music. Choose the order and sections in \"Layout\"."),
                tr("Sempre lì scegli cosa tenere nella barra in alto: puntina, batteria, impostazioni e disattiva.", "There you also choose what stays in the top bar: pin, battery, settings and turn off."),
                tr("Con mouse, tastiera o cuffie Bluetooth compare anche la loro batteria.", "With a Bluetooth mouse, keyboard or headphones, their battery shows too."),
                tr("Fai clic sulla percentuale in alto per i dettagli della batteria del Mac.", "Click the percentage at the top for details on the Mac's battery.")
            ]),
            Topic(icon: "calendar", color: .red, title: tr("Calendario", "Calendar"), lines: [
                tr("Premi \"Collega\" la prima volta, per vedere gli eventi dell'app Calendario.", "Press \"Connect\" the first time, to see events from the Calendar app."),
                tr("Scorri i giorni con due dita o fai clic su uno. La freccia in alto riporta a oggi.", "Swipe through the days with two fingers, or click one. The arrow at the top goes back to today."),
                tr("In Calendario scegli quali calendari vedere, quanto prima avvisarti e se mostrare i promemoria.", "Under Calendar choose which calendars to see, how early to be alerted, and whether to show reminders.")
            ]),
            Topic(icon: "checklist", color: .green, title: tr("Attività", "Tasks"), lines: [
                tr("Scrivi in \"Nuova attività\" e premi Invio. Un clic sull'attività la segna come fatta.", "Type in \"New task\" and press Return. Click a task to mark it as done."),
                tr("Il cerchio vuoto in basso apre i colori: quello scelto vale per le prossime.", "The empty circle at the bottom opens the colors: your choice applies to the next ones."),
                tr("Con il tasto destro cambi colore o elimini. In Attività puoi esportarle e importarle.", "Right-click to change the color or delete. Under Tasks you can export and import them.")
            ]),
            Topic(icon: "timer", color: .orange, title: "Timer", lines: [
                tr("Con − e + cambi la durata; tenendo premuto continua.", "Change the length with − and +; hold to keep going."),
                tr("A timer fermo, scorri deciso con due dita sul tempo per passare da concentrazione a pausa.", "With the timer stopped, swipe firmly with two fingers on the time to move between focus and break."),
                tr("L'icona con le barre mostra quanto ti sei concentrato questa settimana.", "The bar icon shows how long you focused this week.")
            ]),
            Topic(icon: "tray.full.fill", color: .teal, title: tr("File e AirDrop", "Files and AirDrop"), lines: [
                tr("Trascina un file sul notch per tenerlo sul ripiano. L'originale resta al suo posto.", "Drag a file onto the notch to keep it on the shelf. The original stays where it is."),
                tr("Trascinalo su AirDrop o su Codice QR per inviarlo; un clic invia tutto il ripiano.", "Drag it onto AirDrop or QR code to send it; a click sends the whole shelf."),
                tr("Per togliere un file dal ripiano passaci sopra e premi la x.", "To take a file off the shelf, hover it and press the x."),
                tr("Il tasto piccolo in basso invia ai dispositivi vicini che hanno LocalSend aperto.", "The small button at the bottom sends to nearby devices with LocalSend open."),
                tr("Con il codice QR chi riceve deve essere sulla stessa Wi-Fi.", "With a QR code, the receiver must be on the same Wi-Fi.")
            ]),
            Topic(icon: "doc.on.clipboard.fill", color: .brown, title: tr("Appunti", "Clipboard"), lines: [
                tr("Fai clic su un testo per copiarlo di nuovo; con il tasto destro lo fissi o lo elimini.", "Click some text to copy it again; right-click to pin or delete it."),
                tr("In Appunti scegli le app da ignorare. La cronologia non è cifrata.", "Choose which apps to ignore under Clipboard. The history is not encrypted.")
            ]),
            Topic(icon: "music.note", color: .pink, title: tr("Musica", "Music"), lines: [
                tr("A notch chiuso, passa il mouse a destra per pausa, precedente e successivo.", "With the notch closed, hover the right side for pause, previous and next."),
                tr("La pagina Musica resta aperta finché non fai clic su un punto vuoto.", "The Music page stays open until you click an empty spot."),
                tr("Testo sbagliato o fuori tempo: fai clic destro sul testo per cambiarlo o spostarlo.", "Wrong or out-of-sync lyrics: right-click them to change or shift them."),
                tr("Se i comandi degli AirPods non rispondono, chiudi le altre app che ascoltano l'audio. Se non basta, riavvia il Mac.", "If the AirPods controls don't respond, quit other apps that listen to audio. If that's not enough, restart the Mac.")
            ]),
            Topic(icon: "bolt.fill", color: Color(red: 0.93, green: 0.66, blue: 0.1), title: tr("Avvisi e luci", "Alerts and lights"), lines: [
                tr("Corrente, batteria scarica o carica, cuffie, eventi e fine del timer si vedono sotto il notch.", "Power, low or full battery, headphones, events and timer end show below the notch."),
                tr("Si provano e si spengono uno per uno in \"Avvisi ed effetti\".", "Try them, or turn them off one by one, in \"Alerts and effects\"."),
                tr("Un nuovo screenshot resta qualche secondo: trascinalo, copialo o invialo.", "A new screenshot stays for a few seconds: drag, copy or send it.")
            ])
        ]
    }

    private func row(_ item: Topic) -> some View {
        let isOpen = topic.value == item.id
        return VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(.easeInOut(duration: 0.2)) { topic.value = isOpen ? nil : item.id }
            } label: {
                HStack(spacing: 10) {
                    SettingsIcon(icon: item.icon, color: item.color)
                    Text(item.title)
                    Spacer(minLength: 8)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(isOpen ? 90 : 0))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if isOpen {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(item.lines, id: \.self) { line in
                        Text(line).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.leading, 32)   // sotto il titolo, non sotto l'icona
                .padding(.top, 8)
                .padding(.bottom, 4)
                .transition(.opacity)
            }
        }
    }

    // MARK: Permessi

    private func status(_ access: CalendarModel.Access) -> PermissionsModel.Status {
        switch access {
        case .granted: return .granted
        case .denied: return .denied
        case .notAsked: return .notAsked
        }
    }

    private var reminders: PermissionsModel.Status {
        settings.config.showReminders ? status(calendar.remindersAccess) : .unused
    }

    private var automation: PermissionsModel.Status {
        music.canScript && permissions.music != .denied ? .granted : permissions.music
    }

    private var recording: PermissionsModel.Status {
        guard settings.config.liveBars else { return .unused }
        return state.sound.levels.isHearing ? .granted : .unknown
    }

    private var notifications: PermissionsModel.Status {
        settings.config.notifications ? permissions.notifications : .unused
    }

    /// `pane` è la pagina di Privacy e sicurezza; nil per le notifiche, che ne hanno una loro.
    private func permission(_ icon: String, _ color: Color, _ title: String, _ use: String,
                            _ status: PermissionsModel.Status, pane: String?, ask: (() -> Void)? = nil) -> some View {
        HStack(spacing: 10) {
            SettingsIcon(icon: icon, color: color)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                Text(use).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 12)
            switch status {
            case .granted:
                Label(tr("Consentito", "Allowed"), systemImage: "checkmark.circle.fill").foregroundStyle(.green)
            case .denied:
                Label(tr("Negato", "Denied"), systemImage: "xmark.circle.fill").foregroundStyle(.red)
            case .unused:
                Text(tr("Funzione spenta", "Feature off")).foregroundStyle(.secondary)
            case .notAsked, .unknown:
                EmptyView()
            }
            if status == .notAsked, let ask {
                Button(tr("Consenti", "Allow"), action: ask)
            } else if status != .unused {
                Button(tr("Gestisci…", "Manage…")) { open(pane) }
            }
        }
    }

    private func open(_ pane: String?) {
        let page = pane.map { "com.apple.preference.security?\($0)" } ?? "com.apple.Notifications-Settings.extension"
        if let url = URL(string: "x-apple.systempreferences:\(page)") { NSWorkspace.shared.open(url) }
    }
}
