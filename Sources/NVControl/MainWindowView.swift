import AppKit
import NVControlCore
import SwiftUI

struct MainWindowView: View {
    @ObservedObject var viewModel: AppViewModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 0) {
            Sidebar(viewModel: viewModel)
                .frame(width: 218)
                .padding(.leading, 12)
                .padding(.top, 6)
                .padding(.bottom, 12)

            VStack(spacing: 0) {
                WorkspaceHeader(viewModel: viewModel)
                    .padding(.horizontal, 22)
                    .padding(.top, 8)
                    .padding(.bottom, 12)
                WorkspacePage(viewModel: viewModel)
            }
            .overlay(alignment: .bottom) {
                if let banner = viewModel.statusBanner {
                    bannerView(banner.text, isError: banner.isError)
                        .transition(reduceMotion ? .identity : .move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(reduceMotion ? nil : .smooth(duration: 0.22), value: viewModel.statusBanner != nil)
        }
        // Only the window backdrop extends beneath the title bar. AppKit
        // reserves the full top inset for the window controls and dragging.
        .background {
            LinearGradient(
                colors: [NVTheme.sidebarBg, NVTheme.canvasBg, .black],
                startPoint: .topLeading, endPoint: .bottomTrailing
            )
            .ignoresSafeArea()
        }
        .foregroundStyle(NVTheme.textPrimary)
        .preferredColorScheme(.dark)
        .disableFocusRingIfAvailable()
        .sheet(isPresented: $viewModel.showReviewSheet) {
            ReviewApplySheet(viewModel: viewModel)
        }
    }

    private func bannerView(_ text: String, isError: Bool) -> some View {
        HStack(spacing: 10) {
            Image(systemName: isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .foregroundStyle(isError ? NVTheme.danger : NVTheme.accent)
            Text(text).font(.system(size: 12.5, weight: .medium))
            Spacer(minLength: 6)
            Button {
                viewModel.statusBanner = nil
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 15))
                    .foregroundStyle(NVTheme.textSecondary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(viewModel.l10n.t("Đóng", "Dismiss"))
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background {
            NVActionBackground(corner: 18)
        }
        .padding(.horizontal, 22)
        .padding(.bottom, 16)
    }
}

private struct Sidebar: View {
    @ObservedObject var viewModel: AppViewModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var solid
    @State private var hovered: SidebarTab?
    private let rowHeight: CGFloat = 40
    private let rowSpacing: CGFloat = 4

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                NVEmblem(size: 44)

                VStack(alignment: .leading, spacing: 1) {
                    Text("NVControl")
                        .font(.system(size: 17, weight: .semibold))
                    Text("NVDriver")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(NVTheme.textSecondary)
                }
            }
            .padding(.horizontal, 12)
            .padding(.top, 12)
            .padding(.bottom, 17)

            VStack(spacing: rowSpacing) {
                ForEach(SidebarTab.allCases) { tab in
                    row(tab)
                }
            }
            .background(alignment: .top) {
                // Move a single glass lens, keeping both the buttons and the
                // backdrop stable when the user moves quickly between tabs.
                let index = SidebarTab.allCases.firstIndex(of: viewModel.selectedTab) ?? 0
                NVSelectionGlass()
                    .frame(height: rowHeight)
                    .offset(y: CGFloat(index) * (rowHeight + rowSpacing))
                    .animation(reduceMotion ? nil : .smooth(duration: 0.23), value: index)
                    .allowsHitTesting(false)
            }
            .padding(.horizontal, 10)

            Spacer(minLength: 12)

            SidebarTelemetry(viewModel: viewModel)
                .padding(.horizontal, 12)
                .padding(.bottom, 14)

            HStack {
                GlassSegments(
                    label: viewModel.l10n.t("Ngôn ngữ", "Language"),
                    options: AppLanguage.allCases.map { ($0.rawValue, $0.shortLabel) },
                    selection: Binding(
                        get: { viewModel.language.rawValue },
                        set: { if let lang = AppLanguage(rawValue: $0) { viewModel.language = lang } }
                    )
                )
                Spacer()
                Text("v\(AppViewModel.appVersion)")
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(NVTheme.textTertiary)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 16)
        }
        .background {
            let shape = RoundedRectangle(cornerRadius: 24, style: .continuous)
            shape.fill(NVTheme.sidebarBg.opacity(solid ? 1 : 0.82))
                .overlay {
                    shape.fill(LinearGradient(
                        colors: [.white.opacity(0.041), .clear, .white.opacity(0.009)],
                        startPoint: .topLeading, endPoint: .bottomTrailing
                    ))
                }

        }
    }

    private func row(_ tab: SidebarTab) -> some View {
        let selected = viewModel.selectedTab == tab
        return Button {
            if !selected { viewModel.selectedTab = tab }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: tab.icon)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(selected ? NVTheme.accent : NVTheme.info.opacity(0.76))
                    .frame(width: 20)
                Text(viewModel.l10n.tabTitle(tab))
                    .font(.system(size: 13, weight: selected ? .semibold : .medium))
                    .foregroundStyle(selected || hovered == tab ? NVTheme.textPrimary : NVTheme.textSecondary)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 13)
            .frame(height: rowHeight)
            .background(Color.white.opacity(!selected && hovered == tab ? 0.055 : 0), in: RoundedRectangle(cornerRadius: 14))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disableFocusRingIfAvailable()
        .accessibilityAddTraits(selected ? .isSelected : [])
        .onHover { inside in
            if inside { hovered = tab }
            else if hovered == tab { hovered = nil }
        }
    }
}

