import SwiftUI
import FanControlCore

struct FanConfigSheet: View {
    @ObservedObject var engine: FanControllerEngine
    let fan: FanSnapshot
    @Environment(\.dismiss) private var dismiss

    enum ModeTab: String, CaseIterable {
        case auto = "Auto"
        case constant = "Constant RPM"
        case sensor = "Sensor-Based"
    }

    @State private var selectedTab: ModeTab
    @State private var constantRPM: Double
    @State private var selectedSensorID: String
    @State private var startTempC: Double
    @State private var maxTempC: Double

    init(engine: FanControllerEngine, fan: FanSnapshot) {
        self.engine = engine
        self.fan = fan
        let currentMode = engine.fanModes[fan.id] ?? .auto
        switch currentMode {
        case .auto:
            _selectedTab = State(initialValue: .auto)
            _constantRPM = State(initialValue: max(fan.minRPM, min(fan.maxRPM, (fan.minRPM + fan.maxRPM) / 2)))
            _selectedSensorID = State(initialValue: engine.sensors.first?.id ?? "virtual.cpu.peak")
            _startTempC = State(initialValue: 55)
            _maxTempC = State(initialValue: 85)
        case .constantRPM(let rpm):
            _selectedTab = State(initialValue: .constant)
            _constantRPM = State(initialValue: min(max(rpm, fan.minRPM), fan.maxRPM))
            _selectedSensorID = State(initialValue: engine.sensors.first?.id ?? "virtual.cpu.peak")
            _startTempC = State(initialValue: 55)
            _maxTempC = State(initialValue: 85)
        case .sensorBased(let sensorID, let start, let maxT):
            _selectedTab = State(initialValue: .sensor)
            _constantRPM = State(initialValue: max(fan.minRPM, min(fan.maxRPM, (fan.minRPM + fan.maxRPM) / 2)))
            _selectedSensorID = State(initialValue: sensorID)
            _startTempC = State(initialValue: start)
            _maxTempC = State(initialValue: maxT)
        }
    }

