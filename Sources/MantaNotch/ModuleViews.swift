import SwiftUI
import AppKit

struct IconButton: View {
    let icon: String
    let label: String
    var size: CGFloat = 16
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: px(size), weight: .semibold))
                .frame(width: px(34), height: px(34))
                .contentTransition(.symbolEffect(.replace))
                .animation(.easeOut(duration: 0.2), value: icon)
        }
        .buttonStyle(NotchButton(inset: 2))
        .help(label)
        .accessibilityLabel(label)
    }
}

struct ShelfView: View {
    @ObservedObject var shelf: ShelfModel
    @ObservedObject var nearby: NearbyModel
    @ObservedObject var share: ShareModel
    let showNearby: Bool
    let showExtensions: Bool
    @StateObject private var targeted = Local(false)
    /// File sotto il mouse.
    @StateObject private var hovered = Local<URL?>(nil)
    @StateObject private var airTargeted = Local(false)
    /// La ricerca parte solo premendo il tasto, e finisce chiudendo la pagina.
    @StateObject private var searches = Local(false)

    var body: some View {
        HStack(spacing: 12) {
            HStack(spacing: 6) {
                airDropZone.frame(width: px(78))
                ShareTile(share: share, files: shelf.files).frame(width: px(78))
                if showNearby, searches.value {
                    NearbyView(nearby: nearby, files: shelf.files)
                        .frame(width: px(196))
                        .transition(.opacity.combined(with: .scale(scale: 0.95, anchor: .leading)))
                }
            }
            SectionLine()
            if let active = share.active { ShareCard(share: share, active: active) } else { dropZone }
        }
        .overlay(alignment: .bottomTrailing) { if showNearby { nearbyButton.padding(8) } }
        .padding(.top, 8)
        .padding(.bottom, 4)
        .task(id: showNearby && searches.value) {
            // Si ferma da sola quando la pagina si chiude.
            if showNearby, searches.value { await nearby.search() }
        }
    }

    /// LocalSend serve a pochi: un tasto piccolo nell'angolo apre e chiude l'elenco dei dispositivi.
    private var nearbyButton: some View {
        Button { withAnimation(.easeInOut(duration: 0.25)) { searches.value.toggle() } } label: {
            Image(systemName: searches.value ? "xmark" : "laptopcomputer.and.iphone")
                .font(.system(size: px(11), weight: .semibold))
                .foregroundStyle(Color.white.opacity(0.75))
                .frame(width: px(26), height: px(24))
        }
        .buttonStyle(NotchButton(rest: 0.12))
        .background(Capsule().fill(Color(white: 0.12)))   // resta leggibile sopra le icone
        .help(searches.value ? tr("Chiudi l'elenco", "Close the list")
              : tr("Invia con LocalSend a Mac, PC e telefoni sulla stessa rete", "Send with LocalSend to Macs, PCs and phones on the same network"))
        .accessibilityLabel("LocalSend")
    }