// Keep sensor dependencies here so a new sample never rebuilds navigation.
private struct SidebarTelemetry: View {
    @ObservedObject var viewModel: AppViewModel

    var body: some View {
        let gpu = viewModel.gpuInfo
        let tel = viewModel.telemetry
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Circle()
                    .fill(gpu.driverDetected ? NVTheme.accent : NVTheme.warning)
                    .frame(width: 6, height: 6)
                Text(gpu.shortName)
                    .font(.system(size: 11.5, weight: .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.84)
                    .help(gpu.chipName)
                Spacer(minLength: 0)
                if let state = tel.pstateLabel {
                    Text(state)
                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                        .foregroundStyle(NVTheme.textSecondary)
                }
            }
            HStack {
                Label(tel.temperatureC.map { String(format: "%.0f °C", $0) } ?? "—", systemImage: "thermometer.medium")
                Spacer()
                Label(tel.totalPowerW.map { String(format: "%.1f W", $0) } ?? "—", systemImage: "bolt.fill")
            }
            .font(.system(size: 11.5, weight: .medium, design: .rounded).monospacedDigit())
            .foregroundStyle(NVTheme.textSecondary)
            HStack {
                Text("GPU \(tel.gpuUtilPct.map { "\($0)%" } ?? "—")")
                Spacer()
                Text("NVDEC \(tel.nvdecUtilPct.map { "\($0)%" } ?? "—")")
            }
            .font(.system(size: 10.5, design: .monospaced))
            .foregroundStyle(NVTheme.textSecondary)
        }
        .padding(12)
        .background(.black.opacity(0.17), in: RoundedRectangle(cornerRadius: 14))
        .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(NVTheme.hairline) }
    }
}

private struct WorkspaceHeader: View {
    @ObservedObject var viewModel: AppViewModel
    private var l: L10n { viewModel.l10n }

    var body: some View {
        let count = viewModel.pendingChanges.count
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(l.tabTitle(viewModel.selectedTab))
                    .font(.system(size: 22, weight: .bold))
                    .accessibilityAddTraits(.isHeader)
                Text(l.tabSubtitle(viewModel.selectedTab))
                    .font(.system(size: 12))
                    .foregroundStyle(NVTheme.textSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.86)
            }
            Spacer(minLength: 6)
            if viewModel.isPageLoading && viewModel.selectedTab != .overview {
                ProgressView()
                    .controlSize(.small)
                    .accessibilityLabel(l.t("Đang tải dữ liệu", "Loading data"))
            }
            if count > 0 {
                Button {
                    viewModel.openReview()
                } label: {
                    Label(l.t("Áp dụng (\(count))", "Apply (\(count))"), systemImage: "checkmark.circle.fill")
                }
                .buttonStyle(NVActionStyle(prominent: true))
                .disabled(viewModel.isPageLoading || viewModel.readingConfiguration || viewModel.isApplying)
            }
        }
    }
}

