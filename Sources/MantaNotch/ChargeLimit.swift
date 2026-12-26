import Foundation

/// Il limite di carica scelto in Impostazioni di Sistema → Batteria (da macOS 26.4).
///
/// Non c'è una funzione pubblica per leggerlo. Prima si chiede a PowerUI, da cui lo prende anche la
/// pagina Batteria di Apple; se non risponde si usa `pmset`, che però lo dichiara solo in carica.
/// Tutto è cercato e controllato mentre l'app è aperta: se un giorno sparisse, resta l'ultimo valore.
enum ChargeLimit {
    /// 100 se il limite è spento, nil se non si può sapere. È lenta: va chiamata fuori dal thread principale.
    static func read(isPlugged: Bool) -> Int? { fromPowerUI() ?? fromPmset(isPlugged) }

    // MARK: PowerUI

    private static let client: NSObject? = {
        guard dlopen("/System/Library/PrivateFrameworks/PowerUI.framework/PowerUI", RTLD_LAZY) != nil,
              let type = NSClassFromString("PowerUISmartChargeClient") as? NSObject.Type else { return nil }
        let start = NSSelectorFromString("initWithClientName:")
        guard type.instancesRespond(to: start),
              let empty = type.perform(NSSelectorFromString("alloc"))?.takeUnretainedValue() as? NSObject else { return nil }
        return empty.perform(start, with: "MantaNotch" as NSString)?.takeRetainedValue() as? NSObject
    }()

    private static func fromPowerUI() -> Int? {
        guard let limit = number(["getMCLLimitWithError:", "getMCLLimit"]), (20...100).contains(limit) else { return nil }
        // Il numero resta salvato anche con il limite spento.
        if let state = number(["isMCLCurrentlyEnabled:", "isMCLCurrentlyEnabledWithError:", "isMCLCurrentlyEnabled"]), state != 1 { return 100 }
        return limit
    }

    /// Chiama la prima funzione che esiste, senza argomenti o con il solo errore, e ne legge il numero.
    private static func number(_ names: [String]) -> Int? {
        guard let client, let type = object_getClass(client) else { return nil }
        for name in names {
            let selector = NSSelectorFromString(name)
            guard let method = class_getInstanceMethod(type, selector) else { continue }
            let count = method_getNumberOfArguments(method)   // i primi due sono fissi
            var failure: UnsafeRawPointer?
            if count == 3 {
                guard let raw = method_copyArgumentType(method, 2) else { continue }
                defer { free(raw) }
                guard String(cString: raw).contains("^@") else { continue }
            } else if count != 2 { continue }

            let result = method_copyReturnType(method)
            defer { free(result) }
            let kind = String(cString: result)
            let code = method_getImplementation(method)
            let value: UInt64
            if count == 3 {
                typealias Call = @convention(c) (NSObject, Selector, UnsafeMutablePointer<UnsafeRawPointer?>) -> UInt64
                guard "BcCsSiIqQ@".contains(kind) else { continue }
                value = unsafeBitCast(code, to: Call.self)(client, selector, &failure)
            } else {
                typealias Call = @convention(c) (NSObject, Selector) -> UInt64
                guard "BcCsSiIqQ@".contains(kind) else { continue }
                value = unsafeBitCast(code, to: Call.self)(client, selector)
            }
            guard failure == nil else { return nil }
            // I tipi piccoli occupano solo la prima parte del registro.
            switch kind {
            case "@":
                guard let pointer = UnsafeRawPointer(bitPattern: UInt(value)) else { return nil }
                return (Unmanaged<AnyObject>.fromOpaque(pointer).takeUnretainedValue() as? NSNumber)?.intValue
            case "B", "c", "C": return Int(value & 0xFF)
            case "s", "S": return Int(value & 0xFFFF)
            case "i", "I": return Int(value & 0xFFFF_FFFF)
            default: return Int(truncatingIfNeeded: value)
            }
        }
        return nil
    }

    // MARK: pmset

    private static func fromPmset(_ isPlugged: Bool) -> Int? {
        let process = Process()
        let output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
        process.arguments = ["-g", "battlimit"]
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return nil }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        // Nessun limite nell'elenco vuol dire 100 solo in carica: a batteria non compare mai.
        return parse(String(decoding: data, as: UTF8.self)) ?? (isPlugged ? 100 : nil)
    }

    /// Ogni limite è un blocco tra graffe: conta quello scelto a mano e ancora attivo.
    private static func parse(_ text: String) -> Int? {
        var result: Int?
        for block in text.components(separatedBy: "}")
        where block.contains("manualChargeLimit") && !block.contains("Terminated = 1") {
            guard let range = block.range(of: "chargeSocLimitSoc = [0-9]+", options: .regularExpression),
                  let value = Int(block[range].filter(\.isNumber)), (20...100).contains(value) else { continue }
            result = min(result ?? 100, value)
        }
        return result
    }
}
