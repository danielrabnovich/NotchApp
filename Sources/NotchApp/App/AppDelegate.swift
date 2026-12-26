import AppKit
import Combine

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var controllers: [NotchWindowController] = []
    private let mouse = MouseTracker()
    private var statusItem: NSStatusItem?
    private var cancellables = Set<AnyCancellable>()
    private let settings = AppSettings.shared

    /// notchapp://settings/<page> links (from help answers, or anywhere else) open that page.
    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls { HelpBrain.open(url) }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // First, before anything checks or asks for a permission: grants left from another signature.
        Permissions.repairAfterResign()
        // Opened copies of sealed files (DataVault) left by the last run, then the data key, fetched
        // in the background: stores that read sealed files load once it's there.
        DataVault.removeOpenedCopies()
        DataVault.prepare()
        // Before anything it can switch off starts (now playing, the notification mirror).
        _ = RemoteSwitches.shared
        installEditMenu()
        Presence.shared.start()
        XcodeBuilds.shared.start()
        Breaks.shared.start()
        PowerHistory.shared.start()
        LockScreenPlayer.shared.start()
        RoutingMemory.shared.start()
        UnslothServer.shared.stopLeftBehind()
        UnslothServer.shared.refresh()  // starts when a request needs it
        SelectionPill.shared.start()
        MediaController.shared.start()
        AudioOutputManager.shared.start()
        BatteryMonitor.shared.start()
        HUDController.shared.start()
        ShelfStore.shared.load()
        TaskStore.shared.load()
        ScreenshotWatcher.shared.start()
        CalendarManager.shared.start()
        SystemMonitor.shared.start()
        LiveActivities.shared.start()
        AudioSpectrum.shared.start()
        AppIndex.shared.refreshIfNeeded()
        AppIndex.shared.watch()
        ScratchpadStore.shared.load()
        MacSync.shared.start() // Tasks and Notes with the iPhone, when signed for iCloud.
        DownloadsStore.shared.start()
        TaildropService.shared.start()
        HotKeys.shared.start()
        WorkflowStore.shared.start()
        UpdateChecker.shared.start()
        MouseUtilities.shared.start()
        HyperKey.shared.start()
        VisualSearch.shared.start()
        ImageIndex.shared.start()
        Cleaner.shared.start()
        ClipboardHistory.shared.start()
        FinderTextPaste.shared.start()
        NotificationMirror.shared.apply()
        DeviceBatteries.shared.start()
        CableMonitor.shared.start()
        PrivacyMonitor.shared.start()
        AgentMonitor.shared.start()
        GitHubService.shared.start()
        VercelService.shared.start()
        LinearService.shared.start()
        RepoMonitor.shared.start()
        SentryService.shared.start()
        LidSleep.set(disabled: false)   // puts lid sleep back if NotchApp was force quit mid-session
        FrontmostTracker.shared.start()
        Recall.shared.start()
        AppActions.shared.start()
        ShortcutsApp.shared.refreshIfStale()
        // Before Home first opens, so the weather's there when it does.
        if settings.calendarEnabled || settings.tasksEnabled, settings.homeCards.contains(where: { $0.card == .weather }) {
            TodayWeather.shared.refreshIfStale()
        }
        HeatWatcher.shared.start()
        LeaveBy.shared.start()
        SoundAlerts.shared.start()
        // A download run where it landed moves itself to Applications first; then, on the very
        // first launch, the welcome window (and only that: it ends by opening the notch).
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
            AppLocation.offerMoveIfNeeded()
            Onboarding.showIfNeeded()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { CrashReports.checkAtLaunch() }
        // Chats kept in the clear by versions before encryption at rest are sealed now, not only
        // once a chat is next opened: loading the history saves it again, sealed (one writer, so a
        // chat finished meanwhile can't be overwritten by an older copy).
        _ = ChatStore.shared
        AppUpdater.shared.start()
        RemoteSwitches.shared.start()
        MeetingMonitor.shared.start()
        ProgressCenter.shared.start()
        CommandBridge.shared.start()
        AgentHooks.shared.repairIfMoved()
        Tips.shared.start()
        settings.$screenshotSearch.removeDuplicates().sink { on in
            DispatchQueue.main.async { ScreenshotText.shared.apply(on) }
        }.store(in: &cancellables)
        // Tools' alerts belong to Tools: with it off, its page (and their switches) is hidden.
        settings.$devServerAlerts.combineLatest(settings.$toolsEnabled).map { $0 && $1 }.removeDuplicates().sink { on in
            DispatchQueue.main.async { DevServerWatcher.shared.apply(on) }
        }.store(in: &cancellables)
        settings.$connectionAlerts.combineLatest(settings.$toolsEnabled).map { $0 && $1 }.removeDuplicates().sink { on in
            DispatchQueue.main.async { ConnectionWatcher.shared.apply(on) }
        }.store(in: &cancellables)
        settings.$agentsEnabled.combineLatest(settings.$agentAlerts, settings.$agentsKeepAwake).sink { _ in
            DispatchQueue.main.async { AgentMonitor.shared.update() }
        }.store(in: &cancellables)
        // The clipboard is watched for its history, and for links to clean.
        settings.$clipboardHistory.combineLatest(settings.$cleanLinks).sink { history, clean in
            DispatchQueue.main.async { ClipboardHistory.shared.apply(history || clean) }
        }.store(in: &cancellables)
        settings.$privacyAlerts.combineLatest(settings.$toolsEnabled).sink { _ in
            DispatchQueue.main.async { PrivacyMonitor.shared.update() }
        }.store(in: &cancellables)
        settings.$mixerEnabled.removeDuplicates().sink { enabled in
            DispatchQueue.main.async { AudioMixer.shared.setEnabled(enabled) }
        }.store(in: &cancellables)
        AssistantStore.shared.refreshStatus()
        BriefingService.shared.start()

        rebuildWindows()

        NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
            .debounce(for: .milliseconds(300), scheduler: RunLoop.main)
            .sink { [weak self] _ in self?.rebuildWindows() }
            .store(in: &cancellables)

        // @Published fires before the value is stored, so rebuild on the next runloop turn.
        settings.$displayMode.dropFirst().sink { [weak self] _ in
            DispatchQueue.main.async { self?.rebuildWindows() }
        }.store(in: &cancellables)
        settings.$showFakeNotch.dropFirst().sink { [weak self] _ in
            DispatchQueue.main.async { self?.rebuildWindows() }
        }.store(in: &cancellables)

        settings.$showMenuBarIcon
            .sink { [weak self] show in self?.updateStatusItem(show) }
            .store(in: &cancellables)

        mouse.onShake = { p in ShelfTray.shared.shaken(at: p) }
        ShelfTray.shared.isOverNotch = { [weak self] p in self?.controllers.contains { $0.takesDrag(at: p) } ?? false }
        mouse.start { [weak self] kind in
            self?.controllers.forEach { $0.handleMouse(kind) }
            ShelfTray.shared.handleMouse()
        }

        GuideRemote.clearStepPictures()
        DebugHooks.install { [weak self] in self?.controllers ?? [] }
        // Build the search glow while nothing is happening, not in the first open's first frame.
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { SearchGlow.prewarm() }

        if !settings.hasLaunchedBefore { settings.hasLaunchedBefore = true }
    }

    // MARK: Pushes (iCloud: the phone changed something, or asks this Mac to wake)

    func application(_ application: NSApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        DebugHooks.log("PUSH registered")
    }

    func application(_ application: NSApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        DebugHooks.log("PUSH registration failed: \(error.localizedDescription)")
    }

    func application(_ application: NSApplication, didReceiveRemoteNotification userInfo: [String: Any]) {
        DebugHooks.log("PUSH received")
        Task { await MacSync.shared.syncNow() }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        SettingsWindowController.shared.show()
        return true
    }

    /// Quitting mid-conversion or mid-download asks first: either would be lost.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let converting = MediaConverter.shared.jobs.filter(\.isActive).count
        let downloading = VideoDownloader.shared.jobs.filter(\.isActive).count
        guard converting + downloading > 0 else { return .terminateNow }
        let what = [converting > 0 ? (converting == 1 ? "a conversion" : "\(converting) conversions") : nil,
                    downloading > 0 ? (downloading == 1 ? "a download" : "\(downloading) downloads") : nil].compactMap { $0 }
        let alert = NSAlert()
        alert.messageText = "Quit NotchApp?"
        alert.informativeText = "It's still working on \(what.joined(separator: " and ")). Quitting stops \(converting + downloading == 1 ? "it" : "them")"
            + (converting > 0 ? ", and unfinished conversions are deleted." : ".")
        alert.addButton(withTitle: "Keep Working")
        alert.addButton(withTitle: "Quit Anyway").hasDestructiveAction = true
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertSecondButtonReturn else { return .terminateCancel }
        MediaConverter.shared.stopAll { NSApp.reply(toApplicationShouldTerminate: true) }
        return .terminateLater
    }

    func applicationWillTerminate(_ notification: Notification) {
        MediaController.shared.stop()
        UnslothServer.shared.stop()
        AudioMixer.shared.stop()
        KeepAwake.shared.stop(announce: false)
        LidSleep.restoreNow()
        CommandBridge.shared.stop()
        HyperKey.shared.stop()
        MacSync.shared.flushBeforeQuit()
        DataVault.removeOpenedCopies()
    }

    // MARK: - Windows

    private func rebuildWindows() {
        controllers.forEach { $0.close() }
        controllers = targetScreens().map { NotchWindowController(screen: $0) }
        NotchPresenter.shared.primary = controllers.first?.viewModel
    }

    private func targetScreens() -> [NSScreen] {
        let screens = NSScreen.screens
        let notched = screens.filter(\.hasNotch)
        let allowFake = settings.showFakeNotch
        switch settings.displayMode {
        case .notched:
            if !notched.isEmpty { return notched }
            return allowFake ? Array(screens.prefix(1)) : []
        case .main:
            guard let primary = screens.first else { return [] }
            return (primary.hasNotch || allowFake) ? [primary] : []
        case .all:
            return screens.filter { $0.hasNotch || allowFake }
        }
    }

    // MARK: - Menu bar icon

    private func updateStatusItem(_ show: Bool) {
        if show, statusItem == nil {
            let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
            item.button?.image = NSImage(systemSymbolName: "rectangle.topthird.inset.filled", accessibilityDescription: "NotchApp")
            let menu = NSMenu()
            menu.addItem(withTitle: "Settings…", action: #selector(openSettings), keyEquivalent: ",").target = self
            menu.addItem(.separator())
            menu.addItem(withTitle: "Quit NotchApp", action: #selector(quit), keyEquivalent: "q").target = self
            item.menu = menu
            statusItem = item
        } else if !show, let item = statusItem {
            NSStatusBar.system.removeStatusItem(item)
            statusItem = nil
        }
    }

    @objc private func openSettings() { SettingsWindowController.shared.show() }
    @objc private func quit() { NSApp.terminate(nil) }

    /// ⌘, opens Settings. ⌘C, ⌘V, ⌘X, ⌘A and ⌘Z reach text views through the main menu's Edit items. An app without a
    /// menu bar has none, so copying in the notch only worked from the right-click menu. This menu is
    /// never shown; it's there for the shortcuts.
    private func installEditMenu() {
        let main = NSMenu()
        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        // ⌘, opens Settings, like any Mac app (from the notch, or Settings itself).
        appMenu.addItem(withTitle: "Settings…", action: #selector(openSettings), keyEquivalent: ",").target = self
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Quit NotchApp", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        main.addItem(appItem)

        let editItem = NSMenuItem()
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        let redo = edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = edit
        main.addItem(editItem)
        NSApp.mainMenu = main
    }
}
