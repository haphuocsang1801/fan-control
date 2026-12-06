import Foundation

public struct GitHubReleaseAsset: Codable, Equatable, Sendable {
    public let name: String
    public let browserDownloadURL: String
    public let size: Int

    enum CodingKeys: String, CodingKey {
        case name
        case browserDownloadURL = "browser_download_url"
        case size
    }
}

public struct GitHubRelease: Codable, Equatable, Sendable {
    public let tagName: String
    public let name: String?
    public let body: String?
    public let htmlURL: String
    public let publishedAt: String?
    public let prerelease: Bool?
    public let draft: Bool?
    public let assets: [GitHubReleaseAsset]

    enum CodingKeys: String, CodingKey {
        case tagName = "tag_name"
        case name
        case body
        case htmlURL = "html_url"
        case publishedAt = "published_at"
        case prerelease
        case draft
        case assets
    }

    public var cleanVersion: String {
        Self.normalizeVersion(tagName)
    }

    public var zipAsset: GitHubReleaseAsset? {
        assets.first(where: { $0.name.lowercased().hasSuffix(".zip") && $0.name.lowercased().contains("fancontrol") })
            ?? assets.first(where: { $0.name.lowercased().hasSuffix(".zip") })
    }

    public static func normalizeVersion(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("v") || s.hasPrefix("V") {
            s.removeFirst()
        }
        return s
    }

    /// Returns true if `remote` is strictly newer than `current` using semantic version comparison.
    public static func isVersionNewer(remote: String, current: String) -> Bool {
        let rParts = parseComponents(remote)
        let cParts = parseComponents(current)
        let count = max(rParts.count, cParts.count)
        for i in 0..<count {
            let rv = i < rParts.count ? rParts[i] : 0
            let cv = i < cParts.count ? cParts[i] : 0
            if rv != cv {
                return rv > cv
            }
        }
        return false
    }

    private static func parseComponents(_ raw: String) -> [Int] {
        let core = normalizeVersion(raw).split(separator: "-", maxSplits: 1).first.map(String.init) ?? ""
        return core.split(separator: ".").map { Int($0) ?? 0 }
    }
}

public enum UpdateStatus: Equatable, Sendable {
    case idle
    case checking
    case upToDate(currentVersion: String)
    case available(GitHubRelease)
    case downloading(progress: Double, version: String)
    case installing(version: String)
    case error(String)

    public var availableRelease: GitHubRelease? {
        if case .available(let release) = self { return release }
        return nil
    }

    public var isBusy: Bool {
        switch self {
        case .checking, .downloading, .installing: return true
        default: return false
        }
    }
}

@MainActor
public final class AppUpdater: NSObject, ObservableObject {
    public static let githubOwner = "haphuocsang1801"
    public static let githubRepo = "fan-control"
    public static let repoHTMLURL = "https://github.com/\(githubOwner)/\(githubRepo)"
    public static let latestReleaseAPIURL = URL(string: "https://api.github.com/repos/\(githubOwner)/\(githubRepo)/releases/latest")!

    @Published public private(set) var status: UpdateStatus = .idle
    @Published public private(set) var lastCheckedAt: Date? = nil
    @Published public private(set) var latestRelease: GitHubRelease? = nil

    public let currentVersion: String
    private var periodicTimer: Timer?
    private var activeDownloadTask: URLSessionDownloadTask?
    private var downloadContinuation: CheckedContinuation<URL, Error>?
    private var downloadingVersion: String = ""

    public init(currentVersion: String? = nil) {
        let bundleVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String
        self.currentVersion = currentVersion ?? bundleVersion ?? "1.1.2"
        super.init()
    }

    deinit {
        periodicTimer?.invalidate()
    }

    public func startAutoCheckIfEnabled(_ enabled: Bool) {
        periodicTimer?.invalidate()
        guard enabled else { return }

        // Silent check shortly after launch
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            await self?.checkForUpdates(userInitiated: false)
        }

