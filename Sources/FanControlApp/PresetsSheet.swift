import SwiftUI
import FanControlCore

struct PresetsSheet: View {
    @ObservedObject var engine: FanControllerEngine
    @Environment(\.dismiss) private var dismiss
    @State private var newPresetName = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Image(systemName: "slider.horizontal.3")
                    .font(.title2)
                    .foregroundStyle(.blue)
                Text("Fan Presets")
                    .font(.title3.weight(.semibold))
                Spacer()
            }

            // Save current configuration as preset
            HStack(spacing: 8) {
                TextField("New preset name (e.g. Gaming, Quiet Night)...", text: $newPresetName)
                    .textFieldStyle(.roundedBorder)
                Button("Save Current") {
                    engine.saveCurrentAsPreset(name: newPresetName)
                    newPresetName = ""
                }
                .buttonStyle(.borderedProminent)
                .disabled(newPresetName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }

            List {
                ForEach(engine.presets) { preset in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(preset.name)
                                    .font(.headline)
                                if preset.isBuiltIn {
                                    Text("Built-in")
                                        .font(.caption2)
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 1)
                                        .background(Color.secondary.opacity(0.15), in: Capsule())
                                        .foregroundStyle(.secondary)
                                }
                                if engine.activePresetID == preset.id {
                                    Text("Active")
                                        .font(.caption2.weight(.semibold))
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 1)
                                        .background(Color.green.opacity(0.18), in: Capsule())
                                        .foregroundStyle(.green)
                                }
                            }
                            Text(summaryText(for: preset))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }

                        Spacer()

                        Button("Apply") {
                            engine.applyPreset(preset)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)

                        if !preset.isBuiltIn {
                            Button(role: .destructive) {
                                engine.deletePreset(id: preset.id)
                            } label: {
                                Image(systemName: "trash")
                            }
                            .buttonStyle(.borderless)
                        }
                    }
                    .padding(.vertical, 3)
                }
            }
            .listStyle(.bordered)
            .frame(minHeight: 220)

            HStack {
                Spacer()
                Button("Done") {
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 480)
    }

    private func summaryText(for preset: FanPreset) -> String {
        if let wildcard = preset.fanModes["*"] {
            return "All fans: \(wildcard.shortLabel)"
        }
        return preset.fanModes
            .sorted { $0.key < $1.key }
            .map { "Fan \($0.key): \($0.value.shortLabel)" }
            .joined(separator: " • ")
    }
}
