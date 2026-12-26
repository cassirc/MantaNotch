import SwiftUI
import AppKit

/// Pagina principale: le sezioni entrano una dopo l'altra all'apertura.
struct HomeView: View {
    let state: AppState
    @ObservedObject var settings: Settings
    /// Le sezioni da mostrare adesso: i dispositivi ci sono solo se collegati.
    let widgets: [HomeWidget]
    @ObservedObject var devices: DevicesModel
    @StateObject private var shown = Local(false)

    var body: some View {
        HStack(alignment: .top, spacing: px(CGFloat(settings.config.contentPadding))) {
            ForEach(Array(widgets.enumerated()), id: \.element) { index, widget in
                if index > 0, settings.config.showSeparators {
                    SectionLine()
                }
                content(widget)
                    .frame(minWidth: widget == .music ? px(235) : 0, maxWidth: maxWidth(widget),
                           maxHeight: .infinity, alignment: .top)
                    .opacity(shown.value ? 1 : 0)
                    .blur(radius: shown.value ? 0 : 6)
                    .offset(y: shown.value ? 0 : -14)
                    .animation(settings.animation.delay(0.06 + Double(index) * 0.05), value: shown.value)
                    .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay {
            if widgets.isEmpty {
                Text(tr("Nessuna sezione da mostrare: sceglile in Impostazioni, Ordine e sezioni", "No sections to show: choose them in Settings, Layout"))
                    .font(.system(size: px(12)))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.top, 8)
        .padding(.bottom, 4)
        .onAppear { shown.value = true }
    }

    private func maxWidth(_ widget: HomeWidget) -> CGFloat {
        switch widget {
        case .devices: return px(DevicesView.width)
        case .calendar: return px(155)
        case .timer: return px(135)
        case .notes, .music: return .infinity
        }
    }

    @ViewBuilder private func content(_ widget: HomeWidget) -> some View {
        switch widget {
        case .devices: DevicesView(devices: devices.list)
        case .music: MusicView(music: state.music, lyrics: state.lyrics, canShowLyrics: settings.config.showLyrics)
        case .timer: TimerView(timer: state.timer, settings: settings, stats: state.stats) { state.isOverTimer = $0 }
        case .calendar: CalendarView(calendar: state.calendar)
        case .notes: NotesView(notes: state.notes, state: state)
        }
    }
}

struct CalendarView: View {
    @ObservedObject var calendar: CalendarModel
    /// Giorno al centro della striscia, contato da oggi.
    @StateObject private var center = Local<Int?>(0)
    /// Il mouse è stato sulla striscia: da qui il giorno lo sceglie l'utente.
    @StateObject private var hasScrolled = Local(false)
    private static let dayGap: CGFloat = 2

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 4) {
                Button { calendar.openApp() } label: {
                    HStack(spacing: 6) {
                        dayTitle.font(.system(size: px(13), weight: .semibold))
                        if !calendar.events.isEmpty {
                            Text("\(calendar.events.count)").font(.system(size: px(12))).foregroundStyle(.secondary)
                        }
                    }
                    .frame(height: px(20))
                }
                .buttonStyle(NotchButton(hover: 0))
                .help(tr("Apri Calendario", "Open Calendar"))
                Spacer(minLength: 0)
                if center.value != 0 {
                    Button { withAnimation(.easeInOut(duration: 0.4)) { center.value = 0 } } label: {
                        Image(systemName: "arrow.uturn.backward")
                            .font(.system(size: px(10), weight: .bold))
                            .foregroundStyle(.secondary)
                            .frame(width: px(20), height: px(20))
                    }
                    .buttonStyle(NotchButton())
                    .help(tr("Torna a oggi", "Back to today"))
                    .accessibilityLabel(tr("Torna a oggi", "Back to today"))
                }
            }
            .lineLimit(1)

            content.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            strip
        }
        .controlSize(.small)
    }

    private var dayTitle: Text {
        if Calendar.current.isDateInToday(calendar.day) { return Text(tr("Oggi", "Today")) }
        return Text(calendar.day, format: .dateTime.weekday(.abbreviated).day().month(.abbreviated))
    }

