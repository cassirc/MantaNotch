import SwiftUI

/// Timer a cicli: quattro sessioni di concentrazione separate da pause.
@MainActor
final class TimerModel: ObservableObject {
    enum Phase: String, Codable { case focus, rest, longRest }
    var sessions: @MainActor () -> Int = { 4 }
    /// Secondi di concentrazione appena fatti.
    var onFocus: (@MainActor (TimeInterval) -> Void)?
    private var started: Date?

    /// Concentrazione della sessione in corso, non ancora salvata.
    var currentFocus: TimeInterval {
        guard phase == .focus, let started else { return 0 }
        return min(max(0, Date().timeIntervalSince(started)), startLeft)
    }
    private var startLeft: TimeInterval = 0

    // MARK: Sessione salvata

    /// Sessione a metà, per ritrovarla se l'app si chiude.
    private struct Saved: Codable {
        var phase: Phase
        var session: Int
        var left: TimeInterval
        var total: TimeInterval
        var date: Date
    }
    private static let file = "timer.json"
    private var lastSave = Date.distantPast

    init() {
        guard let saved = Storage.load([Saved].self, from: Self.file)?.first,
              saved.left > 0, saved.total > 0, Date().timeIntervalSince(saved.date) < 12 * 3600 else { return }
        // Torna in pausa: decide l'utente quando riprendere.
        phase = saved.phase
        session = saved.session
        left = saved.left
        total = saved.total
    }

    private func save() {
        lastSave = Date()
        let saved = left.map { [Saved(phase: phase, session: session, left: $0, total: total, date: Date())] } ?? []
        Storage.save(saved, to: Self.file)
    }

    /// Da chiamare prima di uscire dall'app.
    func prepareToQuit() {
        saveFocus()
        save()
    }

    /// Il Mac va in stop: la concentrazione si ferma, così il sonno non conta come studio. Le pause continuano.
    /// Dice se ha fermato qualcosa.
    func pauseForSleep() -> Bool {
        guard isRunning, phase == .focus else { return false }
        pause()
        return true
    }

    private func saveFocus() {
        let done = currentFocus
        started = nil
        if done > 0 { onFocus?(done) }
    }

    /// Fase finita e fase successiva.
    var onEnd: (@MainActor (String, String) -> Void)?

    @Published private(set) var phase = Phase.focus
    @Published private(set) var session = 1
    @Published private(set) var isRunning = false
    /// Tempo rimasto; nil quando la fase non è ancora partita.
    @Published private var left: TimeInterval?
    private var total: TimeInterval = 1
    private var end = Date()
    private var ticker: Timer?

    var duration: @MainActor (Phase) -> TimeInterval = { _ in 25 * 60 }
    var onFinish: (@MainActor () -> Void)?
    var onUpdate: (@MainActor (String) -> Void)?

    var isActive: Bool { left != nil }
    var progress: Double { left.map { 1 - $0 / total } ?? 0 }
    var label: String {
        let s = Int((left ?? duration(phase)).rounded(.up))
        return String(format: "%02d:%02d", s / 60, s % 60)
    }
    var title: String {
        switch phase {
        case .focus: return "Focus (\(session)/\(max(session, sessions())))"
        case .rest: return tr("Pausa", "Break")
        case .longRest: return tr("Pausa lunga", "Long break")
        }
    }

    func toggle() { isRunning ? pause() : resume() }

    /// Riporta la fase all'inizio; se era già all'inizio, ricomincia dal primo ciclo.
    func reset() {
        pause()
        if left == nil {
            phase = .focus
            session = 1
        }
        left = nil
        save()
    }

    func skip() {
        pause()
        left = nil
        switch phase {
        case .focus: phase = session >= sessions() ? .longRest : .rest
        case .rest:
            phase = .focus
            session += 1
        case .longRest:
            phase = .focus
            session = 1
        }
        save()
    }

    /// Torna alla fase prima. Dice se ce n'era una.
    func goBack() -> Bool {
        guard phase != .focus || session > 1 else { return false }
        pause()
        left = nil
        if phase == .focus {
            phase = .rest
            session -= 1
        } else {
            phase = .focus
        }
        save()
        return true
    }

    private func pause() {
        saveFocus()
        ticker?.invalidate()
        ticker = nil
        isRunning = false
        save()
    }

    private func resume() {
        ticker?.invalidate()
        if left == nil {
            total = duration(phase)
            left = total
            onUpdate?("\(title): \(Int(total / 60)) min")
        }
        end = Date().addingTimeInterval(left ?? 0)
        started = Date()
        startLeft = left ?? 0
        isRunning = true
        let t = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(t, forMode: .common)
        ticker = t
        save()
    }

    private func tick() {
        let now = max(0, end.timeIntervalSinceNow)
        if let before = left {
            if before > total / 2, now <= total / 2, total >= 600 { onUpdate?(tr("\(title): sei a metà", "\(title): halfway there")) }
            if before > 60, now <= 60, total > 120 { onUpdate?(tr("\(title): ultimo minuto", "\(title): last minute")) }
        }
        left = now
        // Ogni tanto si salva, nel caso l'app venga chiusa di colpo.
        if now > 0, Date().timeIntervalSince(lastSave) > 15 { save() }
        if now == 0 {
            let ended = title
            skip()   // prepara la fase successiva, che parte quando premi play
            onEnd?(ended, title)
            onFinish?()
        }
    }
}
