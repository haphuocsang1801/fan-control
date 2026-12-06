import Foundation

public struct SensorDescriptor: Sendable {
    public let name: String
    public let category: SensorCategory
    public let isCurated: Bool

    public init(name: String, category: SensorCategory, isCurated: Bool = true) {
        self.name = name
        self.category = category
        self.isCurated = isCurated
    }
}

public enum SensorCatalog {
    /// Known SMC temperature sensor keys for both Apple Silicon (M1–M5) and Intel Macs.
    public static let smcDescriptors: [String: SensorDescriptor] = [
        // Battery
        "TB0T": SensorDescriptor(name: "Battery TS_MAX", category: .battery),
        "TB1T": SensorDescriptor(name: "Battery Sensor 1", category: .battery),
        "TB2T": SensorDescriptor(name: "Battery Sensor 2", category: .battery),

        // Storage / NAND
        "TH0x": SensorDescriptor(name: "SSD / NAND Controller", category: .storage),
        "TH0a": SensorDescriptor(name: "SSD Sensor A", category: .storage),
        "TH0b": SensorDescriptor(name: "SSD Sensor B", category: .storage),
        "TH0A": SensorDescriptor(name: "SSD Drive A", category: .storage),
        "TH0B": SensorDescriptor(name: "SSD Drive B", category: .storage),
        "TH0F": SensorDescriptor(name: "SSD Flash", category: .storage),
        "TH0P": SensorDescriptor(name: "SSD Proximity", category: .storage),

        // Intel CPU
        "TC0P": SensorDescriptor(name: "CPU Proximity", category: .cpu),
        "TC0D": SensorDescriptor(name: "CPU Die", category: .cpu),
        "TC0E": SensorDescriptor(name: "CPU PECI (E)", category: .cpu),
        "TC0F": SensorDescriptor(name: "CPU PECI (F)", category: .cpu),
        "TCXC": SensorDescriptor(name: "CPU PECI", category: .cpu),
        "TC1C": SensorDescriptor(name: "CPU Core 1", category: .cpu),
        "TC2C": SensorDescriptor(name: "CPU Core 2", category: .cpu),
        "TC3C": SensorDescriptor(name: "CPU Core 3", category: .cpu),
        "TC4C": SensorDescriptor(name: "CPU Core 4", category: .cpu),
        "TC5C": SensorDescriptor(name: "CPU Core 5", category: .cpu),
        "TC6C": SensorDescriptor(name: "CPU Core 6", category: .cpu),
        "TC7C": SensorDescriptor(name: "CPU Core 7", category: .cpu),
        "TC8C": SensorDescriptor(name: "CPU Core 8", category: .cpu),

        // Apple Silicon CPU / Die clusters (M1/M2/M3/M4/M5)
        "Tp01": SensorDescriptor(name: "CPU Efficiency Core 1", category: .cpu),
        "Tp05": SensorDescriptor(name: "CPU Efficiency Core 2", category: .cpu),
        "Tp09": SensorDescriptor(name: "CPU Performance Core 1", category: .cpu),
        "Tp0D": SensorDescriptor(name: "CPU Performance Core 2", category: .cpu),
        "Tp0T": SensorDescriptor(name: "CPU Performance Core 3", category: .cpu),
        "Tp0X": SensorDescriptor(name: "CPU Performance Core 4", category: .cpu),
        "Tp0b": SensorDescriptor(name: "CPU Performance Core 5", category: .cpu),
        "Tp0f": SensorDescriptor(name: "CPU Performance Core 6", category: .cpu),
        "Tp0j": SensorDescriptor(name: "CPU Performance Core 7", category: .cpu),
        "Tp0n": SensorDescriptor(name: "CPU Performance Core 8", category: .cpu),
        "Tp1h": SensorDescriptor(name: "CPU Cluster 1", category: .cpu),
        "Tp1t": SensorDescriptor(name: "CPU Cluster 2", category: .cpu),
        "Tp1p": SensorDescriptor(name: "CPU Cluster 3", category: .cpu),
        "Tp1l": SensorDescriptor(name: "CPU Cluster 4", category: .cpu),
        "TCDX": SensorDescriptor(name: "SoC Die Max", category: .cpu),
        "TCMb": SensorDescriptor(name: "SoC Die Avg", category: .cpu),
        "TCMz": SensorDescriptor(name: "SoC Die Peak", category: .cpu),
        "TC10": SensorDescriptor(name: "CPU Die Cluster 1.0", category: .cpu),
        "TC11": SensorDescriptor(name: "CPU Die Cluster 1.1", category: .cpu),
        "TC12": SensorDescriptor(name: "CPU Die Cluster 1.2", category: .cpu),
        "TC13": SensorDescriptor(name: "CPU Die Cluster 1.3", category: .cpu),
        "TC20": SensorDescriptor(name: "CPU Die Cluster 2.0", category: .cpu),
        "TC21": SensorDescriptor(name: "CPU Die Cluster 2.1", category: .cpu),
        "TC22": SensorDescriptor(name: "CPU Die Cluster 2.2", category: .cpu),
        "TC23": SensorDescriptor(name: "CPU Die Cluster 2.3", category: .cpu),
        "TC30": SensorDescriptor(name: "CPU Die Cluster 3.0", category: .cpu),
        "TC31": SensorDescriptor(name: "CPU Die Cluster 3.1", category: .cpu),
        "TC32": SensorDescriptor(name: "CPU Die Cluster 3.2", category: .cpu),
        "TC33": SensorDescriptor(name: "CPU Die Cluster 3.3", category: .cpu),

        // GPU (Intel & Apple Silicon)
        "TG0D": SensorDescriptor(name: "GPU Die", category: .gpu),
        "TG0P": SensorDescriptor(name: "GPU Proximity", category: .gpu),
        "TG0M": SensorDescriptor(name: "GPU Memory", category: .gpu),
        "Tg05": SensorDescriptor(name: "GPU Cluster 1", category: .gpu),
        "Tg0D": SensorDescriptor(name: "GPU Cluster 2", category: .gpu),
        "Tg0L": SensorDescriptor(name: "GPU Cluster 3", category: .gpu),
        "Tg0T": SensorDescriptor(name: "GPU Cluster 4", category: .gpu),
        "Tg0f": SensorDescriptor(name: "GPU Core 1", category: .gpu),
        "Tg0j": SensorDescriptor(name: "GPU Core 2", category: .gpu),
        "Tg0n": SensorDescriptor(name: "GPU Core 3", category: .gpu),
        "Tg1b": SensorDescriptor(name: "GPU Core 4", category: .gpu),
        "Tg1f": SensorDescriptor(name: "GPU Core 5", category: .gpu),
        "Tg1j": SensorDescriptor(name: "GPU Core 6", category: .gpu),

        // System / Airflow / Wireless / Palm Rest / Power
        "TA0P": SensorDescriptor(name: "Airflow / Ambient", category: .system),
        "TAOL": SensorDescriptor(name: "Airflow Left", category: .system),
        "TAOR": SensorDescriptor(name: "Airflow Right", category: .system),
        "TW0P": SensorDescriptor(name: "Wi-Fi / Airport Card", category: .system),
        "Ts0P": SensorDescriptor(name: "Palm Rest Left", category: .system),
        "Ts1P": SensorDescriptor(name: "Palm Rest Right", category: .system),
        "Ts0S": SensorDescriptor(name: "Memory / Enclosure", category: .system),
        "Ts1S": SensorDescriptor(name: "Trackpad / Enclosure", category: .system),
        "Tm0P": SensorDescriptor(name: "Main Logic Board", category: .system),
        "Tp0P": SensorDescriptor(name: "Power Supply Proximity", category: .system),
        "TCHP": SensorDescriptor(name: "Charger Proximity", category: .system)
    ]

