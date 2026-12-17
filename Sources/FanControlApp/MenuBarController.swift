import AppKit
import Combine
import FanControlCore

@MainActor
final class MenuBarController: NSObject {
    private var statusItem: NSStatusItem
    private let engine: FanControllerEngine
    private let updater: AppUpdater
    private let launchAtLogin: LaunchAtLoginManager
    private var cancellables: Set<AnyCancellable> = []
    private let onShowMainWindow: () -> Void
    private let onOpenSettings: () -> Void

    init(
        engine: FanControllerEngine,
        updater: AppUpdater,
        launchAtLogin: LaunchAtLoginManager,
        onShowMainWindow: @escaping () -> Void,
        onOpenSettings: @escaping () -> Void
    ) {
        self.engine = engine
        self.updater = updater
        self.launchAtLogin = launchAtLogin
        self.onShowMainWindow = onShowMainWindow
        self.onOpenSettings = onOpenSettings
        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        super.init()

        setupButton()
        observeEngine()
        updateUI()
    }

    private func setupButton() {
        if let button = statusItem.button {
            let image = NSImage(systemSymbolName: "fanblades.fill", accessibilityDescription: "FanControl")
            image?.isTemplate = true
            button.image = image
            button.imagePosition = .imageLeading
            button.font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        }
    }

    private func observeEngine() {
        engine.$fans
            .combineLatest(engine.$sensors, engine.$settings, engine.$fanModes)
            .receive(on: RunLoop.main)
            .sink { [weak self] _, _, _, _ in
                self?.updateUI()
            }
            .store(in: &cancellables)

        engine.$activePresetID
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.rebuildMenu()
            }
            .store(in: &cancellables)

