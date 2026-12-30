import AppKit
import Foundation
import NVControlCore
import Combine
import ServiceManagement
import UniformTypeIdentifiers

@MainActor
final class AppViewModel: ObservableObject {
    static let appVersion = "1.4.1"

    // Navigation & preferences
    private(set) var navigationForwards = true
    // Keep the selected section independently of short-lived page views.
    @Published private(set) var settingsByGroup: [SettingGroup: [SettingDescriptor]] = [:]
    @Published var selectedSettingsGroup: SettingGroup = .rendering

    @Published var selectedTab: SidebarTab = .overview {
        didSet {
            if selectedTab != oldValue {
                navigationForwards = (SidebarTab.allCases.firstIndex(of: selectedTab) ?? 0) > (SidebarTab.allCases.firstIndex(of: oldValue) ?? 0)
                prepareSelectedPage()
                synchronizeSettingsIfNeeded(after: 12)
                refreshDynamicTabState(for: selectedTab)
            }
        }
    }
    @Published var language: AppLanguage = AppLanguage(rawValue: UserDefaults.standard.string(forKey: "NVControlNVD.language") ?? "vi") ?? .vi {
        didSet {
            UserDefaults.standard.set(language.rawValue, forKey: "NVControlNVD.language")
            notifyPrefsChanged()
        }
    }
    @Published var menuBarMode: MenuBarDisplayMode = MenuBarDisplayMode(rawValue: UserDefaults.standard.string(forKey: "NVControlNVD.menuBarMode") ?? "tempAndUtil") ?? .tempAndUtil {
        didSet {
            UserDefaults.standard.set(menuBarMode.rawValue, forKey: "NVControlNVD.menuBarMode")
            notifyPrefsChanged()
        }
    }
    @Published var pollMode: TelemetryPollMode = TelemetryPollMode(rawValue: UserDefaults.standard.string(forKey: "NVControlNVD.pollMode") ?? "balanced") ?? .balanced {
        didSet {
            guard oldValue != pollMode else { return }
            UserDefaults.standard.set(pollMode.rawValue, forKey: "NVControlNVD.pollMode")
            schedulePolling()
            notifyPrefsChanged()
        }
    }
    // Review-sheet option. Never infer another Mac's login configuration
    // from a preference saved by the old UI.
    @Published var persistEnvWithLaunchAgent = false

    @Published var isMainWindowVisible: Bool = true {
        didSet {
            if oldValue != isMainWindowVisible { schedulePolling(sampleNow: isMainWindowVisible) }
        }
    }
    @Published private(set) var isRefreshing = false
    @Published private var loadingPages = Set<SidebarTab>()
    var isPageLoading: Bool { isRefreshing || loadingPages.contains(selectedTab) }

    // Live Hardware & Telemetry
    @Published var detectedGpus: [DetectedGpuOption] = []
    @Published var selectedGpuEntryID: UInt64? = nil
    @Published var gpuInfo = NVDriverGpuInfo()
    @Published var telemetry = NVDriverTelemetry()
    @Published private(set) var history = DashboardHistory()
    @Published var codecMatrix = VideoCodecMatrix()
    @Published var loadedKexts: [LoadedKextInfo] = []
    @Published var bundleHealth: [BundleHealthInfo] = []
    @Published var shaderCache = ShaderCacheInfo()
    @Published var displays: [DisplayInfo] = []
    @Published var selectedDisplayID: CGDirectDisplayID = CGMainDisplayID() {
        didSet { if selectedDisplayID != oldValue { readDisplayCalibration() } }
    }
    private var calibration: [CGDirectDisplayID: LiveDisplayControl.Calibration] = [:]
    @Published private(set) var canAdjustDisplay = false
    @Published private(set) var colorTone = LiveColorTone()
    @Published private(set) var displayBrightness: Double? = nil
    var canAdjustBrightness: Bool { displayBrightness != nil }
    @Published private(set) var macAnimationState: MacAnimationState = .unavailable
    @Published private(set) var applyingAnimations = false
    @Published var launchAtLoginEnabled: Bool = false

    // Config state (committed vs draft)
    @Published private(set) var configuration = DriverConfiguration()
    var rawBootArgs: String { configuration.savedBootArgs ?? "" }
    @Published private(set) var currentBootValues: [String: String] = [:]
    @Published var draftBootValues: [String: String] = [:]
    @Published private(set) var currentEnvValues: [String: String] = [:]
    @Published var draftEnvValues: [String: String] = [:]
    @Published var backups: [BackupEntry] = []
    @Published var appProfiles: [AppOverrideProfile] = []
    @Published private(set) var launchGPUs: [LaunchGPU] = []
    @Published private(set) var launching = Set<UUID>()
    @Published var activeGpuClients: [ActiveGpuClient] = []
    @Published var macOSGpuPolicies: [String: MacOSGpuPolicy] = [:]
    @Published var nvkRuntime = NVKRuntimeInfo.empty
    @Published private var profileRuntimes: [String: NVKRuntimeInfo] = [:]
    @Published var nvkLiveProbe: NVKLiveProbeResult? = nil
    @Published var isProbingNVK: Bool = false

    // UI banners & sheets
    @Published var showReviewSheet: Bool = false
    @Published var isApplying: Bool = false
    @Published var isProbingAV1: Bool = false
    @Published var statusBanner: (text: String, isError: Bool)? = nil

    private var startupTask: Task<Void, Never>?
    private var pageTasks: [SidebarTab: Task<Void, Never>] = [:]
    private var lastConfigRead = Date.distantPast
    @Published private(set) var readingConfiguration = false
    private var pollTask: Task<Void, Never>?
    private var bannerTask: Task<Void, Never>?
    private var clientRefreshTask: Task<Void, Never>?
    private var workspaceObservers: [NSObjectProtocol] = []

