import AppKit
import Darwin
import NVControlCore
import SwiftUI
import os

private let kReopenMainNotification = Notification.Name("io.github.xnpty.NVControl.NVDriver.reopenMain")
private let kFocusWindowNotification = Notification.Name("io.github.xnpty.NVControl.NVDriver.focusWindow")
private let kSettingsNotification = Notification.Name("io.github.xnpty.NVControl.NVDriver.performance")
private let kQuitAllNotification = Notification.Name("io.github.xnpty.NVControl.NVDriver.quitAll")
private let kPrefsChangedNotification = Notification.Name("io.github.xnpty.NVControl.NVDriver.prefsChanged")

private final class MenuBarFloatingPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let isUIWindowProcess = CommandLine.arguments.contains("--ui-window")
    private lazy var viewModel = AppViewModel()

    private var mainWindow: NSWindow?
    private var lockFD: Int32 = -1

    // Zero-Metal Menu Bar Agent state (default process)
    private var statusItem: NSStatusItem?
    private var statusPanel: MenuBarFloatingPanel?
    private var popoverState: MenuBarPopoverState?
    private var globalClickMonitor: Any?
    private var localClickMonitor: Any?
    private var agentPollTask: Task<Void, Never>?
    private var agentTel = NVDriverTelemetry()
    private var agentLang: AppLanguage = .vi
    private var agentMode: MenuBarDisplayMode = .tempAndUtil
    private var agentPoll: TelemetryPollMode = .balanced
    private var uiWindowProcess: Process?

    private func acquireLock(_ name: String) -> Bool {
        let path = (NSTemporaryDirectory() as NSString).appendingPathComponent(name)
        let fd = open(path, O_CREAT | O_RDWR, 0o600)
        guard fd >= 0 else { return true }
        if flock(fd, LOCK_EX | LOCK_NB) != 0 {
            close(fd)
            return false
        }
        lockFD = fd
        return true
    }

    private func releaseLock() {
        if lockFD >= 0 {
            flock(lockFD, LOCK_UN)
            close(lockFD)
            lockFD = -1
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.appearance = NSAppearance(named: .darkAqua)

        if isUIWindowProcess {
            if !acquireLock("io.github.xnpty.NVControl.NVDriver.ui.lock") {
                DistributedNotificationCenter.default().postNotificationName(kFocusWindowNotification, object: nil, userInfo: nil, deliverImmediately: true)
                exit(0)
            }
            setupWindowChildMenu()
            let dnc = DistributedNotificationCenter.default()
            dnc.addObserver(self, selector: #selector(handlePerformance), name: kSettingsNotification, object: nil)
            if CommandLine.arguments.contains("--performance") { viewModel.selectedTab = .performance }
            dnc.addObserver(self, selector: #selector(handleFocusWindow), name: kFocusWindowNotification, object: nil)
            dnc.addObserver(self, selector: #selector(handleQuitAll), name: kQuitAllNotification, object: nil)
            viewModel.start()
            openMainWindow()
            return
        }

        // Default lightweight Zero-Metal Menu Bar Agent
        if !acquireLock("io.github.xnpty.NVControl.NVDriver.main.lock") {
            DistributedNotificationCenter.default().postNotificationName(kReopenMainNotification, object: nil, userInfo: nil, deliverImmediately: true)
            exit(0)
        }

        NSApp.setActivationPolicy(.accessory)
        let dnc = DistributedNotificationCenter.default()
        dnc.addObserver(self, selector: #selector(handleReopen), name: kReopenMainNotification, object: nil)
        dnc.addObserver(self, selector: #selector(handlePrefsChanged), name: kPrefsChangedNotification, object: nil)
        dnc.addObserver(self, selector: #selector(handleQuitAll), name: kQuitAllNotification, object: nil)

        loadAgentPrefs()
        setupMenuBarAgent()
        restartAgentPolling()

        if !CommandLine.arguments.contains("--background") {
            launchOrFocusUIWindow()
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        isUIWindowProcess
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if isUIWindowProcess {
            if !flag { openMainWindow() }
        } else {
            launchOrFocusUIWindow()
        }
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        DistributedNotificationCenter.default().removeObserver(self)
        if isUIWindowProcess {
            viewModel.shutdown()
            mainWindow?.contentViewController = nil
            mainWindow = nil
        } else {
            closeStatusPopover()
            agentPollTask?.cancel()
            if let p = uiWindowProcess, p.isRunning { p.terminate() }
        }
        releaseLock()
    }

    // MARK: - Window Child (--ui-window)

    private func setupWindowChildMenu() {
        let mainMenu = NSMenu()
        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        let closeTitle = (UserDefaults.standard.string(forKey: "NVControlNVD.language") == "en") ? "Close Window" : "Đóng cửa sổ (Thu gọn Menu Bar)"
        let quitTitle = (UserDefaults.standard.string(forKey: "NVControlNVD.language") == "en") ? "Quit NVControl Completely" : "Thoát hoàn toàn NVControl"
        appMenu.addItem(NSMenuItem(title: closeTitle, action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w"))
        appMenu.addItem(.separator())
        let quitItem = NSMenuItem(title: quitTitle, action: #selector(quitEntireApp), keyEquivalent: "q")
        quitItem.target = self
        appMenu.addItem(quitItem)
        appItem.submenu = appMenu
        mainMenu.addItem(appItem)
        NSApp.mainMenu = mainMenu
    }

    private func openMainWindow() {
        if let w = mainWindow {
            w.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        let host = NSHostingController(rootView: MainWindowView(viewModel: viewModel))
        host.sizingOptions = []
        let w = NSWindow(contentViewController: host)
        w.isReleasedWhenClosed = false
        w.title = "NVControl"
        w.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        w.titlebarAppearsTransparent = true
        w.titleVisibility = .hidden
        w.setContentSize(NSSize(width: 1080, height: 720))
        w.minSize = NSSize(width: 920, height: 620)
        w.backgroundColor = NSColor(NVTheme.canvasBg)
        w.center()
        w.delegate = self
        mainWindow = w
        NSApp.setActivationPolicy(.regular)
        w.autorecalculatesKeyViewLoop = false
        w.makeKeyAndOrderFront(nil)
        w.makeFirstResponder(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func windowWillClose(_ notification: Notification) {
        viewModel.isMainWindowVisible = false
        if isUIWindowProcess {
            viewModel.shutdown()
            mainWindow?.contentViewController = nil
            mainWindow = nil
            NSApp.terminate(nil)
        }
    }

    func windowDidBecomeKey(_ notification: Notification) {
        viewModel.synchronizeSettingsIfNeeded()
    }

    func windowDidChangeOcclusionState(_ notification: Notification) {
        guard let w = mainWindow else { return }
        viewModel.isMainWindowVisible = w.isVisible && !w.isMiniaturized && w.occlusionState.contains(.visible)
    }

    // MARK: - Lightweight Menu Bar Agent

    private func loadAgentPrefs() {
        agentLang = AppLanguage(rawValue: UserDefaults.standard.string(forKey: "NVControlNVD.language") ?? "vi") ?? .vi
        agentMode = MenuBarDisplayMode(rawValue: UserDefaults.standard.string(forKey: "NVControlNVD.menuBarMode") ?? "tempAndUtil") ?? .tempAndUtil
        agentPoll = TelemetryPollMode(rawValue: UserDefaults.standard.string(forKey: "NVControlNVD.pollMode") ?? "balanced") ?? .balanced
    }

    private func setupMenuBarAgent() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let btn = item.button {
            if let img = Bundle.main.image(forResource: NSImage.Name("MenuBarIcon")) {
                img.isTemplate = true
                img.size = NSSize(width: 18, height: 18)
                btn.image = img
                btn.imagePosition = .imageLeading
            } else {
                btn.image = NSImage(systemSymbolName: "cpu", accessibilityDescription: "NVControl")
            }
            btn.font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)
            btn.setAccessibilityLabel("NVControl")
            btn.target = self
            btn.action = #selector(toggleStatusPopover(_:))
            btn.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        statusItem = item
        updateAgentTitle()
    }

    private func updateAgentTitle() {
        guard let btn = statusItem?.button else { return }
        let title: String
        let t = agentTel.temperatureC.map { String(format: "%.0f°", $0) }
        let u = agentTel.gpuUtilPct.map { "\($0)%" }
        let w = agentTel.totalPowerW.map { String(format: "%.0fW", $0) }
        switch agentMode {
        case .iconOnly:
            title = ""
        case .tempOnly:
            title = t.map { " \($0)" } ?? ""
        case .tempAndUtil:
            let parts = [t, u].compactMap { $0 }.joined(separator: " ")
            title = parts.isEmpty ? "" : " \(parts)"
        case .tempAndPower:
            let parts = [t, w].compactMap { $0 }.joined(separator: " ")
            title = parts.isEmpty ? "" : " \(parts)"
        }
        if btn.title != title { btn.title = title }
    }

    private func restartAgentPolling() {
        agentPollTask?.cancel()
        agentPollTask = nil
        let panelOpen = statusPanel != nil
        guard let interval = agentPoll.menuInterval(mode: agentMode, panelOpen: panelOpen) else { return }
        // One sample drives both the title and the open panel. The panel has
        // already acquired its first reading for the initial size calculation.
        agentPollTask = Task { [weak self] in
            if panelOpen { try? await Task.sleep(for: interval) }
            while !Task.isCancelled, self != nil {
                let targetID = self?.popoverState?.gpu.registryEntryID
                let sample = await TelemetryReader.shared.sample(preferredEntryID: targetID)
                guard !Task.isCancelled else { return }
                if let self, !sample.hasSameReadings(as: agentTel) {
                    agentTel = sample
                    popoverState?.tel = sample
                    updateAgentTitle()
                }
                try? await Task.sleep(for: interval, tolerance: .milliseconds(100))
            }
        }
    }

    @objc private func toggleStatusPopover(_ sender: Any?) {
        if statusPanel != nil {
            closeStatusPopover()
            return
        }
        guard let btn = statusItem?.button,
              let btnWindow = btn.window else { return }

        loadAgentPrefs()
        let state = MenuBarPopoverState()
        state.gpu = NVDriverProbe.readGpuHardwareInfo(includeMetal: false)
        agentTel = NVDriverProbe.readLiveTelemetry(preferredEntryID: state.gpu.registryEntryID)
        updateAgentTitle()
        state.tel = agentTel
        state.language = agentLang
        popoverState = state

        let contentView = MenuBarPopoverView(
            state: state,
            onPerformance: { [weak self] in
                self?.closeStatusPopover()
                self?.launchOrFocusUIWindow(performance: true)
            },
            onOpenMain: { [weak self] in
                self?.closeStatusPopover()
                self?.launchOrFocusUIWindow()
            },
            onQuit: { [weak self] in
                self?.closeStatusPopover()
                self?.quitEntireApp()
            },
            onResize: { [weak self, weak state] height in
                guard let self, let state, self.popoverState === state else { return }
                self.resizeStatusPanel(to: height)
            }
        )

        let hosting = NSHostingController(rootView: contentView)
        hosting.sizingOptions = []
        let panelW = MenuBarPopoverView.width
        let measured = hosting.sizeThatFits(in: CGSize(width: panelW, height: 1000))
        let screenFrame = (btnWindow.screen ?? NSScreen.main)?.visibleFrame
            ?? NSScreen.screens.first?.visibleFrame
            ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let panelH = min(ceil(measured.height), screenFrame.height - 20)

        let btnRectInWin = btn.convert(btn.bounds, to: nil)
        let btnRectOnScreen = btnWindow.convertToScreen(btnRectInWin)

        var x = btnRectOnScreen.midX - (panelW / 2.0)
        x = max(screenFrame.minX + 8, min(x, screenFrame.maxX - panelW - 8))
        let topY = min(btnRectOnScreen.minY - 6, screenFrame.maxY - 6)
        let y = max(screenFrame.minY + 8, topY - panelH)
        let targetFrame = NSRect(x: round(x), y: round(y), width: panelW, height: panelH)

        let panel = MenuBarFloatingPanel(
            contentRect: targetFrame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.isReleasedWhenClosed = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        panel.isMovable = false
        panel.hidesOnDeactivate = false
        panel.appearance = NSAppearance(named: .darkAqua)
        panel.contentViewController = hosting
        panel.autorecalculatesKeyViewLoop = false
        panel.setFrame(targetFrame, display: true)
        panel.orderFrontRegardless()
        panel.makeKey()
        panel.makeFirstResponder(nil)
        statusPanel = panel

        restartAgentPolling()
        installClickDismissMonitors()
    }

    // The top of the panel stays attached to the status item when details open.
    private func resizeStatusPanel(to height: CGFloat) {
        guard let panel = statusPanel, let bounds = panel.screen?.visibleFrame, height > 0 else { return }
        var frame = panel.frame
        let next = min(height, frame.maxY - bounds.minY - 8)
        guard next > 0, abs(next - frame.height) >= 1 else { return }
        frame.origin.y = frame.maxY - next
        frame.size.height = next
        panel.setFrame(frame, display: true)
    }

    private func closeStatusPopover() {
        guard statusPanel != nil else { return }
        if let mon = globalClickMonitor {
            NSEvent.removeMonitor(mon)
            globalClickMonitor = nil
        }
        if let mon = localClickMonitor {
            NSEvent.removeMonitor(mon)
            localClickMonitor = nil
        }
        if let panel = statusPanel {
            panel.orderOut(nil)
            panel.contentViewController = nil
            panel.close()
            statusPanel = nil
        }
        popoverState = nil
        restartAgentPolling()
    }

    private func installClickDismissMonitors() {
        if let mon = globalClickMonitor {
            NSEvent.removeMonitor(mon)
            globalClickMonitor = nil
        }
        if let mon = localClickMonitor {
            NSEvent.removeMonitor(mon)
            localClickMonitor = nil
        }
        globalClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor in
                self?.closeStatusPopover()
            }
        }
        localClickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .keyDown]) { [weak self] event in
            guard let self, let panel = self.statusPanel else { return event }
            if event.type == .keyDown {
                if event.keyCode == 53 { // Escape
                    self.closeStatusPopover()
                    return nil
                }
                return event
            }
            if event.window === panel || event.window === self.statusItem?.button?.window {
                return event
            }
            self.closeStatusPopover()
            return event
        }
    }

    private func launchOrFocusUIWindow(performance: Bool = false) {
        if let p = uiWindowProcess, p.isRunning {
            DistributedNotificationCenter.default().postNotificationName(performance ? kSettingsNotification : kFocusWindowNotification, object: nil, userInfo: nil, deliverImmediately: true)
            return
        }
        guard let execURL = Bundle.main.executableURL else { return }
        let proc = Process()
        proc.executableURL = execURL
        proc.arguments = performance ? ["--ui-window", "--performance"] : ["--ui-window"]
        proc.terminationHandler = { [weak self] _ in
            Task { @MainActor in self?.uiWindowProcess = nil }
        }
        if (try? proc.run()) != nil {
            uiWindowProcess = proc
        }
    }

    @objc private func handleReopen() { launchOrFocusUIWindow() }
    @objc private func handlePerformance() {
        viewModel.selectedTab = .performance
        openMainWindow()
    }
    @objc private func handleFocusWindow() { openMainWindow() }
    @objc private func handleQuitAll() { NSApp.terminate(nil) }
    @objc private func handlePrefsChanged() {
        guard !isUIWindowProcess else { return }
        loadAgentPrefs()
        popoverState?.language = agentLang
        updateAgentTitle()
        restartAgentPolling()
    }
    @objc private func quitEntireApp() {
        DistributedNotificationCenter.default().postNotificationName(kQuitAllNotification, object: nil, userInfo: nil, deliverImmediately: true)
        NSApp.terminate(nil)
    }
}

@main
struct NVControlMain {
    static func main() {
        if CommandLine.arguments.dropFirst().first == "--check-metal-filter" {
            LaunchGPU.checkCurrentProcess()
            return
        }
        if CommandLine.arguments.dropFirst().first == "--probe-launch-gpus" {
            Task.detached {
                let devices = await LaunchGPU.scan()
                for device in devices {
                    let fields = [
                        device.preference.name, "registryID=\(device.id)", device.pciID.map { "PCI=\($0)" },
                        device.vramMiB.map { "VRAM=\($0) MiB" }, "unified=\(device.unifiedMemory)",
                        "lowPower=\(device.lowPower)", "removable=\(device.removable)",
                        "filter=\(device.verified)", "NVMTL=\(device.support.envKeys.count)"
                    ]
                    print(fields.compactMap { $0 }.joined(separator: " · "))
                }
                exit(0)
            }
            dispatchMain()
        }
        if CommandLine.arguments.contains("--probe") {
            let gpus = NVDriverProbe.listDetectedGpus()
            let gpu = NVDriverProbe.readGpuHardwareInfo()
            let tel = NVDriverProbe.readLiveTelemetry(preferredEntryID: gpu.registryEntryID)
            let matrix = NVDriverProbe.readVideoCodecMatrix(gpu: gpu)
            let av1 = NVDriverProbe.probeLiveAV1HardwareSession()
            let displays = LiveDisplayControl.activeDisplays()

            let kextBox = OSAllocatedUnfairLock(initialState: [LoadedKextInfo]())
            let sema = DispatchSemaphore(value: 0)
            Task.detached {
                let kexts = await NVDriverProbe.readLoadedKexts()
                kextBox.withLock { $0 = kexts }
                sema.signal()
            }
            _ = sema.wait(timeout: .now() + 5)
            let loadedKexts = kextBox.withLock { $0 }

            let support = DriverSupport.detect(gpu: gpu, loaded: loadedKexts)
            let bundles = NVDriverProbe.inspectDriverBundles(loadedKexts: loadedKexts, appleAvdPublished: matrix.appleAvdPublished)
            let nvk = NVKRuntimeProbe.detect()
            let h264Ltr = NVDriverProbe.probeLiveH264LTRHardwareDecode()
            let hevcEnc = NVDriverProbe.probeLiveHEVCHardwareEncode()
            let activeClients = NVDriverProbe.readActiveGpuClients(preferredEntryID: gpu.registryEntryID)

            print("macOS: \(ProcessInfo.processInfo.operatingSystemVersionString) (detectedGPUs=\(gpus.count))")
            print("GPU: \(gpu.chipName) (\(gpu.architecture.rawValue), \(gpu.smString), TPC=\(gpu.tpcCount), RT=\(gpu.rtCoreCount), VRAM=\(gpu.vramTotalMB > 0 ? "\(gpu.vramTotalMB) MiB" : "N/A"), BAR1=\(gpu.bar1MB > 0 ? "\(gpu.bar1MB) MiB" : "N/A"), WC=\(NVByteFormat.binary(gpu.bar1WcRingCapBytes)), VBIOS=\(gpu.vbiosRevision ?? "N/A"), Backlight=\(gpu.backlightBackend ?? "N/A"), GSP=\(gpu.reportedGsp.map(String.init) ?? "unknown"), TGP=\(gpu.reportedTgpMode.map(String.init) ?? "unknown"))")
            print("MetalFeatures: RT=\(gpu.supportsMetalRaytracing) ROG=\(gpu.supportsRasterOrderGroups)(CB\(gpu.fragmentInterlockCbuf)) MetalFXSpatial=\(gpu.supportsMetalFXSpatial) MetalFXTemporal=\(gpu.supportsMetalFXTemporal) GpuPolicy79=\(support.supportsGpuSelectionPolicy) ActiveClients=\(activeClients.count)")
            print("Telemetry: avail=\(tel.available) temp=\(tel.temperatureC.map { String(format: "%.0fC", $0) } ?? "N/A") power=\(tel.totalPowerW.map { String(format: "%.1fW", $0) } ?? "N/A")/\(tel.powerLimitW.map { String(format: "%.0fW", $0) } ?? "N/A") fan=\(tel.fanSpeedPct.map { "\($0)%" } ?? "N/A") core=\(tel.coreClockMHz.map { "\($0)MHz" } ?? "N/A") mem=\(tel.memoryClockMHz.map { "\($0)MHz" } ?? "N/A") pstate=\(tel.pstateLabel ?? "N/A") gpu=\(tel.gpuUtilPct.map { "\($0)%" } ?? "N/A") nvdec=\(tel.nvdecUtilPct.map { "\($0)%" } ?? "N/A") nvenc=\(tel.nvencUtilPct.map { "\($0)%" } ?? "N/A") activeVRAM=\(NVByteFormat.binary(tel.inUseVidMemoryBytes))")
            print("DriverSupport: total=\(support.keys.count) (env=\(support.envKeys.count), boot=\(support.bootKeys.count)) metal=\(support.metalVersion ?? "N/A") matchedKexts=\(support.matchedKexts.sorted().joined(separator: ","))")
            let bundleSummary = bundles.filter { $0.status != .optionalAbsent }
                .map { "\($0.name)=[\($0.status.rawValue)]" }
                .joined(separator: " ")
            print("Bundles: \(bundleSummary)")
            print("VideoCodecs: AppleAVD=\(matrix.appleAvdPublished) (\(matrix.appleAvdPublisher)) decode=\(matrix.hwDecodeCount)/\(matrix.totalDecodeCount) encode=\(matrix.hwEncodeCount)/\(matrix.totalEncodeCount)")
            for c in matrix.entries {
                print("  [\(c.supported ? "HW" : "--")] \(c.direction) \(c.name) (\(c.fourCC)): \(c.backend) · \(c.detail)")
            }
            print("AV1Probe: ok=\(av1.ok) detail=\(av1.detail)")
            print("H264LTRProbe: ok=\(h264Ltr.ok) detail=\(h264Ltr.detail)")
            print("HEVCEncodeProbe: ok=\(hevcEnc.ok) detail=\(hevcEnc.detail)")
            if nvk.hasAnyComponent {
                print("NVKRuntime: bridge=\(nvk.bridgePresent)(v\(nvk.bridgeVersion.map(String.init) ?? "?")) vulkan=\(nvk.isVulkanReady)(\(nvk.vulkanApiVersion ?? "—")) zink=\(nvk.isZinkReady) root=\(nvk.rootPath ?? "—") wsiKeys=\(nvk.wsiSupportedKeys.sorted().joined(separator: ","))")
            }
            for d in displays {
                let br = LiveDisplayControl.readBrightness(for: d.id).map { String(format: "%.0f%%", $0 * 100) } ?? "N/A"
                print("Display: \(d.name) (\(d.currentWidth)x\(d.currentHeight)@\(d.refreshHz)Hz, builtin=\(d.isBuiltin), colorSpace=\(d.colorSpaceName ?? "N/A"), brightness=\(br), modes=\(d.modes.count))")
            }
            return
        }
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.run()
    }
}
