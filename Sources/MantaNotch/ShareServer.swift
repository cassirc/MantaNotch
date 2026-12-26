import Foundation
import Network
import UniformTypeIdentifiers

/// Cosa si può scaricare dal link.
struct ShareItem: Sendable {
    enum Source: Sendable { case file(URL), link(URL) }
    var name: String
    var size: Int64
    var source: Source

    /// Prepara gli elementi; le cartelle diventano un file zip dentro `temporary`.
    static func collect(_ urls: [URL], temporary: URL) throws -> [ShareItem] {
        var items: [ShareItem] = []
        for url in urls {
            guard url.isFileURL else {
                items.append(ShareItem(name: url.absoluteString, size: 0, source: .link(url)))
                continue
            }
            var file = url
            var isFolder: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isFolder) else { continue }
            if isFolder.boolValue {
                // Una sottocartella per ciascuna: due cartelle possono avere lo stesso nome.
                let place = temporary.appendingPathComponent(UUID().uuidString)
                try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true,
                                                        attributes: [.posixPermissions: 0o700])
                file = place.appendingPathComponent(url.lastPathComponent + ".zip")
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
                process.arguments = ["-c", "-k", "--keepParent", url.path, file.path]
                process.standardError = FileHandle.nullDevice
                try process.run()
                process.waitUntilExit()
                guard process.terminationStatus == 0 else { throw CocoaError(.fileWriteUnknown) }
            }
            let size = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            items.append(ShareItem(name: file.lastPathComponent, size: Int64(size), source: .file(file)))
        }
        return items
    }
}

/// Piccolo server web che offre solo gli elementi scelti, a chi conosce l'indirizzo segreto.
final class ShareServer: @unchecked Sendable {
    enum Event: Sendable { case opened, downloaded }

    private let items: [ShareItem]
    private let sender: String
    private let token: String
    private let onEvent: @Sendable (Event) -> Void
    private let queue = DispatchQueue(label: "MantaNotch.share")
    private var listener: NWListener?
    private var connections: [ObjectIdentifier: NWConnection] = [:]   // usate solo su `queue`

    init(items: [ShareItem], sender: String, onEvent: @escaping @Sendable (Event) -> Void) {
        self.items = items
        self.sender = sender
        self.onEvent = onEvent
        // 128 bit casuali: l'indirizzo non si può indovinare.
        token = (0..<16).map { _ in String(format: "%02x", UInt8.random(in: .min ... .max)) }.joined()
    }

    /// Avvia il server e restituisce l'indirizzo da aprire.
    func start(host: String) async throws -> URL {
        let parameters = NWParameters.tcp
        (parameters.defaultProtocolStack.internetProtocol as? NWProtocolIP.Options)?.version = .v4
        let listener = try NWListener(using: parameters)
        self.listener = listener
        listener.newConnectionHandler = { [weak self] in self?.accept($0) }
        let port: UInt16 = try await withCheckedThrowingContinuation { continuation in
            let once = Once()
            listener.stateUpdateHandler = { [weak listener] state in
                switch state {
                case .ready:
                    if once.claim() { continuation.resume(returning: listener?.port?.rawValue ?? 0) }
                case .failed(let error):
                    if once.claim() { continuation.resume(throwing: error) }
                case .cancelled:
                    if once.claim() { continuation.resume(throwing: CancellationError()) }
                default: break
                }
            }
            listener.start(queue: queue)
        }
        guard port != 0, let url = URL(string: "http://\(host):\(port)/\(token)") else { throw URLError(.badURL) }
        return url
    }

    func stop() {
        listener?.cancel()
        listener = nil
        queue.async {
            self.connections.values.forEach { $0.cancel() }
            self.connections = [:]
        }
    }

    // MARK: Richieste

