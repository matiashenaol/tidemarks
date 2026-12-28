import SwiftUI
import TidemarksCore

struct QuickSearchSheet: View {
    @EnvironmentObject var app: AppState
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var targetBrowser: SourceID = .safari

    var results: [BookmarkSearchResult] {
        app.searchBookmarks(query: query)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField(app.t.quickSearchPlaceholder, text: $query)
                    .textFieldStyle(.plain)
                    .font(.title3)
                Picker("", selection: $targetBrowser) {
                    ForEach(app.visibleSources, id: \.self) { src in
                        Text(src.displayName).tag(src)
                    }
                }
                .labelsHidden()
                .frame(width: 110)
                Button(app.t.closeBtn) { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
            .padding(16)

            Divider()

            if results.isEmpty {
                ContentUnavailableView(
                    app.t.noSearchResults,
                    systemImage: "magnifyingglass",
                    description: Text(app.t.quickSearchEmptyDesc)
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(results) { item in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.title.isEmpty ? item.url : item.title)
                                .font(.subheadline.weight(.medium))
                                .lineLimit(1)
                            Text("\(item.folderPath) · \(item.url)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Spacer()
                        Button(app.t.openInBrowser(targetBrowser.displayName)) {
                            if let url = URL(string: item.url) {
                                BrowserLauncher.open(urls: [url], in: targetBrowser)
                                dismiss()
                            }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                    .padding(.vertical, 3)
                }
                .listStyle(.inset)
            }
        }
        .frame(width: 640, height: 440)
    }
}

struct TabsHandoffView: View {
    @EnvironmentObject var app: AppState
    @State private var newGroupName = ""
    @State private var targetBrowser: SourceID = .safari

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text(app.t.tabsTitle)
                    .font(.title2.weight(.semibold))
                Spacer()
                Picker(app.t.openInLabel, selection: $targetBrowser) {
                    ForEach(app.visibleSources, id: \.self) { src in
                        Text(src.displayName).tag(src)
                    }
                }
                .frame(width: 210)
                Button(app.t.refresh) {
                    Task { await app.refreshOpenTabs() }
                }
                .buttonStyle(.bordered)
                .disabled(app.isBusy)
            }

            if !app.outdatedExtensionBrowsers.isEmpty {
                HStack(spacing: 8) {
                    Image(systemName: "info.circle.fill").foregroundStyle(.orange)
                    Text(app.t.outdatedExtensionNotice(app.outdatedExtensionBrowsers.map(\.displayName).joined(separator: ", ")))
                        .font(.caption)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
            }

            if app.openTabs.isEmpty && app.savedTabGroups.isEmpty {
                ContentUnavailableView(
                    app.t.noTabsTitle,
                    systemImage: "square.stack",
                    description: Text(app.t.noTabsDesc)
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List {
                    if !app.openTabs.isEmpty {
                        Section {
                            HStack(spacing: 8) {
                                TextField(app.t.tabGroupNamePlaceholder, text: $newGroupName)
                                    .textFieldStyle(.roundedBorder)
                                Button(app.t.saveTabGroupBtn) {
                                    app.saveCurrentTabsAsGroup(name: newGroupName)
                                    newGroupName = ""
                                }
                                .buttonStyle(.borderedProminent)
                                .disabled(app.openTabs.isEmpty)

                                Button(app.t.sendAllTabsTo(targetBrowser.displayName)) {
                                    Task { await app.openTabs(app.openTabs, in: targetBrowser) }
                                }
                                .buttonStyle(.bordered)
                            }
                            .padding(.vertical, 4)

                            ForEach(app.openTabs) { tab in
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(tab.title).font(.subheadline.weight(.medium)).lineLimit(1)
                                        Text("\(tab.source.displayName) · \(tab.url)")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                    }
                                    Spacer()
                                    Button(app.t.openInBrowser(targetBrowser.displayName)) {
                                        Task { await app.openTabs([tab], in: targetBrowser) }
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                }
                            }
                        } header: {
                            Text("\(app.t.openTabsSection) (\(app.openTabs.count))")
                        }
                    }

                    if !app.savedTabGroups.isEmpty {
                        Section(app.t.savedTabGroupsSection) {
                            ForEach(app.savedTabGroups) { group in
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(group.name).font(.headline)
                                        Text("\(group.tabs.count) tab(s) · \(group.createdAt.formatted(date: .abbreviated, time: .shortened))")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Button(app.t.openInBrowser(targetBrowser.displayName)) {
                                        Task { await app.openTabs(group.tabs, in: targetBrowser) }
                                    }
                                    .buttonStyle(.borderedProminent)
                                    .controlSize(.small)
                                    Button(app.t.deleteBtn, role: .destructive) {
                                        app.deleteTabGroup(id: group.id)
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                }
                                .padding(.vertical, 3)
                            }
                        }
                    }
                }
                .listStyle(.inset)
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .task {
            await app.refreshOpenTabs()
        }
    }
}

struct ExtensionsSyncView: View {
    @EnvironmentObject var app: AppState

    struct GroupedExtension: Identifiable {
        let id: String
        let name: String
        let installedIn: [SourceID]
        let missingIn: [SourceID]
        let storeURL: URL?
    }

    private var connectedChromium: [SourceID] {
        app.readySources.map(\.id).filter { $0 != .safari && $0 != .firefox }
    }

    private var grouped: [GroupedExtension] {
        var byID: [String: (name: String, sources: Set<SourceID>, url: URL?)] = [:]
        for ext in app.chromiumExtensions {
            var cur = byID[ext.id] ?? (name: ext.name, sources: [], url: ext.chromeWebStoreURL)
            cur.sources.insert(ext.source)
            byID[ext.id] = cur
        }
        let connectedSet = Set(connectedChromium)
        return byID.map { (id, val) in
            let installed = val.sources.sorted()
            let missing = connectedSet.subtracting(val.sources).sorted()
            return GroupedExtension(id: id, name: val.name, installedIn: installed, missingIn: missing, storeURL: val.url)
        }
        .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(app.t.extensionsTitle)
                        .font(.title2.weight(.semibold))
                    Text(app.t.extensionsSubtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button(app.t.refresh) {
                    Task { await app.refreshChromiumExtensions() }
                }
                .buttonStyle(.bordered)
                .disabled(app.isBusy)
            }

            if !app.outdatedExtensionBrowsers.isEmpty {
                HStack(spacing: 8) {
                    Image(systemName: "info.circle.fill").foregroundStyle(.orange)
                    Text(app.t.outdatedExtensionNotice(app.outdatedExtensionBrowsers.map(\.displayName).joined(separator: ", ")))
                        .font(.caption)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
            }

            if grouped.isEmpty {
                ContentUnavailableView(
                    app.t.noExtensionsTitle,
                    systemImage: "puzzlepiece.extension",
                    description: Text(app.t.noExtensionsDesc)
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(grouped) { ext in
                    HStack(alignment: .center, spacing: 12) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(ext.name).font(.headline)
                            Text("\(app.t.installedInLabel): \(ext.installedIn.map(\.displayName).joined(separator: ", "))")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        if ext.missingIn.isEmpty {
                            Label(app.t.syncedLabel, systemImage: "checkmark.circle.fill")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.green)
                        } else if let url = ext.storeURL {
                            HStack(spacing: 6) {
                                ForEach(ext.missingIn, id: \.self) { missingBrowser in
                                    Button(app.t.installInBrowser(missingBrowser.displayName)) {
                                        BrowserLauncher.open(urls: [url], in: missingBrowser)
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                }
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
        .task {
            await app.refreshChromiumExtensions()
        }
    }
}
