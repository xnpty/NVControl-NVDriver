import NVControlCore
import SwiftUI

struct PerformanceView: View {
    @ObservedObject var viewModel: AppViewModel
    @State private var confirmClearCache = false
    @State private var swipeOffset: CGFloat = 0
    @State private var forwards = true
    @State private var searchText = ""
    @State private var showAdvanced = false
    private var l: L10n { viewModel.l10n }
    private var config: DriverConfiguration { viewModel.configuration }
    private var groups: [SettingGroup] {
        SettingGroup.allCases.filter { viewModel.settingsByGroup[$0] != nil }
    }
    private var group: SettingGroup { viewModel.selectedSettingsGroup }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if groups.isEmpty {
                if viewModel.isPageLoading {
                    Text(l.t("Đang đọc cấu hình của máy…", "Reading settings on this Mac…"))
                        .foregroundStyle(NVTheme.textSecondary)
                        .padding()
                } else {
                    VStack(spacing: 8) {
                        Label(l.t("Chưa xác minh được tùy chọn", "No verified settings"), systemImage: "slider.horizontal.3")
                            .font(.headline)
                        Text(viewModel.gpuInfo.driverDetected
                            ? l.t("Không thể đối chiếu bản driver đang chạy với tệp trên máy. Các tùy chọn ghi đã được ẩn.",
                                  "The installed driver could not be matched to the running version. Editing is unavailable.")
                            : l.t("Không phát hiện NVDriver trên máy này.", "NVDriver is not active on this Mac."))
                            .foregroundStyle(NVTheme.textSecondary)
                    }
                    .padding(.top, 70)
                }
            } else {
                deviceHeader
                if groups.count > 1 {
                    GlassSegments(
                        label: l.t("Nhóm tùy chọn", "Settings group"),
                        options: groups.map { ($0.rawValue, groupName($0)) },
                        selection: Binding(get: { group.rawValue }, set: { raw in
                            if let category = SettingGroup(rawValue: raw) { selectGroup(category) }
                        }),
                        expanded: true, swipeOffset: $swipeOffset
                    )
                }
                let allItems = viewModel.settingsByGroup[group] ?? []
                let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
                let items = query.isEmpty ? allItems : allItems.filter { desc in
                    desc.key.localizedCaseInsensitiveContains(query)
                        || desc.titleVI.localizedCaseInsensitiveContains(query)
                        || desc.titleEN.localizedCaseInsensitiveContains(query)
                        || desc.subtitleVI.localizedCaseInsensitiveContains(query)
                        || desc.subtitleEN.localizedCaseInsensitiveContains(query)
                }
                let editable = config.editableKeys
                let runningBoot = group == .kernel ? config.runningBoot : [:]
                let basicItems = items.filter { !$0.isAdvanced }
                let advancedItems = items.filter { $0.isAdvanced }
                let hasActiveAdvanced = advancedItems.contains { desc in
                    let cur = desc.storage == .liveEnv ? viewModel.currentEnvValues[desc.key] : viewModel.currentBootValues[desc.key]
                    return cur != nil || viewModel.draftValue(for: desc) != cur
                }

                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text(l.groupTitle(group))
                            .font(.system(size: 13, weight: .semibold))
                        Spacer()
                        Text(group == .kernel ? l.t("Áp dụng khi khởi động lại", "Applies after reboot")
                             : l.t("Áp dụng khi mở lại app", "Applies on app relaunch"))
                            .font(.system(size: 11))
                            .foregroundStyle(NVTheme.textTertiary)
                    }
                    .padding(.horizontal, 4)

