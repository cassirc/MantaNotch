import SwiftUI

/// Un dispositivo Bluetooth collegato al Mac.
struct BluetoothDevice: Identifiable, Equatable {
    let id: String
    let name: String
    /// Tipo dichiarato da macOS, come "Mouse" o "Headphones".
    let kind: String
    /// nil se il dispositivo non comunica la batteria.
    let percent: Int?

    static let lowPercent = 20
    var isLow: Bool { percent.map { $0 <= Self.lowPercent } ?? false }
    var isHeadphones: Bool { kind == "Headphones" || kind == "Headset" }

    var icon: String {
        let kind = kind.lowercased(), name = name.lowercased()
        if isHeadphones || name.contains("airpods") { return HeadphonesModel.icon(self.name) }
        if kind.contains("trackpad") || name.contains("trackpad") { return "rectangle.and.hand.point.up.left.fill" }
        if kind.contains("mouse") || name.contains("mouse") { return "computermouse.fill" }
        if kind.contains("keyboard") { return "keyboard.fill" }
        if kind.contains("speaker") { return "hifispeaker.fill" }
        if kind.contains("game") { return "gamecontroller.fill" }
        if kind.contains("phone") { return "iphone" }
        return "dot.radiowaves.left.and.right"
    }

    /// Chiede a Informazioni di Sistema; nil se non risponde. È lenta: va chiamata fuori dal thread principale.
    static func connected() -> [BluetoothDevice]? {
        let process = Process()
        let output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/system_profiler")
        process.arguments = ["SPBluetoothDataType", "-json"]
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return nil }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let reports = json["SPBluetoothDataType"] as? [[String: Any]] else { return nil }
        var result: [BluetoothDevice] = []
        for report in reports {
            for entry in report["device_connected"] as? [[String: Any]] ?? [] {
                for (name, value) in entry {
                    guard let info = value as? [String: Any] else { continue }
                    result.append(BluetoothDevice(id: info["device_address"] as? String ?? name, name: name,
                                                  kind: info["device_minorType"] as? String ?? "", percent: battery(info)))
                }
            }
        }
        return result.sorted { ($0.name, $0.id) < ($1.name, $1.id) }
    }

    /// Con due auricolari conta il più scarico. La custodia non interessa.
    private static func battery(_ info: [String: Any]) -> Int? {
        ["device_batteryLevelMain", "device_batteryLevelLeft", "device_batteryLevelRight"]
            .compactMap { info[$0] as? String }
            .compactMap { Int($0.filter(\.isNumber)) }
            .filter { (1...100).contains($0) }
            .min()
    }
}

/// I dispositivi collegati, riletti solo mentre il notch è aperto.
@MainActor
final class DevicesModel: ObservableObject {
    @Published private(set) var list: [BluetoothDevice] = []
    var isEnabled: @MainActor () -> Bool = { true }
    /// La sezione è sullo schermo: la pagina Musica può restare aperta per ore, e lì non serve rileggere.
    var isVisible: @MainActor () -> Bool = { true }
    /// Avvolge ogni cambiamento, per animarlo.
    var update: @MainActor (_ change: () -> Void) -> Void = { $0() }
    private var loop: Task<Void, Never>?
    private var isReading = false

    func start() {
        loop?.cancel()
        loop = Task { [weak self] in
            await self?.refresh()
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(10))
                if !Task.isCancelled, self?.isVisible() == true { await self?.refresh() }
            }
        }
    }

    func stop() {
        loop?.cancel()
        loop = nil
    }

    func refresh() async {
        guard isEnabled(), !isReading else { return }
        isReading = true
        let new = await Task.detached(priority: .userInitiated) { BluetoothDevice.connected() }.value
        isReading = false
        guard let new, new != list else { return }
        update { list = new }
    }
}

/// Sezione della pagina principale: un cerchio di carica per ogni dispositivo.
struct DevicesView: View {
    let devices: [BluetoothDevice]

    static let width: CGFloat = 90

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text(HomeWidget.devices.title).font(.system(size: px(13), weight: .semibold))
                Text("\(devices.count)").font(.system(size: px(12))).foregroundStyle(.secondary)
            }
            .frame(height: px(20))
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: px(7)) {
                    ForEach(devices) { row($0).transition(.opacity) }
                }
                .padding(px(1))   // il bordo dei cerchi non va tagliato
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .lineLimit(1)
    }

    /// Cerchio e percentuale, con il nome piccolo sotto: così la colonna resta stretta.
    private func row(_ device: BluetoothDevice) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: px(6)) {
                ZStack {
                    Circle().stroke(Color.white.opacity(0.16), lineWidth: px(2))
                    Circle()
                        .trim(from: 0, to: Double(device.percent ?? 0) / 100)
                        .stroke(device.isLow ? Color.red : Color.white, style: StrokeStyle(lineWidth: px(2), lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .opacity(device.percent == nil ? 0 : 1)
                    Image(systemName: device.icon).font(.system(size: px(9)))
                }
                .frame(width: px(22), height: px(22))
                if let percent = device.percent {
                    Text("\(percent)%")
                        .font(.system(size: px(13), weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(device.isLow ? Color.red : Color.white)
                }
            }
            Text(device.name)
                .font(.system(size: px(9)))
                .foregroundStyle(Color.white.opacity(0.55))
        }
        .help(device.name)
        .accessibilityElement(children: .combine)
    }
}
