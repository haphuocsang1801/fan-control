import Foundation
import Darwin
import FanControlCore

/// Privileged root daemon that listens on a local Unix domain socket and executes
/// strictly validated SMC fan control commands (no arbitrary shell or arbitrary SMC keys).
/// Includes a safety dead-man's switch: if the GUI crashes or stops sending heartbeats,
/// all fans are automatically returned to macOS System Automatic control.
final class FanControlHelperDaemon {
    private let smc: SMCClient
    private var serverFD: Int32 = -1
    private var running = true
    private let stateLock = NSLock()
    private var lastActivityTime = Date()
    private var manualFans: Set<Int> = []
    private let sessionScoped: Bool

    init(sessionScoped: Bool) throws {
        self.smc = try SMCClient()
        self.sessionScoped = sessionScoped
    }

    func run() throws {
        guard geteuid() == 0 else {
            fputs("FanControlHelper must run as root.\n", stderr)
            exit(1)
        }

        setupSignals()
        try bindSocket()
        startWatchdogThread()

        fputs("[FanControlHelper] Listening on \(HelperConstants.socketPath) (sessionScoped=\(sessionScoped))\n", stderr)
        fflush(stderr)

        while running {
            var clientAddr = sockaddr_un()
            var clientLen = socklen_t(MemoryLayout<sockaddr_un>.size)
            let clientFD = withUnsafeMutablePointer(to: &clientAddr) { ptr in
                ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                    accept(serverFD, sockPtr, &clientLen)
                }
            }
            if clientFD < 0 {
                if errno == EINTR { continue }
                if !running { break }
                usleep(50_000)
                continue
            }
            handleClient(fd: clientFD)
            close(clientFD)
        }

