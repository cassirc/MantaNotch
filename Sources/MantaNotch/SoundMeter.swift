import AppKit
import CoreAudio

/// Fa seguire alle barre la musica vera: misura quanto è forte il suono di Spotify o Musica, dai bassi agli acuti.
///
/// macOS la considera una registrazione: chiede il permesso e mostra il pallino viola mentre è attiva.
/// Il suono si misura e si butta via subito, niente viene salvato o inviato.
///
/// Con le cuffie Bluetooth non ascolta: macOS crede che l'app usi il microfono e la pressione sugli AirPods
/// diventa "disattiva microfono" invece di pausa. Le barre allora si muovono da sole.
@MainActor
final class SoundMeter {
    static var isSupported: Bool {
        if #available(macOS 14.4, *) { return true }
        return false
    }

    let levels = SoundLevels()
    /// Ascolto in corso; `AnyObject` perché esiste solo da macOS 14.4.
    private var tap: AnyObject?
    private var target: Player?
    private var change: Task<Void, Never>?
    private var isScreenAsleep = false

    init() {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                                                 mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        // L'ascolto è legato all'uscita: collegando le cuffie va rifatto.
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, .main) { @Sendable [weak self] _, _ in
            MainActor.assumeIsolated { self?.outputChanged() }
        }
        // A schermo spento nessuno guarda le barre: ascoltare consumerebbe per niente.
        for (name, isAsleep) in [(NSWorkspace.screensDidSleepNotification, true), (NSWorkspace.screensDidWakeNotification, false)] {
            NSWorkspace.shared.notificationCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.screenChanged(isAsleep: isAsleep) }
            }
        }
    }

    /// Ascolta questo player, o nessuno. Si può chiamare quante volte si vuole.
    func follow(_ player: Player?) {
        guard player != target, Self.isSupported else { return }
        target = player
        change?.cancel()
        guard let player else {
            // Qualche secondo di margine: aprendo e chiudendo il notch non si riparte ogni volta.
            change = Task { [weak self] in
                try? await Task.sleep(for: .seconds(3))
                if !Task.isCancelled { self?.stop() }
            }
            return
        }
        change = Task { [weak self] in await self?.start(player) }
    }

    private func screenChanged(isAsleep: Bool) {
        isScreenAsleep = isAsleep
        guard let target else { return }
        change?.cancel()
        if isAsleep { stop() } else { change = Task { [weak self] in await self?.start(target) } }
    }

    private func outputChanged() {
        guard let target else { return }
        change?.cancel()
        // Subito: finché l'ascolto è attivo i comandi delle cuffie non funzionano.
        stop()
        change = Task { [weak self] in
            // La nuova uscita ha bisogno di un attimo.
            try? await Task.sleep(for: .seconds(1))
            if !Task.isCancelled { await self?.start(target) }
        }
    }

    private func start(_ player: Player) async {
        guard #available(macOS 14.4, *) else { return }
        if let tap = tap as? SoundTap, tap.bundle == player.rawValue { return }
        stop()
        guard !isScreenAsleep, !SoundTap.isOnBluetooth else { return }
        let levels = levels
        for _ in 0..<8 {
            // La prima volta macOS chiede il permesso: non deve bloccare il notch.
            let new = await Task.detached(priority: .userInitiated) { SoundTap(player.rawValue, levels) }.value
            if Task.isCancelled {
                new?.stop()
                return
            }
            tap = new
            // Il player può non aver ancora iniziato a suonare, o il permesso non c'è ancora: si riprova.
            try? await Task.sleep(for: .seconds(new == nil ? 1 : 5))
            if Task.isCancelled || levels.isHearing { return }
            stop()
        }
        // Permesso negato: meglio non lasciare acceso il pallino viola per niente.
    }

    private func stop() {
        if #available(macOS 14.4, *) { (tap as? SoundTap)?.stop() }
        tap = nil
        levels.reset()
    }
}

/// Altezza delle sei barre, da 0 a 1. La scrive chi ascolta e la legge chi disegna.
final class SoundLevels: @unchecked Sendable {
    private let lock = NSLock()

    /// Confini delle sei bande, in hertz, e quanto alzare ognuna: nella musica gli acuti sono più deboli dei bassi.
    private static let edges: [Double] = [40, 120, 300, 800, 2000, 5000, 12000]
    private static let boost: [Double] = [0, 3, 6, 9, 13, 18]
    /// Bassi al centro e acuti ai lati.
    private static let order = [4, 2, 0, 1, 3, 5]