    /// Lascia qui qualcosa per inviarlo subito, o fai clic per inviare tutto il ripiano.
    private var airDropZone: some View {
        Button { shelf.airDrop(shelf.files) } label: {
            VStack(spacing: 8) {
                Image(systemName: "dot.radiowaves.left.and.right")
                    .font(.system(size: px(26), weight: .medium))
                    .frame(height: px(32))
                Text("AirDrop").font(.system(size: px(13), weight: .semibold))
            }
            .foregroundStyle(airTargeted.value || !shelf.files.isEmpty ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .buttonStyle(NotchButton(rest: airTargeted.value ? 0.16 : 0.06, radius: 16))
        .help(tr("Trascina qui, o fai clic per inviare tutto il ripiano", "Drag here, or click to send the whole shelf"))
        .dropDestination(for: URL.self) { urls, _ in
            shelf.airDrop(urls)
            return true
        } isTargeted: { airTargeted.value = $0 }
    }

    /// Compare passando sul file. Lo toglie dal ripiano, non dal Mac.
    private func removeButton(_ url: URL) -> some View {
        Button {
            withAnimation(.easeInOut(duration: 0.2)) { shelf.remove(url) }
            hovered.value = nil
        } label: {
            Image(systemName: "xmark")
                .font(.system(size: px(8), weight: .bold))
                .foregroundStyle(.white)
                .frame(width: px(18), height: px(18))
                .background(Circle().fill(Color(white: 0.28)))
                .overlay(Circle().stroke(Color.black, lineWidth: 1.5))   // stacca dall'icona chiara
                .padding(px(3))   // si prende più facilmente
        }
        .buttonStyle(NotchButton())
        .help(tr("Togli dal ripiano: il file resta al suo posto", "Remove from shelf: the file stays where it is"))
        .accessibilityLabel(tr("Togli dal ripiano", "Remove from shelf"))
    }

    private var dropZone: some View {
        ZStack(alignment: .topTrailing) {
            zoneBackground(targeted.value)
            if shelf.files.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "tray.and.arrow.down").font(.system(size: px(28), weight: .medium))
                    Text(tr("Lascia qui file, cartelle e link", "Drop files, folders and links here")).font(.system(size: px(13), weight: .semibold))
                }
                .foregroundStyle(targeted.value ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(shelf.files, id: \.self) { itemView($0) }
                    }
                    .padding(.horizontal, 12)
                    .padding(.trailing, 60)
                    .frame(maxHeight: .infinity)
                }
                Button { shelf.clear() } label: {
                    Text(tr("Svuota", "Clear"))
                        .font(.system(size: px(11), weight: .medium))
                        .padding(.horizontal, 10)
                        .frame(height: px(24))
                }
                .buttonStyle(NotchButton(rest: 0.12))
                .background(Capsule().fill(Color(white: 0.12)))   // resta leggibile sopra le icone
                .padding(8)
                .help(tr("I file restano al loro posto", "Your files stay where they are"))
            }
        }
        .contentShape(Rectangle())
        .dropDestination(for: URL.self) { urls, _ in
            shelf.add(urls)
            return true
        } isTargeted: { targeted.value = $0 }
    }

    private func zoneBackground(_ active: Bool) -> some View {
        RoundedRectangle(cornerRadius: 16).fill(Color.white.opacity(active ? 0.16 : 0.06))
            .animation(.easeOut(duration: 0.15), value: active)
    }

    private func name(_ url: URL) -> String {
        guard url.isFileURL else { return url.host() ?? url.absoluteString }
        return showExtensions ? url.lastPathComponent : url.deletingPathExtension().lastPathComponent
    }

    private func itemView(_ url: URL) -> some View {
        VStack(spacing: 5) {
            if url.isFileURL {
                Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().frame(width: px(52), height: px(52))
            } else {
                Image(systemName: "link")
                    .font(.system(size: px(20), weight: .semibold))
                    .foregroundStyle(.tint)
                    .frame(width: px(52), height: px(52))
                    .background(RoundedRectangle(cornerRadius: 12).fill(Color.white.opacity(0.1)))
            }
            Text(name(url))
                .font(.system(size: px(11)))
                .lineLimit(2)
                .multilineTextAlignment(.center)
                .truncationMode(.middle)
        }
        .frame(width: px(84))
        .contentShape(Rectangle())
        .help(url.isFileURL ? url.lastPathComponent : url.absoluteString)
        .onDrag { NSItemProvider(object: url as NSURL) }
        .onTapGesture(count: 2) { NSWorkspace.shared.open(url) }
        .onTapGesture {}   // un clic sul file non deve chiudere il notch tenuto aperto
        .contextMenu {
            Button(tr("Apri", "Open")) { NSWorkspace.shared.open(url) }
            if url.isFileURL {
                Button(tr("Mostra nel Finder", "Show in Finder")) { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            }
            Button(tr("Invia con AirDrop", "Send with AirDrop")) { shelf.airDrop([url]) }
            Button(tr("Togli dal ripiano", "Remove from shelf")) { shelf.remove(url) }
        }
        // Dopo i gesti del file: un clic sulla x non deve trascinarlo né aprirlo.
        .overlay(alignment: .top) {
            if hovered.value == url {
                removeButton(url).offset(x: px(21), y: px(-7)).transition(.scale(scale: 0.5).combined(with: .opacity))
            }
        }
        .onHover { inside in
            withAnimation(.easeOut(duration: 0.12)) {
                if inside { hovered.value = url } else if hovered.value == url { hovered.value = nil }
            }
        }
    }
}

