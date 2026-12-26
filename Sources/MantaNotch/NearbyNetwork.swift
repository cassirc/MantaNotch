import SystemConfiguration
import Foundation
import CryptoKit
import Network
import Security
import UniformTypeIdentifiers

// Parte di rete di LocalSend (protocollo v2, github.com/localsend/protocol).
// MantaNotch invia soltanto: chi riceve usa l'app LocalSend.

/// Come un dispositivo si presenta agli altri.
struct NearbyInfo: Codable, Sendable {
    var alias: String
    var version = "2.0"
    var deviceModel: String?
    var deviceType: String?
    var fingerprint: String?
    var port: Int?
    var `protocol`: String?
    var download: Bool?
    var announce: Bool?
}

struct NearbyDevice: Identifiable, Equatable, Sendable {
    /// Impronta del certificato: identifica il dispositivo.
    let id: String
    var name: String
    var model: String?
    var type: String?
    var host: String
    var port: Int
    var isSecure: Bool

    init?(_ info: NearbyInfo, host: String) {
        guard let id = info.fingerprint, !id.isEmpty else { return nil }
        let port = info.port ?? 53317
        guard (1...65535).contains(port) else { return nil }
        self.id = id.uppercased()
        name = String(info.alias.prefix(60))
        model = info.deviceModel
        type = info.deviceType?.lowercased()
        self.host = host
        self.port = port
        isSecure = (info.protocol ?? "https").lowercased() != "http"
    }

    var icon: String {
        if type == "mobile" { return "iphone" }
        let model = (model ?? "").lowercased()
        if model.contains("windows") { return "pc" }
        if model.contains("mac") { return "laptopcomputer" }
        return "desktopcomputer"
    }

    func url(_ path: String, _ query: [String: String] = [:]) -> URL? {
        var parts = URLComponents()
        parts.scheme = isSecure ? "https" : "http"
        parts.host = host
        parts.port = port
        parts.path = "/api/localsend/v2/\(path)"
        if !query.isEmpty { parts.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) } }
        return parts.url
    }
}

enum NearbyError: LocalizedError {
    case identity, declined, busy, pin, untrusted, server(Int), nothing

    var errorDescription: String? {
        switch self {
        case .identity: return tr("Certificato non creato", "Certificate not created")
        case .declined: return tr("Rifiutato", "Declined")
        case .busy: return tr("Occupato, riprova", "Busy, try again")
        case .pin: return tr("Chiede un PIN", "Requires a PIN")
        case .untrusted: return tr("Identità non sicura", "Unverified identity")
        case .server(let code): return tr("Errore \(code)", "Error \(code)")
        case .nothing: return tr("Niente da inviare", "Nothing to send")
        }
    }
}

// MARK: - Certificato

/// Le versioni recenti di LocalSend accettano solo chi presenta un certificato.
struct NearbyIdentity: @unchecked Sendable {
    let identity: SecIdentity
    let fingerprint: String

    private struct Saved: Codable {
        var p12: Data
        var password: String
    }

    /// Riusa il certificato salvato oppure ne crea uno. Da chiamare fuori dal thread principale.
    static func load() throws -> NearbyIdentity {
        if let saved = Storage.load(Saved.self, from: "certificato.json"), let found = open(saved) { return found }
        let saved = try create()
        guard let made = open(saved) else { throw NearbyError.identity }
        Storage.save(saved, to: "certificato.json")
        return made
    }

    private static func open(_ saved: Saved) -> NearbyIdentity? {
        var options: [String: Any] = [kSecImportExportPassphrase as String: saved.password]
        if #available(macOS 15.0, *) { options[kSecImportToMemoryOnly as String] = true }
        var items: CFArray?
        guard SecPKCS12Import(saved.p12 as CFData, options as CFDictionary, &items) == errSecSuccess,
              let first = (items as? [[String: Any]])?.first,
              let value = first[kSecImportItemIdentity as String] else { return nil }
        let identity = value as! SecIdentity
        var certificate: SecCertificate?
        guard SecIdentityCopyCertificate(identity, &certificate) == errSecSuccess, let certificate else { return nil }
        return NearbyIdentity(identity: identity, fingerprint: fingerprint(of: certificate))
    }

    static func fingerprint(of certificate: SecCertificate) -> String {
        SHA256.hash(data: SecCertificateCopyData(certificate) as Data).map { String(format: "%02X", $0) }.joined()
    }