    private var unit: TemperatureUnit { engine.settings.temperatureUnit }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Image(systemName: "fanblades.fill")
                    .font(.title2)
                    .foregroundStyle(.blue)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Control for \(fan.name)")
                        .font(.title3.weight(.semibold))
                    Text("Range: \(Int(fan.minRPM)) – \(Int(fan.maxRPM)) RPM  •  Current: \(Int(fan.currentRPM)) RPM")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }

            Picker("Mode", selection: $selectedTab) {
                ForEach(ModeTab.allCases, id: \.self) { tab in
                    Text(tab.rawValue).tag(tab)
                }
            }
            .pickerStyle(.segmented)

            GroupBox {
                switch selectedTab {
                case .auto:
                    autoPane
                case .constant:
                    constantPane
                case .sensor:
                    sensorPane
                }
            }
            .frame(minHeight: 245)

            HStack {
                if !engine.privilegeMode.isWritable && selectedTab != .auto {
                    Label("Will request admin authorization once", systemImage: "lock.shield")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
                Spacer()
                Button("Cancel") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)

                Button("Apply") {
                    applySelection()
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 480)
    }

    private var autoPane: some View {
        VStack(spacing: 12) {
            Image(systemName: "checkmark.shield.fill")
                .font(.system(size: 38))
                .foregroundStyle(.green)
            Text("System Automatic Control")
                .font(.headline)
            Text("macOS manages this fan dynamically using built-in thermal firmware.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 20)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding()
    }

    private var constantPane: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Target Speed")
                    .font(.headline)
                Spacer()
                Text("\(Int(constantRPM.rounded())) RPM")
                    .font(.system(size: 20, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(.blue)
            }

            Slider(
                value: $constantRPM,
                in: fan.minRPM...max(fan.minRPM + 1, fan.maxRPM),
                step: 50
            )

            HStack {
                Text("\(Int(fan.minRPM)) RPM")
                Spacer()
                Text("\(Int(fan.maxRPM)) RPM")
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)

            HStack(spacing: 8) {
                Text("Quick presets:")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                quickRPMButton("Min", rpm: fan.minRPM)
                quickRPMButton("40%", rpm: fan.minRPM + (fan.maxRPM - fan.minRPM) * 0.4)
                quickRPMButton("70%", rpm: fan.minRPM + (fan.maxRPM - fan.minRPM) * 0.7)
                quickRPMButton("Max", rpm: fan.maxRPM)
            }

            Text("For hardware safety, speed is clamped between the fan's factory minimum and maximum RPM.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(12)
    }

    private func quickRPMButton(_ title: String, rpm: Double) -> some View {
        Button(title) {
            constantRPM = (rpm / 50.0).rounded() * 50.0
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
    }

    private var sensorPane: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Sensor:")
                    .frame(width: 70, alignment: .leading)
                Picker("Sensor", selection: $selectedSensorID) {
                    ForEach(engine.sensors) { sensor in
                        Text("\(sensor.name) (\(unit.format(sensor.temperatureC)))")
                            .tag(sensor.id)
                    }
                }
                .labelsHidden()
            }

            HStack {
                Text("Start at:")
                    .frame(width: 70, alignment: .leading)
                Slider(value: $startTempC, in: 30...85, step: 1)
                    .onChange(of: startTempC) { newVal in
                        if maxTempC <= newVal + 5 {
                            maxTempC = min(100, newVal + 5)
                        }
                    }
                Text(unit.format(startTempC, decimals: 0))
                    .font(.body.monospacedDigit())
                    .frame(width: 48, alignment: .trailing)
            }

            HStack {
                Text("Max at:")
                    .frame(width: 70, alignment: .leading)
                Slider(value: $maxTempC, in: 45...100, step: 1)
                    .onChange(of: maxTempC) { newVal in
                        if startTempC >= newVal - 5 {
                            startTempC = max(30, newVal - 5)
                        }
                    }
                Text(unit.format(maxTempC, decimals: 0))
                    .font(.body.monospacedDigit())
                    .frame(width: 48, alignment: .trailing)
            }

            FanCurvePreview(
                minRPM: fan.minRPM,
                maxRPM: fan.maxRPM,
                startTempC: startTempC,
                maxTempC: maxTempC,
                currentTempC: engine.sensorTemperature(id: selectedSensorID),
                unit: unit
            )
            .frame(height: 115)
        }
        .padding(10)
    }

    private func applySelection() {
        switch selectedTab {
        case .auto:
            engine.setMode(.auto, forFan: fan.id)
        case .constant:
            engine.setMode(.constantRPM(constantRPM), forFan: fan.id)
        case .sensor:
            engine.setMode(
                .sensorBased(sensorID: selectedSensorID, startTempC: startTempC, maxTempC: maxTempC),
                forFan: fan.id
            )
        }
    }
}

struct FanCurvePreview: View {
    let minRPM: Double
    let maxRPM: Double
    let startTempC: Double
    let maxTempC: Double
    let currentTempC: Double?
    let unit: TemperatureUnit

    var body: some View {
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 8)
                .fill(Color(nsColor: .textBackgroundColor).opacity(0.6))