struct ClipboardView: View {
    @ObservedObject var clipboard: ClipboardModel
    let state: AppState
    @StateObject private var search = Local("")
    @StateObject private var copied = Local<String?>(nil)
    @StateObject private var confirmClear = Local(false)
    @FocusState private var focused: Bool

    private var results: [ClipItem] {
        let query = search.value.trimmingCharacters(in: .whitespaces)
        let found = query.isEmpty
            ? clipboard.items
            : clipboard.items.filter { $0.text.localizedCaseInsensitiveContains(query) }
        return found.filter(\.isPinned) + found.filter { !$0.isPinned }
    }

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                searchField
                clearButton
            }
            let found = results
            if found.isEmpty {
                Text(clipboard.items.isEmpty ? tr("I testi che copi compaiono qui", "Text you copy appears here") : tr("Nessun risultato", "No results"))
                    .font(.system(size: px(13)))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 8) {
                        ForEach(found) { card($0) }
                    }
                }
            }
        }
        .padding(.top, 8)
        .padding(.bottom, 4)
        .onChange(of: focused) { state.isEditing = focused }
        .onDisappear { state.isEditing = false }
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField(tr("Cerca negli appunti", "Search the clipboard"), text: $search.value)
                .textFieldStyle(.plain)
                .focused($focused)
            if !search.value.isEmpty {
                Button { search.value = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                    .buttonStyle(NotchButton())
                    .accessibilityLabel(tr("Cancella ricerca", "Clear search"))
            }
        }
        .font(.system(size: px(13)))
        .padding(.horizontal, 12)
        .frame(height: px(30))
        .background(Capsule().fill(Color.white.opacity(0.1)))
    }

    /// Il primo clic chiede conferma, il secondo cancella tutto.
    private var clearButton: some View {
        Button {
            if confirmClear.value {
                clipboard.clear()
                confirmClear.value = false
            } else {
                confirmClear.value = true
                Task {
                    try? await Task.sleep(nanoseconds: 3_000_000_000)
                    confirmClear.value = false
                }
            }
        } label: {
            Text(confirmClear.value ? tr("Confermi?", "Are you sure?") : tr("Svuota cronologia", "Clear history"))
                .font(.system(size: px(12), weight: .medium))
                .foregroundStyle(confirmClear.value ? Color.red : Color.white.opacity(0.7))
                .frame(width: px(130), height: px(30))
        }
        .buttonStyle(NotchButton(rest: 0.1))
        .disabled(clipboard.items.allSatisfy(\.isPinned))
    }

    private func card(_ item: ClipItem) -> some View {
        Button {
            clipboard.copy(item.text)
            copied.value = item.text
            Task {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                if copied.value == item.text { copied.value = nil }
            }
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                Text(String(item.text.prefix(300)))
                    .font(.system(size: px(12)))
                    .lineLimit(4)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                if copied.value == item.text {
                    Label(tr("Copiato", "Copied"), systemImage: "checkmark").foregroundStyle(.tint)
                } else if item.isPinned {
                    Label(tr("Fissato", "Pinned"), systemImage: "pin.fill").foregroundStyle(.tint)
                } else if let date = item.date {
                    Text(date, format: .relative(presentation: .named)).foregroundStyle(.secondary)
                }
            }
            .font(.system(size: px(11)))
            .padding(10)
            .frame(width: px(190), alignment: .leading)
            .frame(maxHeight: .infinity)
        }
        .buttonStyle(NotchButton(rest: 0.08, radius: 12))
        .help(tr("Fai clic per copiare di nuovo", "Click to copy again"))
        .contextMenu {
            Button(item.isPinned ? tr("Non fissare più", "Unpin") : tr("Fissa in cima", "Pin to top")) { clipboard.togglePin(item) }
            Button(tr("Elimina", "Delete")) { clipboard.remove(item.text) }
        }
    }
}
