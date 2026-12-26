import AppKit
import ColorSync

/// Le scrivanie e gli spazi a schermo intero di uno schermo.
///
/// macOS non ha funzioni pubbliche per questo: misurare le finestre non basta, perché con il notch
/// quelle a schermo intero si fermano più in basso, e un pannello che sta su tutte le scrivanie
/// finisce anche sopra lo schermo intero. Si usano funzioni interne, cercate mentre l'app è aperta:
/// se un giorno sparissero, l'app torna al comportamento normale.
@MainActor
enum Spaces {
    private typealias Connection = @convention(c) () -> Int32
    private typealias CopySpaces = @convention(c) (Int32) -> UnsafeRawPointer?
    private typealias ActiveSpace = @convention(c) (Int32) -> UInt64
    private typealias SpaceType = @convention(c) (Int32, UInt64) -> Int32

    private typealias Change = @convention(c) (Int32, CFArray, CFArray) -> Void
    private typealias SpacesOf = @convention(c) (Int32, Int32, CFArray) -> UnsafeRawPointer?

    private static let connection = symbol("MainConnectionID", Connection.self)
    private static let copySpaces = symbol("CopyManagedDisplaySpaces", CopySpaces.self)
    private static let activeSpace = symbol("GetActiveSpace", ActiveSpace.self)
    private static let spaceType = symbol("SpaceGetType", SpaceType.self)
    private static let add = symbol("AddWindowsToSpaces", Change.self)
    private static let remove = symbol("RemoveWindowsFromSpaces", Change.self)
    private static let spacesOf = symbol("CopySpacesForWindows", SpacesOf.self)
    private static let fullScreen = 4

    static func isFullScreen(_ screen: NSScreen) -> Bool? {
        guard let connection = connection?() else { return nil }
        if let space = display(screen)?["Current Space"] as? [String: Any], let type = space["type"] as? Int {
            return type == fullScreen
        }
        guard let space = activeSpace?(connection), let type = spaceType?(connection, space) else { return nil }
        return Int(type) == fullScreen
    }

    /// Mette la finestra in tutte le scrivanie e la toglie dagli spazi a schermo intero.
    /// Dice se ha funzionato.
    static func keepOnDesktops(_ window: NSWindow, _ screen: NSScreen) -> Bool {
        guard let connection = connection?(), let add, let remove, let spacesOf, window.windowNumber > 0,
              let spaces = display(screen)?["Spaces"] as? [[String: Any]] else { return false }
        let windows = [NSNumber(value: window.windowNumber)] as CFArray
        func present() -> Set<UInt64> {
            guard let raw = spacesOf(connection, 7, windows) else { return [] }   // 7 = tutti gli spazi
            let list = Unmanaged<CFArray>.fromOpaque(raw).takeRetainedValue() as? [NSNumber] ?? []
            return Set(list.map(\.uint64Value))
        }
        var desktops: Set<UInt64> = [], others: Set<UInt64> = []
        for space in spaces {
            guard let id = (space["id64"] as? NSNumber)?.uint64Value, let type = space["type"] as? Int else { continue }
            if type == 0 { desktops.insert(id) } else { others.insert(id) }
        }
        guard !desktops.isEmpty else { return false }

        let now = present()
        let missing = desktops.subtracting(now), extra = now.intersection(others)
        if !missing.isEmpty { add(connection, windows, missing.map { NSNumber(value: $0) } as CFArray) }
        if !extra.isEmpty { remove(connection, windows, extra.map { NSNumber(value: $0) } as CFArray) }
        return missing.isEmpty || desktops.isSubset(of: present())
    }

    private static func display(_ screen: NSScreen) -> [String: Any]? {
        guard let connection = connection?(), let raw = copySpaces?(connection),
              let displays = Unmanaged<CFArray>.fromOpaque(raw).takeRetainedValue() as? [[String: Any]] else { return nil }
        let id = identifier(of: screen)
        // Con gli spazi condivisi tra gli schermi c'è una sola voce.
        return displays.first { $0["Display Identifier"] as? String == id } ?? (displays.count == 1 ? displays[0] : nil)
    }

    private static func identifier(of screen: NSScreen) -> String? {
        let key = NSDeviceDescriptionKey("NSScreenNumber")
        guard let number = screen.deviceDescription[key] as? NSNumber,
              let uuid = CGDisplayCreateUUIDFromDisplayID(number.uint32Value)?.takeRetainedValue() else { return nil }
        return CFUUIDCreateString(nil, uuid) as String?
    }

    private static func symbol<T>(_ name: String, _ type: T.Type) -> T? {
        let everywhere = UnsafeMutableRawPointer(bitPattern: -2)   // RTLD_DEFAULT
        for prefix in ["CGS", "SLS"] {
            if let found = dlsym(everywhere, prefix + name) { return unsafeBitCast(found, to: type) }
        }
        return nil
    }
}
