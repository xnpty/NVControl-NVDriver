import AppKit
import NVControlCore
import Combine
import SwiftUI

@MainActor
final class MenuBarPopoverState: ObservableObject {
    @Published var gpu = NVDriverGpuInfo()
    @Published var tel = NVDriverTelemetry()
    @Published var language: AppLanguage = .vi
}

struct MenuBarPopoverView: View {
    static let width: CGFloat = 316
    @ObservedObject var state: MenuBarPopoverState
    let onPerformance: () -> Void
    let onOpenMain: () -> Void
    let onQuit: () -> Void
    var onResize: (CGFloat) -> Void = { _ in }

    @Environment(\.accessibilityReduceTransparency) private var solid
    @State private var expanded = false

    private var vi: Bool { state.language == .vi }
    private func t(_ vn: String, _ en: String) -> String { vi ? vn : en }

    var body: some View {
        ViewThatFits(in: .vertical) {
            menu
            ScrollView { menu }
        }
        .frame(width: Self.width)
        .background {
            let shape = RoundedRectangle(cornerRadius: 21, style: .continuous)
            if !solid { shape.fill(.regularMaterial) }
            shape.fill(NVTheme.sidebarBg.opacity(solid ? 1 : 0.75))
                .overlay { shape.strokeBorder(NVTheme.panelEdge, lineWidth: 1) }
        }
        .foregroundStyle(NVTheme.textPrimary)
        .preferredColorScheme(.dark)
        .disableFocusRingIfAvailable()
    }

