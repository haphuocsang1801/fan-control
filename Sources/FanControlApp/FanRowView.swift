import SwiftUI
import FanControlCore

struct FanRowView: View {
    let fan: FanSnapshot
    let controlMode: FanControlMode
    let speedLevels: [FanSpeedLevel]
    let activeLevelID: String?
    let boostedTargetRPM: Double?
    let sensorName: String?
    let unit: TemperatureUnit
    let onSelectLevel: (FanSpeedLevel) -> Void
    let onSetConstantRPM: (Double) -> Void
    let onOpenCurve: () -> Void

    @State private var sliderRPM: Double = 0
    @State private var isDragging: Bool = false
    @State private var rotationAngle: Double = 0

    private var accentColor: Color {
        let norm = fan.normalizedSpeed
        if norm < 0.35 { return .cyan }
        if norm < 0.65 { return .blue }
        if norm < 0.85 { return .orange }
        return .red
    }

    private var displayedSliderValue: Double {
        if isDragging { return sliderRPM }
        switch controlMode {
        case .constantRPM(let rpm): return min(max(rpm, fan.minRPM), fan.maxRPM)
        case .auto, .sensorBased: return min(max(fan.currentRPM, fan.minRPM), fan.maxRPM)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            // Header: icon + name + live RPM
            HStack(spacing: 10) {
                ZStack {
                    Circle()
                        .fill(accentColor.opacity(0.14))
                        .frame(width: 34, height: 34)
                    Image(systemName: "fanblades.fill")
                        .font(.system(size: 16))
                        .foregroundStyle(accentColor)
                        .rotationEffect(.degrees(rotationAngle))
                }

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(fan.name)
                            .font(.subheadline.weight(.semibold))
                        modeBadge
                        if let boosted = boostedTargetRPM {
                            Text("↑ \(Int(boosted))")
                                .font(.caption2.weight(.bold).monospacedDigit())
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1.5)
                                .background(Color.orange.opacity(0.2), in: Capsule())
                                .foregroundStyle(.orange)
                        }
                    }
                    Text("\(Int(fan.minRPM)) – \(Int(fan.maxRPM)) RPM  •  \(fan.percentage)%")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }

                Spacer()

                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    Text("\(Int((isDragging ? sliderRPM : fan.currentRPM).rounded()))")
                        .font(.system(size: 22, weight: .semibold, design: .rounded).monospacedDigit())
                        .foregroundStyle(isDragging ? accentColor : .primary)
                    Text("RPM")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }

            // Direct inline RPM slider
            HStack(spacing: 8) {
                Slider(
                    value: Binding(
                        get: { displayedSliderValue },
                        set: { newVal in
                            sliderRPM = (newVal / 50.0).rounded() * 50.0
                        }
                    ),
                    in: fan.minRPM...max(fan.minRPM + 1, fan.maxRPM),
                    onEditingChanged: { editing in
                        if editing {
                            sliderRPM = displayedSliderValue
                            isDragging = true
                        } else {
                            isDragging = false
                            onSetConstantRPM(sliderRPM)
                        }
                    }
                )
                .tint(accentColor)

                Button {
                    onOpenCurve()
                } label: {
                    Image(systemName: "chart.xyaxis.line")
                        .font(.caption)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Cấu hình đường cong theo cảm biến nhiệt độ")
            }

            // Per-fan quick concrete RPM pills
            HStack(spacing: 5) {
                ForEach(speedLevels) { level in
                    let isSelected = activeLevelID == level.id
                    Button {
                        onSelectLevel(level)
                    } label: {
                        Text(shortButtonLabel(for: level))
                            .font(.system(size: 10.5, weight: isSelected ? .semibold : .medium, design: .rounded).monospacedDigit())
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 4)
                            .background(
                                isSelected ? accentColor : Color.secondary.opacity(0.12),
                                in: RoundedRectangle(cornerRadius: 6)
                            )
                            .foregroundStyle(isSelected ? .white : .primary)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(12)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(
                    controlMode != .auto ? accentColor.opacity(0.35) : Color.secondary.opacity(0.15),
                    lineWidth: 1
                )
        )
        .onAppear {
            sliderRPM = min(max(fan.currentRPM, fan.minRPM), fan.maxRPM)
            withAnimation(.linear(duration: 1.4).repeatForever(autoreverses: false)) {
                rotationAngle = 360
            }
        }
    }

    private func shortButtonLabel(for level: FanSpeedLevel) -> String {
        if level.isAuto { return "Auto" }
        if level.isMax { return "Max" }
        if let rpm = level.resolvedRPM(for: fan) {
            return "\(Int(rpm))"
        }
        return level.title
    }

    @ViewBuilder
    private var modeBadge: some View {
        switch controlMode {
        case .auto:
            Text("Auto")
                .font(.caption2.weight(.medium))
                .padding(.horizontal, 6)
                .padding(.vertical, 1.5)
                .background(Color.secondary.opacity(0.15), in: Capsule())
                .foregroundStyle(.secondary)
        case .constantRPM(let rpm):
            Text("\(Int(rpm)) RPM")
                .font(.caption2.weight(.semibold).monospacedDigit())
                .padding(.horizontal, 6)
                .padding(.vertical, 1.5)
                .background(Color.blue.opacity(0.16), in: Capsule())
                .foregroundStyle(.blue)
        case .sensorBased(_, let start, let maxT):
            Text("Curve \(Int(start))–\(Int(maxT))°")
                .font(.caption2.weight(.semibold))
                .padding(.horizontal, 6)
                .padding(.vertical, 1.5)
                .background(Color.orange.opacity(0.16), in: Capsule())
                .foregroundStyle(.orange)
        }
    }
}

struct SparklineView: View {
    let values: [Double]
    let minValue: Double
    let maxValue: Double
    let color: Color

    var body: some View {
        Canvas { ctx, size in
            guard values.count >= 2 else { return }
            let lo = min(minValue, values.min() ?? minValue)
            let hi = max(maxValue, (values.max() ?? maxValue) + 0.1)
            let span = max(1, hi - lo)

            var path = Path()
            for (idx, val) in values.enumerated() {
                let x = size.width * CGFloat(idx) / CGFloat(values.count - 1)
                let y = size.height * (1.0 - CGFloat((val - lo) / span))
                if idx == 0 {
                    path.move(to: CGPoint(x: x, y: y))
                } else {
                    path.addLine(to: CGPoint(x: x, y: y))
                }
            }
            ctx.stroke(path, with: .color(color.opacity(0.8)), lineWidth: 1.5)
        }
    }
}
