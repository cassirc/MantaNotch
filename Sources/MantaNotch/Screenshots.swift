import SwiftUI
import AppKit
import ImageIO

struct Screenshot {
    let url: URL
    let image: NSImage
}

/// Trova i nuovi screenshot con Spotlight, in qualunque cartella vengano salvati.
@MainActor
final class ScreenshotWatcher {
    var onNew: (@MainActor (Screenshot) -> Void)?
    private let query = NSMetadataQuery()
    private var observer: NSObjectProtocol?

    /// Dove macOS salva gli screenshot.
    nonisolated static var folder: String {
        let folder = UserDefaults(suiteName: "com.apple.screencapture")?.string(forKey: "location") ?? "~/Desktop"
        return (folder as NSString).expandingTildeInPath
    }

    func start() {
        guard observer == nil else { return }
        // Chiede subito il permesso per la cartella, non al primo screenshot.
        let path = Self.folder
        Task.detached { _ = try? FileManager.default.contentsOfDirectory(atPath: path) }

        query.predicate = NSPredicate(format: "kMDItemIsScreenCapture == 1 AND kMDItemFSCreationDate > %@", Date() as NSDate)
        query.searchScopes = [NSMetadataQueryLocalComputerScope]
        observer = NotificationCenter.default.addObserver(
            forName: .NSMetadataQueryDidUpdate, object: query, queue: .main
        ) { [weak self] note in
            let added = note.userInfo?[NSMetadataQueryUpdateAddedItemsKey] as? [NSMetadataItem] ?? []
            let paths = added.compactMap { $0.value(forAttribute: NSMetadataItemPathKey) as? String }
            MainActor.assumeIsolated {
                if let last = paths.last { self?.load(URL(fileURLWithPath: last)) }
            }
        }
        query.start()
    }

    func stop() {
        query.stop()
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
    }

    private func load(_ url: URL) {
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                        kCGImageSourceCreateThumbnailWithTransform: true,
                                        kCGImageSourceThumbnailMaxPixelSize: 400]
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return }
        onNew?(Screenshot(url: url, image: NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))))
    }
}

/// Miniatura sotto il notch chiuso, da trascinare o inviare.
struct ScreenshotView: View {
    let shot: Screenshot
    let shelf: ShelfModel
    let close: () -> Void
    @StateObject private var copied = Local(false)

    var body: some View {
        HStack(spacing: 12) {
            Image(nsImage: shot.image)
                .resizable()
                .scaledToFit()
                .frame(maxWidth: 110, maxHeight: 62)
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).stroke(Color.white.opacity(0.2), lineWidth: 1))
                .contentShape(Rectangle())
                .onDrag { NSItemProvider(object: shot.url as NSURL) }
                .onTapGesture {
                    NSWorkspace.shared.open(shot.url)
                    close()
                }
                .help(tr("Trascina dove vuoi, o fai clic per aprire", "Drag anywhere, or click to open"))
            HStack(spacing: 2) {
                IconButton(icon: copied.value ? "checkmark" : "doc.on.doc", label: tr("Copia", "Copy"), size: 14) { copy() }
                    .help(tr("Copia l'immagine", "Copy image"))
                IconButton(icon: "tray.and.arrow.down", label: tr("Metti nel ripiano", "Add to shelf"), size: 14) {
                    shelf.add([shot.url])
                    close()
                }
                .help(tr("Metti nel ripiano", "Add to shelf"))
                IconButton(icon: "dot.radiowaves.left.and.right", label: "AirDrop", size: 14) {
                    shelf.airDrop([shot.url])
                    close()
                }
                .help("AirDrop")
                IconButton(icon: "xmark", label: tr("Chiudi", "Close"), size: 12) { close() }
            }
        }
        .padding(.horizontal, 12)
        .frame(height: AppState.shotHeight)
        .transition(.opacity)
    }

    private func copy() {
        guard let image = NSImage(contentsOf: shot.url) else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([image])
        copied.value = true
    }
}
