import SwiftUI
import TidemarksCore

struct DashboardView: View {
    @EnvironmentObject var app: AppState

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                headerSection
                if case let .updateAvailable(info) = app.updateStatus, app.dismissedUpdateVersion != info.latestVersion {
                    updateBannerView(info)
                }
                if let banner = app.statusBanner {
                    statusBannerView(isError: banner.isError, message: banner.message)
                }
                if app.isLowPowerModeEnabled && app.notifySafariICloud {
                    HStack(spacing: 10) {
                        Image(systemName: "battery.25percent")
                            .foregroundStyle(.orange)
                        Text(app.t.lowPowerModeICloudWarning)
                            .font(.caption)
                            .foregroundStyle(.primary)
                        Spacer()
                    }
                    .padding(11)
                    .background(Color.orange.opacity(0.11), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .stroke(Color.orange.opacity(0.25), lineWidth: 1)
                    )
                }
                browsersGrid
                if let plan = app.currentPlan {
                    planPreviewCard(plan)
                } else {
                    syncActionCard
                }
                if let last = app.history.first {
                    lastSyncCard(last)
                }
            }
            .padding(24)
        }
        .task {
            await app.refreshStatus()
        }
    }

    private var headerSection: some View {
        HStack(alignment: .center, spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(LinearGradient(
                        colors: [Color(red: 0.08, green: 0.42, blue: 0.68), Color(red: 0.04, green: 0.24, blue: 0.46)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ))
                    .frame(width: 42, height: 42)
                Image(systemName: "bookmark.fill")
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(.white)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text("Tidemarks")
                    .font(.title2.weight(.semibold))
                Text(app.t.subtitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Label(app.t.localBadge, systemImage: "lock.shield")
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(.quaternary.opacity(0.6), in: Capsule())
        }
    }

    private func updateBannerView(_ info: AppUpdateInfo) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "arrow.down.circle.fill")
                .foregroundStyle(Color.accentColor)
            Text(app.t.updateAvailableBanner(info.latestVersion))
                .font(.callout.weight(.medium))
            Spacer()
            Button(app.t.downloadUpdate) {
                app.openUpdateRelease(info)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            Button {
                app.dismissedUpdateVersion = info.latestVersion
            } label: {
                Image(systemName: "xmark")
                    .font(.caption.weight(.semibold))
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
        }
        .padding(12)
        .background(Color.accentColor.opacity(0.10), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(Color.accentColor.opacity(0.30), lineWidth: 1)
        )
    }

    private func statusBannerView(isError: Bool, message: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: isError ? "exclamationmark.circle.fill" : "checkmark.circle.fill")
                .foregroundStyle(isError ? .orange : .green)
            Text(message)
                .font(.callout)
            Spacer()
            Button {
                app.statusBanner = nil
            } label: {
                Image(systemName: "xmark")
                    .font(.caption.weight(.semibold))
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
        }
        .padding(12)
        .background((isError ? Color.orange : Color.green).opacity(0.10), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke((isError ? Color.orange : Color.green).opacity(0.25), lineWidth: 1)
        )
    }

    private var browsersGrid: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(app.t.browsers)
                    .font(.headline)
                Spacer()
                Button {
                    Task { await app.refreshStatus() }
                } label: {
                    Label(app.t.refresh, systemImage: "arrow.clockwise")
                        .font(.caption)
                }
                .buttonStyle(.borderless)
                .disabled(app.isBusy)
            }

            LazyVGrid(columns: [GridItem(.adaptive(minimum: 200), spacing: 14)], spacing: 14) {
                ForEach(app.visibleSources, id: \.self) { source in
                    BrowserCardView(
                        source: source,
                        availability: app.availability[source] ?? .notInstalled
                    )
                }
            }
        }
    }

    private var syncActionCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(app.t.manualSyncTitle)
                        .font(.headline)
                    Text(app.t.manualSyncDesc)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    Task { await app.prepareSync() }
                } label: {
                    HStack(spacing: 8) {
                        if app.isBusy {
                            ProgressView().controlSize(.small)
                        } else {
                            Image(systemName: "arrow.triangle.2.circlepath")
                        }
                        Text(app.isBusy ? app.t.analyzing : app.t.syncNow)
                            .fontWeight(.semibold)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(app.isBusy || app.readySources.count < 2)
            }

            if !app.hasCompletedFirstSync {
                HStack(spacing: 10) {
                    Text(app.t.firstSyncStrategyLabel)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Picker("", selection: $app.firstSyncStrategy) {
                        Text(app.t.strategySafeUnion).tag(FirstSyncStrategy.safeUnion)
                        ForEach(SourceID.allCases, id: \.self) { src in
                            Text(app.t.strategyMaster(src.displayName)).tag(FirstSyncStrategy.master(src))
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .frame(maxWidth: 240)
                    Spacer()
                }
            }

            Divider()

            HStack {
                Toggle(isOn: $app.autoSyncEnabled) {
                    HStack(spacing: 6) {
                        Image(systemName: app.autoSyncEnabled ? "bolt.circle.fill" : "bolt.slash.circle")
                            .foregroundStyle(app.autoSyncEnabled ? .green : .secondary)
                        Text(app.autoSyncEnabled ? app.t.autoSyncActiveBadge(app.autoSyncIntervalMinutes) : app.t.autoSyncOffBadge)
                            .font(.caption.weight(.medium))
                    }
                }
                .toggleStyle(.switch)
                .controlSize(.small)
                Spacer()
            }
        }
        .padding(18)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Color.primary.opacity(0.08), lineWidth: 1)
        )
    }

    private func planPreviewCard(_ plan: SyncPlan) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label(
                    plan.isFirstSync ? app.t.firstSyncPreview : app.t.syncPreview,
                    systemImage: "eye"
                )
                .font(.headline)
                Spacer()
                Text(app.t.totalOps(plan.totalOperations))
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
            }

            VStack(spacing: 8) {
                ForEach(plan.sources, id: \.self) { src in
                    let stats = plan.statsBySource[src] ?? OpStats()
                    HStack {
                        Text(src.displayName)
                            .font(.subheadline.weight(.medium))
                            .frame(width: 72, alignment: .leading)
                        if stats.isEmpty {
                            Text(app.t.noChanges)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        } else {
                            HStack(spacing: 10) {
                                if stats.creates > 0 {
                                    Text(app.t.added(stats.creates)).foregroundStyle(.green)
                                }
                                if stats.updates > 0 {
                                    Text(app.t.updated(stats.updates)).foregroundStyle(.blue)
                                }
                                if stats.moves > 0 {
                                    Text(app.t.moved(stats.moves)).foregroundStyle(.purple)
                                }
                                if stats.removedNodes > 0 {
                                    Text(app.t.removed(stats.removedNodes)).foregroundStyle(.red)
                                }
                            }
                            .font(.caption.weight(.medium))
                        }
                        Spacer()
                    }
                    .padding(.vertical, 4)
                    .padding(.horizontal, 10)
                    .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 8))
                }
            }

            if !plan.conflicts.isEmpty {
                let unresolved = plan.conflicts.filter { $0.severity == .unresolved }.count
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    Text(app.t.conflictsDetected(total: plan.conflicts.count, unresolved: unresolved))
                        .font(.caption)
                }
                .padding(10)
                .background(Color.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
            }

            if plan.requiresMassDeleteConfirmation, let summary = plan.massDeleteSummary {
                HStack(spacing: 8) {
                    Image(systemName: "hand.raised.fill").foregroundStyle(.red)
                    Text(app.t.massDeleteWarning(summary))
                        .font(.caption)
                }
                .padding(10)
                .background(Color.red.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
            }

            HStack {
                Button(app.t.cancel) {
                    app.cancelPlan()
                }
                .buttonStyle(.bordered)
                Spacer()
                Button {
                    Task { await app.applyCurrentPlan(confirmMassDelete: plan.requiresMassDeleteConfirmation) }
                } label: {
                    Text(plan.requiresMassDeleteConfirmation ? app.t.confirmDeletionsApply : app.t.backUpAndApply)
                        .fontWeight(.semibold)
                }
                .buttonStyle(.borderedProminent)
                .tint(plan.requiresMassDeleteConfirmation ? .red : .accentColor)
                .disabled(app.isBusy)
            }
        }
        .padding(18)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Color.accentColor.opacity(0.35), lineWidth: 1.5)
        )
    }

    private func lastSyncCard(_ entry: SyncHistoryEntry) -> some View {
        HStack {
            Image(systemName: entry.success ? "checkmark.seal.fill" : "xmark.seal.fill")
                .foregroundStyle(entry.success ? .green : .red)
            VStack(alignment: .leading, spacing: 2) {
                Text(app.t.lastSync(entry.completedAt.formatted(date: .abbreviated, time: .shortened)))
                    .font(.subheadline.weight(.medium))
                Text("\(entry.sources.map(\.displayName).joined(separator: " ↔ ")) · \(app.t.changesCount(entry.totalOperations))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button(app.t.viewHistory) {
                app.selectedTab = .history
            }
            .buttonStyle(.borderless)
            .font(.caption)
        }
        .padding(14)
        .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

struct BrowserCardView: View {
    @EnvironmentObject var app: AppState
    let source: SourceID
    let availability: BrowserAvailability

    private var iconName: String {
        switch source {
        case .safari: return "safari"
        case .chrome: return "globe"
        case .brave: return "shield.lefthalf.filled"
        case .firefox: return "flame"
        case .edge: return "wave.3.right.circle"
        case .vivaldi: return "v.circle"
        case .arc: return "sparkles"
        case .opera, .operaGX: return "o.circle"
        }
    }

    private var statusColor: Color {
        switch availability {
        case .ready: return .green
        case .notInstalled: return .secondary
        case .permissionRequired, .browserMustClose, .extensionNotConnected: return .orange
        case .error: return .red
        }
    }

    private var statusSubtitle: String {
        if case .extensionNotConnected = availability, !AppState.isBrowserRunning(source) {
            return app.t.browserClosedStatus
        }
        return app.t.availabilityLabel(availability)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: iconName)
                    .font(.title2)
                    .foregroundStyle(availability.isReady ? Color.accentColor : Color.secondary)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        Text(source.displayName)
                            .font(.headline)
                    }
                    HStack(spacing: 5) {
                        Circle()
                            .fill(statusColor)
                            .frame(width: 7, height: 7)
                        Text(statusSubtitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
            }

            Divider()

            statusDetailView
                .frame(minHeight: 46, alignment: .topLeading)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Color.primary.opacity(0.08), lineWidth: 1)
        )
    }

    @ViewBuilder
    private var statusDetailView: some View {
        switch availability {
        case let .ready(count, detail):
            VStack(alignment: .leading, spacing: 3) {
                Text(app.t.bookmarksCount(count))
                    .font(.subheadline.weight(.medium))
                if let detail {
                    let localizedDetail: String = {
                        if source == .safari { return app.t.safariReadyDetail }
                        if detail == "Active Profile" { return app.t.activeProfileDetail }
                        return detail
                    }()
                    Text(localizedDetail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

        case .notInstalled:
            Text(app.t.notDetectedDetail)
                .font(.caption)
                .foregroundStyle(.secondary)

        case .permissionRequired:
            VStack(alignment: .leading, spacing: 6) {
                Text(app.t.permissionRequiredDetail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                Button(app.t.openSystemSettings) {
                    app.openFullDiskAccessSettings()
                }
                .buttonStyle(.link)
                .font(.caption)
            }

        case .browserMustClose:
            VStack(alignment: .leading, spacing: 6) {
                Text(app.t.browserMustCloseDetail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                if source == .safari {
                    Button(app.t.quitSafariAndSync) {
                        Task { await app.quitSafariSyncAndReopen() }
                    }
                    .buttonStyle(.link)
                    .font(.caption)
                    .disabled(app.isBusy)
                }
            }

        case .extensionNotConnected:
            let running = AppState.isBrowserRunning(source)
            VStack(alignment: .leading, spacing: 6) {
                Text(running ? app.t.extensionNotConnectedDetail(source.displayName) : app.t.browserClosedDetail(source.displayName))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                if running {
                    Button(source == .firefox ? app.t.installFromFirefoxAddonsBtn : app.t.installFromChromeStoreBtn) {
                        app.openChromeWebStore(in: source)
                    }
                    .buttonStyle(.link)
                    .font(.caption)
                } else {
                    Button(app.t.openBrowserBtn(source.displayName)) {
                        app.openBrowserApp(source)
                    }
                    .buttonStyle(.link)
                    .font(.caption)
                }
            }

        case let .error(msg):
            Text(msg)
                .font(.caption)
                .foregroundStyle(.red)
                .lineLimit(3)
        }
    }
}