    var l10n: L10n { L10n(language: language) }

    var pendingChanges: [ConfigChange] {
        guard currentEnvValues != draftEnvValues || currentBootValues != draftBootValues else { return [] }
        return ConfigEngine.computeDiff(
            currentEnv: currentEnvValues,
            draftEnv: draftEnvValues,
            currentBoot: currentBootValues,
            draftBoot: draftBootValues
        )
    }

    var hasPendingBootChanges: Bool {
        pendingChanges.contains { $0.storage != .liveEnv }
    }

    var hasPendingEnvChanges: Bool {
        pendingChanges.contains { $0.storage == .liveEnv }
    }

    var activeDisplay: DisplayInfo? {
        displays.first(where: { $0.id == selectedDisplayID }) ?? displays.first
    }

    // MARK: - Lifecycle

    func start() {
        guard startupTask == nil else { return }
        installWorkspaceObservers()
        startupTask = Task { [weak self] in
            await self?.reloadAllSystemState()
        }
        schedulePolling()
    }

    func shutdown() {
        removeWorkspaceObservers()
        startupTask?.cancel()
        startupTask = nil
        cancelPageLoads()
        pollTask?.cancel()
        pollTask = nil
        clientRefreshTask?.cancel()
        clientRefreshTask = nil
        bannerTask?.cancel()
        bannerTask = nil
    }

