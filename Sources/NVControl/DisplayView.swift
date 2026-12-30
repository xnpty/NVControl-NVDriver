import NVControlCore
import SwiftUI

struct DisplayView: View {
    @ObservedObject var viewModel: AppViewModel
    @Namespace private var modeLens
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hiDPIOnly = false
    private var l: L10n { viewModel.l10n }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            if !viewModel.displays.isEmpty {
                displaySelectorCard
                if viewModel.canAdjustBrightness {
                    brightnessCard
                }
                displayModesCard
            }
            if viewModel.canAdjustDisplay {
                colorLutCard
            } else if !viewModel.isPageLoading {
                Text(l.t("Màn hình này không trả về bảng màu.", "Color table unavailable for this display."))
                    .font(.callout).foregroundStyle(NVTheme.textSecondary)
            }
        }
    }

    private var displaySelectorCard: some View {
        ProCard(padding: 15) {
            HStack(spacing: 12) {
                Image(systemName: viewModel.activeDisplay?.isBuiltin == true ? "laptopcomputer" : "display.2")
                    .font(.system(size: 19))
                    .foregroundStyle(NVTheme.info)
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 7) {
                        Text(viewModel.activeDisplay?.name ?? l.t("Màn hình đang hoạt động", "Active Displays"))
                            .font(.system(size: 13, weight: .semibold))
                            .lineLimit(1)
                        if let cs = viewModel.activeDisplay?.colorSpaceName, !cs.isEmpty {
                            StatusPill(text: cs, tone: .neutral)
                        }
                        if viewModel.activeDisplay?.isBuiltin == true,
                           let bl = viewModel.gpuInfo.backlightBackend, !bl.isEmpty, bl.lowercased() != "none" {
                            StatusPill(text: "Backlight: \(bl)", tone: .info)
                                .help(viewModel.gpuInfo.backlightInfo ?? bl)
                        }
                    }
                    if let d = viewModel.activeDisplay {
                        let hz = d.refreshHz > 0 ? "\(d.refreshHz) Hz" : "—"
                        Text(verbatim: "\(d.currentWidth)×\(d.currentHeight) @ \(hz) · \(d.isHiDPI ? "HiDPI (\(d.pixelWidth)×\(d.pixelHeight))" : "Native")")
                            .font(.system(size: 11.5, design: .monospaced))
                            .foregroundStyle(NVTheme.textSecondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                }
                Spacer()
                if viewModel.displays.count > 1 {
                    Menu {
                        Picker(l.t("Chọn màn hình", "Select display"), selection: $viewModel.selectedDisplayID) {
                            ForEach(viewModel.displays) { disp in
                                Text(verbatim: "\(disp.name) (\(disp.currentWidth)×\(disp.currentHeight))").tag(disp.id)
                            }
                        }
                        .pickerStyle(.inline)
                    } label: {
                        GlassMenuLabel(title: l.t("Chọn màn hình", "Select display"))
                    }
                    .menuStyle(.button)
                    .buttonStyle(.plain)
                    .menuIndicator(.hidden)
                    .fixedSize()
                }
                StatusPill(text: l.t("Đang dùng", "Active"), tone: .positive)
            }
        }
    }

    private var brightnessCard: some View {
        let level = viewModel.displayBrightness ?? 1.0
        let pct = Int((level * 100.0).rounded())
        return ProGroupCard(
            title: l.t("Độ sáng màn hình phần cứng", "Hardware Display Brightness"),
            icon: "sun.max"
        ) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(l.t("Mức độ sáng hiện tại", "Brightness Level"))
                        .font(.system(size: 12, weight: .medium))
                    Spacer()
                    Text("\(pct)%")
                        .font(.system(size: 12, weight: .semibold, design: .monospaced))
                        .foregroundStyle(NVTheme.textPrimary)
                }
                GlassSlider(
                    title: l.t("Độ sáng", "Brightness"),
                    valueText: "\(pct)%",
                    value: Binding(
                        get: { viewModel.displayBrightness ?? 1.0 },
                        set: { viewModel.applyDisplayBrightness($0) }
                    ),
                    range: 0.01...1.00
                )
                if viewModel.activeDisplay?.isBuiltin == true, let blInfo = viewModel.gpuInfo.backlightInfo, !blInfo.isEmpty {
                    Text(blInfo)
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(NVTheme.textTertiary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            .padding(16)
        }
    }

    private var displayModesCard: some View {
        let allModes = viewModel.activeDisplay?.modes ?? []
        let hasMixed = allModes.count > 10 && allModes.contains(where: \.isHiDPI) && allModes.contains(where: { !$0.isHiDPI })
        let modes = (hasMixed && hiDPIOnly) ? allModes.filter(\.isHiDPI) : allModes
        return ProGroupCard(title: l.t("Độ phân giải và tần số quét", "Resolution & Refresh Rate"), icon: "aspectratio") {
            if allModes.isEmpty {
                Text(l.t("Không tìm thấy chế độ màn hình khả dụng.", "No desktop display modes reported."))
                    .font(.system(size: 12))
                    .foregroundStyle(NVTheme.textSecondary)
                    .padding(16)
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    if hasMixed {
                        HStack {
                            Text(l.t("Hiển thị \(modes.count) / \(allModes.count) chế độ", "Showing \(modes.count) of \(allModes.count) modes"))
                                .font(.system(size: 11.5))
                                .foregroundStyle(NVTheme.textSecondary)
                            Spacer()
                            GlassSegments(
                                label: l.t("Lọc chế độ", "Filter modes"),
                                options: [
                                    ("all", l.t("Tất cả", "All")),
                                    ("hidpi", "HiDPI")
                                ],
                                selection: Binding(
                                    get: { hiDPIOnly ? "hidpi" : "all" },
                                    set: { hiDPIOnly = ($0 == "hidpi") }
                                )
                            )
                        }
                    }
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                        ForEach(modes) { mode in
                            Button {
                                viewModel.applyDisplayMode(mode)
                            } label: {
                                HStack(spacing: 6) {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(mode.resolutionLabel)
                                            .font(.system(size: 12, weight: mode.isCurrent ? .semibold : .medium))
                                            .foregroundStyle(NVTheme.textPrimary)
                                            .lineLimit(1)
                                            .minimumScaleFactor(0.82)
                                        let hz = mode.refreshHz > 0 ? "\(mode.refreshHz) Hz" : "—"
                                        Text(verbatim: "\(hz) · \(mode.pixelWidth)×\(mode.pixelHeight)")
                                            .font(.system(size: 10.5, design: .monospaced))
                                            .foregroundStyle(NVTheme.textSecondary)
                                            .lineLimit(1)
                                            .minimumScaleFactor(0.82)
                                    }
                                    Spacer(minLength: 4)
                                    if mode.isCurrent {
                                        Image(systemName: "checkmark.circle.fill")
                                            .foregroundStyle(NVTheme.accent)
                                    }
                                }
                                .padding(10)
                                .background {
                                    if mode.isCurrent {
                                        NVSelectionGlass(corner: 12)
                                            .matchedGeometryEffect(id: "display", in: modeLens)
                                    } else {
                                        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        shape.fill(NVTheme.canvasBg.opacity(0.55))
                                            .overlay { shape.strokeBorder(NVTheme.hairline) }
                                    }
                                }
                            }
                            .buttonStyle(NVTileStyle(corner: 12))
                            .accessibilityAddTraits(mode.isCurrent ? .isSelected : [])
                        }
                    }
                    .animation(reduceMotion ? nil : .spring(duration: 0.32, bounce: 0.12), value: modes.first(where: \.isCurrent)?.id)
                }
                .padding(14)
            }
        }
    }

    private var colorLutCard: some View {
        ProGroupCard(title: l.t("Tinh chỉnh màu trực tiếp với ColorSync", "Live ColorSync Hardware LUT Tuning"), icon: "paintpalette") {
            VStack(spacing: 16) {
                // This strip is a color reference for LUT adjustments, so
                // its swatches must stay independent of the interface theme.
                HStack(spacing: 8) {
                    RoundedRectangle(cornerRadius: 7)
                        .fill(LinearGradient(colors: [.black, .white], startPoint: .leading, endPoint: .trailing))
                    RoundedRectangle(cornerRadius: 7)
                        .fill(LinearGradient(colors: [.red, .yellow, .green, .cyan, .blue, .purple],
                                             startPoint: .leading, endPoint: .trailing))
                }
                .frame(height: 12)
                .accessibilityHidden(true)
                lutSlider(
                    title: "Gamma",
                    valueText: String(format: "%.2f", viewModel.colorTone.gamma),
                    binding: Binding(
                        get: { viewModel.colorTone.gamma },
                        set: { viewModel.applyColorToneLive(\.gamma, value: $0) }
                    ),
                    range: 0.70...1.50
                )
                lutSlider(
                    title: l.t("Tương phản (Contrast)", "Contrast"),
                    valueText: String(format: "%.2f", viewModel.colorTone.contrast),
                    binding: Binding(
                        get: { viewModel.colorTone.contrast },
                        set: { viewModel.applyColorToneLive(\.contrast, value: $0) }
                    ),
                    range: 0.75...1.35
                )
                lutSlider(
                    title: l.t("Độ ấm màu (Warmth)", "Color Warmth"),
                    valueText: String(format: "%+.2f", viewModel.colorTone.warmth),
                    binding: Binding(
                        get: { viewModel.colorTone.warmth },
                        set: { viewModel.applyColorToneLive(\.warmth, value: $0) }
                    ),
                    range: -0.25...0.25
                )

                HStack {
                    Text(l.t("Tinh chỉnh theo bảng màu ban đầu của riêng màn hình đang chọn.",
                             "Adjustments are relative to the selected display’s original color table."))
                        .font(.system(size: 11))
                        .foregroundStyle(NVTheme.textSecondary)
                    Spacer()
                    Button {
                        viewModel.resetColorToneLive()
                    } label: {
                        Text(l.t("Khôi phục màu gốc", "Restore colors"))
                    }
                    .buttonStyle(NVActionStyle(compact: true))
                    .disabled(viewModel.colorTone.isNeutral)
                }
            }
            .padding(16)
        }
    }

    private func lutSlider(title: String, valueText: String, binding: Binding<Double>, range: ClosedRange<Double>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                    .font(.system(size: 12, weight: .medium))
                Spacer()
                Text(valueText)
                    .font(.system(size: 12, weight: .semibold, design: .monospaced))
                    .foregroundStyle(NVTheme.textPrimary)
            }
            GlassSlider(title: title, valueText: valueText, value: binding, range: range)
        }
    }
}
