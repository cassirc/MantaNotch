import SwiftUI

struct NoteItem: Codable, Identifiable, Equatable {
    var id = UUID()
    var text: String
    var color: Int
    var done = false
    var created: Date?
    var completed: Date?
}

@MainActor
final class NotesModel: ObservableObject {
    static let colors: [Color] = [.red, .orange, .yellow, .green, .teal, .purple]
    static let colorNames = [tr("Rosso", "Red"), tr("Arancione", "Orange"), tr("Giallo", "Yellow"), tr("Verde", "Green"), tr("Turchese", "Teal"), tr("Viola", "Purple")]

    @Published private(set) var items: [NoteItem] {
        didSet { Storage.save(items, to: "attivita.json") }
    }
    @Published var draft = ""
    @Published var color = 4

    init() {
        if let saved = Storage.load([NoteItem].self, from: "attivita.json") {
            items = saved
        } else {
            // Recupera ciò che era scritto nella prima versione delle note.
            let old = Storage.load([String].self, from: "note.json")?.first ?? ""
            items = old.split(separator: "\n").map { NoteItem(text: String($0), color: 4) }
        }
    }

    func addDraft() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        items.insert(NoteItem(text: text, color: color, created: Date()), at: 0)
        draft = ""
    }

    func toggle(_ item: NoteItem) {
        guard let i = items.firstIndex(where: { $0.id == item.id }) else { return }
        var changed = items[i]
        changed.done.toggle()
        changed.completed = changed.done ? Date() : nil
        items[i] = changed
    }

    /// Elimina le attività completate da più di `days` giorni; 0 = mai.
    func cleanUp(days: Int) {
        guard days > 0 else { return }
        let limit = Date().addingTimeInterval(-Double(days) * 86_400)
        let isOld: (NoteItem) -> Bool = { $0.done && ($0.completed ?? Date()) < limit }
        if items.contains(where: isOld) { items.removeAll(where: isOld) }
    }

    /// Aggiunge le attività non ancora presenti e dice quante sono.
    func merge(_ others: [NoteItem]) -> Int {
        let known = Set(items.map(\.id))
        let new = others.filter { !known.contains($0.id) }
        if !new.isEmpty { items += new }
        return new.count
    }

    var markdown: String {
        items.map { "- [\($0.done ? "x" : " ")] \($0.text)" }.joined(separator: "\n") + "\n"
    }

    func setColor(_ color: Int, of item: NoteItem) {
        guard let i = items.firstIndex(where: { $0.id == item.id }) else { return }
        items[i].color = color
    }

    func remove(_ item: NoteItem) { items.removeAll { $0.id == item.id } }
    func removeDone() { items.removeAll(where: \.done) }
}
