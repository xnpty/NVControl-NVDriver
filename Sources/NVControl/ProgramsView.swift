import AppKit
import NVControlCore
import SwiftUI
import UniformTypeIdentifiers

struct ProgramsView: View {
    @ObservedObject var viewModel: AppViewModel
    @State private var showAddSheet = false
    @State private var editingProfile: AppOverrideProfile? = nil
    @State private var showGuideDetails = false
    @State private var showSystemClients = false

    private var l: L10n { viewModel.l10n }

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 18) {
            gpuRoutingGuideCard
            if !viewModel.activeGpuClients.isEmpty {
                activeNvidiaAppsCard
            }
            if viewModel.nvkRuntime.supportsAnyAlternativeBackend {
                nvkRuntimeCard
            }
            if viewModel.appProfiles.isEmpty {
                emptyStateCard
            } else {
                headerCard
                ForEach(viewModel.appProfiles) { profile in
                    profileRowCard(profile)
                }
            }
        }
        .sheet(isPresented: $showAddSheet) {
            AddAppProfileSheet(viewModel: viewModel)
        }
        .sheet(item: $editingProfile) { profile in
            AddAppProfileSheet(viewModel: viewModel, editing: profile)
        }
    }

    // MARK: - Compact Per-App GPU Guide (Collapsed by default)

    private var gpuRoutingGuideCard: some View {
        let hasPolicySupport = viewModel.configuration.support.supportsGpuSelectionPolicy
        return ProCard(padding: 13) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .center, spacing: 10) {
                    Image(systemName: "arrow.triangle.branch")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(NVTheme.accent)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 7) {
                            Text(l.t("Chọn GPU theo ứng dụng", "Per-App GPU Selection"))
                                .font(.system(size: 13, weight: .semibold, design: .rounded))
                                .foregroundStyle(NVTheme.textPrimary)
                            if hasPolicySupport {
                                StatusPill(text: l.t("Hỗ trợ Dock / Spotlight", "Dock & Spotlight ready"), tone: .positive, icon: "checkmark")
                            }
                        }
                        Text(l.t("Đặt ưu tiên mặc định 1 lần cho ứng dụng .app, hoặc tạo hồ sơ ép đích danh GPU khi mở từ đây.",
                                 "Set a one-time default per .app, or create a profile to pin an exact GPU on launch."))
                            .font(.system(size: 11.5))
                            .foregroundStyle(NVTheme.textSecondary)
                    }
                    Spacer()
                    Button(showGuideDetails ? l.t("Thu gọn", "Hide") : l.t("Hướng dẫn", "Guide")) {
                        withAnimation(.easeInOut(duration: 0.16)) {
                            showGuideDetails.toggle()
                        }
                    }
                    .buttonStyle(NVActionStyle(compact: true))
                }

                if showGuideDetails {
                    VStack(alignment: .leading, spacing: 7) {
                        guideBullet(
                            icon: "pin.fill",
                            tint: NVTheme.accent,
                            title: l.t("Mặc định macOS (Dock / Spotlight):", "macOS Default (Dock & Spotlight):"),
                            body: l.t(
                                "Đặt 1 lần cho từng .app — tự áp dụng mỗi khi mở từ Dock, Spotlight hay Finder mà không cần mở lại NVControl (tự đồng bộ cả cờ App Sandbox).",
                                "Set once per .app — applies automatically from Dock, Spotlight, or Finder without reopening NVControl (also syncs the App Sandbox bundle flag)."
                            )
                        )
                        guideBullet(
                            icon: "cpu",
                            tint: NVTheme.info,
                            title: l.t("Ép đích danh GPU (Bọc lót / Đa GPU):", "Exact GPU Pinning (Fallback / Multi-GPU):"),
                            body: l.t(
                                "Dùng khi app tự bỏ qua mặc định macOS hoặc máy có từ 2 GPU rời trở lên cần chọn đúng card cụ thể. Lưu theo danh tính khe PCI / UUID và tự phân giải khi bấm Chạy.",
                                "For apps that ignore macOS defaults or multi-GPU Macs where you want to pin a specific card. Stored by stable PCI / UUID identity and resolved live on launch."
                            )
                        )
                        Text(l.t(
                            "Lưu ý: Các dịch vụ XPC chạy tách biệt bởi launchd (WebKit.GPU, VTDecoderXPCService) không kế thừa biến môi trường riêng của từng app.",
                            "Note: launchd-spawned XPC services (WebKit.GPU, VTDecoderXPCService) do not inherit per-app environment variables."
                        ))
                        .font(.system(size: 10.5))
                        .foregroundStyle(NVTheme.textTertiary)
                        .padding(.top, 2)
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.white.opacity(0.035), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                }

                if !hasPolicySupport && viewModel.gpuInfo.driverDetected {
                    HStack(spacing: 6) {
                        Image(systemName: "info.circle")
                            .foregroundStyle(NVTheme.warning)
                        Text(l.t(
                            "NVMTLDriver đang nạp chưa có hỗ trợ chính sách GPU macOS; hãy cập nhật NVMTLDriver mới hơn để chế độ Ưu tiên mặc định từ Dock/Spotlight có hiệu lực.",
                            "The loaded NVMTLDriver does not yet report macOS GPU selection policy support; update NVMTLDriver for Dock/Spotlight default policy support."
                        ))
                        .font(.system(size: 11))
                        .foregroundStyle(NVTheme.warning)
                    }
                }
            }
        }
    }

    private func guideBullet(icon: String, tint: Color, title: String, body: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 14, height: 16)
                .padding(.top, 1)
            (Text(title + " ").fontWeight(.semibold).foregroundColor(NVTheme.textPrimary)
             + Text(body).foregroundColor(NVTheme.textSecondary))
                .font(.system(size: 11.5))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: - Live Active Apps Holding NVIDIA Contexts (Auto-Updating)

    private var activeNvidiaAppsCard: some View {
        let userApps = viewModel.activeGpuClients.filter(\.isUserApp)
        let displayed = showSystemClients
            ? viewModel.activeGpuClients
            : (userApps.isEmpty ? viewModel.activeGpuClients : userApps)

        return ProCard(padding: 14) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Circle()
                        .fill(NVTheme.accent)
                        .frame(width: 7, height: 7)
                    Text(l.t("Ứng dụng đang dùng GPU NVIDIA", "Active on NVIDIA GPU"))
                        .font(.system(size: 13.5, weight: .semibold, design: .rounded))
                        .foregroundStyle(NVTheme.textPrimary)
                    StatusPill(
                        text: showSystemClients
                            ? l.t("\(displayed.count) tiến trình", "\(displayed.count) total")
                            : (userApps.isEmpty
                               ? l.t("\(displayed.count) tiến trình", "\(displayed.count) total")
                               : l.t("\(userApps.count) ứng dụng", "\(userApps.count) apps")),
                        tone: .neutral
                    )
                    Text(l.t("· Tự cập nhật", "· Live"))
                        .font(.system(size: 11))
                        .foregroundStyle(NVTheme.textTertiary)
                    Spacer()
                    if !userApps.isEmpty && viewModel.activeGpuClients.count > userApps.count {
                        Button(showSystemClients
                               ? l.t("Chỉ ứng dụng (\(userApps.count))", "Apps only (\(userApps.count))")
                               : l.t("Hệ thống (\(viewModel.activeGpuClients.count))", "All (\(viewModel.activeGpuClients.count))")) {
                            showSystemClients.toggle()
                        }
                        .buttonStyle(NVActionStyle(compact: true))
                    }
                }

                let listBody = VStack(spacing: 5) {
                    ForEach(displayed) { client in
                        let existing = viewModel.appProfiles.first { p in
                            (client.bundleId != nil && p.bundleId == client.bundleId)
                            || (client.appPath != nil && p.appPath == client.appPath)
                        }
                        let policy = client.bundleId.map { viewModel.effectivePolicy(forBundleId: $0) } ?? .automatic
                        HStack(spacing: 10) {
                            if let path = client.appPath {
                                Image(nsImage: NSWorkspace.shared.icon(forFile: path))
                                    .resizable()
                                    .interpolation(.high)
                                    .frame(width: 22, height: 22)
                            } else {
                                Image(systemName: "gearshape.fill")
                                    .font(.system(size: 12))
                                    .foregroundStyle(NVTheme.textTertiary)
                                    .frame(width: 22, height: 22)
                            }
                            VStack(alignment: .leading, spacing: 1) {
                                Text(client.displayName)
                                    .font(.system(size: 12.5, weight: .medium))
                                    .foregroundStyle(NVTheme.textPrimary)
                                    .lineLimit(1)
                                if !client.isUserApp {
                                    Text("PID \(client.pid) · \(client.contextCount) " + l.t("kết nối", "ctx"))
                                        .font(.system(size: 10, design: .monospaced))
                                        .foregroundStyle(NVTheme.textTertiary)
                                }
                            }
                            Spacer()
                            if let bid = client.bundleId, !bid.isEmpty {
                                PolicyPickerMenu(
                                    language: viewModel.language,
                                    selection: policy,
                                    compact: true
                                ) { chosen in
                                    _ = viewModel.applyMacOSPolicy(chosen, bundleId: bid, appPath: client.appPath, profileId: existing?.id)
                                }
                            }
                            if let existing {
                                Button {
                                    editingProfile = existing
                                } label: {
                                    Image(systemName: "slider.horizontal.3")
                                        .font(.system(size: 11))
                                }
                                .buttonStyle(NVActionStyle(compact: true))
                                .help(l.t("Chỉnh sửa hồ sơ ứng dụng", "Edit app profile"))
                            } else if let path = client.appPath, path.hasSuffix(".app") {
                                Button(l.t("+ Hồ sơ", "+ Profile")) {
                                    let profile = AppOverrideProfile(
                                        appName: client.displayName,
                                        appPath: path,
                                        bundleId: client.bundleId ?? "",
                                        envOverrides: [:],
                                        macOSPolicy: policy
                                    )
                                    _ = viewModel.addAppProfile(profile)
                                }
                                .buttonStyle(NVActionStyle(compact: true))
                            }
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Color.white.opacity(0.035), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .help(l.t("\(client.displayName) (PID \(client.pid)) · \(client.contextCount) kết nối IOKit, \(client.queueCount) hàng đợi GPU",
                                  "\(client.displayName) (PID \(client.pid)) · \(client.contextCount) IOKit clients, \(client.queueCount) GPU queues"))
                    }
                }
                if displayed.count > 9 {
                    ScrollView { listBody }
                        .frame(maxHeight: 330)
                } else {
                    listBody
                }
            }
        }
    }

    // MARK: - Mesa NVK & OpenGL Zink Card

    private var nvkRuntimeCard: some View {
        let rt = viewModel.nvkRuntime
        return ProCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top, spacing: 12) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(Color.white.opacity(0.065))
                            .frame(width: 40, height: 40)
                        Image(systemName: "bolt.shield.fill")
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(rt.isVulkanReady ? NVTheme.accent : NVTheme.warning)
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        Text(rt.isVulkanReady && rt.isZinkReady
                             ? l.t("Native Vulkan (Mesa NVK) & OpenGL Zink", "Native Vulkan (Mesa NVK) & OpenGL Zink")
                             : (rt.isVulkanReady
                                ? l.t("Native Vulkan (Mesa NVK)", "Native Vulkan (Mesa NVK)")
                                : l.t("OpenGL Zink (trên Mesa NVK)", "OpenGL Zink (on Mesa NVK)")))
                            .font(.system(size: 14, weight: .semibold, design: .rounded))
                            .foregroundStyle(NVTheme.textPrimary)
                        NVFlowLayout(spacing: 6, lineSpacing: 5) {
                            if rt.bridgePresent {
                                StatusPill(
                                    text: "NVSharedUserClient ABI" + (rt.bridgeVersion.map { " v\($0)" } ?? ""),
                                    tone: .positive,
                                    icon: "checkmark"
                                )
                            }
                            if rt.isVulkanReady {
                                StatusPill(
                                    text: "Vulkan " + (rt.vulkanApiVersion ?? "NVK"),
                                    tone: .positive,
                                    icon: "checkmark"
                                )
                            }
                            if rt.isZinkReady {
                                StatusPill(
                                    text: "OpenGL Zink",
                                    tone: .positive,
                                    icon: "checkmark"
                                )
                            }
                        }
                        if let root = rt.rootPath {
                            Text(root)
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundStyle(NVTheme.textTertiary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                    }

                    Spacer(minLength: 8)

                    HStack(spacing: 8) {
                        if rt.hasLauncherPresets {
                            Menu {
                                if let jvmFlag = rt.lwjglJvmFlag {
                                    Button(l.t("Minecraft / TLauncher / Prism — Cờ JVM (VulkanMod)", "Minecraft / TLauncher / Prism — JVM Flag (VulkanMod)")) {
                                        copyLauncherSnippet(LaunchText.launcherFlags([jvmFlag]), message: l.t("Đã chép cờ JVM cho Minecraft / LWJGL", "Copied LWJGL Vulkan JVM flag"))
                                    }
                                }
                                if let prismVk = rt.prismVulkanWrapperCommand {
                                    Button(l.t("Prism / MultiMC / Modrinth — Wrapper Vulkan NVK", "Prism / MultiMC / Modrinth — Vulkan NVK Wrapper")) {
                                        copyLauncherSnippet(prismVk, message: l.t("Đã chép đường dẫn Wrapper Vulkan NVK", "Copied Vulkan NVK wrapper path"))
                                    }
                                }
                                if let prismZink = rt.prismZinkWrapperCommand {
                                    Button(l.t("Prism / MultiMC / Modrinth — Wrapper OpenGL Zink", "Prism / MultiMC / Modrinth — OpenGL Zink Wrapper")) {
                                        copyLauncherSnippet(prismZink, message: l.t("Đã chép đường dẫn Wrapper OpenGL Zink", "Copied OpenGL Zink wrapper path"))
                                    }
                                }
                                if rt.steamVulkanLaunchOption != nil || rt.steamZinkLaunchOption != nil {
                                    Divider()
                                }
                                if let steamVk = rt.steamVulkanLaunchOption {
                                    Button(l.t("Steam — Launch Options (Vulkan NVK)", "Steam — Launch Options (Vulkan NVK)")) {
                                        copyLauncherSnippet(steamVk, message: l.t("Đã chép Steam Launch Options (Vulkan NVK)", "Copied Steam Vulkan NVK launch options"))
                                    }
                                }
                                if let steamZink = rt.steamZinkLaunchOption {
                                    Button(l.t("Steam — Launch Options (OpenGL Zink)", "Steam — Launch Options (OpenGL Zink)")) {
                                        copyLauncherSnippet(steamZink, message: l.t("Đã chép Steam Launch Options (OpenGL Zink)", "Copied Steam OpenGL Zink launch options"))
                                    }
                                }
                            } label: {
                                HStack(spacing: 5) {
                                    Image(systemName: "doc.on.doc")
                                        .font(.system(size: 11, weight: .medium))
                                    Text(l.t("Cho Launcher", "For Launchers"))
                                        .font(.system(size: 11.5, weight: .medium))
                                    Image(systemName: "chevron.down")
                                        .font(.system(size: 9, weight: .semibold))
                                        .foregroundStyle(NVTheme.textSecondary)
                                }
                                .foregroundStyle(NVTheme.textPrimary)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(NVTheme.surfaceElevated, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(NVTheme.hairline, lineWidth: 1))
                            }
                            .menuStyle(.button)
                            .buttonStyle(.plain)
                            .menuIndicator(.hidden)
                            .help(l.t("Sao chép cờ JVM, Wrapper hoặc Launch Options cho các game launcher", "Copy JVM flag, wrapper command, or Steam launch options"))
                        }

                        if rt.probeBinaryPath != nil {
                            Button {
                                viewModel.runNVKLiveProbe()
                            } label: {
                                HStack(spacing: 5) {
                                    if viewModel.isProbingNVK {
                                        ProgressView().controlSize(.small).scaleEffect(0.75)
                                    } else {
                                        Image(systemName: "play.circle.fill").font(.system(size: 12))
                                    }
                                    Text(viewModel.isProbingNVK
                                         ? l.t("Đang kiểm tra…", "Probing…")
                                         : l.t("Kiểm tra NVK", "Probe NVK"))
                                        .font(.system(size: 11.5, weight: .semibold))
                                }
                            }
                            .buttonStyle(NVActionStyle(prominent: true))
                            .disabled(viewModel.isProbingNVK)
                        }
                    }
                }

                if let probe = viewModel.nvkLiveProbe {
                    HStack(spacing: 8) {
                        Image(systemName: probe.ok ? "checkmark.circle.fill" : "xmark.octagon.fill")
                            .foregroundStyle(probe.ok ? NVTheme.accent : NVTheme.danger)
                        Text(probe.detail)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(NVTheme.textPrimary)
                            .textSelection(.enabled)
                            .lineLimit(2)
                        Spacer(minLength: 0)
                    }
                    .padding(9)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(probe.ok ? Color.white.opacity(0.045) : NVTheme.danger.opacity(0.12))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder((probe.ok ? NVTheme.accent : NVTheme.danger).opacity(0.35), lineWidth: 1)
                    )
                }

                Text(l.t(
                    "NVK và Zink chỉ áp dụng khi mở bằng hồ sơ. Nếu Prism, Modrinth hoặc MultiMC dùng JVM riêng, hãy chép cờ JVM và biến môi trường từ hồ sơ vào cấu hình game. Ứng dụng được bảo vệ có thể lọc DYLD_*.",
                    "NVK and Zink apply to launches from this profile. If Prism, Modrinth or MultiMC starts its own JVM, copy the profile’s JVM flags and environment to the game settings. Protected apps can filter DYLD_*."
                ))
                .font(.system(size: 11))
                .foregroundStyle(NVTheme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func copyLauncherSnippet(_ snippet: String, message: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(snippet, forType: .string)
        viewModel.showToast(message)
    }

    private var addButton: some View {
        Button {
            showAddSheet = true
        } label: {
            Label(l.t("Thêm ứng dụng", "Add App"), systemImage: "plus")
        }
        .buttonStyle(NVActionStyle(prominent: true))
    }

    private var headerCard: some View {
        HStack(spacing: 16) {
            Text(l.t("Cấu hình ưu tiên GPU mặc định (Dock/Spotlight) và ép đích danh GPU khi mở từ đây.",
                     "Configure persistent Dock/Spotlight GPU preferences and exact GPU pinning on launch."))
                .font(.system(size: 12.5))
                .foregroundStyle(NVTheme.textSecondary)
            Spacer(minLength: 0)
            addButton
        }
    }

    private var emptyStateCard: some View {
        ProCard(padding: 36) {
            VStack(spacing: 15) {
                ZStack {
                    RoundedRectangle(cornerRadius: 19).fill(NVTheme.meter.opacity(0.16))
                        .rotationEffect(.degrees(-18))
                        .offset(x: -14, y: 3)
                    RoundedRectangle(cornerRadius: 19).fill(NVTheme.meter.opacity(0.22))
                        .rotationEffect(.degrees(16))
                        .offset(x: 14, y: 3)
                    NVSurface(corner: 19)
                    Image(systemName: "square.grid.2x2.fill")
                        .font(.system(size: 29))
                        .foregroundStyle(NVTheme.accent)
                }
                .frame(width: 68, height: 68)
                .padding(.bottom, 8)
                .accessibilityHidden(true)
                Text(l.t("Chưa có cấu hình ứng dụng", "No app profiles yet"))
                    .font(.system(size: 18, weight: .semibold, design: .rounded))
                Text(viewModel.nvkRuntime.supportsAnyAlternativeBackend
                     ? l.t("Thêm ứng dụng .app để đặt ưu tiên GPU NVIDIA 1 lần cho Dock/Spotlight, hoặc ép đích danh card GPU / bật Vulkan NVK & OpenGL Zink.",
                           "Add an .app to set a one-time NVIDIA preference for Dock & Spotlight, or pin an exact GPU / enable Vulkan NVK & OpenGL Zink.")
                     : l.t("Thêm ứng dụng .app để đặt ưu tiên GPU NVIDIA 1 lần cho Dock/Spotlight, hoặc ép đích danh GPU khi mở từ đây.",
                           "Add an .app to set a one-time NVIDIA preference for Dock & Spotlight, or pin an exact GPU when launched from here."))
                    .font(.system(size: 12.5))
                    .foregroundStyle(NVTheme.textSecondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 445)
                    .fixedSize(horizontal: false, vertical: true)
                addButton.padding(.top, 5)
            }
            .frame(maxWidth: .infinity)
        }
    }

    private func profileRowCard(_ profile: AppOverrideProfile) -> some View {
        let appExists = FileManager.default.fileExists(atPath: profile.appPath)
        let compatible = viewModel.canRun(profile)
        let currentPolicy = viewModel.effectivePolicy(forBundleId: profile.bundleId, fallback: profile.effectiveMacOSPolicy)
        return ProCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 12) {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: profile.appPath))
                        .resizable()
                        .interpolation(.high)
                        .frame(width: 36, height: 36)
                        .opacity(appExists ? 1 : 0.45)

                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(profile.appName)
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(NVTheme.textPrimary)
                            if profile.isJarTarget {
                                StatusPill(text: "JAR", tone: .neutral)
                            }
                            if currentPolicy != .automatic {
                                StatusPill(
                                    text: policyShortLabel(currentPolicy),
                                    tone: currentPolicy == .preferNvidia ? .positive : .neutral,
                                    icon: currentPolicy == .preferNvidia ? "pin.fill" : "leaf.fill"
                                )
                            }
                            if profile.effectiveBackend != .systemDefault {
                                StatusPill(
                                    text: backendShortLabel(profile.effectiveBackend),
                                    tone: viewModel.backendAvailable(profile.effectiveBackend, targets: profile.effectiveGpuTargets, options: profile.effectiveNvkOptions) ? .info : .warning,
                                    icon: "bolt.fill"
                                )
                            }
                            if !appExists {
                                StatusPill(text: l.t("Không tìm thấy tệp", "Target missing"), tone: .warning, icon: "exclamationmark.triangle")
                            }
                        }
                        Text(profile.bundleId.isEmpty ? profile.appPath : "\(profile.bundleId) · \(profile.appPath)")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(NVTheme.textTertiary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }

                    Spacer()

                    Button {
                        editingProfile = profile
                    } label: {
                        Image(systemName: "pencil")
                            .font(.system(size: 11.5))
                            .foregroundStyle(NVTheme.textPrimary)
                            .padding(6)
                            .background(NVTheme.surfaceElevated, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(NVTheme.hairline, lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                    .help(l.t("Chỉnh sửa cấu hình", "Edit profile"))
                    .accessibilityLabel(l.t("Chỉnh sửa cấu hình \(profile.appName)", "Edit \(profile.appName) profile"))

                    Button {
                        viewModel.copyProfile(profile, .command)
                    } label: {
                        Image(systemName: "doc.on.doc")
                    }
                    .buttonStyle(NVActionStyle(compact: true))
                    .help(l.t("Chép lệnh Terminal", "Copy launch command"))
                    .disabled(!compatible)

                    Button {
                        viewModel.launchAppProfile(profile)
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "play.fill")
                                .font(.system(size: 10))
                                .foregroundStyle(NVTheme.accent)
                            Text(l.t("Chạy", "Launch"))
                                .font(.system(size: 11.5, weight: .semibold))
                        }
                        .foregroundStyle(NVTheme.textPrimary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(NVTheme.surfaceElevated, in: RoundedRectangle(cornerRadius: 7))
                        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(NVTheme.hairline))
                    }
                    .buttonStyle(.plain)
                    .disabled(!appExists || !compatible || viewModel.launching.contains(profile.id))

                    Button {
                        viewModel.deleteAppProfile(profile)
                    } label: {
                        Image(systemName: "trash")
                            .font(.system(size: 11.5))
                            .foregroundStyle(NVTheme.danger)
                            .padding(6)
                            .background(NVTheme.danger.opacity(0.12), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(l.t("Xóa cấu hình \(profile.appName)", "Delete \(profile.appName) profile"))
                }

                if !appExists {
                    Text(profile.isJarTarget
                         ? l.t("Không tìm thấy tệp .jar tại đường dẫn đã lưu. Hãy bấm Sửa để chọn lại.",
                               "JAR file not found at saved path. Click Edit to locate the .jar.")
                         : l.t("Không tìm thấy gói ứng dụng tại đường dẫn đã lưu. Hãy bấm Sửa để chọn lại .app.",
                               "Application bundle not found at saved path. Click Edit to locate the .app."))
                        .font(.caption).foregroundStyle(NVTheme.warning)
                }

                if !profile.isJarTarget && !profile.bundleId.isEmpty {
                    HStack {
                        Label(l.t("Mặc định macOS (Dock / Spotlight)", "macOS Default (Dock & Spotlight)"), systemImage: "pin")
                            .font(.system(size: 12, weight: .medium))
                        Spacer()
                        PolicyPickerMenu(
                            language: viewModel.language,
                            selection: currentPolicy,
                            compact: false
                        ) { chosen in
                            _ = viewModel.applyMacOSPolicy(chosen, bundleId: profile.bundleId, appPath: profile.appPath, profileId: profile.id)
                        }
                    }
                }

                GPUMenu(viewModel: viewModel, selection: Binding(
                    get: { profile.effectiveGpuTargets },
                    set: { targets in
                        var updated = profile
                        updated.setGpuTargets(targets)
                        if viewModel.canRun(updated) {
                            _ = viewModel.updateAppProfile(updated)
                        } else {
                            viewModel.showToast(l.t("Mở Sửa để kiểm tra tùy chọn không phù hợp với GPU này.",
                                                     "Edit the profile to review options incompatible with this GPU."), isError: true)
                        }
                    }))

                if !compatible && viewModel.profileSupport(for: profile.effectiveGpuTargets) != nil {
                    Text(viewModel.backendAvailable(profile.effectiveBackend, targets: profile.effectiveGpuTargets, options: profile.effectiveNvkOptions)
                         ? l.t("Hãy sửa tùy chọn không còn tương thích với driver.", "Edit the settings unavailable on this driver.")
                         : l.t("Backend đồ họa đã lưu chưa sẵn sàng trên máy này. Hãy bấm Sửa để đổi backend.",
                               "Saved graphics backend is unavailable on this Mac. Click Edit to change it."))
                        .font(.caption).foregroundStyle(NVTheme.warning)
                }
                if profile.isJarTarget || profile.javaPath != nil || profile.jvmArguments != nil || profile.effectiveBackend != .systemDefault {
                    HStack(spacing: 8) {
                        Button(l.t("Chép cờ JVM", "Copy JVM flags")) { viewModel.copyProfile(profile, .jvmFlags) }
                            .disabled((try? profile.jvmFlags(nvkRuntime: viewModel.runtime(for: profile.effectiveNvkOptions)))?.isEmpty != false)
                        Button(l.t("Chép Env", "Copy Env")) { viewModel.copyProfile(profile, .environment) }
                        if let path = profile.javaPath {
                            Text(path).lineLimit(1).truncationMode(.middle).help(path)
                                .font(.caption.monospaced()).foregroundStyle(NVTheme.textSecondary)
                        }
                    }
                    .buttonStyle(NVActionStyle(compact: true))
                    .disabled(!compatible)
                }
                if profile.effectiveBackend != .systemDefault {
                    let badges = nvkBadges(for: profile)
                    if !badges.isEmpty {
                        NVFlowLayout(spacing: 6, lineSpacing: 6) {
                            ForEach(badges, id: \.self) { tag in
                                StatusPill(text: tag, tone: .info)
                            }
                        }
                    }
                }
                if !profile.envOverrides.isEmpty {
                    let pairs = profile.envOverrides.sorted { $0.key < $1.key }
                    NVFlowLayout(spacing: 6, lineSpacing: 6) {
                        ForEach(pairs, id: \.key) { k, v in
                            StatusPill(text: "\(k)=\(v)", tone: .neutral)
                        }
                    }
                }
            }
        }
    }

    private func policyShortLabel(_ policy: MacOSGpuPolicy) -> String {
        switch policy {
        case .automatic: return l.t("Tự động", "Auto")
        case .preferNvidia: return l.t("Ưu tiên NVIDIA", "Prefer NVIDIA")
        case .avoidDiscrete: return l.t("Ưu tiên iGPU", "Avoid Discrete")
        }
    }

    private func nvkBadges(for profile: AppOverrideProfile) -> [String] {
        let pairs = try? viewModel.runtime(for: profile.effectiveNvkOptions).launchEnvironment(for: profile.effectiveBackend, options: profile.effectiveNvkOptions)
        return (pairs ?? []).compactMap { key, value in
            guard key.hasPrefix("NVK_") || key.hasPrefix("NVKZINK_") || key == "ZINK_DESCRIPTORS"
                    || key == "MESA_VK_ENABLE_SUBMIT_THREAD", !key.hasSuffix("_LIB") else { return nil }
            return "\(key)=\(value)"
        }
    }

    private func backendShortLabel(_ backend: AppGraphicsBackend) -> String {
        switch backend {
        case .systemDefault: return l.t("Mặc định macOS", "macOS Default")
        case .nativeVulkanNVK: return "Vulkan NVK"
        case .openglZink: return "OpenGL Zink"
        case .javaVulkanNVK: return "Java / LWJGL NVK"
        }
    }
}

