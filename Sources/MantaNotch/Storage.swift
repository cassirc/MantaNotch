import AppKit
import Combine

/// File privati dell'app in ~/Library/Application Support/MantaNotch.
enum Storage {
    private static let folder = FileManager.default
        .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("MantaNotch")

    static func load<T: Decodable>(_ type: T.Type, from name: String) -> T? {
        let file = folder.appendingPathComponent(name)
        guard let data = try? Data(contentsOf: file) else { return nil }
        if let value = try? JSONDecoder().decode(type, from: data) { return value }
        // File rovinato: lo mette da parte invece di sovrascriverlo.
        try? FileManager.default.moveItem(at: file, to: file.appendingPathExtension("rovinato"))
        return nil
    }

    /// Salva in sottofondo poco dopo: molte modifiche ravvicinate diventano una scrittura sola.
    static func save<T: Encodable>(_ value: T, to name: String) {
        lock.lock()
        let isFirst = pending[name] == nil
        pending[name] = { write(value, to: name) }
        lock.unlock()
        if isFirst { queue.asyncAfter(deadline: .now() + 0.3) { writePending(name) } }
    }

    /// Scrive subito ciò che è in attesa. Da chiamare prima di uscire.
    static func flush() {
        queue.sync {
            lock.lock()
            let names = Array(pending.keys)
            lock.unlock()
            names.forEach(writePending)
        }
    }

    private static let queue = DispatchQueue(label: "MantaNotch.storage", qos: .utility)
    private static let lock = NSLock()
    /// L'ultima versione di ogni file, protetta da `lock`.
    private nonisolated(unsafe) static var pending: [String: () -> Void] = [:]

    private static func writePending(_ name: String) {
        lock.lock()
        let work = pending.removeValue(forKey: name)
        lock.unlock()
        work?()
    }

    private static func write<T: Encodable>(_ value: T, to name: String) {
        let file = folder.appendingPathComponent(name)
        do {
            // Cartella accessibile solo all'utente: protegge anche i file.
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            try JSONEncoder().encode(value).write(to: file, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        } catch {
            NSLog("MantaNotch: \(name) non salvato: \(error.localizedDescription)")
        }
    }
}

/// Fino alla versione 0.14 l'app si chiamava NotchLab: impostazioni e file passano al nome nuovo, una volta sola.
enum OldName {
    private static let id = "io.github.notchlab"

    static func move() {
        let defaults = UserDefaults.standard, done = "movedFromNotchLab"
        guard !defaults.bool(forKey: done) else { return }
        closeOldApp()
        let mine = Bundle.main.bundleIdentifier.flatMap { defaults.persistentDomain(forName: $0) } ?? [:]
        for (key, value) in defaults.persistentDomain(forName: id) ?? [:] where mine[key] == nil {
            defaults.set(value, forKey: key)
        }
        let files = FileManager.default
        let support = files.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let old = support.appendingPathComponent("NotchLab"), new = support.appendingPathComponent("MantaNotch")
        // Solo la nostra cartella: un'altra app potrebbe chiamarsi allo stesso modo.
        let isOurs = ["appunti2.json", "attivita.json", "timer.json", "concentrazione.json", "ripiano2.json"]
            .contains { files.fileExists(atPath: old.appendingPathComponent($0).path) }
        if isOurs, !files.fileExists(atPath: new.path) {
            do { try files.moveItem(at: old, to: new) } catch {
                NSLog("MantaNotch: dati di NotchLab non spostati: \(error.localizedDescription)")
                return   // si riprova al prossimo avvio
            }
        }
        defaults.set(true, forKey: done)
    }

    /// Chiudendosi la vecchia app salva: si aspetta che abbia finito.
    private static func closeOldApp() {
        let apps = NSRunningApplication.runningApplications(withBundleIdentifier: id)
        apps.forEach { $0.terminate() }
        for _ in 0..<40 where apps.contains(where: { kill($0.processIdentifier, 0) == 0 }) { usleep(75_000) }
    }
}

/// Stato locale di una vista. Sostituisce @State, che negli SDK recenti
/// richiede Xcode completo e non si compila con i soli Command Line Tools.
final class Local<Value>: ObservableObject {
    @Published var value: Value
    init(_ value: Value) { self.value = value }
}
