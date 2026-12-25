import AppKit
import Foundation

final class AppCoordinator: NSObject, NSApplicationDelegate {
    private var settings = AppSettings.load()
    private let processManager = BackendProcessManager()
    private let backend = BackendClient()
    private let audioPlayer = GaplessAudioPlayer()
    private let scrollTracker = ScrollTracker()
    private let highlightWindow = HighlightOverlayWindow()
    private let selectionWindow = ZoneSelectionOverlayWindow()
    private let speedToast = SpeedToastWindow()
    private let hotKeyManager = LeftOptionHotKeyManager()
    private lazy var menuBar = MenuBarPopoverController(settings: settings)

    // Reading state
    private var lastScanLines: [OCRLinePayload] = []
    private var segments: [SegmentModel] = []
    private var currentIndex: Int = -1
    private var isPlaying: Bool = false
    private var isPaused: Bool = false
    private var isBusyScanning: Bool = false
    private var playbackGeneration: Int = 0
    private var preloadTasks: [Int: Task<TrimBounds, Error>] = [:]
    private var recentFingerprints: [String] = []
    private var optionClickMonitor: Any?
    private var localOptionClickMonitor: Any?
    private var sigTermSource: DispatchSourceSignal?
    private var sigIntSource: DispatchSourceSignal?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        installEditMenuForTextInputs()
        // Always disable auto-scroll & Accessibility nags per user workflow.
        settings.autoScrollAtBottom = false
        audioPlayer.setRate(settings.playbackRate)

        let port = processManager.startBackend()
        backend.updatePort(port)

        installSignalHandlers()
        wireCallbacks()
        scrollTracker.startMonitoring()
        startOptionClickMonitor()
        startLeftOptionHotKeys()

        if let zone = settings.readingZone {
            menuBar.setHasZone(true)
            menuBar.setStatus("待命", preview: "已记住上次阅读区，点击「开始跟读」即可从当前画面连续朗读", active: false)
            highlightWindow.alignToScreen(for: zone.cgRect)
        } else {
            menuBar.setHasZone(false)
            menuBar.setStatus("待命", preview: "点击「框选阅读区」划定 Notability 或浏览器正文区域，松手即读", active: false)
        }