    private struct Band {
        var b = 0.0, a1 = 0.0, a2 = 0.0
        var x1 = 0.0, x2 = 0.0, y1 = 0.0, y2 = 0.0
        /// Livello medio dell'ultimo secondo.
        var average = 0.0
        var height = 0.0
    }
    private var bands: [Band] = []
    private var rate = 0.0
    /// Volume medio degli ultimi secondi, in decibel.
    private var loudness = -14.0
    private var lastSound = Date.distantPast
    /// Senza permesso macOS consegna solo silenzio.
    private var hasHeard = false

    /// nil se non si sente niente: le barre tornano a muoversi da sole.
    var heights: [CGFloat]? {
        lock.lock()
        defer { lock.unlock() }
        guard hasHeard, bands.count == Self.order.count else { return nil }
        // Se l'ascolto si interrompe le barre si abbassano, senza restare a metà.
        let isStale = Date().timeIntervalSince(lastSound) > 0.5
        return Self.order.map { isStale ? 0 : CGFloat(bands[$0].height) }
    }

    var isHearing: Bool {
        lock.lock()
        defer { lock.unlock() }
        return hasHeard
    }

    func prepare(rate: Double) {
        lock.lock()
        defer { lock.unlock() }
        self.rate = rate
        bands = zip(Self.edges, Self.edges.dropFirst()).map { low, high in
            let center = (low * high).squareRoot()
            let angle = 2 * Double.pi * center / rate
            let width = sin(angle) / 2 * (high - low) / center
            return Band(b: width / (1 + width), a1: -2 * cos(angle) / (1 + width), a2: (1 - width) / (1 + width))
        }
        loudness = -14
        hasHeard = false
    }

    func reset() {
        lock.lock()
        defer { lock.unlock() }
        bands = []
        hasHeard = false
    }

    func add(_ samples: UnsafePointer<Float>, count: Int, step: Int) {
        guard count > 0 else { return }
        lock.lock()
        defer { lock.unlock() }
        guard rate > 0, !bands.isEmpty else { return }
        let time = Double(count) / rate
        var energy = 0.0
        for i in 0..<count {
            let x = Double(samples[i * step])
            energy += x * x
        }
        let volume = 10 * log10(energy / Double(count) + 1e-10)
        lastSound = Date()
        if volume > -60 {
            hasHeard = true
            loudness += (volume - loudness) * min(1, time / 12)
        }
        // Compensa solo in parte un volume basso: una canzone tranquilla resta più bassa di una forte.
        let gain = min(10, max(0, 0.4 * (-14 - loudness)))

        for k in bands.indices {
            var band = bands[k]
            var power = 0.0
            for i in 0..<count {
                let x = Double(samples[i * step])
                let y = band.b * (x - band.x2) - band.a1 * band.y1 - band.a2 * band.y2
                band.x2 = band.x1
                band.x1 = x
                band.y2 = band.y1
                band.y1 = y
                power += y * y
            }
            let decibels = 10 * log10(power / Double(count) + 1e-10) + Self.boost[k] + gain
            let level = min(1.1, max(0, (decibels + 46) / 34))
            band.average += (level - band.average) * min(1, time / 0.9)
            // L'altezza segue l'intensità; il movimento segue i colpi, più ampio nella musica forte.
            let hit = 2.8 * (level - band.average) * (0.3 + 0.8 * band.average)
            let goal = min(1, max(0, 0.6 * band.average + hit))
            // Sale di scatto e scende piano.
            band.height += (goal - band.height) * (1 - exp(-time / (goal > band.height ? 0.025 : 0.17)))
            bands[k] = band
        }
    }
}

/// L'ascolto di una sola app, attraverso un dispositivo audio privato e temporaneo. La musica non cambia.
@available(macOS 14.4, *)
private final class SoundTap: @unchecked Sendable {
    let bundle: String
    private var tap = AudioObjectID(kAudioObjectUnknown)
    private var device = AudioObjectID(kAudioObjectUnknown)
    private var process: AudioDeviceIOProcID?
    private let queue = DispatchQueue(label: "io.github.mantanotch.sound", qos: .userInteractive)