    private static func create() throws -> Saved {
        let files = FileManager.default
        let folder = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try files.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { try? files.removeItem(at: folder) }
        let password = UUID().uuidString
        try openssl(["req", "-x509", "-newkey", "rsa:2048", "-nodes", "-sha256", "-days", "3650",
                     "-subj", "/CN=MantaNotch", "-keyout", "key.pem", "-out", "cert.pem"], in: folder, password)
        try openssl(["pkcs12", "-export", "-inkey", "key.pem", "-in", "cert.pem", "-out", "id.p12",
                     "-passout", "env:MANTANOTCH_P12"], in: folder, password)
        return Saved(p12: try Data(contentsOf: folder.appendingPathComponent("id.p12")), password: password)
    }

    private static func openssl(_ arguments: [String], in folder: URL, _ password: String) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/openssl")
        process.arguments = arguments
        process.currentDirectoryURL = folder
        process.environment = ["MANTANOTCH_P12": password, "PATH": "/usr/bin:/bin"]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw NearbyError.identity }
    }
}

/// Presenta il nostro certificato e controlla quello dell'altro dispositivo.
final class NearbyDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let identity: NearbyIdentity
    /// Impronta attesa; nil durante la ricerca, quando non la si conosce ancora.
    private let expected: String?
    private let onProgress: (@Sendable (Int64) -> Void)?
    private let lock = NSLock()
    private var seen: [String: String] = [:]
    private var refused = false

    init(_ identity: NearbyIdentity, expected: String?, onProgress: (@Sendable (Int64) -> Void)? = nil) {
        self.identity = identity
        self.expected = expected
        self.onProgress = onProgress
    }

    func fingerprint(for host: String) -> String? { lock.withLock { seen[host] } }
    var wasRefused: Bool { lock.withLock { refused } }

    private func answer(_ challenge: URLAuthenticationChallenge) -> (URLSession.AuthChallengeDisposition, URLCredential?) {
        let space = challenge.protectionSpace
        switch space.authenticationMethod {
        case NSURLAuthenticationMethodClientCertificate:
            return (.useCredential, URLCredential(identity: identity.identity, certificates: nil, persistence: .forSession))
        case NSURLAuthenticationMethodServerTrust:
            // I certificati sono fatti in casa: conta l'impronta, non chi li ha firmati.
            guard let trust = space.serverTrust,
                  let leaf = (SecTrustCopyCertificateChain(trust) as? [SecCertificate])?.first else {
                return (.cancelAuthenticationChallenge, nil)
            }
            let print = NearbyIdentity.fingerprint(of: leaf)
            let isGood = expected == nil || expected == print
            lock.withLock {
                seen[space.host] = print
                if !isGood { refused = true }
            }
            return isGood ? (.useCredential, URLCredential(trust: trust)) : (.cancelAuthenticationChallenge, nil)
        default:
            return (.performDefaultHandling, nil)
        }
    }

    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping @Sendable (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        let (disposition, credential) = answer(challenge)
        completionHandler(disposition, credential)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping @Sendable (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        let (disposition, credential) = answer(challenge)
        completionHandler(disposition, credential)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didSendBodyData bytesSent: Int64,
                    totalBytesSent: Int64, totalBytesExpectedToSend: Int64) {
        onProgress?(totalBytesSent)
    }
}

// MARK: - Ricerca

/// Si annuncia sulla rete locale; i dispositivi rispondono al piccolo server aperto qui.
final class NearbyDiscovery: @unchecked Sendable {
    private let info: NearbyInfo
    private let identity: NearbyIdentity
    private let onFound: @Sendable (NearbyDevice) -> Void
    private let queue = DispatchQueue(label: "MantaNotch.nearby")
    private var listener: NWListener?
    private var port: Int?   // usata solo su `queue`

    init(alias: String, identity: NearbyIdentity, onFound: @escaping @Sendable (NearbyDevice) -> Void) {
        info = NearbyInfo(alias: alias, deviceModel: "macOS", deviceType: "desktop",
                          fingerprint: identity.fingerprint, protocol: "http", download: false)
        self.identity = identity
        self.onFound = onFound
    }