private struct PolicyPickerMenu: View {
    let language: AppLanguage
    let selection: MacOSGpuPolicy
    let compact: Bool
    let onSelect: (MacOSGpuPolicy) -> Void

    private var l: L10n { L10n(language: language) }

    private func label(for policy: MacOSGpuPolicy) -> String {
        switch policy {
        case .automatic: return l.t("Tự động (macOS)", "Automatic (macOS)")
        case .preferNvidia: return l.t("Ưu tiên NVIDIA (Đặt 1 lần)", "Prefer NVIDIA (Set once)")
        case .avoidDiscrete: return l.t("Ưu tiên iGPU / Tránh GPU rời", "Prefer iGPU / Avoid Discrete")
        }
    }

    private func shortLabel(for policy: MacOSGpuPolicy) -> String {
        switch policy {
        case .automatic: return l.t("Mặc định", "Auto")
        case .preferNvidia: return l.t("Ưu tiên NVIDIA", "Prefer NVIDIA")
        case .avoidDiscrete: return l.t("Tránh GPU rời", "Avoid Discrete")
        }
    }

    var body: some View {
        Menu {
            ForEach(MacOSGpuPolicy.allCases) { option in
                Button {
                    onSelect(option)
                } label: {
                    if option == selection {
                        Label(label(for: option), systemImage: "checkmark")
                    } else {
                        Text(label(for: option))
                    }
                }
            }
        } label: {
            GlassMenuLabel(title: compact ? shortLabel(for: selection) : label(for: selection), width: compact ? 156 : 318)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
    }
}

private struct GPUMenu: View {
    @ObservedObject var viewModel: AppViewModel
    @Binding var selection: [GPUPreference]
    private var l: L10n { viewModel.l10n }
    private var devices: [LaunchGPU] { viewModel.launchGPUs }
    private var resolvedDevices: [LaunchGPU] {
        (try? LaunchGPU.resolveAll(selection, in: devices)) ?? []
    }

