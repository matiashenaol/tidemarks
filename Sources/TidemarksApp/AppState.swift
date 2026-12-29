import Foundation
import AppKit
import SwiftUI
import ServiceManagement
import UniformTypeIdentifiers
import TidemarksCore

@MainActor
final class AppState: ObservableObject {
    enum Tab: String, CaseIterable, Identifiable {
        case overview = "Overview"
        case tabs = "Tab Groups"
        case extensions = "Extensions"
        case duplicates = "Duplicates"
        case conflicts = "Conflicts"
        case backups = "Backups"
        case history = "History"
        case settings = "Settings"

        var id: String { rawValue }
        var icon: String {
            switch self {
            case .overview: return "arrow.triangle.2.circlepath"
            case .tabs: return "square.stack"
            case .extensions: return "puzzlepiece.extension"
            case .duplicates: return "doc.on.doc"
            case .conflicts: return "exclamationmark.triangle"
            case .backups: return "clock.arrow.circlepath"
            case .history: return "list.bullet.rectangle"
            case .settings: return "gearshape"
            }
        }
    }

    @Published var selectedTab: Tab = .overview
    @Published var language: AppLanguage = .system {
        didSet {
            try? store.setKV("app_language", language.rawValue)
        }
    }
    @Published var availability: [SourceID: BrowserAvailability] = [
        .safari: .permissionRequired("Checking..."),
        .chrome: .extensionNotConnected("Checking..."),
        .brave: .notInstalled,
    ]
    @Published var currentPlan: SyncPlan?
    @Published var isBusy = false
    @Published var statusBanner: (isError: Bool, message: String)?
    @Published var history: [SyncHistoryEntry] = []
    @Published var conflicts: [SyncConflict] = []
    @Published var backups: [BackupRecord] = []
    @Published var duplicateGroups: [DuplicateGroup] = []
    @Published var openTabs: [BrowserTab] = []
    @Published var savedTabGroups: [SavedTabGroup] = []
    @Published var chromiumExtensions: [ChromiumExtensionInfo] = []
    @Published var isLowPowerModeEnabled: Bool = ProcessInfo.processInfo.isLowPowerModeEnabled
    @Published var showQuickSearch = false
    @Published var firstSyncStrategy: FirstSyncStrategy = .safeUnion
    @Published var preferredMaster: SourceID = .chrome {
        didSet {
            try? store.setKV("preferred_master", preferredMaster.rawValue)
        }
    }
    @Published var hasCompletedFirstSync = false

    // v2.0 User-configurable feature toggles
    @Published var enableQuickSearch = true {
        didSet { try? store.setKV("enable_quick_search", enableQuickSearch ? "1" : "0") }
    }
    @Published var enableTabGroups = true {
        didSet { try? store.setKV("enable_tab_groups", enableTabGroups ? "1" : "0") }
    }
    @Published var enableExtensionsSync = true {
        didSet { try? store.setKV("enable_extensions_sync", enableExtensionsSync ? "1" : "0") }
    }
    @Published var syncToolbar = true {
        didSet { try? store.setKV("sync_toolbar", syncToolbar ? "1" : "0") }
    }
    @Published var syncOther = true {
        didSet { try? store.setKV("sync_other", syncOther ? "1" : "0") }
    }
    @Published var excludedFoldersText = "" {
        didSet { try? store.setKV("excluded_folders", excludedFoldersText) }
    }
    @Published var notifySafariICloud = true {
        didSet {
            safariSource.notifyCloudSyncAgent = notifySafariICloud
            try? store.setKV("notify_safari_icloud", notifySafariICloud ? "1" : "0")
        }
    }
    @Published var wakeClosedBrowsersOnSync = false {
        didSet {
            try? store.setKV("wake_closed_browsers", wakeClosedBrowsersOnSync ? "1" : "0")
        }
    }
    @Published var showOnboarding = false
    @Published var nativeBridgeInstalled = false
    @Published var autoSyncEnabled = false {
        didSet {
            try? store.setKV("auto_sync_enabled", autoSyncEnabled ? "1" : "0")
            restartAutoSyncTimer()
        }
    }
    @Published var autoSyncIntervalMinutes: Int = 5 {
        didSet {
            try? store.setKV("auto_sync_interval_minutes", String(autoSyncIntervalMinutes))
            restartAutoSyncTimer()
        }
    }
    @Published var autoCheckUpdates: Bool = true {
        didSet {
            try? store.setKV("auto_check_updates", autoCheckUpdates ? "1" : "0")
        }
    }
    @Published var keepInMenuBar: Bool = true {
        didSet {
            try? store.setKV("keep_in_menu_bar", keepInMenuBar ? "1" : "0")
            UserDefaults.standard.set(keepInMenuBar, forKey: "keep_in_menu_bar")
        }
    }
    @Published var launchAtLogin: Bool = false {
        didSet {
            applyLaunchAtLogin(launchAtLogin)
        }
    }
    @Published var updateStatus: UpdateCheckResult = .idle
    @Published var dismissedUpdateVersion: String?