            Canvas { ctx, size in
                let padL: CGFloat = 38
                let padR: CGFloat = 12
                let padT: CGFloat = 12
                let padB: CGFloat = 20
                let w = size.width - padL - padR
                let h = size.height - padT - padB
                guard w > 10 && h > 10 else { return }

                let tempMin: Double = 25
                let tempMax: Double = 105

                func xPos(_ t: Double) -> CGFloat {
                    let norm = min(max((t - tempMin) / (tempMax - tempMin), 0), 1)
                    return padL + w * CGFloat(norm)
                }
                func yPos(_ rpm: Double) -> CGFloat {
                    let norm = maxRPM > minRPM ? min(max((rpm - minRPM) / (maxRPM - minRPM), 0), 1) : 0
                    return padT + h * (1 - CGFloat(norm))
                }

                // Grid lines
                for step in [0.0, 0.5, 1.0] {
                    let y = padT + h * CGFloat(step)
                    var grid = Path()
                    grid.move(to: CGPoint(x: padL, y: y))
                    grid.addLine(to: CGPoint(x: padL + w, y: y))
                    ctx.stroke(grid, with: .color(.secondary.opacity(0.2)), style: StrokeStyle(lineWidth: 0.75, dash: [3, 3]))
                }

                // Curve path
                let p0 = CGPoint(x: xPos(tempMin), y: yPos(minRPM))
                let p1 = CGPoint(x: xPos(startTempC), y: yPos(minRPM))
                let p2 = CGPoint(x: xPos(maxTempC), y: yPos(maxRPM))
                let p3 = CGPoint(x: xPos(tempMax), y: yPos(maxRPM))

                var fillPath = Path()
                fillPath.move(to: CGPoint(x: padL, y: padT + h))
                fillPath.addLine(to: p0)
                fillPath.addLine(to: p1)
                fillPath.addLine(to: p2)
                fillPath.addLine(to: p3)
                fillPath.addLine(to: CGPoint(x: padL + w, y: padT + h))
                fillPath.closeSubpath()
                ctx.fill(
                    fillPath,
                    with: .linearGradient(
                        Gradient(colors: [Color.orange.opacity(0.28), Color.blue.opacity(0.05)]),
                        startPoint: CGPoint(x: padL, y: padT),
                        endPoint: CGPoint(x: padL, y: padT + h)
                    )
                )

                var curve = Path()
                curve.move(to: p0)
                curve.addLine(to: p1)
                curve.addLine(to: p2)
                curve.addLine(to: p3)
                ctx.stroke(curve, with: .color(.orange), lineWidth: 2.2)

                // Control points
                for pt in [p1, p2] {
                    ctx.fill(Path(ellipseIn: CGRect(x: pt.x - 3.5, y: pt.y - 3.5, width: 7, height: 7)), with: .color(.orange))
                }

                // Live current temp dot
                if let temp = currentTempC {
                    let ratio = max(0, min(1, (temp - startTempC) / max(1, maxTempC - startTempC)))
                    let targetRPM = minRPM + ratio * (maxRPM - minRPM)
                    let curPt = CGPoint(x: xPos(temp), y: yPos(targetRPM))

                    var vLine = Path()
                    vLine.move(to: CGPoint(x: curPt.x, y: padT))
                    vLine.addLine(to: CGPoint(x: curPt.x, y: padT + h))
                    ctx.stroke(vLine, with: .color(.blue.opacity(0.45)), style: StrokeStyle(lineWidth: 1, dash: [2, 2]))

                    ctx.fill(Path(ellipseIn: CGRect(x: curPt.x - 5, y: curPt.y - 5, width: 10, height: 10)), with: .color(.blue))
                }

                // Axis labels
                ctx.draw(Text("\(Int(maxRPM))").font(.system(size: 9)).foregroundColor(.secondary), at: CGPoint(x: 18, y: padT + 4))
                ctx.draw(Text("\(Int(minRPM))").font(.system(size: 9)).foregroundColor(.secondary), at: CGPoint(x: 18, y: padT + h - 2))
                ctx.draw(Text(unit.format(startTempC, decimals: 0)).font(.system(size: 9)).foregroundColor(.orange), at: CGPoint(x: p1.x, y: size.height - 8))
                ctx.draw(Text(unit.format(maxTempC, decimals: 0)).font(.system(size: 9)).foregroundColor(.red), at: CGPoint(x: p2.x, y: size.height - 8))
            }
        }
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .strokeBorder(Color.secondary.opacity(0.2), lineWidth: 1)
        )
    }
}
