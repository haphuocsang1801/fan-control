import Foundation
import IOKit
import Darwin

public final class SensorMonitor: @unchecked Sendable {
    private let smc: SMCClient
    private let lock = NSLock()
    private var smcTempKeys: [String] = []
    private var discoveredSMCKeys = false

    // Dynamically loaded IOHIDEventSystemClient symbols (works on Apple Silicon without private headers)
    private typealias CreateFn = @convention(c) (CFAllocator?) -> Unmanaged<CFTypeRef>?
    private typealias SetMatchFn = @convention(c) (CFTypeRef, CFDictionary) -> Int32
    private typealias CopyServicesFn = @convention(c) (CFTypeRef) -> Unmanaged<CFArray>?
    private typealias CopyPropFn = @convention(c) (CFTypeRef, CFString) -> Unmanaged<CFTypeRef>?
    private typealias CopyEventFn = @convention(c) (CFTypeRef, Int64, UInt32, UInt64) -> Unmanaged<CFTypeRef>?
    private typealias GetFloatFn = @convention(c) (CFTypeRef, Int32) -> Double

    private var hidCreate: CreateFn?
    private var hidSetMatch: SetMatchFn?
    private var hidCopyServices: CopyServicesFn?
    private var hidCopyProp: CopyPropFn?
    private var hidCopyEvent: CopyEventFn?
    private var hidGetFloat: GetFloatFn?
    private var hidClient: CFTypeRef?

    public init(smc: SMCClient) {
        self.smc = smc
        loadIOHIDSymbols()
    }

    private func loadIOHIDSymbols() {
        guard let handle = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_LAZY) else {
            return
        }
        guard
            let sCreate = dlsym(handle, "IOHIDEventSystemClientCreate"),
            let sSetMatch = dlsym(handle, "IOHIDEventSystemClientSetMatching"),
            let sCopyServices = dlsym(handle, "IOHIDEventSystemClientCopyServices"),
            let sCopyProp = dlsym(handle, "IOHIDServiceClientCopyProperty"),
            let sCopyEvent = dlsym(handle, "IOHIDServiceClientCopyEvent"),
            let sGetFloat = dlsym(handle, "IOHIDEventGetFloatValue")
        else {
            return
        }
        hidCreate = unsafeBitCast(sCreate, to: CreateFn.self)
        hidSetMatch = unsafeBitCast(sSetMatch, to: SetMatchFn.self)
        hidCopyServices = unsafeBitCast(sCopyServices, to: CopyServicesFn.self)
        hidCopyProp = unsafeBitCast(sCopyProp, to: CopyPropFn.self)
        hidCopyEvent = unsafeBitCast(sCopyEvent, to: CopyEventFn.self)
        hidGetFloat = unsafeBitCast(sGetFloat, to: GetFloatFn.self)