    private var autoSyncTask: Task<Void, Never>?
    private var safariObservers: [NSObjectProtocol] = []
    private var powerStateObserver: NSObjectProtocol?
    private var isTriggeringSafariICloudSync = false
    private var isQuitAndSyncInProgress = false
    private var wokenBrowsersPendingClose: [SourceID] = []

    let store: StateStore
    let engine: SyncEngine
    let bridgeServer: BridgeServer
    let safariSource: SafariStore
    let chromeSource: ChromiumBridgeSource
    let braveSource: ChromiumBridgeSource
    let firefoxSource: ChromiumBridgeSource
    let edgeSource: ChromiumBridgeSource
    let vivaldiSource: ChromiumBridgeSource
    let arcSource: ChromiumBridgeSource
    let operaSource: ChromiumBridgeSource
    let operaGXSource: ChromiumBridgeSource

    init() {
        do {
            self.store = try StateStore()
            self.engine = try SyncEngine(store: store)
        } catch {
            fatalError("Failed to initialize Tidemarks state store: \(error)")
        }

        self.bridgeServer = BridgeServer()
        self.safariSource = SafariStore()
        self.chromeSource = ChromiumBridgeSource(id: .chrome, bridge: bridgeServer)
        self.braveSource = ChromiumBridgeSource(id: .brave, bridge: bridgeServer)
        self.firefoxSource = ChromiumBridgeSource(id: .firefox, bridge: bridgeServer)
        self.edgeSource = ChromiumBridgeSource(id: .edge, bridge: bridgeServer)
        self.vivaldiSource = ChromiumBridgeSource(id: .vivaldi, bridge: bridgeServer)
        self.arcSource = ChromiumBridgeSource(id: .arc, bridge: bridgeServer)
        self.operaSource = ChromiumBridgeSource(id: .opera, bridge: bridgeServer)
        self.operaGXSource = ChromiumBridgeSource(id: .operaGX, bridge: bridgeServer)

        bridgeServer.onConnectionChange = { [weak self] in
            Task { @MainActor in
                await self?.refreshStatus()
            }
        }
        bridgeServer.onBookmarksChanged = { [weak self] _ in
            Task { @MainActor in
                await self?.refreshStatus()
                await self?.runAutoSyncTick()
            }
        }
        bridgeServer.onSyncRequested = { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                if (try? self.store.loadBaseTree()) != nil {
                    _ = await self.runSyncCycle(userInitiated: true)
                } else {
                    await self.prepareSync()
                }
            }
        }

        do {
            try bridgeServer.start()
        } catch {
            self.statusBanner = (true, "Local bridge socket failed to start: \(error.localizedDescription)")
        }

        self.showOnboarding = (try? store.getKV("onboarding_done")) != "1"
        if let savedLang = try? store.getKV("app_language"), let parsed = AppLanguage(rawValue: savedLang) {
            self.language = parsed
        }
        self.autoSyncEnabled = (try? store.getKV("auto_sync_enabled")) == "1"
        if let savedInterval = try? store.getKV("auto_sync_interval_minutes"), let mins = Int(savedInterval), [2, 5, 15, 30].contains(mins) {
            self.autoSyncIntervalMinutes = mins
        }
        if let savedUpdateCheck = try? store.getKV("auto_check_updates") {
            self.autoCheckUpdates = (savedUpdateCheck == "1")
        }
        if let v = try? store.getKV("enable_quick_search") { self.enableQuickSearch = (v == "1") }
        if let v = try? store.getKV("enable_tab_groups") { self.enableTabGroups = (v == "1") }
        if let v = try? store.getKV("enable_extensions_sync") { self.enableExtensionsSync = (v == "1") }
        if let v = try? store.getKV("sync_toolbar") { self.syncToolbar = (v == "1") }
        if let v = try? store.getKV("sync_other") { self.syncOther = (v == "1") }
        if let v = try? store.getKV("excluded_folders") { self.excludedFoldersText = v }
        if let v = try? store.getKV("notify_safari_icloud") {
            self.notifySafariICloud = (v == "1")
            self.safariSource.notifyCloudSyncAgent = self.notifySafariICloud
        }
        if let v = try? store.getKV("wake_closed_browsers") {
            self.wakeClosedBrowsersOnSync = (v == "1")
        }
        if let v = try? store.getKV("preferred_master"), let savedMaster = SourceID(rawValue: v) {
            self.preferredMaster = savedMaster
        }
        if let savedMenuBar = try? store.getKV("keep_in_menu_bar") {
            self.keepInMenuBar = (savedMenuBar == "1")
        } else {
            self.keepInMenuBar = true
        }
        UserDefaults.standard.set(self.keepInMenuBar, forKey: "keep_in_menu_bar")
        self.launchAtLogin = (SMAppService.mainApp.status == .enabled)
        // Automatically install/update Native Messaging manifests silently on every launch
        // so users never have to click technical "Register Bridge" buttons.
        try? NativeMessagingInstaller.install(bridgeBinaryPath: resolvedBridgeBinaryPath())
        self.nativeBridgeInstalled = NativeMessagingInstaller.isInstalled(for: .chrome) || NativeMessagingInstaller.isInstalled(for: .brave)

