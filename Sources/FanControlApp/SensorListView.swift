import SwiftUI
import FanControlCore

struct SensorListView: View {
    @ObservedObject var engine: FanControllerEngine
    @State private var searchText = ""
    @State private var selectedCategory: SensorCategory? = nil

    private var filteredSensors: [TemperatureSensor] {
        engine.sensors.filter { sensor in
            if let cat = selectedCategory, sensor.category != cat {
                return false
            }
            if !searchText.isEmpty {
                let q = searchText.lowercased()
                return sensor.name.lowercased().contains(q)
                    || sensor.rawKey.lowercased().contains(q)
                    || sensor.category.rawValue.lowercased().contains(q)
            }
            return true
        }
    }

    private var groupedCategories: [SensorCategory] {
        SensorCategory.allCases.filter { cat in
            filteredSensors.contains(where: { $0.category == cat })
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            // Search & filter bar
            VStack(spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(.secondary)
                    TextField("Filter sensors...", text: $searchText)
                        .textFieldStyle(.plain)
                    if !searchText.isEmpty {
                        Button {
                            searchText = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 7))
                .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Color.secondary.opacity(0.2), lineWidth: 1))

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        categoryChip(title: "All (\(engine.sensors.count))", category: nil)
                        ForEach(SensorCategory.allCases) { cat in
                            let count = engine.sensors.filter { $0.category == cat }.count
                            if count > 0 {
                                categoryChip(title: "\(cat.rawValue) (\(count))", category: cat)
                            }
                        }
                    }
                }
            }
            .padding(10)

            Divider()

            if filteredSensors.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "thermometer.slash")
                        .font(.title)
                        .foregroundStyle(.secondary)
                    Text("No matching temperature sensors")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List {
                    ForEach(groupedCategories) { category in
                        Section {
                            ForEach(filteredSensors.filter { $0.category == category }) { sensor in
                                SensorRowView(
                                    sensor: sensor,
                                    unit: engine.settings.temperatureUnit,
                                    history: engine.sensorHistory[sensor.id] ?? []
                                )
                            }
                        } header: {
                            Label(category.rawValue, systemImage: category.sfSymbol)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .listStyle(.inset)
            }
        }
    }

    private func categoryChip(title: String, category: SensorCategory?) -> some View {
        let isSelected = selectedCategory == category
        return Button {
            selectedCategory = category
        } label: {
            Text(title)
                .font(.caption.weight(isSelected ? .semibold : .regular))
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(isSelected ? Color.accentColor : Color.secondary.opacity(0.14), in: Capsule())
                .foregroundStyle(isSelected ? .white : .primary)
        }
        .buttonStyle(.plain)
    }
}

struct SensorRowView: View {
    let sensor: TemperatureSensor
    let unit: TemperatureUnit
    let history: [Double]

    private var thermalColor: Color {
        let t = sensor.temperatureC
        if t < 45 { return .cyan }
        if t < 65 { return .green }
        if t < 82 { return .orange }
        return .red
    }

    var body: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(thermalColor)
                .frame(width: 7, height: 7)

            VStack(alignment: .leading, spacing: 1) {
                Text(sensor.name)
                    .font(.callout)
                    .lineLimit(1)
                if sensor.source != .virtual {
                    Text("\(sensor.source.rawValue.uppercased()) • \(sensor.rawKey)")
                        .font(.caption2.monospaced())
                        .foregroundStyle(.tertiary)
                }
            }

            Spacer()

            if history.count > 2 {
                SparklineView(values: history, minValue: 25, maxValue: 95, color: thermalColor)
                    .frame(width: 44, height: 14)
            }

            Text(unit.format(sensor.temperatureC))
                .font(.system(.callout, design: .rounded).weight(.semibold).monospacedDigit())
                .foregroundStyle(thermalColor)
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(thermalColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 5))
                .frame(minWidth: 62, alignment: .trailing)
        }
        .padding(.vertical, 1)
    }
}
