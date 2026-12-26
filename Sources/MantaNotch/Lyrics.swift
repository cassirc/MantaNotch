import Foundation
import Combine
import NaturalLanguage

struct LyricLine: Identifiable, Equatable, Sendable {
    let id: Int
    let time: TimeInterval
    let text: String
}

extension [LyricLine] {
    /// Ultima riga già iniziata; -1 prima della prima.
    func current(at time: TimeInterval) -> Int {
        (firstIndex { $0.time > time + 0.2 } ?? count) - 1
    }
}

/// Cerca i testi su lrclib.net, un archivio libero. Invia titolo, artista e durata,
/// e solo con i testi accesi e una pagina con la musica aperta. I testi non vengono salvati sul disco.
@MainActor
final class LyricsModel: ObservableObject {
    enum Content: Equatable, Sendable {
        case idle, loading, instrumental, missing, failed
        case synced([LyricLine])
        case plain(String)
    }

    @Published private(set) var content = Content.idle
    private var cache: [String: Content] = [:]
    /// Quando una canzone è risultata senza testo: per un po' non si cerca di nuovo.
    private var missing: [String: Date] = [:]

    /// Da dove viene ogni testo mostrato, per poterlo scartare.
    private var choices: [String: Choice] = [:]
    private static let rejectedKey = "wrongLyrics"

    /// Vero se c'è un testo da leggere; nil mentre si cerca.
    var hasText: Bool? {
        switch content {
        case .synced, .plain: return true
        case .loading: return nil
        case .idle, .instrumental, .missing, .failed: return false
        }
    }

    func load(title: String, artist: String, duration: TimeInterval) async {
        guard !title.isEmpty else {
            content = .idle
            return
        }
        let key = "\(title)\n\(artist)\n\(Int(duration))"
        if let known = cache[key] {
            content = known
            return
        }
        if let date = missing[key], Date().timeIntervalSince(date) < 1800 {
            content = .missing
            return
        }
        content = .loading
        let rejected = Set(UserDefaults.standard.array(forKey: Self.rejectedKey) as? [Int] ?? [])
        var choice = await Self.fetch(title: title, artist: artist, duration: duration, rejected: rejected)
        if choice.content == .failed, !Task.isCancelled {
            // Il servizio è gratuito e a volte occupato: un secondo tentativo spesso basta.
            try? await Task.sleep(for: .seconds(1.5))
            if !Task.isCancelled { choice = await Self.fetch(title: title, artist: artist, duration: duration, rejected: rejected) }
        }
        guard !Task.isCancelled else { return }   // la canzone è già cambiata
        let result = choice.content
        choices[key] = choice
        // Gli esiti negativi non si ricordano a lungo: più tardi il testo potrebbe esserci.
        if result == .missing { missing[key] = Date() } else if result != .failed { cache[key] = result }
        content = result
    }

    // MARK: Sincronia

    private static let shiftsKey = "lyricShifts"
    /// Correzioni fatte a mano, in secondi, per canzone: positive se il testo va anticipato.
    @Published private var shifts = UserDefaults.standard.dictionary(forKey: LyricsModel.shiftsKey) as? [String: Double] ?? [:]

    func shift(title: String, artist: String) -> Double { shifts["\(title)\n\(artist)"] ?? 0 }

    /// Con nil torna ai tempi originali.
    func move(by seconds: Double?, title: String, artist: String) {
        let key = "\(title)\n\(artist)"
        let new = seconds.map { (shifts[key] ?? 0) + $0 } ?? 0
        shifts[key] = abs(new) < 0.1 ? nil : new
        UserDefaults.standard.set(shifts, forKey: Self.shiftsKey)
    }

    /// Il testo mostrato è di un'altra canzone: lo scarta per sempre, insieme alle copie uguali, e ne cerca un altro.
    func reject(title: String, artist: String, duration: TimeInterval) async {
        let key = "\(title)\n\(artist)\n\(Int(duration))"
        guard let choice = choices[key], let wrong = choice.record else { return }
        let copies = choice.pool.filter { Self.likeness($0, wrong) > 0.5 }.compactMap(\.id) + [wrong.id].compactMap { $0 }
        let known = UserDefaults.standard.array(forKey: Self.rejectedKey) as? [Int] ?? []
        UserDefaults.standard.set(Array(Set(known + copies)), forKey: Self.rejectedKey)
        cache[key] = nil
        choices[key] = nil
        await load(title: title, artist: artist, duration: duration)
    }

    private struct Record: Decodable, Sendable {
        var id: Int?
        var trackName: String?
        var duration: Double?
        var instrumental: Bool?
        var plainLyrics: String?
        var syncedLyrics: String?
    }

    /// Risultati di una richiesta; `isDown` se il servizio non ha risposto.
    private struct Answer: Sendable {
        var records: [Record] = []
        var isDown = false
    }

    /// Testo scelto, e tutti quelli tra cui si è scelto.
    private struct Choice: Sendable {
        var content: Content
        var record: Record?
        var pool: [Record] = []
    }