    public static func describeSMCKey(_ key: String) -> SensorDescriptor {
        if let known = smcDescriptors[key] {
            return known
        }
        // Heuristic categorization for unknown SMC T* keys
        if key.hasPrefix("Tp") || key.hasPrefix("TC") || key.hasPrefix("Te") {
            return SensorDescriptor(name: "CPU Sensor (\(key))", category: .cpu, isCurated: false)
        }
        if key.hasPrefix("Tg") || key.hasPrefix("TG") {
            return SensorDescriptor(name: "GPU Sensor (\(key))", category: .gpu, isCurated: false)
        }
        if key.hasPrefix("TB") {
            return SensorDescriptor(name: "Battery Sensor (\(key))", category: .battery, isCurated: false)
        }
        if key.hasPrefix("TH") || key.hasPrefix("TN") {
            return SensorDescriptor(name: "Storage Sensor (\(key))", category: .storage, isCurated: false)
        }
        return SensorDescriptor(name: "System Sensor (\(key))", category: .system, isCurated: false)
    }

    public static func describeHIDSensor(_ productName: String) -> SensorDescriptor {
        let lower = productName.lowercased()
        if lower.contains("battery") || lower.contains("gas gauge") {
            return SensorDescriptor(name: "Battery (HID)", category: .battery, isCurated: true)
        }
        if lower.contains("nand") || lower.contains("ssd") {
            return SensorDescriptor(name: "SSD / NAND (\(productName))", category: .storage, isCurated: true)
        }
        if lower.contains("mtr") || lower.contains("ecpu") || lower.contains("pcpu") {
            return SensorDescriptor(name: "CPU \(productName)", category: .cpu, isCurated: true)
        }
        if lower.contains("gpu") {
            return SensorDescriptor(name: "GPU \(productName)", category: .gpu, isCurated: true)
        }
        if lower.contains("tdie") {
            let suffix = productName.replacingOccurrences(of: "PMU ", with: "")
            return SensorDescriptor(name: "SoC Die (\(suffix))", category: .cpu, isCurated: true)
        }
        if lower.contains("tdev") || lower.contains("tcal") {
            return SensorDescriptor(name: "PMU \(productName.replacingOccurrences(of: "PMU ", with: ""))", category: .system, isCurated: false)
        }
        return SensorDescriptor(name: productName, category: .system, isCurated: false)
    }
}
