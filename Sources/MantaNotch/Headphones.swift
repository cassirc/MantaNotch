import CoreAudio
import Foundation

/// Avvisa quando si collegano cuffie o casse Bluetooth.
@MainActor
final class HeadphonesModel {
    /// `percent` è nil se le cuffie non comunicano la batteria.
    var onConnect: (@MainActor (_ name: String, _ icon: String, _ percent: Int?) -> Void)?
    /// L'avviso di macOS non si può spegnere: il nostro esce un po' dopo, quando quello si è già letto.
    private static let delay = 3.0
    /// Da qui in giù la scritta diventa rossa.
    nonisolated static let lowPercent = BluetoothDevice.lowPercent
    /// Uscita audio in uso, e cuffie Bluetooth collegate (codice e nome).
    private var current: AudioObjectID?
    private var known: [String: String]
    private var lastSeen: [String: Date] = [:]
    private var levels: [String: Int] = [:]

    init() {
        current = Self.defaultOutput()
        known = Self.connected()
        // Si guardano sia i dispositivi sia l'uscita: a volte le cuffie si collegano senza diventare l'uscita,
        // a volte erano già nell'elenco e cambia solo l'uscita.
        for selector in [kAudioHardwarePropertyDevices, kAudioHardwarePropertyDefaultOutputDevice] {
            var address = Self.address(selector)
            AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, .main) { @Sendable [weak self] _, _ in
                MainActor.assumeIsolated { self?.checkTwice() }
            }
        }
    }

    /// Appena comparse, le cuffie possono non avere ancora nome e uscita: si ricontrolla poco dopo.
    private func checkTwice() {
        check()
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.5))
            self?.check()
        }
    }

    private func check() {
        let now = Self.connected()
        for (id, name) in now where known[id] == nil { announce(id, name) }
        known = now
        let device = Self.defaultOutput()
        guard device != current else { return }
        current = device
        if let device, let id = Self.text(device, kAudioDevicePropertyDeviceUID), let name = now[id] { announce(id, name) }
    }

    private func announce(_ id: String, _ name: String) {
        // Un collegamento fa cambiare più cose insieme: conta una volta.
        if let last = lastSeen[id], Date().timeIntervalSince(last) < 5 { return }
        lastSeen[id] = Date()
        levels[id] = nil
        Task { [weak self] in
            // La batteria si conosce qualche istante dopo il collegamento: si prova mentre si aspetta.
            for _ in 0..<4 {
                if let percent = await Task.detached(priority: .userInitiated, operation: { HeadphonesModel.battery(name) }).value {
                    self?.levels[id] = percent
                    return
                }
                try? await Task.sleep(for: .seconds(0.4))
            }
        }
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.delay))
            // Scollegate nel frattempo: niente avviso.
            guard let self, Self.connected()[id] != nil else { return }
            self.onConnect?(name, Self.icon(name), self.levels[id])
        }
    }

    // MARK: Batteria

    /// È lenta: va chiamata fuori dal thread principale.
    nonisolated private static func battery(_ name: String) -> Int? {
        guard let devices = BluetoothDevice.connected() else { return nil }
        if let device = devices.first(where: { $0.name == name }) { return device.percent }
        // Nome scritto in modo diverso: vale solo se c'è un unico paio di cuffie collegato.
        let others = devices.filter(\.isHeadphones)
        return others.count == 1 ? others[0].percent : nil
    }

    nonisolated static func icon(_ name: String) -> String {
        let name = name.lowercased()
        if name.contains("airpods pro") { return "airpodspro" }
        if name.contains("airpods max") { return "airpodsmax" }
        if name.contains("airpods") { return "airpods" }
        if name.contains("beats") { return "beats.headphones" }
        return "headphones"
    }

    // MARK: CoreAudio

    private static func address(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal,
                                   mElement: kAudioObjectPropertyElementMain)
    }

    private static func number(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> UInt32? {
        var query = address(selector)
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(object, &query, 0, nil, &size, &value) == noErr ? value : nil
    }

    private static func defaultOutput() -> AudioObjectID? {
        number(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDefaultOutputDevice)
    }

    /// Cuffie e casse Bluetooth che possono suonare adesso.
    private static func connected() -> [String: String] {
        var result: [String: String] = [:]
        for device in list(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDevices, kAudioObjectPropertyScopeGlobal)
        where isBluetooth(device) && !list(device, kAudioDevicePropertyStreams, kAudioObjectPropertyScopeOutput).isEmpty {
            if let id = text(device, kAudioDevicePropertyDeviceUID), let name = text(device, kAudioObjectPropertyName) { result[id] = name }
        }
        return result
    }

    private static func list(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector,
                             _ scope: AudioObjectPropertyScope) -> [AudioObjectID] {
        var query = address(selector)
        query.mScope = scope
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(object, &query, 0, nil, &size) == noErr, size > 0 else { return [] }
        var items = [AudioObjectID](repeating: AudioObjectID(kAudioObjectUnknown), count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(object, &query, 0, nil, &size, &items) == noErr else { return [] }
        return Array(items.prefix(Int(size) / MemoryLayout<AudioObjectID>.size))
    }

    private static func isBluetooth(_ device: AudioObjectID) -> Bool {
        let type = number(device, kAudioDevicePropertyTransportType)
        return type == kAudioDeviceTransportTypeBluetooth || type == kAudioDeviceTransportTypeBluetoothLE
    }

    private static func text(_ device: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
        var query = address(selector)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        let status = withUnsafeMutablePointer(to: &value) {
            AudioObjectGetPropertyData(device, &query, 0, nil, &size, $0)
        }
        guard status == noErr, let value else { return nil }
        return value.takeRetainedValue() as String
    }
}