    nonisolated private static func fetch(title: String, artist: String, duration: TimeInterval, rejected: Set<Int>) async -> Choice {
        let short = clean(title)
        // La ricerca esatta a volte è molto lenta: parte subito, ma si aspetta solo se serve.
        async let exactAnswer = exact(title: title, artist: artist, duration: duration)
        // Con il titolo intero e con quello accorciato: sotto il secondo finiscono anche versioni diverse.
        async let fullAnswer = search(short == title ? [:] : ["track_name": title, "artist_name": artist])
        let found = await search(["track_name": short, "artist_name": artist])
        let full = await fullAnswer
        var pool = merge(full.records + found.records, rejected)
        if let best = synced(in: pool, title, duration) { return Choice(content: best.content, record: best.record, pool: pool) }

        let one = await exactAnswer
        pool = merge(pool + one.records, rejected)
        if let best = synced(in: pool, title, duration) { return Choice(content: best.content, record: best.record, pool: pool) }

        // Ultima ricerca, più libera: titolo e artista possono essere scritti in modo diverso.
        let loose = await search(["q": "\(short) \(artist)"])
        pool = merge(pool + loose.records.filter { record in
            guard let name = record.trackName else { return false }
            return clean(name).localizedCaseInsensitiveContains(short) || short.localizedCaseInsensitiveContains(clean(name))
        }, rejected)
        if let best = synced(in: pool, title, duration) { return Choice(content: best.content, record: best.record, pool: pool) }

        for record in sorted(pool, title, duration) {
            if let text = content(of: record, timed: false) { return Choice(content: text, record: record, pool: pool) }
        }
        return Choice(content: found.isDown && one.isDown && loose.isDown ? .failed : .missing)
    }

    /// Senza doppioni e senza i testi segnalati come sbagliati.
    nonisolated private static func merge(_ records: [Record], _ rejected: Set<Int>) -> [Record] {
        var seen = rejected
        return records.filter { record in record.id.map { seen.insert($0).inserted } ?? true }
    }

    /// I tempi valgono solo se la durata è la stessa.
    nonisolated private static func synced(in records: [Record], _ title: String, _ duration: TimeInterval) -> (content: Content, record: Record)? {
        let close = records.filter { $0.syncedLyrics?.isEmpty == false && abs(($0.duration ?? 0) - duration) <= 3 }
        let ranked = sorted(close, title, duration)
        guard let best = ranked.first(where: { content(of: $0, timed: true) != nil }) else { return nil }
        let record = agreed(best, ranked)
        guard let chosen = content(of: record, timed: true) else { return nil }
        return (content: chosen, record: record)
    }

    /// Una copia dello stesso testo, e di quanto è spostata rispetto alla prima.
    private struct Copy {
        let record: Record
        let shift: Double
    }

    /// Tra le copie dello stesso testo sceglie quella con i tempi più condivisi: una sola fuori sincrono viene scartata.
    nonisolated private static func agreed(_ best: Record, _ records: [Record]) -> Record {
        let copies = records.prefix(12).filter { $0.syncedLyrics != nil && likeness($0, best) > 0.6 }
        guard copies.count > 2 else { return best }
        var start: [String: TimeInterval] = [:]
        for line in parse(best.syncedLyrics ?? "") where start[plain(line.text)] == nil { start[plain(line.text)] = line.time }
        // Di quanto ogni copia è avanti o indietro rispetto alla prima.
        let shifts: [Copy] = copies.compactMap { copy -> Copy? in
            var seen: Set<String> = [], gaps: [Double] = []
            for line in parse(copy.syncedLyrics ?? "") {
                let key = plain(line.text)
                if !key.isEmpty, seen.insert(key).inserted, let time = start[key] { gaps.append(line.time - time) }
            }
            return gaps.count < 4 ? nil : Copy(record: copy, shift: median(gaps))
        }
        guard shifts.count > 2 else { return best }
        let common = median(shifts.map(\.shift))
        guard abs(common) > 0.4 else { return best }   // la prima va già bene
        return shifts.min { abs($0.shift - common) < abs($1.shift - common) }?.record ?? best
    }

    nonisolated private static func median(_ values: [Double]) -> Double {
        let list = values.sorted()
        return list.isEmpty ? 0 : list[list.count / 2]
    }

    // MARK: Scelta

    /// Dal più credibile. Chiunque può caricare un testo nell'archivio, quindi capitano traduzioni e canzoni sbagliate.
    nonisolated private static func sorted(_ records: [Record], _ title: String, _ duration: TimeInterval) -> [Record] {
        guard records.count > 1 else { return records }
        let wanted = plain(title), short = plain(clean(title))
        let titleLanguage = language(of: clean(title), atLeast: 0.5)
        let languages = records.map { language(of: words(of: $0), atLeast: 0.5) }
        return zip(records, languages).map { record, language -> (record: Record, score: Double) in
            var score = 0.0
            // Stesso titolo, comprese aggiunte come "Live" o "Remix".
            if plain(record.trackName ?? "") == wanted { score += 2 }
            // Di solito il titolo si canta.
            if !short.isEmpty, plain(words(of: record)).contains(short) { score += 2 }
            // La lingua del titolo e quella più comune tra i risultati. La seconda conta un po' di più:
            // tante canzoni hanno il titolo in inglese e il testo in un'altra lingua.
            if let language, language == titleLanguage { score += 1 }
            if let language { score += 1.5 * Double(languages.filter { $0 == language }.count) / Double(records.count) }
            score -= min(3, abs((record.duration ?? 0) - duration)) / 6
            return (record, score)
        }
        .sorted { $0.score > $1.score }
        .map(\.record)
    }