    func start() throws {
        let parameters = NWParameters.tcp
        (parameters.defaultProtocolStack.internetProtocol as? NWProtocolIP.Options)?.version = .v4
        let listener = try NWListener(using: parameters)
        listener.newConnectionHandler = { [weak self] in self?.accept($0) }
        listener.stateUpdateHandler = { [weak self, weak listener] state in
            guard case .ready = state, let self, let number = listener?.port?.rawValue else { return }
            self.port = Int(number)
            self.sendAnnouncement()
        }
        listener.start(queue: queue)
        self.listener = listener
    }

    func stop() {
        listener?.cancel()
        listener = nil
    }

    func announce() { queue.async { self.sendAnnouncement() } }

    private func sendAnnouncement() {
        guard let port else { return }
        var message = info
        message.port = port
        message.announce = true
        guard let data = try? JSONEncoder().encode(message) else { return }
        for address in Self.addresses() {
            let fd = socket(AF_INET, SOCK_DGRAM, 0)
            guard fd >= 0 else { continue }
            defer { close(fd) }
            var interface = in_addr()
            var target = sockaddr_in()
            target.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            target.sin_family = sa_family_t(AF_INET)
            target.sin_port = UInt16(53317).bigEndian
            guard inet_pton(AF_INET, address, &interface) == 1,
                  inet_pton(AF_INET, "224.0.0.167", &target.sin_addr) == 1 else { continue }
            setsockopt(fd, IPPROTO_IP, IP_MULTICAST_IF, &interface, socklen_t(MemoryLayout<in_addr>.size))
            data.withUnsafeBytes { bytes in
                withUnsafePointer(to: &target) { pointer in
                    pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                        _ = sendto(fd, bytes.baseAddress, bytes.count, 0, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                    }
                }
            }
        }
    }

