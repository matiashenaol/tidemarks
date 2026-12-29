import SwiftUI
import TidemarksCore

struct OnboardingView: View {
    @EnvironmentObject var app: AppState
    @State private var step = 0
    @State private var optAutoSync = true
    @State private var optMenuBar = true
    @State private var optLaunchAtLogin = true

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 16) {
                if step == 0 {
                    welcomeStep
                } else if step == 1 {
                    safariStep
                } else {
                    chromiumStep
                }
            }
            .padding(28)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .task {
                // Live auto-detection while Onboarding is open — no "Re-check" button needed!
                while !Task.isCancelled {
                    await app.refreshStatus()
                    try? await Task.sleep(nanoseconds: 2_000_000_000)
                }
            }

            Divider()

            HStack {
                if step > 0 {
                    Button(app.t.back) { step -= 1 }
                }
                Spacer()
                HStack(spacing: 6) {
                    ForEach(0..<3) { idx in
                        Circle()
                            .fill(idx == step ? Color.accentColor : Color.secondary.opacity(0.3))
                            .frame(width: 7, height: 7)
                    }
                }
                Spacer()
                if step < 2 {
                    Button(app.t.continueBtn) { step += 1 }
                        .buttonStyle(.borderedProminent)
                } else {
                    Button(app.t.getStarted) {
                        app.completeOnboarding(
                            enableAutoSync: optAutoSync,
                            enableMenuBar: optMenuBar,
                            enableLaunchAtLogin: optLaunchAtLogin
                        )
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
            .padding(18)
        }
        .frame(width: 560, height: 530)
    }

    private var welcomeStep: some View {
        VStack(spacing: 14) {
            Image(systemName: "bookmark.circle.fill")
                .font(.system(size: 54))
                .foregroundStyle(Color.accentColor)
            Text(app.t.welcomeTitle)
                .font(.title.weight(.bold))
            Text(app.t.welcomeSubtitle)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 10) {
                Label(app.t.welcomePoint1, systemImage: "lock.shield")
                Label(app.t.welcomePoint2, systemImage: "checkmark.shield")
                Label(app.t.welcomePoint3, systemImage: "clock.arrow.circlepath")
            }
            .font(.callout)
            .padding(.top, 8)
        }
    }

    private var safariStep: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label(app.t.safariStepTitle, systemImage: "safari")
                .font(.title3.weight(.semibold))
            Text(app.t.safariStepDesc)
                .font(.callout)
                .foregroundStyle(.secondary)
            Text(app.t.safariStepNote)
                .font(.caption)
                .foregroundStyle(.secondary)

            Button(app.t.openFDA) {
                app.openFullDiskAccessSettings()
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .padding(.top, 6)

            if let avail = app.availability[.safari] {
                Label(
                    app.t.safariStatus(app.t.availabilityLabel(avail)),
                    systemImage: avail.isReady ? "checkmark.circle.fill" : "clock"
                )
                .font(.callout.weight(.medium))
                .foregroundStyle(avail.isReady ? .green : .secondary)
            }
        }
    }

    private var chromiumStep: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label(app.t.chromiumStepTitle, systemImage: "puzzlepiece.extension")
                .font(.title3.weight(.semibold))
            Text(app.t.chromiumStepDesc)
                .font(.callout)
                .foregroundStyle(.secondary)

            Button {
                app.openChromeWebStore()
            } label: {
                Label(app.t.installFromChromeStoreBtn, systemImage: "arrow.up.forward.app")
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)

            HStack(spacing: 14) {
                ForEach(app.visibleSources.filter { $0 != .safari }, id: \.self) { src in
                    let avail = app.availability[src] ?? .notInstalled
                    Label(
                        "\(src.displayName): \(app.t.availabilityLabel(avail))",
                        systemImage: avail.isReady ? "checkmark.circle.fill" : "circle.dotted"
                    )
                    .foregroundStyle(avail.isReady ? .green : .secondary)
                }
            }
            .font(.caption.weight(.medium))

            Divider()

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Text(app.t.firstSyncStrategyLabel)
                        .font(.caption.weight(.semibold))
                    Picker("", selection: $app.firstSyncStrategy) {
                        Text(app.t.strategySafeUnion).tag(FirstSyncStrategy.safeUnion)
                        ForEach(app.visibleSources, id: \.self) { src in
                            Text(app.t.strategyMaster(src.displayName)).tag(FirstSyncStrategy.master(src))
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .frame(maxWidth: 230)
                }
                Text(app.t.strategyExplanation(app.firstSyncStrategy))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Divider()

            VStack(alignment: .leading, spacing: 6) {
                Text(app.t.onboardingAutoEnableTitle)
                    .font(.caption.weight(.semibold))
                Toggle(app.t.onboardingOptAutoSync, isOn: $optAutoSync)
                Toggle(app.t.onboardingOptMenuBar, isOn: $optMenuBar)
                Toggle(app.t.onboardingOptLogin, isOn: $optLaunchAtLogin)
            }
            .font(.caption)
        }
    }
}

