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

    var body: some View {
        VStack(spacing: 0) {
            TabView {
                PreferencesPage {
                    GeneralPreferencesTab(prefs: prefs, updates: .shared, persistence: persistence)
                }
                .tabItem { Label("settings.tab.general", systemImage: "gearshape") }

                PreferencesPage {
                    ShelfPreferencesTab(prefs: prefs, shelfShortcut: .shared)
                }
                .tabItem { Label("settings.tab.shelf", systemImage: "rectangle.righthalf.inset.filled") }

                PreferencesPage {
                    MonitoringPreferencesTab(prefs: prefs, monitoredFolders: .shared, legacyFolder: .downloads, screenshots: .shared)
                }
                .tabItem { Label("settings.tab.monitoring", systemImage: "folder") }

                PreferencesPage {
                    ShortcutPreferencesTab(shelfShortcut: .shared)
                }
                .tabItem { Label("settings.tab.shortcuts", systemImage: "keyboard") }

                PreferencesPage { ExtensionPreferencesTab() }
                    .tabItem { Label("settings.tab.extensions", systemImage: "puzzlepiece.extension") }
            }
            .padding(.horizontal, 12)
            .padding(.top, 12)

            Divider()

            HStack {
                Spacer()
                Button("common.done") { NSApp.keyWindow?.close() }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
            }
            .padding(16)
        }
        .frame(width: 580, height: 420)
        .sheet(isPresented: $prefs.showingTemporaryFiles) {
            TemporaryFileList(model: WindowManager.shared.shelfViewModel)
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
                .padding(12)
        }
    }
}