    private func title(_ gpu: LaunchGPU) -> String {
        let name = gpu.preference.name
        if devices.filter({ $0.preference.name == name }).count > 1 {
            if let bdf = gpu.preference.pciBdf {
                return "\(name) (\(bdf))"
            }
            return "\(name) · \(gpu.registryIDHex)"
        }
        return name
    }

    private var menuTitle: String {
        if selection.isEmpty {
            return l.t("Mặc định (không ép đích danh)", "Default (no exact pin)")
        }
        if !resolvedDevices.isEmpty {
            if resolvedDevices.count == 1 { return title(resolvedDevices[0]) }
            return l.t("\(resolvedDevices.count) GPU được chọn", "\(resolvedDevices.count) GPUs pinned")
        }
        return selection.count == 1
            ? selection[0].name
            : l.t("\(selection.count) GPU đã lưu", "\(selection.count) saved GPUs")
    }

    private var detail: String {
        if !resolvedDevices.isEmpty {
            return resolvedDevices.map { gpu in
                var fields: [String] = []
                if resolvedDevices.count > 1 { fields.append(title(gpu)) }
                fields.append(gpu.vramMiB.map { "VRAM \($0) MiB" }
                              ?? (gpu.unifiedMemory ? l.t("Bộ nhớ hợp nhất", "Unified memory") : l.t("Bộ nhớ riêng", "Dedicated memory")))
                if let bdf = gpu.preference.pciBdf { fields.append("PCI \(bdf)") }
                else if let pci = gpu.pciID { fields.append("PCI \(pci)") }
                fields.append(gpu.registryIDHex)
                if gpu.lowPower { fields.append(l.t("Tiết kiệm điện", "Low power")) }
                if gpu.removable { fields.append(l.t("Removable", "Removable")) }
                return fields.joined(separator: " · ")
            }.joined(separator: "  |  ")
        }
        if !selection.isEmpty {
            return l.t("GPU đã lưu không khả dụng. Chọn lại GPU hoặc đặt về mặc định.",
                       "Saved GPU unavailable. Choose another GPU or reset to default.")
        }
        if devices.isEmpty { return l.t("Không tìm thấy GPU Metal.", "No Metal GPU detected.") }
        if !devices.contains(where: \.verified) {
            return l.t("Không xác minh được bộ lọc GPU trên máy này.", "GPU filtering could not be verified on this Mac.")
        }
        if devices.count == 1 {
            return l.t("Metal chỉ nhận 1 GPU trên máy này. Khi gắn thêm GPU (iGPU/eGPU/đa card), bạn có thể ép đích danh từng card tại đây.",
                       "Metal detects 1 GPU on this Mac. On multi-GPU setups, you can pin specific cards here.")
        }
        return l.t("macOS và ứng dụng tự chọn GPU. Chọn 1 hoặc nhiều GPU cụ thể để bọc lót khi app bỏ qua chính sách mặc định.",
                   "macOS and the app choose the GPU. Pin one or more exact GPUs to override apps that ignore macOS defaults.")
    }

