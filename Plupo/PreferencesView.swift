//
//  PreferencesView.swift
//  Plupo
//
//  Created by Antigravity on 06.06.2026.
//

import SwiftUI

struct PreferencesView: View {
    var persistence: ShelfPersistence? = nil
    @EnvironmentObject var prefs: PreferencesStore

    private enum Page: CaseIterable, Identifiable {
        case general, shelf, monitoring, shortcuts, extensions, integrations

        var id: Self { self }

        var title: LocalizedStringKey {
            switch self {
            case .general: "settings.tab.general"
            case .shelf: "settings.tab.shelf"
            case .monitoring: "settings.tab.monitoring"
            case .shortcuts: "settings.tab.shortcuts"
            case .extensions: "settings.tab.extensions"
            case .integrations: "settings.integrations.title"
            }
        }

        var symbol: String {
            switch self {
            case .general: "gearshape"
            case .shelf: "rectangle.righthalf.inset.filled"
            case .monitoring: "folder.badge.gearshape"
            case .shortcuts: "keyboard"
            case .extensions: "puzzlepiece.extension"
            case .integrations: "link"
            }
        }
    }

    @State private var selection: Page? = .general

    var body: some View {
        let page = selection ?? .general
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                List(Page.allCases, selection: $selection) { entry in
                    Label(entry.title, systemImage: entry.symbol)
                        .padding(.vertical, 4)
                        .tag(entry)
                }
                .listStyle(.sidebar)
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: "Plupo").font(.headline)
                    if let version = UpdateChecker.shared.installedVersion {
                        Text(String(localized: "status.version", defaultValue: "Version \(version)"))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
            }
            .frame(width: 180)
            .background(.regularMaterial)

            Divider()

            VStack(spacing: 0) {
                Label(page.title, systemImage: page.symbol)
                    .font(.title2.weight(.semibold))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 22)
                    .padding(.vertical, 16)
                    .accessibilityAddTraits(.isHeader)
                Divider()

                PreferencesPage {
                    switch page {
                    case .general:
                        GeneralPreferencesTab(prefs: prefs, updates: .shared)
                    case .shelf:
                        ShelfPreferencesTab(prefs: prefs, shelfShortcut: .shared)
                    case .monitoring:
                        MonitoringPreferencesTab(prefs: prefs, monitoredFolders: .shared, legacyFolder: .downloads, screenshots: .shared)
                    case .shortcuts:
                        ShortcutPreferencesTab(shelfShortcut: .shared)
                    case .extensions:
                        ExtensionPreferencesTab()
                    case .integrations:
                        IntegrationSettings()
                    }
                }
                .id(page)

                Divider()
                HStack {
                    Spacer()
                    Button("common.done") { NSApp.keyWindow?.close() }
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.defaultAction)
                }
                .padding(14)
            }
        }
        .frame(minWidth: 740, minHeight: 490)
        .sheet(isPresented: $prefs.showingApplicationData) {
            ApplicationDataView(model: WindowManager.shared.shelfViewModel, persistence: persistence,
                                showTemporaryFirst: prefs.showTemporaryDataFirst)
        }
        .onAppear { prefs.refreshLoginStatus() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            prefs.refreshLoginStatus()
        }
    }
}

#Preview {
    PreferencesView()
        .environmentObject(PreferencesStore.shared)
}

private struct PreferencesPage<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) { content }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 22)
                .padding(.vertical, 16)
        }
    }
}


struct PreferencesCard<Content: View>: View {
    private let title: LocalizedStringKey?
    private let symbol: String?
    private let content: Content

    init(_ title: LocalizedStringKey? = nil, symbol: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.symbol = symbol
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let title, let symbol {
                Label(title, systemImage: symbol)
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                Divider()
            }
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(.quaternary.opacity(0.55), in: RoundedRectangle(cornerRadius: 12))
    }
}