        if let client = hidCreate?(kCFAllocatorDefault)?.takeRetainedValue() {
            let matching: [String: Any] = [
                "PrimaryUsagePage": 0xFF00,
                "PrimaryUsage": 5
            ]
            _ = hidSetMatch?(client, matching as CFDictionary)
            self.hidClient = client
        }
    }

    private func ensureSMCKeysDiscoveredLocked() {
        guard !discoveredSMCKeys else { return }
        discoveredSMCKeys = true

        // First enumerate all T* keys from SMC
        var candidates = smc.enumerateKeys(prefix: "T")
        if candidates.isEmpty {
            // Fallback to curated table if enumeration isn't supported
            candidates = Array(SensorCatalog.smcDescriptors.keys)
        }

        // Keep only keys that return a sensible temperature right now
        var valid: [String] = []
        for key in candidates {
            if let val = try? smc.readKey(key),
               let temp = val.asDouble,
               temp > 10.0 && temp < 125.0 {
                valid.append(key)
            }
        }
        smcTempKeys = valid.sorted()
    }

    public func readSensors(includeRawSensors: Bool = false) -> [TemperatureSensor] {
        lock.lock()
        ensureSMCKeysDiscoveredLocked()
        let keys = smcTempKeys
        lock.unlock()

        var smcSensors: [TemperatureSensor] = []
        var cpuTemps: [Double] = []
        var gpuTemps: [Double] = []
        var batteryTemps: [Double] = []
        var storageTemps: [Double] = []

        for key in keys {
            guard let val = try? smc.readKey(key),
                  let temp = val.asDouble,
                  temp > 10.0 && temp < 125.0 else {
                continue
            }
            let desc = SensorCatalog.describeSMCKey(key)
            switch desc.category {
            case .cpu: cpuTemps.append(temp)
            case .gpu: gpuTemps.append(temp)
            case .battery: batteryTemps.append(temp)
            case .storage: storageTemps.append(temp)
            default: break
            }
            if desc.isCurated || includeRawSensors {
                smcSensors.append(TemperatureSensor(
                    id: "smc.\(key)",
                    name: desc.name,
                    rawKey: key,
                    category: desc.category,
                    source: .smc,
                    temperatureC: temp
                ))
            }
        }

        // Read IOHID Apple Silicon sensors
        let hidSensors = readHIDSensors(includeRawSensors: includeRawSensors, cpuTemps: &cpuTemps, gpuTemps: &gpuTemps, batteryTemps: &batteryTemps, storageTemps: &storageTemps)

        // Build helpful virtual summary sensors (matching Macs Fan Control's top sensors)
        var summary: [TemperatureSensor] = []
        if !cpuTemps.isEmpty {
            let avg = cpuTemps.reduce(0, +) / Double(cpuTemps.count)
            let peak = cpuTemps.max() ?? avg
            summary.append(TemperatureSensor(
                id: "virtual.cpu.avg",
                name: "CPU Core Average",
                rawKey: "AVG",
                category: .summary,
                source: .virtual,
                temperatureC: avg
            ))
            summary.append(TemperatureSensor(
                id: "virtual.cpu.peak",
                name: "CPU Core Peak",
                rawKey: "MAX",
                category: .summary,
                source: .virtual,
                temperatureC: peak
            ))
        }
        if !gpuTemps.isEmpty {
            let avg = gpuTemps.reduce(0, +) / Double(gpuTemps.count)
            summary.append(TemperatureSensor(
                id: "virtual.gpu.avg",
                name: "GPU Average",
                rawKey: "GPU",
                category: .summary,
                source: .virtual,
                temperatureC: avg
            ))
        }
        if !batteryTemps.isEmpty {
            let avg = batteryTemps.reduce(0, +) / Double(batteryTemps.count)
            summary.append(TemperatureSensor(
                id: "virtual.battery",
                name: "Battery",
                rawKey: "BAT",
                category: .summary,
                source: .virtual,
                temperatureC: avg
            ))
        }
        if !storageTemps.isEmpty {
            let maxStorage = storageTemps.max() ?? storageTemps[0]
            summary.append(TemperatureSensor(
                id: "virtual.storage",
                name: "SSD / Storage",
                rawKey: "SSD",
                category: .summary,
                source: .virtual,
                temperatureC: maxStorage
            ))
        }

        // Deduplicate & sort nicely
        var all = summary
        all.append(contentsOf: smcSensors.sorted { $0.name < $1.name })
        all.append(contentsOf: hidSensors.sorted { $0.name < $1.name })
        return all
    }

    private func readHIDSensors(
        includeRawSensors: Bool,
        cpuTemps: inout [Double],
        gpuTemps: inout [Double],
        batteryTemps: inout [Double],
        storageTemps: inout [Double]
    ) -> [TemperatureSensor] {
        guard let client = hidClient,
              let fnCopyServices = hidCopyServices,
              let fnCopyProp = hidCopyProp,
              let fnCopyEvent = hidCopyEvent,
              let fnGetFloat = hidGetFloat else {
            return []
        }

        guard let services = fnCopyServices(client)?.takeRetainedValue() as? [CFTypeRef] else {
            return []
        }

        let kIOHIDEventTypeTemperature: Int64 = 15
        let kTemperatureField: Int32 = 0x000F0000

        var seenNames: Set<String> = []
        var result: [TemperatureSensor] = []

        for service in services {
            guard let product = fnCopyProp(service, "Product" as CFString)?.takeRetainedValue() as? String else {
                continue
            }
            guard !seenNames.contains(product) else { continue }
            guard let event = fnCopyEvent(service, kIOHIDEventTypeTemperature, 0, 0)?.takeRetainedValue() else {
                continue
            }
            let temp = fnGetFloat(event, kTemperatureField)
            guard temp > 10.0 && temp < 125.0 else { continue }
            seenNames.insert(product)

            let desc = SensorCatalog.describeHIDSensor(product)
            switch desc.category {
            case .cpu: cpuTemps.append(temp)
            case .gpu: gpuTemps.append(temp)
            case .battery: batteryTemps.append(temp)
            case .storage: storageTemps.append(temp)
            default: break
            }

            if desc.isCurated || includeRawSensors {
                let safeID = product.replacingOccurrences(of: " ", with: "_")
                result.append(TemperatureSensor(
                    id: "hid.\(safeID)",
                    name: desc.name,
                    rawKey: product,
                    category: desc.category,
                    source: .hid,
                    temperatureC: temp
                ))
            }
        }
        return result
    }
}
