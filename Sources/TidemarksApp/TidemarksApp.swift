import SwiftUI
import AppKit

@main
struct TidemarksApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    @StateObject private var appState = AppState()
    @AppStorage("show_menu_bar_icon") private var showMenuBarIcon = true

    var body: some Scene {
        WindowGroup("Tidemarks", id: "main") {
            ContentView()
                .environmentObject(appState)
                .frame(minWidth: 820, minHeight: 540)
                .sheet(isPresented: $appState.showOnboarding) {
                    OnboardingView()
                        .environmentObject(appState)
                }
                .sheet(isPresented: $appState.showQuickSearch) {
                    QuickSearchSheet()
                        .environmentObject(appState)
                }
        }
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(after: .textEditing) {
                if appState.enableQuickSearch {
                    Button(appState.t.quickSearchBtn) {
                        appState.showQuickSearch = true
                    }
                    .keyboardShortcut("k", modifiers: .command)
                }
            }
        }

        MenuBarExtra("Tidemarks", systemImage: "bookmark.circle.fill", isInserted: $showMenuBarIcon) {
            MenuBarMenuView()
                .environmentObject(appState)
        }
    }
}

struct MenuBarMenuView: View {
    @EnvironmentObject var app: AppState
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Text(app.autoSyncEnabled ? app.t.autoSyncActiveBadge(app.autoSyncIntervalMinutes) : app.t.autoSyncOffBadge)
        if let last = app.history.first {
            Text(app.t.lastSync(last.completedAt.formatted(date: .omitted, time: .shortened)))
        }
        Divider()
        Button(app.t.openWindow) {
            NSApp.setActivationPolicy(.regular)
            openWindow(id: "main")
            NSApp.activate(ignoringOtherApps: true)
        }
        if app.enableQuickSearch {
            Button(app.t.quickSearchBtn) {
                NSApp.setActivationPolicy(.regular)
                openWindow(id: "main")
                NSApp.activate(ignoringOtherApps: true)
                app.showQuickSearch = true
            }
        }
        Button(app.t.syncNow) {
            Task {
                if (try? app.store.loadBaseTree()) != nil {
                    await app.runAutoSyncTick()
                } else {
                    NSApp.setActivationPolicy(.regular)
                    openWindow(id: "main")
                    NSApp.activate(ignoringOtherApps: true)
                    await app.prepareSync()
                }
            }
        }
        .disabled(app.isBusy)
        Toggle(app.t.autoSyncToggle, isOn: $app.autoSyncEnabled)
        Divider()
        Button(app.t.quitApp) {
            NSApp.terminate(nil)
        }
        .keyboardShortcut("q")
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Terminate any older running instance of Tidemarks so bridge.sock and SQLite never conflict
        let currentPID = ProcessInfo.processInfo.processIdentifier
        if let bundleID = Bundle.main.bundleIdentifier {
            for other in NSRunningApplication.runningApplications(withBundleIdentifier: bundleID) where other.processIdentifier != currentPID {
                other.terminate()
            }
        }
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        // Keep running quietly in background when keep_in_menu_bar is enabled (default: true)
        if UserDefaults.standard.object(forKey: "keep_in_menu_bar") == nil {
            return false
        }
        return !UserDefaults.standard.bool(forKey: "keep_in_menu_bar")
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            NotificationCenter.default.post(name: .tidemarksReopenMainWindow, object: nil)
        }
        return true
    }
}

extension Notification.Name {
    static let tidemarksReopenMainWindow = Notification.Name("tidemarksReopenMainWindow")
}

struct ContentView: View {
    @EnvironmentObject var app: AppState

    var body: some View {
        NavigationSplitView {
            List(app.visibleTabs, selection: $app.selectedTab) { tab in
                HStack {
                    Label(app.t.tabTitle(tab), systemImage: tab.icon)
                    Spacer()
                    if tab == .conflicts && app.unresolvedConflictCount > 0 {
                        Text("\(app.unresolvedConflictCount)")
                            .font(.caption2.weight(.bold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.orange, in: Capsule())
                            .foregroundStyle(.white)
                    }
                }
                .tag(tab)
            }
            .navigationSplitViewColumnWidth(min: 170, ideal: 190, max: 220)
            .safeAreaInset(edge: .bottom) {
                VStack(alignment: .leading, spacing: 6) {
                    if app.enableQuickSearch {
                        Button {
                            app.showQuickSearch = true
                        } label: {
                            Label(app.t.quickSearchBtn, systemImage: "magnifyingglass")
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .buttonStyle(.borderless)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }

                    Button {
                        app.openSupportPage()
                    } label: {
                        Label(app.t.supportTitle, systemImage: "heart")
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(.borderless)
                    .font(.caption)
                    .foregroundStyle(.secondary)

                    Button {
                        app.showOnboarding = true
                    } label: {
                        Label(app.t.setupGuide, systemImage: "questionmark.circle")
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(.borderless)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
                .padding(12)
            }
        } detail: {
            switch app.selectedTab {
            case .overview:
                DashboardView()
            case .tabs:
                TabsHandoffView()
            case .extensions:
                ExtensionsSyncView()
            case .duplicates:
                SecondaryViews.DuplicatesView()
            case .conflicts:
                SecondaryViews.ConflictsView()
            case .backups:
                SecondaryViews.BackupsView()
            case .history:
                SecondaryViews.HistoryView()
            case .settings:
                SecondaryViews.SettingsView()
            }
        }
    }
}
