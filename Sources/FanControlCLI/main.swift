import Foundation
import FanControlCore

func printUsage() {
    print("""
    fanctl — macOS Fan Control CLI (Apple Silicon & Intel)

    Usage:
      fanctl status                 Show all fans, RPMs, and summary temperatures
      fanctl sensors [--all]        List temperature sensors (--all includes raw SMC/HID keys)
      fanctl set <fan> <rpm>        Set fan <fan> (0-based or 'all') to constant <rpm> (requires root or running helper)
      fanctl auto [fan]             Restore fan <fan> (or all fans) to macOS System Automatic mode
      fanctl max                    Set all fans to maximum RPM
      fanctl watch [seconds]        Live monitor fans and summary temperatures
    """)
}

do {
    let smc = try SMCClient()
    let monitor = SensorMonitor(smc: smc)
    let helper = HelperClient(smc: smc)
    let args = Array(CommandLine.arguments.dropFirst())

    guard let cmd = args.first else {
        printUsage()
        exit(0)
    }

    switch cmd {
    case "status":
        let fans = smc.readFans()
        let sensors = monitor.readSensors(includeRawSensors: false)
        print("Privilege Mode: \(helper.currentPrivilegeMode().label)")
        print("\nFANS (\(fans.count)):")
        for fan in fans {
            let modeStr = fan.hardwareMode.isManual ? "Manual" : "Auto"
            print(String(
                format: "  [%d] %-14s  Current: %4.0f RPM  (Min: %4.0f / Max: %4.0f / Target: %4.0f)  [%s]",
                fan.id, (fan.name as NSString).utf8String!, fan.currentRPM, fan.minRPM, fan.maxRPM, fan.targetRPM, (modeStr as NSString).utf8String!
            ))
        }
        let summary = sensors.filter { $0.category == .summary }
        if !summary.isEmpty {
            print("\nTEMPERATURES (Summary):")
            for s in summary {
                print(String(format: "  %-22s  %5.1f °C", (s.name as NSString).utf8String!, s.temperatureC))
            }
        }

    case "sensors":
        let includeAll = args.contains("--all")
        let sensors = monitor.readSensors(includeRawSensors: includeAll)
        for category in SensorCategory.allCases {
            let group = sensors.filter { $0.category == category }
            guard !group.isEmpty else { continue }
            print("\n[\(category.rawValue)] (\(group.count)):")
            for s in group {
                print(String(
                    format: "  %-30s  %5.1f °C   (%s / %s)",
                    (s.name as NSString).utf8String!, s.temperatureC, (s.source.rawValue as NSString).utf8String!, (s.rawKey as NSString).utf8String!
                ))
            }
        }

    case "set":
        guard args.count >= 3, let rpm = Double(args[2]) else {
            fputs("Usage: fanctl set <fan_index|all> <rpm>\n", stderr)
            exit(1)
        }
        let fans = smc.readFans()
        if args[1] == "all" {
            for fan in fans {
                try helper.setFanManual(index: fan.id, targetRPM: rpm)
                print("Fan \(fan.id) (\(fan.name)) target set to \(Int(min(max(rpm, fan.minRPM), fan.maxRPM))) RPM")
            }
        } else if let idx = Int(args[1]) {
            try helper.setFanManual(index: idx, targetRPM: rpm)
            print("Fan \(idx) target set to \(Int(rpm)) RPM")
        } else {
            fputs("Invalid fan index: \(args[1])\n", stderr)
            exit(1)
        }

    case "auto":
        if args.count >= 2, let idx = Int(args[1]) {
            try helper.setFanAuto(index: idx)
            print("Fan \(idx) reset to Automatic mode.")
        } else {
            helper.resetAllFans()
            print("All fans reset to Automatic mode.")
        }

    case "max":
        let fans = smc.readFans()
        for fan in fans {
            try helper.setFanManual(index: fan.id, targetRPM: fan.maxRPM)
            print("Fan \(fan.id) (\(fan.name)) set to max (\(Int(fan.maxRPM)) RPM)")
        }

    case "watch":
        let interval = args.count >= 2 ? (Double(args[1]) ?? 2.0) : 2.0
        while true {
            let fans = smc.readFans()
            let summary = monitor.readSensors(includeRawSensors: false).filter { $0.category == .summary }
            let fanStr = fans.map { "F\($0.id):\(Int($0.currentRPM))rpm" }.joined(separator: "  ")
            let tempStr = summary.map { "\($0.rawKey):\(String(format: "%.1f", $0.temperatureC))°C" }.joined(separator: "  ")
            print("[\(ISO8601DateFormatter().string(from: Date()))]  \(fanStr)  |  \(tempStr)")
            fflush(stdout)
            Thread.sleep(forTimeInterval: max(0.5, interval))
        }

    default:
        printUsage()
        exit(1)
    }
} catch {
    fputs("Error: \(error.localizedDescription)\n", stderr)
    exit(1)
}
