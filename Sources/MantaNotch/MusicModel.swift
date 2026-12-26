import SwiftUI
import AppKit

enum Player: String, CaseIterable {
    case spotify = "com.spotify.client"
    case music = "com.apple.Music"

    var notification: Notification.Name {
        switch self {
        case .spotify: return Notification.Name("com.spotify.client.PlaybackStateChanged")
        case .music: return Notification.Name("com.apple.Music.playerInfo")
        }
    }

    @MainActor var isRunning: Bool {
        NSRunningApplication.runningApplications(withBundleIdentifier: rawValue).contains { !$0.isTerminated }
    }
}

@MainActor
final class MusicModel: ObservableObject {
    @Published private(set) var title = ""
    @Published private(set) var artist = ""
    @Published private(set) var isPlaying = false
    @Published private(set) var artwork: NSImage? {
        didSet {
            let palette = artwork.flatMap(ArtworkPalette.init)
            softTint = palette?.soft
            barColors = palette?.bars ?? []
        }
    }
    /// Colore medio della copertina, spento e schiarito per leggersi sul nero.
    @Published private(set) var softTint: Color?
    /// Sfumature della copertina, una per barra.
    @Published private(set) var barColors: [[Color]] = []
    @Published private(set) var length: TimeInterval = 0
    private var position: TimeInterval = 0
    private var positionDate = Date()
    /// Quando il player ha dato l'ultima risposta: il ritardo dello script farebbe slittare il testo.
    private var replyDate = Date()
    /// Quante volte è stato spostato il punto di ascolto.
    private var seeks = 0
    private let scripts = ScriptQueue()
    private var refreshTask: Task<Void, Never>?

    var onTrackChange: (@MainActor (String, String) -> Void)?
    @Published private(set) var player: Player?
    @Published private(set) var canScript = false
    var isAllowed: @MainActor (Player) -> Bool = { _ in true }