private struct WorkspacePage: View {
    @ObservedObject var viewModel: AppViewModel
    @State private var recent: Set<SidebarTab> = []

    var body: some View {
        let active = viewModel.selectedTab
        ZStack {
            ForEach(SidebarTab.allCases) { tab in
                if tab == active || recent.contains(tab) {
                    WorkspaceTab(viewModel: viewModel, tab: tab, active: active == tab)
                        .opacity(tab == active ? 1 : 0)
                        .allowsHitTesting(tab == active)
                        .accessibilityHidden(tab != active)
                }
            }
        }
        // Keep a bounded working set during a burst of navigation. Reclaim
        // hidden SwiftUI trees after a pause or when the window is occluded.
        .task(id: active) {
            guard viewModel.isMainWindowVisible else { return }
            recent.insert(active)
            do { try await Task.sleep(for: .seconds(18), tolerance: .seconds(1)) }
            catch { return }
            recent = [active]
        }
        .onChange(of: viewModel.isMainWindowVisible) { visible in
            if !visible { recent = [active] }
        }
    }
}

private struct WorkspaceTab: View {
    @ObservedObject var viewModel: AppViewModel
    let tab: SidebarTab
    let active: Bool
    @State private var entered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { workspace in
            ScrollViewReader { proxy in
                ScrollView {
                    Color.clear.frame(height: 0).id(tab)
                    // The native non-overlay scrollbar fits in the trailing gutter.
                    page(tab)
                        .disabled(active && tab != .overview && (viewModel.isPageLoading || viewModel.isApplying))
                        .frame(width: max(1, workspace.size.width - 44), alignment: .topLeading)
                        .padding(.leading, 22)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.top, 3)
                        .padding(.bottom, viewModel.statusBanner == nil ? 16 : 76)
                }
                // Apply only a transform and opacity to the incoming scroll view.
                // A newly mounted tab follows the same path as a cached tab.
                .offset(y: entered || reduceMotion ? 0 : (viewModel.navigationForwards ? 7 : -7))
                .opacity(entered || reduceMotion ? 1 : 0.72)
                .onAppear { entered = active }
                .onChange(of: active) { show in
                    if show { proxy.scrollTo(tab, anchor: .top) }
                    withAnimation(show && !reduceMotion ? .easeOut(duration: 0.25) : nil) {
                        entered = show
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func page(_ tab: SidebarTab) -> some View {
        switch tab {
        case .overview: DashboardView(viewModel: viewModel)
        case .performance: PerformanceView(viewModel: viewModel)
        case .display: DisplayView(viewModel: viewModel)
        case .apps: ProgramsView(viewModel: viewModel)
        case .system: SystemView(viewModel: viewModel)
        }
    }
}

struct ReviewApplySheet: View {
    @ObservedObject var viewModel: AppViewModel
    private var l: L10n { viewModel.l10n }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(l.t("Xem lại & Áp dụng thay đổi", "Review & Apply Changes"))
                        .font(.system(size: 16, weight: .semibold, design: .rounded))
                    Text(l.t("Sao lưu trước khi ghi, giữ nguyên các tùy chọn khác của OpenCore.",
                             "Backs up the current settings and preserves other OpenCore options."))
                        .font(.system(size: 11.5))
                        .foregroundStyle(NVTheme.textSecondary)
                }
                Spacer()
                if viewModel.hasPendingBootChanges {
                    StatusPill(text: l.t("Cần mật khẩu Admin + Reboot", "Admin + Reboot"), tone: .warning, icon: "lock.fill")
                } else {
                    StatusPill(text: l.t("Mở lại ứng dụng", "Relaunch apps"), tone: .positive, icon: "bolt.fill")
                }
            }

            ScrollView {
                VStack(spacing: 8) {
                    ForEach(viewModel.pendingChanges) { ch in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(ch.key)
                                    .font(.system(size: 12, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(NVTheme.textPrimary)
                                Text(ch.storage == .liveEnv ? (ch.newValue == nil ? "launchctl unsetenv" : "launchctl setenv") : "nvram boot-args")
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(NVTheme.textTertiary)
                            }
                            Spacer()
                            Text(ch.oldValue ?? l.t("(mặc định)", "(default)"))
                                .font(.system(size: 11.5, design: .monospaced))
                                .foregroundStyle(NVTheme.textSecondary)
                            Image(systemName: "arrow.right")
                                .font(.system(size: 10))
                                .foregroundStyle(NVTheme.textTertiary)
                            Text(ch.newValue ?? l.t("(mặc định)", "(default)"))
                                .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                                .foregroundStyle(NVTheme.accent)
                        }
                        .padding(10)
                        .background(NVTheme.surface, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                }
            }
            .frame(maxHeight: 260)

            if viewModel.hasPendingEnvChanges {
                if !viewModel.loginChanges.isEmpty && viewModel.configuration.loginValues != nil {
                    let title = l.t("Nạp lại các thay đổi Metal khi đăng nhập", "Reload these Metal changes at login")
                    HStack {
                        Text(title).font(.system(size: 12))
                        Spacer()
                        Toggle(title, isOn: $viewModel.persistEnvWithLaunchAgent)
                            .toggleStyle(GlassSwitch())
                    }
                }
                if viewModel.pendingChanges.contains(where: { viewModel.configuration.otherLoginKeys.contains($0.key) }) {
                    Text(l.t("Một LaunchAgent khác đặt lại một số biến khi đăng nhập. Thay đổi các biến đó chỉ áp dụng cho phiên này.",
                             "Another login agent sets some of these variables. Those changes apply only to this session."))
                        .font(.caption).foregroundStyle(NVTheme.warning)
                }
                if viewModel.configuration.loginValues == nil {
                    Text(l.t("Không đọc được tác vụ đăng nhập. Chỉ áp dụng cho phiên này.",
                             "Login task unavailable. Changes apply only to this session."))
                        .font(.caption).foregroundStyle(NVTheme.warning)
                }
            }
            if viewModel.hasPendingBootChanges {
                let preview = ConfigEngine.updatingBootArgs(viewModel.rawBootArgs, changes: viewModel.pendingChanges)
                VStack(alignment: .leading, spacing: 4) {
                    Text(l.t("Xem trước nvram boot-args", "Preview nvram boot-args"))
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(NVTheme.textSecondary)
                    Text(preview.isEmpty ? "(empty)" : preview)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(NVTheme.textPrimary)
                        .textSelection(.enabled)
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(NVTheme.canvasBg, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                }
            }

            HStack {
                Button(l.t("Hủy thay đổi", "Discard")) {
                    viewModel.discardDraftChanges()
                    viewModel.showReviewSheet = false
                }
                .buttonStyle(.plain)
                .foregroundStyle(NVTheme.danger)

                Spacer()

                Button(l.t("Đóng", "Cancel")) {
                    viewModel.showReviewSheet = false
                }
                .keyboardShortcut(.cancelAction)

                Button {
                    Task { await viewModel.commitPendingChanges() }
                } label: {
                    Text(viewModel.isApplying ? l.t("Đang lưu…", "Applying…") : l.t("Xác nhận áp dụng", "Confirm & Apply"))
                }
                .buttonStyle(NVActionStyle(prominent: true))
                .disabled(viewModel.isApplying)
            }
        }
        .disabled(viewModel.isApplying)
        .interactiveDismissDisabled(viewModel.isApplying)
        .padding(20)
        .frame(width: 560)
        .background(NVTheme.sidebarBg)
        .preferredColorScheme(.dark)
    }
}
