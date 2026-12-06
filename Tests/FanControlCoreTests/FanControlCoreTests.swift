import XCTest
@testable import FanControlCore

final class FanControlCoreTests: XCTestCase {
    func testFourCCRoundTrip() {
        for key in ["FNum", "F0Ac", "F0Md", "F0Tg", "FS! ", "Ftst", "#KEY"] {
            let code = SMCClient.fourCC(key)
            XCTAssertEqual(SMCClient.fromFourCC(code), key)
        }
    }

    func testSMCValueDecoding() {
        // Apple Silicon little-endian Float32 (flt )
        var rpm: Float32 = 2500.5
        let fltBytes = withUnsafeBytes(of: &rpm) { Array($0) }
        let fltVal = SMCValue(key: "F0Ac", dataType: "flt ", dataSize: 4, bytes: fltBytes)
        XCTAssertEqual(fltVal.asDouble ?? 0, 2500.5, accuracy: 0.01)

        // Intel 14.2 fixed-point big-endian (fpe2): 3000 RPM -> 3000 * 4 = 12000 = 0x2EE0
        let fpe2Val = SMCValue(key: "F0Ac", dataType: "fpe2", dataSize: 2, bytes: [0x2E, 0xE0])
        XCTAssertEqual(fpe2Val.asDouble ?? 0, 3000.0, accuracy: 0.01)

        // Intel signed 7.8 temperature (sp78): 62.5°C -> 62.5 * 256 = 16000 = 0x3E80
        let sp78Val = SMCValue(key: "TC0P", dataType: "sp78", dataSize: 2, bytes: [0x3E, 0x80])
        XCTAssertEqual(sp78Val.asDouble ?? 0, 62.5, accuracy: 0.01)

        // Fan description (fds )
        let fdsBytes: [UInt8] = [0, 0, 0, 0] + Array("Exhaust".utf8) + [0, 0]
        let fdsVal = SMCValue(key: "F0ID", dataType: "fds ", dataSize: UInt32(fdsBytes.count), bytes: fdsBytes)
        XCTAssertEqual(fdsVal.asFanDescription, "Exhaust")
    }

    func testTemperatureUnitConversion() {
        XCTAssertEqual(TemperatureUnit.fahrenheit.convert(0), 32.0, accuracy: 0.01)
        XCTAssertEqual(TemperatureUnit.fahrenheit.convert(100), 212.0, accuracy: 0.01)
        XCTAssertEqual(TemperatureUnit.fahrenheit.toCelsius(68), 20.0, accuracy: 0.01)
        XCTAssertEqual(TemperatureUnit.celsius.format(54.34), "54.3°C")
    }

    func testPresetWildcardAndSpecificResolution() {
        let preset = FanPreset(
            id: "test",
            name: "Mixed",
            fanModes: [
                "*": .auto,
                "0": .constantRPM(3200)
            ]
        )
        XCTAssertEqual(preset.mode(forFan: 0, minRPM: 1200, maxRPM: 5800), .constantRPM(3200))
        XCTAssertEqual(preset.mode(forFan: 1, minRPM: 1200, maxRPM: 6200), .auto)
    }

    func testHelperCommandCodableRoundTrip() throws {
        let cmds: [HelperCommand] = [
            .ping,
            .setAuto(fanIndex: 0),
            .setManual(fanIndex: 1, targetRPM: 4100),
            .resetAll,
            .status,
            .shutdown
        ]
        for cmd in cmds {
            let data = try JSONEncoder().encode(cmd)
            _ = try JSONDecoder().decode(HelperCommand.self, from: data)
        }
    }

    @MainActor
    func testHardwareReadAndCurveMath() {
        let engine = FanControllerEngine()
        // Verify we can compute curve targets cleanly for any synthetic fan snapshot
        let fan = FanSnapshot(
            id: 0,
            name: "Left side",
            currentRPM: 2000,
            minRPM: 1200,
            maxRPM: 6000,
            targetRPM: 2000,
            hardwareMode: .auto
        )
        // Missing sensor falls back safely to startTempC -> minRPM
        let fallback = engine.computeSensorTargetRPM(
            fan: fan,
            sensorID: "nonexistent.sensor",
            startTempC: 50,
            maxTempC: 90
        )
        XCTAssertEqual(fallback, 1200, accuracy: 0.1)
    }

