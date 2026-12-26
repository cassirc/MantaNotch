import SwiftUI

/// Guida al primo avvio: come si apre, cosa c'è, quali permessi servono.
struct WelcomeView: View {
    let state: AppState
    let finish: () -> Void
    @StateObject private var step = Local(0)
    private static let steps = 4

    var body: some View {
        VStack(spacing: 0) {
            Group {
                switch step.value {
                case 0: intro
                case 1: pages
                case 2: closed
                default: WelcomePermissions(state: state, calendar: state.calendar, music: state.music)
                }
            }
            .transition(.opacity)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            footer
        }
        .padding(24)
        .frame(width: 620, height: 560)
        .tint(.blue)
    }

    // MARK: Pagine

    private var intro: some View {
        VStack(alignment: .leading, spacing: 18) {
            NotchPreview(page: .pages, state: state, settings: state.settings, plays: true).frame(height: 190)
            header(tr("Ecco MantaNotch", "Meet MantaNotch"),
                   tr("Lo spazio in alto al centro dello schermo ora serve a qualcosa.", "The space at the top center of your screen is now useful."))
            VStack(alignment: .leading, spacing: 12) {
                row("cursorarrow.motionlines", .indigo, tr("Passa con il mouse in alto al centro per aprirlo.", "Move the mouse to the top center to open it."))
                row("hand.draw.fill", .purple, tr("Cambia pagina con le icone o scorrendo con due dita.", "Switch page with the icons or a two-finger swipe."))
                row("tray.and.arrow.down.fill", .teal, tr("Trascinaci sopra un file per tenerlo a portata di mano.", "Drag a file onto it to keep it handy."))
                row("play.rectangle.fill", .pink, state.hasRealNotch
                    ? tr("A schermo intero si nasconde: si apre con un clic sul notch.", "In full screen it hides: click the notch to open it.")
                    : tr("A schermo intero si nasconde: si apre con un doppio clic in alto al centro.", "In full screen it hides: double-click the top center to open it."))
            }
        }
    }

    private var pages: some View {
        VStack(alignment: .leading, spacing: 22) {
            header(tr("Quattro pagine", "Four pages"), tr("Le puoi riordinare dalle impostazioni.", "You can reorder them in the settings."))
            VStack(alignment: .leading, spacing: 18) {
                row(Page.home.icon, .indigo, tr("Eventi, timer, attività e musica. Con mouse, tastiera o cuffie Bluetooth compare anche la loro batteria.", "Events, timer, tasks and music. With a Bluetooth mouse, keyboard or headphones, their battery shows too."), title: Page.home.title)
                row(Page.files.icon, .teal, tr("Un ripiano per i file, da inviare con AirDrop o con un codice QR.", "A shelf for files, to send with AirDrop or a QR code."), title: Page.files.title)
                row(Page.clipboard.icon, .brown, tr("I testi che hai copiato. Restano solo su questo Mac, in un file non cifrato.", "Text you've copied. It stays on this Mac only, in an unencrypted file."), title: Page.clipboard.title)
                row(Page.music.icon, .pink, tr("Copertina, comandi e testo di Spotify o Musica. I testi arrivano da lrclib.net, che riceve titolo, artista e durata.", "Artwork, controls and lyrics for Spotify or Music. Lyrics come from lrclib.net, which receives the title, artist and duration."), title: Page.music.title)
            }
            note(tr("Codice QR: chi riceve apre il link dal browser, sulla stessa Wi-Fi. Se su iPhone Safari blocca la pagina, spegni \"Avviso connessione non sicura\" in Impostazioni, App, Safari.",
                    "QR code: the receiver opens the link in a browser on the same Wi-Fi. If Safari on iPhone blocks the page, turn off \"Not Secure Connection Warning\" in Settings, Apps, Safari."))
        }
    }

