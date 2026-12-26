import SwiftUI
import AppKit

/// Le pagine del notch. La principale è sempre la prima, le altre si possono riordinare.
enum Page: Int, Codable, CaseIterable, Identifiable {
    case home, files, clipboard, music
    var id: Int { rawValue }

    var title: String {
        switch self {
        case .home: return tr("Principale", "Home")
        case .files: return tr("File e AirDrop", "Files and AirDrop")
        case .clipboard: return tr("Appunti", "Clipboard")
        case .music: return tr("Musica", "Music")
        }
    }

    var icon: String {
        switch self {
        case .home: return "house.fill"
        case .files: return "tray.full.fill"
        case .clipboard: return "doc.on.clipboard.fill"
        case .music: return "music.note"
        }
    }
}

/// Le sezioni della pagina principale. Per aggiungerne una: nuovo caso qui e vista in HomeView.swift.
enum HomeWidget: String, Codable, CaseIterable, Identifiable {
    case devices, calendar, timer, notes, music
    var id: String { rawValue }

    var title: String {
        switch self {
        case .music: return tr("Musica", "Music")
        case .devices: return tr("Dispositivi", "Devices")
        case .timer: return "Timer"
        case .calendar: return tr("Calendario", "Calendar")
        case .notes: return tr("Attività", "Tasks")
        }
    }

    var icon: String {
        switch self {
        case .music: return "music.note"
        case .devices: return "computermouse.fill"
        case .timer: return "timer"
        case .calendar: return "calendar"
        case .notes: return "checklist"
        }
    }
}

struct Entry<Item: Codable & Equatable & Identifiable>: Codable, Equatable, Identifiable {
    var item: Item
    var enabled = true
    var id: Item.ID { item.id }
}

enum PanelSize: String, Codable, CaseIterable, Identifiable {
    case small, regular, large, extraLarge
    var id: String { rawValue }

    var title: String {
        switch self {
        case .small: return tr("Piccola", "Small")
        case .regular: return tr("Normale", "Regular")
        case .large: return tr("Grande", "Large")
        case .extraLarge: return tr("Molto grande", "Extra large")
        }
    }

    var scale: Double {
        switch self {
        case .small: return 1
        case .regular: return 1.12
        case .large: return 1.25
        case .extraLarge: return 1.4
        }
    }
}

enum PanelBackground: String, Codable, CaseIterable, Identifiable {
    case black, frosted, glass
    var id: String { rawValue }

    var title: String {
        switch self {
        case .black: return tr("Nero", "Black")
        case .frosted: return tr("Satinato", "Frosted")
        case .glass: return tr("Vetro", "Glass")
        }
    }
}

enum PlayerChoice: String, Codable, CaseIterable, Identifiable {
    case automatic, spotify, music
    var id: String { rawValue }

    var title: String {
        switch self {
        case .automatic: return tr("Automatico", "Automatic")
        case .spotify: return "Spotify"
        case .music: return tr("Musica", "Music")
        }
    }

    func allows(_ player: Player) -> Bool {
        switch self {
        case .automatic: return true
        case .spotify: return player == .spotify
        case .music: return player == .music
        }
    }
}

/// Scala di testi e pannello, aggiornata da Settings.
enum UIScale { static var value: CGFloat = 1 }

/// Misura adattata alla dimensione scelta nelle impostazioni.
func px(_ value: CGFloat) -> CGFloat { value * UIScale.value }

struct Config: Codable, Equatable {
    var widgets = HomeWidget.allCases.map { Entry(item: $0) }
    var red = 1.0
    var green = 1.0
    var blue = 1.0
    var width = 820.0
    var height = 155.0
    var cornerRadius = 20.0   // come le finestre di macOS 27
    var topRadius = 10.0
    var openDelay = 0.12
    var bounce = 0.25
    var revision = 3   // cambia quando cambiano i valori predefiniti
    var openOnHover = true
    var haptics = true
    var display = ""   // vuoto = scelta automatica
    var background = PanelBackground.black
    /// Forma sugli schermi che non hanno né notch né isola.
    var islandWithoutNotch = true
    var hideEmptyIsland = false
    var hideInFullScreen = true
    /// Da nascosto, a schermo intero, si apre con un clic dove sta il notch.
    var clickInFullScreen = true
    /// Ricarica, batteria scarica, cuffie, eventi e fine del timer si vedono anche a schermo intero.
    var alertsInFullScreen = true
    var showExtensions = true
    var nearby = true
    var player = PlayerChoice.automatic
    var musicActivity = true
    var timerActivity = true
    var hiddenCalendars: [String] = []
    var showReminders = false
    var sprints = 4
    var notifications = false
    var sounds = true
    var timerSound = "Glass"
    var clipboardSneak = false
    var ignoredApps = ["com.apple.Passwords"]
    var noteColor = 4
    var noteTimestamps = true
    var noteMarkdown = true
    var newestFirst = true
    var collapseDone = true
    var deleteDoneDays = 0   // 0 = mai
    var saveClipboard = true
    var pagesOnHover = true
    var pagesOnSwipe = true
    var pageOrder: [Page] = [.files, .clipboard, .music]
    var showLyrics = true
    /// Frase cantata sotto il notch chiuso.
    var closedLyrics = false
    /// Barre che seguono la musica vera: serve il permesso di registrare l'audio, quindi è spenta di base.
    var liveBars = false
    var size = PanelSize.small
    var edgePadding = 14.0
    var contentPadding = 10.0
    var closedWidth = 0.0
    var closedHeight = 0.0
    var alwaysShowTabs = true
    /// Tasti della barra in alto: ingranaggio, disattiva (`showClose`) e puntina.
    var showButtons = true
    var showClose = true
    var showPin = true
    var showShadow = true
    var showSeparators = true
    var showBattery = true
    var sneakActivity = true
    var chargeEffect = true
    var eventAlerts = true
    var eventLead = 10   // minuti
    var screenshots = true
    var lowBattery = true
    var fullBattery = true
    var headphones = true
    var focusMinutes = 45
    var breakMinutes = 5
    var longBreakMinutes = 15
}