        cleanup()
    }

    private func setupSignals() {
        signal(SIGPIPE, SIG_IGN)
        signal(SIGHUP, SIG_IGN)
        let handler: @convention(c) (Int32) -> Void = { _ in
            FanControlHelperDaemon.activeInstance?.requestStop()
        }
        FanControlHelperDaemon.activeInstance = self
        signal(SIGTERM, handler)
        signal(SIGINT, handler)
    }

    static var activeInstance: FanControlHelperDaemon?

    func requestStop() {
        running = false
        if serverFD >= 0 {
            shutdown(serverFD, SHUT_RDWR)
            close(serverFD)
            serverFD = -1
        }
    }

    private func bindSocket() throws {
        let path = HelperConstants.socketPath
        unlink(path)

        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
        }

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let pathBytes = Array(path.utf8CString)
        let maxLen = MemoryLayout.size(ofValue: addr.sun_path)
        guard pathBytes.count <= maxLen else {
            close(fd)
            throw NSError(domain: "FanControlHelper", code: 1, userInfo: [NSLocalizedDescriptionKey: "Socket path too long"])
        }
        withUnsafeMutableBytes(of: &addr.sun_path) { buf in
            for i in 0..<pathBytes.count {
                buf[i] = UInt8(bitPattern: pathBytes[i])
            }
        }

        let bindResult = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                bind(fd, sockPtr, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard bindResult == 0 else {
            let err = errno
            close(fd)
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(err))
        }

        // Allow local logged-in user GUI/CLI to connect to the socket.
        // Only typed fan commands with strictly clamped RPMs are accepted.
        chmod(path, 0o666)

        guard listen(fd, 16) == 0 else {
            let err = errno
            close(fd)
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(err))
        }

        serverFD = fd
    }

    private func startWatchdogThread() {
        Thread.detachNewThread { [weak self] in
            while let self = self, self.running {
                Thread.sleep(forTimeInterval: 2.0)
                self.stateLock.lock()
                let elapsed = Date().timeIntervalSince(self.lastActivityTime)
                let hasManual = !self.manualFans.isEmpty
                self.stateLock.unlock()

                if hasManual && elapsed > HelperConstants.watchdogTimeoutSeconds {
                    fputs("[FanControlHelper] Watchdog timeout (\(Int(elapsed))s without client heartbeat) — resetting all fans to Auto!\n", stderr)
                    fflush(stderr)
                    self.smc.resetAllFansToAuto()
                    self.stateLock.lock()
                    self.manualFans.removeAll()
                    self.stateLock.unlock()
                }
            }
        }
    }

    private func handleClient(fd: Int32) {
        var tv = timeval(tv_sec: 2, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))

        var buffer = [UInt8](repeating: 0, count: 4096)
        let n = recv(fd, &buffer, buffer.count, 0)
        guard n > 0 else { return }

        let data = Data(buffer[0..<n])
        let decoder = JSONDecoder()
        let encoder = JSONEncoder()

        let response: HelperResponse
        do {
            let cmd = try decoder.decode(HelperCommand.self, from: data)
            response = execute(cmd)
        } catch {
            response = HelperResponse(ok: false, message: "Invalid command: \(error.localizedDescription)")
        }

        if let outData = try? encoder.encode(response) {
            outData.withUnsafeBytes { rawBuf in
                if let base = rawBuf.baseAddress {
                    _ = send(fd, base, outData.count, 0)
                }
            }
        }
    }

    private func execute(_ cmd: HelperCommand) -> HelperResponse {
        stateLock.lock()
        lastActivityTime = Date()
        stateLock.unlock()

        switch cmd {
        case .ping, .status:
            stateLock.lock()
            let manualCount = manualFans.count
            stateLock.unlock()
            return HelperResponse(ok: true, message: "alive", manualFanCount: manualCount)

        case .setAuto(let fanIndex):
            do {
                try smc.setFanAuto(index: fanIndex)
                stateLock.lock()
                manualFans.remove(fanIndex)
                let count = manualFans.count
                stateLock.unlock()
                return HelperResponse(ok: true, message: "Fan \(fanIndex) set to Auto", manualFanCount: count)
            } catch {
                return HelperResponse(ok: false, message: error.localizedDescription)
            }

        case .setManual(let fanIndex, let targetRPM):
            do {
                try smc.setFanManual(index: fanIndex, targetRPM: targetRPM)
                stateLock.lock()
                manualFans.insert(fanIndex)
                let count = manualFans.count
                stateLock.unlock()
                return HelperResponse(ok: true, message: "Fan \(fanIndex) target set to \(Int(targetRPM.rounded())) RPM", manualFanCount: count)
            } catch {
                return HelperResponse(ok: false, message: error.localizedDescription)
            }

        case .resetAll:
            smc.resetAllFansToAuto()
            stateLock.lock()
            manualFans.removeAll()
            stateLock.unlock()
            return HelperResponse(ok: true, message: "All fans reset to Auto", manualFanCount: 0)

        case .shutdown:
            smc.resetAllFansToAuto()
            stateLock.lock()
            manualFans.removeAll()
            stateLock.unlock()
            if sessionScoped {
                DispatchQueue.global().asyncAfter(deadline: .now() + 0.1) { [weak self] in
                    self?.requestStop()
                }
            }
            return HelperResponse(ok: true, message: "Resetting fans and shutting down", manualFanCount: 0)
        }
    }

    private func cleanup() {
        fputs("[FanControlHelper] Shutting down — resetting all fans to Auto.\n", stderr)
        fflush(stderr)
        smc.resetAllFansToAuto()
        if serverFD >= 0 {
            close(serverFD)
            serverFD = -1
        }
        unlink(HelperConstants.socketPath)
    }
}

let args = CommandLine.arguments
let sessionScoped = args.contains("--session")
do {
    let daemon = try FanControlHelperDaemon(sessionScoped: sessionScoped)
    try daemon.run()
} catch {
    fputs("[FanControlHelper] Fatal error: \(error.localizedDescription)\n", stderr)
    exit(1)
}
