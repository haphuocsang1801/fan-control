import Foundation

public enum TemperatureUnit: String, Codable, CaseIterable, Sendable {
    case celsius = "°C"
    case fahrenheit = "°F"

    public func format(_ celsius: Double, decimals: Int = 1) -> String {
        let val = convert(celsius)
        return String(format: "%.\(decimals)f%@", val, rawValue)
    }

    public func convert(_ celsius: Double) -> Double {
        switch self {
        case .celsius: return celsius
        case .fahrenheit: return celsius * 9.0 / 5.0 + 32.0
        }
    }

    public func toCelsius(_ value: Double) -> Double {
        switch self {
        case .celsius: return value
        case .fahrenheit: return (value - 32.0) * 5.0 / 9.0
        }
    }
}

public enum FanHardwareMode: Int, Codable, Sendable {
    case auto = 0
    case manual = 1
    case systemManaged = 3

    public var isManual: Bool {
        self == .manual
    }
}

public enum FanControlMode: Codable, Equatable, Hashable, Sendable {
    case auto
    case constantRPM(Double)
    case sensorBased(sensorID: String, startTempC: Double, maxTempC: Double)

    public var shortLabel: String {
        switch self {
        case .auto:
            return "Auto"
        case .constantRPM(let rpm):
            return "Constant \(Int(rpm.rounded())) RPM"
        case .sensorBased(_, let start, let max):
            return "Sensor (\(Int(start))°–\(Int(max))°C)"
        }
    }

    public func detailedLabel(sensorName: String?, unit: TemperatureUnit) -> String {
        switch self {
        case .auto:
            return "Auto (System)"
        case .constantRPM(let rpm):
            return "Constant \(Int(rpm.rounded())) RPM"
        case .sensorBased(let id, let start, let max):
            let name = sensorName ?? id
            return "\(name) (\(unit.format(start, decimals: 0)) – \(unit.format(max, decimals: 0)))"
        }
    }
}

public struct FanSnapshot: Identifiable, Equatable, Codable, Sendable {
    public let id: Int
    public let name: String
    public let currentRPM: Double
    public let minRPM: Double
    public let maxRPM: Double
    public let targetRPM: Double
    public let hardwareMode: FanHardwareMode

    public init(
        id: Int,
        name: String,
        currentRPM: Double,
        minRPM: Double,
        maxRPM: Double,
        targetRPM: Double,
        hardwareMode: FanHardwareMode
    ) {
        self.id = id
        self.name = name
        self.currentRPM = currentRPM
        self.minRPM = minRPM
        self.maxRPM = maxRPM
        self.targetRPM = targetRPM
        self.hardwareMode = hardwareMode
    }

    public var normalizedSpeed: Double {
        guard maxRPM > minRPM else { return 0 }
        return min(max((currentRPM - minRPM) / (maxRPM - minRPM), 0), 1)
    }

    public var percentage: Int {
        guard maxRPM > 0 else { return 0 }
        return Int(min(max((currentRPM / maxRPM) * 100.0, 0), 100).rounded())
    }
}

public enum SensorCategory: String, Codable, CaseIterable, Identifiable, Sendable {
    case summary = "Summary"
    case cpu = "CPU"
    case gpu = "GPU"
    case battery = "Battery"
    case storage = "Storage"
    case system = "System & Enclosure"

    public var id: String { rawValue }

    public var sfSymbol: String {
        switch self {
        case .summary: return "gauge.with.dots.needle.67percent"
        case .cpu: return "cpu"
        case .gpu: return "sparkles.rectangle.stack"
        case .battery: return "battery.75percent"
        case .storage: return "internaldrive"
        case .system: return "thermometer.medium"
        }
    }
}

public enum SensorSource: String, Codable, Sendable {
    case virtual
    case smc
    case hid
}

public struct TemperatureSensor: Identifiable, Equatable, Codable, Sendable {
    public let id: String
    public let name: String
    public let rawKey: String
    public let category: SensorCategory
    public let source: SensorSource
    public let temperatureC: Double