    @ViewBuilder private var content: some View {
        switch calendar.access {
        case .notAsked:
            VStack(alignment: .leading, spacing: 6) {
                message(tr("Mostra qui i tuoi eventi", "Show your events here"))
                Button(tr("Collega", "Connect")) { calendar.connect() }
            }
        case .denied:
            VStack(alignment: .leading, spacing: 6) {
                message(tr("Accesso negato", "Access denied"))
                Button(tr("Apri Impostazioni", "Open Settings")) { calendar.openPrivacySettings() }
            }
        case .granted:
            if calendar.events.isEmpty && calendar.reminders.isEmpty {
                message(tr("Nessun evento", "No events"))
            } else {
                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(calendar.events) { row($0) }
                        ForEach(calendar.reminders) { reminder($0) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }

    /// Si scorre con due dita: il giorno al centro è quello scelto.
    private var strip: some View {
        GeometryReader { geo in
            // Ogni giorno ha una larghezza precisa: lasciandola decidere alla striscia, che crea i giorni
            // man mano, il conto dei 90 prima di oggi veniva sbagliato e si apriva più avanti.
            let width = max(1, (geo.size.width - 4 * Self.dayGap) / 5)
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: Self.dayGap) {
                        ForEach(CalendarModel.range, id: \.self) { dayButton($0).frame(width: width).id($0) }
                    }
                    .scrollTargetLayout()
                }
                .scrollTargetBehavior(.viewAligned)
                .scrollPosition(id: $center.value, anchor: .center)
                .task {
                    // Mentre il notch si apre le misure cambiano ancora: si ricontrolla ad animazione finita.
                    for pause in [0.05, 0.5] {
                        try? await Task.sleep(for: .seconds(pause))
                        guard !Task.isCancelled, !hasScrolled.value else { return }
                        center.value = 0
                        proxy.scrollTo(0, anchor: .center)
                    }
                }
            }
            .id(Int(geo.size.width.rounded()))   // con una larghezza nuova si riparte dal giorno scelto
        }
        .frame(height: px(36))
        .onHover { if $0 { hasScrolled.value = true } }
        .task(id: center.value) {
            // Gli eventi si leggono quando lo scorrimento si ferma, non a ogni giorno che passa.
            try? await Task.sleep(nanoseconds: 150_000_000)
            guard !Task.isCancelled, let offset = center.value else { return }
            calendar.select(CalendarModel.date(offset))
        }
    }

    private func dayButton(_ offset: Int) -> some View {
        let date = CalendarModel.date(offset)
        let selected = offset == center.value
        return Button {
            withAnimation(.easeInOut(duration: 0.3)) { center.value = offset }
        } label: {
            VStack(spacing: 1) {
                Text(date, format: .dateTime.weekday(.abbreviated)).font(.system(size: px(11)))
                Text(date, format: .dateTime.day()).font(.system(size: px(13), weight: .semibold))
                    .underline(offset == 0 && !selected)   // ritrovare oggi mentre si scorre
            }
            .foregroundStyle(Color.white.opacity(selected ? 1 : 0.55))
            .frame(maxWidth: .infinity)
            .frame(height: px(36))
        }
        .buttonStyle(NotchButton(rest: selected ? 0.16 : 0, radius: 9))
    }

    private func message(_ text: String) -> some View {
        Text(text).font(.system(size: px(12))).foregroundStyle(.secondary)
    }

    private func reminder(_ item: ReminderItem) -> some View {
        Button { calendar.complete(item) } label: {
            HStack(spacing: 7) {
                Image(systemName: "circle").foregroundStyle(item.color)
                Text(item.title).lineLimit(1)
            }
            .font(.system(size: px(12), weight: .medium))
        }
        .buttonStyle(NotchButton(hover: 0))
        .help(tr("Segna come completato", "Mark as completed"))
    }

    private func row(_ event: CalendarEvent) -> some View {
        HStack(spacing: 7) {
            Capsule().fill(event.color).frame(width: 3, height: px(26))
            VStack(alignment: .leading, spacing: 0) {
                Text(event.title).font(.system(size: px(12), weight: .medium))
                Text(event.when).font(.system(size: px(11))).foregroundStyle(.secondary)
            }
            .lineLimit(1)
        }
    }
}

struct TimerView: View {
    @ObservedObject var timer: TimerModel
    @ObservedObject var settings: Settings
    let stats: FocusStats
    /// Il mouse è sul titolo o sul numero.
    let hoverChanged: (Bool) -> Void
    @StateObject private var showsStats = Local(false)