    private func installWorkspaceObservers() {
        guard workspaceObservers.isEmpty else { return }
        let nc = NSWorkspace.shared.notificationCenter
        let launchObs = nc.addObserver(
            forName: NSWorkspace.didLaunchApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.scheduleWorkspaceClientRefresh(afterLaunch: true)
            }
        }
        let termObs = nc.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.scheduleWorkspaceClientRefresh(afterLaunch: false)
            }
        }
        workspaceObservers = [launchObs, termObs]
    }

    private func removeWorkspaceObservers() {
        let nc = NSWorkspace.shared.notificationCenter
        for obs in workspaceObservers { nc.removeObserver(obs) }
        workspaceObservers.removeAll()
    }

    private func scheduleWorkspaceClientRefresh(afterLaunch: Bool) {
        guard startupTask != nil, isMainWindowVisible,
              selectedTab == .overview || selectedTab == .apps else { return }
        clientRefreshTask?.cancel()
        clientRefreshTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(afterLaunch ? 550 : 250))
            guard let self, !Task.isCancelled else { return }
            await self.refreshActiveGpuClientsNow()
            if afterLaunch {
                // Heavy GPU/Metal apps can initialize their Metal device ~1-2s after process launch.
                try? await Task.sleep(for: .milliseconds(1_300))
                guard !Task.isCancelled else { return }
                await self.refreshActiveGpuClientsNow()
            }
        }
    }

    private func refreshDynamicTabState(for tab: SidebarTab) {
        guard startupTask != nil, !isRefreshing else { return }
        switch tab {
        case .overview:
            refreshActiveGpuClients()
        case .apps:
            refreshActiveGpuClients()
            let policies = GpuPolicyStore.readAllPolicies()
            if policies != macOSGpuPolicies { macOSGpuPolicies = policies }
        case .display:
            if !displays.isEmpty {
                displayBrightness = LiveDisplayControl.readBrightness(for: selectedDisplayID)
            }
        case .system:
            backups = ConfigEngine.listBackups()
            launchAtLoginEnabled = (SMAppService.mainApp.status == .enabled)
            macAnimationState = MacAnimations.state()
        case .performance:
            break
        }
    }

    var canSelectGPU: Bool {
        !isRefreshing && !readingConfiguration && !isApplying && !isProbingAV1
    }

    func selectGpu(_ entryID: UInt64) {
        guard canSelectGPU, entryID != selectedGpuEntryID else { return }
        Task { await reloadAllSystemState(preferredID: entryID) }
    }

    func reloadAllSystemState(preferredID: UInt64? = nil) async {
        guard !isRefreshing, !readingConfiguration, !isApplying, !Task.isCancelled else { return }
        isRefreshing = true
        cancelPageLoads()

        let foundGpus = NVDriverProbe.listDetectedGpus()
        detectedGpus = foundGpus
        let requested = preferredID ?? selectedGpuEntryID
        let targetID = foundGpus.first(where: { $0.entryID == requested })?.entryID ?? foundGpus.first?.entryID

        // Show IOKit telemetry first. Read the local driver configuration
        // asynchronously. Metal verification runs only in the UI process.
        let runningApps = NVDriverProbe.RunningAppSnapshot.captureCurrent()
        async let gpu = NVDriverProbe.readGpuHardwareInfo(includeMetal: true, preferredEntryID: targetID)
        async let avd = NVDriverProbe.isAppleAVDPublished()
        async let nvk = NVKRuntimeProbe.detect()
        async let clients = NVDriverProbe.readActiveGpuClients(preferredEntryID: targetID, runningApps: runningApps)
        let sample = await TelemetryReader.shared.sample(preferredEntryID: targetID)
        let (hardware, published, detectedNvk, detectedClients) = await (gpu, avd, nvk, clients)
        guard !Task.isCancelled else { isRefreshing = false; return }
        // Publish the selection, identity and counters in one main-actor turn.
        if selectedGpuEntryID != targetID { history.reset() }
        selectedGpuEntryID = targetID
        gpuInfo = hardware
        nvkRuntime = detectedNvk
        activeGpuClients = detectedClients
        macOSGpuPolicies = GpuPolicyStore.readAllPolicies()
        updateTelemetry(sample)
        codecMatrix = VideoCodecMatrix()
        codecMatrix.appleAvdPublished = published
        bundleHealth = []
        await readConfiguration(for: hardware)
        isRefreshing = false
        prepareSelectedPage()
        await pageTasks[selectedTab]?.value
    }

    private func cancelPageLoads() {
        for task in pageTasks.values { task.cancel() }
        pageTasks.removeAll()
        loadingPages.removeAll()
    }

    /// Cache the result independently of the page's lifetime. A fast return
    /// to an in-flight page shares the same task until the next refresh.
    private func prepareSelectedPage() {
        let tab = selectedTab
        guard startupTask != nil, !isRefreshing, tab != .overview, pageTasks[tab] == nil else { return }
        loadingPages.insert(tab)
        pageTasks[tab] = Task { [weak self] in
            guard let self, !Task.isCancelled else { return }
            await loadDetails(for: tab)
            if !Task.isCancelled { loadingPages.remove(tab) }
        }
    }

    func synchronizeSettingsIfNeeded(after interval: TimeInterval = 2) {
        guard startupTask != nil, !isRefreshing, !readingConfiguration, !isApplying, !showReviewSheet,
              Date().timeIntervalSince(lastConfigRead) > interval, [.performance, .apps, .system].contains(selectedTab)
        else { return }
        readingConfiguration = true
        Task { [weak self] in
            guard let self else { return }
            defer { readingConfiguration = false }
            let targetID = selectedGpuEntryID
            async let gpu = NVDriverProbe.readGpuHardwareInfo(includeMetal: false, preferredEntryID: targetID)
            var fresh = await gpu
            if gpuInfo.registryEntryID == fresh.registryEntryID {
                fresh.metalDeviceName = gpuInfo.metalDeviceName
                fresh.metalDetected = gpuInfo.metalDetected
                fresh.supportsMetalRaytracing = gpuInfo.supportsMetalRaytracing
                fresh.supportsRasterOrderGroups = gpuInfo.supportsRasterOrderGroups
                fresh.supportsMetalFXSpatial = gpuInfo.supportsMetalFXSpatial
                fresh.supportsMetalFXTemporal = gpuInfo.supportsMetalFXTemporal
            }
            guard startupTask != nil else { return }
            if fresh != gpuInfo { gpuInfo = fresh }
            await readConfiguration(for: fresh)
            launchAtLoginEnabled = SMAppService.mainApp.status == .enabled
            if selectedTab == .system { macAnimationState = MacAnimations.state() }
        }
    }

    private func readConfiguration(for gpu: NVDriverGpuInfo) async {
        let kexts = await NVDriverProbe.readLoadedKexts()
        let snapshot = await DriverConfiguration.read(gpu: gpu, loaded: kexts)
        guard !Task.isCancelled else { return }
        loadedKexts = kexts
        adoptConfiguration(snapshot, keepingDraft: true)
    }

    func adoptConfiguration(_ snapshot: DriverConfiguration, keepingDraft: Bool) {
        if keepingDraft && snapshot == configuration { lastConfigRead = Date(); return }
        let edits = keepingDraft ? pendingChanges : []
        let before = configuration
        configuration = snapshot
        lastConfigRead = Date()
        currentEnvValues = snapshot.environment ?? [:]
        currentBootValues = snapshot.currentBoot
        if snapshot.support.keys != before.support.keys {
            let items = snapshot.support.descriptors
            settingsByGroup = Dictionary(grouping: items, by: \.group)
            if before.support.keys.isEmpty || settingsByGroup[selectedSettingsGroup] == nil {
                // Start with local overrides, then keep the user's choice as
                // long as this driver still supports it.
                selectedSettingsGroup = items.first {
                    $0.storage == .liveEnv && currentEnvValues[$0.key] != nil
                }?.group ?? SettingGroup.allCases.first { settingsByGroup[$0] != nil } ?? .rendering
            }
        }
        discardDraftChanges()
        var conflict = false
        for edit in edits {
            let current = edit.storage == .liveEnv ? currentEnvValues[edit.key] : currentBootValues[edit.key]
            if current == edit.newValue { continue }
            guard current == edit.oldValue, snapshot.editableKeys.contains(edit.key),
                  before.support == snapshot.support else { conflict = true; continue }
            if edit.storage == .liveEnv { draftEnvValues[edit.key] = edit.newValue }
            else { draftBootValues[edit.key] = edit.newValue }
        }
        if conflict {
            showToast(l10n.t("Cấu hình trên máy đã đổi. Đã bỏ các sửa đổi xung đột.",
                             "This Mac’s settings changed. Conflicting edits were discarded."), isError: true)
        }
    }

    private func loadDetails(for tab: SidebarTab) async {
        switch tab {
        case .overview: break
        case .performance:
            async let cache = NVDriverProbe.inspectShaderCache()
            let info = await cache
            guard !Task.isCancelled else { return }
            shaderCache = info
        case .display:
            async let list = LiveDisplayControl.activeDisplays()
            let updated = await list
            guard !Task.isCancelled else { return }
            setDisplays(updated)
        case .apps:
            let targetID = selectedGpuEntryID
            let runningApps = NVDriverProbe.RunningAppSnapshot.captureCurrent()
            async let profiles = AppProfileStore.load()
            async let devices = LaunchGPU.scan()
            async let nvk = NVKRuntimeProbe.detect()
            async let clients = NVDriverProbe.readActiveGpuClients(preferredEntryID: targetID, runningApps: runningApps)
            let policies = GpuPolicyStore.readAllPolicies()
            let (saved, available, detectedNvk, detectedClients) = await (profiles, devices, nvk, clients)
            guard !Task.isCancelled else { return }
            launchGPUs = available
            macOSGpuPolicies = policies
            appProfiles = saved.map { profile in
                var p = profile
                if !p.bundleId.isEmpty, let live = policies[p.bundleId] {
                    p.macOSPolicy = live
                }
                return p
            }
            nvkRuntime = detectedNvk
            activeGpuClients = detectedClients
            for directory in Set(saved.compactMap({ $0.nvkOptions?.runtimeDirectory })) {
                guard !Task.isCancelled else { return }
                await refreshProfileRuntime(directory)
            }
        case .system:
            let entryID = gpuInfo.registryEntryID
            async let snapshots = ConfigEngine.listBackups()
            await loadBundleHealth()
            let entries = await snapshots
            guard !Task.isCancelled else { return }
            if entryID == gpuInfo.registryEntryID {
                NVDriverProbe.probeMetalCapabilities(for: entryID, into: &gpuInfo)
            }
            backups = entries
            macAnimationState = MacAnimations.state()
            launchAtLoginEnabled = (SMAppService.mainApp.status == .enabled)
        }
    }

    private func loadBundleHealth(force: Bool = false) async {
        guard force || bundleHealth.isEmpty else { return }
        let kexts = loadedKexts
        let avd = codecMatrix.appleAvdPublished
        async let bundles = NVDriverProbe.inspectDriverBundles(loadedKexts: kexts, appleAvdPublished: avd)
        let updated = await bundles
        if !Task.isCancelled { bundleHealth = updated }
    }

    private func schedulePolling(sampleNow: Bool = false) {
        pollTask?.cancel()
        pollTask = nil
        guard startupTask != nil, let interval = pollMode.windowInterval(visible: isMainWindowVisible) else { return }
        pollTask = Task { [weak self] in
            if !sampleNow { try? await Task.sleep(for: interval) }
            var tick = 0
            while !Task.isCancelled, self != nil {
                let targetID = self?.selectedGpuEntryID
                let sample = await TelemetryReader.shared.sample(preferredEntryID: targetID)
                guard !Task.isCancelled else { return }
                if let self, self.selectedGpuEntryID == targetID && !self.isRefreshing {
                    self.updateTelemetry(sample)
                    if self.isMainWindowVisible && (self.selectedTab == .overview || self.selectedTab == .apps) && (tick == 0 || tick % 2 == 0) {
                        await self.refreshActiveGpuClientsNow()
                        if self.selectedTab == .apps {
                            let latestPolicies = GpuPolicyStore.readAllPolicies()
                            if latestPolicies != self.macOSGpuPolicies {
                                self.macOSGpuPolicies = latestPolicies
                            }
                        }
                    }
                }
                tick &+= 1
                try? await Task.sleep(for: interval, tolerance: .milliseconds(75))
            }
        }
    }

    func updateTelemetry(_ tel: NVDriverTelemetry) {
        // An unchanged reading still advances history, but the sidebar,
        // gauges and hardware table do not need a timestamp-only update.
        if !tel.hasSameReadings(as: telemetry) { telemetry = tel }
        if tel.available { history.append(tel) }
    }

    // MARK: - Settings & Presets

    func draftValue(for desc: SettingDescriptor) -> String? {
        if desc.storage == .liveEnv {
            return draftEnvValues[desc.key]
        }
        return draftBootValues[desc.key]
    }

    func setDraftValue(_ value: String?, for desc: SettingDescriptor) {
        let clean = (value?.isEmpty == true) ? nil : value
        guard !isApplying, configuration.editableKeys.contains(desc.key), clean.map(desc.accepts) ?? true else { return }
        if desc.storage == .liveEnv {
            if let clean {
                draftEnvValues[desc.key] = clean
            } else {
                draftEnvValues.removeValue(forKey: desc.key)
            }
        } else {
            if let clean {
                draftBootValues[desc.key] = clean
                // Enforce mutual exclusion between nvrmboost=apps and -nvnoboost
                if desc.key == "nvrmboost" {
                    draftBootValues.removeValue(forKey: "-nvnoboost")
                } else if desc.key == "-nvnoboost" && clean == "1" {
                    draftBootValues.removeValue(forKey: "nvrmboost")
                }
            } else {
                draftBootValues.removeValue(forKey: desc.key)
            }
        }
    }

    func applyPreset(_ preset: TuningPreset) {
        guard !isApplying, !configuration.editableKeys.isEmpty else { return }
        let reset = preset.id == "stock-defaults"
        draftEnvValues = configuration.merging(preset.envValues, into: draftEnvValues,
                                                environment: true, replaceMissing: reset)
        var boot = draftBootValues
        for key in ["nvrmboost", "-nvnoboost", "nvrmtgp", "nvrmbar1"] where configuration.editableKeys.contains(key) {
            boot.removeValue(forKey: key)
        }
        draftBootValues = configuration.merging(preset.bootValues, into: boot, environment: false)
        openReview()
    }

    func discardDraftChanges() {
        draftEnvValues = currentEnvValues
        draftBootValues = currentBootValues
        persistEnvWithLaunchAgent = false
    }

    var loginChanges: [ConfigChange] {
        pendingChanges.filter { $0.storage == .liveEnv && !configuration.otherLoginKeys.contains($0.key) }
    }

    func openReview() {
        guard !pendingChanges.isEmpty else {
            showToast(l10n.t("Không có thay đổi phù hợp trên máy này.", "No matching changes on this Mac."))
            return
        }
        persistEnvWithLaunchAgent = loginChanges.contains { configuration.loginValues?[$0.key] != nil }
        showReviewSheet = true
    }

    func commitPendingChanges() async {
        let changes = pendingChanges
        guard !isApplying, !isRefreshing, !readingConfiguration, !changes.isEmpty else { return }
        let requiresReboot = hasPendingBootChanges
        let relaunch = hasPendingEnvChanges
        isApplying = true
        defer {
            isApplying = false
            showReviewSheet = false
            backups = ConfigEngine.listBackups()
        }
        do {
            let result = try await DriverCommit.apply(changes, expected: configuration,
                                                     keepAtLogin: persistEnvWithLaunchAgent,
                                                     preferredEntryID: selectedGpuEntryID)
            adoptConfiguration(result, keepingDraft: false)
            let text = requiresReboot && relaunch
                ? l10n.t("Đã kiểm tra NVRAM và phiên đăng nhập. Khởi động lại cho các tham số kernel. Mở lại ứng dụng để nhận cấu hình Metal.",
                         "NVRAM and session settings verified. Reboot for kernel changes. Relaunch apps for Metal changes.")
                : requiresReboot
                ? l10n.t("Đã kiểm tra NVRAM. Khởi động lại để dùng tham số mới.",
                         "NVRAM verified. Restart this Mac to load the new boot arguments.")
                : l10n.t("Đã kiểm tra biến môi trường. Mở lại ứng dụng để nhận cấu hình mới.",
                         "Session settings verified. Relaunch affected apps to pick up changes.")
            showToast(text)
        } catch {
            let actual = await DriverCommit.readCurrent(preferredEntryID: selectedGpuEntryID)
            adoptConfiguration(actual, keepingDraft: true)
            let message: String
            switch error {
            case ConfigurationError.stale:
                message = l10n.t("Cấu hình máy đã thay đổi. Hãy kiểm tra lại trước khi lưu.", "Settings changed on this Mac. Check them before applying.")
            case ConfigurationError.unsupported(let key):
                message = l10n.t("Giá trị không được hỗ trợ", "Unsupported setting or value") + " · \(key)"
            case ConfigurationError.mismatch(let key), ConfigurationError.unavailable(let key):
                message = l10n.t("Không xác minh được \(key). Đã đọc lại cấu hình.", "Could not verify \(key). Settings were read again.")
            case NVDriverSystemError.cancelledByUser:
                message = l10n.t("Đã hủy ghi NVRAM.", "NVRAM write cancelled.")
            default:
                message = error.localizedDescription
            }
            showToast(message, isError: true)
        }
    }

    // MARK: - Actions (Shader Cache, Codecs, Display, Profiles)

    func clearShaderCacheAction() {
        let removed = NVDriverProbe.clearShaderCache()
        shaderCache = NVDriverProbe.inspectShaderCache()
        showToast(l10n.t("Đã xóa \(removed) mục cache shader NVMTL.", "Cleared \(removed) NVMTL shader cache item(s)."))
    }

    func runAV1LiveProbe() {
        guard !isProbingAV1 else { return }
        isProbingAV1 = true
        let hardware = gpuInfo
        Task.detached(priority: .userInitiated) {
            let av1 = NVDriverProbe.probeLiveAV1HardwareSession()
            let h264Ltr = NVDriverProbe.probeLiveH264LTRHardwareDecode()
            let hevcEnc = NVDriverProbe.probeLiveHEVCHardwareEncode()
            let matrix = NVDriverProbe.readVideoCodecMatrix(gpu: hardware)
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.codecMatrix = matrix
                self.codecMatrix.av1SessionProbeOk = av1.ok
                self.codecMatrix.av1SessionProbeDetail = av1.detail
                self.codecMatrix.h264LtrProbeOk = h264Ltr.ok
                self.codecMatrix.h264LtrProbeDetail = h264Ltr.detail
                self.codecMatrix.hevcEncodeProbeOk = hevcEnc.ok
                self.codecMatrix.hevcEncodeProbeDetail = hevcEnc.detail
                self.isProbingAV1 = false
                let passed = [av1.ok, h264Ltr.ok, hevcEnc.ok].filter { $0 }.count
                self.showToast(
                    passed == 3
                        ? self.l10n.t("Kiểm tra Video HW đạt 3/3 (AV1 + H.264 AirPlay LTR + HEVC Encode)",
                                      "Video HW probes passed 3/3 (AV1 + H.264 AirPlay LTR + HEVC Encode)")
                        : self.l10n.t("Kiểm tra Video HW đạt \(passed)/3 — xem chi tiết bên dưới.",
                                      "Video HW probes passed \(passed)/3 — see details below."),
                    isError: passed < 3
                )
            }
        }
    }

    func runNVKLiveProbe() {
        guard !isProbingNVK else { return }
        isProbingNVK = true
        Task.detached(priority: .userInitiated) {
            let detected = NVKRuntimeProbe.detect()
            let result = await NVKRuntimeProbe.runLiveProbe(runtime: detected)
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.nvkRuntime = detected
                self.nvkLiveProbe = result
                self.isProbingNVK = false
                self.showToast(
                    result.ok
                        ? self.l10n.t("Mesa NVK Vulkan hoạt động tốt: \(result.vulkanVersion ?? result.detail)",
                                      "Mesa NVK Vulkan verified: \(result.vulkanVersion ?? result.detail)")
                        : self.l10n.t("Kiểm tra NVK thất bại: \(result.detail)",
                                      "NVK probe failed: \(result.detail)"),
                    isError: !result.ok
                )
            }
        }
    }

    func refreshDisplayList() {
        setDisplays(LiveDisplayControl.activeDisplays())
    }

    private func setDisplays(_ updated: [DisplayInfo]) {
        displays = updated
        if !displays.contains(where: { $0.id == selectedDisplayID }), let first = displays.first {
            selectedDisplayID = first.id
        }
        calibration = calibration.filter { key, _ in updated.contains { $0.id == key } }
        readDisplayCalibration()
    }

    private func readDisplayCalibration() {
        let id = selectedDisplayID
        if !displays.contains(where: { $0.id == id }) {
            calibration[id] = nil
            displayBrightness = nil
        } else {
            if calibration[id]?.isCurrent != true {
                calibration[id] = LiveDisplayControl.Calibration(id: id)
            }
            displayBrightness = LiveDisplayControl.readBrightness(for: id)
        }
        canAdjustDisplay = calibration[id] != nil
        colorTone = calibration[id]?.tone ?? LiveColorTone()
    }

    func applyDisplayBrightness(_ value: Double) {
        guard canAdjustBrightness else { return }
        if let actual = LiveDisplayControl.setBrightness(value, for: selectedDisplayID) {
            displayBrightness = actual
        } else {
            displayBrightness = LiveDisplayControl.readBrightness(for: selectedDisplayID)
            showToast(l10n.t("Không điều chỉnh được độ sáng trên màn hình này.",
                             "Hardware brightness could not be adjusted on this display."), isError: true)
        }
    }

    func applyDisplayMode(_ mode: DisplayModeOption) {
        let ok = LiveDisplayControl.applyDisplayMode(displayID: selectedDisplayID, option: mode)
        refreshDisplayList()
        showToast(
            ok ? l10n.t("Đã đổi màn hình sang \(mode.resolutionLabel) @ \(mode.refreshHz) Hz", "Switched display to \(mode.resolutionLabel) @ \(mode.refreshHz) Hz")
               : l10n.t("Không thể áp dụng chế độ màn hình này", "Failed to apply display mode"),
            isError: !ok
        )
    }

    func applyColorToneLive(_ key: WritableKeyPath<LiveColorTone, Double>, value: Double) {
        var candidate = colorTone
        candidate[keyPath: key] = value
        applyColorTone(candidate)
    }

    private func applyColorTone(_ candidate: LiveColorTone) {
        guard calibration[selectedDisplayID]?.apply(candidate) == true else {
            readDisplayCalibration()
            showToast(l10n.t("Không xác minh được bảng màu của màn hình này.",
                             "Could not verify this display’s color table."), isError: true)
            return
        }
        colorTone = candidate
    }

    func resetColorToneLive() { applyColorTone(LiveColorTone()) }

    func toggleUiSmoothness(_ enabled: Bool) {
        guard !applyingAnimations, macAnimationState != .unavailable else { return }
        applyingAnimations = true
        let expected = macAnimationState
        Task {
            defer { applyingAnimations = false }
            do {
                let updated = try await Task.detached {
                    try MacAnimations.setShortened(enabled, expected: expected)
                }.value
                macAnimationState = updated
                showToast(l10n.t("Đã kiểm tra cài đặt hiệu ứng. Đăng nhập lại để Dock và Finder dùng toàn bộ thay đổi.",
                                 "Animation preferences verified. Sign in again for Dock and Finder to pick up all changes."))
            } catch {
                macAnimationState = MacAnimations.state()
                showToast(l10n.t("Không thể xác minh hiệu ứng macOS. Đã đọc lại cài đặt.",
                                 "Could not verify macOS animations. Settings were read again."), isError: true)
            }
        }
    }

    func toggleLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            launchAtLoginEnabled = (SMAppService.mainApp.status == .enabled)
        } catch {
            showToast(error.localizedDescription, isError: true)
        }
    }

    // MARK: - App Profiles, Persistent macOS GPU Policy & Active GPU Clients

    func refreshActiveGpuClients() {
        Task { [weak self] in
            await self?.refreshActiveGpuClientsNow()
        }
    }

    private func refreshActiveGpuClientsNow() async {
        let targetID = selectedGpuEntryID
        let runningApps = NVDriverProbe.RunningAppSnapshot.captureCurrent()
        let clients = await Task.detached(priority: .utility) {
            NVDriverProbe.readActiveGpuClients(preferredEntryID: targetID, runningApps: runningApps)
        }.value
        guard !Task.isCancelled, selectedGpuEntryID == targetID else { return }
        if clients != activeGpuClients {
            activeGpuClients = clients
        }
    }

    func effectivePolicy(forBundleId bundleId: String, fallback: MacOSGpuPolicy = .automatic) -> MacOSGpuPolicy {
        guard !bundleId.isEmpty else { return .automatic }
        return macOSGpuPolicies[bundleId] ?? fallback
    }

    @discardableResult
    func applyMacOSPolicy(_ policy: MacOSGpuPolicy, bundleId: String, appPath: String?, profileId: UUID? = nil) -> Bool {
        guard !bundleId.isEmpty else {
            showToast(l10n.t("Chỉ ứng dụng dạng gói .app có Bundle ID mới đặt được chính sách mặc định macOS.",
                             "Only .app bundles with a Bundle ID support persistent macOS GPU policy."), isError: true)
            return false
        }
        do {
            let res = try GpuPolicyStore.applyPolicy(policy, bundleId: bundleId, appPath: appPath)
            if policy == .automatic {
                macOSGpuPolicies.removeValue(forKey: bundleId)
            } else {
                macOSGpuPolicies[bundleId] = policy
            }
            if let profileId, let idx = appProfiles.firstIndex(where: { $0.id == profileId }) {
                var updated = appProfiles
                updated[idx].macOSPolicy = (policy == .automatic) ? nil : policy
                _ = saveProfiles(updated)
            }
            let policyLabel: String = {
                switch policy {
                case .automatic: return l10n.t("Tự động (mặc định macOS)", "Automatic (macOS default)")
                case .preferNvidia: return l10n.t("Ưu tiên GPU NVIDIA", "Prefer NVIDIA GPU")
                case .avoidDiscrete: return l10n.t("Ưu tiên iGPU / Tránh GPU rời", "Prefer iGPU / Avoid Discrete GPU")
                }
            }()
            if res.bundleFlagError != nil {
                showToast(l10n.t("Đã lưu chính sách \"\(policyLabel)\" (mở lại app để áp dụng; gói hệ thống chỉ đọc nên bỏ qua cờ bundle).",
                                 "Saved \"\(policyLabel)\" policy (relaunch app to apply; read-only bundle flag skipped)."))
            } else {
                showToast(l10n.t("Đã lưu chính sách \"\(policyLabel)\" — tự áp dụng từ Dock/Spotlight khi mở lại app.",
                                 "Saved \"\(policyLabel)\" policy — applies automatically from Dock & Spotlight on relaunch."))
            }
            return true
        } catch {
            showToast(error.localizedDescription, isError: true)
            return false
        }
    }

    func profileSupport(for preference: GPUPreference?) -> DriverSupport? {
        guard let preference else { return configuration.support }
        return try? LaunchGPU.resolve(preference, in: launchGPUs).support
    }

    func profileSupport(for targets: [GPUPreference]) -> DriverSupport? {
        guard !targets.isEmpty else { return configuration.support }
        guard let resolved = try? LaunchGPU.resolveAll(targets, in: launchGPUs), !resolved.isEmpty else { return nil }
        return LaunchGPU.commonSupport(resolved, supportsGpuSelectionPolicy: configuration.support.supportsGpuSelectionPolicy)
    }

    func refreshProfileRuntime(_ directory: String) async {
        let detected = await Task.detached(priority: .userInitiated) {
            NVKRuntimeProbe.detect(searchRoots: [directory])
        }.value
        guard !Task.isCancelled else { return }
        profileRuntimes[directory] = detected
    }

    func runtime(for options: NVKLaunchOptions) -> NVKRuntimeInfo {
        guard let path = options.runtimeDirectory else { return nvkRuntime }
        return profileRuntimes[path] ?? .empty
    }

    func backendAvailable(_ backend: AppGraphicsBackend, targets: [GPUPreference], options: NVKLaunchOptions) -> Bool {
        guard let devices = try? LaunchGPU.resolveAll(targets, in: launchGPUs) else { return false }
        return runtime(for: options).supportsBackend(backend, on: devices)
    }

    func canRun(_ profile: AppOverrideProfile) -> Bool {
        guard let support = profileSupport(for: profile.effectiveGpuTargets),
              backendAvailable(profile.effectiveBackend, targets: profile.effectiveGpuTargets, options: profile.effectiveNvkOptions) else { return false }
        return profile.isCompatible(with: support, nvkRuntime: runtime(for: profile.effectiveNvkOptions))
    }

    func addAppProfile(_ profile: AppOverrideProfile) -> Bool {
        guard canRun(profile) else { return false }
        let ok = saveProfiles(appProfiles + [profile])
        if ok && !profile.bundleId.isEmpty && !profile.isJarTarget {
            let live = effectivePolicy(forBundleId: profile.bundleId)
            if profile.effectiveMacOSPolicy != live {
                _ = applyMacOSPolicy(profile.effectiveMacOSPolicy, bundleId: profile.bundleId, appPath: profile.appPath, profileId: profile.id)
            }
        }
        return ok
    }

    func updateAppProfile(_ profile: AppOverrideProfile) -> Bool {
        guard canRun(profile),
              let idx = appProfiles.firstIndex(where: { $0.id == profile.id }) else { return false }
        var updated = appProfiles
        updated[idx] = profile
        let ok = saveProfiles(updated)
        if ok && !profile.bundleId.isEmpty && !profile.isJarTarget {
            let live = effectivePolicy(forBundleId: profile.bundleId)
            if profile.effectiveMacOSPolicy != live {
                _ = applyMacOSPolicy(profile.effectiveMacOSPolicy, bundleId: profile.bundleId, appPath: profile.appPath, profileId: profile.id)
            }
        }
        return ok
    }

    func deleteAppProfile(_ profile: AppOverrideProfile) {
        _ = saveProfiles(appProfiles.filter { $0.id != profile.id })
    }

    private func saveProfiles(_ profiles: [AppOverrideProfile]) -> Bool {
        do {
            try AppProfileStore.save(profiles)
            appProfiles = profiles
            return true
        } catch {
            showToast(error.localizedDescription, isError: true)
            return false
        }
    }

    enum ProfileCopy { case command, jvmFlags, environment }

    func copyProfile(_ profile: AppOverrideProfile, _ item: ProfileCopy) {
        Task {
            do {
                let text: String
                let message: String
                switch item {
                case .command:
                    text = try await AppProfileStore.prepare(profile).cliCommand
                    message = l10n.t("Đã chép lệnh Terminal", "Copied launch command")
                case .jvmFlags:
                    text = try await AppProfileStore.prepare(profile).launcherFlags
                    message = l10n.t("Đã chép cờ JVM", "Copied JVM flags")
                case .environment:
                    text = try await AppProfileStore.prepare(profile).launcherEnvironment
                    message = l10n.t("Đã chép biến môi trường", "Copied environment variables")
                }
                guard !text.isEmpty else {
                    showToast(l10n.t("Hồ sơ chưa có giá trị để chép.", "No values to copy for this profile."))
                    return
                }
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
                showToast(message)
            } catch {
                showProfileError(error)
            }
        }
    }

    private func showProfileError(_ error: Error) {
        let message: String
        switch error {
        case JavaLaunchError.invalidRuntime:
            message = l10n.t("Không tìm thấy Java. Chọn bin/java hoặc thư mục JDK trong hồ sơ.",
                             "Java unavailable. Select bin/java or a JDK folder in the profile.")
        case JavaLaunchError.requiresRealJava:
            message = l10n.t("Zink cần Java thật để giữ DYLD_*. Hãy chọn bin/java trong JDK.",
                             "Zink needs a real JVM to retain DYLD_*. Select the JDK’s bin/java.")
        case JavaLaunchError.invalidArguments:
            message = l10n.t("Kiểm tra cờ JVM và dấu ngoặc kép.", "Check JVM flags and quoting.")
        default:
            message = l10n.t("Hãy kiểm tra tệp, GPU và backend của hồ sơ rồi làm mới.",
                             "Check the profile target, GPU and backend, then refresh.")
        }
        showToast(message, isError: true)
    }

    func launchAppProfile(_ profile: AppOverrideProfile) {
        if !profile.effectiveGpuTargets.isEmpty && NSWorkspace.shared.runningApplications.contains(where: {
            $0.bundleURL?.standardizedFileURL.path == URL(fileURLWithPath: profile.appPath).standardizedFileURL.path
            || (!profile.bundleId.isEmpty && $0.bundleIdentifier == profile.bundleId)
        }) {
            showToast(l10n.t("Hãy thoát \(profile.appName) trước khi mở lại với GPU đã chọn.",
                             "Quit \(profile.appName) before launching with the selected GPU."), isError: true)
            return
        }
        guard launching.insert(profile.id).inserted else { return }
        Task {
            defer { launching.remove(profile.id) }
            do {
                try await AppProfileStore.launch(profile)
                showToast(l10n.t("Đã yêu cầu mở \(profile.appName) với cấu hình riêng.",
                                 "Requested a new instance of \(profile.appName) with this profile."))
            } catch is GPUSelectionError {
                launchGPUs = await LaunchGPU.scan()
                showToast(l10n.t("Chưa xác minh được GPU đã chọn. Hãy chọn lại GPU hoặc dùng mặc định macOS.",
                                 "Could not verify this GPU. Choose another GPU or the macOS default."), isError: true)
            } catch {
                showProfileError(error)
            }
        }
    }

    // MARK: - Backup, Profile JSON & Diagnostics

    func restoreBackup(_ entry: BackupEntry) async {
        do {
            let snap = try ConfigEngine.loadBackup(at: entry.path)
            if snap.hasEnvironmentSnapshot != false {
                draftEnvValues = configuration.merging(snap.envValues, into: draftEnvValues,
                                                        environment: true, replaceMissing: true)
            }
            if snap.hasBootSnapshot != false {
                let values = ConfigEngine.parseBootArgs(snap.rawBootArgs).managed
                draftBootValues = configuration.merging(values, into: draftBootValues,
                                                        environment: false, replaceMissing: true)
            }
            openReview()
        } catch {
            showToast(error.localizedDescription, isError: true)
        }
    }

    func exportProfilePanel() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "nvdriver-profile.json"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let profile = ExportedProfile(
                envValues: draftEnvValues.filter { configuration.support.envKeys.contains($0.key) },
                bootValues: draftBootValues.filter { configuration.support.bootKeys.contains($0.key) },
                colorTone: colorTone.isNeutral ? nil : colorTone
            )
            let data = try ConfigEngine.encodeProfile(profile)
            try data.write(to: url, options: .atomic)
            showToast(l10n.t("Đã xuất profile ra \(url.lastPathComponent)", "Exported profile to \(url.lastPathComponent)"))
        } catch {
            showToast(error.localizedDescription, isError: true)
        }
    }

    func importProfilePanel() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let data = try Data(contentsOf: url)
            let profile = try ConfigEngine.decodeProfile(data)
            draftEnvValues = configuration.merging(profile.envValues, into: draftEnvValues, environment: true)
            draftBootValues = configuration.merging(profile.bootValues, into: draftBootValues, environment: false)
            // A profile from another Mac never changes the local display during import.
            openReview()
        } catch {
            showToast(error.localizedDescription, isError: true)
        }
    }

    func exportSanitizedDiagnostics() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.plainText]
        panel.nameFieldStringValue = "nvcontrol-nvdriver-diagnostics.txt"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task {
            // A report may be requested before the Video page has been visited.
            if codecMatrix.entries.isEmpty {
                let hardware = gpuInfo
                async let loaded = NVDriverProbe.readVideoCodecMatrix(gpu: hardware)
                codecMatrix = await loaded
            }
            if bundleHealth.isEmpty {
                await loadBundleHealth(force: true)
            }
            let report = await NVDriverProbe.buildSanitizedDiagnosticsReport(
                gpu: gpuInfo,
                tel: telemetry,
                codecs: codecMatrix,
                kexts: loadedKexts,
                bundles: bundleHealth,
                rawBootArgs: configuration.savedBootArgs,
                runningBootArgs: configuration.runningBootArgs,
                liveEnv: configuration.environment,
                nvkRuntime: nvkRuntime
            )
            do {
                try report.write(to: url, atomically: true, encoding: .utf8)
                showToast(l10n.t("Đã xuất báo cáo chẩn đoán sạch (đã ẩn tên user & IP)", "Saved sanitized diagnostics report"))
            } catch {
                showToast(error.localizedDescription, isError: true)
            }
        }
    }

    // MARK: - Helpers

    func showToast(_ text: String, isError: Bool = false) {
        statusBanner = (text, isError)
        bannerTask?.cancel()
        bannerTask = Task {
            try? await Task.sleep(nanoseconds: 4_500_000_000)
            if !Task.isCancelled {
                statusBanner = nil
            }
        }
    }

    private func notifyPrefsChanged() {
        DistributedNotificationCenter.default().postNotificationName(
            Notification.Name("io.github.xnpty.NVControl.NVDriver.prefsChanged"),
            object: nil,
            userInfo: nil,
            deliverImmediately: true
        )
    }
}