    public init(
        id: String,
        name: String,
        rawKey: String,
        category: SensorCategory,
        source: SensorSource,
        temperatureC: Double
    ) {
        self.id = id
        self.name = name
        self.rawKey = rawKey
        self.category = category
        self.source = source
        self.temperatureC = temperatureC
    }
}

public struct FanPreset: Identifiable, Codable, Equatable, Sendable {
    public var id: String
    public var name: String
    public var isBuiltIn: Bool
    /// Map of fan index ("0", "1", ...) -> FanControlMode, plus optional "*" wildcard for all fans.
    public var fanModes: [String: FanControlMode]

    public init(id: String = UUID().uuidString, name: String, isBuiltIn: Bool = false, fanModes: [String: FanControlMode]) {
        self.id = id
        self.name = name
        self.isBuiltIn = isBuiltIn
        self.fanModes = fanModes
    }

    public func mode(forFan index: Int, minRPM: Double, maxRPM: Double) -> FanControlMode {
        if let exact = fanModes["\(index)"] {
            return exact
        }
        if let wildcard = fanModes["*"] {
            return wildcard
        }
        return .auto
    }
}

public enum MenuBarDisplayMode: String, Codable, CaseIterable, Sendable {
    case iconOnly = "Icon Only"
    case fanRPM = "Fan RPM"
    case temperature = "Temperature"
    case both = "RPM & Temp"
}

public struct AppSettings: Codable, Equatable, Sendable {
    public static let currentSchemaVersion = 2

    public var settingsSchemaVersion: Int = currentSchemaVersion
    public var temperatureUnit: TemperatureUnit = .celsius
    public var pollingIntervalSeconds: Double = 2.0
    public var menuBarDisplayMode: MenuBarDisplayMode = .iconOnly
    public var menuBarFanIndex: Int = 0
    public var menuBarSensorID: String = "virtual.cpu.peak"
    public var smartAutoBoostEnabled: Bool = true
    public var smartAutoBoostStartTempC: Double = 85.0
    public var emergencyProtectionEnabled: Bool = true
    public var emergencyTempThresholdC: Double = 98.0
    public var showAllRawSensors: Bool = false
    public var autoCheckForUpdates: Bool = true
    public var hideDockIcon: Bool = true

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let savedSchema = try c.decodeIfPresent(Int.self, forKey: .settingsSchemaVersion) ?? 1
        self.settingsSchemaVersion = Self.currentSchemaVersion
        self.temperatureUnit = try c.decodeIfPresent(TemperatureUnit.self, forKey: .temperatureUnit) ?? .celsius
        self.pollingIntervalSeconds = try c.decodeIfPresent(Double.self, forKey: .pollingIntervalSeconds) ?? 2.0
        if savedSchema < 2 {
            // Migrate v1.1.0 users to clean icon-only menu bar
            self.menuBarDisplayMode = .iconOnly
        } else {
            self.menuBarDisplayMode = try c.decodeIfPresent(MenuBarDisplayMode.self, forKey: .menuBarDisplayMode) ?? .iconOnly
        }
        self.menuBarFanIndex = try c.decodeIfPresent(Int.self, forKey: .menuBarFanIndex) ?? 0
        self.menuBarSensorID = try c.decodeIfPresent(String.self, forKey: .menuBarSensorID) ?? "virtual.cpu.peak"
        self.smartAutoBoostEnabled = try c.decodeIfPresent(Bool.self, forKey: .smartAutoBoostEnabled) ?? true
        self.smartAutoBoostStartTempC = try c.decodeIfPresent(Double.self, forKey: .smartAutoBoostStartTempC) ?? 85.0
        self.emergencyProtectionEnabled = try c.decodeIfPresent(Bool.self, forKey: .emergencyProtectionEnabled) ?? true
        self.emergencyTempThresholdC = try c.decodeIfPresent(Double.self, forKey: .emergencyTempThresholdC) ?? 98.0
        self.showAllRawSensors = try c.decodeIfPresent(Bool.self, forKey: .showAllRawSensors) ?? false
        self.autoCheckForUpdates = try c.decodeIfPresent(Bool.self, forKey: .autoCheckForUpdates) ?? true
        self.hideDockIcon = try c.decodeIfPresent(Bool.self, forKey: .hideDockIcon) ?? true
    }
}