    private var closed: some View {
        VStack(alignment: .leading, spacing: 22) {
            header(tr("Utile anche da chiuso", "Useful even when closed"), tr("Avvisi e luci si provano e si spengono in Avvisi ed effetti.", "Try alerts and lights, or turn them off, in Alerts and effects."))
            VStack(alignment: .leading, spacing: 18) {
                row("music.note", .pink, tr("Copertina e barre della canzone, con i comandi rapidi passando il mouse a destra.", "The song's artwork and bars, with quick controls when you hover the right side."), title: tr("Musica", "Music"))
                if state.battery.hasBattery {
                    row("bolt.fill", .green, tr("Una luce quando colleghi il cavo, un avviso quando è quasi scarica e uno quando raggiunge il limite di carica del Mac.", "A light when you plug in, an alert when it's low and one when it reaches your Mac's charge limit."), title: tr("Batteria", "Battery"))
                }
                row("bell.fill", .orange, tr("Eventi in arrivo, fine del timer, cuffie collegate e screenshot.", "Upcoming events, timer end, connected headphones and screenshots."), title: tr("Avvisi", "Alerts"))
            }
            note(tr("Due extra sono spenti: la frase cantata sotto il notch e le barre che seguono il suono vero. Si accendono in Impostazioni, Musica.",
                    "Two extras are off: the line being sung below the notch, and bars that follow the real sound. Turn them on in Settings, Music."))
        }
    }

    private var footer: some View {
        HStack {
            Button(tr("Indietro", "Back")) { go(-1) }.opacity(step.value == 0 ? 0 : 1).disabled(step.value == 0)
            Spacer()
            HStack(spacing: 7) {
                ForEach(0..<Self.steps, id: \.self) { i in
                    Circle().fill(Color.primary.opacity(i == step.value ? 0.8 : 0.2)).frame(width: 7, height: 7)
                }
            }
            .accessibilityHidden(true)
            Spacer()
            Button(step.value == Self.steps - 1 ? tr("Inizia", "Get started") : tr("Avanti", "Next")) {
                if step.value == Self.steps - 1 { finish() } else { go(1) }
            }
            .keyboardShortcut(.defaultAction)
        }
        .controlSize(.large)
    }

    private func go(_ change: Int) {
        withAnimation(.easeInOut(duration: 0.25)) { step.value = min(max(step.value + change, 0), Self.steps - 1) }
    }

    private func header(_ title: String, _ text: String) -> some View { WelcomeHeader(title: title, text: text) }

    private func row(_ icon: String, _ color: Color, _ text: String, title: String? = nil) -> some View {
        HStack(alignment: .center, spacing: 12) {
            SettingsIcon(icon: icon, color: color)
            VStack(alignment: .leading, spacing: 2) {
                if let title { Text(title).font(.headline) }
                Text(text).foregroundStyle(title == nil ? .primary : .secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}

private struct WelcomeHeader: View {
    let title: String
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: 24, weight: .bold))
            Text(text).foregroundStyle(.secondary)
        }
    }
}

/// I permessi, uno per uno: nessuno è obbligatorio.
private struct WelcomePermissions: View {
    @ObservedObject var state: AppState
    @ObservedObject var calendar: CalendarModel
    @ObservedObject var music: MusicModel

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            WelcomeHeader(title: tr("Decidi tu cosa può vedere", "You decide what it can see"),
                          text: tr("Nessuno è obbligatorio: senza un permesso manca solo quella funzione.", "None is required: without one, only that feature is missing."))
            VStack(alignment: .leading, spacing: 20) {
                row("calendar", .red, tr("Calendario", "Calendar"),
                    tr("Per mostrare gli eventi e avvisarti prima che inizino.", "To show events and alert you before they start."),
                    isDone: calendar.access == .granted) { calendar.access == .denied ? calendar.openPrivacySettings() : calendar.connect() }
                row("music.note", .pink, tr("Musica", "Music"),
                    tr("Per leggere e comandare il brano. Apri prima Spotify o Musica.", "To read and control the song. Open Spotify or Music first."),
                    isDone: music.canScript) { state.allowMusic() }
                row("camera.viewfinder", .indigo, tr("Screenshot", "Screenshots"),
                    tr("Per accedere alla cartella dove finiscono e mostrarteli appena fatti.", "To access the folder they're saved in and show them right away."),
                    isDone: state.allowsScreenshots) { state.allowScreenshots() }
            }
            Text(tr("Se salti questo passaggio, macOS te li chiederà quando servono. Puoi cambiarli in Impostazioni di Sistema, Privacy e sicurezza.",
                    "If you skip this step, macOS will ask when they're needed. You can change them in System Settings, Privacy & Security."))
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func row(_ icon: String, _ color: Color, _ title: String, _ text: String,
                     isDone: Bool, action: @escaping () -> Void) -> some View {
        HStack(spacing: 12) {
            SettingsIcon(icon: icon, color: color)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(text).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 12)
            if isDone {
                Label(tr("Fatto", "Done"), systemImage: "checkmark.circle.fill").foregroundStyle(.green)
            } else {
                Button(tr("Consenti", "Allow"), action: action)
            }
        }
    }
}