    init() {
        for p in Player.allCases {
            // Le due app annunciano da sole ogni cambio brano: niente polling.
            DistributedNotificationCenter.default().addObserver(
                forName: p.notification, object: nil, queue: .main
            ) { [weak self] note in
                let title = note.userInfo?["Name"] as? String ?? ""
                let artist = note.userInfo?["Artist"] as? String ?? ""
                let playing = (note.userInfo?["Player State"] as? String) == "Playing"
                // Spotify scrive "Duration", Musica "Total Time": millisecondi in entrambi i casi.
                let total = (note.userInfo?["Duration"] ?? note.userInfo?["Total Time"]) as? NSNumber
                let seconds = total.map { $0.doubleValue / 1000 }
                let position = (note.userInfo?["Playback Position"] as? NSNumber)?.doubleValue
                MainActor.assumeIsolated {
                    self?.update(player: p, title: title, artist: artist, playing: playing,
                                 length: seconds, position: position)
                    // Fermato questo, l'altro player potrebbe suonare ancora.
                    if !playing, Player.allCases.contains(where: { $0 != p && $0.isRunning }) { self?.refresh(skipping: p) }
                }
            }
        }
        // Un player chiuso di colpo non annuncia niente: copertina e barre resterebbero lì.
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            let id = app?.bundleIdentifier ?? ""
            MainActor.assumeIsolated {
                guard let self, let closed = Player(rawValue: id), closed == self.player, !closed.isRunning else { return }
                self.forget()
                self.refresh(skipping: closed)
            }
        }
    }

    /// Nessun brano: torna come all'avvio.
    private func forget() {
        trackTask?.cancel()
        player = nil
        title = ""
        artist = ""
        artwork = nil
        artworkKey = ""
        isPlaying = false
        length = 0
    }

    /// `length` e `position` arrivano con l'annuncio, quando ci sono.
    private func update(player p: Player, title: String, artist: String, playing: Bool,
                        length: TimeInterval?, position: TimeInterval?) {
        guard isAllowed(p) else { return }
        // Se un player è in pausa non deve coprire l'altro che sta suonando.
        if !playing, isPlaying, let current = player, current != p { return }
        let changed = title != self.title || artist != self.artist || p != player
        player = p
        self.title = title
        self.artist = artist
        isPlaying = playing
        if let length, length > 0 { self.length = length } else if changed { self.length = 0 }
        if let position {
            self.position = position
            positionDate = Date()
        } else if changed {
            self.position = 0
            positionDate = Date()
        }
        if changed {
            loadTrack(announce: playing)
        } else if position == nil {
            syncPosition()
        }
    }

    /// Chiamata quando il notch si apre: serve se la musica era già partita prima dell'app.
    /// `skipping`: player che si sta forse chiudendo, e che una domanda farebbe riaprire.
    func refresh(skipping skipped: Player? = nil) {
        if let p = player, !isAllowed(p) {
            // È stata scelta un'altra app nelle impostazioni.
            forget()
        }
        refreshTask?.cancel()
        refreshTask = Task { [weak self] in await self?.readPlayers(skipping: skipped) }
    }

    private func readPlayers(skipping skipped: Player?) async {
        for p in Player.allCases where p != skipped && p.isRunning && isAllowed(p) {
            let known = trackKey, stamp = seeks
            guard let r = await run("return {name of current track, artist of current track, player state is playing, player position, duration of current track}", on: p),
                  r.numberOfItems == 5 else { continue }
            // Se intanto è arrivato l'annuncio di un'altra canzone, vale quello.
            guard !Task.isCancelled, trackKey == known, isAllowed(p) else { return }
            let playing = r.atIndex(3)?.booleanValue ?? false
            // Tutti e due fermi: resta quello che stavi usando.
            if !playing, let current = player, current != p, current.isRunning { continue }
            update(player: p,
                   title: r.atIndex(1)?.stringValue ?? "",
                   artist: r.atIndex(2)?.stringValue ?? "",
                   playing: playing, length: nil, position: nil)
            guard player == p else { continue }
            if stamp == seeks { setPosition(from: r, first: 4) }
            if artworkKey != trackKey { loadTrack(announce: false) }
            if playing { return }
        }
    }

    func playPause() { command("playpause") }
    func next() { command("next track") }
    func previous() { command("previous track") }

    func elapsed(at date: Date) -> TimeInterval {
        let now = isPlaying ? position + date.timeIntervalSince(positionDate) : position
        return min(max(0, now), max(length, 0))
    }

    func seek(to fraction: Double) {
        guard length > 0 else { return }
        let target = Int(length * min(max(fraction, 0), 1))
        command("set player position to \(target)")
        seeks += 1   // le risposte già in viaggio riguardano il punto di prima
        position = Double(target)
        positionDate = Date()
        objectWillChange.send()
    }

    func openPlayer() {
        guard let id = player?.rawValue,
              let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    }

    private func setPosition(from r: NSAppleEventDescriptor, first: Int) {
        position = r.atIndex(first)?.doubleValue ?? 0
        positionDate = replyDate
        var seconds = r.atIndex(first + 1)?.doubleValue ?? 0
        if player == .spotify { seconds /= 1000 }   // Spotify usa i millisecondi
        length = seconds
    }

    func syncPosition() {
        guard canScript, let p = player, p.isRunning else { return }
        let stamp = seeks
        Task { [weak self] in
            guard let self,
                  let r = await self.run("return {name of current track, player position, duration of current track}", on: p),
                  r.numberOfItems == 3, r.atIndex(1)?.stringValue == self.title, stamp == self.seeks else { return }
            self.setPosition(from: r, first: 2)
        }
    }

    private func command(_ c: String) {
        guard let p = player ?? Player.allCases.first(where: { $0.isRunning && isAllowed($0) }), p.isRunning else { return }
        Task { [weak self] in _ = await self?.run(c, on: p) }
    }

    // MARK: Copertina

    private enum Cover {
        case link(URL)
        case image(NSImage)
    }

    private var trackKey: String { "\(title)\n\(artist)" }
    /// Canzone a cui appartiene la copertina mostrata.
    private var artworkKey = ""
    private var trackTask: Task<Void, Never>?
    private var covers: [URL: NSImage] = [:]

    /// Legge copertina e tempi della canzone nuova.
    ///
    /// Subito dopo il cambio, il player può rispondere ancora con la canzone di prima:
    /// si controlla il titolo e, se non torna, si riprova.
    private func loadTrack(announce: Bool) {
        trackTask?.cancel()
        guard !title.isEmpty else {
            artwork = nil
            artworkKey = ""
            return
        }
        let key = trackKey
        if announce { onTrackChange?(title, artist) }

        trackTask = Task { [weak self] in
            for pause in [0, 0.4, 0.8, 1.5, 3] {
                if pause > 0 { try? await Task.sleep(for: .seconds(pause)) }
                guard let self, !Task.isCancelled, self.trackKey == key else { return }
                // All'ultimo tentativo il player si è aggiornato di sicuro.
                let cover = await self.readTrack(checksTitle: pause < 3)
                guard !Task.isCancelled, self.trackKey == key else { return }
                if let cover, await self.show(cover, for: key) { return }
                // Meglio nessuna copertina che quella di un'altra canzone.
                if pause > 0, !Task.isCancelled, self.trackKey == key, self.artworkKey != key { self.artwork = nil }
            }
        }
    }

    private func readTrack(checksTitle: Bool) async -> Cover? {
        let stamp = seeks
        guard let p = player, p.isRunning,
              let r = await run("return {name of current track, player position, duration of current track}", on: p),
              r.numberOfItems == 3, !Task.isCancelled else { return nil }
        if checksTitle, r.atIndex(1)?.stringValue != title { return nil }
        if stamp == seeks { setPosition(from: r, first: 2) }
        switch p {
        case .music:
            return await run("return data of artwork 1 of current track", on: p)
                .flatMap { NSImage(data: $0.data) }.map { .image($0) }
        case .spotify:
            return await run("return artwork url of current track", on: p)?.stringValue
                .flatMap { URL(string: $0) }.map { .link($0) }
        }
    }

    /// Dice se la copertina è stata mostrata.
    private func show(_ cover: Cover, for key: String) async -> Bool {
        let image: NSImage
        switch cover {
        case .image(let ready): image = ready
        case .link(let url):
            if let known = covers[url] {
                image = known
            } else {
                let request = URLRequest(url: url, timeoutInterval: 8)
                guard let data = try? await URLSession.shared.data(for: request).0,
                      let loaded = NSImage(data: data) else { return false }
                if covers.count > 30 { covers.removeAll() }
                covers[url] = loaded
                image = loaded
            }
        }
        // Nel frattempo la canzone potrebbe essere cambiata di nuovo.
        guard !Task.isCancelled, trackKey == key else { return false }
        artwork = image
        artworkKey = key
        return true
    }

    private func run(_ body: String, on p: Player) async -> NSAppleEventDescriptor? {
        let reply = await scripts.run(body, on: p.rawValue)
        replyDate = reply.date
        if reply.value != nil, !canScript { canScript = true }
        return reply.value
    }
}

/// Esegue gli AppleScript in sottofondo, uno alla volta: un player lento non deve fermare le animazioni.
private final class ScriptQueue: @unchecked Sendable {
    struct Reply: @unchecked Sendable {
        let value: NSAppleEventDescriptor?
        let date: Date
    }
    private let queue = DispatchQueue(label: "MantaNotch.script", qos: .userInitiated)

    func run(_ body: String, on app: String) async -> Reply {
        let source = "tell application id \"\(app)\"\nwith timeout of 5 seconds\n\(body)\nend timeout\nend tell"
        return await withCheckedContinuation { continuation in
            queue.async {
                var start = Date()
                let value: NSAppleEventDescriptor? = autoreleasepool {
                    var error: NSDictionary?
                    let script = NSAppleScript(source: source)
                    script?.compileAndReturnError(nil)
                    start = Date()
                    let result = script?.executeAndReturnError(&error)
                    return error == nil ? result : nil
                }
                // La posizione è quella a metà tra domanda e risposta.
                continuation.resume(returning: Reply(value: value, date: start.addingTimeInterval(Date().timeIntervalSince(start) / 2)))
            }
        }
    }
}