    nonisolated private static func language(of text: String, atLeast confidence: Double) -> NLLanguage? {
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(String(text.prefix(800)))
        guard let best = recognizer.languageHypotheses(withMaximum: 1).first, best.value >= confidence else { return nil }
        return best.key
    }

    /// Il testo senza i tempi.
    nonisolated private static func words(of record: Record) -> String {
        if let text = record.plainLyrics, !text.isEmpty { return text }
        return (record.syncedLyrics ?? "").replacingOccurrences(of: "\\[[^\\]]*\\]", with: "", options: .regularExpression)
    }

    /// Solo lettere minuscole e numeri, per confrontare senza badare ad accenti e punteggiatura.
    nonisolated private static func plain(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }.joined(separator: " ")
    }

    /// Quanto due testi si somigliano, da 0 a 1.
    nonisolated private static func likeness(_ a: Record, _ b: Record) -> Double {
        let first = Set(plain(words(of: a)).split(separator: " ")), second = Set(plain(words(of: b)).split(separator: " "))
        let all = first.union(second).count
        return all == 0 ? 0 : Double(first.intersection(second).count) / Double(all)
    }

    nonisolated private static func exact(title: String, artist: String, duration: TimeInterval) async -> Answer {
        var query = ["track_name": title, "artist_name": artist]
        if duration >= 1, duration <= 3600 { query["duration"] = "\(Int(duration.rounded()))" }
        do {
            guard let data = try await request("get", query) else { return Answer() }
            return Answer(records: [try JSONDecoder().decode(Record.self, from: data)])
        } catch {
            return Answer(isDown: true)
        }
    }

    nonisolated private static func search(_ query: [String: String]) async -> Answer {
        guard !query.isEmpty else { return Answer() }
        do {
            guard let data = try await request("search", query) else { return Answer() }
            return Answer(records: try JSONDecoder().decode([Record].self, from: data))
        } catch {
            return Answer(isDown: true)
        }
    }

    /// Toglie le aggiunte come "- Remastered 2011", "(feat. …)" e "[Live]".
    nonisolated private static func clean(_ title: String) -> String {
        var text = title.components(separatedBy: " - ").first ?? title
        text = text.replacingOccurrences(of: "\\s+[(\\[][^)\\]]*[)\\]]", with: "", options: .regularExpression)
        text = text.trimmingCharacters(in: .whitespaces)
        return text.isEmpty ? title : text
    }

    /// nil quando il servizio non trova la canzone.
    nonisolated private static func request(_ path: String, _ query: [String: String]) async throws -> Data? {
        var parts = URLComponents(string: "https://lrclib.net/api/\(path)")!
        parts.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) }
        // Il "+" nei titoli verrebbe letto come spazio.
        parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        guard let url = parts.url else { throw URLError(.badURL) }
        var request = URLRequest(url: url, timeoutInterval: 10)
        request.setValue("MantaNotch \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "")", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 404 { return nil }
        guard status == 200 else { throw URLError(.badServerResponse) }
        return data
    }

    nonisolated private static func content(of record: Record, timed: Bool) -> Content? {
        if record.instrumental == true { return .instrumental }
        if timed, let text = record.syncedLyrics {
            let lines = parse(text)
            if !lines.isEmpty { return .synced(lines) }
        }
        if let text = record.plainLyrics, !text.isEmpty { return .plain(text) }
        return nil
    }

    /// Formato LRC: "[mm:ss.cc] testo", anche con più tempi sulla stessa riga.
    nonisolated private static func parse(_ text: String) -> [LyricLine] {
        var found: [(time: TimeInterval, text: String)] = []
        // Correzione scritta nel file, in millesimi: se positiva il testo va anticipato.
        var advance = 0.0
        for raw in text.split(whereSeparator: \.isNewline) {
            var rest = raw
            var times: [TimeInterval] = []
            while rest.first == "[", let close = rest.firstIndex(of: "]") {
                let tag = rest[rest.index(after: rest.startIndex)..<close].split(separator: ":")
                if tag.count == 2, tag[0].lowercased() == "offset" { advance = (Double(tag[1].trimmingCharacters(in: .whitespaces)) ?? 0) / 1000 }
                if tag.count == 2, let minutes = Double(tag[0]), let seconds = Double(tag[1]) {
                    times.append(minutes * 60 + seconds)
                }
                rest = rest[rest.index(after: close)...]
            }
            let line = rest.trimmingCharacters(in: .whitespaces)
            for time in times { found.append((time, line.isEmpty ? "♪" : line)) }
        }
        return found.sorted { $0.time < $1.time }.enumerated().map {
            LyricLine(id: $0.offset, time: max(0, $0.element.time - advance), text: $0.element.text)
        }
    }
}