    var body: some View {
        ZStack {
            if showsStats.value {
                FocusChart(stats: stats, timer: timer).transition(.opacity)
            } else {
                clock.transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .overlay(alignment: .topTrailing) {
            Button {
                withAnimation(.easeInOut(duration: 0.25)) { showsStats.value.toggle() }
            } label: {
                Image(systemName: showsStats.value ? "timer" : "chart.bar.fill")
                    .font(.system(size: px(10), weight: .bold))
                    .foregroundStyle(Color.white.opacity(0.6))
                    .frame(width: px(20), height: px(20))
            }
            .buttonStyle(NotchButton())
            .help(showsStats.value ? tr("Torna al timer", "Back to the timer") : tr("Quanto hai studiato", "Your focus time"))
            .accessibilityLabel(showsStats.value ? tr("Torna al timer", "Back to the timer") : tr("Statistiche", "Statistics"))
        }
    }

    private var clock: some View {
        VStack(spacing: 6) {
            face
            ProgressBar(value: timer.progress)
                .foregroundStyle(.tint)
            Spacer(minLength: 0)
            HStack(spacing: 6) {
                IconButton(icon: "arrow.counterclockwise", label: tr("Ricomincia", "Restart"), size: 14) { timer.reset() }
                IconButton(icon: timer.isRunning ? "pause.fill" : "play.fill",
                           label: timer.isRunning ? tr("Pausa", "Pause") : tr("Avvia", "Start"), size: 22) { timer.toggle() }
                IconButton(icon: "forward.end.fill", label: tr("Fase successiva", "Next phase"), size: 14) { timer.skip() }
            }
        }
        .frame(maxWidth: .infinity)
    }

    /// Titolo e numero: scorrendo con due dita si passa da una fase all'altra.
    private var face: some View {
        VStack(spacing: 6) {
            Label(timer.title, systemImage: timer.phase == .focus ? "target" : "cup.and.saucer.fill")
                .font(.system(size: px(12), weight: .medium))
                .foregroundStyle(.tint)
                .frame(height: px(20))   // stessa altezza del titolo del calendario
            HStack(spacing: 0) {
                // A timer partito la durata non si cambia: resta solo il numero.
                if !timer.isActive { step("minus", tr("Meno tempo", "Less time"), -1) }
                Text(timer.label)
                    .font(.system(size: px(36), weight: .medium, design: .rounded))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .contentTransition(.numericText(countsDown: true))
                    .animation(.easeOut(duration: 0.25), value: timer.label)
                    .frame(maxWidth: .infinity)
                if !timer.isActive { step("plus", tr("Più tempo", "More time"), 1) }
            }
            .animation(.easeInOut(duration: 0.2), value: timer.isActive)
        }
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
        .onHover { hoverChanged($0) }
        .onDisappear { hoverChanged(false) }
    }

    /// Cambia la durata della fase mostrata. Tenendo premuto continua.
    private func step(_ icon: String, _ label: String, _ steps: Int) -> some View {
        Button { settings.changeMinutes(of: timer.phase, by: steps) } label: {
            Image(systemName: icon)
                .font(.system(size: px(10), weight: .bold))
                .foregroundStyle(Color.white.opacity(0.6))
                .frame(width: px(20), height: px(20))
        }
        .buttonStyle(NotchButton())
        .buttonRepeatBehavior(.enabled)
        .disabled(!settings.canChangeMinutes(of: timer.phase, by: steps))
        .help(label)
        .accessibilityLabel(label)
        .transition(.opacity)
    }
}

struct NotesView: View {
    @ObservedObject var notes: NotesModel
    let state: AppState
    @FocusState private var focused: Bool
    @StateObject private var showDone = Local(false)
    @StateObject private var showColors = Local(false)

    private var config: Config { state.settings.config }

    private var sorted: [NoteItem] {
        // Le attività senza data vengono dalla prima versione: sono le più vecchie.
        notes.items.sorted {
            let a = $0.created ?? .distantPast, b = $1.created ?? .distantPast
            return config.newestFirst ? a > b : a < b
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField(tr("Nuova attività", "New task"), text: $notes.draft)
                .textFieldStyle(.plain)
                .font(.system(size: px(13)))
                .focused($focused)
                .onSubmit {
                    notes.addDraft()
                    focused = true
                }
                .padding(.horizontal, 10)
                .frame(height: px(30))
                .background(RoundedRectangle(cornerRadius: 9).fill(Color.white.opacity(0.1)))

            if notes.items.isEmpty {
                Text(tr("Scrivi e premi Invio", "Type and press Return"))
                    .font(.system(size: px(12)))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            } else {
                ScrollView(showsIndicators: false) {
                    LazyVStack(alignment: .leading, spacing: 1) {
                        let all = sorted
                        if config.collapseDone {
                            ForEach(all.filter { !$0.done }) { row($0) }
                            let done = all.filter(\.done)
                            if !done.isEmpty {
                                Button { showDone.value.toggle() } label: {
                                    Label(tr("Completate (\(done.count))", "Completed (\(done.count))"),
                                          systemImage: showDone.value ? "chevron.down" : "chevron.right")
                                        .font(.system(size: px(11), weight: .medium))
                                        .foregroundStyle(.secondary)
                                }
                                .buttonStyle(NotchButton(hover: 0))
                                if showDone.value { ForEach(done) { row($0) } }
                            }
                        } else {
                            ForEach(all) { row($0) }
                        }
                    }
                }
            }
            colors
        }
        .onChange(of: focused) { state.isEditing = focused }
        .onDisappear { state.isEditing = false }
    }

    /// Colore delle prossime attività: si vede solo quello in uso, il cerchio vuoto apre gli altri.
    /// In una colonna stretta i cerchi si avvicinano, senza uscire.
    private var colors: some View {
        HStack(spacing: 0) {
            ForEach(NotesModel.colors.indices, id: \.self) { i in
                if showColors.value || notes.color == i {
                    Button {
                        withAnimation(.easeInOut(duration: 0.22)) {
                            if showColors.value { notes.color = i }
                            showColors.value.toggle()
                        }
                    } label: {
                        Circle().fill(NotesModel.colors[i])
                            .frame(width: px(9), height: px(9))
                            .overlay(Circle().stroke(Color.white.opacity(showColors.value && notes.color == i ? 0.9 : 0), lineWidth: 1.5).padding(-2.5))
                            .frame(minWidth: px(12), maxWidth: px(17))
                            .frame(height: px(18))
                    }
                    .buttonStyle(NotchButton())
                    .help(showColors.value ? "" : tr("Colore delle nuove attività", "Color of new tasks"))
                    .accessibilityLabel(tr("Colore \(i + 1)", "Color \(i + 1)"))
                    .transition(.scale(scale: 0.4).combined(with: .opacity))
                }
            }
            Button { withAnimation(.easeInOut(duration: 0.22)) { showColors.value.toggle() } } label: {
                Circle().stroke(Color.white.opacity(0.4), lineWidth: 1.5)
                    .frame(width: px(9), height: px(9))
                    .frame(minWidth: px(12), maxWidth: px(17))
                    .frame(height: px(18))
            }
            .buttonStyle(NotchButton())
            .help(showColors.value ? tr("Chiudi i colori", "Close colors") : tr("Scegli il colore", "Choose the color"))
            .accessibilityLabel(showColors.value ? tr("Chiudi i colori", "Close colors") : tr("Scegli il colore", "Choose the color"))
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
    }

    private func text(_ item: NoteItem) -> Text {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        if config.noteMarkdown, let styled = try? AttributedString(markdown: item.text, options: options) {
            return Text(styled)
        }
        return Text(item.text)
    }

    private func row(_ item: NoteItem) -> some View {
        let color = NotesModel.colors.indices.contains(item.color) ? NotesModel.colors[item.color] : .teal
        return Button { notes.toggle(item) } label: {
            HStack(spacing: 8) {
                Image(systemName: item.done ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(color)
                VStack(alignment: .leading, spacing: 1) {
                    text(item)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                        .strikethrough(item.done)
                    if config.noteTimestamps, let date = item.created {
                        Text(date, format: .dateTime.day().month(.abbreviated).hour().minute())
                            .font(.system(size: px(11)))
                            .foregroundStyle(.secondary)
                    }
                }
                .opacity(item.done ? 0.45 : 1)
                Spacer(minLength: 0)
            }
            .font(.system(size: px(13)))
            .padding(.vertical, 3)
            .padding(.horizontal, 5)
        }
        .buttonStyle(NotchButton(radius: 8, squeeze: 0.98))
        .contextMenu {
            Button(tr("Usa il colore scelto", "Use the selected color")) { notes.setColor(notes.color, of: item) }
            Button(tr("Elimina", "Delete")) { notes.remove(item) }
            Button(tr("Elimina completate", "Delete completed")) { notes.removeDone() }
        }
    }
}

struct MusicView: View {
    @ObservedObject var music: MusicModel
    @ObservedObject var lyrics: LyricsModel
    let canShowLyrics: Bool
    /// La canzone ha un testo: senza, le virgolette non servono.
    @StateObject private var hasText = Local(false)
    /// Resta come l'hai lasciato anche riaprendo il notch.
    @AppStorage("homeLyrics") private var wantsLyrics = false

    private var showsLyrics: Bool { hasText.value && wantsLyrics }

    /// nil mentre si cerca: tutto resta com'è fino al risultato.
    private var hasLyrics: Bool? { canShowLyrics && !music.title.isEmpty ? lyrics.hasText : false }

    var body: some View {
        player
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .topTrailing) {
            if hasText.value { lyricsButton.transition(.opacity) }
        }
        // La durata serve per trovare la versione giusta della canzone.
        .task(id: [music.title, music.artist, "\(canShowLyrics)", "\(Int(music.length))"]) {
            guard canShowLyrics, music.length > 0 else { return }
            await lyrics.load(title: music.title, artist: music.artist, duration: music.length)
        }
        .onAppear { hasText.value = hasLyrics ?? false }
        .onChange(of: hasLyrics) { _, new in
            guard let new, new != hasText.value else { return }
            withAnimation(.easeInOut(duration: 0.25)) { hasText.value = new }
        }
    }

    private var lyricsButton: some View {
        Button {
            withAnimation(.easeInOut(duration: 0.25)) { wantsLyrics.toggle() }
        } label: {
            Image(systemName: "quote.closing")
                .font(.system(size: px(11), weight: .bold))
                .foregroundStyle(Color.white.opacity(showsLyrics ? 1 : 0.6))
                .frame(width: px(24), height: px(24))
        }
        .buttonStyle(NotchButton(rest: showsLyrics ? 0.25 : 0.1))
        .help(showsLyrics ? tr("Nascondi il testo", "Hide lyrics") : tr("Mostra il testo", "Show lyrics"))
        .accessibilityLabel(showsLyrics ? tr("Nascondi il testo", "Hide lyrics") : tr("Mostra il testo", "Show lyrics"))
    }

    /// Titolo e artista, oppure il testo che scorre.
    @ViewBuilder private var heading: some View {
        if showsLyrics {
            LyricsView(music: music, lyrics: lyrics, isCompact: true).transition(.opacity)
        } else {
            VStack(alignment: .leading, spacing: 3) {
                Text(music.title.isEmpty ? tr("Nessun brano", "Nothing playing") : music.title)
                    .font(.system(size: px(14), weight: .semibold))
                    .help(music.title)
                Text(music.title.isEmpty ? tr("Avvia Spotify o Musica", "Start Spotify or Music") : music.artist)
                    .font(.system(size: px(12)))
                    .opacity(0.8)
            }
            .lineLimit(1)
            .transition(.opacity)
        }
    }

    private var controls: some View {
        HStack(spacing: 6) {
            IconButton(icon: "backward.fill", label: tr("Precedente", "Previous"), size: 16) { music.previous() }
            IconButton(icon: music.isPlaying ? "pause.fill" : "play.fill",
                       label: music.isPlaying ? tr("Pausa", "Pause") : tr("Riproduci", "Play"), size: 24) { music.playPause() }
            IconButton(icon: "forward.fill", label: tr("Successivo", "Next"), size: 16) { music.next() }
        }
        .frame(maxWidth: .infinity)
    }

    private var player: some View {
        HStack(spacing: 14) {
            Button { music.openPlayer() } label: {
                Artwork(image: music.artwork, size: px(104), radius: px(16))
            }
            .buttonStyle(NotchButton(hover: 0, squeeze: 0.95))
            .help(tr("Apri il player", "Open the player"))

            VStack(alignment: .leading, spacing: 0) {
                // Occupa lo spazio che resta: barra e comandi stanno in basso, vicini.
                heading
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                    .padding(.trailing, hasText.value ? px(26) : 0)   // posto per le virgolette
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    progress(music.elapsed(at: context.date))
                }
                controls.frame(height: px(28))
            }
            .padding(.bottom, 4)
            .foregroundStyle(.white)
        }
        .background(ArtworkGlow(image: music.artwork, isPlaying: music.isPlaying,
                                center: UnitPoint(x: 0.38, y: 0.34), reach: 0.52).padding(-26))
    }

    private func progress(_ elapsed: TimeInterval) -> some View {
        VStack(spacing: 0) {
            SeekBar(music: music, elapsed: elapsed).frame(height: px(12))
            HStack {
                Text(clockText(elapsed))
                Spacer()
                Text(clockText(music.length))
            }
            .font(.system(size: px(11)))
            .monospacedDigit()
            .opacity(0.8)
        }
    }
}
