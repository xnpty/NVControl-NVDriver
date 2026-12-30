import AppKit
import NVControlCore
import SwiftUI

struct SystemView: View {
    @ObservedObject var viewModel: AppViewModel
    @State private var showTechnicalDetails = false

    private var l: L10n { viewModel.l10n }
    private var gpu: NVDriverGpuInfo { viewModel.gpuInfo }

    private var visibleBundles: [BundleHealthInfo] {
        viewModel.bundleHealth.filter { $0.status != .optionalAbsent }
    }

    private var bundleIssueCount: Int {
        visibleBundles.filter {
            $0.status == .uuidMismatch || $0.status == .notLoaded || $0.status == .missing
        }.count
    }

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 14) {
            preferencesGroup
            summaryGroup
            profilesActionCard
            technicalDisclosureSection
        }
    }

    // MARK: - App & Menu Bar Preferences

    private var preferencesGroup: some View {
        ProGroupCard(
            title: l.t("Tùy chọn ứng dụng", "App Preferences"),
            icon: "menubar.rectangle"
        ) {
            VStack(spacing: 0) {
                prefRow(
                    title: l.t("Thanh Menu", "Menu Bar"),
                    subtitle: l.t("Thông số hiển thị cạnh icon trên thanh trạng thái.", "Telemetry shown next to the menu bar icon.")
                ) {
                    GlassSegments(
                        label: l.t("Thanh Menu", "Menu Bar"),
                        options: MenuBarDisplayMode.allCases.map { ($0.rawValue, l.menuBarModeLabel($0)) },
                        selection: Binding(
                            get: { viewModel.menuBarMode.rawValue },
                            set: { if let m = MenuBarDisplayMode(rawValue: $0) { viewModel.menuBarMode = m } }
                        )
                    )
                }

                Rectangle().fill(NVTheme.hairline).frame(height: 1)

                prefRow(
                    title: l.t("Tần suất cảm biến", "Polling Mode"),
                    subtitle: l.t("Theo yêu cầu tự dừng lấy mẫu khi cửa sổ ẩn.", "On Demand pauses polling while hidden.")
                ) {
                    GlassSegments(
                        label: l.t("Tần suất cảm biến", "Polling Mode"),
                        options: TelemetryPollMode.allCases.map { ($0.rawValue, l.pollModeLabel($0)) },
                        selection: Binding(
                            get: { viewModel.pollMode.rawValue },
                            set: { if let p = TelemetryPollMode(rawValue: $0) { viewModel.pollMode = p } }
                        )
                    )
                }

                Rectangle().fill(NVTheme.hairline).frame(height: 1)

                prefRow(
                    title: l.t("Làm mượt macOS", "macOS Smoothness"),
                    subtitle: l.t("Rút ngắn hiệu ứng cửa sổ, Dock và Finder.", "Shorten window, Dock and Finder animations.")
                ) {
                    switch viewModel.macAnimationState {
                    case .custom:
                        StatusPill(text: l.t("Tùy chỉnh", "Custom"))
                        Button(l.t("Bật", "Enable")) { viewModel.toggleUiSmoothness(true) }
                            .buttonStyle(NVActionStyle(compact: true))
                            .disabled(viewModel.applyingAnimations)
                    case .standard, .shortened:
                        Toggle(l.t("Làm mượt macOS", "macOS Smoothness"), isOn: Binding(
                            get: { viewModel.macAnimationState == .shortened },
                            set: { viewModel.toggleUiSmoothness($0) }
                        ))
                        .labelsHidden()
                        .toggleStyle(GlassSwitch())
                        .disabled(viewModel.applyingAnimations)
                    case .unavailable:
                        Text(viewModel.isPageLoading ? "…" : l.t("Không đọc được", "Unavailable"))
                            .font(.caption).foregroundStyle(NVTheme.textSecondary)
                    }
                }

                Rectangle().fill(NVTheme.hairline).frame(height: 1)

                prefRow(
                    title: l.t("Mở khi đăng nhập", "Launch at Login"),
                    subtitle: l.t("Tự chạy biểu tượng theo dõi trên thanh menu.", "Start the menu bar monitor at login.")
                ) {
                    Toggle(l.t("Mở khi đăng nhập", "Launch at Login"), isOn: Binding(
                        get: { viewModel.launchAtLoginEnabled },
                        set: { viewModel.toggleLaunchAtLogin($0) }
                    ))
                    .labelsHidden()
                    .toggleStyle(GlassSwitch())
                }
            }
        }
    }

    // MARK: - Concise Hardware & Driver Summary

    private var summaryRows: [(String, String)] {
        let gpuLine: String = {
            guard gpu.driverDetected else { return "—" }
            var parts = [gpu.shortName]
            if gpu.architecture != .unknown { parts.append(gpu.architecture.rawValue) }
            if gpu.smVersion > 0 { parts.append(gpu.smString) }
            if gpu.tpcCount > 0 { parts.append("\(gpu.tpcCount) TPC") }
            if gpu.rtCoreCount > 0 { parts.append("\(gpu.rtCoreCount) RT") }
            return parts.joined(separator: " · ")
        }()
        let vramLine: String = {
            var parts: [String] = []
            if gpu.vramTotalMB > 0 { parts.append(NVByteFormat.megabytes(Double(gpu.vramTotalMB))) }
            if gpu.bar1MB > 0 {
                let tag = gpu.vramTotalMB > 0 ? (gpu.isFullReBAR ? "Full ReBAR" : "Small-BAR") : ""
                parts.append("BAR1 \(NVByteFormat.megabytes(Double(gpu.bar1MB)))" + (tag.isEmpty ? "" : " (\(tag))"))
            }
            return parts.isEmpty ? "—" : parts.joined(separator: " · ")
        }()
        let linkVbiosLine: String = {
            var parts: [String] = []
            if let pcie = gpu.pcieLinkString { parts.append("PCIe \(pcie)") }
            if let vbios = gpu.vbiosRevision, !vbios.isEmpty { parts.append("VBIOS \(vbios)") }
            return parts.isEmpty ? "—" : parts.joined(separator: " · ")
        }()
        let driverLine: String = {
            var parts: [String] = []
            if let ver = viewModel.configuration.support.metalVersion {
                parts.append("NVMTLDriver \(ver)")
            } else if let plugin = gpu.metalPlugin, !plugin.isEmpty {
                parts.append(plugin)
            }
            let kexts = viewModel.configuration.support.matchedKexts.sorted()
            if !kexts.isEmpty {
                parts.append(kexts.joined(separator: " + "))
            } else if !viewModel.loadedKexts.isEmpty {
                parts.append(l.t("\(viewModel.loadedKexts.count) kext đang nạp", "\(viewModel.loadedKexts.count) kexts loaded"))
            }
            return parts.isEmpty ? "—" : parts.joined(separator: " · ")
        }()
        let metalFeaturesLine: String = {
            var feats: [String] = []
            if gpu.supportsMetalRaytracing { feats.append("Ray Tracing") }
            if gpu.supportsRasterOrderGroups { feats.append("ROG") }
            if gpu.supportsMetalFXSpatial && gpu.supportsMetalFXTemporal {
                feats.append("MetalFX Spatial & Temporal")
            } else if gpu.supportsMetalFXSpatial {
                feats.append("MetalFX Spatial")
            } else if gpu.supportsMetalFXTemporal {
                feats.append("MetalFX Temporal")
            }
            if viewModel.configuration.support.supportsGpuSelectionPolicy {
                feats.append("GPU Policy")
            }
            return feats.isEmpty ? "—" : feats.joined(separator: " · ")
        }()

        var rows: [(String, String)] = [
            ("macOS", ProcessInfo.processInfo.operatingSystemVersionString),
            ("GPU", gpuLine),
            ("VRAM / BAR1", vramLine),
            ("PCIe / VBIOS", linkVbiosLine),
            ("Driver", driverLine),
            (l.t("Tính năng Metal", "Metal Features"), metalFeaturesLine)
        ]
        if let bl = gpu.backlightBackend, !bl.isEmpty, bl.lowercased() != "none" {
            rows.append((l.t("Đèn nền", "Backlight"), bl))
        }
        if viewModel.nvkRuntime.supportsAnyAlternativeBackend {
            var parts: [String] = []
            if viewModel.nvkRuntime.isVulkanReady {
                parts.append("Vulkan " + (viewModel.nvkRuntime.vulkanApiVersion ?? "NVK"))
            }
            if viewModel.nvkRuntime.isZinkReady { parts.append("OpenGL Zink") }
            rows.append(("Vulkan NVK / Zink", parts.joined(separator: " · ")))
        }
        return rows.filter { $0.1 != "—" }
    }

    private var summaryGroup: some View {
        let rows = summaryRows
        return ProGroupCard(
            title: l.t("Tóm tắt phần cứng & Driver", "Hardware & Driver Summary"),
            icon: "cpu.fill"
        ) {
            infoGrid(rows)
        }
    }

    // MARK: - Profiles & Diagnostics Action Bar

    private var profilesActionCard: some View {
        ProCard(padding: 13) {
            HStack(spacing: 10) {
                actionButton(
                    title: l.t("Xuất JSON", "Export JSON"),
                    icon: "square.and.arrow.up"
                ) { viewModel.exportProfilePanel() }
                .disabled(!viewModel.configuration.canExport)

                actionButton(
                    title: l.t("Nhập JSON", "Import JSON"),
                    icon: "square.and.arrow.down"
                ) { viewModel.importProfilePanel() }
                .disabled(viewModel.configuration.editableKeys.isEmpty)

                actionButton(
                    title: l.t("Báo cáo chẩn đoán", "Diagnostics"),
                    icon: "doc.text.magnifyingglass",
                    accent: true
                ) { viewModel.exportSanitizedDiagnostics() }

                Spacer()

                if !viewModel.backups.isEmpty {
                    StatusPill(
                        text: l.t("\(viewModel.backups.count) bản sao lưu", "\(viewModel.backups.count) backups"),
                        tone: .neutral
                    )
                }
                if !visibleBundles.isEmpty {
                    StatusPill(
                        text: bundleIssueCount == 0
                            ? l.t("Driver ổn định", "Driver healthy")
                            : l.t("\(bundleIssueCount) cảnh báo gói", "\(bundleIssueCount) bundle issues"),
                        tone: bundleIssueCount == 0 ? .positive : .warning,
                        icon: bundleIssueCount == 0 ? "checkmark" : "exclamationmark.triangle"
                    )
                }
            }
        }
    }

    // MARK: - Collapsible Technical Details, Kexts, Bundles & Backups

    private var technicalDisclosureSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button {
                withAnimation(.easeInOut(duration: 0.18)) {
                    showTechnicalDetails.toggle()
                }
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: showTechnicalDetails ? "chevron.down" : "chevron.right")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(NVTheme.textTertiary)
                        .frame(width: 12)
                    Text(l.t("Chi tiết kỹ thuật, Kext, Boot-Args & Sao lưu",
                             "Technical Details, Kexts, Boot-Args & Backups"))
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(NVTheme.textSecondary)
                    if bundleIssueCount > 0 {
                        StatusPill(text: "\(bundleIssueCount)", tone: .warning)
                    }
                    Spacer()
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 5)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disableFocusRingIfAvailable()

            if showTechnicalDetails {
                advancedHardwareGroup
                loadedKextsGroup
                driverBundlesGroup
                bootArgsAndBackupsGroup
            }
        }
    }

    private var advancedHardwareRows: [(String, String)] {
        let gsp = gpu.reportedGsp.map { $0 ? "GSP Active" : "GSP Off" } ?? "GSP —"
        let tgp = gpu.reportedTgpMode.map { $0 ? "TGP Active" : "TGP Inactive" } ?? "TGP —"
        let tensor = gpu.reportedTensor.map { $0 ? "Yes" : "No" } ?? "—"
        let dcc = gpu.reportedCompression.map { $0 ? "DCC Supported" : "DCC Unsupported" } ?? "DCC —"
        let chipsetValue: String = {
            var parts: [String] = []
            if gpu.chipset > 0 { parts.append(gpu.chipsetHex) }
            if gpu.pciVendorId != 0 && gpu.pciDeviceId != 0 { parts.append("PCI \(gpu.pciIdString)") }
            if gpu.pmcBoot0 != 0 { parts.append(String(format: "0x%08X", gpu.pmcBoot0)) }
            return parts.isEmpty ? "—" : parts.joined(separator: "  ·  ")
        }()
        let bar1PoolValue: String = {
            var parts: [String] = []
            if gpu.bar1WcRingCapBytes > 0 { parts.append("WC \(NVByteFormat.binary(gpu.bar1WcRingCapBytes))") }
            if gpu.bar1StaticBytes > 0 { parts.append("Static \(NVByteFormat.binary(gpu.bar1StaticBytes))") }
            return parts.isEmpty ? "—" : parts.joined(separator: "  ·  ")
        }()
        func hexPair(_ a: UInt32, _ b: UInt32) -> String {
            let sA = a > 0 ? String(format: "0x%X", a) : "—"
            let sB = b > 0 ? String(format: "0x%X", b) : "—"
            return (a == 0 && b == 0) ? "—" : "\(sA)  /  \(sB)"
        }
        let nvdecStr = (gpu.classNvdec > 0 || gpu.nvdecEngineCount > 0)
            ? String(format: "0x%X (×%d)", gpu.classNvdec, gpu.nvdecEngineCount) : "—"
        let nvencStr = (gpu.classNvenc > 0 || gpu.nvencEngineCount > 0)
            ? String(format: "0x%X (×%d)", gpu.classNvenc, gpu.nvencEngineCount) : "—"
        let maskResetValue: String = {
            var parts: [String] = []
            if gpu.displayConnectedMask != 0 { parts.append(String(format: "Mask 0x%X", gpu.displayConnectedMask)) }
            if viewModel.telemetry.available {
                parts.append("ResetGen \(viewModel.telemetry.channelResetGen)")
                parts.append("Recovery \(viewModel.telemetry.recoveryCount)")
            }
            if let s3 = gpu.pmResumeGen { parts.append("S3 \(s3)") }
            return parts.isEmpty ? "—" : parts.joined(separator: "  ·  ")
        }()

        var rows: [(String, String)] = [
            ("Chipset / PCI ID", chipsetValue),
            ("BAR1 Pool", bar1PoolValue),
            ("GSP-RM / TGP", "\(gsp)  ·  \(tgp)"),
            ("Tensor / DCC", "\(tensor)  ·  \(dcc)"),
            ("Class GPFIFO / 3D", hexPair(gpu.classGpfifo, gpu.classEng3D)),
            ("Class Compute / Copy", hexPair(gpu.classCompute, gpu.classCopy)),
            ("Class NVDEC / NVENC", (nvdecStr == "—" && nvencStr == "—") ? "—" : "\(nvdecStr)  /  \(nvencStr)"),
            ("Display / Pipeline", maskResetValue)
        ]

        let levels = [
            gpu.hevcMaxDecodeLevel.map { "HEVC ↓ " + NVDriverProbe.formatHevcLevel($0) },
            gpu.hevcMaxEncodeLevel.map { "HEVC ↑ " + NVDriverProbe.formatHevcLevel($0) },
            gpu.av1MaxDecodeLevel.map { "AV1 ↓ " + NVDriverProbe.formatAv1Level($0) }
        ].compactMap { $0 }
        if !levels.isEmpty {
            rows.append((l.t("Mức codec driver", "Driver codec levels"), levels.joined(separator: "  ·  ")))
        }
        let stackParts = [gpu.metalPlugin, gpu.ioGlBundle, gpu.ioDvdBundle, gpu.ioGvaCodec].compactMap { $0 }
        if !stackParts.isEmpty {
            rows.append((l.t("Chuỗi Driver đồ họa", "Graphics Driver Stack"), stackParts.joined(separator: " · ")))
        }
        if let pcieAddr = gpu.pcieAddress, !pcieAddr.isEmpty {
            rows.append(("PCIe Bus", pcieAddr))
        }
        if let acpi = gpu.acpiLookup, !acpi.isEmpty {
            rows.append(("ACPI Device", acpi))
        }
        if let blInfo = gpu.backlightInfo, !blInfo.isEmpty {
            rows.append((l.t("Chi tiết đèn nền", "Backlight Details"), blInfo))
        }
        return rows.filter { $0.1 != "—" }
    }

    private var advancedHardwareGroup: some View {
        ProGroupCard(
            title: l.t("Lớp phần cứng & Engine (IOKit)", "Hardware Classes & Engines (IOKit)"),
            icon: "memorychip"
        ) {
            infoGrid(advancedHardwareRows)
        }
    }

    private func infoGrid(_ rows: [(String, String)]) -> some View {
        let lastRowStart = rows.count % 2 == 0 ? rows.count - 2 : rows.count - 1
        return LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.offset) { idx, item in
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.0)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(NVTheme.textSecondary)
                    Text(item.1)
                        .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                        .foregroundStyle(NVTheme.textPrimary)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                        .help(item.1)
                }
                .padding(.vertical, 9)
                .padding(.horizontal, 14)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .overlay(alignment: .bottom) {
                    if idx < lastRowStart {
                        Rectangle().fill(NVTheme.hairline).frame(height: 1)
                    }
                }
            }
        }
    }

    // MARK: - Loaded Kexts

    private var loadedKextsGroup: some View {
        ProGroupCard(
            title: l.t("Kernel Extensions đang nạp (IOKit)", "Loaded Kernel Extensions (IOKit)"),
            icon: "puzzlepiece.extension.fill"
        ) {
            if viewModel.loadedKexts.isEmpty {
                Text(l.t("Không đọc được danh sách kext đang nạp.", "No matching loaded kexts reported."))
                    .font(.system(size: 12))
                    .foregroundStyle(NVTheme.textTertiary)
                    .padding(16)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(viewModel.loadedKexts.enumerated()), id: \.element.id) { idx, k in
                        if idx > 0 {
                            Rectangle().fill(NVTheme.hairline).frame(height: 1)
                        }
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(k.bundleId)
                                    .font(.system(size: 12, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(NVTheme.textPrimary)
                                Text("UUID: \(k.uuid)")
                                    .font(.system(size: 10.5, design: .monospaced))
                                    .foregroundStyle(NVTheme.textTertiary)
                                    .textSelection(.enabled)
                            }
                            Spacer()
                            StatusPill(text: "v\(k.version)", tone: .positive)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 9)
                    }
                }
            }
        }
    }

    // MARK: - Driver Bundles Health

    private var driverBundlesGroup: some View {
        ProGroupCard(
            title: l.t("Gói Kext & GPUBundles trên máy", "Installed Kexts & GPUBundles"),
            icon: "checkmark.shield"
        ) {
            if visibleBundles.isEmpty {
                Text(viewModel.isPageLoading
                     ? l.t("Đang kiểm tra các gói driver trên máy…", "Inspecting installed driver bundles…")
                     : l.t("Không tìm thấy gói driver NVDriver trên hệ thống.", "No NVDriver bundles found on this system."))
                    .font(.system(size: 12))
                    .foregroundStyle(NVTheme.textSecondary)
                    .padding(16)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(visibleBundles.enumerated()), id: \.element.id) { idx, b in
                        if idx > 0 {
                            Rectangle().fill(NVTheme.hairline).frame(height: 1)
                        }
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(b.name)
                                        .font(.system(size: 12, weight: .semibold))
                                        .foregroundStyle(NVTheme.textPrimary)
                                    if let ver = b.version, !ver.isEmpty {
                                        Text("v\(ver)")
                                            .font(.system(size: 10.5, design: .monospaced))
                                            .foregroundStyle(NVTheme.textSecondary)
                                    }
                                }
                                Text(b.isSymlink ? "\(b.path) -> \(b.symlinkTarget ?? "")" : b.path)
                                    .font(.system(size: 10.5, design: .monospaced))
                                    .foregroundStyle(NVTheme.textTertiary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                    .help(b.uuid.map { "UUID: \($0)" } ?? b.path)
                            }
                            Spacer()
                            if b.sizeBytes > 0 {
                                Text(ByteCountFormatter.string(fromByteCount: b.sizeBytes, countStyle: .file))
                                    .font(.system(size: 10.5, design: .monospaced))
                                    .foregroundStyle(NVTheme.textSecondary)
                            }
                            bundleStatusBadge(b)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 9)
                    }
                }
            }
        }
    }

    private func bundleStatusBadge(_ b: BundleHealthInfo) -> some View {
        let tone: PillTone
        let icon: String?
        switch b.status {
        case .matched, .installed, .symlink:
            tone = .positive; icon = "checkmark"
        case .builtIn:
            tone = .info; icon = "checkmark.seal"
        case .uuidMismatch, .notLoaded, .missing:
            tone = .warning; icon = "exclamationmark.triangle"
        case .optionalAbsent:
            tone = .neutral; icon = nil
        }
        return StatusPill(text: l.bundleStatusLabel(b.status), tone: tone, icon: icon)
            .help(b.uuid.map { "UUID: \($0)" } ?? b.path)
    }

    // MARK: - Boot-Args & Automatic Backups

    private var bootArgsAndBackupsGroup: some View {
        ProGroupCard(
            title: l.t("Boot-Args & Sao lưu tự động", "Boot-Args & Automatic Backups"),
            icon: "arrow.triangle.2.circlepath.doc.on.clipboard"
        ) {
            VStack(alignment: .leading, spacing: 0) {
                bootArgs(l.t("Lần khởi động này · kern.bootargs", "Current boot · kern.bootargs"),
                         viewModel.configuration.runningBootArgs)
                Divider()
                bootArgs(l.t("Đã lưu cho lần sau · NVRAM", "Saved for next boot · NVRAM"),
                         viewModel.configuration.savedBootArgs)
                Divider()

                VStack(alignment: .leading, spacing: 8) {
                    Text(l.t("Bản sao lưu tự động (\(viewModel.backups.count))", "Automatic Backups (\(viewModel.backups.count))"))
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(NVTheme.textSecondary)

                    if viewModel.backups.isEmpty {
                        Text(l.t("Bản sao lưu sẽ tự động được tạo mỗi khi bạn bấm Áp dụng thay đổi.",
                                 "Backups are created automatically whenever you commit configuration changes."))
                            .font(.system(size: 11.5))
                            .foregroundStyle(NVTheme.textTertiary)
                    } else {
                        ForEach(viewModel.backups.prefix(8)) { entry in
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(entry.id)
                                        .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                                        .foregroundStyle(NVTheme.textPrimary)
                                    Text("\(entry.timestamp.formatted(date: .abbreviated, time: .shortened)) · \(entry.summary)")
                                        .font(.system(size: 11))
                                        .foregroundStyle(NVTheme.textSecondary)
                                }
                                Spacer()
                                Button {
                                    Task { await viewModel.restoreBackup(entry) }
                                } label: {
                                    Text(l.t("Khôi phục", "Restore"))
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundStyle(NVTheme.textPrimary)
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 5)
                                        .background(NVTheme.surfaceElevated, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                                        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(NVTheme.hairline, lineWidth: 1))
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(10)
                            .background(NVTheme.canvasBg, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        }
                    }
                }
                .padding(14)
            }
        }
    }

    private func bootArgs(_ title: String, _ value: String?) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(NVTheme.textSecondary)
            Text(verbatim: value.map { $0.isEmpty ? l.t("Trống", "Empty") : $0 } ?? l.t("Không đọc được", "Unavailable"))
                .font(.system(size: 11, design: .monospaced))
                .textSelection(.enabled)
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(NVTheme.canvasBg, in: RoundedRectangle(cornerRadius: 7))
        }
        .padding(14)
    }

    private func prefRow<Control: View>(title: String, subtitle: String, @ViewBuilder control: () -> Control) -> some View {
        HStack(alignment: .center, spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(NVTheme.textPrimary)
                Text(subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(NVTheme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(minWidth: 175, maxWidth: .infinity, alignment: .leading)
            Spacer(minLength: 6)
            control()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 11)
    }

    private func actionButton(title: String, icon: String, accent: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon)
        }
        .buttonStyle(NVActionStyle(prominent: accent, compact: true))
    }
}