    private func accept(_ connection: NWConnection) {
        guard connections.count < 32 else { return connection.cancel() }
        let id = ObjectIdentifier(connection)
        connections[id] = connection
        connection.stateUpdateHandler = { [weak self] state in
            switch state {
            case .failed: connection.cancel()
            case .cancelled:
                self?.connections[id] = nil
                connection.stateUpdateHandler = nil
            default: break
            }
        }
        connection.start(queue: queue)
        // Chi si collega e non chiede nulla viene chiuso.
        let timeout = DispatchWorkItem { connection.cancel() }
        queue.asyncAfter(deadline: .now() + 15, execute: timeout)
        receive(connection, Data(), timeout)
    }

    private func receive(_ connection: NWConnection, _ buffer: Data, _ timeout: DispatchWorkItem) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 8_192) { [weak self] data, _, isDone, error in
            guard let self else { return connection.cancel() }
            let all = buffer + (data ?? Data())
            if let end = all.range(of: Data("\r\n\r\n".utf8)) {
                timeout.cancel()
                let head = String(decoding: all[..<end.lowerBound], as: UTF8.self)
                self.answer(connection, head.components(separatedBy: "\r\n"))
            } else if isDone || error != nil || all.count > 16_384 {
                connection.cancel()
            } else {
                self.receive(connection, all, timeout)
            }
        }
    }

    /// La pagina è nella lingua di chi scarica, che può essere diversa da quella del Mac.
    private func answer(_ connection: NWConnection, _ lines: [String]) {
        let parts = lines[0].split(separator: " ")
        let language = lines.first { $0.lowercased().hasPrefix("accept-language:") }?
            .dropFirst("accept-language:".count).trimmingCharacters(in: .whitespaces).lowercased()
        let inItalian = language.map { $0.hasPrefix("it") } ?? isItalian
        guard parts.count >= 2, parts[0] == "GET" || parts[0] == "HEAD" else {
            return send(connection, "405 Method Not Allowed", "text/plain", Data(), headOnly: false)
        }
        let headOnly = parts[0] == "HEAD"
        let path = parts[1].split(separator: "?", omittingEmptySubsequences: false)[0].split(separator: "/")
        guard path.first.map(String.init) == token else {
            return send(connection, "404 Not Found", "text/plain; charset=utf-8", Data((inItalian ? "Non trovato" : "Not found").utf8), headOnly: headOnly)
        }
        if path.count == 1 {
            if !headOnly { onEvent(.opened) }
            return send(connection, "200 OK", "text/html; charset=utf-8", Data(page(inItalian: inItalian).utf8), headOnly: headOnly)
        }
        guard path.count == 2, let index = Int(path[1]), items.indices.contains(index),
              case .file(let url) = items[index].source else {
            return send(connection, "404 Not Found", "text/plain; charset=utf-8", Data((inItalian ? "Non trovato" : "Not found").utf8), headOnly: headOnly)
        }
        sendFile(connection, items[index], url, headOnly: headOnly)
    }

    private func header(_ status: String, _ type: String, _ length: Int64, extra: String = "") -> Data {
        Data(("HTTP/1.1 \(status)\r\nContent-Type: \(type)\r\nContent-Length: \(length)\r\n"
            + "Connection: close\r\nCache-Control: no-store\r\nX-Content-Type-Options: nosniff\r\n"
            + "Referrer-Policy: no-referrer\r\nContent-Security-Policy: default-src 'none'; style-src 'unsafe-inline'\r\n"
            + extra + "\r\n").utf8)
    }

    private func send(_ connection: NWConnection, _ status: String, _ type: String, _ body: Data, headOnly: Bool) {
        let data = header(status, type, Int64(body.count)) + (headOnly ? Data() : body)
        connection.send(content: data, contentContext: .finalMessage, isComplete: true,
                        completion: .contentProcessed { _ in connection.cancel() })
    }

    private func sendFile(_ connection: NWConnection, _ item: ShareItem, _ url: URL, headOnly: Bool) {
        guard let file = try? FileHandle(forReadingFrom: url), let size = try? file.seekToEnd(),
              (try? file.seek(toOffset: 0)) != nil else {
            return send(connection, "404 Not Found", "text/plain; charset=utf-8", Data(tr("File non disponibile", "File not available").utf8), headOnly: headOnly)
        }
        let type = UTType(filenameExtension: url.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
        let safe = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._")
        let name = item.name.addingPercentEncoding(withAllowedCharacters: safe) ?? "file"
        let head = header("200 OK", type, Int64(size), extra: "Content-Disposition: attachment; filename*=UTF-8''\(name)\r\n")
        connection.send(content: head, completion: .contentProcessed { [weak self] error in
            guard let self, error == nil, !headOnly else { return connection.cancel() }
            self.sendNext(connection, file, remaining: size)
        })
    }

    /// Un pezzo alla volta, così anche i file enormi non riempiono la memoria.
    private func sendNext(_ connection: NWConnection, _ file: FileHandle, remaining: UInt64) {
        guard remaining > 0 else {
            onEvent(.downloaded)
            connection.send(content: nil, contentContext: .finalMessage, isComplete: true,
                            completion: .contentProcessed { _ in connection.cancel() })
            return
        }
        guard let chunk = try? file.read(upToCount: Int(min(remaining, 262_144))), !chunk.isEmpty else {
            return connection.cancel()   // il file è cambiato durante l'invio
        }
        connection.send(content: chunk, completion: .contentProcessed { [weak self] error in
            guard let self, error == nil else { return connection.cancel() }
            self.sendNext(connection, file, remaining: remaining - UInt64(chunk.count))
        })
    }

    // MARK: Pagina

    private func page(inItalian: Bool) -> String {
        let rows = items.enumerated().map { index, item -> String in
            switch item.source {
            case .file:
                let size = ByteCountFormatter.string(fromByteCount: item.size, countStyle: .file)
                return "<li><div><b>\(Self.escape(item.name))</b><span>\(Self.escape(size))</span></div>"
                    + "<a href=\"/\(token)/\(index)\">\(inItalian ? "Scarica" : "Download")</a></li>"
            case .link(let url):
                return "<li><div><b>\(Self.escape(item.name))</b><span>Link</span></div>"
                    + "<a href=\"\(Self.escape(url.absoluteString))\" rel=\"noreferrer\">\(inItalian ? "Apri" : "Open")</a></li>"
            }
        }.joined()
        return """
        <!DOCTYPE html><html lang="\(inItalian ? "it" : "en")"><head><meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1"><title>MantaNotch</title><style>
        *{box-sizing:border-box}body{margin:0;min-height:100vh;background:#000;color:#fff;font:16px/1.4 system-ui,sans-serif;padding:32px 20px}
        main{max-width:520px;margin:auto}h1{font-size:24px;margin:0 0 4px;overflow-wrap:anywhere}p{color:#9a9a9f;margin:0 0 24px}
        ul{list-style:none;margin:0;padding:0}li{display:flex;gap:16px;align-items:center;justify-content:space-between;padding:16px;margin-bottom:10px;background:#1a1a1c;border-radius:16px}
        div{min-width:0}b{display:block;font-weight:600;overflow-wrap:anywhere}span{color:#9a9a9f;font-size:14px}
        a{flex:none;background:#fff;color:#000;text-decoration:none;font-weight:600;padding:11px 18px;border-radius:99px}a:focus-visible{outline:3px solid #8a8a90;outline-offset:3px}
        </style></head><body><main><h1>\(Self.escape(sender))</h1><p>\(inItalian ? "ti sta inviando:" : "is sending you:")</p><ul>\(rows)</ul></main></body></html>
        """
    }

    private static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }

    /// Una sola risposta anche se lo stato cambia più volte.
    private final class Once: @unchecked Sendable {
        private let lock = NSLock()
        private var used = false
        func claim() -> Bool {
            lock.withLock {
                defer { used = true }
                return !used
            }
        }
    }
}