        // Periodic check every 6 hours
        periodicTimer = Timer.scheduledTimer(withTimeInterval: 6 * 3600, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                await self?.checkForUpdates(userInitiated: false)
            }
        }
    }

    public func checkForUpdates(userInitiated: Bool) async {
        guard !status.isBusy else { return }
        status = .checking

        do {
            var request = URLRequest(url: Self.latestReleaseAPIURL)
            request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            request.setValue("FanControl/\(currentVersion)", forHTTPHeaderField: "User-Agent")
            request.timeoutInterval = 15

            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                throw NSError(domain: "AppUpdater", code: -1, userInfo: [NSLocalizedDescriptionKey: "Phản hồi không hợp lệ từ GitHub."])
            }
            if http.statusCode == 404 {
                lastCheckedAt = Date()
                status = userInitiated ? .upToDate(currentVersion: currentVersion) : .idle
                return
            }
            guard (200..<300).contains(http.statusCode) else {
                throw NSError(domain: "AppUpdater", code: http.statusCode, userInfo: [NSLocalizedDescriptionKey: "GitHub trả về mã lỗi HTTP \(http.statusCode)."])
            }

            let release = try JSONDecoder().decode(GitHubRelease.self, from: data)
            lastCheckedAt = Date()
            latestRelease = release

            if GitHubRelease.isVersionNewer(remote: release.tagName, current: currentVersion) {
                status = .available(release)
            } else {
                status = userInitiated ? .upToDate(currentVersion: currentVersion) : .idle
            }
        } catch {
            if userInitiated {
                status = .error("Không thể kiểm tra cập nhật: \(error.localizedDescription)")
            } else {
                status = .idle
            }
        }
    }

    public func downloadAndInstall(release: GitHubRelease, beforeTerminate: @escaping () -> Void) async {
        guard let asset = release.zipAsset,
              let downloadURL = URL(string: asset.browserDownloadURL) else {
            status = .error("Bản release v\(release.cleanVersion) không có file .zip để tự cập nhật.")
            return
        }

        downloadingVersion = release.cleanVersion
        status = .downloading(progress: 0, version: release.cleanVersion)

        do {
            let downloadedZip = try await downloadFile(from: downloadURL)
            status = .installing(version: release.cleanVersion)

            let fm = FileManager.default
            let stagingDir = fm.temporaryDirectory.appendingPathComponent("FanControl-Update-\(UUID().uuidString)", isDirectory: true)
            try fm.createDirectory(at: stagingDir, withIntermediateDirectories: true)

            let zipCopy = stagingDir.appendingPathComponent("release.zip")
            try fm.moveItem(at: downloadedZip, to: zipCopy)

            let extractDir = stagingDir.appendingPathComponent("extracted", isDirectory: true)
            try fm.createDirectory(at: extractDir, withIntermediateDirectories: true)

            try runProcess("/usr/bin/ditto", args: ["-xk", zipCopy.path, extractDir.path])

            guard let newAppURL = findAppBundle(in: extractDir) else {
                throw NSError(domain: "AppUpdater", code: 2, userInfo: [NSLocalizedDescriptionKey: "Không tìm thấy FanControl.app trong gói cập nhật."])
            }

            let execCheck = newAppURL.appendingPathComponent("Contents/MacOS/FanControl").path
            guard fm.isExecutableFile(atPath: execCheck) else {
                throw NSError(domain: "AppUpdater", code: 3, userInfo: [NSLocalizedDescriptionKey: "File thực thi trong bản cập nhật không hợp lệ."])
            }

            // Clear quarantine attribute so macOS opens cleanly after update
            _ = try? runProcess("/usr/bin/xattr", args: ["-dr", "com.apple.quarantine", newAppURL.path])

            let targetAppURL = currentBundleInstallURL()
            let pid = ProcessInfo.processInfo.processIdentifier
            try launchSwapAndRelaunchScript(
                parentPID: pid,
                newAppPath: newAppURL.path,
                targetAppPath: targetAppURL.path,
                stagingPath: stagingDir.path
            )

            // Reset fans to Auto and quit cleanly so the swap script replaces the bundle & relaunches
            beforeTerminate()
            try? await Task.sleep(nanoseconds: 150_000_000)
            exit(0)
        } catch {
            status = .error("Cập nhật thất bại: \(error.localizedDescription)")
        }
    }

    public func dismissStatus() {
        if case .error = status { status = .idle }
        if case .upToDate = status { status = .idle }
    }

    // MARK: - Helpers

    private func currentBundleInstallURL() -> URL {
        let bundleURL = Bundle.main.bundleURL
        if bundleURL.pathExtension.lowercased() == "app" {
            return bundleURL
        }
        return URL(fileURLWithPath: "/Applications/FanControl.app")
    }

    private func findAppBundle(in directory: URL) -> URL? {
        let fm = FileManager.default
        if let direct = try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) {
            if let match = direct.first(where: { $0.pathExtension.lowercased() == "app" }) {
                return match
            }
            for sub in direct {
                if let nested = try? fm.contentsOfDirectory(at: sub, includingPropertiesForKeys: nil),
                   let match = nested.first(where: { $0.pathExtension.lowercased() == "app" }) {
                    return match
                }
            }
        }
        return nil
    }

    private func downloadFile(from url: URL) async throws -> URL {
        try await withCheckedThrowingContinuation { continuation in
            self.downloadContinuation = continuation
            let config = URLSessionConfiguration.ephemeral
            let session = URLSession(configuration: config, delegate: self, delegateQueue: nil)
            var request = URLRequest(url: url)
            request.setValue("FanControl/\(currentVersion)", forHTTPHeaderField: "User-Agent")
            let task = session.downloadTask(with: request)
            self.activeDownloadTask = task
            task.resume()
        }
    }

    private func launchSwapAndRelaunchScript(
        parentPID: Int32,
        newAppPath: String,
        targetAppPath: String,
        stagingPath: String
    ) throws {
        let parentDir = URL(fileURLWithPath: targetAppPath).deletingLastPathComponent().path
        let needsAdmin = !FileManager.default.isWritableFile(atPath: parentDir)

        let qNew = Self.shellSingleQuote(newAppPath)
        let qTarget = Self.shellSingleQuote(targetAppPath)
        let qStaging = Self.shellSingleQuote(stagingPath)

        let swapCmd: String
        if needsAdmin {
            let inner = "rm -rf \(qTarget) && cp -R \(qNew) \(qTarget)"
                .replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: "\"", with: "\\\"")
            swapCmd = "/usr/bin/osascript -e 'do shell script \"\(inner)\" with administrator privileges'"
        } else {
            swapCmd = "rm -rf \(qTarget) && mv \(qNew) \(qTarget)"
        }

        let script = """
        #!/bin/sh
        while kill -0 \(parentPID) 2>/dev/null; do
            sleep 0.2
        done
        sleep 0.3
        \(swapCmd)
        /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f \(qTarget) >/dev/null 2>&1 || true
        open -n \(qTarget)
        rm -rf \(qStaging)
        """

        let scriptURL = URL(fileURLWithPath: stagingPath).appendingPathComponent("apply_update.sh")
        try script.write(to: scriptURL, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptURL.path)

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/bin/sh")
        proc.arguments = ["-c", "\(Self.shellSingleQuote(scriptURL.path)) >/tmp/com.fancontrol.update.log 2>&1 </dev/null &"]
        try proc.run()
    }

    @discardableResult
    private func runProcess(_ path: String, args: [String]) throws -> Int32 {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: path)
        proc.arguments = args
        try proc.run()
        proc.waitUntilExit()
        if proc.terminationStatus != 0 {
            throw NSError(domain: "AppUpdater", code: Int(proc.terminationStatus), userInfo: [
                NSLocalizedDescriptionKey: "Lệnh \(path) thất bại (mã \(proc.terminationStatus))."
            ])
        }
        return proc.terminationStatus
    }

    private static func shellSingleQuote(_ str: String) -> String {
        "'" + str.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}

