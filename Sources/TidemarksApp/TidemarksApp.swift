import SwiftUI
import AppKit

@main
struct TidemarksApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    @StateObject private var appState = AppState()

    var body: some Scene {
        WindowGroup("Tidemarks") {
            ContentView()
                .environmentObject(appState)
                .frame(minWidth: 820, minHeight: 540)
                .sheet(isPresented: $appState.showOnboarding) {
                    OnboardingView()
                        .environmentObject(appState)
                }
        }
        .windowResizability(.contentMinSize)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }
}

struct ContentView: View {
    @EnvironmentObject var app: AppState

    var body: some View {
        NavigationSplitView {
            List(AppState.Tab.allCases, selection: $app.selectedTab) { tab in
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
