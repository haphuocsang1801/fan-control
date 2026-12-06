import Foundation
import Darwin

public enum PrivilegeMode: Equatable, Sendable {
    case readOnly
    case rootDirect
    case helperConnected

    public var isWritable: Bool {
        self != .readOnly
    }

    public var label: String {
        switch self {
        case .readOnly: return "Read-Only"
        case .rootDirect: return "Root Direct"
        case .helperConnected: return "Helper Active"
        }
    }
}

public enum HelperClientError: LocalizedError, Sendable {
    case helperNotRunning
    case helperBinaryNotFound
    case authorizationCancelled
    case authorizationFailed(String)
    case communicationFailed(String)
    case commandRejected(String)

    public var errorDescription: String? {
        switch self {
        case .helperNotRunning:
            return "Privileged helper is not running. Click 'Unlock Control' to authorize."
        case .helperBinaryNotFound:
            return "Could not locate FanControlHelper executable."
        case .authorizationCancelled:
            return "Administrator authorization was cancelled."
        case .authorizationFailed(let msg):
            return "Administrator authorization failed: \(msg)"
        case .communicationFailed(let msg):
            return "Helper communication failed: \(msg)"
        case .commandRejected(let msg):
            return msg
        }
    }
}

public final class HelperClient: @unchecked Sendable {
    private let smc: SMCClient

    public init(smc: SMCClient) {
        self.smc = smc
    }

    public var isRunningAsRoot: Bool {
        geteuid() == 0
    }

    public var isLaunchDaemonInstalled: Bool {
        FileManager.default.fileExists(atPath: HelperConstants.launchDaemonPlistPath)
            && FileManager.default.fileExists(atPath: HelperConstants.installedHelperPath)
    }

    public func currentPrivilegeMode() -> PrivilegeMode {
        if isRunningAsRoot {
            return .rootDirect
        }
        if let resp = try? send(.ping), resp.ok {
            return .helperConnected
        }
        return .readOnly
    }

    public func findHelperBinaryPath() -> String? {
        let fm = FileManager.default
        // 1. Inside .app bundle (Contents/MacOS/FanControlHelper)
        if let execURL = Bundle.main.executableURL {
            let sibling = execURL.deletingLastPathComponent().appendingPathComponent("FanControlHelper").path
            if fm.isExecutableFile(atPath: sibling) {
                return sibling
            }
        }
        // 2. Installed LaunchDaemon helper
        if fm.isExecutableFile(atPath: HelperConstants.installedHelperPath) {
            return HelperConstants.installedHelperPath
        }
        // 3. Relative to current working directory (.build/release or .build/debug)
        let cwd = fm.currentDirectoryPath
        for candidate in [
            "\(cwd)/.build/release/FanControlHelper",
            "\(cwd)/.build/debug/FanControlHelper",
            "\(cwd)/FanControl.app/Contents/MacOS/FanControlHelper"
        ] {
            if fm.isExecutableFile(atPath: candidate) {
                return candidate
            }
        }
        return nil
    }

    // MARK: - Fan Control Commands

    public func setFanAuto(index: Int) throws {
        if isRunningAsRoot {
            try smc.setFanAuto(index: index)
            return
        }
        let resp = try send(.setAuto(fanIndex: index))
        if !resp.ok {
            throw HelperClientError.commandRejected(resp.message ?? "Failed to set Auto mode")
        }
    }

    public func setFanManual(index: Int, targetRPM: Double) throws {
        if isRunningAsRoot {
            try smc.setFanManual(index: index, targetRPM: targetRPM)
            return
        }
        let resp = try send(.setManual(fanIndex: index, targetRPM: targetRPM))
        if !resp.ok {
            throw HelperClientError.commandRejected(resp.message ?? "Failed to set manual RPM")
        }
    }

    public func resetAllFans() {
        if isRunningAsRoot {
            smc.resetAllFansToAuto()
            return
        }
        _ = try? send(.resetAll)
    }

    public func ping() -> Bool {
        if isRunningAsRoot { return true }
        return (try? send(.ping))?.ok ?? false
    }

    public func shutdownSessionHelper() {
        if isRunningAsRoot {
            smc.resetAllFansToAuto()
            return
        }
        _ = try? send(.shutdown)
    }

    // MARK: - Unix Socket Transport