extension AppUpdater: URLSessionDownloadDelegate {
    nonisolated public func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        guard totalBytesExpectedToWrite > 0 else { return }
        let progress = min(max(Double(totalBytesWritten) / Double(totalBytesExpectedToWrite), 0), 1)
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.status = .downloading(progress: progress, version: self.downloadingVersion)
        }
    }

    nonisolated public func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didFinishDownloadingTo location: URL
    ) {
        let fm = FileManager.default
        let tempCopy = fm.temporaryDirectory.appendingPathComponent("fancontrol-dl-\(UUID().uuidString).zip")
        do {
            try fm.copyItem(at: location, to: tempCopy)
            Task { @MainActor [weak self] in
                self?.downloadContinuation?.resume(returning: tempCopy)
                self?.downloadContinuation = nil
            }
        } catch {
            Task { @MainActor [weak self] in
                self?.downloadContinuation?.resume(throwing: error)
                self?.downloadContinuation = nil
            }
        }
        session.finishTasksAndInvalidate()
    }

    nonisolated public func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        didCompleteWithError error: Error?
    ) {
        if let error {
            Task { @MainActor [weak self] in
                self?.downloadContinuation?.resume(throwing: error)
                self?.downloadContinuation = nil
            }
            session.invalidateAndCancel()
        }
    }
}
