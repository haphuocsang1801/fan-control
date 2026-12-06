import Foundation
import IOKit
import CSMC

public enum SMCError: LocalizedError, Sendable {
    case serviceNotFound
    case openFailed(kern_return_t)
    case keyNotFound(String)
    case readFailed(String, kern_return_t, UInt8)
    case writeFailed(String, kern_return_t, UInt8)
    case permissionDenied(String)
    case invalidFanIndex(Int)
    case unsupportedType(String)

    public var errorDescription: String? {
        switch self {
        case .serviceNotFound:
            return "AppleSMC IOKit service not found."
        case .openFailed(let kr):
            return "Failed to open AppleSMC connection (kern_return=\(kr))."
        case .keyNotFound(let key):
            return "SMC key '\(key)' not found."
        case .readFailed(let key, let kr, let res):
            return "Failed to read SMC key '\(key)' (kr=\(kr), result=\(res))."
        case .writeFailed(let key, let kr, let res):
            return "Failed to write SMC key '\(key)' (kr=\(kr), result=\(res))."
        case .permissionDenied(let key):
            return "Root privileges required to write SMC key '\(key)'."
        case .invalidFanIndex(let idx):
            return "Invalid fan index \(idx)."
        case .unsupportedType(let t):
            return "Unsupported SMC data type '\(t)'."
        }
    }
}

public struct SMCValue: Sendable {
    public let key: String
    public let dataType: String
    public let dataSize: UInt32
    public let bytes: [UInt8]

    public var asUInt8: UInt8? {
        bytes.first
    }

    public var asUInt16: UInt16? {
        guard bytes.count >= 2 else { return nil }
        return (UInt16(bytes[0]) << 8) | UInt16(bytes[1])
    }

    public var asUInt32: UInt32? {
        guard bytes.count >= 4 else { return nil }
        return (UInt32(bytes[0]) << 24)
            | (UInt32(bytes[1]) << 16)
            | (UInt32(bytes[2]) << 8)
            | UInt32(bytes[3])
    }

    public var asDouble: Double? {
        switch dataType {
        case "flt ":
            guard bytes.count >= 4 else { return nil }
            let val = bytes.withUnsafeBytes { $0.load(as: Float32.self) }
            guard val.isFinite else { return nil }
            return Double(val)
        case "fpe2":
            guard bytes.count >= 2 else { return nil }
            let raw = (UInt16(bytes[0]) << 8) | UInt16(bytes[1])
            return Double(raw) / 4.0
        case "sp78":
            guard bytes.count >= 2 else { return nil }
            let raw = Int16(bitPattern: (UInt16(bytes[0]) << 8) | UInt16(bytes[1]))
            return Double(raw) / 256.0
        case "sp87":
            guard bytes.count >= 2 else { return nil }
            let raw = Int16(bitPattern: (UInt16(bytes[0]) << 8) | UInt16(bytes[1]))
            return Double(raw) / 128.0
        case "sp5a":
            guard bytes.count >= 2 else { return nil }
            let raw = Int16(bitPattern: (UInt16(bytes[0]) << 8) | UInt16(bytes[1]))
            return Double(raw) / 1024.0
        case "ui8 ":
            return asUInt8.map(Double.init)
        case "ui16":
            return asUInt16.map(Double.init)
        case "ui32":
            return asUInt32.map(Double.init)
        case "si8 ":
            guard let b = bytes.first else { return nil }
            return Double(Int8(bitPattern: b))
        case "si16":
            guard bytes.count >= 2 else { return nil }
            let raw = Int16(bitPattern: (UInt16(bytes[0]) << 8) | UInt16(bytes[1]))
            return Double(raw)
        default:
            return nil
        }
    }

    public var asFanDescription: String? {
        guard dataType == "fds ", bytes.count > 4 else { return nil }
        let nameBytes = bytes.dropFirst(4).prefix(while: { $0 != 0 })
        let str = String(bytes: nameBytes, encoding: .ascii)?.trimmingCharacters(in: .whitespacesAndNewlines)
        return (str?.isEmpty == false) ? str : nil
    }
}

