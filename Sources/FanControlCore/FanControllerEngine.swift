import Foundation
import Combine

@MainActor
public final class FanControllerEngine: ObservableObject {
    @Published public private(set) var fans: [FanSnapshot] = []
    @Published public private(set) var sensors: [TemperatureSensor] = []
    @Published public private(set) var fanModes: [Int: FanControlMode] = [:]
    @Published public private(set) var presets: [FanPreset] = []
    @Published public private(set) var activePresetID: String? = "builtin.auto"
    @Published public private(set) var privilegeMode: PrivilegeMode = .readOnly
    @Published public private(set) var isLaunchDaemonInstalled: Bool = false
    @Published public private(set) var emergencyOverrideActive: Bool = false
    @Published public private(set) var autoBoostActive: Bool = false
    @Published public private(set) var autoBoostReason: String? = nil
    @Published public private(set) var boostedFanTargets: [Int: Double] = [:]
    @Published public private(set) var statusBanner: String? = nil
    @Published public private(set) var lastError: String? = nil
    @Published public private(set) var hardwareModel: String = ""
    @Published public private(set) var chipName: String = ""
    @Published public private(set) var sensorHistory: [String: [Double]] = [:]
    @Published public private(set) var fanRPMHistory: [Int: [Double]] = [:]
    @Published public var settings: AppSettings {
        didSet {
            saveSettings()
            if oldValue.pollingIntervalSeconds != settings.pollingIntervalSeconds {
                restartTimer()
            }
            if oldValue.showAllRawSensors != settings.showAllRawSensors {
                pollNow()
            }
        }
    }

    public let smc: SMCClient?
    public let sensorMonitor: SensorMonitor?
    public let helperClient: HelperClient?

    private var timer: Timer?
    private var lastAppliedRPM: [Int: Double] = [:]
    private var activeBoostFloorRPM: [Int: Double] = [:]
    private let maxHistoryPoints = 30
    private let configDirectory: URL

    public init() {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".config")
        self.configDirectory = appSupport.appendingPathComponent("FanControl", isDirectory: true)
        try? FileManager.default.createDirectory(at: configDirectory, withIntermediateDirectories: true)

        self.settings = Self.loadJSON(from: configDirectory.appendingPathComponent("settings.json")) ?? AppSettings()
        self.hardwareModel = Self.sysctlString("hw.model") ?? "Mac"
        self.chipName = Self.sysctlString("machdep.cpu.brand_string") ?? "Apple Silicon / Intel"

        do {
            let client = try SMCClient()
            self.smc = client
            self.sensorMonitor = SensorMonitor(smc: client)
            self.helperClient = HelperClient(smc: client)
        } catch {
            self.smc = nil
            self.sensorMonitor = nil
            self.helperClient = nil
            self.lastError = error.localizedDescription
        }

