import NVControlCore
import SwiftUI

/// Both the global settings and per-app editor use the driver's actual
/// domain, including non-binary levels and pre-existing custom values.
struct SettingControl: View {
    let setting: SettingDescriptor
    let language: AppLanguage
    let inherited: String
    @Binding var value: String?

    private var l: L10n { L10n(language: language) }
    private var options: [(id: String, label: String)] {
        var items = [(id: "", label: inherited)]
        switch setting.kind {
        case .toggle(let on, let off):
            if setting.storage == .bootArgFlag {
                items.append((on, l.t("Thêm cờ", "Set flag")))
            } else {
                items.append((on, l.t("Bật", "On")))
                items.append((off, l.t("Tắt", "Off")))
            }
        case .choice(let choices):
            for choice in choices {
                var label = choice.label
                if language == .vi {
                    label = label.replacingOccurrences(of: "Off", with: "Tắt")
                        .replacingOccurrences(of: "On", with: "Bật")
                        .replacingOccurrences(of: "Tight", with: "Chặt")
                        .replacingOccurrences(of: "Medium", with: "Vừa")
                        .replacingOccurrences(of: "Relaxed", with: "Rộng")
                }
                items.append((choice.value, label))
            }
        case let .integer(min, max, step, unit):
            for n in stride(from: min, through: max, by: step) { items.append(("\(n)", "\(n) \(unit)")) }
        }
        if let value, !items.contains(where: { $0.id == value }) {
            items.append((value, "\(value) · " + l.t("Hiện có", "Existing")))
        }
        return items
    }

    var body: some View {
        let selection = Binding(get: { value ?? "" }, set: { value = $0.isEmpty ? nil : $0 })
        let title = l.t(setting.titleVI, setting.titleEN)
        let items = options
        let chosen = items.first { $0.id == selection.wrappedValue }?.label ?? inherited
        Group {
            if items.count <= 3 && items.allSatisfy({ $0.label.count <= 15 }) {
                GlassSegments(label: title, options: items, selection: selection)
            } else {
                Menu {
                    Picker(title, selection: selection) {
                        ForEach(items, id: \.id) { option in
                            Text(verbatim: option.label).tag(option.id)
                        }
                    }
                    .pickerStyle(.inline)
                } label: {
                    GlassMenuLabel(title: chosen, width: 164)
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .fixedSize()
                .accessibilityLabel(title)
                .accessibilityValue(chosen)
            }
        }
        .help(setting.key)
    }
}