public final class SMCClient: @unchecked Sendable {
    private let lock = NSLock()
    private var conn: io_connect_t = 0
    private var keyInfoCache: [String: (dataSize: UInt32, dataType: UInt32)] = [:]
    private var unlockedFtst = false

    public init() throws {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        guard service != 0 else {
            throw SMCError.serviceNotFound
        }
        defer { IOObjectRelease(service) }
        var connection: io_connect_t = 0
        let kr = IOServiceOpen(service, mach_task_self_, 0, &connection)
        guard kr == KERN_SUCCESS else {
            throw SMCError.openFailed(kr)
        }
        self.conn = connection
    }

    deinit {
        if conn != 0 {
            IOServiceClose(conn)
            conn = 0
        }
    }

    // MARK: - FourCC helpers

    public static func fourCC(_ s: String) -> UInt32 {
        var result: UInt32 = 0
        let utf8 = Array(s.utf8)
        for i in 0..<4 {
            let b: UInt8 = i < utf8.count ? utf8[i] : 0x20
            result = (result << 8) | UInt32(b)
        }
        return result
    }

    public static func fromFourCC(_ value: UInt32) -> String {
        let bytes: [UInt8] = [
            UInt8((value >> 24) & 0xFF),
            UInt8((value >> 16) & 0xFF),
            UInt8((value >> 8) & 0xFF),
            UInt8(value & 0xFF)
        ]
        return String(bytes: bytes, encoding: .ascii) ?? "????"
    }

    // MARK: - Raw SMC operations

    private func getKeyInfoLocked(_ key: String) throws -> (dataSize: UInt32, dataType: UInt32) {
        if let cached = keyInfoCache[key] {
            return cached
        }
        var input = SMCKeyData_t()
        var output = SMCKeyData_t()
        input.key = Self.fourCC(key)
        input.data8 = UInt8(SMC_CMD_READ_KEYINFO)

        let kr = csmc_call(conn, &input, &output)
        guard kr == KERN_SUCCESS else {
            throw SMCError.readFailed(key, kr, output.result)
        }
        guard output.result == 0, output.keyInfo.dataSize > 0 else {
            throw SMCError.keyNotFound(key)
        }
        let info = (output.keyInfo.dataSize, output.keyInfo.dataType)
        keyInfoCache[key] = info
        return info
    }

    public func keyExists(_ key: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return (try? getKeyInfoLocked(key)) != nil
    }

    public func readKey(_ key: String) throws -> SMCValue {
        lock.lock()
        defer { lock.unlock() }
        return try readKeyLocked(key)
    }

    private func readKeyLocked(_ key: String) throws -> SMCValue {
        let info = try getKeyInfoLocked(key)
        var input = SMCKeyData_t()
        var output = SMCKeyData_t()
        input.key = Self.fourCC(key)
        input.keyInfo.dataSize = info.dataSize
        input.data8 = UInt8(SMC_CMD_READ_BYTES)

        let kr = csmc_call(conn, &input, &output)
        guard kr == KERN_SUCCESS, output.result == 0 else {
            throw SMCError.readFailed(key, kr, output.result)
        }

        let count = min(Int(info.dataSize), 32)
        let bytes = withUnsafeBytes(of: output.bytes) { Array($0.prefix(count)) }
        return SMCValue(
            key: key,
            dataType: Self.fromFourCC(info.dataType),
            dataSize: info.dataSize,
            bytes: bytes
        )
    }

    public func writeKey(_ key: String, bytes: [UInt8]) throws {
        lock.lock()
        defer { lock.unlock() }
        try writeKeyLocked(key, bytes: bytes)
    }

    private func writeKeyLocked(_ key: String, bytes: [UInt8]) throws {
        let info = try getKeyInfoLocked(key)
        var input = SMCKeyData_t()
        var output = SMCKeyData_t()
        input.key = Self.fourCC(key)
        input.keyInfo.dataSize = info.dataSize
        input.keyInfo.dataType = info.dataType
        input.data8 = UInt8(SMC_CMD_WRITE_BYTES)

        withUnsafeMutableBytes(of: &input.bytes) { buf in
            let count = min(bytes.count, min(Int(info.dataSize), 32))
            for i in 0..<count {
                buf[i] = bytes[i]
            }
        }

        let kr = csmc_call(conn, &input, &output)
        if kr == kIOReturnNotPrivileged || output.result == 133 {
            throw SMCError.permissionDenied(key)
        }
        guard kr == KERN_SUCCESS, output.result == 0 else {
            throw SMCError.writeFailed(key, kr, output.result)
        }
    }