        self.presets = Self.builtInPresets() + loadCustomPresets()
        saveSettings()
        refreshPrivilegeStatus()
        pollNow()
        restartTimer()
    }

    deinit {
        timer?.invalidate()
    }

    // MARK: - Built-in Presets

    public static func builtInPresets() -> [FanPreset] {
        [
            FanPreset(
                id: "builtin.auto",
                name: "Automatic",
                isBuiltIn: true,
                fanModes: ["*": .auto]
            ),
            FanPreset(
                id: "builtin.full",
                name: "Full Blast",
                isBuiltIn: true,
                fanModes: ["*": .constantRPM(99999)] // Clamped to each fan's maxRPM
            ),
            FanPreset(
                id: "builtin.balanced",
                name: "Balanced (CPU Curve)",
                isBuiltIn: true,
                fanModes: ["*": .sensorBased(sensorID: "virtual.cpu.peak", startTempC: 55, maxTempC: 85)]
            ),
            FanPreset(
                id: "builtin.cool",
                name: "Aggressive Cooling",
                isBuiltIn: true,
                fanModes: ["*": .sensorBased(sensorID: "virtual.cpu.peak", startTempC: 45, maxTempC: 75)]
            )
        ]
    }

    // MARK: - Polling & Control Loop

    public func restartTimer() {
        timer?.invalidate()
        let interval = max(0.5, settings.pollingIntervalSeconds)
        timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.pollNow()
            }
        }
    }

    public func refreshPrivilegeStatus() {
        guard let helperClient else {
            privilegeMode = .readOnly
            isLaunchDaemonInstalled = false
            return
        }
        privilegeMode = helperClient.currentPrivilegeMode()
        isLaunchDaemonInstalled = helperClient.isLaunchDaemonInstalled
    }

    public func pollNow() {
        guard let smc, let sensorMonitor else { return }

        let currentFans = smc.readFans()
        let currentSensors = sensorMonitor.readSensors(includeRawSensors: settings.showAllRawSensors)

        self.fans = currentFans
        self.sensors = currentSensors

        // Initialize fanModes dictionary for any newly discovered fans
        for fan in currentFans {
            if fanModes[fan.id] == nil {
                if fan.hardwareMode.isManual {
                    fanModes[fan.id] = .constantRPM(fan.targetRPM)
                } else {
                    fanModes[fan.id] = .auto
                }
            }
            var hist = fanRPMHistory[fan.id] ?? []
            hist.append(fan.currentRPM)
            if hist.count > maxHistoryPoints { hist.removeFirst(hist.count - maxHistoryPoints) }
            fanRPMHistory[fan.id] = hist
        }

        for sensor in currentSensors {
            var hist = sensorHistory[sensor.id] ?? []
            hist.append(sensor.temperatureC)
            if hist.count > maxHistoryPoints { hist.removeFirst(hist.count - maxHistoryPoints) }
            sensorHistory[sensor.id] = hist
        }

        // Refresh helper status & heartbeat
        refreshPrivilegeStatus()

        // Apply active fan control rules if we have write privileges
        if privilegeMode.isWritable {
            evaluateAndApplyControlLoop()
        }
    }

    /// Computes progressive auto-boost floor RPM when the Mac runs hot.
    /// Returns nil when temperature is below the boost threshold.
    public static func computeSmartBoostFloorRPM(
        fanMinRPM: Double,
        fanMaxRPM: Double,
        hotTempC: Double,
        startTempC: Double,
        emergencyTempC: Double
    ) -> Double? {
        guard hotTempC >= startTempC else { return nil }
        let span = max(4.0, emergencyTempC - startTempC)
        let ratio = min(max((hotTempC - startTempC) / span, 0.0), 1.0)
        // Step up smoothly from at least 3,500 RPM (or 55% of fan range) up to full maxRPM
        let baseBoost = min(fanMaxRPM, max(3500.0, fanMinRPM + (fanMaxRPM - fanMinRPM) * 0.50))
        let target = baseBoost + ratio * (fanMaxRPM - baseBoost)
        // Round to clean 100 RPM steps for stable acoustics
        let stepped = (target / 100.0).rounded() * 100.0
        return min(max(stepped, fanMinRPM), fanMaxRPM)
    }

    /// Evaluates emergency protection, smart auto-boost, and sensor-based fan curves.
    private func evaluateAndApplyControlLoop() {
        guard let helperClient else { return }

        let peakCPUTemp = sensors.first(where: { $0.id == "virtual.cpu.peak" })?.temperatureC
            ?? sensors.filter({ $0.category == .cpu }).map(\.temperatureC).max()
            ?? 0
        let gpuTemp = sensors.first(where: { $0.id == "virtual.gpu.avg" })?.temperatureC ?? 0
        let hotTemp = max(peakCPUTemp, gpuTemp)

        if settings.emergencyProtectionEnabled && hotTemp >= settings.emergencyTempThresholdC {
            if !emergencyOverrideActive {
                emergencyOverrideActive = true
                statusBanner = "Bảo vệ nhiệt độ: CPU/GPU đạt \(settings.temperatureUnit.format(hotTemp)) — đẩy quạt lên tối đa!"
            }
            autoBoostActive = true
            autoBoostReason = "Khẩn cấp \(settings.temperatureUnit.format(hotTemp, decimals: 0)) → Max"
            for fan in fans {
                try? helperClient.setFanManual(index: fan.id, targetRPM: fan.maxRPM)
                lastAppliedRPM[fan.id] = fan.maxRPM
                boostedFanTargets[fan.id] = fan.maxRPM
            }
            return
        } else if emergencyOverrideActive && hotTemp < (settings.emergencyTempThresholdC - 5.0) {
            emergencyOverrideActive = false
            statusBanner = nil
            lastAppliedRPM.removeAll()
        }

        var anyManual = false
        var anyBoosted = false
        var maxBoostedRPM: Double = 0
        var newBoostedTargets: [Int: Double] = [:]

        for fan in fans {
            let mode = fanModes[fan.id] ?? .auto

            // Compute smart auto-boost floor if enabled (with 4°C cooldown hysteresis)
            var boostFloor: Double? = nil
            if settings.smartAutoBoostEnabled {
                if let computed = Self.computeSmartBoostFloorRPM(
                    fanMinRPM: fan.minRPM,
                    fanMaxRPM: fan.maxRPM,
                    hotTempC: hotTemp,
                    startTempC: settings.smartAutoBoostStartTempC,
                    emergencyTempC: settings.emergencyTempThresholdC
                ) {
                    let prevFloor = activeBoostFloorRPM[fan.id] ?? 0
                    // Step up immediately when hotter; step down gradually only when clearly cooler
                    boostFloor = max(computed, prevFloor - 150)
                    activeBoostFloorRPM[fan.id] = boostFloor
                } else if hotTemp < (settings.smartAutoBoostStartTempC - 4.0) {
                    activeBoostFloorRPM.removeValue(forKey: fan.id)
                } else if let held = activeBoostFloorRPM[fan.id] {
                    // Within hysteresis band: hold previous floor until cooled down
                    boostFloor = held
                }
            } else {
                activeBoostFloorRPM.removeValue(forKey: fan.id)
            }

            switch mode {
            case .auto:
                // In Auto mode, assist macOS only if machine gets genuinely hot (>= startTemp + 5°C)
                if let floor = boostFloor, hotTemp >= (settings.smartAutoBoostStartTempC + 5.0), floor > fan.currentRPM + 200 {
                    anyManual = true
                    anyBoosted = true
                    maxBoostedRPM = max(maxBoostedRPM, floor)
                    newBoostedTargets[fan.id] = floor
                    let needsWrite = !fan.hardwareMode.isManual || abs((lastAppliedRPM[fan.id] ?? -1) - floor) >= 50
                    if needsWrite {
                        try? helperClient.setFanManual(index: fan.id, targetRPM: floor)
                        lastAppliedRPM[fan.id] = floor
                    }
                } else {
                    if fan.hardwareMode.isManual {
                        try? helperClient.setFanAuto(index: fan.id)
                    }
                    lastAppliedRPM.removeValue(forKey: fan.id)
                }

            case .constantRPM(let requested):
                anyManual = true
                let baseTarget = min(max(requested, fan.minRPM), fan.maxRPM)
                var target = baseTarget
                if let floor = boostFloor, floor > baseTarget + 50 {
                    target = floor
                    anyBoosted = true
                    maxBoostedRPM = max(maxBoostedRPM, floor)
                    newBoostedTargets[fan.id] = floor
                }
                let needsWrite = !fan.hardwareMode.isManual
                    || abs((lastAppliedRPM[fan.id] ?? -1) - target) >= 25
                    || abs(fan.targetRPM - target) >= 50
                if needsWrite {
                    do {
                        try helperClient.setFanManual(index: fan.id, targetRPM: target)
                        lastAppliedRPM[fan.id] = target
                    } catch {
                        lastError = error.localizedDescription
                    }
                }

            case .sensorBased(let sensorID, let startTempC, let maxTempC):
                anyManual = true
                var target = computeSensorTargetRPM(
                    fan: fan,
                    sensorID: sensorID,
                    startTempC: startTempC,
                    maxTempC: maxTempC
                )
                if let floor = boostFloor, floor > target + 50 {
                    target = floor
                    anyBoosted = true
                    maxBoostedRPM = max(maxBoostedRPM, floor)
                    newBoostedTargets[fan.id] = floor
                }
                let prev = lastAppliedRPM[fan.id] ?? fan.currentRPM
                let smoothed = prev + (target - prev) * 0.45
                let finalTarget = min(max(smoothed.rounded(), fan.minRPM), fan.maxRPM)
                let needsWrite = !fan.hardwareMode.isManual || abs((lastAppliedRPM[fan.id] ?? -1) - finalTarget) >= 35
                if needsWrite {
                    do {
                        try helperClient.setFanManual(index: fan.id, targetRPM: finalTarget)
                        lastAppliedRPM[fan.id] = finalTarget
                    } catch {
                        lastError = error.localizedDescription
                    }
                }
            }
        }

        autoBoostActive = anyBoosted
        boostedFanTargets = newBoostedTargets
        if anyBoosted {
            autoBoostReason = "Tự nâng lên \(Int(maxBoostedRPM.rounded())) RPM (\(settings.temperatureUnit.format(hotTemp, decimals: 0)))"
        } else {
            autoBoostReason = nil
        }

        if anyManual {
            _ = helperClient.ping()
        }
    }

    public func computeSensorTargetRPM(
        fan: FanSnapshot,
        sensorID: String,
        startTempC: Double,
        maxTempC: Double
    ) -> Double {
        let currentTemp = sensorTemperature(id: sensorID) ?? startTempC
        let low = min(startTempC, maxTempC - 1)
        let high = max(maxTempC, low + 1)

        if currentTemp <= low {
            return fan.minRPM
        }
        if currentTemp >= high {
            return fan.maxRPM
        }
        let ratio = (currentTemp - low) / (high - low)
        return fan.minRPM + ratio * (fan.maxRPM - fan.minRPM)
    }

    public func sensorTemperature(id: String) -> Double? {
        sensors.first(where: { $0.id == id })?.temperatureC
    }

    public func sensorName(id: String) -> String? {
        sensors.first(where: { $0.id == id })?.name
    }

    // MARK: - User Actions

    @discardableResult
    public func ensureAuthorized() -> Bool {
        refreshPrivilegeStatus()
        if privilegeMode.isWritable {
            return true
        }
        guard let helperClient else {
            lastError = "AppleSMC is not available."
            return false
        }
        do {
            try helperClient.launchSessionHelperWithAdminPrompt()
            refreshPrivilegeStatus()
            lastError = nil
            statusBanner = "Fan control unlocked for this session."
            return true
        } catch {
            lastError = error.localizedDescription
            return false
        }
    }

    public func installPermanentHelper() {
        guard let helperClient else { return }
        do {
            try helperClient.installLaunchDaemonWithAdminPrompt()
            refreshPrivilegeStatus()
            lastError = nil
            statusBanner = "Privileged helper installed as system service (no future password prompts)."
        } catch {
            lastError = error.localizedDescription
        }
    }

    public func uninstallPermanentHelper() {
        guard let helperClient else { return }
        do {
            try helperClient.uninstallLaunchDaemonWithAdminPrompt()
            refreshPrivilegeStatus()
            lastError = nil
            statusBanner = "Privileged helper uninstalled."
        } catch {
            lastError = error.localizedDescription
        }
    }

    public func setMode(_ mode: FanControlMode, forFan fanIndex: Int) {
        if mode != .auto && !ensureAuthorized() {
            return
        }
        fanModes[fanIndex] = mode
        activePresetID = nil
        lastAppliedRPM.removeValue(forKey: fanIndex)

        if let helperClient, privilegeMode.isWritable {
            do {
                switch mode {
                case .auto:
                    try helperClient.setFanAuto(index: fanIndex)
                case .constantRPM(let rpm):
                    try helperClient.setFanManual(index: fanIndex, targetRPM: rpm)
                    lastAppliedRPM[fanIndex] = rpm
                case .sensorBased:
                    evaluateAndApplyControlLoop()
                }
                lastError = nil
            } catch {
                lastError = error.localizedDescription
            }
        }
        pollNow()
    }

    public func resetAllToAuto() {
        for fan in fans {
            fanModes[fan.id] = .auto
        }
        activePresetID = "builtin.auto"
        lastAppliedRPM.removeAll()
        helperClient?.resetAllFans()
        pollNow()
    }

    public var speedLevels: [FanSpeedLevel] {
        FanSpeedLevel.defaultLevels(for: fans)
    }

    public var activeSpeedLevelID: String? {
        guard !fans.isEmpty else { return "level.auto" }
        for level in speedLevels {
            let matchesAll = fans.allSatisfy { fan in
                let mode = fanModes[fan.id] ?? .auto
                if level.isAuto {
                    return mode == .auto
                }
                guard let target = level.resolvedRPM(for: fan) else { return false }
                if case .constantRPM(let rpm) = mode {
                    return abs(rpm - target) <= 60
                }
                return false
            }
            if matchesAll {
                return level.id
            }
        }
        return nil
    }

    public func activeSpeedLevelID(forFan fan: FanSnapshot) -> String? {
        let mode = fanModes[fan.id] ?? .auto
        for level in speedLevels {
            if level.isAuto && mode == .auto {
                return level.id
            }
            if let target = level.resolvedRPM(for: fan),
               case .constantRPM(let rpm) = mode,
               abs(rpm - target) <= 60 {
                return level.id
            }
        }
        return nil
    }

    public func applySpeedLevel(_ level: FanSpeedLevel) {
        if level.isAuto {
            resetAllToAuto()
            return
        }
        guard ensureAuthorized() else { return }
        for fan in fans {
            if let rpm = level.resolvedRPM(for: fan) {
                fanModes[fan.id] = .constantRPM(rpm)
                lastAppliedRPM.removeValue(forKey: fan.id)
            }
        }
        activePresetID = level.isMax ? "builtin.full" : nil
        evaluateAndApplyControlLoop()
        pollNow()
    }

    public func applySpeedLevel(_ level: FanSpeedLevel, forFan fan: FanSnapshot) {
        if level.isAuto {
            setMode(.auto, forFan: fan.id)
            return
        }
        if let rpm = level.resolvedRPM(for: fan) {
            setMode(.constantRPM(rpm), forFan: fan.id)
        }
    }

    public func applyPreset(_ preset: FanPreset) {
        let requiresWrite = preset.fanModes.values.contains(where: { $0 != .auto })
        if requiresWrite && !ensureAuthorized() {
            return
        }
        for fan in fans {
            var mode = preset.mode(forFan: fan.id, minRPM: fan.minRPM, maxRPM: fan.maxRPM)
            if case .constantRPM(let rpm) = mode {
                mode = .constantRPM(min(max(rpm, fan.minRPM), fan.maxRPM))
            }
            fanModes[fan.id] = mode
            lastAppliedRPM.removeValue(forKey: fan.id)
        }
        activePresetID = preset.id
        if !requiresWrite {
            helperClient?.resetAllFans()
        } else {
            evaluateAndApplyControlLoop()
        }
        pollNow()
    }

    public func saveCurrentAsPreset(name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        var map: [String: FanControlMode] = [:]
        for (idx, mode) in fanModes {
            map["\(idx)"] = mode
        }
        let preset = FanPreset(name: trimmed, isBuiltIn: false, fanModes: map)
        presets.append(preset)
        activePresetID = preset.id
        saveCustomPresets()
    }

    public func deletePreset(id: String) {
        presets.removeAll { $0.id == id && !$0.isBuiltIn }
        if activePresetID == id {
            activePresetID = nil
        }
        saveCustomPresets()
    }

    public func handleWillSleep() {
        helperClient?.resetAllFans()
        lastAppliedRPM.removeAll()
    }

    public func handleDidWake() {
        lastAppliedRPM.removeAll()
        pollNow()
    }

    public func handleAppTermination() {
        timer?.invalidate()
        helperClient?.shutdownSessionHelper()
    }

    public func dismissError() {
        lastError = nil
    }

    public func dismissBanner() {
        statusBanner = nil
    }

    // MARK: - Persistence & System Info

    private func saveSettings() {
        Self.saveJSON(settings, to: configDirectory.appendingPathComponent("settings.json"))
    }

    private func loadCustomPresets() -> [FanPreset] {
        Self.loadJSON(from: configDirectory.appendingPathComponent("presets.json")) ?? []
    }

    private func saveCustomPresets() {
        let custom = presets.filter { !$0.isBuiltIn }
        Self.saveJSON(custom, to: configDirectory.appendingPathComponent("presets.json"))
    }

    private static func loadJSON<T: Decodable>(from url: URL) -> T? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }

    private static func saveJSON<T: Encodable>(_ value: T, to url: URL) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(value) {
            try? data.write(to: url, options: .atomic)
        }
    }

    private static func sysctlString(_ name: String) -> String? {
        var size: Int = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var buf = [CChar](repeating: 0, count: size)
        guard sysctlbyname(name, &buf, &size, nil, 0) == 0 else { return nil }
        return String(cString: buf)
    }
}
