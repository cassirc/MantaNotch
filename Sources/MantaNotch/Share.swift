import SwiftUI
import AppKit
import CoreImage.CIFilterBuiltins

/// Condivisione con link e codice QR, per chi non ha nessuna app.
@MainActor
final class ShareModel: ObservableObject {
    struct Active {
        var url: URL
        var code: NSImage
        var summary: String
    }

    @Published private(set) var active: Active?
    @Published private(set) var isPreparing = false
    @Published private(set) var problem: String?
    @Published private(set) var downloads = 0
    /// Qualcuno ha aperto la pagina.
    @Published private(set) var wasOpened = false
    /// Il codice è visibile da un po' e nessuno si è collegato.
    @Published private(set) var isStuck = false

    private var server: ShareServer?
    private var temporary: URL?
    private var work: Task<Void, Never>?
    private var lastUse = Date()
    private static let limit: TimeInterval = 30 * 60

    func share(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        stop()
        isPreparing = true
        work = Task { [weak self] in
            do {
                try await self?.start(urls)
            } catch {
                guard !Task.isCancelled else { return }
                self?.stop()
                self?.problem = error is ShareError ? error.localizedDescription : tr("Condivisione non riuscita", "Sharing failed")
            }
        }
    }

    enum ShareError: LocalizedError {
        case noNetwork, empty
        var errorDescription: String? {
            switch self {
            case .noNetwork: return tr("Collegati a una rete Wi-Fi", "Connect to a Wi-Fi network")
            case .empty: return tr("File non trovati", "Files not found")
            }
        }
    }

    private func start(_ urls: [URL]) async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("MantaNotch-\(UUID().uuidString)")
        temporary = folder
        // Comprimere una cartella può richiedere tempo: si fa fuori dal thread principale.
        let items = try await Task.detached { try ShareItem.collect(urls, temporary: folder) }.value
        let name = await Task.detached { Host.current().localizedName ?? "Mac" }.value
        guard !Task.isCancelled else {
            try? FileManager.default.removeItem(at: folder)
            return
        }
        guard !items.isEmpty else { throw ShareError.empty }
        guard let host = NearbyDiscovery.addresses().first else { throw ShareError.noNetwork }

        let server = ShareServer(items: items, sender: name) { [weak self] event in
            Task { @MainActor [weak self] in self?.handle(event) }
        }
        let url = try await server.start(host: host)
        guard !Task.isCancelled else {
            server.stop()
            return
        }
        guard let code = Self.code(for: url) else {
            server.stop()
            throw URLError(.cannotDecodeContentData)
        }
        self.server = server
        lastUse = Date()
        isPreparing = false
        active = Active(url: url, code: code, summary: items.count == 1 ? items[0].name : tr("\(items.count) elementi", "\(items.count) items"))

        // Dopo mezz'ora senza richieste il link smette di funzionare.
        while !Task.isCancelled, Date().timeIntervalSince(lastUse) < Self.limit {
            try? await Task.sleep(for: .seconds(10))
            if !Task.isCancelled, !wasOpened { isStuck = true }
        }
        if !Task.isCancelled { stop() }
    }

    private func handle(_ event: ShareServer.Event) {
        lastUse = Date()
        wasOpened = true
        isStuck = false
        if event == .downloaded { downloads += 1 }
    }

    func stop() {
        work?.cancel()
        work = nil
        server?.stop()
        server = nil
        if let temporary { try? FileManager.default.removeItem(at: temporary) }
        temporary = nil
        active = nil
        isPreparing = false
        problem = nil
        downloads = 0
        wasOpened = false
        isStuck = false
    }

    private static func code(for url: URL) -> NSImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(url.absoluteString.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage,
              let image = CIContext().createCGImage(output, from: output.extent) else { return nil }
        return NSImage(cgImage: image, size: output.extent.size)
    }
}

/// Riquadro accanto ad AirDrop.
struct ShareTile: View {
    @ObservedObject var share: ShareModel
    let files: [URL]
    @StateObject private var targeted = Local(false)

