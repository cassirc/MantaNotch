import SwiftUI
import AppKit

@MainActor
final class ShelfModel: ObservableObject {
    /// File, cartelle e link. Dei file si tiene solo il riferimento: non vengono copiati né spostati.
    @Published private(set) var files: [URL] = [] {
        didSet { Storage.save(files.compactMap { SavedItem($0) }, to: "ripiano2.json") }
    }

    /// I segnalibri ritrovano i file anche se vengono rinominati o spostati.
    private struct SavedItem: Codable {
        var bookmark: Data?
        var link: String?

        init?(_ url: URL) {
            if url.isFileURL {
                guard let data = try? url.bookmarkData() else { return nil }
                bookmark = data
            } else {
                link = url.absoluteString
            }
        }

        init(bookmark: Data) { self.bookmark = bookmark }

        var url: URL? {
            if let link { return URL(string: link) }
            guard let bookmark else { return nil }
            var stale = false
            return try? URL(resolvingBookmarkData: bookmark, options: [.withoutUI, .withoutMounting],
                            relativeTo: nil, bookmarkDataIsStale: &stale)
        }
    }

    init() {
        let saved = Storage.load([SavedItem].self, from: "ripiano2.json")
            ?? (Storage.load([Data].self, from: "ripiano.json") ?? []).map { SavedItem(bookmark: $0) }
        files = saved.compactMap(\.url)
    }

    nonisolated private static func isAllowed(_ url: URL) -> Bool {
        url.isFileURL || ["http", "https"].contains(url.scheme?.lowercased() ?? "")
    }

    func add(_ urls: [URL]) {
        for url in urls where Self.isAllowed(url) && !files.contains(url) { files.append(url) }
    }
    func remove(_ url: URL) { files.removeAll { $0 == url } }
    func clear() { files.removeAll() }

    /// Apre la finestra AirDrop di macOS, dove si sceglie il destinatario.
    func airDrop(_ urls: [URL]) {
        let items = urls.filter(Self.isAllowed)
        guard !items.isEmpty, let service = NSSharingService(named: .sendViaAirDrop),
              service.canPerform(withItems: items) else { return }
        NSApplication.shared.activate(ignoringOtherApps: true)
        service.perform(withItems: items)
    }
}