@MainActor
final class Settings: ObservableObject {
    private static let key = "config2"

    @Published var config: Config {
        didSet {
            UIScale.value = config.size.scale
            if let data = try? JSONEncoder().encode(config) {
                UserDefaults.standard.set(data, forKey: Self.key)
            }
        }
    }

    init() {
        var config = Self.load() ?? Config()
        // Le sezioni nate dopo l'ultimo salvataggio vanno al loro posto di partenza.
        for (index, widget) in HomeWidget.allCases.enumerated() where !config.widgets.contains(where: { $0.item == widget }) {
            config.widgets.insert(Entry(item: widget), at: min(index, config.widgets.count))
        }
        self.config = config
        UIScale.value = config.size.scale
    }

    /// Le opzioni nate dopo l'ultimo salvataggio prendono il valore predefinito.
    private static func load() -> Config? {
        guard let data = UserDefaults.standard.data(forKey: key),
              var saved = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let base = try? JSONEncoder().encode(Config()),
              var merged = (try? JSONSerialization.jsonObject(with: base)) as? [String: Any] else { return nil }
        // Chi aveva ancora i vecchi valori predefiniti passa a quelli nuovi; le scelte personali restano.
        let revision = saved["revision"] as? Int ?? 0
        if revision < 1, saved["cornerRadius"] as? Double == 26 { saved["cornerRadius"] = nil }
        if revision < 2, saved["red"] as? Double == 0.35, saved["green"] as? Double == 0.78 {
            for key in ["red", "green", "blue"] { saved[key] = nil }
        }
        if revision < 3 {
            for key in ["edgePadding", "contentPadding"] where saved[key] as? Double == 8 { saved[key] = nil }
        }
        // Ingranaggio e chiudi avevano un solo interruttore.
        if saved["showClose"] == nil, let both = saved["showButtons"] { saved["showClose"] = both }
        saved["revision"] = nil
        merged.merge(saved) { _, new in new }
        guard let json = try? JSONSerialization.data(withJSONObject: merged) else { return nil }
        return try? JSONDecoder().decode(Config.self, from: json)
    }

    var accent: Color {
        get { Color(red: config.red, green: config.green, blue: config.blue) }
        set {
            guard let c = NSColor(newValue).usingColorSpace(.sRGB) else { return }
            config.red = Double(c.redComponent)
            config.green = Double(c.greenComponent)
            config.blue = Double(c.blueComponent)
        }
    }

    /// Tutte le pagine nell'ordine scelto, comprese quelle aggiunte da una versione nuova.
    var pages: [Page] {
        var list: [Page] = [.home]
        for page in config.pageOrder + Page.allCases where !list.contains(page) { list.append(page) }
        return list
    }

    var enabledWidgets: [HomeWidget] { config.widgets.filter(\.enabled).map(\.item) }

    /// Allunga o accorcia una fase del timer, con gli stessi passi e limiti dei cursori nelle impostazioni.
    func changeMinutes(of phase: TimerModel.Phase, by steps: Int) {
        config[keyPath: Self.minutes(phase).path] = newMinutes(of: phase, by: steps)
    }

    func canChangeMinutes(of phase: TimerModel.Phase, by steps: Int) -> Bool {
        newMinutes(of: phase, by: steps) != config[keyPath: Self.minutes(phase).path]
    }

    private func newMinutes(of phase: TimerModel.Phase, by steps: Int) -> Int {
        let rule = Self.minutes(phase)
        return min(rule.range.upperBound, max(rule.range.lowerBound, config[keyPath: rule.path] + steps * rule.step))
    }

    private static func minutes(_ phase: TimerModel.Phase) -> (path: WritableKeyPath<Config, Int>, range: ClosedRange<Int>, step: Int) {
        switch phase {
        case .focus: return (\.focusMinutes, 5...120, 5)
        case .rest: return (\.breakMinutes, 1...30, 1)
        case .longRest: return (\.longBreakMinutes, 5...60, 5)
        }
    }

    /// Spazio in più per la sezione dei dispositivi, con i margini e la linea; niente se è l'unica.
    var devicesWidth: CGFloat {
        enabledWidgets.count > 1 ? DevicesView.width + 2 * CGFloat(config.contentPadding) + 1 : 0
    }

    var animation: Animation {
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { return .easeOut(duration: 0.15) }
        return .spring(response: 0.42, dampingFraction: 1 - config.bounce)
    }
}