    public func enumerateKeys(prefix: String? = nil) -> [String] {
        lock.lock()
        defer { lock.unlock() }

        guard let countVal = try? readKeyLocked("#KEY"),
              let total = countVal.asUInt32, total > 0, total < 100_000 else {
            return []
        }

        var keys: [String] = []
        keys.reserveCapacity(Int(total))
        for i in 0..<total {
            var input = SMCKeyData_t()
            var output = SMCKeyData_t()
            input.data8 = UInt8(SMC_CMD_READ_INDEX)
            input.data32 = i
            let kr = csmc_call(conn, &input, &output)
            if kr == KERN_SUCCESS && output.result == 0 {
                let name = Self.fromFourCC(output.key)
                if let prefix {
                    if name.hasPrefix(prefix) {
                        keys.append(name)
                    }
                } else {
                    keys.append(name)
                }
            }
        }
        return keys
    }

    // MARK: - Fan Reading

    public func fanCount() -> Int {
        guard let val = try? readKey("FNum"), let n = val.asUInt8 else {
            return 0
        }
        return Int(n)
    }

    public func readFans() -> [FanSnapshot] {
        let count = fanCount()
        guard count > 0 else { return [] }

        let forceMask: UInt16? = (try? readKey("FS! "))?.asUInt16
        var fans: [FanSnapshot] = []
        fans.reserveCapacity(count)

        for i in 0..<count {
            let actual = (try? readKey("F\(i)Ac"))?.asDouble ?? 0
            let minRPM = (try? readKey("F\(i)Mn"))?.asDouble ?? 0
            let maxRPM = (try? readKey("F\(i)Mx"))?.asDouble ?? 6000
            let target = (try? readKey("F\(i)Tg"))?.asDouble ?? actual

            let mode: FanHardwareMode
            if let mdVal = (try? readKey("F\(i)Md"))?.asUInt8 {
                mode = FanHardwareMode(rawValue: Int(mdVal)) ?? (mdVal == 1 ? .manual : .auto)
            } else if let mask = forceMask {
                mode = ((mask & (1 << i)) != 0) ? .manual : .auto
            } else {
                mode = .auto
            }

            let name: String
            if let desc = (try? readKey("F\(i)ID"))?.asFanDescription {
                name = desc
            } else {
                name = Self.defaultFanName(index: i, totalFans: count)
            }

            fans.append(FanSnapshot(
                id: i,
                name: name,
                currentRPM: actual,
                minRPM: minRPM,
                maxRPM: maxRPM,
                targetRPM: target,
                hardwareMode: mode
            ))
        }
        return fans
    }

    private static func defaultFanName(index: Int, totalFans: Int) -> String {
        if totalFans == 1 {
            return "Main Fan"
        } else if totalFans == 2 {
            return index == 0 ? "Left side" : "Right side"
        }
        return "Fan \(index + 1)"
    }

    // MARK: - Fan Writing (Requires Root)

    private func encodeRPM(_ rpm: Double, dataType: String) throws -> [UInt8] {
        switch dataType {
        case "flt ":
            var f = Float32(rpm)
            return withUnsafeBytes(of: &f) { Array($0) }
        case "fpe2":
            let clamped = max(0, min(rpm, 16383.0))
            let raw = UInt16((clamped * 4.0).rounded())
            return [UInt8((raw >> 8) & 0xFF), UInt8(raw & 0xFF)]
        case "ui16":
            let raw = UInt16(max(0, min(rpm, 65535.0)).rounded())
            return [UInt8((raw >> 8) & 0xFF), UInt8(raw & 0xFF)]
        default:
            throw SMCError.unsupportedType(dataType)
        }
    }

