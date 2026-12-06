import Foundation

public struct FanSpeedLevel: Identifiable, Equatable, Sendable {
    public let id: String
    public let stepLabel: String
    public let title: String
    public let rpm: Double? // nil = Auto or Max
    public let isAuto: Bool
    public let isMax: Bool

    public init(
        id: String,
        stepLabel: String,
        title: String,
        rpm: Double? = nil,
        isAuto: Bool = false,
        isMax: Bool = false
    ) {
        self.id = id
        self.stepLabel = stepLabel
        self.title = title
        self.rpm = rpm
        self.isAuto = isAuto
        self.isMax = isMax
    }

    public func resolvedRPM(for fan: FanSnapshot) -> Double? {
        if isAuto { return nil }
        if isMax { return fan.maxRPM }
        guard let rpm else { return nil }
        return min(max(rpm, fan.minRPM), fan.maxRPM)
    }

    public func subtitle(for fans: [FanSnapshot]) -> String {
        if isAuto { return "System" }
        if isMax {
            if let maxVal = fans.map(\.maxRPM).max() {
                return "\(Int(maxVal.rounded())) RPM"
            }
            return "Max RPM"
        }
        guard let rpm else { return "" }
        let clamped = fans.isEmpty ? rpm : min(max(rpm, fans.map(\.minRPM).min() ?? rpm), fans.map(\.maxRPM).max() ?? rpm)
        return "\(Int(clamped.rounded())) RPM"
    }

    /// Standard concrete numbered speed levels shown in both the main window and Menu Bar.
    public static func defaultLevels(for fans: [FanSnapshot]) -> [FanSpeedLevel] {
        let minRPM = fans.map(\.minRPM).min() ?? 1200
        let maxRPM = fans.map(\.maxRPM).max() ?? 6000

        let quiet = max(minRPM, 1500)
        let low = min(max(2500, minRPM), maxRPM)
        let medium = min(max(3500, minRPM), maxRPM)
        let high = min(max(4500, minRPM), maxRPM)
        let veryHigh = min(max(5000, minRPM), maxRPM)

        return [
            FanSpeedLevel(id: "level.auto", stepLabel: "A", title: "Auto", isAuto: true),
            FanSpeedLevel(id: "level.1", stepLabel: "1", title: "Êm", rpm: quiet),
            FanSpeedLevel(id: "level.2", stepLabel: "2", title: "Nhẹ", rpm: low),
            FanSpeedLevel(id: "level.3", stepLabel: "3", title: "Vừa", rpm: medium),
            FanSpeedLevel(id: "level.4", stepLabel: "4", title: "Mạnh", rpm: high),
            FanSpeedLevel(id: "level.5", stepLabel: "5", title: "Cao", rpm: veryHigh),
            FanSpeedLevel(id: "level.6", stepLabel: "6", title: "Tối đa", isMax: true)
        ]
    }
}
