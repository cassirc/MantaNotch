import SwiftUI

/// Pagina della musica: resta aperta finché non si fa clic sul notch.
struct MusicPage: View {
    @ObservedObject var music: MusicModel
    @ObservedObject var lyrics: LyricsModel
    let showLyrics: Bool
    /// Con il testo la canzone sta di lato, senza sta al centro.
    @StateObject private var hasText = Local(false)

    var body: some View {
        VStack(spacing: px(6)) {
            HStack(spacing: px(16)) {
                song
                if hasText.value {
                    LyricsView(music: music, lyrics: lyrics)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .transition(.opacity)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            // Comandi e barra sulla stessa riga, per tenere bassa la pagina.
            HStack(spacing: px(12)) {
                HStack(spacing: px(4)) {
                    IconButton(icon: "backward.fill", label: tr("Precedente", "Previous")) { music.previous() }
                    IconButton(icon: music.isPlaying ? "pause.fill" : "play.fill",
                               label: music.isPlaying ? tr("Pausa", "Pause") : tr("Riproduci", "Play"), size: 22) { music.playPause() }
                    IconButton(icon: "forward.fill", label: tr("Successivo", "Next")) { music.next() }
                }
                .frame(width: px(112))   // larghi come la copertina
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    progress(music.elapsed(at: context.date))
                }
            }
            .frame(height: px(30))
        }
        .padding(.horizontal, 10)
        .padding(.top, 8)
        .foregroundStyle(.white)
        .task {
            music.refresh()
            // Rimette in pari il tempo se sposti la canzone da Spotify o Musica.
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                if !Task.isCancelled, music.isPlaying { music.syncPosition() }
            }
        }
        .task(id: [music.title, music.artist, "\(showLyrics)", "\(Int(music.length))"]) {
            // La durata serve per trovare la versione giusta della canzone.
            guard showLyrics, music.length > 0 else { return }
            await lyrics.load(title: music.title, artist: music.artist, duration: music.length)
        }
        .onAppear { hasText.value = hasLyrics ?? false }
        .onChange(of: hasLyrics) { _, new in
            guard let new, new != hasText.value else { return }
            withAnimation(.spring(response: 0.5, dampingFraction: 0.86)) { hasText.value = new }
        }
    }

    /// nil mentre si cerca: la canzone resta dov'è, senza andare avanti e indietro a ogni brano.
    private var hasLyrics: Bool? {
        showLyrics && !music.title.isEmpty ? lyrics.hasText : false
    }

    /// Copertina con la sfumatura, titolo e artista.
    private var song: some View {
        HStack(spacing: px(16)) {
            Artwork(image: music.artwork, size: px(112), radius: px(16))
            VStack(alignment: .leading, spacing: 4) {
                Text(music.title.isEmpty ? tr("Nessun brano", "Nothing playing") : music.title)
                    .font(.system(size: px(18), weight: .bold))
                    .lineLimit(3)
                Text(music.title.isEmpty ? tr("Avvia Spotify o Musica", "Start Spotify or Music") : music.artist)
                    .font(.system(size: px(13), weight: .medium))
                    .lineLimit(2)
                    .opacity(0.8)
                if showLyrics, !hasText.value, lyrics.content == .failed {
                    Text(tr("Testo non disponibile: controlla la connessione", "Lyrics unavailable: check your connection"))
                        .font(.system(size: px(11)))
                        .foregroundStyle(.secondary)
                }
            }
            .frame(width: hasText.value ? px(180) : nil, alignment: .leading)
        }
        .background(ArtworkGlow(image: music.artwork, isPlaying: music.isPlaying).padding(-34))
    }

    private func progress(_ elapsed: TimeInterval) -> some View {
        HStack(spacing: 10) {
            Text(clockText(elapsed)).frame(width: px(38), alignment: .trailing)
            SeekBar(music: music, elapsed: elapsed)
            Text(clockText(music.length)).frame(width: px(38), alignment: .leading)
        }
        .frame(height: px(14))
        .font(.system(size: px(11)))
        .monospacedDigit()
    }
}

struct LyricsView: View {
    let music: MusicModel
    @ObservedObject var lyrics: LyricsModel
    /// Scritte più piccole, per la pagina principale.
    var isCompact = false

    var body: some View {
        text
            .contentShape(Rectangle())
            .contextMenu {
                if case .synced = lyrics.content {
                    Button(tr("Il testo è in anticipo: ritarda di mezzo secondo", "Lyrics too early: delay by half a second")) { move(-0.5) }
                    Button(tr("Il testo è in ritardo: anticipa di mezzo secondo", "Lyrics too late: advance by half a second")) { move(0.5) }
                    let shift = lyrics.shift(title: music.title, artist: music.artist)
                    if shift != 0 {
                        Button(tr("Torna ai tempi originali (ora \(String(format: "%+.1f", shift)) s)", "Back to original timing (now \(String(format: "%+.1f", shift)) s)")) { move(nil) }
                    }
                    Divider()
                }
                if lyrics.hasText == true {
                    Button(tr("Testo sbagliato, cercane un altro", "Wrong lyrics, find others")) {
                        Task { await lyrics.reject(title: music.title, artist: music.artist, duration: music.length) }
                    }
                }
            }
    }

    private func move(_ seconds: Double?) {
        lyrics.move(by: seconds, title: music.title, artist: music.artist)
    }

    @ViewBuilder private var text: some View {
        switch lyrics.content {
        case .idle: Color.clear
        case .loading: message(tr("Cerco il testo…", "Searching for lyrics…"))
        case .instrumental: message(tr("Brano strumentale", "Instrumental"))
        case .missing: message(tr("Testo non trovato", "Lyrics not found"))
        case .failed: message(tr("Testo non disponibile: controlla la connessione", "Lyrics unavailable: check your connection"))
        case .plain(let text):
            ScrollView(showsIndicators: false) {
                Text(text)
                    .font(.system(size: px(isCompact ? 11 : 14), weight: .medium))
                    .lineSpacing(4)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 14)
            }
            .mask(fade)
        case .synced(let lines):
            TimelineView(.periodic(from: .now, by: 0.25)) { context in
                SyncedLyrics(lines: lines, current: lines.current(at: music.elapsed(at: context.date) + lyrics.shift(title: music.title, artist: music.artist)),
                             isCompact: isCompact)
            }
            .mask(fade)
        }
    }

    private func message(_ text: String) -> some View {
        Text(text)
            .font(.system(size: px(isCompact ? 11 : 13)))
            .multilineTextAlignment(.center)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var fade: LinearGradient {
        LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.2),
                               .init(color: .black, location: 0.8), .init(color: .clear, location: 1)],
                       startPoint: .top, endPoint: .bottom)
    }
}

/// La riga cantata è accesa e resta al centro.
struct SyncedLyrics: View {
    let lines: [LyricLine]
    let current: Int
    let isCompact: Bool

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: px(isCompact ? 5 : 9)) {
                    ForEach(lines) { line in
                        Text(line.text)
                            .font(.system(size: px(isCompact ? 12 : 16), weight: .semibold))
                            .opacity(line.id == current ? 1 : 0.32)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .id(line.id)
                    }
                }
                .animation(.easeInOut(duration: 0.3), value: current)
                .padding(.vertical, px(isCompact ? 28 : 48))
            }
            .onChange(of: current, initial: true) { _, line in
                withAnimation(.easeInOut(duration: 0.4)) { proxy.scrollTo(max(0, line), anchor: .center) }
            }
        }
    }
}