    private var menu: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            readings
            details
            Divider().padding(.horizontal, 10)
            VStack(spacing: 1) {
                MenuCommand(title: t("Cài đặt NVDriver…", "NVDriver Settings…"), icon: "slider.horizontal.3", action: onPerformance)
                MenuCommand(title: t("Mở NVControl", "Open NVControl"), icon: "macwindow", action: onOpenMain)
                MenuCommand(title: t("Thoát NVControl", "Quit NVControl"), icon: "power", action: onQuit)
                    .keyboardShortcut("q")
            }
            .padding(.top, 5)
        }
        .padding(6)
        .frame(width: Self.width)
        .fixedSize(horizontal: false, vertical: true)
        .onGeometryChange(for: CGFloat.self) { ceil($0.size.height) } action: { onResize($0) }
    }

    private var header: some View {
        HStack(spacing: 8) {
            NVEmblem(size: 38)
            VStack(alignment: .leading, spacing: 2) {
                Text("NVControl").font(.system(size: 14, weight: .semibold))
                Text(state.gpu.driverDetected ? state.gpu.shortName : t("Không tìm thấy NVDriver", "NVDriver not detected"))
                    .foregroundStyle(NVTheme.textSecondary)
                    .font(.system(size: 11.5))
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                    .help(state.gpu.chipName)
            }
            Spacer(minLength: 4)
            HStack(spacing: 5) {
                Circle()
                    .fill(state.gpu.driverDetected ? NVTheme.accent : NVTheme.warning)
                    .frame(width: 6, height: 6)
                    .accessibilityLabel(state.gpu.driverDetected ? t("NVDriver đang chạy", "NVDriver active") : t("Ngoại tuyến", "Offline"))
                if let label = state.tel.pstateLabel {
                    Text(label).font(.caption.monospacedDigit()).foregroundStyle(NVTheme.textSecondary)
                }
            }
        }
        .padding(.leading, 6)
        .padding(.trailing, 11)
        .padding(.top, 5)
        .padding(.bottom, 12)
    }

    private var readings: some View {
        let tel = state.tel
        let temp = tel.temperatureC ?? 0
        let tempColor = temp >= 86 ? NVTheme.danger : temp >= 76 ? NVTheme.warning : NVTheme.textPrimary
        return VStack(spacing: 14) {
            HStack(spacing: 0) {
                metric(t("Nhiệt độ", "Temperature"), tel.temperatureC.map { String(format: "%.0f °C", $0) } ?? "—", color: tempColor)
                Divider().frame(height: 30)
                metric(t("Tải GPU", "GPU Load"), tel.gpuUtilPct.map { "\($0)%" } ?? "—")
                Divider().frame(height: 30)
                metric(t("Công suất", "Power"), tel.totalPowerW.map { String(format: "%.1f W", $0) } ?? "—")
            }
            CapacityMeterBar(
                title: "VRAM",
                valueLabel: tel.vramTotalMB > 0 ? String(format: "%.1f / %.1f GiB", tel.vramUsedMB / 1024, tel.vramTotalMB / 1024) : "—",
                fraction: tel.vramFraction,
                tint: NVTheme.accent,
                warnsAtCapacity: true
            )
            .padding(.horizontal, 12)
        }
        .padding(.vertical, 13)
        .background(Color.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 15))
        .padding(.horizontal, 3)
    }

    private func metric(_ label: String, _ value: String, color: Color = NVTheme.textPrimary) -> some View {
        VStack(spacing: 3) {
            Text(value)
                .font(.system(size: 20, weight: .semibold, design: .rounded).monospacedDigit())
                .foregroundStyle(color)
                .minimumScaleFactor(0.73)
            Text(label)
                .font(.system(size: 11))
                .foregroundStyle(NVTheme.textSecondary)
        }
        .lineLimit(1)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    private var details: some View {
        let tel = state.tel
        let gpu = state.gpu
        return VStack(alignment: .leading, spacing: 0) {
            Button {
                expanded.toggle()
            } label: {
                HStack(spacing: 5) {
                    Text(t("Chi tiết GPU", "GPU Details"))
                    Spacer()
                    if !expanded, let clock = tel.coreClockMHz {
                        Text(verbatim: "\(clock) MHz").monospacedDigit().foregroundStyle(NVTheme.textSecondary)
                    }
                    Image(systemName: expanded ? "chevron.up" : "chevron.down")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(NVTheme.textSecondary)
                }
                .font(.system(size: 12.5))
                .padding(.horizontal, 10)
                .frame(height: 32)
                .contentShape(Rectangle())
            }
            .buttonStyle(MenuCommandStyle())
            .disableFocusRingIfAvailable()
            .accessibilityValue(expanded ? t("Đã mở", "Expanded") : t("Thu gọn", "Collapsed"))
            if expanded {
                VStack(spacing: 7) {
                    let archText = gpu.driverDetected
                        ? (gpu.smVersion > 0 ? "\(gpu.architecture.rawValue) · \(gpu.smString)" : gpu.architecture.rawValue)
                        : "—"
                    detail(t("Kiến trúc", "Architecture"), archText)
                    if let vbios = gpu.vbiosRevision { detail("VBIOS", vbios) }
                    detail(t("Xung GPU", "Core clock"), tel.coreClockMHz.map { "\($0) MHz" } ?? "—")
                    detail(t("Xung bộ nhớ", "Memory clock"), tel.memoryClockMHz.map { "\($0) MHz" } ?? "—")
                    if let limit = tel.powerLimitW {
                        detail(t("Giới hạn điện", "Power limit"), String(format: "%.0f W", limit) + (gpu.tgpModeActive ? " · TGP" : ""))
                    }
                    if tel.fanSpeedPct != nil || (tel.fanSpeedRPM ?? 0) > 0 {
                        let fanParts = [
                            tel.fanSpeedPct.map { "\($0)%" },
                            tel.fanSpeedRPM.flatMap { $0 > 0 ? "\($0) RPM" : nil }
                        ].compactMap { $0 }
                        detail(t("Quạt GPU", "GPU Fan"), fanParts.joined(separator: " · "))
                    }
                    if let pcie = gpu.pcieLinkString { detail("PCIe", pcie) }
                    let enc = tel.nvencUtilPct.map { "\($0)%" } ?? "—"
                    let dec = tel.nvdecUtilPct.map { "\($0)%" } ?? "—"
                    detail("NVENC / NVDEC", "\(enc) / \(dec)")
                    let bar = gpu.bar1MB > 0 ? NVByteFormat.megabytes(Double(gpu.bar1MB)) : "—"
                    let gsp = gpu.reportedGsp.map { $0 ? t("Bật", "On") : t("Tắt", "Off") } ?? "—"
                    detail("BAR1 / GSP", "\(bar) · \(gsp)")
                    if tel.inUseVidMemoryBytes > 0 {
                        detail(t("VRAM hoạt động", "Active VRAM"), NVByteFormat.binary(tel.inUseVidMemoryBytes))
                    }
                    detail("GART", tel.gartSizeMB > 0 ? "\(NVByteFormat.megabytes(tel.gartUsedMB)) / \(NVByteFormat.megabytes(tel.gartSizeMB))" : "—")
                    detail(t("Bộ nhớ hoán đổi", "System swap"), tel.available ? NVByteFormat.megabytes(tel.swapUsedMB) : "—")
                }
                .padding(.horizontal, 10)
                .padding(.top, 4)
                .padding(.bottom, 10)
            }
        }
        .padding(.vertical, 3)
    }

    private func detail(_ title: String, _ value: String) -> some View {
        HStack(spacing: 6) {
            Text(title).foregroundStyle(NVTheme.textSecondary)
            Spacer(minLength: 4)
            Text(value).monospacedDigit().multilineTextAlignment(.trailing)
        }
        .font(.system(size: 11.5))
        .accessibilityElement(children: .combine)
    }
}

private struct MenuCommandStyle: ButtonStyle {
    @State private var hovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(Color.white.opacity(configuration.isPressed ? 0.16 : hovered ? 0.09 : 0), in: RoundedRectangle(cornerRadius: 9))
            .disableFocusRingIfAvailable()
            .onHover { hovered = $0 }
    }
}

private struct MenuCommand: View {
    let title: String
    let icon: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                Image(systemName: icon).foregroundStyle(NVTheme.textSecondary).frame(width: 16)
                Text(title)
                Spacer()
            }
            .font(.system(size: 13))
            .padding(.horizontal, 10)
            .frame(height: 30)
            .contentShape(Rectangle())
        }
        .buttonStyle(MenuCommandStyle())
    }
}