    /// Indirizzi IPv4 delle reti locali attive, come Wi-Fi ed Ethernet.
    static func addresses() -> [String] {
        var first: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&first) == 0 else { return [] }
        defer { freeifaddrs(first) }
        var found: [(name: String, address: String)] = []
        var next = first
        while let item = next {
            next = item.pointee.ifa_next
            let flags = Int32(item.pointee.ifa_flags)
            guard flags & IFF_UP != 0, flags & IFF_MULTICAST != 0, flags & (IFF_LOOPBACK | IFF_POINTOPOINT) == 0,
                  let address = item.pointee.ifa_addr, address.pointee.sa_family == sa_family_t(AF_INET) else { continue }
            var text = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(address, socklen_t(address.pointee.sa_len), &text, socklen_t(text.count), nil, 0, NI_NUMERICHOST) == 0 {
                found.append((String(cString: item.pointee.ifa_name), String(cString: text)))
            }
        }
        // Gli indirizzi 169.254 sono provvisori: da lì non risponde nessuno.
        found.removeAll { $0.address.hasPrefix("169.254.") }
        // Prima la rete che il Mac sta usando, poi Wi-Fi ed Ethernet (en0, en1…), poi quelle virtuali.
        let route = SCDynamicStoreCopyValue(nil, "State:/Network/Global/IPv4" as CFString) as? [String: Any]
        let main = route?["PrimaryInterface"] as? String
        func rank(_ name: String) -> Int { name == main ? 0 : name.hasPrefix("en") ? 1 : 2 }
        return (0...2).flatMap { level in found.filter { rank($0.name) == level } }.map(\.address)
    }

    // MARK: Risposte

    private func accept(_ connection: NWConnection) {
        guard case .hostPort(let host, _) = connection.endpoint, case .ipv4(let address) = host else {
            connection.cancel()
            return
        }
        let ip = "\(address)".split(separator: "%").first.map(String.init) ?? "\(address)"
        connection.start(queue: queue)
        queue.asyncAfter(deadline: .now() + 10) { connection.cancel() }
        receive(connection, from: ip, buffer: Data())
    }

    private func receive(_ connection: NWConnection, from ip: String, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { [weak self] data, _, isDone, error in
            guard let self else { return connection.cancel() }
            let all = buffer + (data ?? Data())
            if let body = Self.body(of: all) {
                self.reply(connection)
                if let peer = try? JSONDecoder().decode(NearbyInfo.self, from: body),
                   let device = NearbyDevice(peer, host: ip), device.id != self.identity.fingerprint {
                    self.onFound(device)
                }
            } else if isDone || error != nil || all.count > 65_536 {
                connection.cancel()
            } else {
                self.receive(connection, from: ip, buffer: all)
            }
        }
    }

    /// Corpo della richiesta di registrazione; nil finché non è arrivato tutto.
    private static func body(of data: Data) -> Data? {
        guard let split = data.range(of: Data("\r\n\r\n".utf8)),
              let head = String(data: data[..<split.lowerBound], encoding: .utf8) else { return nil }
        let lines = head.components(separatedBy: "\r\n")
        guard lines[0].hasPrefix("POST /api/localsend/v2/register") else { return nil }
        let length = lines.dropFirst().compactMap { line -> Int? in
            let parts = line.split(separator: ":", maxSplits: 1)
            guard parts.count == 2, parts[0].lowercased() == "content-length" else { return nil }
            return Int(parts[1].trimmingCharacters(in: .whitespaces))
        }.first
        let body = data[split.upperBound...]
        guard let length, length >= 0, body.count >= length else { return nil }
        return Data(body.prefix(length))
    }

    private func reply(_ connection: NWConnection) {
        let body = (try? JSONEncoder().encode(info)) ?? Data("{}".utf8)
        let head = "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n"
        connection.send(content: Data(head.utf8) + body, completion: .contentProcessed { _ in connection.cancel() })
    }

    // MARK: Ricerca approfondita

    /// Chiede a ogni indirizzo della rete locale: serve quando il router blocca gli annunci.
    func scan() async {
        var hosts: [String] = []
        for address in Self.addresses() {
            let parts = address.split(separator: ".")
            guard parts.count == 4 else { continue }
            let prefix = parts.dropLast().joined(separator: ".")
            hosts += (1...254).map { "\(prefix).\($0)" }.filter { $0 != address }
        }
        let port = queue.sync { self.port } ?? 53317
        var message = info
        message.port = port
        guard let body = try? JSONEncoder().encode(message) else { return }
        let delegate = NearbyDelegate(identity, expected: nil)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 2
        let session = URLSession(configuration: configuration, delegate: delegate, delegateQueue: nil)
        defer { session.invalidateAndCancel() }

        await withTaskGroup(of: Void.self) { group in
            var waiting = hosts[...]
            for _ in 0..<min(48, hosts.count) {
                guard let host = waiting.popFirst() else { break }
                group.addTask { await self.ask(host, session, delegate, body) }
            }
            while await group.next() != nil {
                if Task.isCancelled { group.cancelAll() }
                else if let host = waiting.popFirst() { group.addTask { await self.ask(host, session, delegate, body) } }
            }
        }
    }

    private func ask(_ host: String, _ session: URLSession, _ delegate: NearbyDelegate, _ body: Data) async {
        guard let url = URL(string: "https://\(host):53317/api/localsend/v2/register") else { return }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        guard let (data, _) = try? await session.upload(for: request, from: body, delegate: delegate),
              var peer = try? JSONDecoder().decode(NearbyInfo.self, from: data),
              let real = delegate.fingerprint(for: host) else { return }
        peer.fingerprint = real
        peer.port = 53317
        peer.protocol = "https"
        if let device = NearbyDevice(peer, host: host), device.id != identity.fingerprint { onFound(device) }
    }
}

// MARK: - Invio

struct NearbySender: Sendable {
    let identity: NearbyIdentity
    let alias: String
    let device: NearbyDevice

    private struct File: Encodable, Sendable {
        var id: String
        var fileName: String
        var size: Int64
        var fileType: String
        var preview: String?
        var source: URL?

        enum CodingKeys: String, CodingKey { case id, fileName, size, fileType, preview }
    }

    private struct Request: Encodable {
        var info: NearbyInfo
        var files: [String: File]
    }

    private struct Session: Decodable {
        var sessionId: String
        var files: [String: String]
    }