    public func send(_ command: HelperCommand) throws -> HelperResponse {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else {
            throw HelperClientError.communicationFailed("socket() failed")
        }
        defer { close(fd) }

        var tv = timeval(tv_sec: 2, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let pathBytes = Array(HelperConstants.socketPath.utf8CString)
        withUnsafeMutableBytes(of: &addr.sun_path) { buf in
            for i in 0..<min(pathBytes.count, buf.count) {
                buf[i] = UInt8(bitPattern: pathBytes[i])
            }
        }

        let connRes = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                connect(fd, sockPtr, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard connRes == 0 else {
            throw HelperClientError.helperNotRunning
        }

        let payload = try JSONEncoder().encode(command)
        let sent = payload.withUnsafeBytes { rawBuf -> Int in
            guard let base = rawBuf.baseAddress else { return -1 }
            return Darwin.send(fd, base, payload.count, 0)
        }
        guard sent == payload.count else {
            throw HelperClientError.communicationFailed("send() incomplete")
        }

        var buffer = [UInt8](repeating: 0, count: 4096)
        let n = recv(fd, &buffer, buffer.count, 0)
        guard n > 0 else {
            throw HelperClientError.communicationFailed("Empty response from helper")
        }
        return try JSONDecoder().decode(HelperResponse.self, from: Data(buffer[0..<n]))
    }

    // MARK: - Privilege Elevation (macOS Admin Auth Dialog)

    /// Starts the helper daemon for the current app session using macOS's native administrator prompt.
    public func launchSessionHelperWithAdminPrompt() throws {
        guard let helperPath = findHelperBinaryPath() else {
            throw HelperClientError.helperBinaryNotFound
        }
        let escaped = Self.shellSingleQuote(helperPath)
        // Note: Do NOT use `nohup` inside `osascript do shell script` — macOS has no controlling
        // tty there and `nohup` exits with "can't detach from console: No such process".
        // FanControlHelper ignores SIGHUP directly.
        let cmd = "\(escaped) --session >/tmp/com.fancontrol.helper.log 2>&1 </dev/null &"
        try runWithAdminPrivileges(shellCommand: cmd)

        // Wait up to 3 seconds for socket to come online
        for _ in 0..<30 {
            if ping() { return }
            Thread.sleep(forTimeInterval: 0.1)
        }
        throw HelperClientError.communicationFailed("Helper started but socket did not respond in time.")
    }

    /// Permanently installs the privileged LaunchDaemon so future launches don't prompt for a password.
    public func installLaunchDaemonWithAdminPrompt() throws {
        guard let helperPath = findHelperBinaryPath() else {
            throw HelperClientError.helperBinaryNotFound
        }
        let plistContent = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
            <key>Label</key>
            <string>\(HelperConstants.launchDaemonLabel)</string>
            <key>ProgramArguments</key>
            <array>
                <string>\(HelperConstants.installedHelperPath)</string>
            </array>
            <key>RunAtLoad</key>
            <true/>
            <key>KeepAlive</key>
            <true/>
            <key>StandardErrorPath</key>
            <string>/tmp/com.fancontrol.helper.log</string>
        </dict>
        </plist>
        """
        let tmpPlist = "/tmp/com.fancontrol.helper.install.plist"
        try plistContent.write(toFile: tmpPlist, atomically: true, encoding: .utf8)

        let src = Self.shellSingleQuote(helperPath)
        let dst = Self.shellSingleQuote(HelperConstants.installedHelperPath)
        let plistDst = Self.shellSingleQuote(HelperConstants.launchDaemonPlistPath)
        let plistTmp = Self.shellSingleQuote(tmpPlist)

        let script = """
        mkdir -p /Library/PrivilegedHelperTools && \
        cp -f \(src) \(dst) && \
        chown root:wheel \(dst) && \
        chmod 755 \(dst) && \
        cp -f \(plistTmp) \(plistDst) && \
        rm -f \(plistTmp) && \
        chown root:wheel \(plistDst) && \
        chmod 644 \(plistDst) && \
        launchctl bootout system/\(HelperConstants.launchDaemonLabel) 2>/dev/null || true; \
        launchctl bootstrap system \(plistDst)
        """
        try runWithAdminPrivileges(shellCommand: script)

        for _ in 0..<30 {
            if ping() { return }
            Thread.sleep(forTimeInterval: 0.1)
        }
        throw HelperClientError.communicationFailed("LaunchDaemon installed but socket did not respond.")
    }

    public func uninstallLaunchDaemonWithAdminPrompt() throws {
        let dst = Self.shellSingleQuote(HelperConstants.installedHelperPath)
        let plistDst = Self.shellSingleQuote(HelperConstants.launchDaemonPlistPath)
        let script = """
        launchctl bootout system/\(HelperConstants.launchDaemonLabel) 2>/dev/null || true; \
        rm -f \(plistDst) \(dst) \(Self.shellSingleQuote(HelperConstants.socketPath))
        """
        try runWithAdminPrivileges(shellCommand: script)
    }

    private func runWithAdminPrivileges(shellCommand: String) throws {
        let appleScriptEscaped = shellCommand
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        let script = "do shell script \"\(appleScriptEscaped)\" with administrator privileges"

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-e", script]

        let stderrPipe = Pipe()
        process.standardError = stderrPipe
        try process.run()
        process.waitUntilExit()

        if process.terminationStatus != 0 {
            let errData = stderrPipe.fileHandleForReading.readDataToEndOfFile()
            let errStr = String(data: errData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "Unknown error"
            if errStr.contains("User canceled") || errStr.contains("-128") {
                throw HelperClientError.authorizationCancelled
            }
            throw HelperClientError.authorizationFailed(errStr)
        }
    }

    private static func shellSingleQuote(_ str: String) -> String {
        "'" + str.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