    func testDefaultConcreteSpeedLevels() {
        let fans = [
            FanSnapshot(id: 0, name: "Left side", currentRPM: 2000, minRPM: 1200, maxRPM: 5779, targetRPM: 2000, hardwareMode: .auto),
            FanSnapshot(id: 1, name: "Right side", currentRPM: 2200, minRPM: 1200, maxRPM: 6241, targetRPM: 2200, hardwareMode: .auto)
        ]
        let levels = FanSpeedLevel.defaultLevels(for: fans)
        XCTAssertEqual(levels.count, 7)
        XCTAssertTrue(levels[0].isAuto)
        XCTAssertEqual(levels[1].resolvedRPM(for: fans[0]), 1500)
        XCTAssertEqual(levels[2].resolvedRPM(for: fans[0]), 2500)
        XCTAssertEqual(levels[3].resolvedRPM(for: fans[0]), 3500)
        XCTAssertEqual(levels[4].resolvedRPM(for: fans[0]), 4500)
        XCTAssertEqual(levels[5].resolvedRPM(for: fans[0]), 5000)
        XCTAssertEqual(levels[6].resolvedRPM(for: fans[0]), 5779)
        XCTAssertEqual(levels[6].resolvedRPM(for: fans[1]), 6241)
    }

    @MainActor
    func testSmartAutoBoostProgression() {
        // Below startTemp (85°C): no boost
        XCTAssertNil(FanControllerEngine.computeSmartBoostFloorRPM(
            fanMinRPM: 1200, fanMaxRPM: 6000, hotTempC: 80, startTempC: 85, emergencyTempC: 98
        ))
        // At startTemp (85°C): steps up to ~3600 RPM
        let atStart = FanControllerEngine.computeSmartBoostFloorRPM(
            fanMinRPM: 1200, fanMaxRPM: 6000, hotTempC: 85, startTempC: 85, emergencyTempC: 98
        )
        XCTAssertNotNil(atStart)
        XCTAssertGreaterThanOrEqual(atStart ?? 0, 3500)

        // Mid-high (92°C): steps higher than atStart
        let midHot = FanControllerEngine.computeSmartBoostFloorRPM(
            fanMinRPM: 1200, fanMaxRPM: 6000, hotTempC: 92, startTempC: 85, emergencyTempC: 98
        )
        XCTAssertGreaterThan(midHot ?? 0, atStart ?? 0)

        // At emergency (98°C): full maxRPM
        let atMax = FanControllerEngine.computeSmartBoostFloorRPM(
            fanMinRPM: 1200, fanMaxRPM: 6000, hotTempC: 98, startTempC: 85, emergencyTempC: 98
        )
        XCTAssertEqual(atMax ?? 0, 6000, accuracy: 0.1)
    }

    func testSemVerComparisonAndReleaseParsing() throws {
        XCTAssertTrue(GitHubRelease.isVersionNewer(remote: "v1.2.0", current: "1.1.0"))
        XCTAssertTrue(GitHubRelease.isVersionNewer(remote: "v2.0.0", current: "1.9.9"))
        XCTAssertTrue(GitHubRelease.isVersionNewer(remote: "1.1.1", current: "1.1.0"))
        XCTAssertFalse(GitHubRelease.isVersionNewer(remote: "v1.1.0", current: "1.1.0"))
        XCTAssertFalse(GitHubRelease.isVersionNewer(remote: "v1.0.9", current: "1.1.0"))

        let json = """
        {
          "tag_name": "v1.2.0",
          "name": "FanControl v1.2.0",
          "body": "Bug fixes and improvements",
          "html_url": "https://github.com/haphuocsang1801/fan-control/releases/tag/v1.2.0",
          "assets": [
            {
              "name": "FanControl-macOS.zip",
              "browser_download_url": "https://github.com/haphuocsang1801/fan-control/releases/download/v1.2.0/FanControl-macOS.zip",
              "size": 1234567
            }
          ]
        }
        """.data(using: .utf8)!
        let release = try JSONDecoder().decode(GitHubRelease.self, from: json)
        XCTAssertEqual(release.cleanVersion, "1.2.0")
        XCTAssertEqual(release.zipAsset?.name, "FanControl-macOS.zip")
    }
}