                    if allItems.count > 8 {
                        HStack(spacing: 8) {
                            Image(systemName: "magnifyingglass")
                                .font(.system(size: 11.5))
                                .foregroundStyle(NVTheme.textTertiary)
                            TextField(
                                l.t("Tìm tùy chọn…", "Search settings…"),
                                text: $searchText
                            )
                            .textFieldStyle(.plain)
                            .font(.system(size: 12))
                            if !searchText.isEmpty {
                                Text("\(items.count)/\(allItems.count)")
                                    .font(.system(size: 10.5, design: .monospaced))
                                    .foregroundStyle(NVTheme.textTertiary)
                                Button {
                                    searchText = ""
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .font(.system(size: 12))
                                        .foregroundStyle(NVTheme.textSecondary)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(NVTheme.surface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(NVTheme.hairline, lineWidth: 1))
                    }

                    if !allItems.isEmpty && allItems.allSatisfy({ editable.contains($0.key) }) {
                        if items.isEmpty {
                            Text(l.t("Không tìm thấy tùy chọn khớp \"\(query)\".", "No settings match \"\(query)\"."))
                                .font(.system(size: 12))
                                .foregroundStyle(NVTheme.textSecondary)
                                .padding(14)
                        } else {
                            if !basicItems.isEmpty {
                                ProCard(padding: 0) {
                                    VStack(spacing: 0) {
                                        ForEach(basicItems) { desc in
                                            if basicItems.first?.id != desc.id {
                                                Divider().padding(.leading, 16)
                                            }
                                            settingRow(desc, running: runningBoot[desc.key], showTechnicalKey: false)
                                        }
                                    }
                                }
                            }

                            if !advancedItems.isEmpty {
                                let expanded = !query.isEmpty || showAdvanced || hasActiveAdvanced
                                VStack(alignment: .leading, spacing: 8) {
                                    Button {
                                        withAnimation(.easeInOut(duration: 0.18)) {
                                            showAdvanced.toggle()
                                        }
                                    } label: {
                                        HStack(spacing: 6) {
                                            Image(systemName: expanded ? "chevron.down" : "chevron.right")
                                                .font(.system(size: 10, weight: .semibold))
                                                .foregroundStyle(NVTheme.textTertiary)
                                                .frame(width: 12)
                                            Text(l.t("Tùy chọn nâng cao & chẩn đoán (\(advancedItems.count))",
                                                     "Advanced & troubleshooting (\(advancedItems.count))"))
                                                .font(.system(size: 12, weight: .medium))
                                                .foregroundStyle(NVTheme.textSecondary)
                                            Spacer()
                                        }
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 4)
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                    .disableFocusRingIfAvailable()

                                    if expanded {
                                        ProCard(padding: 0) {
                                            VStack(spacing: 0) {
                                                ForEach(advancedItems) { desc in
                                                    if advancedItems.first?.id != desc.id {
                                                        Divider().padding(.leading, 16)
                                                    }
                                                    settingRow(desc, running: runningBoot[desc.key], showTechnicalKey: true)
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    } else {
                        Label(group == .kernel
                            ? l.t("Không đọc được NVRAM hoặc tham số khởi động hiện tại.", "Could not read NVRAM or current boot arguments.")
                            : l.t("Không đọc được môi trường đăng nhập.", "Could not read the launchd session."),
                              systemImage: "exclamationmark.triangle")
                            .foregroundStyle(NVTheme.warning)
                            .padding(14)
                    }
                }
                .modifier(SectionEntrance(trigger: group, forwards: forwards))
                if (group == .rendering || groups.count == 1), !viewModel.shaderCache.paths.isEmpty { cacheRow }
                if config.support.bootKeys.isEmpty {
                    Text(l.t("Đã ẩn tùy chọn khởi động vì chưa đối chiếu được bản kext đang nạp.",
                             "Boot options are hidden because the loaded extensions could not be matched."))
                        .font(.caption).foregroundStyle(NVTheme.textSecondary)
                } else if config.support.envKeys.isEmpty {
                    Text(config.support.metalID != nil
                         ? l.t("Bản NVMTLDriver trên máy này tự tối ưu mặc định và không có biến môi trường ghi đè — chỉ cần chỉnh mục Khởi động ở trên nếu muốn.",
                               "This NVMTLDriver build manages Metal tuning automatically with no environment overrides — only Boot options apply here.")
                         : l.t("Đã ẩn tùy chọn Metal vì chưa tìm thấy NVMTLDriver khớp với GPU này.",
                               "Metal options are hidden because no matching NVMTLDriver bundle was found."))
                        .font(.caption).foregroundStyle(NVTheme.textSecondary)
                }
            }
        }
        .background {
            PerformanceSwipeArea(viewModel: viewModel, offset: $swipeOffset) { delta in
                guard let start = groups.firstIndex(of: group) else { return }
                let index = SectionSwipe.destination(start: start, count: groups.count, delta: delta)
                if groups.indices.contains(index) { selectGroup(groups[index]) }
            }
        }
    }

    private func selectGroup(_ new: SettingGroup) {
        guard let start = groups.firstIndex(of: group), let end = groups.firstIndex(of: new), end != start else { return }
        forwards = end > start
        searchText = ""
        showAdvanced = false
        viewModel.selectedSettingsGroup = new
    }

    private func groupName(_ group: SettingGroup) -> String {
        switch group {
        case .rendering: return "Metal"
        case .computeAI: return "Compute & Tensor"
        case .webkitGL: return "WebKit & OpenGL"
        case .kernel: return l.t("Khởi động", "Boot")
        }
    }

    private var deviceHeader: some View {
        let activeEnvCount = viewModel.currentEnvValues.filter { config.support.envKeys.contains($0.key) }.count
        let bootDiffers = config.savedBootArgs != nil && config.runningBootArgs != nil && config.currentBoot != config.runningBoot
        let metalTooltip = [config.support.metalBundlePath, config.support.metalID.map { "UUID: \($0)" }]
            .compactMap { $0 }
            .joined(separator: "\n")
        return HStack(spacing: 12) {
            Image(systemName: "cpu")
                .font(.system(size: 18, weight: .medium))
                .foregroundStyle(NVTheme.info)
                .frame(width: 36, height: 36)
                .background(NVTheme.selection, in: RoundedRectangle(cornerRadius: 10))
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 7) {
                    Text(viewModel.gpuInfo.shortName)
                        .font(.system(size: 14, weight: .semibold))
                    if activeEnvCount > 0 {
                        StatusPill(
                            text: l.t("\(activeEnvCount) ghi đè phiên", "\(activeEnvCount) session overrides"),
                            tone: .info
                        )
                    }
                    if bootDiffers {
                        StatusPill(
                            text: l.t("NVRAM chờ reboot", "NVRAM pending reboot"),
                            tone: .warning
                        )
                    }
                }
                let version = config.support.metalVersion.map { "NVMTLDriver \($0)" } ?? "NVDriver"
                let count = config.editableKeys.count
                let kextSuffix = config.support.matchedKexts.isEmpty
                    ? ""
                    : "   ·   " + config.support.matchedKexts.sorted().joined(separator: " + ")
                Text("\(version)   ·   " + l.t("\(count) tùy chọn có thể chỉnh", "\(count) editable settings") + kextSuffix)
                    .font(.system(size: 11.5))
                    .foregroundStyle(NVTheme.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .help(metalTooltip)
            Spacer()
            if !viewModel.pendingChanges.isEmpty {
                Button(l.t("Hoàn tác", "Revert")) { viewModel.discardDraftChanges() }
                    .buttonStyle(.plain)
                    .font(.system(size: 12))
            }
            let applicablePresets = NVDriverCatalog.presets.filter { preset in
                if preset.id == "stock-defaults" { return !config.editableKeys.isEmpty }
                let targets = Set(preset.envValues.keys).union(preset.bootValues.keys)
                return !targets.isDisjoint(with: config.editableKeys)
            }
            if !applicablePresets.isEmpty {
                Menu {
                    ForEach(applicablePresets) { preset in
                        Button {
                            viewModel.applyPreset(preset)
                        } label: {
                            Label(l.t(preset.nameVI, preset.nameEN), systemImage: preset.icon)
                        }
                        .help(l.t(preset.summaryVI, preset.summaryEN))
                    }
                } label: {
                    GlassMenuLabel(title: l.t("Cấu hình mẫu", "Presets"))
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .fixedSize()
                .disabled(config.editableKeys.isEmpty)
                .help(l.t("Xem lại thay đổi trước khi lưu", "Review changes before saving"))
            }
        }
        .padding(.horizontal, 3)
        .padding(.top, 2)
    }

    private func settingRow(_ desc: SettingDescriptor, running: String?, showTechnicalKey: Bool) -> some View {
        let isEnv = desc.storage == .liveEnv
        let current = isEnv ? viewModel.currentEnvValues[desc.key] : viewModel.currentBootValues[desc.key]
        let draft = viewModel.draftValue(for: desc)
        let dirty = current != draft
        let waiting = !isEnv && running != current
        let key = desc.key
        let externallySet = isEnv && config.otherLoginKeys.contains(key)
        let fallback = key == "NVMTL_NVCONV_FP16" && config.support.hasConvFallback ? viewModel.currentEnvValues["NVMTL_NVCONV_TF32"] : nil
        let inherited = isEnv
            ? (fallback.map { "TF32 · \($0)" } ?? l.t("Mặc định", "Default"))
            : (desc.storage == .bootArgFlag ? l.t("Tắt", "Off") : l.t("Mặc định", "Default"))
        let title = l.t(desc.titleVI, desc.titleEN)
            .replacingOccurrences(of: " (\(key))", with: "")
            .replacingOccurrences(of: " (\(key)=1)", with: "")
            .replacingOccurrences(of: " (\(key)=0)", with: "")
            .replacingOccurrences(of: " (\(key)=apps)", with: "")
        let showKeyLine = showTechnicalKey || dirty || current != nil || externallySet
        return HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    if dirty { Circle().fill(NVTheme.accent).frame(width: 6, height: 6) }
                    if desc.isDangerous {
                        Image(systemName: "exclamationmark.triangle")
                            .foregroundStyle(NVTheme.warning).font(.caption)
                    }
                    Text(title).font(.system(size: 13, weight: .medium))
                    if waiting {
                        StatusPill(text: l.t("Chờ khởi động lại", "Pending reboot"), tone: .warning)
                    }
                }
                if isEnv {
                    let detail = l.t(desc.subtitleVI, desc.subtitleEN)
                        .replacingOccurrences(of: " (\(key))", with: "")
                    Text(detail)
                        .font(.system(size: 11.5)).foregroundStyle(NVTheme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if let fallback, current == nil {
                        Text("NVMTL_NVCONV_TF32=\(fallback)")
                            .font(.caption.monospaced()).foregroundStyle(NVTheme.textSecondary)
                    }
                } else {
                    Text(bootDetail(for: desc, running: running))
                        .font(.system(size: 11.5)).foregroundStyle(NVTheme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if showKeyLine {
                    HStack(spacing: 6) {
                        Text(verbatim: current.map { desc.storage == .bootArgFlag ? key : "\(key)=\($0)" } ?? key)
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(NVTheme.textTertiary)
                            .textSelection(.enabled)
                        if dirty {
                            Text(l.t("· Chưa lưu", "· Unsaved"))
                        } else if externallySet {
                            Text(l.t("· LaunchAgent khác", "· Other login agent"))
                        } else if let saved = config.loginValues?[key] {
                            Text(l.t("· Tự nạp (\(saved))", "· Saved (\(saved))"))
                        }
                    }
                    .font(.system(size: 10.5))
                    .foregroundStyle(NVTheme.textTertiary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            SettingControl(setting: desc, language: viewModel.language, inherited: inherited,
                           value: Binding(get: { viewModel.draftValue(for: desc) },
                                          set: { viewModel.setDraftValue($0, for: desc) }))
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 11)
        .help("\(key) — \(l.t(desc.subtitleVI, desc.subtitleEN))")
    }

    private func bootDetail(for desc: SettingDescriptor, running: String?) -> String {
        let actual = running.map { desc.storage == .bootArgFlag ? l.t("Có cờ", "Flag set") : $0 }
            ?? l.t("Không đặt", "Unset")
        var result = l.t("Lần khởi động này", "This boot") + " · " + actual
        if desc.key == "nvrmtgp", let mode = viewModel.gpuInfo.reportedTgpMode {
            result += mode ? l.t("   ·   TGP đang chạy", "   ·   TGP active") : l.t("   ·   TGP không hoạt động", "   ·   TGP inactive")
        } else if desc.key == "nvrmbar1", viewModel.gpuInfo.bar1MB > 0 {
            result += "   ·   BAR1 \(viewModel.gpuInfo.bar1MB) MiB"
        }
        return result
    }

    private var cacheRow: some View {
        HStack {
            let cache = viewModel.shaderCache
            Text("NVMTLDriver · " + String(format: "%.1f MiB · %d %@", cache.totalMB, cache.fileCount, l.t("tệp", "files")))
                .font(.system(size: 12)).foregroundStyle(NVTheme.textSecondary)
            Spacer()
            Button(l.t("Xóa cache shader", "Clear shader cache")) { confirmClearCache = true }
                .buttonStyle(NVActionStyle(compact: true))
                .disabled(cache.fileCount == 0)
                .confirmationDialog(l.t("Xóa bộ đệm shader NVMTLDriver?", "Clear the NVMTLDriver shader cache?"),
                                    isPresented: $confirmClearCache) {
                    Button(l.t("Xóa", "Clear"), role: .destructive) { viewModel.clearShaderCacheAction() }
                }
        }
        .padding(.horizontal, 6)
    }
}

/// Observe navigation outside the settings list. Use a stable NSView so
/// the system doesn't need to recreate a monitor each time a tab changes.
private struct PerformanceSwipeArea: View {
    @ObservedObject var viewModel: AppViewModel
    @Binding var offset: CGFloat
    let commit: (CGFloat) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var active: Bool {
        viewModel.selectedTab == .performance && viewModel.isMainWindowVisible
            && !viewModel.isPageLoading && !viewModel.isApplying && !viewModel.showReviewSheet
    }

    var body: some View {
        HorizontalSwipeArea(enabled: { active }) { delta, ended in
            if ended {
                offset = 0
                commit(delta)
            } else if !reduceMotion {
                offset = max(-168, min(168, -delta * 1.35))
            }
        }
        .allowsHitTesting(false)
        .onChange(of: active) { visible in
            if !visible, offset != 0 { offset = 0 }
        }
    }
}