        reloadStoredData()
        self.safariSource.onCloudChangesWritten = { [weak self] in
            Task { @MainActor [weak self] in
                self?.markSafariICloudSyncPending()
            }
        }
        Task {
            await refreshStatus()
            // Automatically push any previously unsynced local Safari bookmarks up to iCloud/iPhone
            if self.notifySafariICloud && !SafariStore.isSafariRunning() {
                _ = try? self.safariSource.enqueuePendingICloudUploadsIfNeeded()
            } else if self.notifySafariICloud && SafariStore.isSafariRunning() {
                await self.flushPendingSafariICloudSyncIfNeeded(launchSafariHiddenIfClosed: false)
            }
        }
        restartAutoSyncTimer()
        setupSafariLifecycleObservers()
        powerStateObserver = NotificationCenter.default.addObserver(
            forName: Notification.Name.NSProcessInfoPowerStateDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.isLowPowerModeEnabled = ProcessInfo.processInfo.isLowPowerModeEnabled
            }
        }
        if autoCheckUpdates {
            Task { await checkForUpdates(silent: true) }
        }
    }

    var t: L10n { L10n(language) }

    var allSources: [any BookmarkSource] {
        [safariSource, chromeSource, braveSource, firefoxSource, edgeSource, vivaldiSource, arcSource, operaSource, operaGXSource]
    }

    /// Core browsers (Safari, Chrome, Brave) are ALWAYS visible; Edge, Vivaldi, and Arc appear automatically when installed.
    var visibleSources: [SourceID] {
        SourceID.allCases.filter { sid in
            if sid.isCoreBrowser { return true }
            if let avail = availability[sid], avail != .notInstalled { return true }
            return false
        }
    }

    var readySources: [any BookmarkSource] {
        allSources.filter { availability[$0.id]?.isReady == true }
    }

    var unresolvedConflictCount: Int {
        conflicts.filter { $0.severity == .unresolved }.count
    }

    var currentSyncFilter: SyncFilter {
        let excluded = excludedFoldersText
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        return SyncFilter(syncToolbar: syncToolbar, syncOther: syncOther, excludedFolders: excluded)
    }

    var visibleTabs: [Tab] {
        Tab.allCases.filter { tab in
            if tab == .tabs && !enableTabGroups { return false }
            if tab == .extensions && !enableExtensionsSync { return false }
            return true
        }
    }

    func reloadStoredData() {
        history = (try? store.loadHistory(limit: 50)) ?? []
        conflicts = (try? store.loadConflicts(includeResolved: true)) ?? []
        backups = (try? store.loadBackups(limit: 100)) ?? []
        let base = try? store.loadBaseTree()
        hasCompletedFirstSync = (base != nil)
        duplicateGroups = base.map { DuplicateScanner.scan(tree: $0) } ?? []
        if let rawGroups = try? store.getKV("saved_tab_groups"), let data = rawGroups.data(using: .utf8) {
            let dec = JSONDecoder()
            dec.dateDecodingStrategy = .iso8601
            savedTabGroups = (try? dec.decode([SavedTabGroup].self, from: data)) ?? []
        }
    }

    func searchBookmarks(query: String) -> [BookmarkSearchResult] {
        guard let base = try? store.loadBaseTree() else { return [] }
        return BookmarkSearcher.search(query: query, in: base)
    }

    func refreshOpenTabs() async {
        var collected: [BrowserTab] = BrowserLauncher.readSafariOpenTabs()
        for src in readySources where src.id != .safari {
            if let tabs = try? await bridgeServer.getTabs(source: src.id) {
                collected.append(contentsOf: tabs)
            }
        }
        self.openTabs = collected
    }

    func saveCurrentTabsAsGroup(name: String) {
        guard !openTabs.isEmpty else { return }
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let group = SavedTabGroup(
            name: cleanName.isEmpty ? "Session \(Date().formatted(date: .abbreviated, time: .shortened))" : cleanName,
            tabs: openTabs
        )
        savedTabGroups.insert(group, at: 0)
        persistTabGroups()
    }

    func deleteTabGroup(id: String) {
        savedTabGroups.removeAll { $0.id == id }
        persistTabGroups()
    }

    private func persistTabGroups() {
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        if let data = try? enc.encode(savedTabGroups) {
            try? store.setKV("saved_tab_groups", String(decoding: data, as: UTF8.self))
        }
    }

    func openTabs(_ tabs: [BrowserTab], in browser: SourceID) async {
        let urls = tabs.compactMap { URL(string: $0.url) }
        guard !urls.isEmpty else { return }
        if browser != .safari && bridgeServer.clientInfo(for: browser) != nil {
            do {
                try await bridgeServer.openTabs(source: browser, urls: urls.map(\.absoluteString))
                return
            } catch {}
        }
        BrowserLauncher.open(urls: urls, in: browser)
    }

    func refreshChromiumExtensions() async {
        var collected: [ChromiumExtensionInfo] = []
        for src in readySources where src.id != .safari && src.id != .firefox {
            if let exts = try? await bridgeServer.getExtensions(source: src.id) {
                collected.append(contentsOf: exts)
            }
        }
        self.chromiumExtensions = collected
    }

    func refreshStatus() async {
        nativeBridgeInstalled = NativeMessagingInstaller.isInstalled(for: .chrome) || NativeMessagingInstaller.isInstalled(for: .brave)

        let sources = allSources
        await withTaskGroup(of: (SourceID, BrowserAvailability).self) { group in
            for src in sources {
                group.addTask { (src.id, await src.checkAvailability()) }
            }
            for await (sid, avail) in group {
                self.availability[sid] = avail
            }
        }
    }

    /// On-demand mirror: makes all other ready browsers match `master` (backs up every browser first).
    func mirrorFromMaster(_ master: SourceID) async {
        guard !isBusy else { return }
        await refreshStatus()
        let ready = readySources
        guard ready.count >= 2, ready.contains(where: { $0.id == master }) else {
            statusBanner = (true, t.needTwoBrowsers)
            return
        }
        isBusy = true
        statusBanner = nil
        defer { isBusy = false }

        do {
            try store.resetSyncState()
            let plan = try await engine.plan(sources: ready, firstSyncStrategy: .master(master))
            self.currentPlan = plan
            self.selectedTab = .overview
        } catch {
            statusBanner = (true, error.localizedDescription)
        }
    }

    func prepareSync() async {
        guard !isBusy else { return }
        isBusy = true
        statusBanner = nil
        defer { isBusy = false }

        await wakeClosedSyncedBrowsersIfEnabled()
        await refreshStatus()
        let ready = readySources
        guard ready.count >= 2 else {
            closeWokenBrowsers()
            statusBanner = (true, t.needTwoBrowsers)
            return
        }

        do {
            let plan = try await engine.plan(sources: ready, firstSyncStrategy: firstSyncStrategy, filter: currentSyncFilter)
            self.currentPlan = plan
            if !plan.hasChanges && plan.conflicts.isEmpty {
                closeWokenBrowsers()
                if notifySafariICloud && !SafariStore.isSafariRunning() {
                    _ = try? safariSource.enqueuePendingICloudUploadsIfNeeded()
                }
                statusBanner = (false, t.alreadyInSync)
            }
        } catch {
            closeWokenBrowsers()
            statusBanner = (true, error.localizedDescription)
        }
    }

    func applyCurrentPlan(confirmMassDelete: Bool = false) async {
        guard let plan = currentPlan, !isBusy else { return }
        isBusy = true
        statusBanner = nil
        defer { isBusy = false }

        let sourcesForPlan = allSources.filter { plan.sources.contains($0.id) }
        let safariHasOps = !(plan.opsBySource[.safari] ?? []).isEmpty
        do {
            let outcome = try await engine.apply(plan: plan, sources: sourcesForPlan, confirmMassDelete: confirmMassDelete, filter: currentSyncFilter)
            self.currentPlan = nil
            reloadStoredData()
            await refreshStatus()

            if safariHasOps && notifySafariICloud {
                markSafariICloudSyncPending()
                await flushPendingSafariICloudSyncIfNeeded(launchSafariHiddenIfClosed: true)
            }
            closeWokenBrowsers()

            let ops = outcome.historyEntry.totalOperations
            let unresolved = outcome.historyEntry.conflictsUnresolved
            if unresolved > 0 {
                statusBanner = (false, "Sync complete (\(ops) changes applied). \(unresolved) conflict(s) recorded — nothing was overwritten.")
            } else if ops == 0 {
                statusBanner = (false, "Sync complete — libraries were already identical.")
            } else {
                statusBanner = (false, "Sync complete — \(ops) change(s) applied across \(outcome.historyEntry.sources.map(\.displayName).joined(separator: ", ")).")
            }
        } catch {
            statusBanner = (true, error.localizedDescription)
            self.currentPlan = nil
        }
    }

    func cancelPlan() {
        currentPlan = nil
        closeWokenBrowsers()
    }

    // MARK: - Auto-Sync Scheduler

    private func restartAutoSyncTimer() {
        autoSyncTask?.cancel()
        autoSyncTask = nil
        guard autoSyncEnabled else { return }

        let intervalSeconds = max(60, autoSyncIntervalMinutes * 60)
        autoSyncTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: UInt64(intervalSeconds) * 1_000_000_000)
                guard !Task.isCancelled else { break }
                await self?.runAutoSyncTick()
            }
        }
    }

    func runAutoSyncTick() async {
        // Never interrupt a manual sync or an unconfirmed plan preview
        guard autoSyncEnabled, !isBusy, currentPlan == nil else { return }
        _ = await runSyncCycle(userInitiated: false)
    }

    /// Runs a full plan+apply sync cycle. When `userInitiated` is true (e.g. "Quit Safari & Sync"
    /// or extension "Sync Now"), it runs even if Auto-Sync is off and reports status clearly.
    /// Returns `true` if sync completed (or already in sync), `false` if paused for confirmation or blocked.
    @discardableResult
    func runSyncCycle(userInitiated: Bool) async -> Bool {
        guard !isBusy else { return false }
        // Require at least one manual first sync so initial union is always user-reviewed
        guard (try? store.loadBaseTree()) != nil else { return false }

        if userInitiated {
            currentPlan = nil
            statusBanner = nil
            await wakeClosedSyncedBrowsersIfEnabled()
        }

        await refreshStatus()
        let ready = readySources
        guard ready.count >= 2 else {
            if userInitiated {
                closeWokenBrowsers()
                statusBanner = (true, t.needTwoBrowsers)
            }
            return false
        }

        isBusy = true
        defer { isBusy = false }

        do {
            let plan = try await engine.plan(sources: ready, filter: currentSyncFilter)
            guard plan.hasChanges || !plan.conflicts.isEmpty else {
                if userInitiated {
                    closeWokenBrowsers()
                    statusBanner = (false, t.alreadyInSync)
                }
                return true
            }

            if plan.requiresMassDeleteConfirmation {
                // Pause and surface preview card for manual confirmation
                self.currentPlan = plan
                self.statusBanner = (true, t.autoSyncMassDeletePaused)
                return false
            }

            let safariHasOps = !(plan.opsBySource[.safari] ?? []).isEmpty
            let outcome = try await engine.apply(plan: plan, sources: ready, confirmMassDelete: false, filter: currentSyncFilter)
            reloadStoredData()
            await refreshStatus()
            if safariHasOps && notifySafariICloud {
                markSafariICloudSyncPending()
            }
            if userInitiated {
                closeWokenBrowsers()
            }
            let ops = outcome.historyEntry.totalOperations
            if ops > 0 {
                statusBanner = (false, "\(t.syncNow): \(t.changesCount(ops))")
            }
            return true
        } catch {
            if userInitiated {
                closeWokenBrowsers()
                statusBanner = (true, error.localizedDescription)
            }
            return false
        }
    }

    func completeOnboarding(enableAutoSync: Bool = true, enableMenuBar: Bool = true, enableLaunchAtLogin: Bool = true) {
        self.autoSyncEnabled = enableAutoSync
        self.keepInMenuBar = enableMenuBar
        self.launchAtLogin = enableLaunchAtLogin
        self.autoCheckUpdates = true
        try? store.setKV("onboarding_done", "1")
        showOnboarding = false
        Task { await refreshStatus() }
    }

    private func applyLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                if SMAppService.mainApp.status != .enabled {
                    try SMAppService.mainApp.register()
                }
            } else {
                if SMAppService.mainApp.status == .enabled {
                    try SMAppService.mainApp.unregister()
                }
            }
        } catch {
            // Gracefully ignore when launched from an unsigned dev build outside /Applications
        }
    }

    // MARK: - Safari Lifecycle & 1-Click Quit+Sync

    private func setupSafariLifecycleObservers() {
        let nc = NSWorkspace.shared.notificationCenter

        let termObs = nc.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  app.bundleIdentifier == SourceID.safari.bundleIdentifier else { return }
            Task { @MainActor [weak self] in
                // Give Safari 1.5s to finish flushing Bookmarks.plist to disk
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                guard let self, !self.isQuitAndSyncInProgress else { return }
                await self.refreshStatus()
                await self.runAutoSyncTick()
            }
        }

        let launchObs = nc.addObserver(
            forName: NSWorkspace.didLaunchApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  app.bundleIdentifier == SourceID.safari.bundleIdentifier else { return }
            Task { @MainActor [weak self] in
                await self?.refreshStatus()
                await self?.flushPendingSafariICloudSyncIfNeeded(launchSafariHiddenIfClosed: false)
            }
        }

        safariObservers = [termObs, launchObs]
    }

    private func markSafariICloudSyncPending() {
        guard notifySafariICloud else { return }
        try? store.setKV("safari_icloud_sync_pending", "1")
    }

    /// Triggers Safari's own entitled `SafariBookmarksSyncAgent` upload (`User Did Update Database`)
    /// once per Safari write via AppKit's `NSSharingService(named: .addToSafariReadingList)`.
    func flushPendingSafariICloudSyncIfNeeded(launchSafariHiddenIfClosed: Bool) async {
        guard notifySafariICloud, !isTriggeringSafariICloudSync else { return }
        guard (try? store.getKV("safari_icloud_sync_pending")) == "1" else { return }

        if SafariStore.isSafariRunning() {
            isTriggeringSafariICloudSync = true
            try? store.setKV("safari_icloud_sync_pending", "0")
            defer { isTriggeringSafariICloudSync = false }
            // Give Safari time to finish loading Bookmarks.plist into memory if it just launched
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard SafariStore.isSafariRunning() else {
                try? store.setKV("safari_icloud_sync_pending", "1")
                return
            }
            SafariStore.triggerICloudSyncViaReadingList()
        } else if launchSafariHiddenIfClosed {
            if let safariURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: SourceID.safari.bundleIdentifier) {
                let config = NSWorkspace.OpenConfiguration()
                config.activates = false
                config.hides = true
                _ = try? await NSWorkspace.shared.openApplication(at: safariURL, configuration: config)
            }
        }
    }

    func quitSafariSyncAndReopen() async {
        guard !isBusy else { return }
        isQuitAndSyncInProgress = true
        defer { isQuitAndSyncInProgress = false }

        let safariApps = NSRunningApplication.runningApplications(withBundleIdentifier: SourceID.safari.bundleIdentifier)
        for s in safariApps {
            s.terminate()
        }
        // Wait up to 4 seconds for Safari to exit cleanly
        for _ in 0..<20 {
            if !SafariStore.isSafariRunning() { break }
            try? await Task.sleep(nanoseconds: 200_000_000)
        }
        try? await Task.sleep(nanoseconds: 800_000_000)
        await refreshStatus()

        if !SafariStore.isSafariRunning() {
            safariSource.reopenHandledByCaller = true
            defer { safariSource.reopenHandledByCaller = false }
            var shouldReopen = true
            if (try? store.loadBaseTree()) != nil {
                shouldReopen = await runSyncCycle(userInitiated: true)
            } else {
                await prepareSync()
                shouldReopen = (currentPlan == nil)
            }
            if shouldReopen {
                if notifySafariICloud {
                    _ = try? safariSource.enqueuePendingICloudUploadsIfNeeded()
                }
                if let safariURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: SourceID.safari.bundleIdentifier) {
                    let config = NSWorkspace.OpenConfiguration()
                    config.activates = false
                    _ = try? await NSWorkspace.shared.openApplication(at: safariURL, configuration: config)
                    await flushPendingSafariICloudSyncIfNeeded(launchSafariHiddenIfClosed: false)
                }
            }
        }
    }

    // MARK: - System & Integration Helpers

    static func isBrowserRunning(_ source: SourceID) -> Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: source.bundleIdentifier).isEmpty
    }

    /// Launches previously synced closed Chromium/Firefox browsers hidden in the background
    /// when `wakeClosedBrowsersOnSync` is enabled, waits briefly for their extensions to connect,
    /// and tracks them so `closeWokenBrowsers()` can quit only the ones Tidemarks opened.
    private func wakeClosedSyncedBrowsersIfEnabled() async {
        guard wakeClosedBrowsersOnSync else { return }
        let candidates: [ChromiumBridgeSource] = [
            chromeSource, braveSource, firefoxSource, edgeSource, vivaldiSource, arcSource, operaSource, operaGXSource
        ]
        var launched: [SourceID] = []
        for src in candidates {
            guard src.isBrowserInstalled(), !Self.isBrowserRunning(src.id) else { continue }
            // Only wake browsers that have previously synced with Tidemarks (avoid opening unused browsers)
            guard let idMap = try? store.loadIdentityMap(for: src.id), !idMap.tidToNative.isEmpty else { continue }
            guard let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: src.id.bundleIdentifier) else { continue }
            let config = NSWorkspace.OpenConfiguration()
            config.activates = false
            config.hides = true
            if (try? await NSWorkspace.shared.openApplication(at: appURL, configuration: config)) != nil {
                launched.append(src.id)
            }
        }
        guard !launched.isEmpty else { return }
        wokenBrowsersPendingClose.append(contentsOf: launched.filter { !wokenBrowsersPendingClose.contains($0) })
        // Wait up to 5 seconds for woken browser extensions to connect to BridgeServer
        for _ in 0..<25 {
            let allConnected = launched.allSatisfy { bridgeServer.clientInfo(for: $0) != nil }
            if allConnected { break }
            try? await Task.sleep(nanoseconds: 200_000_000)
        }
    }

    private func closeWokenBrowsers() {
        guard !wokenBrowsersPendingClose.isEmpty else { return }
        let toClose = wokenBrowsersPendingClose
        wokenBrowsersPendingClose.removeAll()
        for sid in toClose {
            for app in NSRunningApplication.runningApplications(withBundleIdentifier: sid.bundleIdentifier) {
                app.terminate()
            }
        }
    }

    /// Connected Chromium browsers still running extension v1.0.0 (bookmarks only, without tabs/management permissions).
    var outdatedExtensionBrowsers: [SourceID] {
        readySources.map(\.id).filter { sid in
            guard sid != .safari && sid != .firefox else { return false }
            let ver = bridgeServer.clientInfo(for: sid)?.extensionVersion ?? "1.0.0"
            return ver == "1.0.0" || ver.hasPrefix("1.0.")
        }
    }

    func openBrowserApp(_ source: SourceID) {
        guard let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: source.bundleIdentifier) else { return }
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        NSWorkspace.shared.openApplication(at: appURL, configuration: config) { _, _ in
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                await self?.refreshStatus()
            }
        }
    }

    static let chromeWebStoreURL = URL(string: "https://chromewebstore.google.com/detail/tidemarks-bridge/johhmhdmhmjoinhfenonfkmadnphefbb")!
    static let firefoxAddonsURL = URL(string: "https://addons.mozilla.org/firefox/addon/tidemarks-bridge/")!
    static let supportURL = URL(string: "https://buy.polar.sh/polar_cl_maLxVPh5NOD1UNKFMwbmtbJoItJv12dW4c7rG12hxRp")!

    func openChromeWebStore(in preferredBrowser: SourceID? = nil) {
        // Ensure local bridge manifest is always registered automatically before opening the store
        try? NativeMessagingInstaller.install(bridgeBinaryPath: resolvedBridgeBinaryPath())
        nativeBridgeInstalled = true

        if preferredBrowser == .firefox {
            BrowserLauncher.open(urls: [Self.firefoxAddonsURL], in: .firefox)
            return
        }
        if let target = preferredBrowser, target != .safari {
            BrowserLauncher.open(urls: [Self.chromeWebStoreURL], in: target)
            return
        }
        // Open inside the first installed Chromium browser so it never accidentally opens in Safari
        let chromiumCandidates: [ChromiumBridgeSource] = [
            chromeSource, braveSource, edgeSource, arcSource, vivaldiSource, operaSource, operaGXSource
        ]
        if let firstInstalled = chromiumCandidates.first(where: { $0.isBrowserInstalled() }) {
            BrowserLauncher.open(urls: [Self.chromeWebStoreURL], in: firstInstalled.id)
        } else {
            NSWorkspace.shared.open(Self.chromeWebStoreURL)
        }
    }

    func openSupportPage() {
        NSWorkspace.shared.open(Self.supportURL)
    }

    func checkForUpdates(silent: Bool = false) async {
        if !silent { updateStatus = .checking }
        let res = await UpdateChecker.checkForUpdates()
        if silent {
            if case .updateAvailable = res {
                updateStatus = res
            }
        } else {
            updateStatus = res
        }
    }

    func openUpdateRelease(_ info: AppUpdateInfo) {
        NSWorkspace.shared.open(info.releaseURL)
    }

    func openFullDiskAccessSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") {
            NSWorkspace.shared.open(url)
        }
    }

    func resolvedBridgeBinaryPath() -> String {
        // 1. Inside .app bundle (Contents/MacOS/tidemarks-bridge)
        if let execDir = Bundle.main.executableURL?.deletingLastPathComponent() {
            let bundled = execDir.appendingPathComponent("tidemarks-bridge")
            if FileManager.default.isExecutableFile(atPath: bundled.path) {
                return bundled.path
            }
        }
        // 2. Adjacent to current executable (development `swift run` / `.build/`)
        let current = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent().appendingPathComponent("tidemarks-bridge")
        return current.path
    }

    func resolvedExtensionFolderURL() -> URL? {
        if let res = Bundle.main.resourceURL {
            let bundled = res.appendingPathComponent("Extension", isDirectory: true)
            if FileManager.default.fileExists(atPath: bundled.path) { return bundled }
        }
        let cwd = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("Extension", isDirectory: true)
        if FileManager.default.fileExists(atPath: cwd.path) { return cwd }
        return nil
    }

    func installNativeMessaging() {
        let path = resolvedBridgeBinaryPath()
        do {
            try NativeMessagingInstaller.install(bridgeBinaryPath: path)
            nativeBridgeInstalled = true
            statusBanner = (false, t.bridgeRegistered)
        } catch {
            statusBanner = (true, error.localizedDescription)
        }
    }

    func revealExtensionFolder() {
        if let url = resolvedExtensionFolderURL() {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } else {
            statusBanner = (true, t.extensionFolderNotFound)
        }
    }

    func revealBackupFolder() {
        NSWorkspace.shared.activateFileViewerSelecting([engine.backupDirectory])
    }

    func restoreBackup(_ record: BackupRecord) async {
        guard !isBusy else { return }
        isBusy = true
        defer { isBusy = false }

        guard let source = allSources.first(where: { $0.id == record.source }) else { return }
        do {
            try await source.restoreBackup(from: URL(fileURLWithPath: record.filePath))
            await refreshStatus()
            statusBanner = (false, "Restored \(record.source.displayName) backup from \(record.createdAt.formatted(date: .abbreviated, time: .shortened)).")
        } catch {
            statusBanner = (true, "Restore failed: \(error.localizedDescription)")
        }
    }

    func markConflictResolved(_ conflict: SyncConflict, note: String) {
        try? store.markConflictResolved(id: conflict.id, resolution: note)
        reloadStoredData()
    }

    func resolveConflict(_ conflict: SyncConflict, choosing side: ConflictSide) async {
        guard !isBusy else { return }
        let ready = readySources
        guard !ready.isEmpty else {
            statusBanner = (true, t.needTwoBrowsers)
            return
        }
        isBusy = true
        defer { isBusy = false }

        do {
            _ = try await engine.applyManualMutation(sources: ready) { tree in
                if let chosen = side.item {
                    if var existing = tree.items[conflict.tidemarksID] {
                        existing.title = chosen.title
                        existing.url = chosen.url
                        tree.items[conflict.tidemarksID] = existing
                        if existing.parent != chosen.parent && tree.contains(chosen.parent) {
                            tree.move(conflict.tidemarksID, to: chosen.parent)
                        }
                    } else if tree.contains(chosen.parent) {
                        tree.insert(conflict.tidemarksID, chosen)
                    }
                } else {
                    tree.removeSubtree(conflict.tidemarksID)
                }
            }
            try store.markConflictResolved(id: conflict.id, resolution: "Applied \(side.source.displayName) version")
            reloadStoredData()
            await refreshStatus()
        } catch {
            statusBanner = (true, error.localizedDescription)
        }
    }

    func removeDuplicate(_ entry: DuplicateEntry) async {
        guard !isBusy else { return }
        let ready = readySources
        guard !ready.isEmpty else {
            statusBanner = (true, t.needTwoBrowsers)
            return
        }
        isBusy = true
        defer { isBusy = false }

        do {
            _ = try await engine.applyManualMutation(sources: ready) { tree in
                tree.removeSubtree(entry.tidemarksID)
            }
            reloadStoredData()
            await refreshStatus()
            statusBanner = (false, t.duplicateRemovedMsg(entry.title))
        } catch {
            statusBanner = (true, error.localizedDescription)
        }
    }

    func exportBookmarksHTML() async {
        let html: String
        if let base = try? store.loadBaseTree() {
            html = HTMLExporter.export(tree: base)
        } else if let firstReady = readySources.first, let srcTree = try? await firstReady.readTree() {
            html = HTMLExporter.export(sourceTree: srcTree)
        } else {
            statusBanner = (true, t.noDuplicatesDesc)
            return
        }

        let panel = NSSavePanel()
        panel.nameFieldStringValue = "tidemarks-bookmarks.html"
        panel.allowedContentTypes = [.html]
        if panel.runModal() == .OK, let url = panel.url {
            do {
                try html.write(to: url, atomically: true, encoding: .utf8)
                statusBanner = (false, t.exportHTMLSuccess)
            } catch {
                statusBanner = (true, error.localizedDescription)
            }
        }
    }

    func resetSyncState() {
        do {
            try store.resetSyncState()
            currentPlan = nil
            reloadStoredData()
            statusBanner = (false, t.resetDone)
        } catch {
            statusBanner = (true, error.localizedDescription)
        }
    }
}
