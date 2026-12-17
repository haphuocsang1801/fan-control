import SwiftUI
import FanControlCore

struct SettingsView: View {
    @ObservedObject var engine: FanControllerEngine
    @ObservedObject var updater: AppUpdater
    @ObservedObject var launchAtLogin: LaunchAtLoginManager

    var body: some View {
        Form {
            Section("General") {
                Toggle(
                    "Khởi động cùng máy (Launch at Login)",
                    isOn: Binding(
                        get: { launchAtLogin.isEnabled },
                        set: { launchAtLogin.setEnabled($0) }
                    )
                )

                if launchAtLogin.requiresApproval {
                    HStack {
                        Text("Cần cấp quyền trong System Settings → General → Login Items.")
                            .font(.caption)
                            .foregroundStyle(.orange)
                        Spacer()
                        Button("Mở Cài đặt") {
                            launchAtLogin.openSystemSettings()
                        }
                        .controlSize(.small)
                    }
                }

                if let error = launchAtLogin.errorMessage {
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(.red)
                }

                Picker("Temperature Unit", selection: $engine.settings.temperatureUnit) {
                    ForEach(TemperatureUnit.allCases, id: \.self) { unit in
                        Text(unit.rawValue).tag(unit)
                    }
                }
                .pickerStyle(.segmented)

                Picker("Refresh Interval", selection: $engine.settings.pollingIntervalSeconds) {
                    Text("1 second").tag(1.0)
                    Text("2 seconds").tag(2.0)
                    Text("3 seconds").tag(3.0)
                    Text("5 seconds").tag(5.0)
                }

                Toggle("Show all raw SMC & IOHID sensors", isOn: $engine.settings.showAllRawSensors)
            }

            Section("Menu Bar & Dock") {
                Toggle("Ẩn icon trên Dock (chỉ hiện trên Menu Bar)", isOn: $engine.settings.hideDockIcon)

                Picker("Display Mode", selection: $engine.settings.menuBarDisplayMode) {
                    ForEach(MenuBarDisplayMode.allCases, id: \.self) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }

                if !engine.fans.isEmpty {
                    Picker("Displayed Fan", selection: $engine.settings.menuBarFanIndex) {
                        ForEach(engine.fans) { fan in
                            Text(fan.name).tag(fan.id)
                        }
                    }
                }

                if !engine.sensors.isEmpty {
                    Picker("Displayed Sensor", selection: $engine.settings.menuBarSensorID) {
                        ForEach(engine.sensors.prefix(25)) { sensor in
                            Text(sensor.name).tag(sensor.id)
                        }
                    }
                }
            }

            Section("Hardware Safety") {
                Toggle("Tự nâng tốc độ khi máy nóng (Smart Auto-Boost)", isOn: $engine.settings.smartAutoBoostEnabled)

                if engine.settings.smartAutoBoostEnabled {
                    HStack {
                        Text("Bắt đầu tự nâng từ")
                        Slider(value: $engine.settings.smartAutoBoostStartTempC, in: 75...94, step: 1)
                        Text(engine.settings.temperatureUnit.format(engine.settings.smartAutoBoostStartTempC, decimals: 0))
                            .monospacedDigit()
                            .frame(width: 48, alignment: .trailing)
                    }
                }

                Toggle("Emergency Thermal Protection", isOn: $engine.settings.emergencyProtectionEnabled)

                if engine.settings.emergencyProtectionEnabled {
                    HStack {
                        Text("Ngưỡng khẩn cấp (Max)")
                        Slider(value: $engine.settings.emergencyTempThresholdC, in: 90...105, step: 1)
                        Text(engine.settings.temperatureUnit.format(engine.settings.emergencyTempThresholdC, decimals: 0))
                            .monospacedDigit()
                            .frame(width: 48, alignment: .trailing)
                    }
                }
                Text("Khi nhiệt độ CPU/GPU vượt ngưỡng bắt đầu tự nâng, quạt sẽ tự tăng dần vượt mức bạn chọn và tự hạ lại khi nguội bớt 4°C. Quạt luôn tự trả về Auto khi thoát app.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Privileged SMC Helper") {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Status: \(engine.privilegeMode.label)")
                            .font(.callout.weight(.medium))
                        Text(engine.isLaunchDaemonInstalled
                             ? "Permanent system daemon installed — no password prompt needed on launch."
                             : "Session helper only — install permanent helper to skip password prompts.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if engine.isLaunchDaemonInstalled {
                        Button("Uninstall Helper", role: .destructive) {
                            engine.uninstallPermanentHelper()
                        }
                    } else {
                        Button("Install Helper...") {
                            engine.installPermanentHelper()
                        }
                        .buttonStyle(.borderedProminent)
                    }
                }
            }

            Section("Cập nhật ứng dụng (GitHub Releases)") {
                Toggle("Tự động kiểm tra bản mới khi mở app", isOn: $engine.settings.autoCheckForUpdates)

                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Phiên bản hiện tại: v\(updater.currentVersion)")
                            .font(.callout.weight(.medium))
                        Text(updateStatusText)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if let release = updater.status.availableRelease {
                        Button("Cập nhật v\(release.cleanVersion)") {
                            Task {
                                await updater.downloadAndInstall(release: release) {
                                    engine.handleAppTermination()
                                }
                            }
                        }
                        .buttonStyle(.borderedProminent)
                    } else {
                        Button("Kiểm tra ngay") {
                            Task {
                                await updater.checkForUpdates(userInitiated: true)
                            }
                        }
                        .disabled(updater.status.isBusy)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 500, height: 560)
    }

    private var updateStatusText: String {
        switch updater.status {
        case .idle:
            return "Nguồn: github.com/\(AppUpdater.githubOwner)/\(AppUpdater.githubRepo)"
        case .checking:
            return "Đang kiểm tra bản phát hành mới trên GitHub..."
        case .upToDate(let v):
            return "Bạn đang dùng bản mới nhất (v\(v))."
        case .available(let release):
            return "Có bản mới v\(release.cleanVersion) sẵn sàng cài đặt!"
        case .downloading(let progress, let v):
            return "Đang tải v\(v)... \(Int((progress * 100).rounded()))%"
        case .installing(let v):
            return "Đang cài đặt v\(v)..."
        case .error(let msg):
            return msg
        }
    }
}