    var body: some View {
        let automatic = l.t("Mặc định (không ép đích danh)", "Default (no exact pin)")
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Label(l.t("Ép đích danh GPU (khi mở từ đây)", "Pin Exact GPU (when launched here)"), systemImage: "cpu")
                    .font(.system(size: 12, weight: .medium))
                Spacer()
                Menu {
                    Button {
                        selection = []
                    } label: {
                        if selection.isEmpty {
                            Label(automatic, systemImage: "checkmark")
                        } else {
                            Text(automatic)
                        }
                    }
                    Divider()
                    ForEach(devices) { device in
                        let enabled = (try? LaunchGPU.resolve(device.preference, in: devices)) != nil
                        let isSelected = selection.contains(where: { $0.matches(device.preference) })
                        Button {
                            if devices.count <= 2 {
                                selection = isSelected ? [] : [device.preference]
                            } else {
                                if isSelected {
                                    selection.removeAll { $0.matches(device.preference) }
                                } else {
                                    selection.append(device.preference)
                                }
                            }
                        } label: {
                            let labelText = title(device) + (enabled ? "" : l.t(" · Chưa xác minh", " · Unverified"))
                            if isSelected {
                                Label(labelText, systemImage: "checkmark")
                            } else {
                                Text(labelText)
                            }
                        }
                        .disabled(!enabled)
                    }
                } label: {
                    GlassMenuLabel(title: menuTitle, width: 318)
                }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
                .help(resolvedDevices.first?.preference.location ?? automatic)
            }
            Text(detail)
                .font(.caption)
                .foregroundStyle(!selection.isEmpty && resolvedDevices.isEmpty ? NVTheme.warning : NVTheme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

struct AddAppProfileSheet: View {
    @ObservedObject var viewModel: AppViewModel
    let editing: AppOverrideProfile?
    @Environment(\.dismiss) private var dismiss

    @State private var appName: String
    @State private var appPath: String
    @State private var bundleId: String
    @State private var macOSPolicy: MacOSGpuPolicy
    @State private var gpuTargets: [GPUPreference]
    @State private var backend: AppGraphicsBackend
    @State private var nvkOptions: NVKLaunchOptions
    @State private var javaPath: String
    @State private var flagsText: String
    @State private var passToChildren: Bool
    @State private var jvmVariable: JVMOptionsVariable
    @State private var installations: [JavaInstallation] = []
    @State private var invalidJavaPath = false
    @State private var overrides: [String: String]
    @State private var showAdvancedMetal = false
    @Namespace private var templateLens
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(viewModel: AppViewModel, editing: AppOverrideProfile? = nil) {
        self.viewModel = viewModel
        self.editing = editing
        _appName = State(initialValue: editing?.appName ?? "")
        _appPath = State(initialValue: editing?.appPath ?? "")
        _bundleId = State(initialValue: editing?.bundleId ?? "")
        let initialPolicy = editing.map {
            viewModel.effectivePolicy(forBundleId: $0.bundleId, fallback: $0.effectiveMacOSPolicy)
        } ?? .automatic
        _macOSPolicy = State(initialValue: initialPolicy)
        _gpuTargets = State(initialValue: editing?.effectiveGpuTargets ?? [])
        _backend = State(initialValue: editing?.effectiveBackend ?? .systemDefault)
        _nvkOptions = State(initialValue: editing?.effectiveNvkOptions ?? NVKLaunchOptions())
        _overrides = State(initialValue: editing?.envOverrides ?? [:])
        _javaPath = State(initialValue: editing?.javaPath ?? "")
        _flagsText = State(initialValue: LaunchText.launcherFlags(editing?.jvmArguments ?? []))
        _passToChildren = State(initialValue: editing?.passJVMFlagsToChildren ?? false)
        _jvmVariable = State(initialValue: editing?.jvmOptionsVariable ?? .javaOptions)
    }

    private var l: L10n { viewModel.l10n }
    private var rt: NVKRuntimeInfo { viewModel.runtime(for: nvkOptions) }
    private var backendSupported: Bool { viewModel.backendAvailable(backend, targets: gpuTargets, options: nvkOptions) }
    private var flags: [String]? { try? LaunchText.parseJVMFlags(flagsText) }
    private var isJar: Bool { appPath.lowercased().hasSuffix(".jar") }
    private var envDescriptors: [SettingDescriptor] {
        support?.descriptors.filter { $0.storage == .liveEnv && $0.effect == .relaunchApp } ?? []
    }
    private var support: DriverSupport? { viewModel.profileSupport(for: gpuTargets) }
    private var incompatible: [String] {
        overrides.compactMap { key, value in
            envDescriptors.contains { $0.key == key && $0.accepts(value) } ? nil : key
        }.sorted()
    }
    private var templates: [(id: String, titleVI: String, titleEN: String, env: [String: String])] {
        AppProfileStore.quickTemplates.filter { template in
            template.env.allSatisfy { key, value in
                envDescriptors.contains { $0.key == key && $0.accepts(value) }
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(editing == nil
                         ? l.t("Tạo cấu hình ứng dụng", "New Application Profile")
                         : l.t("Chỉnh sửa cấu hình ứng dụng", "Edit Application Profile"))
                        .font(.system(size: 16, weight: .semibold, design: .rounded))
                    Text(l.t("Thoát ứng dụng trước khi mở lại để chính sách GPU mới có hiệu lực.",
                             "Quit the app before relaunching for the new GPU settings to take effect."))
                        .font(.system(size: 11.5))
                        .foregroundStyle(NVTheme.textSecondary)
                }
                Spacer()
                Button {
                    pickApplication()
                } label: {
                    Label(l.t("Chọn .app / .jar…", "Browse .app / .jar…"), systemImage: "folder.badge.plus")
                }
                .buttonStyle(NVActionStyle(compact: true))
            }

            ScrollView {
                profileSettings
                    .padding(.trailing, 8)
            }
            .frame(minHeight: 270, idealHeight: 460, maxHeight: 520)
            .task { installations = await JavaInstallation.discover() }
            .task(id: javaPath) {
                let path = javaPath
                if path.isEmpty { invalidJavaPath = false; return }
                let resolved = await AppProfileStore.resolveJavaExecutable(customPath: path)
                guard !Task.isCancelled else { return }
                invalidJavaPath = resolved == nil
            }

            HStack {
                Button(l.t("Hủy", "Cancel")) {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)

                Spacer()

                Button {
                    let profile = AppOverrideProfile(
                        id: editing?.id ?? UUID(),
                        appName: appName,
                        appPath: appPath,
                        bundleId: bundleId,
                        envOverrides: overrides,
                        gpuTargets: gpuTargets,
                        macOSPolicy: (isJar || bundleId.isEmpty) ? nil : macOSPolicy,
                        graphicsBackend: backend == .systemDefault ? nil : backend,
                        nvkOptions: backend == .systemDefault ? nil : nvkOptions,
                        javaPath: javaPath, jvmArguments: flags, passJVMFlagsToChildren: isJar && passToChildren,
                        jvmOptionsVariable: jvmVariable == .javaOptions ? nil : jvmVariable
                    )
                    let ok = editing == nil
                        ? viewModel.addAppProfile(profile)
                        : viewModel.updateAppProfile(profile)
                    if ok { dismiss() }
                } label: {
                    Text(editing == nil ? l.t("Lưu cấu hình", "Save Profile") : l.t("Cập nhật", "Update Profile"))
                }
                .buttonStyle(NVActionStyle(prominent: true))
                .disabled(appPath.isEmpty || support == nil || !incompatible.isEmpty || !backendSupported || flags == nil || invalidJavaPath)
            }
        }
        .padding(20)
        .frame(width: 640)
        .background(NVTheme.sidebarBg)
        .preferredColorScheme(.dark)
    }

    private var profileSettings: some View {
        VStack(alignment: .leading, spacing: 14) {
            if !appPath.isEmpty {
                HStack(spacing: 10) {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: appPath))
                        .resizable()
                        .frame(width: 28, height: 28)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(appName)
                            .font(.system(size: 13, weight: .semibold))
                        Text(bundleId.isEmpty ? appPath : "\(bundleId) · \(appPath)")
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(NVTheme.textTertiary)
                            .lineLimit(1)
                    }
                    Spacer()
                }
                .padding(10)
                .background(NVTheme.surface, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }

            if !isJar && !bundleId.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Label(l.t("Mặc định macOS (Dock / Spotlight)", "macOS Default (Dock & Spotlight)"), systemImage: "pin")
                            .font(.system(size: 12, weight: .medium))
                        Spacer()
                        PolicyPickerMenu(language: viewModel.language, selection: macOSPolicy, compact: false) { chosen in
                            macOSPolicy = chosen
                        }
                    }
                    Text(l.t("Đặt 1 lần, tự nhớ khi mở từ Dock hoặc Spotlight mà không cần mở lại NVControl.",
                             "Set once — automatically remembered from Dock & Spotlight without reopening NVControl."))
                        .font(.caption).foregroundStyle(NVTheme.textSecondary)
                }
            }

            GPUMenu(viewModel: viewModel, selection: $gpuTargets)
            Text(l.t("Bọc lót cho app tự bỏ qua mặc định macOS hoặc máy nhiều GPU. Chỉ áp dụng cho tiến trình Metal mở từ đây; XPC chạy riêng bởi hệ thống (WebKit.GPU, VTDecoderXPCService) không kế thừa biến môi trường.",
                     "Fallback for apps ignoring macOS defaults or multi-GPU systems. Applies to Metal when launched here; launchd-spawned XPC helpers (WebKit.GPU, VTDecoderXPCService) do not inherit app env vars."))
                .font(.caption).foregroundStyle(NVTheme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)

            runtimeSelection
            if rt.supportsAnyAlternativeBackend || backend != .systemDefault {
                let choices: [AppGraphicsBackend] = {
                    var list = rt.availableBackends
                    if !list.contains(backend) { list.append(backend) }
                    return list
                }()
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Label(l.t("Backend đồ họa", "Graphics Backend"), systemImage: "bolt.shield")
                            .font(.system(size: 12, weight: .medium))
                        Spacer()
                        Menu {
                            ForEach(choices) { option in
                                let ok = viewModel.backendAvailable(option, targets: gpuTargets, options: nvkOptions)
                                Button(backendLabel(option) + (ok ? "" : l.t(" · Không hỗ trợ trên máy này", " · Unsupported here"))) {
                                    backend = option
                                }
                                .disabled(!ok)
                            }
                        } label: {
                            GlassMenuLabel(title: backendLabel(backend), width: 318)
                        }
                        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
                    }

                    if !backendSupported {
                        Text(l.t("Backend này chưa sẵn sàng trên máy hiện tại. Hãy chọn Mặc định macOS.",
                                 "This backend is not available on this Mac. Choose macOS Default."))
                            .font(.caption).foregroundStyle(NVTheme.warning)
                    } else if backend != .systemDefault {
                        NVFlowLayout(spacing: 10, lineSpacing: 8) {
                            if rt.supportsVramSpill {
                                Toggle("VRAM Spill", isOn: $nvkOptions.vramSpill)
                                    .toggleStyle(.checkbox)
                            }
                            if rt.wsiSupportedKeys.contains("NVK_HUD") {
                                Toggle("NVK HUD", isOn: $nvkOptions.hud)
                                    .toggleStyle(.checkbox)
                            }
                            if rt.wsiSupportedKeys.contains("NVK_MAILBOX") {
                                Toggle("WSI Mailbox", isOn: $nvkOptions.mailbox)
                                    .toggleStyle(.checkbox)
                            }
                            if nvkOptions.mailbox && rt.wsiSupportedKeys.contains("NVK_MAILBOX_VSYNC") {
                                Toggle("Mailbox VSync", isOn: $nvkOptions.mailboxVsync)
                                    .toggleStyle(.checkbox)
                            }
                            if backend == .openglZink {
                                if rt.zinkSupportedKeys.contains("NVKZINK_GLTHREAD") {
                                    Toggle("Zink GLThread", isOn: $nvkOptions.glThread)
                                        .toggleStyle(.checkbox)
                                }
                                if rt.zinkSupportedKeys.isSuperset(of: ["NVKZINK_GLTHREAD", "NVKZINK_ASYNC_SWAP"]) {
                                    Toggle("Zink async swap", isOn: $nvkOptions.zinkAsyncSwap)
                                        .toggleStyle(.checkbox)
                                        .disabled(!nvkOptions.glThread)
                                        .help(l.t("Đưa lệnh đổi khung hình sang GLThread. Nên tắt nếu game bị văng khi đổi kích thước cửa sổ.",
                                                  "Queue swaps on GLThread. Leave off if resizing a window causes crashes."))
                                }
                                if rt.supportsZinkNoError {
                                    Toggle("Zink No-Error", isOn: $nvkOptions.zinkNoError)
                                        .toggleStyle(.checkbox)
                                        .help(l.t("Bỏ kiểm tra lỗi OpenGL mỗi lệnh vẽ để giảm tải CPU (tắt nếu mod/app cần glGetError).",
                                                  "Skip per-draw OpenGL error validation to reduce CPU overhead (disable if a mod relies on glGetError)."))
                                }
                                if rt.supportsZinkDescriptorBuffer {
                                    Toggle("Zink descriptor buffer", isOn: $nvkOptions.zinkDescriptorBuffer)
                                        .toggleStyle(.checkbox)
                                        .help(l.t("Tắt nếu game bị mất hình hoặc thiếu chi tiết.",
                                                  "Disable if the game shows missing geometry."))
                                }
                            }
                            if rt.supportsAsyncSubmitThread {
                                Toggle(l.t("Vulkan Async Submit", "Vulkan Async Submit"), isOn: $nvkOptions.asyncSubmitThread)
                                    .toggleStyle(.checkbox)
                                    .help(l.t("Đẩy lệnh nộp Vulkan sang luồng riêng (MESA_VK_ENABLE_SUBMIT_THREAD=1) để giảm giật khung hình khi nhiều draw call.",
                                              "Offload Vulkan queue submission to a background thread (MESA_VK_ENABLE_SUBMIT_THREAD=1) to smooth heavy frame-time spikes."))
                            }
                        }
                        .font(.system(size: 11.5))
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(NVTheme.surface, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                }
            }

            if !appPath.isEmpty { javaSettings }

            if !incompatible.isEmpty {
                HStack {
                    Text(l.t("Không tương thích", "Incompatible") + " · " + incompatible.joined(separator: ", "))
                        .font(.caption).foregroundStyle(NVTheme.warning).lineLimit(2)
                    Spacer()
                    Button(l.t("Bỏ các mục này", "Remove these")) {
                        for key in incompatible { overrides.removeValue(forKey: key) }
                    }.buttonStyle(NVActionStyle(compact: true))
                }
            }
            if !envDescriptors.isEmpty {
                let metalOpen = showAdvancedMetal || !overrides.isEmpty
                VStack(alignment: .leading, spacing: 8) {
                    Button {
                        withAnimation(.easeInOut(duration: 0.18)) {
                            showAdvancedMetal.toggle()
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: metalOpen ? "chevron.down" : "chevron.right")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(NVTheme.textTertiary)
                                .frame(width: 12)
                            Text(l.t("Tinh chỉnh Metal nâng cao", "Advanced Metal overrides")
                                 + (overrides.isEmpty ? "" : " (\(overrides.count))"))
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(NVTheme.textSecondary)
                            Spacer()
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disableFocusRingIfAvailable()

                    if metalOpen {
                        if !templates.isEmpty {
                            NVFlowLayout(spacing: 6, lineSpacing: 6) {
                                ForEach(templates, id: \.id) { tpl in
                                    let active = overrides == tpl.env
                                    Button {
                                        overrides = tpl.env
                                    } label: {
                                        Text(l.t(tpl.titleVI, tpl.titleEN))
                                            .font(.system(size: 11, weight: .medium))
                                            .foregroundStyle(active ? NVTheme.textPrimary : NVTheme.textSecondary)
                                            .padding(.horizontal, 10)
                                            .padding(.vertical, 6)
                                            .background {
                                                if active {
                                                    NVSelectionGlass(corner: 15)
                                                        .matchedGeometryEffect(id: "template", in: templateLens)
                                                } else {
                                                    RoundedRectangle(cornerRadius: 15).fill(NVTheme.surface)
                                                        .overlay { RoundedRectangle(cornerRadius: 15).strokeBorder(NVTheme.hairline) }
                                                }
                                            }
                                    }
                                    .buttonStyle(NVTileStyle(corner: 16))
                                    .accessibilityAddTraits(active ? .isSelected : [])
                                }
                            }
                            .animation(reduceMotion ? nil : .spring(duration: 0.33, bounce: 0.12), value: overrides)
                        }
                        LazyVStack(spacing: 6) {
                            ForEach(envDescriptors) { desc in
                                HStack {
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(l.t(desc.titleVI, desc.titleEN))
                                            .font(.system(size: 12, weight: .medium))
                                            .foregroundStyle(NVTheme.textPrimary)
                                        Text(desc.key)
                                            .font(.system(size: 10, design: .monospaced))
                                            .foregroundStyle(NVTheme.textTertiary)
                                    }
                                    Spacer()
                                    SettingControl(setting: desc, language: viewModel.language,
                                                   inherited: l.t("Mặc định", "Default"),
                                                   value: Binding(get: { overrides[desc.key] },
                                                                  set: { overrides[desc.key] = $0 }))
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .background(NVTheme.surface, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                            }
                        }
                    }
                }
            }
        }
    }

    private var runtimeSelection: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Label("NVK runtime", systemImage: "folder").font(.system(size: 12, weight: .medium))
                Spacer()
                if nvkOptions.runtimeDirectory != nil {
                    Button(l.t("Tự động", "Automatic")) { nvkOptions.runtimeDirectory = nil }
                }
                Button(l.t("Chọn thư mục NVK…", "Select NVK folder…")) {
                    let panel = NSOpenPanel()
                    panel.canChooseFiles = false
                    panel.canChooseDirectories = true
                    if panel.runModal() == .OK, let url = panel.url {
                        nvkOptions.runtimeDirectory = url.standardizedFileURL.resolvingSymlinksInPath().path
                    }
                }
            }
            if let path = nvkOptions.runtimeDirectory {
                Text(path).font(.caption.monospaced()).lineLimit(2).textSelection(.enabled)
                if !rt.supportsAnyAlternativeBackend {
                    Text(l.t("Thư mục này chưa có backend khả dụng.", "No available backend in this folder."))
                        .font(.caption).foregroundStyle(NVTheme.warning)
                }
            }
        }
        .task(id: nvkOptions.runtimeDirectory) {
            if let directory = nvkOptions.runtimeDirectory {
                await viewModel.refreshProfileRuntime(directory)
            }
        }
    }

    private var javaSettings: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("Java / JVM", systemImage: "terminal").font(.headline)
                Spacer()
                Menu(l.t("Chọn Java", "Select Java")) {
                    Button(l.t("Tự động", "Automatic")) { javaPath = "" }
                    ForEach(installations) { java in
                        Button("Java \(java.version ?? "") · \(java.id)") { javaPath = java.id }
                    }
                    Divider()
                    Button(l.t("Chọn bin/java hoặc thư mục JDK…", "Browse for bin/java or JDK…")) {
                        let panel = NSOpenPanel()
                        panel.canChooseFiles = true
                        panel.canChooseDirectories = true
                        panel.treatsFilePackagesAsDirectories = true
                        if panel.runModal() == .OK, let path = panel.url?.path { javaPath = path }
                    }
                }.fixedSize()
            }
            if !javaPath.isEmpty {
                Text(javaPath).font(.caption.monospaced()).lineLimit(2).textSelection(.enabled)
                if invalidJavaPath {
                    Text(l.t("Không tìm thấy bin/java hợp lệ. Chọn lại JDK hoặc dùng Tự động.",
                             "No usable bin/java here. Select a JDK or choose Automatic."))
                        .font(.caption).foregroundStyle(NVTheme.warning)
                }
            } else if isJar {
                if let detected = installations.first {
                    Text("Java \(detected.version ?? "") · \(detected.id)")
                        .lineLimit(2).font(.caption.monospaced()).foregroundStyle(NVTheme.textSecondary)
                } else {
                    Text(l.t("Zink cần tệp bin/java của JDK.", "Zink requires a JDK’s bin/java."))
                        .font(.caption).foregroundStyle(NVTheme.warning)
                }
            }
            TextField(l.t("Cờ JVM bổ sung", "Additional JVM flags"), text: $flagsText, axis: .vertical)
                .lineLimit(1...4).font(.system(.body, design: .monospaced))
                .textFieldStyle(.roundedBorder)
            if flags == nil {
                Text(l.t("Mỗi cờ bắt đầu bằng dấu gạch ngang. Kiểm tra dấu nháy và bỏ -jar.",
                         "Start each flag with a dash. Check quotes and omit -jar."))
                    .foregroundStyle(NVTheme.warning).font(.caption)
            } else {
                Text(l.t("Ví dụ  -XX:+UseG1GC  -Dname=\"My Game\". Dùng dạng --key=value.",
                         "Example  -XX:+UseG1GC  -Dname=\"My Game\". Use --key=value."))
                    .font(.caption).foregroundStyle(NVTheme.textSecondary)
            }
            if isJar {
                Toggle(l.t("Truyền cờ qua môi trường cho JVM con của launcher",
                           "Pass flags through the environment for child JVMs"), isOn: $passToChildren)
                    .toggleStyle(.checkbox)
            }
            if !isJar || passToChildren {
                Picker(l.t("Biến truyền cờ JVM", "JVM options variable"), selection: $jvmVariable) {
                    ForEach(JVMOptionsVariable.allCases, id: \.self) { variable in
                        Text(variable.rawValue).tag(variable)
                    }
                }
                Text(l.t("Nếu launcher xóa _JAVA_OPTIONS, hãy thử JAVA_TOOL_OPTIONS. JVM con có thể dùng cấu hình Java riêng.",
                         "If the launcher clears _JAVA_OPTIONS, try JAVA_TOOL_OPTIONS. Child JVMs may use their own Java settings."))
                    .font(.caption).foregroundStyle(NVTheme.textSecondary)
            }
        }
        .padding(12)
        .background(NVTheme.surface, in: RoundedRectangle(cornerRadius: 8))
    }

    private func backendLabel(_ option: AppGraphicsBackend) -> String {
        switch option {
        case .systemDefault: return l.t("Mặc định macOS (Metal)", "macOS Default (Metal)")
        case .nativeVulkanNVK: return l.t("Native Vulkan (Mesa NVK)", "Native Vulkan (Mesa NVK)")
        case .openglZink: return l.t("OpenGL Zink (→ NVK)", "OpenGL Zink (→ NVK)")
        case .javaVulkanNVK: return l.t("Java / LWJGL Vulkan (NVK)", "Java / LWJGL Vulkan (NVK)")
        }
    }

    private func pickApplication() {
        let panel = NSOpenPanel()
        var types: [UTType] = [.applicationBundle]
        if let jarType = UTType(filenameExtension: "jar") {
            types.append(jarType)
        }
        panel.allowedContentTypes = types
        panel.allowsMultipleSelection = false
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        appPath = url.path
        appName = url.deletingPathExtension().lastPathComponent
        let pickedJar = url.pathExtension.lowercased() == "jar"
        bundleId = pickedJar ? "" : (Bundle(url: url)?.bundleIdentifier ?? "")
        if !pickedJar && !bundleId.isEmpty {
            macOSPolicy = viewModel.effectivePolicy(forBundleId: bundleId)
        } else {
            macOSPolicy = .automatic
        }
    }
}
