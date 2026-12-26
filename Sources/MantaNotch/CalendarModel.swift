import SwiftUI
import AppKit
import EventKit

struct CalendarEvent: Identifiable {
    let id: String
    let title: String
    let when: String
    let color: Color
}

struct CalendarInfo: Identifiable {
    let id: String
    let title: String
    let source: String
    let color: Color
}

struct ReminderItem: Identifiable, Sendable {
    let id: String
    let title: String
    let color: Color
}

/// Legge i prossimi eventi dall'app Calendario di Apple. L'unica modifica possibile è spuntare un promemoria.
@MainActor
final class CalendarModel: ObservableObject {
    enum Access { case notAsked, denied, granted }

    @Published private(set) var access = Access.notAsked
    @Published private(set) var events: [CalendarEvent] = []
    @Published private(set) var day = Date()
    @Published private(set) var calendars: [CalendarInfo] = []
    @Published private(set) var remindersAccess = Access.notAsked
    @Published private(set) var reminders: [ReminderItem] = []
    var isHidden: @MainActor (String) -> Bool = { _ in false }
    var wantsReminders: @MainActor () -> Bool = { false }
    /// Minuti di anticipo degli avvisi; nil se sono spenti.
    var lead: @MainActor () -> Int? = { nil }
    /// Avvisa di un evento vicino e dice se l'avviso si è visto.
    var onSoon: (@MainActor (String, Int) -> Bool)?
    private var warned: Set<String> = []
    private var ticker: Timer?
    private let store = EKEventStore()

    /// Giorni che si possono scorrere, contati da oggi.
    static let range = -90...365

    static func date(_ offset: Int) -> Date {
        let today = Calendar.current.startOfDay(for: Date())
        return Calendar.current.date(byAdding: .day, value: offset, to: today) ?? today
    }

    func select(_ date: Date) {
        day = date
        refresh()
    }

    /// All'apertura del notch si riparte da oggi.
    func showToday() { select(Date()) }

    init() {
        NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        let t = Timer(timeInterval: 20, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkSoon() }
        }
        RunLoop.main.add(t, forMode: .common)
        ticker = t
        refresh()
    }

    func connect() {
        store.requestFullAccessToEvents { @Sendable [weak self] _, _ in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self?.store.reset()
                    self?.refresh()
                }
            }
        }
    }

    /// Eventi che stanno per iniziare. Se il notch è aperto ci riprova dopo.
    private func checkSoon() {
        guard let ahead = lead(), Self.access(to: .event) == .granted else { return }
        let now = Date()
        let shown = store.calendars(for: .event).filter { !isHidden($0.calendarIdentifier) }
        guard !shown.isEmpty else { return }
        let limit = now.addingTimeInterval(Double(ahead) * 60)
        let soon = store.events(matching: store.predicateForEvents(withStart: now, end: limit, calendars: shown))
            .filter { !$0.isAllDay && $0.startDate > now && $0.startDate <= limit }
            .sorted { $0.startDate < $1.startDate }
        for event in soon {
            let title = event.title ?? tr("Evento", "Event")
            let key = "\(event.eventIdentifier ?? title)-\(event.startDate.timeIntervalSince1970)"
            guard !warned.contains(key) else { continue }
            let minutes = max(1, Int((event.startDate.timeIntervalSince(now) / 60).rounded(.up)))
            if onSoon?(title, minutes) == true { warned.insert(key) }
            return   // uno alla volta
        }
    }

    func connectReminders() {
        store.requestFullAccessToReminders { @Sendable [weak self] _, _ in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self?.store.reset()
                    self?.refresh()
                }
            }
        }
    }

    private static func access(to type: EKEntityType) -> Access {
        switch EKEventStore.authorizationStatus(for: type) {
        case .fullAccess: return .granted
        case .notDetermined: return .notAsked
        default: return .denied
        }
    }

    func complete(_ item: ReminderItem) {
        guard let reminder = store.calendarItem(withIdentifier: item.id) as? EKReminder else { return }
        reminder.isCompleted = true
        do {
            try store.save(reminder, commit: true)
            reminders.removeAll { $0.id == item.id }
        } catch {
            NSLog("MantaNotch: promemoria non aggiornato: \(error.localizedDescription)")
        }
    }

    private func refreshReminders() {
        remindersAccess = Self.access(to: .reminder)
        guard wantsReminders(), remindersAccess == .granted else {
            reminders = []
            return
        }
        let wanted = Calendar.current.startOfDay(for: day)
        guard let end = Calendar.current.date(byAdding: .day, value: 1, to: wanted) else { return }
        let predicate = store.predicateForIncompleteReminders(withDueDateStarting: wanted, ending: end, calendars: nil)
        store.fetchReminders(matching: predicate) { @Sendable [weak self] found in
            let items = (found ?? []).map {
                ReminderItem(id: $0.calendarItemIdentifier, title: $0.title ?? tr("Senza titolo", "Untitled"),
                             color: Color(nsColor: $0.calendar?.color ?? .systemOrange))
            }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    // Nel frattempo potrebbe essere stato scelto un altro giorno.
                    guard let self, Calendar.current.isDate(self.day, inSameDayAs: wanted) else { return }
                    self.reminders = items
                }
            }
        }
    }

    func refresh() {
        refreshReminders()
        access = Self.access(to: .event)
        guard access == .granted else {
            events = []
            calendars = []
            return
        }
        let all = store.calendars(for: .event)
        calendars = all.map {
            CalendarInfo(id: $0.calendarIdentifier, title: $0.title, source: $0.source?.title ?? tr("Altri", "Other"),
                         color: Color(nsColor: $0.color ?? .systemBlue))
        }.sorted { ($0.source, $0.title) < ($1.source, $1.title) }
        let shown = all.filter { !isHidden($0.calendarIdentifier) }
        guard !shown.isEmpty else {
            events = []
            return
        }
        let start = Calendar.current.startOfDay(for: day)
        guard let end = Calendar.current.date(byAdding: .day, value: 1, to: start) else { return }
        let found = store.events(matching: store.predicateForEvents(withStart: start, end: end, calendars: shown))
            .sorted { $0.startDate < $1.startDate }
        events = found.map { event in
            let title = event.title ?? tr("Senza titolo", "Untitled")
            return CalendarEvent(id: "\(event.eventIdentifier ?? title)-\(event.startDate.timeIntervalSince1970)",
                                 title: title,
                                 when: Self.describe(event),
                                 color: Color(nsColor: event.calendar?.color ?? .systemBlue))
        }
    }

    private static func describe(_ event: EKEvent) -> String {
        if event.isAllDay { return tr("Tutto il giorno", "All day") }
        let start: Date = event.startDate
        return start.formatted(date: .omitted, time: .shortened)
    }

    func openApp() {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.iCal") else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    }

    func openPrivacySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars") {
            NSWorkspace.shared.open(url)
        }
    }
}