    public func setFanManual(index: Int, targetRPM: Double) throws {
        lock.lock()
        defer { lock.unlock() }

        let count = Int((try? readKeyLocked("FNum"))?.asUInt8 ?? 0)
        guard index >= 0 && index < count else {
            throw SMCError.invalidFanIndex(index)
        }

        let minRPM = (try? readKeyLocked("F\(index)Mn"))?.asDouble ?? 0
        let maxRPM = (try? readKeyLocked("F\(index)Mx"))?.asDouble ?? 6500
        let clampedRPM = min(max(targetRPM, minRPM), maxRPM)

        let modeKey = "F\(index)Md"
        let targetKey = "F\(index)Tg"

        if (try? getKeyInfoLocked(modeKey)) != nil {
            // Apple Silicon / T2 Macs use F{i}Md (1 = manual)
            do {
                try writeKeyLocked(modeKey, bytes: [1])
            } catch {
                // On M3/M4/M5 Macs, thermalmonitord may reject F{i}Md until Ftst=1 unlocks diagnostic mode
                if (try? getKeyInfoLocked("Ftst")) != nil {
                    try writeKeyLocked("Ftst", bytes: [1])
                    unlockedFtst = true
                    Thread.sleep(forTimeInterval: 0.35)
                    try writeKeyLocked(modeKey, bytes: [1])
                } else {
                    throw error
                }
            }
        } else if let fsInfo = try? getKeyInfoLocked("FS! ") {
            // Legacy Intel Macs use FS! bitmask
            let currentMask = (try? readKeyLocked("FS! "))?.asUInt16 ?? 0
            let nextMask = currentMask | UInt16(1 << index)
            if fsInfo.dataSize == 2 {
                try writeKeyLocked("FS! ", bytes: [UInt8((nextMask >> 8) & 0xFF), UInt8(nextMask & 0xFF)])
            } else {
                try writeKeyLocked("FS! ", bytes: [UInt8(nextMask & 0xFF)])
            }
        }

        let targetInfo = try getKeyInfoLocked(targetKey)
        let targetType = Self.fromFourCC(targetInfo.dataType)
        let encoded = try encodeRPM(clampedRPM, dataType: targetType)
        try writeKeyLocked(targetKey, bytes: encoded)
    }

    public func setFanAuto(index: Int) throws {
        lock.lock()
        defer { lock.unlock() }

        let count = Int((try? readKeyLocked("FNum"))?.asUInt8 ?? 0)
        guard index >= 0 && index < count else {
            throw SMCError.invalidFanIndex(index)
        }

        let modeKey = "F\(index)Md"
        if (try? getKeyInfoLocked(modeKey)) != nil {
            try writeKeyLocked(modeKey, bytes: [0])
        }
        if let fsInfo = try? getKeyInfoLocked("FS! ") {
            let currentMask = (try? readKeyLocked("FS! "))?.asUInt16 ?? 0
            let nextMask = currentMask & ~UInt16(1 << index)
            if fsInfo.dataSize == 2 {
                try writeKeyLocked("FS! ", bytes: [UInt8((nextMask >> 8) & 0xFF), UInt8(nextMask & 0xFF)])
            } else {
                try writeKeyLocked("FS! ", bytes: [UInt8(nextMask & 0xFF)])
            }
        }

        // If all fans are back to auto and we unlocked Ftst, restore Ftst=0
        if unlockedFtst {
            var anyManual = false
            for i in 0..<count {
                if let md = (try? readKeyLocked("F\(i)Md"))?.asUInt8, md == 1 {
                    anyManual = true
                    break
                }
            }
            if !anyManual {
                try? writeKeyLocked("Ftst", bytes: [0])
                unlockedFtst = false
            }
        }
    }

    public func resetAllFansToAuto() {
        let count = fanCount()
        for i in 0..<count {
            try? setFanAuto(index: i)
        }
        lock.lock()
        defer { lock.unlock() }
        if unlockedFtst {
            try? writeKeyLocked("Ftst", bytes: [0])
            unlockedFtst = false
        }
    }
}