    var body: some View {
        Button { share.share(files) } label: {
            VStack(spacing: 8) {
                if share.isPreparing {
                    ProgressView().controlSize(.small).frame(height: px(32))
                } else {
                    Image(systemName: "qrcode").font(.system(size: px(26), weight: .medium)).frame(height: px(32))
                }
                Text(share.problem ?? tr("Codice QR", "QR code"))
                    .font(.system(size: px(share.problem == nil ? 13 : 11), weight: .semibold))
                    .multilineTextAlignment(.center)
            }
            .foregroundStyle(targeted.value || !files.isEmpty ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .buttonStyle(NotchButton(rest: targeted.value ? 0.16 : 0.06, radius: 16))
        .help(tr("Trascina qui, o fai clic per condividere tutto il ripiano con un codice QR", "Drag here, or click to share the whole shelf with a QR code"))
        .dropDestination(for: URL.self) { urls, _ in
            share.share(urls)
            return true
        } isTargeted: { targeted.value = $0 }
    }
}

/// Codice e comandi mentre la condivisione è attiva.
struct ShareCard: View {
    @ObservedObject var share: ShareModel
    let active: ShareModel.Active
    @StateObject private var copied = Local(false)

    var body: some View {
        HStack(spacing: 16) {
            Image(nsImage: active.code)
                .resizable()
                .interpolation(.none)
                .aspectRatio(1, contentMode: .fit)
                .padding(9)   // il margine bianco serve ai lettori
                .background(RoundedRectangle(cornerRadius: 10).fill(Color.white))
                .accessibilityLabel(tr("Codice QR del link", "QR code for the link"))
            VStack(alignment: .leading, spacing: 5) {
                Text(active.summary).font(.system(size: px(14), weight: .semibold)).lineLimit(1).truncationMode(.middle)
                Text(share.isStuck ? safariHint : tr("Inquadra il codice dalla stessa rete Wi-Fi", "Scan the code from the same Wi-Fi network"))
                    .font(.system(size: px(11)))
                    .foregroundStyle(share.isStuck ? AnyShapeStyle(Color.orange) : AnyShapeStyle(.secondary))
                    .fixedSize(horizontal: false, vertical: true)
                Text(status).font(.system(size: px(11), weight: .medium)).lineLimit(1)
                Spacer(minLength: 0)
                HStack(spacing: 8) {
                    button(copied.value ? tr("Copiato", "Copied") : tr("Copia link", "Copy link")) {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(active.url.absoluteString, forType: .string)
                        copied.value = true
                        Task {
                            try? await Task.sleep(for: .seconds(1.5))
                            copied.value = false
                        }
                    }
                    button(tr("Interrompi", "Stop")) { share.stop() }
                    if share.isStuck {
                        button("Firewall") {
                            if let url = URL(string: "x-apple.systempreferences:com.apple.Network-Settings.extension?Firewall") {
                                NSWorkspace.shared.open(url)
                            }
                        }
                        .help(tr("Firewall, Opzioni: MantaNotch deve accettare le connessioni in entrata", "Firewall, Options: MantaNotch must accept incoming connections"))
                    }
                }
            }
            .padding(.vertical, 4)
            Spacer(minLength: 0)
        }
        .padding(.leading, 6)
    }

    /// Con quell'opzione accesa Safari blocca i link http, come quelli della rete di casa.
    private var safariHint: String {
        tr("Safari blocca la pagina? Su iPhone: Impostazioni, App, Safari, e spegni \"Avviso connessione non sicura\".",
           "Safari blocks the page? On iPhone: Settings, Apps, Safari, then turn off \"Not Secure Connection Warning\".")
    }

    private var status: String {
        if share.downloads > 0 { return tr("Download completati: \(share.downloads)", "Downloads completed: \(share.downloads)") }
        if share.wasOpened { return tr("Pagina aperta", "Page opened") }
        if share.isStuck { return tr("Ancora nulla: controlla anche Wi-Fi e firewall", "Nothing yet: also check Wi-Fi and firewall") }
        return tr("In attesa…", "Waiting…")
    }

    private func button(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: px(12), weight: .medium))
                .padding(.horizontal, 12)
                .frame(height: px(26))
        }
        .buttonStyle(NotchButton(rest: 0.14))
    }
}
