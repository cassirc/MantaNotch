import AppKit
import Combine
import Sparkle

/// Aggiornamenti automatici con Sparkle: legge l'elenco delle versioni su GitHub e installa solo quelle
/// firmate con la chiave di chi pubblica l'app (SUPublicEDKey in Info.plist, vedi pubblica.sh).
@MainActor
final class UpdatesModel: NSObject, ObservableObject {
    /// Versione nuova trovata, finché non la si guarda.
    @Published private(set) var available: String?
    @Published private(set) var canCheck = false
    /// Avvisa nel notch, una volta per versione.
    var onFound: @MainActor (String) -> Void = { _ in }

    private var controller: SPUStandardUpdaterController?
    private var lastAnnounced: String?

    /// Senza la chiave pubblica Sparkle non può controllare niente: la funzione resta spenta.
    let isReady = !(Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") as? String ?? "").isEmpty

    func start() {
        guard isReady, controller == nil else { return }
        let new = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: self)
        controller = new
        new.updater.publisher(for: \.canCheckForUpdates).assign(to: &$canCheck)
    }

    var isAutomatic: Bool {
        get { controller?.updater.automaticallyChecksForUpdates ?? false }
        set {
            objectWillChange.send()
            controller?.updater.automaticallyChecksForUpdates = newValue
        }
    }

    /// Apre la finestra di Sparkle, che mostra le novità e chiede se installare.
    func check() {
        NSApplication.shared.activate(ignoringOtherApps: true)
        controller?.checkForUpdates(nil)
    }

    fileprivate func found(_ version: String) {
        available = version
        guard lastAnnounced != version else { return }
        lastAnnounced = version
        onFound(version)
    }

    fileprivate func seen() { available = nil }
}

/// Un controllo automatico non apre finestre mentre si lavora: compare un avviso nel notch.
extension UpdatesModel: SPUStandardUserDriverDelegate {
    nonisolated var supportsGentleScheduledUpdateReminders: Bool { true }

    nonisolated func standardUserDriverShouldHandleShowingScheduledUpdate(
        _ update: SUAppcastItem, andInImmediateFocus immediateFocus: Bool) -> Bool { immediateFocus }

    nonisolated func standardUserDriverWillHandleShowingUpdate(
        _ handleShowingUpdate: Bool, forUpdate update: SUAppcastItem, state: SPUUserUpdateState) {
        guard !handleShowingUpdate else { return }
        let version = update.displayVersionString
        MainActor.assumeIsolated { found(version) }
    }

    nonisolated func standardUserDriverDidReceiveUserAttention(forUpdate update: SUAppcastItem) {
        MainActor.assumeIsolated { seen() }
    }

    nonisolated func standardUserDriverWillFinishUpdateSession() {
        MainActor.assumeIsolated { seen() }
    }
}