    /// `onProgress` riceve la parte inviata, da 0 a 1, appena l'altro dispositivo accetta.
    func send(_ urls: [URL], onProgress: @escaping @Sendable (Double) -> Void) async throws {
        let files = Self.collect(urls)
        guard !files.isEmpty else { throw NearbyError.nothing }

        let total = max(1, files.reduce(0) { $0 + $1.size })
        let counter = Counter()
        let delegate = NearbyDelegate(identity, expected: device.id) { sent in
            onProgress(min(1, Double(counter.done + sent) / Double(total)))
        }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 300   // tempo per accettare
        let session = URLSession(configuration: configuration, delegate: delegate, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }

        let info = NearbyInfo(alias: alias, deviceModel: "macOS", deviceType: "desktop",
                              fingerprint: identity.fingerprint, port: 53317, protocol: "https", download: false)
        let offer = Request(info: info, files: Dictionary(uniqueKeysWithValues: files.map { ($0.id, $0) }))
        do {
            // La richiesta resta in attesa finché l'altra persona non risponde. Qui il progresso non conta.
            let ask = NearbyDelegate(identity, expected: device.id)
            let (data, response) = try await session.upload(for: request("prepare-upload", type: "application/json"),
                                                            from: JSONEncoder().encode(offer), delegate: ask)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            if status == 204 { return }   // messaggio o link: già arrivato
            try Self.check(status)
            let accepted = try JSONDecoder().decode(Session.self, from: data)

            onProgress(0)
            do {
                for file in files {
                    guard let token = accepted.files[file.id] else { continue }   // file non accettato
                    let query = ["sessionId": accepted.sessionId, "fileId": file.id, "token": token]
                    let upload = try request("upload", query, type: file.fileType)
                    let answer: URLResponse
                    if let source = file.source {
                        answer = try await session.upload(for: upload, fromFile: source, delegate: delegate).1
                    } else {
                        answer = try await session.upload(for: upload, from: Data((file.preview ?? "").utf8), delegate: delegate).1
                    }
                    try Self.check((answer as? HTTPURLResponse)?.statusCode ?? 0)
                    counter.add(file.size)
                }
            } catch {
                await cancel(accepted.sessionId)
                throw error
            }
        } catch {
            if delegate.wasRefused { throw NearbyError.untrusted }
            throw error
        }
    }

    /// Avvisa l'altro dispositivo. In un Task separato perché il nostro può essere già annullato.
    private func cancel(_ sessionId: String) async {
        guard let message = try? request("cancel", ["sessionId": sessionId], type: "application/json") else { return }
        let delegate = NearbyDelegate(identity, expected: device.id)
        await Task.detached {
            let session = URLSession(configuration: .ephemeral, delegate: delegate, delegateQueue: nil)
            _ = try? await session.upload(for: message, from: Data(), delegate: delegate)
            session.finishTasksAndInvalidate()
        }.value
    }

    private func request(_ path: String, _ query: [String: String] = [:], type: String) throws -> URLRequest {
        guard let url = device.url(path, query) else { throw URLError(.badURL) }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue(type, forHTTPHeaderField: "Content-Type")
        return request
    }

    private static func check(_ status: Int) throws {
        switch status {
        case 200...299: return
        case 401: throw NearbyError.pin
        case 403: throw NearbyError.declined
        case 409, 429: throw NearbyError.busy
        default: throw NearbyError.server(status)
        }
    }

    private static func collect(_ urls: [URL]) -> [File] {
        var files: [File] = []
        func add(_ url: URL, _ name: String) {
            guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                  values.isRegularFile == true else { return }
            let type = UTType(filenameExtension: url.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
            files.append(File(id: UUID().uuidString, fileName: name, size: Int64(values.fileSize ?? 0),
                              fileType: type, source: url))
        }
        for url in urls {
            guard url.isFileURL else {
                let text = url.absoluteString
                files.append(File(id: UUID().uuidString, fileName: "link.txt", size: Int64(text.utf8.count),
                                  fileType: "text/plain", preview: text))
                continue
            }
            var isFolder: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isFolder) else { continue }
            guard isFolder.boolValue else {
                add(url, url.lastPathComponent)
                continue
            }
            // Le cartelle diventano nomi con il percorso, come fa LocalSend.
            let base = url.standardizedFileURL.path
            let inside = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey],
                                                        options: [.skipsHiddenFiles])
            while let item = inside?.nextObject() as? URL {
                let path = item.standardizedFileURL.path
                guard path.hasPrefix(base + "/") else { continue }
                add(item, url.lastPathComponent + "/" + path.dropFirst(base.count + 1))
            }
        }
        return files
    }

    /// Byte dei file già completati.
    private final class Counter: @unchecked Sendable {
        private let lock = NSLock()
        private var value: Int64 = 0
        var done: Int64 { lock.withLock { value } }
        func add(_ size: Int64) { lock.withLock { value += size } }
    }
}
