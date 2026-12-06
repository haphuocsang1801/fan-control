import Foundation

public enum HelperConstants {
    public static let socketPath = "/tmp/com.fancontrol.helper.sock"
    public static let launchDaemonLabel = "com.fancontrol.helper"
    public static let launchDaemonPlistPath = "/Library/LaunchDaemons/com.fancontrol.helper.plist"
    public static let installedHelperPath = "/Library/PrivilegedHelperTools/com.fancontrol.helper"
    /// If no heartbeat or command arrives for this many seconds when any fan is in manual mode,
    /// the helper resets all fans back to Automatic for hardware safety.
    public static let watchdogTimeoutSeconds: TimeInterval = 12.0
}

public enum HelperCommand: Codable, Sendable {
    case ping
    case setAuto(fanIndex: Int)
    case setManual(fanIndex: Int, targetRPM: Double)
    case resetAll
    case status
    case shutdown
}

public struct HelperResponse: Codable, Sendable {
    public let ok: Bool
    public let message: String?
    public let manualFanCount: Int?

    public init(ok: Bool, message: String? = nil, manualFanCount: Int? = nil) {
        self.ok = ok
        self.message = message
        self.manualFanCount = manualFanCount
    }
}
