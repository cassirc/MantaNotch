import SwiftUI
import IOKit
import IOKit.ps

@MainActor
final class BatteryModel: ObservableObject {
    /// Falso su iMac, Mac mini e gli altri Mac da scrivania.
    @Published private(set) var hasBattery = false
    @Published private(set) var percent = 100
    @Published private(set) var isPlugged = false
    @Published private(set) var justPlugged = false
    @Published private(set) var isCharging = false
    /// Minuti alla fine della carica o della batteria; nil mentre macOS li calcola.
    @Published private(set) var minutes: Int?

    struct Details: Equatable {
        var cycles: Int
        var volts: Double
        var watts: Double   // negativo quando la batteria si scarica
    }
    @Published private(set) var details: Details?

    /// Sotto il 20% e senza cavo: percentuale rossa e invito a caricare.
    var needsCharge: Bool { hasBattery && !isPlugged && percent < 20 }

    var status: String {
        if needsCharge { return tr("Da caricare", "Needs charging") }
        if isCharging { return tr("In carica", "Charging") }
        return isPlugged ? tr("Collegato", "Plugged in") : tr("A batteria", "On battery")
    }

    /// Ferma al limite scelto in macOS, che a volte si ferma un punto prima.
    private var isHeldAtLimit: Bool { limit < 100 && !isCharging && percent >= limit - 1 }

    var timeText: String {
        if isPlugged && !isCharging {
            if percent >= 100 { return tr("Carica completa", "Fully charged") }
            return isHeldAtLimit ? tr("Limite \(limit)%", "Limit \(limit)%") : tr("Non in carica", "Not charging")
        }
        guard let minutes else { return tr("Calcolo…", "Calculating…") }
        return "\(minutes / 60)h \(minutes % 60)m"
    }

    /// Legge i dati tecnici dal controller della batteria.
    func refreshDetails() {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard service != 0 else { return }
        defer { IOObjectRelease(service) }
        func value(_ key: String) -> Int64? {
            let raw = IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
            return (raw as? NSNumber)?.int64Value
        }
        guard let cycles = value("CycleCount"), let millivolts = value("Voltage"),
              let milliamps = value("Amperage") else { return }
        let volts = Double(millivolts) / 1000
        details = Details(cycles: Int(cycles), volts: volts, watts: volts * Double(milliamps) / 1000)
    }
    private var hasRead = false
    private var flashEnd: Task<Void, Never>?
    var onPlug: (@MainActor () -> Void)?
    var onLow: (@MainActor (Int) -> Void)?
    var onUnplug: (@MainActor () -> Void)?
    /// La carica è arrivata al 100%, o al limite scelto in macOS.
    var onFull: (@MainActor (Int) -> Void)?
    private var hasCharged = false
    /// Limite già annunciato da quando il cavo è collegato: ogni traguardo si vede una volta sola.
    private var fullAt = 0
    /// Percentuale nel momento in cui il cavo è stato collegato.
    private var startPercent = 100
    /// Limite di carica scelto nelle impostazioni di macOS; 100 se non c'è.
    /// Si ricorda, per averlo subito all'avvio.
    @Published private(set) var limit = UserDefaults.standard.object(forKey: "chargeLimit") as? Int ?? 100 {
        didSet { UserDefaults.standard.set(limit, forKey: "chargeLimit") }
    }
    private var limitDate = Date.distantPast
    private var isReadingLimit = false

    nonisolated static func fullText(_ percent: Int) -> String {
        percent >= 100 ? tr("Batteria carica", "Fully charged") : tr("Limite di carica raggiunto", "Charge limit reached")
    }

    init() {
        refresh()
        let context = Unmanaged.passUnretained(self).toOpaque()
        let source = IOPSNotificationCreateRunLoopSource({ raw in
            guard let raw else { return }
            let model = Unmanaged<BatteryModel>.fromOpaque(raw).takeUnretainedValue()
            MainActor.assumeIsolated { model.refresh() }
        }, context)?.takeRetainedValue()
        if let source { CFRunLoopAddSource(CFRunLoopGetMain(), source, .defaultMode) }
    }

    var icon: String {
        if isPlugged { return "battery.100percent.bolt" }
        switch percent {
        case ..<13: return "battery.0percent"
        case ..<38: return "battery.25percent"
        case ..<63: return "battery.50percent"
        case ..<88: return "battery.75percent"
        default: return "battery.100percent"
        }
    }

    func refresh() {
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef] else { return }
        for source in list {
            guard let info = IOPSGetPowerSourceDescription(blob, source)?.takeUnretainedValue() as? [String: Any],
                  info[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
                  let now = info[kIOPSCurrentCapacityKey] as? Int,
                  let max = info[kIOPSMaxCapacityKey] as? Int, max > 0 else { continue }
            let plugged = info[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue
            let before = percent
            percent = now * 100 / max
            isCharging = info[kIOPSIsChargingKey] as? Bool ?? false
            let time = info[isCharging ? kIOPSTimeToFullChargeKey : kIOPSTimeToEmptyKey] as? Int ?? -1
            minutes = time > 0 ? time : nil
            if hasRead, plugged, !isPlugged { flash() }
            if hasRead, !plugged, isPlugged { onUnplug?() }
            // Una volta sola scendendo sotto il 20% e sotto il 10%.
            if hasRead, !plugged, [20, 10].contains(where: { before > $0 && percent <= $0 }) { onLow?(percent) }
            if plugged, !isPlugged || !hasRead {
                startPercent = percent
                hasCharged = false
                fullAt = 0
                limitDate = .distantPast
            }
            if !plugged { justPlugged = false }
            isPlugged = plugged
            if !hasBattery { hasBattery = true }
            hasRead = true
            checkFull()
            if plugged { refreshLimit() }
        }
    }

    /// Un solo avviso quando la carica arriva al limite scelto in macOS, o al 100% se non c'è.
    private func checkFull() {
        guard isPlugged else { return }
        if isCharging { hasCharged = true }
        // Era già al massimo collegando il cavo, oppure si è già visto l'avviso.
        guard hasCharged, startPercent < limit, fullAt < limit else { return }
        guard percent >= limit || isHeldAtLimit else { return }
        fullAt = limit
        onFull?(percent)
    }

    /// Chiamata dalle impostazioni, per mostrare subito il limite giusto.
    func reloadLimit() {
        limitDate = .distantPast
        refreshLimit()
    }

    /// Rilegge il limite: si può cambiare anche mentre il Mac è in carica.
    private func refreshLimit() {
        guard !isReadingLimit, Date().timeIntervalSince(limitDate) > 15 else { return }
        isReadingLimit = true
        let plugged = isPlugged
        Task { [weak self] in
            let value = await Task.detached(priority: .utility) { ChargeLimit.read(isPlugged: plugged) }.value
            guard let self else { return }
            self.isReadingLimit = false
            self.limitDate = Date()
            guard let value else { return }
            if self.limit != value { self.limit = value }
            self.checkFull()
        }
    }

    private func flash() {
        onPlug?()
        justPlugged = true
        flashEnd?.cancel()
        flashEnd = Task { [weak self] in
            try? await Task.sleep(for: .seconds(3.4))
            if !Task.isCancelled { self?.justPlugged = false }
        }
    }
}
