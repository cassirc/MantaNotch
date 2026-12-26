import SwiftUI

/// Dispositivi vicini con LocalSend e invii in corso.
@MainActor
final class NearbyModel: ObservableObject {
    enum Transfer: Equatable {
        case waiting, sending(Double), done, failed(String)
        var isActive: Bool {
            switch self {
            case .waiting, .sending: return true
            case .done, .failed: return false
            }
        }
    }

    @Published private(set) var devices: [NearbyDevice] = []
    @Published private(set) var transfers: [String: Transfer] = [:]
    @Published private(set) var isSearching = false
    @Published private(set) var problem: String?
    var onSent: (@MainActor (String) -> Void)?

    private var identity: NearbyIdentity?
    private var alias = "Mac"
    private var lastSeen: [String: Date] = [:]
    private var tasks: [String: Task<Void, Never>] = [:]

    /// Parte dal tasto e cerca finché la pagina dei file è aperta: termina quando il Task viene annullato.
    func search() async {
        isSearching = true
        problem = nil
        defer { isSearching = false }
        do {
            if identity == nil {
                identity = try await Task.detached { try NearbyIdentity.load() }.value
                alias = await Task.detached { Host.current().localizedName ?? "Mac" }.value
            }
            guard let identity, !Task.isCancelled else { return }
            let discovery = makeDiscovery(identity)
            try discovery.start()
            defer { discovery.stop() }
            // Un annuncio si perde facilmente: i primi sono ravvicinati.
            var pauses = [0.5, 2.0, 3.0]
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(pauses.isEmpty ? 6 : pauses.removeFirst()))
                if Task.isCancelled { break }
                discovery.announce()
                if pauses.isEmpty { isSearching = false }
                removeLost()
            }
        } catch {
            problem = error.localizedDescription
        }
    }

    /// Ricerca approfondita, indirizzo per indirizzo.
    func scan() async {
        guard let identity, !isSearching else { return }
        isSearching = true
        defer { isSearching = false }
        await makeDiscovery(identity).scan()
    }

    private func makeDiscovery(_ identity: NearbyIdentity) -> NearbyDiscovery {
        NearbyDiscovery(alias: alias, identity: identity) { [weak self] device in
            Task { @MainActor [weak self] in self?.found(device) }
        }
    }

    private func found(_ device: NearbyDevice) {
        lastSeen[device.id] = Date()
        if let i = devices.firstIndex(where: { $0.id == device.id }) {
            if devices[i] != device { devices[i] = device }
        } else {
            devices.append(device)
            devices.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        }
    }

    func removeLost() {
        let limit = Date().addingTimeInterval(-180)
        let lost = devices.filter { (lastSeen[$0.id] ?? .distantPast) < limit && transfers[$0.id]?.isActive != true }
        if !lost.isEmpty { devices.removeAll { device in lost.contains { $0.id == device.id } } }
    }

    func send(_ urls: [URL], to device: NearbyDevice) {
        guard let identity, !urls.isEmpty, transfers[device.id]?.isActive != true else { return }
        transfers[device.id] = .waiting
        let sender = NearbySender(identity: identity, alias: alias, device: device)
        tasks[device.id] = Task { [weak self] in
            do {
                try await sender.send(urls) { [weak self] progress in
                    Task { @MainActor [weak self] in self?.progress(progress, for: device.id) }
                }
                self?.finish(device, .done)
            } catch {
                if Task.isCancelled {
                    self?.finish(device, .failed(tr("Annullato", "Cancelled")))
                } else {
                    let text = (error as? NearbyError)?.errorDescription ?? tr("Non raggiungibile", "Unreachable")
                    self?.finish(device, .failed(text))
                }
            }
        }
    }

    func cancel(_ device: NearbyDevice) { tasks[device.id]?.cancel() }

    private func progress(_ value: Double, for id: String) {
        // Gli aggiornamenti possono arrivare dopo la fine.
        if transfers[id]?.isActive == true { transfers[id] = .sending(value) }
    }

    private func finish(_ device: NearbyDevice, _ result: Transfer) {
        tasks[device.id] = nil
        transfers[device.id] = result
        switch result {
        case .done: onSent?(tr("Inviato a \(device.name)", "Sent to \(device.name)"))
        case .failed(let reason): onSent?("\(device.name): \(reason)")
        default: break
        }
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(6))
            if self?.transfers[device.id] == result { self?.transfers[device.id] = nil }
        }
    }
}

/// Elenco dei dispositivi accanto ad AirDrop.
struct NearbyView: View {
    @ObservedObject var nearby: NearbyModel
    let files: [URL]

    var body: some View {
        list.onAppear { nearby.removeLost() }   // toglie chi non risponde da un po'
    }

    @ViewBuilder private var list: some View {
        if nearby.devices.isEmpty {
            VStack(spacing: 8) {
                if let problem = nearby.problem {
                    Text(problem)
                } else if nearby.isSearching {
                    ProgressView().controlSize(.small)
                    Text(tr("Cerco dispositivi…", "Looking for devices…"))
                } else {
                    Text(tr("Nessun dispositivo.\nApri LocalSend sull'altro computer.", "No devices.\nOpen LocalSend on the other computer."))
                    Button(tr("Cerca meglio", "Search deeper")) { Task { await nearby.scan() } }
                        .controlSize(.small)
                }
            }
            .font(.system(size: px(11)))
            .multilineTextAlignment(.center)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(nearby.devices) { NearbyTile(device: $0, nearby: nearby, files: files) }
                }
                .frame(maxHeight: .infinity)
            }
        }
    }
}

private struct NearbyTile: View {
    let device: NearbyDevice
    @ObservedObject var nearby: NearbyModel
    let files: [URL]
    @StateObject private var targeted = Local(false)

    var body: some View {
        let transfer = nearby.transfers[device.id]
        Button {
            if transfer?.isActive == true { nearby.cancel(device) } else { nearby.send(files, to: device) }
        } label: {
            VStack(spacing: 5) {
                ZStack {
                    Circle().fill(Color.white.opacity(targeted.value ? 0.3 : 0.1))
                    if case .sending(let value) = transfer {
                        Circle().trim(from: 0, to: value)
                            .stroke(.tint, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                    }
                    if transfer == .waiting {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: transfer == .done ? "checkmark" : device.icon)
                            .font(.system(size: px(19), weight: .medium))
                    }
                }
                .frame(width: px(50), height: px(50))
                Text(device.name).font(.system(size: px(11), weight: .semibold)).lineLimit(1)
                Text(status(transfer)).font(.system(size: px(11))).foregroundStyle(.secondary).lineLimit(1)
            }
            .frame(width: px(88))
            .frame(maxHeight: .infinity)
        }
        .buttonStyle(NotchButton(rest: targeted.value ? 0.16 : 0.06, radius: 16))
        .help(transfer?.isActive == true ? tr("Fai clic per annullare", "Click to cancel") : tr("Trascina qui, o fai clic per inviare tutto il ripiano", "Drag here, or click to send the whole shelf"))
        .dropDestination(for: URL.self) { urls, _ in
            nearby.send(urls, to: device)
            return true
        } isTargeted: { targeted.value = $0 }
    }

    private func status(_ transfer: NearbyModel.Transfer?) -> String {
        switch transfer {
        case .waiting: return tr("Deve accettare", "Must accept")
        case .sending(let value): return "\(Int(value * 100))%"
        case .done: return tr("Inviato", "Sent")
        case .failed(let reason): return reason
        case nil: return device.model ?? "LocalSend"
        }
    }
}