        // Briefly open menu bar popover on first launch so user sees where ReadFlow lives.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
            self?.menuBar.showPopover()
        }

        Task { [weak self] in
            guard let self else { return }
            let healthy = await self.backend.waitForHealth(timeoutSeconds: 10.0)
            await MainActor.run { [weak self] in
                guard let self else { return }
                if !healthy {
                    self.menuBar.setStatus("服务异常", preview: "本地解析服务启动超时 (127.0.0.1:\(self.backend.portString))", active: false)
                }
            }
            if healthy {
                await self.refreshTTSConfigAndVoices(autoSelectEngine: nil)
            }
        }
    }

    private func installEditMenuForTextInputs() {
        let mainMenu = NSMenu()
        let editMenuItem = NSMenuItem()
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenuItem.submenu = editMenu
        mainMenu.addItem(editMenuItem)
        NSApp.mainMenu = mainMenu
    }

    private func refreshTTSConfigAndVoices(autoSelectEngine: String? = nil) async {
        async let voicesTask = try? backend.fetchVoices()
        async let configTask = try? backend.fetchTTSConfig()
        let (voices, cfg) = await (voicesTask, configTask)

        await MainActor.run { [weak self] in
            guard let self else { return }
            if let cfg {
                self.menuBar.vm.apiConfigured = cfg.configured
                self.menuBar.vm.aliyunConfigured = cfg.aliyun_configured ?? false
                self.menuBar.vm.apiMode = cfg.active_mode.isEmpty ? "v3" : cfg.active_mode
                self.menuBar.vm.apiKeyMasked = cfg.api_key_masked
                self.menuBar.vm.aliyunKeyMasked = cfg.aliyun_api_key_masked ?? ""
                if let m = cfg.aliyun_model, !m.isEmpty {
                    self.menuBar.vm.aliyunModel = m
                }
                if let rid = cfg.resource_id, !rid.isEmpty {
                    self.menuBar.vm.doubaoResourceId = rid
                }
                self.menuBar.vm.accessTokenMasked = cfg.access_token_masked
                if self.menuBar.vm.appIdInput.isEmpty && !cfg.app_id.isEmpty {
                    self.menuBar.vm.appIdInput = cfg.app_id
                }
            }
            if let voices {
                if let targetEngine = autoSelectEngine,
                   let match = voices.first(where: { $0.engine == targetEngine })
                {
                    self.settings.voice = match.id
                    self.settings.save()
                    self.invalidateAudioPreloads()
                }
                if !voices.contains(where: { $0.id == self.settings.voice }),
                   let fallback = voices.first
                {
                    self.settings.voice = fallback.id
                    self.settings.save()
                }
                self.menuBar.populateVoices(voices, selectedID: self.settings.voice)
            }
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        menuBar.showPopover()
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        scrollTracker.stopMonitoring()
        hotKeyManager.stop()
        if let optionClickMonitor {
            NSEvent.removeMonitor(optionClickMonitor)
        }
        if let localOptionClickMonitor {
            NSEvent.removeMonitor(localOptionClickMonitor)
        }
        audioPlayer.stop()
        processManager.stopBackend()
        settings.save()
    }

    private func installSignalHandlers() {
        signal(SIGTERM, SIG_IGN)
        let term = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        term.setEventHandler {
            NSApp.terminate(nil)
        }
        term.resume()
        sigTermSource = term

        signal(SIGINT, SIG_IGN)
        let sigint = DispatchSource.makeSignalSource(signal: SIGINT, queue: .main)
        sigint.setEventHandler {
            NSApp.terminate(nil)
        }
        sigint.resume()
        sigIntSource = sigint
    }

    private func wireCallbacks() {
        let vm = menuBar.vm

        vm.onSelectZone = { [weak self] in
            self?.menuBar.closePopover()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
                self?.beginNewZoneSelection()
            }
        }

        vm.onAdjustZone = { [weak self] in
            self?.menuBar.closePopover()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
                self?.toggleAdjustZone()
            }
        }

        vm.onPlayPause = { [weak self] in self?.togglePlayPause() }
        vm.onPrev = { [weak self] in self?.jumpRelative(-1) }
        vm.onNext = { [weak self] in self?.jumpRelative(1) }

        vm.onSpeedChange = { [weak self] rate in
            guard let self else { return }
            self.settings.playbackRate = rate
            self.settings.save()
            self.audioPlayer.setRate(rate)
            self.menuBar.updateSpeedDisplay(rate)
        }

        vm.onOpacityChange = { [weak self] op in
            guard let self else { return }
            self.settings.highlightOpacity = op
            self.settings.save()
            self.menuBar.vm.highlightOpacity = op
            self.highlightWindow.updateOpacityOnly(op)
        }

        vm.onOnlyChineseChange = { [weak self] on in
            guard let self else { return }
            self.settings.onlyChinese = on
            self.settings.save()
            self.menuBar.vm.onlyChinese = on
            self.reanalyzeCachedLinesKeepingPosition()
        }

        vm.onGranularityChange = { [weak self] gran in
            guard let self else { return }
            self.settings.granularity = gran
            self.settings.save()
            self.menuBar.vm.granularity = gran
            self.reanalyzeCachedLinesKeepingPosition()
        }

        vm.onVoiceChange = { [weak self] voice in
            guard let self else { return }
            self.settings.voice = voice
            self.settings.save()
            self.menuBar.vm.selectedVoice = voice
            self.invalidateAudioPreloads()
            if self.isPlaying && self.currentIndex >= 0 {
                self.prefetchWindow(from: self.currentIndex)
            }
        }

        vm.onPopoverOpened = { [weak self] in
            guard let self else { return }
            Task { [weak self] in
                await self?.refreshTTSConfigAndVoices(autoSelectEngine: nil)
            }
        }

        vm.onOpenWebSettings = { [weak self] in
            guard let self else { return }
            NSWorkspace.shared.open(self.backend.settingsURL)
        }

        vm.onSaveApiConfig = { [weak self] in
            guard let self else { return }
            let provider = self.menuBar.vm.apiProvider
            let mode = self.menuBar.vm.apiMode
            let apiKey = self.menuBar.vm.apiKeyInput.trimmingCharacters(in: .whitespacesAndNewlines)
            let aliyunKey = self.menuBar.vm.aliyunKeyInput.trimmingCharacters(in: .whitespacesAndNewlines)
            let aliyunModel = self.menuBar.vm.aliyunModel.trimmingCharacters(in: .whitespacesAndNewlines)
            let doubaoResId = self.menuBar.vm.doubaoResourceId.trimmingCharacters(in: .whitespacesAndNewlines)
            let appId = self.menuBar.vm.appIdInput.trimmingCharacters(in: .whitespacesAndNewlines)
            let token = self.menuBar.vm.accessTokenInput.trimmingCharacters(in: .whitespacesAndNewlines)

            self.menuBar.vm.apiSaving = true
            self.menuBar.vm.apiFeedback = ""
            self.menuBar.vm.apiFeedbackIsError = false
            self.menuBar.vm.onLayoutChange?()

            Task { [weak self] in
                guard let self else { return }
                do {
                    let res = try await self.backend.saveTTSConfig(
                        TTSConfigUpdatePayload(
                            provider: provider,
                            mode: mode,
                            api_key: apiKey,
                            app_id: appId,
                            access_token: token,
                            resource_id: doubaoResId.isEmpty ? "seed-tts-2.0" : doubaoResId,
                            aliyun_api_key: aliyunKey,
                            aliyun_model: aliyunModel.isEmpty ? "qwen-audio-3.1-tts-flash" : aliyunModel,
                            clear_keys: false
                        )
                    )
                    let okProvider = (provider == "aliyun") ? (res.aliyun_configured ?? false) : res.configured
                    await self.refreshTTSConfigAndVoices(autoSelectEngine: okProvider ? provider : nil)
                    await MainActor.run { [weak self] in
                        guard let self else { return }
                        self.menuBar.vm.apiSaving = false
                        self.menuBar.vm.apiKeyInput = ""
                        self.menuBar.vm.aliyunKeyInput = ""
                        self.menuBar.vm.accessTokenInput = ""
                        self.menuBar.vm.apiFeedbackIsError = !okProvider
                        let activeModelLabel = (provider == "aliyun") ? self.menuBar.vm.aliyunModel : self.menuBar.vm.doubaoResourceId
                        self.menuBar.vm.apiFeedback = okProvider
                            ? "已保存并生效（\(activeModelLabel)）✓"
                            : "尚未填入有效密钥，请检查后重试"
                        self.menuBar.vm.onLayoutChange?()
                    }
                } catch {
                    await MainActor.run { [weak self] in
                        guard let self else { return }
                        self.menuBar.vm.apiSaving = false
                        self.menuBar.vm.apiFeedbackIsError = true
                        self.menuBar.vm.apiFeedback = "保存失败：本地服务未响应"
                        self.menuBar.vm.onLayoutChange?()
                    }
                }
            }
        }

        vm.onTestApiVoice = { [weak self] in
            guard let self else { return }
            self.menuBar.vm.apiTesting = true
            self.menuBar.vm.apiFeedback = "正在合成试听..."
            self.menuBar.vm.apiFeedbackIsError = false
            self.menuBar.vm.onLayoutChange?()

            let voiceToTest = self.settings.voice
            Task { [weak self] in
                guard let self else { return }
                do {
                    let resp = try await self.backend.synthesize(
                        text: "你好，这是当前模型的试听测试，5 除以 2 等于 2.5。",
                        voice: voiceToTest
                    )
                    let url = URL(fileURLWithPath: resp.audio_path)
                    let bounds = try GaplessAudioPlayer.computeTrimBounds(url: url)
                    await MainActor.run { [weak self] in
                        guard let self else { return }
                        self.menuBar.vm.apiTesting = false
                        self.menuBar.vm.apiFeedbackIsError = (resp.engine_used == "edge" || resp.engine_used == "macos-say") && (self.menuBar.vm.aliyunConfigured || self.menuBar.vm.apiConfigured)
                        self.menuBar.vm.apiFeedback = "试听引擎：\(resp.engine_used)"
                        self.menuBar.vm.onLayoutChange?()
                        self.audioPlayer.playTrimmed(bounds, generation: self.playbackGeneration) {}
                    }
                } catch {
                    await MainActor.run { [weak self] in
                        guard let self else { return }
                        self.menuBar.vm.apiTesting = false
                        self.menuBar.vm.apiFeedbackIsError = true
                        self.menuBar.vm.apiFeedback = "试听失败，请检查密钥或模型名"
                        self.menuBar.vm.onLayoutChange?()
                    }
                }
            }
        }

        vm.onClearApiConfig = { [weak self] in
            guard let self else { return }
            let provider = self.menuBar.vm.apiProvider
            self.menuBar.vm.apiSaving = true
            self.menuBar.vm.apiFeedback = ""
            Task { [weak self] in
                guard let self else { return }
                do {
                    _ = try await self.backend.saveTTSConfig(
                        TTSConfigUpdatePayload(
                            provider: provider,
                            mode: "v3",
                            api_key: "",
                            app_id: "",
                            access_token: "",
                            resource_id: "seed-tts-2.0",
                            aliyun_api_key: "",
                            aliyun_model: "qwen-audio-3.1-tts-flash",
                            clear_keys: true
                        )
                    )
                    await self.refreshTTSConfigAndVoices(autoSelectEngine: nil)
                    await MainActor.run { [weak self] in
                        guard let self else { return }
                        self.menuBar.vm.apiSaving = false
                        self.menuBar.vm.apiKeyInput = ""
                        self.menuBar.vm.aliyunKeyInput = ""
                        self.menuBar.vm.appIdInput = ""
                        self.menuBar.vm.accessTokenInput = ""
                        self.menuBar.vm.apiFeedbackIsError = false
                        self.menuBar.vm.apiFeedback = "已清空当前平台密钥"
                        self.menuBar.vm.onLayoutChange?()
                    }
                } catch {
                    await MainActor.run { [weak self] in
                        guard let self else { return }
                        self.menuBar.vm.apiSaving = false
                        self.menuBar.vm.apiFeedbackIsError = true
                        self.menuBar.vm.apiFeedback = "清空失败"
                        self.menuBar.vm.onLayoutChange?()
                    }
                }
            }
        }

        vm.onRequestScreenPerm = {
            Task {
                _ = await VisionScanner.registerAndCheckScreenCapture()
            }
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
                NSWorkspace.shared.open(url)
            }
        }

        vm.onRelaunchApp = { [weak self] in
            guard let self else { return }
            Task { [weak self] in
                let ok = await VisionScanner.probeCapturePermission()
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    if ok {
                        self.menuBar.setPermissionMissing(false)
                        if let zone = self.settings.readingZone?.cgRect {
                            self.scanAndStart(in: zone, clickPoint: nil, useOverlapDedup: false)
                        } else {
                            self.menuBar.setStatus("已就绪", preview: "权限已生效，点击「框选」即可开始跟读", active: false)
                        }
                    } else {
                        // Process-level TCC refresh requires a clean relaunch of /Applications/ReadFlow.app.
                        let p = Process()
                        p.executableURL = URL(fileURLWithPath: "/usr/bin/open")
                        p.arguments = ["-n", "/Applications/ReadFlow.app"]
                        try? p.run()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                            NSApp.terminate(nil)
                        }
                    }
                }
            }
        }

        vm.onQuit = {
            NSApp.terminate(nil)
        }

        scrollTracker.onTrackingUpdate = { [weak self] dyNorm, _, isOffscreen, _ in
            guard let self,
                  let zone = self.settings.readingZone?.cgRect,
                  self.currentIndex >= 0,
                  self.currentIndex < self.segments.count
            else { return }
            let seg = self.segments[self.currentIndex]
            self.highlightWindow.updateHighlight(
                zone: zone,
                rects: seg.rects,
                dyNorm: dyNorm,
                opacity: self.settings.highlightOpacity,
                isOffscreen: isOffscreen
            )
        }
    }

    // MARK: - Zone Selection & Adjust

    private func beginNewZoneSelection() {
        stopPlayback(clearHighlight: true)
        selectionWindow.beginSelection(mode: .newSelection) { [weak self] newRect in
            guard let self else { return }
            guard let rect = newRect else {
                self.menuBar.setStatus("已取消", preview: "未修改当前阅读区", active: false)
                return
            }
            self.settings.readingZone = CodableRect(rect)
            self.settings.save()
            self.menuBar.setHasZone(true)
            self.recentFingerprints.removeAll()
            self.highlightWindow.flashZoneBorder(zone: rect, duration: 1.0)
            self.scanAndStart(in: rect, clickPoint: nil, useOverlapDedup: false)
        }
    }

    private func toggleAdjustZone() {
        if selectionWindow.isVisible {
            if let updated = selectionWindow.finishCurrentAdjustment() {
                settings.readingZone = CodableRect(updated)
                settings.save()
                menuBar.setHasZone(true)
                highlightWindow.flashZoneBorder(zone: updated, duration: 0.9)
                scanAndStart(in: updated, clickPoint: nil, useOverlapDedup: false)
            }
            return
        }
        guard let existing = settings.readingZone?.cgRect else {
            beginNewZoneSelection()
            return
        }
        stopPlayback(clearHighlight: false)
        selectionWindow.beginSelection(mode: .adjustExisting(existing)) { [weak self] updated in
            guard let self else { return }
            guard let rect = updated else {
                self.menuBar.setStatus("已取消", preview: "保持原阅读区不变", active: false)
                return
            }
            self.settings.readingZone = CodableRect(rect)
            self.settings.save()
            self.menuBar.setHasZone(true)
            self.highlightWindow.flashZoneBorder(zone: rect, duration: 0.9)
            self.menuBar.setStatus("待命", preview: "阅读区已更新，点击「开始跟读」从当前画面朗读", active: false)
        }
    }

    // MARK: - Playback Controls

    private func togglePlayPause() {
        // Case 1: Actively playing -> pause immediately (releases hardware cleanly).
        if isPlaying && !isPaused {
            audioPlayer.pause()
            isPaused = true
            menuBar.setPlaying(false)
            let prog = (currentIndex >= 0 && !segments.isEmpty) ? "\(currentIndex + 1)/\(segments.count)" : ""
            menuBar.setStatus("已暂停", progress: prog)
            return
        }

        // Case 2: Paused on an active visible sentence -> resume right where paused (keep panel open!).
        if isPaused && currentIndex >= 0 && currentIndex < segments.count && !scrollTracker.isOffscreen {
            audioPlayer.resume()
            isPaused = false
            menuBar.setPlaying(true)
            menuBar.setStatus("朗读中", progress: "\(currentIndex + 1)/\(segments.count)")
            return
        }

        guard let zone = settings.readingZone?.cgRect else {
            menuBar.closePopover()
            beginNewZoneSelection()
            return
        }

        // Case 3: Stopped or finished -> ALWAYS scan current visible screen fresh (keep panel open so user sees Pause!).
        scanAndStart(in: zone, clickPoint: nil, useOverlapDedup: false)
    }

    private func stopPlayback(clearHighlight: Bool) {
        playbackGeneration += 1
        isPlaying = false
        isPaused = false
        audioPlayer.stop()
        scrollTracker.setActiveBand(rects: [], enabled: false)
        menuBar.setPlaying(false)
        if clearHighlight {
            highlightWindow.clearHighlight()
        }
    }

    private func finishScreenCleanly() {
        stopPlayback(clearHighlight: true)
        currentIndex = -1
        menuBar.setHasSegments(!segments.isEmpty)
        menuBar.setStatus("本屏读完", progress: "", preview: "当前画面已读完 · 滑动翻页后点播放或 ⌥+单击继续", active: false)
    }

    private func invalidateAudioPreloads() {
        for (_, task) in preloadTasks {
            task.cancel()
        }
        preloadTasks.removeAll()
    }

    private func jumpRelative(_ delta: Int) {
        guard !segments.isEmpty else { return }
        var target = max(0, currentIndex) + delta
        if target < 0 { target = 0 }
        while target >= 0 && target < segments.count && segments[target].skip_auto {
            target += (delta >= 0 ? 1 : -1)
        }
        if target >= 0 && target < segments.count {
            playSegment(at: target, forceIncludeSkipped: true)
        }
    }

    // MARK: - Option + Click Jump & Continuous Flow

    private func formatRateToast(_ rate: Double) -> String {
        let rounded = (rate * 100).rounded() / 100
        if abs(rounded - rounded.rounded()) < 0.001 {
            return String(format: "%.1f×", rounded)
        }
        var s = String(format: "%.2f", rounded)
        while s.hasSuffix("0") { s.removeLast() }
        return s + "×"
    }

    private func stepSpeed(by delta: Double) {
        let next = max(0.75, min(2.5, ((settings.playbackRate + delta) * 100).rounded() / 100))
        settings.playbackRate = next
        settings.save()
        audioPlayer.setRate(next)
        menuBar.updateSpeedDisplay(next)
        if !menuBar.isPopoverShown {
            speedToast.show(message: "倍速 \(formatRateToast(next))", style: .taro)
        }
    }

    private func startLeftOptionHotKeys() {
        hotKeyManager.onPlayPause = { [weak self] in
            guard let self else { return }
            let wasPlaying = self.isPlaying && !self.isPaused
            self.togglePlayPause()
            if !self.menuBar.isPopoverShown {
                self.speedToast.show(
                    message: wasPlaying ? "⏸ 已暂停" : "▶ 继续跟读",
                    style: wasPlaying ? .mint : .sakura
                )
            }
        }
        hotKeyManager.onSpeedDelta = { [weak self] delta in
            self?.stepSpeed(by: delta)
        }
        hotKeyManager.onPrev = { [weak self] in
            self?.jumpRelative(-1)
        }
        hotKeyManager.onNext = { [weak self] in
            self?.jumpRelative(1)
        }
        hotKeyManager.onSelectZone = { [weak self] in
            self?.menuBar.closePopover()
            self?.beginNewZoneSelection()
        }
        hotKeyManager.start()
    }

    private func startOptionClickMonitor() {
        optionClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
            guard let self else { return }
            guard LeftOptionHotKeyManager.isPureLeftOption(event.modifierFlags) else { return }
            let clickPt = NSEvent.mouseLocation
            if let popFrame = self.menuBar.popoverWindowFrame, popFrame.contains(clickPt) {
                return
            }
            DispatchQueue.main.async {
                self.handleOptionClick(at: clickPt)
            }
        }
        localOptionClickMonitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
            guard let self else { return event }
            guard LeftOptionHotKeyManager.isPureLeftOption(event.modifierFlags) else { return event }
            let clickPt = NSEvent.mouseLocation
            if let popFrame = self.menuBar.popoverWindowFrame, popFrame.contains(clickPt) {
                return event
            }
            DispatchQueue.main.async {
                self.handleOptionClick(at: clickPt)
            }
            return nil
        }
    }

    private func handleOptionClick(at clickPt: CGPoint) {
        // If no zone exists OR user Left-Option-clicked outside the old zone (e.g. switched split-screen pane),
        // seamlessly relocate readingZone to the screen half containing the click and start reading!
        if settings.readingZone == nil || !settings.readingZone!.cgRect.contains(clickPt) {
            let screen = NSScreen.screens.first(where: { $0.frame.contains(clickPt) })?.visibleFrame
                ?? NSScreen.screens.first!.visibleFrame
            let isLeftHalf = clickPt.x < screen.midX
            let autoZone = CGRect(
                x: isLeftHalf ? screen.minX + 12 : screen.midX + 6,
                y: screen.minY + 18,
                width: screen.width * 0.5 - 18,
                height: screen.height - 36
            )
            settings.readingZone = CodableRect(autoZone)
            settings.save()
            menuBar.setHasZone(true)
            highlightWindow.flashZoneBorder(zone: autoZone, duration: 0.85)
            scanAndStart(in: autoZone, clickPoint: clickPt, useOverlapDedup: false)
            return
        }

        let zone = settings.readingZone!.cgRect

        // Instant match against visible segments when not scrolled away.
        if !segments.isEmpty && !scrollTracker.isOffscreen && !scrollTracker.didScrollSinceLastScan {
            if let hitIdx = findSegmentIndex(for: clickPt, in: zone, dyNorm: scrollTracker.currentDyNorm) {
                playSegment(at: hitIdx, forceIncludeSkipped: true)
                return
            }
        }

        scanAndStart(in: zone, clickPoint: clickPt, useOverlapDedup: false)
    }

    private func findSegmentIndex(for clickPt: CGPoint, in zone: CGRect, dyNorm: CGFloat) -> Int? {
        for (idx, seg) in segments.enumerated() {
            for norm in seg.rects {
                let r = ScreenCoords.normToAppKit(norm, in: zone, dyNorm: dyNorm).insetBy(dx: -4, dy: -4)
                if r.contains(clickPt) {
                    return idx
                }
            }
        }
        var bestIdx: Int?
        var bestDist = CGFloat.greatestFiniteMagnitude
        for (idx, seg) in segments.enumerated() {
            for norm in seg.rects {
                let r = ScreenCoords.normToAppKit(norm, in: zone, dyNorm: dyNorm)
                let dx = max(r.minX - clickPt.x, 0, clickPt.x - r.maxX)
                let dy = max(r.minY - clickPt.y, 0, clickPt.y - r.maxY)
                let dist = hypot(dx, dy)
                if dist < bestDist {
                    bestDist = dist
                    bestIdx = idx
                }
            }
        }
        return bestDist <= 32 ? bestIdx : nil
    }

    // MARK: - Scan, Layout Analysis & Continuous Reading Loop

    private func scanAndStart(in zone: CGRect, clickPoint: CGPoint?, useOverlapDedup: Bool) {
        guard !isBusyScanning else { return }
        isBusyScanning = true
        menuBar.setStatus("识别中", progress: "", preview: "正在识别阅读区文字...", active: false)

        // Exclude popover window ONLY if it happens to be open right now.
        let excludeRects: [CGRect] = menuBar.popoverWindowFrame.map { [$0] } ?? []
        let fingerprintsForDedup = useOverlapDedup ? recentFingerprints : []

        Task { [weak self] in
            defer {
                DispatchQueue.main.async { [weak self] in
                    self?.isBusyScanning = false
                }
            }
            guard let self else { return }

            do {
                let scan = try await VisionScanner.scan(zone: zone, excludeAppKitRects: excludeRects)
                await MainActor.run { [weak self] in
                    self?.menuBar.setPermissionMissing(false)
                }
                guard !scan.lines.isEmpty else {
                    await MainActor.run { [weak self] in
                        self?.stopPlayback(clearHighlight: true)
                        self?.currentIndex = -1
                        self?.menuBar.setStatus("未识别", preview: "当前区域未发现文字，请重新框选阅读区", active: false)
                    }
                    return
                }

                let analyzeResp = try await self.backend.analyze(
                    AnalyzeRequestPayload(
                        lines: scan.lines,
                        only_chinese: self.settings.onlyChinese,
                        clean_citations: true,
                        granularity: self.settings.granularity,
                        recent_fingerprints: fingerprintsForDedup
                    )
                )

                await MainActor.run { [weak self] in
                    guard let self else { return }
                    self.lastScanLines = scan.lines
                    self.segments = analyzeResp.segments
                    self.menuBar.setHasSegments(!self.segments.isEmpty)
                    self.invalidateAudioPreloads()
                    self.scrollTracker.updateReference(gray: scan.grayBuffer, zone: zone)

                    guard !self.segments.isEmpty else {
                        self.finishScreenCleanly()
                        return
                    }

                    var startIdx = 0
                    var forceFirst = false
                    if let cp = clickPoint, let hit = self.findSegmentIndex(for: cp, in: zone, dyNorm: 0) {
                        startIdx = hit
                        forceFirst = true
                    } else if useOverlapDedup {
                        startIdx = analyzeResp.recommended_start_index
                        if startIdx >= self.segments.count {
                            self.finishScreenCleanly()
                            return
                        }
                    } else {
                        while startIdx < self.segments.count && self.segments[startIdx].skip_auto {
                            startIdx += 1
                        }
                        if startIdx >= self.segments.count {
                            self.stopPlayback(clearHighlight: true)
                            self.currentIndex = -1
                            self.menuBar.setStatus("无中文", preview: "当前画面未找到中文句子（可关闭「仅读中文」）", active: false)
                            return
                        }
                    }

                    self.playSegment(at: startIdx, forceIncludeSkipped: forceFirst)
                }
            } catch {
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    self.stopPlayback(clearHighlight: false)
                    if VisionScanner.isPermissionError(error) {
                        self.menuBar.setPermissionMissing(true)
                        self.menuBar.setStatus("需授权", preview: "请在设置勾选粉紫图标 ReadFlow，再点「已开启·刷新」", active: false)
                        self.menuBar.showPopover()
                    } else {
                        self.menuBar.setStatus("出错", preview: "识别失败：\(error.localizedDescription)", active: false)
                    }
                }
            }
        }
    }

    private func reanalyzeCachedLinesKeepingPosition() {
        guard !lastScanLines.isEmpty, let zone = settings.readingZone?.cgRect else { return }
        let oldFP = (currentIndex >= 0 && currentIndex < segments.count) ? segments[currentIndex].fingerprint : ""
        let wasPlaying = isPlaying && !isPaused

        Task { [weak self] in
            guard let self,
                  let resp = try? await self.backend.analyze(
                      AnalyzeRequestPayload(
                          lines: self.lastScanLines,
                          only_chinese: self.settings.onlyChinese,
                          clean_citations: true,
                          granularity: self.settings.granularity,
                          recent_fingerprints: []
                      )
                  )
            else { return }

            await MainActor.run { [weak self] in
                guard let self else { return }
                self.segments = resp.segments
                self.invalidateAudioPreloads()
                guard !self.segments.isEmpty else {
                    self.finishScreenCleanly()
                    return
                }
                var newIdx = 0
                if !oldFP.isEmpty,
                   let match = self.segments.firstIndex(where: {
                       $0.fingerprint.contains(String(oldFP.prefix(6))) || oldFP.contains(String($0.fingerprint.prefix(6)))
                   }) {
                    newIdx = match
                }
                if wasPlaying {
                    self.playSegment(at: newIdx, forceIncludeSkipped: false)
                } else {
                    self.currentIndex = newIdx
                    self.highlightWindow.updateHighlight(
                        zone: zone,
                        rects: self.segments[newIdx].rects,
                        dyNorm: self.scrollTracker.currentDyNorm,
                        opacity: self.settings.highlightOpacity,
                        isOffscreen: self.scrollTracker.isOffscreen
                    )
                }
            }
        }
    }

    private func prefetchWindow(from startIdx: Int) {
        var count = 0
        var idx = startIdx
        while idx < segments.count && count < 4 {
            if idx == startIdx || !segments[idx].skip_auto {
                if preloadTasks[idx] == nil {
                    let seg = segments[idx]
                    let voice = settings.voice
                    let client = backend
                    preloadTasks[idx] = Task.detached(priority: .userInitiated) {
                        let resp = try await client.synthesize(text: seg.spoken_text, voice: voice)
                        let url = URL(fileURLWithPath: resp.audio_path)
                        return try GaplessAudioPlayer.computeTrimBounds(url: url)
                    }
                }
                count += 1
            }
            idx += 1
        }
    }

    private func recordFingerprint(_ fp: String) {
        guard fp.count >= 4 else { return }
        if recentFingerprints.last != fp {
            recentFingerprints.append(fp)
            if recentFingerprints.count > 24 {
                recentFingerprints.removeFirst(recentFingerprints.count - 24)
            }
        }
    }

    private func playSegment(at requestedIndex: Int, forceIncludeSkipped: Bool) {
        guard let zone = settings.readingZone?.cgRect else { return }
        var idx = requestedIndex
        if !forceIncludeSkipped {
            while idx < segments.count && segments[idx].skip_auto {
                idx += 1
            }
        }
        guard idx >= 0 && idx < segments.count else {
            handleEndOfBatch(in: zone)
            return
        }

        playbackGeneration += 1
        let gen = playbackGeneration
        currentIndex = idx
        isPlaying = true
        isPaused = false
        menuBar.setPlaying(true)

        let seg = segments[idx]
        recordFingerprint(seg.fingerprint)

        scrollTracker.setActiveBand(rects: seg.rects, enabled: true)
        highlightWindow.updateHighlight(
            zone: zone,
            rects: seg.rects,
            dyNorm: scrollTracker.currentDyNorm,
            opacity: settings.highlightOpacity,
            isOffscreen: scrollTracker.isOffscreen
        )
        menuBar.setStatus("朗读中", progress: "\(idx + 1)/\(segments.count)", preview: seg.raw_text, active: true)

        prefetchWindow(from: idx)

        let targetIdx = idx
        guard let task = preloadTasks[targetIdx] else { return }
        Task { [weak self] in
            do {
                let bounds = try await task.value
                await MainActor.run { [weak self] in
                    guard let self, gen == self.playbackGeneration, self.isPlaying, !self.isPaused else { return }
                    self.audioPlayer.playTrimmed(bounds, generation: gen) { [weak self] in
                        self?.handleSegmentFinished(finishedIndex: targetIdx, generation: gen)
                    }
                }
            } catch {
                await MainActor.run { [weak self] in
                    guard let self, gen == self.playbackGeneration else { return }
                    self.playSegment(at: targetIdx + 1, forceIncludeSkipped: false)
                }
            }
        }
    }

    private func handleSegmentFinished(finishedIndex: Int, generation: Int) {
        guard generation == playbackGeneration, isPlaying, !isPaused,
              let zone = settings.readingZone?.cgRect
        else { return }

        // If user scrolled far away to a completely different view and settled, re-scan new page seamlessly.
        if scrollTracker.isOffscreen && Date().timeIntervalSince(scrollTracker.lastUserScrollTime) > 0.35 {
            scanAndStart(in: zone, clickPoint: nil, useOverlapDedup: false)
            return
        }

        preloadTasks.removeValue(forKey: finishedIndex)

        var nextIdx = finishedIndex + 1
        while nextIdx < segments.count && segments[nextIdx].skip_auto {
            nextIdx += 1
        }

        if nextIdx < segments.count {
            playSegment(at: nextIdx, forceIncludeSkipped: false)
        } else {
            handleEndOfBatch(in: zone)
        }
    }

    private func handleEndOfBatch(in zone: CGRect) {
        // If user manually scrolled while listening, silently scan the newly revealed lines and continue!
        if scrollTracker.didScrollSinceLastScan || abs(scrollTracker.currentDyNorm) > 0.02 || scrollTracker.isOffscreen {
            scanAndStart(in: zone, clickPoint: nil, useOverlapDedup: true)
            return
        }
        // Otherwise current visible page is genuinely done — never repeat last sentence or nag Accessibility!
        finishScreenCleanly()
    }
}
