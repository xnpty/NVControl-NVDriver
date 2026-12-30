import NVControlCore
import SwiftUI

struct DashboardView: View {
    @ObservedObject var viewModel: AppViewModel
    private var l: L10n { viewModel.l10n }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            GPUHeader(viewModel: viewModel)
            if viewModel.telemetry.available || viewModel.gpuInfo.driverDetected || !viewModel.history.isEmpty {
                liveGaugeGrid
                engineAndMemorySection
                HistoryCharts(viewModel: viewModel)
                if !viewModel.activeGpuClients.isEmpty {
                    ActiveGpuClientsCard(viewModel: viewModel)
                }
            } else if !viewModel.isRefreshing {
                unavailableCard
            }
        }
    }

    private var unavailableCard: some View {
        ProCard(padding: 24) {
            HStack(alignment: .top, spacing: 14) {
                Image(systemName: "waveform.path.ecg")
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(NVTheme.info)
                    .frame(width: 44, height: 44)
                    .background(NVTheme.info.opacity(0.12), in: RoundedRectangle(cornerRadius: 14))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 7) {
                    Text(l.t("Chưa có dữ liệu cảm biến GPU", "GPU readings unavailable"))
                        .font(.system(size: 15, weight: .semibold))
                    Text(l.t("Kiểm tra NVDriver trong mục Hệ thống. Đồng hồ và biểu đồ sẽ tự động hiện khi NVAccelerator cung cấp dữ liệu.",
                             "Check NVDriver in System. Gauges and charts appear automatically when NVAccelerator reports readings."))
                        .font(.system(size: 12.5))
                        .foregroundStyle(NVTheme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Button {
                        viewModel.selectedTab = .system
                    } label: {
                        Label(l.t("Kiểm tra hệ thống", "Check system"), systemImage: "cpu")
                    }
                    .buttonStyle(NVActionStyle(compact: true))
                    .padding(.top, 6)
                }
                Spacer(minLength: 0)
            }
        }
    }

    // MARK: - 4 Primary Radial Gauges

    private var liveGaugeGrid: some View {
        let tel = viewModel.telemetry
        let temp = tel.temperatureC ?? 0
        let tempTint: Color = temp >= 86 ? NVTheme.danger : (temp >= 76 ? NVTheme.warning : NVTheme.temperature)
        let pwr = tel.totalPowerW ?? 0
        let pwrLim = max(tel.powerLimitW ?? max(pwr * 1.25, 150.0), 1.0)
        let gpuUtil = Double(tel.gpuUtilPct ?? 0)

        let fanSubtext: String? = {
            if let pct = tel.fanSpeedPct, let rpm = tel.fanSpeedRPM, rpm > 0 {
                return "Fan \(pct)% · \(rpm) RPM"
            }
            if let pct = tel.fanSpeedPct { return "Fan \(pct)%" }
            if let rpm = tel.fanSpeedRPM, rpm > 0 { return "Fan \(rpm) RPM" }
            return nil
        }()
        let vramSubtext: String = {
            let totalStr = tel.vramTotalMB > 0 ? String(format: "/ %.1f GiB", tel.vramTotalMB / 1024.0) : nil
            let clkStr = tel.memoryClockMHz.map { "\($0) MHz" }
            switch (totalStr, clkStr) {
            case let (t?, c?): return "\(t) · \(c)"
            case let (t?, nil): return t
            case let (nil, c?): return "\(c) Mem"
            case (nil, nil): return "—"
            }
        }()

        return ProCard(padding: 11) {
            HStack(spacing: 12) {
                RadialGaugeView(
                    title: l.t("Nhiệt độ GPU", "GPU Temp"),
                    valueText: tel.temperatureC.map { String(format: "%.0f", $0) } ?? "—",
                    unitText: "°C",
                    subText: fanSubtext ?? (tel.temperatureC == nil ? "—" : temp >= 76 ? l.t("Đang nóng", "Warm") : l.t("Bình thường", "Nominal")),
                    progress: min(max((temp - 20) / 75.0, 0), 1),
                    tint: tempTint
                )
                Rectangle().fill(NVTheme.hairline).frame(width: 1, height: 94)

                RadialGaugeView(
                    title: l.t("Công suất", "Power Draw"),
                    valueText: tel.totalPowerW.map { String(format: "%.1f", $0) } ?? "—",
                    unitText: "W",
                    subText: tel.powerLimitW.map { String(format: "TGP %.0f W", $0) } ?? "—",
                    progress: min(max(pwr / pwrLim, 0), 1),
                    tint: NVTheme.meter
                )
                Rectangle().fill(NVTheme.hairline).frame(width: 1, height: 94)

                RadialGaugeView(
                    title: l.t("Tải GPU 3D", "GPU Load"),
                    valueText: tel.gpuUtilPct.map { "\($0)" } ?? "—",
                    unitText: "%",
                    subText: tel.coreClockMHz.map { "\($0) MHz Core" } ?? "—",
                    progress: min(max(gpuUtil / 100.0, 0), 1),
                    tint: NVTheme.accent
                )
                Rectangle().fill(NVTheme.hairline).frame(width: 1, height: 94)

                RadialGaugeView(
                    title: "VRAM",
                    valueText: tel.vramTotalMB > 0 ? String(format: "%.1f", tel.vramUsedMB / 1024.0) : "—",
                    unitText: "GiB",
                    subText: vramSubtext,
                    progress: tel.vramFraction,
                    tint: NVTheme.meter
                )
            }
        }
    }

    private var engineAndMemorySection: some View {
        let tel = viewModel.telemetry
        return HStack(spacing: 12) {
            ProCard(padding: 14) {
                VStack(alignment: .leading, spacing: 8) {
                    sectionLabel(l.t("Hoạt động GPU", "Engine utilization"), icon: "waveform.path.ecg")
                    engineMeter(l.t("Đồ họa / Compute", "Graphics / Compute"), tel.gpuUtilPct, NVTheme.accent)
                    engineMeter(l.t("Băng thông VRAM", "Memory controller"), tel.memoryUtilPct)
                    engineMeter(l.t("Giải mã video (NVDEC)", "Video decode (NVDEC)"), tel.nvdecUtilPct)
                    engineMeter(l.t("Mã hóa video (NVENC)", "Video encode (NVENC)"), tel.nvencUtilPct)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            ProCard(padding: 14) {
                VStack(alignment: .leading, spacing: 8) {
                    sectionLabel(l.t("Bộ nhớ & trạng thái GPU", "Memory & pipeline health"), icon: "memorychip")
                    CapacityMeterBar(
                        title: "VRAM",
                        valueLabel: memoryLabel(used: tel.vramUsedMB, total: tel.vramTotalMB),
                        fraction: tel.vramFraction,
                        warnsAtCapacity: true
                    )
                    CapacityMeterBar(
                        title: l.t("Bộ nhớ GART", "GART aperture"),
                        valueLabel: memoryLabel(used: tel.gartUsedMB, total: tel.gartSizeMB),
                        fraction: tel.gartSizeMB > 0 ? tel.gartUsedMB / tel.gartSizeMB : 0,
                        warnsAtCapacity: true
                    )
                    if tel.inUseVidMemoryBytes > 0 || tel.iosurfaceTextureCount > 0 {
                        let extras: [String] = [
                            tel.inUseVidMemoryBytes > 0 ? l.t("VRAM hoạt động ", "Active VRAM ") + NVByteFormat.binary(tel.inUseVidMemoryBytes) : nil,
                            tel.iosurfaceTextureCount > 0
                                ? "IOSurface \(tel.iosurfaceTextureCount)" + (tel.iosurfaceTextureBytes > 0 ? " (\(NVByteFormat.binary(tel.iosurfaceTextureBytes)))" : "")
                                : nil
                        ].compactMap { $0 }
                        Text(extras.joined(separator: "  ·  "))
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(NVTheme.textTertiary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                    Spacer(minLength: 0)
                    HStack(spacing: 8) {
                        statChip("Textures", "\(tel.textureCount)")
                        statChip("ResetGen", "\(tel.channelResetGen)", warn: tel.channelResetGen > 0)
                        statChip("Recovery", "\(tel.recoveryCount)", warn: tel.recoveryCount > 0)
                        statChip(l.t("Lỗi Flip", "Flip errors"), "\(tel.displayErrorTotal)", warn: tel.displayErrorTotal > 0)
                        if tel.pmResumeGen > 0 {
                            statChip("S3", "\(tel.pmResumeGen)")
                        }
                    }
                    .padding(.top, 4)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func sectionLabel(_ title: String, icon: String) -> some View {
        Label(title, systemImage: icon)
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(NVTheme.textPrimary)
            .padding(.bottom, 2)
    }

    private func engineMeter(_ title: String, _ reading: Int?, _ color: Color = NVTheme.meter) -> some View {
        CapacityMeterBar(title: title, valueLabel: reading.map { "\($0)%" } ?? "—",
                         fraction: Double(reading ?? 0) / 100, tint: color)
    }

    private func memoryLabel(used: Double, total: Double) -> String {
        total > 0 ? "\(NVByteFormat.megabytes(used)) / \(NVByteFormat.megabytes(total))" : "—"
    }

    private func statChip(_ label: String, _ value: String, warn: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(NVTheme.textSecondary)
            Text(viewModel.telemetry.available || warn ? value : "—")
                .font(.system(size: 13, weight: .semibold, design: .rounded).monospacedDigit())
                .foregroundStyle(warn ? NVTheme.warning : NVTheme.textPrimary)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.75)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 6)
        .padding(.vertical, 8)
        .background(.black.opacity(0.18), in: RoundedRectangle(cornerRadius: 10))
    }

}

private struct HistoryCharts: View {
    @ObservedObject var viewModel: AppViewModel
    private var l: L10n { viewModel.l10n }

    var body: some View {
        let history = viewModel.history
        let maxPower = max(viewModel.telemetry.powerLimitW ?? max((history.power.lazy.compactMap { $0 }.max() ?? 0) * 1.25, 120), 40)
        return HStack(spacing: 12) {
            chart(l.t("Nhiệt độ", "Temperature"), history.temperature, 25, 95, NVTheme.temperature, "°C")
            chart(l.t("Công suất", "Power draw"), history.power, 0, maxPower, NVTheme.meter, "W")
            chart(l.t("Tải GPU", "GPU load"), history.load, 0, 100, NVTheme.accent, "%")
        }
    }

    private func chart(_ title: String, _ values: [Double?], _ min: Double, _ max: Double, _ tint: Color, _ unit: String) -> some View {
        ProCard(padding: 12) {
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text(title)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(NVTheme.textSecondary)
                    Spacer()
                    let latest = values.last ?? nil
                    Text(latest.map { String(format: unit == "W" ? "%.1f %@" : "%.0f %@", $0, unit) } ?? "—")
                        .font(.system(size: 12, weight: .semibold, design: .rounded).monospacedDigit())
                        .foregroundStyle(NVTheme.textPrimary)
                }
                SmoothAreaChart(values: values, minVal: min, maxVal: max, tint: tint, unit: unit, height: 54, showLatest: false)
            }
        }
    }
}

private struct GPUHeader: View {
    @ObservedObject var viewModel: AppViewModel
    private var l: L10n { viewModel.l10n }

    private func specification(_ gpu: NVDriverGpuInfo) -> String {
        var parts: [String] = []
        if gpu.architecture != .unknown {
            parts.append(gpu.architecture.rawValue)
        }
        if gpu.smVersion > 0 { parts.append(gpu.smString) }
        if gpu.tpcCount > 0 { parts.append("\(gpu.tpcCount) TPC") }
        if gpu.rtCoreCount > 0 { parts.append("\(gpu.rtCoreCount) RT Cores") }
        if gpu.vramTotalMB > 0 {
            let capacity = gpu.vramTotalMB % 1024 == 0 ? "\(gpu.vramTotalMB / 1024) GiB" : "\(gpu.vramTotalMB) MiB"
            parts.append("\(capacity) VRAM")
        }
        if gpu.bar1MB > 0 {
            parts.append(gpu.isFullReBAR ? "Full\u{00A0}ReBAR" : "BAR1\u{00A0}\(gpu.bar1MB)\u{00A0}MiB")
        }
        if let pcie = gpu.pcieLinkString {
            parts.append("PCIe\u{00A0}\(pcie.replacingOccurrences(of: " ", with: "\u{00A0}"))")
        }
        return parts.joined(separator: "  ·  ")
    }

    var body: some View {
        let gpu = viewModel.gpuInfo
        let spec = specification(gpu)
        let frame = RoundedRectangle(cornerRadius: 22, style: .continuous)
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                badges(gpu)
                HStack(spacing: 10) {
                    Text(gpu.chipName)
                        .font(.system(size: 21, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .minimumScaleFactor(0.73)
                        .help(gpu.chipName)
                    if viewModel.detectedGpus.count > 1 {
                        Menu {
                            ForEach(viewModel.detectedGpus) { option in
                                Button {
                                    viewModel.selectGpu(option.entryID)
                                } label: {
                                    let suffix = option.pcieAddress.map { " (\($0))" } ?? " · 0x\(String(option.entryID, radix: 16))"
                                    if option.entryID == viewModel.selectedGpuEntryID {
                                        Label(option.name + suffix, systemImage: "checkmark")
                                    } else {
                                        Text(option.name + suffix)
                                    }
                                }
                            }
                        } label: {
                            GlassMenuLabel(title: l.t("Đổi GPU (\(viewModel.detectedGpus.count))", "Switch GPU (\(viewModel.detectedGpus.count))"))
                        }
                        .disabled(!viewModel.canSelectGPU)
                        .menuStyle(.button)
                        .buttonStyle(.plain)
                        .menuIndicator(.hidden)
                        .fixedSize()
                    }
                }
                if !spec.isEmpty {
                    Text(spec)
                        .font(.system(size: 12, weight: .regular))
                        .foregroundStyle(NVTheme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .help(gpu.bar1MB > 0 ? "\(spec) · BAR1 \(gpu.bar1MB) MiB" : spec)
                } else {
                    Text(l.t("Theo dõi GPU qua IOKit", "GPU monitoring via IOKit"))
                        .font(.system(size: 12))
                        .foregroundStyle(NVTheme.textSecondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, 20)
            .padding(.vertical, 14)
            Group {
                if #available(macOS 14, *) {
                    GPUChipView()
                        .containerRelativeFrame(.horizontal) { width, _ in min(260, max(184, (width - 44) * 0.31)) }
                } else {
                    GPUChipView().frame(minWidth: 184, idealWidth: 220, maxWidth: 260)
                }
            }
            .frame(height: 116)
            .clipped()
        }
        .background {
            frame.fill(LinearGradient(
                colors: [NVTheme.surface, NVTheme.sidebarBg, NVTheme.canvasBg],
                startPoint: .topLeading, endPoint: .bottomTrailing
            ))
            frame.fill(RadialGradient(colors: [NVTheme.accent.opacity(0.055), .clear],
                                      center: UnitPoint(x: 0.86, y: 0.5), startRadius: 0, endRadius: 165))
        }
        .overlay { frame.strokeBorder(NVTheme.panelEdge, lineWidth: 1).allowsHitTesting(false) }
    }

    private func badges(_ gpu: NVDriverGpuInfo) -> some View {
        NVFlowLayout(spacing: 7, lineSpacing: 5) {
            let waiting = viewModel.isRefreshing && !gpu.driverDetected
            let color = gpu.driverDetected ? NVTheme.accent : waiting ? NVTheme.info : NVTheme.warning
            HStack(spacing: 6) {
                Circle().fill(color).frame(width: 7, height: 7)
                Text(gpu.driverDetected ? l.t("NVDriver đang chạy", "NVDriver active")
                     : waiting ? l.t("Đang dò GPU…", "Detecting GPU…")
                     : l.t("Không thấy NVAccelerator", "NVAccelerator missing"))
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(gpu.driverDetected ? NVTheme.textSecondary : color)
                    .lineLimit(1)
            }
            if let ps = viewModel.telemetry.pstateLabel {
                StatusPill(text: ps, tone: .neutral)
            }
            if gpu.tgpModeActive { StatusPill(text: "TGP Boost", tone: .neutral, icon: "bolt.fill") }
            if let fanPct = viewModel.telemetry.fanSpeedPct {
                StatusPill(text: "Fan \(fanPct)%", tone: .neutral, icon: "fanblades")
            }
            if gpu.hasTensorCores { StatusPill(text: "Tensor", tone: .neutral) }
            if gpu.supportsMetalRaytracing { StatusPill(text: "Metal 3 RT", tone: .neutral) }
            if gpu.supportsRasterOrderGroups { StatusPill(text: "ROG", tone: .neutral) }
            if gpu.supportsMetalFXSpatial || gpu.supportsMetalFXTemporal { StatusPill(text: "MetalFX", tone: .neutral) }
            if viewModel.nvkRuntime.isVulkanReady { StatusPill(text: "Vulkan NVK", tone: .neutral) }
            if viewModel.nvkRuntime.isZinkReady { StatusPill(text: "OpenGL Zink", tone: .neutral) }
        }
    }
}

private struct ActiveGpuClientsCard: View {
    @ObservedObject var viewModel: AppViewModel
    @State private var showSystemProcesses = false
    private var l: L10n { viewModel.l10n }

    private var displayedClients: [ActiveGpuClient] {
        if showSystemProcesses { return viewModel.activeGpuClients }
        let apps = viewModel.activeGpuClients.filter(\.isUserApp)
        return apps.isEmpty ? viewModel.activeGpuClients : apps
    }

    var body: some View {
        let userAppsCount = viewModel.activeGpuClients.filter(\.isUserApp).count
        let totalCount = viewModel.activeGpuClients.count
        let shown = displayedClients
        ProCard(padding: 14) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Circle()
                        .fill(NVTheme.accent)
                        .frame(width: 7, height: 7)
                    Text(l.t("Đang dùng GPU NVIDIA", "Active on NVIDIA GPU"))
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(NVTheme.textPrimary)
                    StatusPill(
                        text: showSystemProcesses
                            ? l.t("\(shown.count) tiến trình", "\(shown.count) processes")
                            : (userAppsCount > 0
                               ? l.t("\(userAppsCount) ứng dụng", "\(userAppsCount) apps")
                               : l.t("\(totalCount) tiến trình", "\(totalCount) processes")),
                        tone: .neutral
                    )
                    Spacer()
                    if userAppsCount > 0 && totalCount > userAppsCount {
                        Button(showSystemProcesses
                               ? l.t("Chỉ ứng dụng (\(userAppsCount))", "Apps only (\(userAppsCount))")
                               : l.t("Hệ thống (\(totalCount))", "All (\(totalCount))")) {
                            showSystemProcesses.toggle()
                        }
                        .buttonStyle(NVActionStyle(compact: true))
                    }
                    Button {
                        viewModel.selectedTab = .apps
                    } label: {
                        Text(l.t("Cài đặt GPU →", "Configure →"))
                    }
                    .buttonStyle(NVActionStyle(compact: true))
                    .help(l.t("Mở mục Ứng dụng để đặt ưu tiên GPU cho từng app", "Open App Profiles to configure per-app GPU preferences"))
                }

                NVFlowLayout(spacing: 8, lineSpacing: 8) {
                    ForEach(shown) { client in
                        Button {
                            viewModel.selectedTab = .apps
                        } label: {
                            HStack(spacing: 6) {
                                if let path = client.appPath {
                                    Image(nsImage: NSWorkspace.shared.icon(forFile: path))
                                        .resizable()
                                        .interpolation(.high)
                                        .frame(width: 17, height: 17)
                                } else {
                                    Image(systemName: "gearshape.fill")
                                        .font(.system(size: 10.5))
                                        .foregroundStyle(NVTheme.textTertiary)
                                        .frame(width: 17, height: 17)
                                }
                                Text(client.displayName)
                                    .font(.system(size: 11.5, weight: .medium))
                                    .foregroundStyle(NVTheme.textPrimary)
                                    .lineLimit(1)
                                if !client.isUserApp {
                                    Text("PID \(client.pid)")
                                        .font(.system(size: 10, design: .monospaced))
                                        .foregroundStyle(NVTheme.textTertiary)
                                }
                            }
                            .padding(.horizontal, 9)
                            .padding(.vertical, 5)
                            .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(NVTheme.hairline, lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                        .disableFocusRingIfAvailable()
                        .help(l.t("\(client.displayName) (PID \(client.pid)) · \(client.contextCount) kết nối, \(client.queueCount) hàng đợi GPU — Bấm để cài đặt GPU",
                                  "\(client.displayName) (PID \(client.pid)) · \(client.contextCount) contexts, \(client.queueCount) GPU queues — Click to configure GPU"))
                    }
                }
            }
        }
    }
}