        updater.$status
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.rebuildMenu()
            }
            .store(in: &cancellables)

        launchAtLogin.$isEnabled
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.rebuildMenu()
            }
            .store(in: &cancellables)
    }

    private func updateUI() {
        updateTitle()
        rebuildMenu()
    }

    private func updateTitle() {
        guard let button = statusItem.button else { return }
        let mode = engine.settings.menuBarDisplayMode
        let unit = engine.settings.temperatureUnit

        let fanRPMText: String? = {
            let idx = engine.settings.menuBarFanIndex
            guard let fan = engine.fans.first(where: { $0.id == idx }) ?? engine.fans.first else {
                return nil
            }
            return "\(Int(fan.currentRPM.rounded()))"
        }()

        let tempText: String? = {
            let id = engine.settings.menuBarSensorID
            guard let sensor = engine.sensors.first(where: { $0.id == id })
                ?? engine.sensors.first(where: { $0.category == .summary })
                ?? engine.sensors.first else {
                return nil
            }
            return unit.format(sensor.temperatureC, decimals: 0)
        }()

        switch mode {
        case .iconOnly:
            button.imagePosition = .imageOnly
            button.title = ""
        case .fanRPM:
            button.imagePosition = .imageLeading
            button.title = fanRPMText.map { " \($0)" } ?? ""
        case .temperature:
            button.imagePosition = .imageLeading
            button.title = tempText.map { " \($0)" } ?? ""
        case .both:
            button.imagePosition = .imageLeading
            let parts = [fanRPMText, tempText].compactMap { $0 }
            button.title = parts.isEmpty ? "" : " " + parts.joined(separator: " • ")
        }
    }

    private func rebuildMenu() {
        let menu = NSMenu()
        let unit = engine.settings.temperatureUnit

        // Live status summary
        for fan in engine.fans {
            let item = NSMenuItem(
                title: "\(fan.name): \(Int(fan.currentRPM.rounded())) RPM (\(fan.percentage)%)",
                action: nil,
                keyEquivalent: ""
            )
            item.isEnabled = false
            menu.addItem(item)
        }

        if let cpuPeak = engine.sensorTemperature(id: "virtual.cpu.peak"),
           let cpuAvg = engine.sensorTemperature(id: "virtual.cpu.avg") {
            let tempItem = NSMenuItem(
                title: "CPU: \(unit.format(cpuAvg, decimals: 0)) avg / \(unit.format(cpuPeak, decimals: 0)) peak",
                action: nil,
                keyEquivalent: ""
            )
            tempItem.isEnabled = false
            menu.addItem(tempItem)
        }

        menu.addItem(.separator())

        // Concrete numbered fan speed levels right in the Menu Bar
        let activeID = engine.activeSpeedLevelID
        for level in engine.speedLevels {
            let subtitle = level.subtitle(for: engine.fans)
            let title = level.isAuto
                ? "Auto (System)"
                : "Mức \(level.stepLabel) · \(level.title) — \(subtitle)"
            let item = NSMenuItem(title: title, action: #selector(selectSpeedLevel(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = level.id
            item.state = (activeID == level.id) ? .on : .off
            menu.addItem(item)
        }

        // CPU Curve option right below numbered levels
        let isCurveActive = engine.activePresetID == "builtin.balanced"
            || (!engine.fanModes.isEmpty && engine.fanModes.values.allSatisfy {
                if case .sensorBased = $0 { return true }
                return false
            })
        let curveTitle = "CPU Curve — \(unit.format(55, decimals: 0))–\(unit.format(85, decimals: 0))"
        let curveItem = NSMenuItem(title: curveTitle, action: #selector(selectCPUCurve), keyEquivalent: "")
        curveItem.target = self
        curveItem.state = isCurveActive ? .on : .off
        menu.addItem(curveItem)

        menu.addItem(.separator())

        let boostItem = NSMenuItem(
            title: "Tự nâng tốc độ khi nóng (≥ \(unit.format(engine.settings.smartAutoBoostStartTempC, decimals: 0)))",
            action: #selector(toggleSmartAutoBoost),
            keyEquivalent: ""
        )
        boostItem.target = self
        boostItem.state = engine.settings.smartAutoBoostEnabled ? .on : .off
        menu.addItem(boostItem)

        let dockItem = NSMenuItem(
            title: "Ẩn icon trên Dock",
            action: #selector(toggleHideDockIcon),
            keyEquivalent: ""
        )
        dockItem.target = self
        dockItem.state = engine.settings.hideDockIcon ? .on : .off
        menu.addItem(dockItem)

        let launchItem = NSMenuItem(
            title: "Khởi động cùng máy",
            action: #selector(toggleLaunchAtLogin),
            keyEquivalent: ""
        )
        launchItem.target = self
        launchItem.state = launchAtLogin.isEnabled ? .on : .off
        menu.addItem(launchItem)

        menu.addItem(.separator())

        let showItem = NSMenuItem(title: "Mở FanControl", action: #selector(showMainWindow), keyEquivalent: "o")
        showItem.target = self
        menu.addItem(showItem)

        let settingsItem = NSMenuItem(title: "Cài đặt...", action: #selector(openSettings), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)

        let updateTitle: String
        if let rel = updater.status.availableRelease {
            updateTitle = "Cập nhật mới v\(rel.cleanVersion)..."
        } else {
            updateTitle = "Kiểm tra cập nhật..."
        }
        let updateItem = NSMenuItem(title: updateTitle, action: #selector(checkForUpdates), keyEquivalent: "u")
        updateItem.target = self
        menu.addItem(updateItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "Thoát (Đưa quạt về Auto)", action: #selector(quitApp), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        statusItem.menu = menu
    }

    @objc private func selectSpeedLevel(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String,
              let level = engine.speedLevels.first(where: { $0.id == id }) else { return }
        engine.applySpeedLevel(level)
    }

    @objc private func selectCPUCurve() {
        if let curvePreset = engine.presets.first(where: { $0.id == "builtin.balanced" }) {
            engine.applyPreset(curvePreset)
        }
    }

    @objc private func toggleSmartAutoBoost() {
        engine.settings.smartAutoBoostEnabled.toggle()
    }

    @objc private func toggleHideDockIcon() {
        engine.settings.hideDockIcon.toggle()
    }

    @objc private func toggleLaunchAtLogin() {
        launchAtLogin.toggle()
    }

    @objc private func showMainWindow() {
        onShowMainWindow()
    }

    @objc private func openSettings() {
        onOpenSettings()
    }

    @objc private func checkForUpdates() {
        onShowMainWindow()
        if let rel = updater.status.availableRelease {
            Task { [weak self] in
                guard let self else { return }
                await self.updater.downloadAndInstall(release: rel) {
                    self.engine.handleAppTermination()
                }
            }
        } else {
            Task { [weak self] in
                await self?.updater.checkForUpdates(userInitiated: true)
            }
        }
    }

    @objc private func quitApp() {
        engine.handleAppTermination()
        NSApp.terminate(nil)
    }
}
