import SwiftUI
import FanControlCore

struct ContentView: View {
    @ObservedObject var engine: FanControllerEngine
    @ObservedObject var updater: AppUpdater
    @ObservedObject var launchAtLogin: LaunchAtLoginManager
    @State private var configuringFan: FanSnapshot? = nil
    @State private var showSettingsSheet = false
    @State private var showAllSensors = false

    private let levelColumns = [
        GridItem(.flexible(), spacing: 7),
        GridItem(.flexible(), spacing: 7),
        GridItem(.flexible(), spacing: 7),
        GridItem(.flexible(), spacing: 7)
    ]

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider()
            bannersView

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    thermalSummaryStrip
                    masterSpeedLevelsSection
                    fansSection
                    sensorsDisclosureSection
                }
                .padding(14)
            }

            Divider()
            bottomStatusBar
        }
        .frame(minWidth: 430, minHeight: 520)
        .sheet(item: $configuringFan) { fan in
            FanConfigSheet(engine: engine, fan: fan)
        }
        .sheet(isPresented: $showSettingsSheet) {
            VStack(spacing: 0) {
                SettingsView(engine: engine, updater: updater, launchAtLogin: launchAtLogin)
                Divider()
                HStack {
                    Spacer()
                    Button("Xong") { showSettingsSheet = false }
                        .keyboardShortcut(.defaultAction)
                }
                .padding(12)
            }
        }
    }

    // MARK: - Header

    private var headerBar: some View {
        HStack(spacing: 10) {
            if let appIcon = NSApp.applicationIconImage {
                Image(nsImage: appIcon)
                    .resizable()
                    .frame(width: 28, height: 28)
                    .clipShape(RoundedRectangle(cornerRadius: 7))
            } else {
                Image(systemName: "fanblades.fill")
                    .font(.title3)
                    .foregroundStyle(.blue)
            }

            VStack(alignment: .leading, spacing: 1) {
                Text("FanControl")
                    .font(.headline)
                Text(engine.chipName)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            if engine.privilegeMode.isWritable {
                Label("Active", systemImage: "checkmark.shield.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.green)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color.green.opacity(0.14), in: Capsule())
            } else {
                Button {
                    engine.ensureAuthorized()
                } label: {
                    Label("Unlock", systemImage: "lock.fill")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.borderedProminent)
                .tint(.orange)
                .controlSize(.small)
                .help("Cấp quyền quản trị để điều khiển tốc độ quạt")
            }

            Picker("", selection: $engine.settings.temperatureUnit) {
                Text("°C").tag(TemperatureUnit.celsius)
                Text("°F").tag(TemperatureUnit.fahrenheit)
            }
            .pickerStyle(.segmented)
            .frame(width: 62)

            Button {
                showSettingsSheet = true
            } label: {
                Image(systemName: "gearshape")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .help("Cài đặt")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(.bar)
    }

    // MARK: - Banners

    @ViewBuilder
    private var bannersView: some View {
        if let error = engine.lastError {
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red)
                Text(error)
                    .font(.caption)
                    .lineLimit(2)
                Spacer()
                Button("Đóng") { engine.dismissError() }
                    .buttonStyle(.borderless)
                    .font(.caption)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .background(Color.red.opacity(0.12))
        }

        if let banner = engine.statusBanner {
            HStack(spacing: 8) {
                Image(systemName: engine.emergencyOverrideActive ? "flame.fill" : "checkmark.circle.fill")
                    .foregroundStyle(engine.emergencyOverrideActive ? .red : .green)
                Text(banner)
                    .font(.caption)
                    .lineLimit(2)
                Spacer()
                if !engine.emergencyOverrideActive {
                    Button("Đóng") { engine.dismissBanner() }
                        .buttonStyle(.borderless)
                        .font(.caption)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .background((engine.emergencyOverrideActive ? Color.red : Color.green).opacity(0.12))
        }

        updateBannerView
    }

    @ViewBuilder
    private var updateBannerView: some View {
        switch updater.status {
        case .available(let release):
            HStack(spacing: 8) {
                Image(systemName: "arrow.down.circle.fill")
                    .foregroundStyle(.blue)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Có bản cập nhật mới v\(release.cleanVersion)")
                        .font(.caption.weight(.semibold))
                    if let body = release.body?.trimmingCharacters(in: .whitespacesAndNewlines), !body.isEmpty {
                        Text(body.components(separatedBy: .newlines).first ?? "")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                Spacer()
                Button("Cập nhật") {
                    Task {
                        await updater.downloadAndInstall(release: release) {
                            engine.handleAppTermination()
                        }
                    }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.mini)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .background(Color.blue.opacity(0.14))

        case .downloading(let progress, let version):
            HStack(spacing: 8) {
                ProgressView(value: progress)
                    .frame(width: 90)
                Text("Đang tải v\(version)... \(Int((progress * 100).rounded()))%")
                    .font(.caption.monospacedDigit())
                Spacer()
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .background(Color.blue.opacity(0.12))

        case .installing(let version):
            HStack(spacing: 8) {
                ProgressView()
                    .controlSize(.small)
                Text("Đang cài đặt v\(version) và khởi động lại...")
                    .font(.caption)
                Spacer()
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .background(Color.blue.opacity(0.12))

        case .error(let msg):
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.circle.fill")
                    .foregroundStyle(.orange)
                Text(msg)
                    .font(.caption)
                    .lineLimit(2)
                Spacer()
                Button("Đóng") { updater.dismissStatus() }
                    .buttonStyle(.borderless)
                    .font(.caption)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .background(Color.orange.opacity(0.12))

        default:
            EmptyView()
        }
    }

    // MARK: - Compact Thermal Summary Strip

    private var thermalSummaryStrip: some View {
        let items: [(String, Double?, String)] = [
            ("CPU Avg", engine.sensorTemperature(id: "virtual.cpu.avg"), "cpu"),
            ("CPU Peak", engine.sensorTemperature(id: "virtual.cpu.peak"), "flame"),
            ("GPU", engine.sensorTemperature(id: "virtual.gpu.avg"), "sparkles"),
            ("Battery", engine.sensorTemperature(id: "virtual.battery") ?? engine.sensorTemperature(id: "virtual.storage"), "battery.75percent")
        ]

        return HStack(spacing: 8) {
            ForEach(items, id: \.0) { label, temp, icon in
                let color = thermalColor(temp)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 4) {
                        Image(systemName: icon)
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                        Text(label)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    Text(temp.map { engine.settings.temperatureUnit.format($0, decimals: 0) } ?? "--")
                        .font(.system(size: 17, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(color)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
                .overlay(
                    RoundedRectangle(cornerRadius: 10)
                        .strokeBorder(Color.secondary.opacity(0.14), lineWidth: 1)
                )
            }
        }
    }

    private func thermalColor(_ celsius: Double?) -> Color {
        guard let t = celsius else { return .secondary }
        if t < 45 { return .cyan }
        if t < 65 { return .green }
        if t < 82 { return .orange }
        return .red
    }

    // MARK: - Master Numbered Speed Levels

    private var masterSpeedLevelsSection: some View {
        let levels = engine.speedLevels
        let activeID = engine.activeSpeedLevelID
        let isCurveActive = engine.activePresetID == "builtin.balanced"

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text("Mức tốc độ quạt")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    engine.settings.smartAutoBoostEnabled.toggle()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: engine.autoBoostActive ? "flame.fill" : "thermometer.sun.fill")
                            .font(.system(size: 10))
                        Text(engine.settings.smartAutoBoostEnabled
                             ? "Tự nâng ≥ \(engine.settings.temperatureUnit.format(engine.settings.smartAutoBoostStartTempC, decimals: 0))"
                             : "Tự nâng: Tắt")
                            .font(.caption2.weight(.semibold))
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(
                        engine.autoBoostActive
                            ? Color.red.opacity(0.20)
                            : (engine.settings.smartAutoBoostEnabled ? Color.orange.opacity(0.16) : Color.secondary.opacity(0.14)),
                        in: Capsule()
                    )
                    .foregroundStyle(
                        engine.autoBoostActive
                            ? .red
                            : (engine.settings.smartAutoBoostEnabled ? .orange : .secondary)
                    )
                }
                .buttonStyle(.plain)
                .help("Khi máy nóng hơn ngưỡng, tự động nâng tốc độ quạt vượt mức đã chọn và tự hạ lại khi nguội")
            }

            if let reason = engine.autoBoostReason {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.up.circle.fill")
                        .foregroundStyle(.orange)
                    Text(reason)
                        .font(.caption.weight(.medium))
                    Spacer()
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Color.orange.opacity(0.14), in: RoundedRectangle(cornerRadius: 8))
            }

            LazyVGrid(columns: levelColumns, spacing: 7) {
                ForEach(levels) { level in
                    let isSelected = activeID == level.id
                    let tint = levelTint(level)

                    Button {
                        engine.applySpeedLevel(level)
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 4) {
                                Text(level.stepLabel)
                                    .font(.system(size: 9.5, weight: .bold, design: .rounded))
                                    .frame(width: 16, height: 16)
                                    .background(
                                        isSelected ? Color.white.opacity(0.24) : tint.opacity(0.16),
                                        in: Circle()
                                    )
                                    .foregroundStyle(isSelected ? .white : tint)

                                Text(level.title)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(isSelected ? .white : .primary)
                                    .lineLimit(1)

                                Spacer(minLength: 0)
                            }

                            Text(compactLevelSubtitle(level))
                                .font(.system(size: 11, weight: .medium, design: .rounded).monospacedDigit())
                                .foregroundStyle(isSelected ? .white.opacity(0.92) : .secondary)
                                .lineLimit(1)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 7)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            isSelected ? tint : Color(nsColor: .controlBackgroundColor),
                            in: RoundedRectangle(cornerRadius: 10)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 10)
                                .strokeBorder(
                                    isSelected ? tint : Color.secondary.opacity(0.16),
                                    lineWidth: 1
                                )
                        )
                    }
                    .buttonStyle(.plain)
                }

                // 8th balanced tile: CPU Curve
                if let curvePreset = engine.presets.first(where: { $0.id == "builtin.balanced" }) {
                    Button {
                        engine.applyPreset(curvePreset)
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 4) {
                                Image(systemName: "chart.xyaxis.line")
                                    .font(.system(size: 9.5, weight: .bold))
                                    .frame(width: 16, height: 16)
                                    .background(
                                        isCurveActive ? Color.white.opacity(0.24) : Color.purple.opacity(0.16),
                                        in: Circle()
                                    )
                                    .foregroundStyle(isCurveActive ? .white : .purple)

                                Text("Curve")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(isCurveActive ? .white : .primary)
                                    .lineLimit(1)

                                Spacer(minLength: 0)
                            }

                            Text("55–85°C")
                                .font(.system(size: 11, weight: .medium, design: .rounded).monospacedDigit())
                                .foregroundStyle(isCurveActive ? .white.opacity(0.92) : .secondary)
                                .lineLimit(1)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 7)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            isCurveActive ? Color.purple : Color(nsColor: .controlBackgroundColor),
                            in: RoundedRectangle(cornerRadius: 10)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 10)
                                .strokeBorder(
                                    isCurveActive ? Color.purple : Color.secondary.opacity(0.16),
                                    lineWidth: 1
                                )
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func compactLevelSubtitle(_ level: FanSpeedLevel) -> String {
        if level.isAuto { return "System" }
        if level.isMax {
            if let maxVal = engine.fans.map(\.maxRPM).max() {
                return "\(Int(maxVal.rounded()))"
            }
            return "Max"
        }
        guard let rpm = level.rpm else { return "" }
        return "\(Int(rpm.rounded()))"
    }

    private func levelTint(_ level: FanSpeedLevel) -> Color {
        if level.isAuto { return .green }
        if level.isMax { return .red }
        switch level.stepLabel {
        case "1": return .cyan
        case "2": return .teal
        case "3": return .blue
        case "4": return .indigo
        case "5": return .orange
        default: return .blue
        }
    }

    // MARK: - Individual Fans

    private var fansSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Quạt (\(engine.fans.count))")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            if engine.fans.isEmpty {
                Text("Không tìm thấy quạt vật lý trên máy này.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 20)
            } else {
                ForEach(engine.fans) { fan in
                    let mode = engine.fanModes[fan.id] ?? .auto
                    let sName: String? = {
                        if case .sensorBased(let id, _, _) = mode {
                            return engine.sensorName(id: id)
                        }
                        return nil
                    }()
                    FanRowView(
                        fan: fan,
                        controlMode: mode,
                        speedLevels: engine.speedLevels,
                        activeLevelID: engine.activeSpeedLevelID(forFan: fan),
                        boostedTargetRPM: engine.boostedFanTargets[fan.id],
                        sensorName: sName,
                        unit: engine.settings.temperatureUnit,
                        onSelectLevel: { level in
                            engine.applySpeedLevel(level, forFan: fan)
                        },
                        onSetConstantRPM: { rpm in
                            engine.setMode(.constantRPM(rpm), forFan: fan.id)
                        },
                        onOpenCurve: {
                            configuringFan = fan
                        }
                    )
                }
            }
        }
    }

    // MARK: - Collapsible Detailed Sensors

    private var sensorsDisclosureSection: some View {
        DisclosureGroup(isExpanded: $showAllSensors) {
            SensorListView(engine: engine)
                .frame(height: 240)
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .overlay(
                    RoundedRectangle(cornerRadius: 10)
                        .strokeBorder(Color.secondary.opacity(0.15), lineWidth: 1)
                )
                .padding(.top, 6)
        } label: {
            HStack {
                Text("Cảm biến nhiệt độ chi tiết (\(engine.sensors.count))")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
            }
        }
    }

    // MARK: - Status Bar

    private var bottomStatusBar: some View {
        HStack {
            Text("\(engine.hardwareModel) • v\(updater.currentVersion)")
                .font(.caption2)
                .foregroundStyle(.secondary)
            Spacer()
            if engine.settings.emergencyProtectionEnabled {
                Label(
                    "Bảo vệ nhiệt ≥ \(engine.settings.temperatureUnit.format(engine.settings.emergencyTempThresholdC, decimals: 0))",
                    systemImage: "shield.checkered"
                )
                .font(.caption2)
                .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .background(.bar)
        .fixedSize(horizontal: false, vertical: true)
    }
}