struct SecondaryViews {
    struct HistoryView: View {
        @EnvironmentObject var app: AppState
        var body: some View {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Text(app.t.syncHistory)
                        .font(.title2.weight(.semibold))
                    Spacer()
                }
                if app.history.isEmpty {
                    ContentUnavailableView(
                        app.t.noSyncsYet,
                        systemImage: "list.bullet.rectangle",
                        description: Text(app.t.noSyncsDesc)
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    List(app.history) { entry in
                        HStack {
                            Image(systemName: entry.success ? "checkmark.circle.fill" : "xmark.circle.fill")
                                .foregroundStyle(entry.success ? .green : .red)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(entry.sources.map(\.displayName).joined(separator: " ↔ "))
                                    .font(.headline)
                                Text(entry.completedAt.formatted(date: .abbreviated, time: .shortened))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            VStack(alignment: .trailing, spacing: 2) {
                                Text(app.t.changesCount(entry.totalOperations))
                                    .font(.subheadline.weight(.medium))
                                if entry.conflictsUnresolved > 0 {
                                    Text(app.t.conflictsBadge(entry.conflictsUnresolved))
                                        .font(.caption)
                                        .foregroundStyle(.orange)
                                }
                            }
                        }
                        .padding(.vertical, 4)
                    }
                    .listStyle(.inset)
                }
            }
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    struct BackupsView: View {
        @EnvironmentObject var app: AppState
        @State private var confirmRestore: BackupRecord?

        var body: some View {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Text(app.t.localBackups)
                        .font(.title2.weight(.semibold))
                    Spacer()
                    Button(app.t.exportHTMLBtn) {
                        Task { await app.exportBookmarksHTML() }
                    }
                    .buttonStyle(.bordered)
                    Button(app.t.revealBackupFolder) { app.revealBackupFolder() }
                        .buttonStyle(.bordered)
                }
                if app.backups.isEmpty {
                    ContentUnavailableView(
                        app.t.noBackupsYet,
                        systemImage: "clock.arrow.circlepath",
                        description: Text(app.t.noBackupsDesc)
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    List(app.backups) { backup in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("\(backup.source.displayName) · \(app.t.bookmarksCount(backup.bookmarkCount))")
                                    .font(.headline)
                                Text(backup.createdAt.formatted(date: .abbreviated, time: .shortened))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button(app.t.restore) {
                                confirmRestore = backup
                            }
                            .buttonStyle(.bordered)
                            .disabled(app.isBusy)
                        }
                        .padding(.vertical, 4)
                    }
                    .listStyle(.inset)
                }
            }
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .alert(item: $confirmRestore) { record in
                Alert(
                    title: Text(app.t.restoreTitle(record.source.displayName)),
                    message: Text(app.t.restoreMessage(record.source.displayName, record.createdAt.formatted(date: .abbreviated, time: .shortened))),
                    primaryButton: .destructive(Text(app.t.restore)) {
                        Task { await app.restoreBackup(record) }
                    },
                    secondaryButton: .cancel(Text(app.t.cancel))
                )
            }
        }
    }

    struct ConflictsView: View {
        @EnvironmentObject var app: AppState
        var body: some View {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Text(app.t.conflictsTitle)
                        .font(.title2.weight(.semibold))
                    Spacer()
                }
                if app.conflicts.isEmpty {
                    ContentUnavailableView(
                        app.t.noConflicts,
                        systemImage: "checkmark.shield",
                        description: Text(app.t.noConflictsDesc)
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    List(app.conflicts) { conflict in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text(conflict.kind.rawValue.replacingOccurrences(of: "_", with: " ").capitalized)
                                    .font(.headline)
                                Spacer()
                                Text(conflict.severity == .unresolved ? app.t.unresolved : app.t.resolved)
                                    .font(.caption.weight(.semibold))
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 2)
                                    .background((conflict.severity == .unresolved ? Color.orange : Color.green).opacity(0.15), in: Capsule())
                                    .foregroundStyle(conflict.severity == .unresolved ? .orange : .green)
                            }
                            Text("• \(conflict.sideA.source.displayName): \(conflict.sideA.summary)")
                                .font(.caption)
                            Text("• \(conflict.sideB.source.displayName): \(conflict.sideB.summary)")
                                .font(.caption)
                            if let res = conflict.resolution {
                                Text(app.t.resolutionText(res))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            } else {
                                HStack(spacing: 8) {
                                    Button(app.t.keepBrowserVersion(conflict.sideA.source.displayName)) {
                                        Task { await app.resolveConflict(conflict, choosing: conflict.sideA) }
                                    }
                                    .buttonStyle(.borderedProminent)
                                    .controlSize(.small)
                                    .disabled(app.isBusy)

                                    Button(app.t.keepBrowserVersion(conflict.sideB.source.displayName)) {
                                        Task { await app.resolveConflict(conflict, choosing: conflict.sideB) }
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                    .disabled(app.isBusy)

                                    Button(app.t.keepBaseVersion) {
                                        app.markConflictResolved(conflict, note: "Kept preserved base version")
                                    }
                                    .buttonStyle(.borderless)
                                    .controlSize(.small)
                                }
                                .padding(.top, 4)
                            }
                        }
                        .padding(.vertical, 6)
                    }
                    .listStyle(.inset)
                }
            }
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    struct DuplicatesView: View {
        @EnvironmentObject var app: AppState

        var body: some View {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Text(app.t.duplicatesTitle)
                        .font(.title2.weight(.semibold))
                    Spacer()
                    Button(app.t.scanDuplicatesBtn) {
                        app.reloadStoredData()
                    }
                    .buttonStyle(.bordered)
                }
                if app.duplicateGroups.isEmpty {
                    ContentUnavailableView(
                        app.t.noDuplicatesTitle,
                        systemImage: "checkmark.circle",
                        description: Text(app.t.noDuplicatesDesc)
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    List(app.duplicateGroups) { group in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(group.canonicalURL)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                            ForEach(group.entries) { entry in
                                HStack {
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(entry.title.isEmpty ? "(Untitled)" : entry.title)
                                            .font(.subheadline.weight(.medium))
                                        Text(entry.folderPath)
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Button(app.t.removeDuplicateBtn, role: .destructive) {
                                        Task { await app.removeDuplicate(entry) }
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                    .disabled(app.isBusy)
                                }
                            }
                        }
                        .padding(.vertical, 6)
                    }
                    .listStyle(.inset)
                }
            }
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    struct SettingsView: View {
        @EnvironmentObject var app: AppState
        @AppStorage("show_menu_bar_icon") private var showMenuBarIcon = true
        @State private var confirmReset = false

        var body: some View {
            Form {
                Section(app.t.generalSection) {
                    Picker(app.t.languageLabel, selection: $app.language) {
                        ForEach(AppLanguage.allCases) { lang in
                            Text(lang.displayName).tag(lang)
                        }
                    }
                    .pickerStyle(.segmented)
                    Toggle(app.t.keepInMenuBar, isOn: $app.keepInMenuBar)
                    Toggle(app.t.showMenuBarIcon, isOn: $showMenuBarIcon)
                    Toggle(app.t.launchAtLogin, isOn: $app.launchAtLogin)
                }

                Section(app.t.autoSyncSection) {
                    Toggle(app.t.autoSyncToggle, isOn: $app.autoSyncEnabled)
                    Picker(app.t.autoSyncIntervalLabel, selection: $app.autoSyncIntervalMinutes) {
                        ForEach([2, 5, 15, 30], id: \.self) { mins in
                            Text(app.t.autoSyncMinutes(mins)).tag(mins)
                        }
                    }
                    .pickerStyle(.segmented)
                    .disabled(!app.autoSyncEnabled)
                    HStack(spacing: 6) {
                        Toggle(app.t.wakeClosedBrowsersToggle, isOn: $app.wakeClosedBrowsersOnSync)
                        InfoTipButton(text: app.t.tipWakeClosedBrowsers)
                    }
                    Text(app.t.autoSyncSafetyNote)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Section(app.t.bridgeSection) {
                    LabeledContent(app.t.nativeHostLabel) {
                        HStack(spacing: 10) {
                            Label(
                                app.nativeBridgeInstalled ? app.t.installed : app.t.notInstalled,
                                systemImage: app.nativeBridgeInstalled ? "checkmark.circle.fill" : "exclamationmark.circle"
                            )
                            .foregroundStyle(app.nativeBridgeInstalled ? .green : .orange)
                            if !app.nativeBridgeInstalled {
                                Button(app.t.registerRepair) { app.installNativeMessaging() }
                            }
                        }
                    }
                    LabeledContent("Tidemarks Bridge") {
                        Button(app.t.installFromChromeStoreBtn) {
                            app.openChromeWebStore()
                        }
                    }
                }

                Section(app.t.selectiveSyncSection) {
                    Toggle(app.t.syncToolbarToggle, isOn: $app.syncToolbar)
                    Toggle(app.t.syncOtherToggle, isOn: $app.syncOther)
                    TextField(app.t.excludedFoldersLabel, text: $app.excludedFoldersText)
                }

                Section(app.t.modulesSection) {
                    Toggle(app.t.enableQuickSearchToggle, isOn: $app.enableQuickSearch)
                    Toggle(app.t.enableTabsToggle, isOn: $app.enableTabGroups)
                    Toggle(app.t.enableExtensionsToggle, isOn: $app.enableExtensionsSync)
                }

                Section(app.t.safariPermsSection) {
                    LabeledContent(app.t.fullDiskAccess) {
                        Button(app.t.openSystemSettings) { app.openFullDiskAccessSettings() }
                    }
                    HStack(spacing: 6) {
                        Toggle(app.t.safariICloudKickToggle, isOn: $app.notifySafariICloud)
                        InfoTipButton(text: app.t.tipSafariICloud)
                    }
                }

                Section(app.t.storageSection) {
                    LabeledContent(app.t.localStateLabel) {
                        Text(app.t.localStatePath)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    LabeledContent(app.t.localBackups) {
                        Button(app.t.openBackupsFolder) { app.revealBackupFolder() }
                    }
                    LabeledContent(app.t.onboardingLabel) {
                        Button(app.t.openSetupGuide) { app.showOnboarding = true }
                    }
                    LabeledContent {
                        HStack(spacing: 8) {
                            Picker("", selection: $app.preferredMaster) {
                                ForEach(app.visibleSources, id: \.self) { src in
                                    Text(src.displayName).tag(src)
                                }
                            }
                            .labelsHidden()
                            .frame(width: 110)
                            Button(app.t.mirrorNowButton) {
                                Task { await app.mirrorFromMaster(app.preferredMaster) }
                            }
                            .disabled(app.isBusy || app.readySources.count < 2)
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Text(app.t.mirrorNowLabel)
                            InfoTipButton(text: app.t.tipMirrorMaster)
                        }
                    }
                    LabeledContent {
                        Button(app.t.resetSyncState, role: .destructive) { confirmReset = true }
                    } label: {
                        HStack(spacing: 5) {
                            Text(app.t.syncStateLabel)
                            InfoTipButton(text: app.t.tipResetSyncState)
                        }
                    }
                }

                Section(app.t.updatesSection) {
                    Toggle(app.t.autoCheckUpdates, isOn: $app.autoCheckUpdates)
                    LabeledContent(app.t.currentVersionLabel(UpdateChecker.currentVersion)) {
                        HStack(spacing: 10) {
                            updateStatusLabel
                            Button(app.t.checkForUpdatesBtn) {
                                Task { await app.checkForUpdates(silent: false) }
                            }
                            .disabled(app.updateStatus == .checking)
                        }
                    }
                }

                Section(app.t.supportSection) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(app.t.supportDesc)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Button {
                            app.openSupportPage()
                        } label: {
                            Label(app.t.supportButton, systemImage: "heart.fill")
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.pink)
                        .controlSize(.small)
                    }
                    .padding(.vertical, 4)
                }
            }
            .formStyle(.grouped)
            .padding(8)
            .alert(app.t.resetAlertTitle, isPresented: $confirmReset) {
                Button(app.t.resetBtn, role: .destructive) { app.resetSyncState() }
                Button(app.t.cancel, role: .cancel) {}
            } message: {
                Text(app.t.resetAlertMsg)
            }
        }

        @ViewBuilder
        private var updateStatusLabel: some View {
            switch app.updateStatus {
            case .idle:
                EmptyView()
            case .checking:
                Text(app.t.checkingUpdates)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            case let .upToDate(cur):
                Text(app.t.upToDateMsg(cur))
                    .font(.caption)
                    .foregroundStyle(.green)
            case let .updateAvailable(info):
                Button(app.t.downloadUpdate) {
                    app.openUpdateRelease(info)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            case let .failed(msg):
                Text(msg)
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .lineLimit(1)
            }
        }
    }
}

/// Subtle info icon showing a hover tooltip and a clean macOS popover on click.
private struct InfoTipButton: View {
    let text: String
    @State private var isPresented = false

    var body: some View {
        Button {
            isPresented.toggle()
        } label: {
            Image(systemName: "info.circle")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .buttonStyle(.plain)
        .help(text)
        .popover(isPresented: $isPresented, arrowEdge: .trailing) {
            Text(text)
                .font(.caption)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(width: 260, alignment: .leading)
                .padding(12)
        }
    }
}