    init?(_ bundle: String, _ levels: SoundLevels) {
        self.bundle = bundle
        let system = AudioObjectID(kAudioObjectSystemObject)
        let sources = Self.objects(system, kAudioHardwarePropertyProcessObjectList).filter {
            Self.text($0, kAudioProcessPropertyBundleID)?.hasPrefix(bundle) == true
        }
        guard !sources.isEmpty, let output = Self.clock(system),
              let outputID = Self.text(output, kAudioDevicePropertyDeviceUID) else { return nil }

        let description = CATapDescription(monoMixdownOfProcesses: sources)
        description.uuid = UUID()
        description.name = "MantaNotch"
        description.isPrivate = true
        description.muteBehavior = .unmuted
        guard AudioHardwareCreateProcessTap(description, &tap) == noErr else { return nil }

        let settings: [String: Any] = [
            kAudioAggregateDeviceNameKey: "MantaNotch",
            kAudioAggregateDeviceUIDKey: UUID().uuidString,
            kAudioAggregateDeviceMainSubDeviceKey: outputID,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: outputID]],
            kAudioAggregateDeviceTapListKey: [[kAudioSubTapUIDKey: description.uuid.uuidString,
                                               kAudioSubTapDriftCompensationKey: true] as [String: Any]],
        ]
        guard AudioHardwareCreateAggregateDevice(settings as CFDictionary, &device) == noErr else {
            stop()
            return nil
        }
        levels.prepare(rate: Self.rate(device) ?? 48000)

        let status = AudioDeviceCreateIOProcIDWithBlock(&process, device, queue) { _, input, _, _, _ in
            // Gli eventuali ingressi della scheda audio vengono prima: la musica è sempre l'ultimo.
            let buffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
            guard let buffer = buffers.last, let data = buffer.mData else { return }
            let channels = max(1, Int(buffer.mNumberChannels))
            levels.add(data.assumingMemoryBound(to: Float.self),
                       count: Int(buffer.mDataByteSize) / MemoryLayout<Float>.size / channels, step: channels)
        }
        guard status == noErr, AudioDeviceStart(device, process) == noErr else {
            stop()
            return nil
        }
    }

    func stop() {
        if device != kAudioObjectUnknown {
            if let process {
                AudioDeviceStop(device, process)
                AudioDeviceDestroyIOProcID(device, process)
            }
            AudioHardwareDestroyAggregateDevice(device)
        }
        if tap != kAudioObjectUnknown { AudioHardwareDestroyProcessTap(tap) }
        process = nil
        device = AudioObjectID(kAudioObjectUnknown)
        tap = AudioObjectID(kAudioObjectUnknown)
    }

    deinit { stop() }

    // MARK: CoreAudio

    /// La musica esce da cuffie o casse Bluetooth.
    static var isOnBluetooth: Bool {
        objects(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDefaultOutputDevice).first.map(isBluetooth) ?? false
    }

    /// L'uscita che dà il tempo all'ascolto. Cuffie Bluetooth e schede con un microfono non si toccano:
    /// al loro posto si usano gli altoparlanti del Mac, che restano muti.
    private static func clock(_ system: AudioObjectID) -> AudioObjectID? {
        let current = objects(system, kAudioHardwarePropertyDefaultOutputDevice).first
        if let current, !isBluetooth(current), !hasInput(current) { return current }
        let speakers = objects(system, kAudioHardwarePropertyDevices).first {
            transport($0) == kAudioDeviceTransportTypeBuiltIn && !hasInput($0)
                && !objects($0, kAudioDevicePropertyStreams, kAudioObjectPropertyScopeOutput).isEmpty
        }
        return speakers ?? current
    }

    private static func hasInput(_ device: AudioObjectID) -> Bool {
        !objects(device, kAudioDevicePropertyStreams, kAudioObjectPropertyScopeInput).isEmpty
    }

    private static func transport(_ device: AudioObjectID) -> UInt32? { objects(device, kAudioDevicePropertyTransportType).first }

    private static func isBluetooth(_ device: AudioObjectID) -> Bool {
        let type = transport(device)
        return type == kAudioDeviceTransportTypeBluetooth || type == kAudioDeviceTransportTypeBluetoothLE
    }

    private static func address(_ selector: AudioObjectPropertySelector,
                                _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    private static func objects(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector,
                                _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> [AudioObjectID] {
        var query = address(selector, scope)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(object, &query, 0, nil, &size) == noErr, size > 0 else { return [] }
        var list = [AudioObjectID](repeating: AudioObjectID(kAudioObjectUnknown), count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(object, &query, 0, nil, &size, &list) == noErr else { return [] }
        return Array(list.prefix(Int(size) / MemoryLayout<AudioObjectID>.size))
    }

    private static func text(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
        var query = address(selector)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        let status = withUnsafeMutablePointer(to: &value) {
            AudioObjectGetPropertyData(object, &query, 0, nil, &size, $0)
        }
        guard status == noErr, let value else { return nil }
        return value.takeRetainedValue() as String
    }

    private static func rate(_ device: AudioObjectID) -> Double? {
        var query = address(kAudioDevicePropertyNominalSampleRate)
        var value = 0.0
        var size = UInt32(MemoryLayout<Double>.size)
        guard AudioObjectGetPropertyData(device, &query, 0, nil, &size, &value) == noErr, value > 0 else { return nil }
        return value
    }
}
