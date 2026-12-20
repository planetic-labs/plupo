//
//  PreferencesStore.swift
//  Plupo
//
//  Created by Antigravity on 06.06.2026.
//

import Foundation
import Combine
import ServiceManagement

enum ShelfPosition: String, CaseIterable {
    case left = "Left"
    case right = "Right"

    var localizedTitle: String {
        switch self {
        case .left: String(localized: "shelf.position.left", defaultValue: "Left", comment: "Option for ShelfPosition.")
        case .right: String(localized: "shelf.position.right", defaultValue: "Right", comment: "Option for ShelfPosition.")
        }
    }
}

enum ShelfSortOrder: String, CaseIterable {
    case oldestFirst = "Oldest First"
    case newestFirst = "Newest First"
    case name = "Name"
    case type = "Type"
    case largestFirst = "Largest First"
    case smallestFirst = "Smallest First"

    var localizedTitle: String {
        switch self {
        case .oldestFirst: String(localized: "shelf.sort.oldest", defaultValue: "Oldest First", comment: "Option for ShelfSortOrder.")
        case .newestFirst: String(localized: "shelf.sort.newest", defaultValue: "Newest First", comment: "Option for ShelfSortOrder.")
        case .name: String(localized: "shelf.sort.name", defaultValue: "Name", comment: "Option for ShelfSortOrder.")
        case .type: String(localized: "shelf.sort.type", defaultValue: "Type", comment: "Option for ShelfSortOrder.")
        case .largestFirst: String(localized: "shelf.sort.largest", defaultValue: "Largest First", comment: "Option for ShelfSortOrder.")
        case .smallestFirst: String(localized: "shelf.sort.smallest", defaultValue: "Smallest First", comment: "Option for ShelfSortOrder.")
        }
    }
}

enum ShelfAlignment: String {
    case top = "Top"
    case center = "Center"
    case bottom = "Bottom"
}

enum ShowBehavior: String, CaseIterable {
    case dragStarts = "When Drag Starts"
    case always = "Always Visible"
    case shortcut = "Shortcut Only"

    var title: String {
        switch self {
        case .dragStarts: String(localized: "shelf.visibility.automatic", defaultValue: "Automatic")
        case .shortcut: String(localized: "shelf.visibility.manual", defaultValue: "Manual (Menu Bar)")
        case .always: String(localized: "shelf.visibility.always", defaultValue: "Always Visible")
        }
    }
}

enum ShakeSensitivity: String, CaseIterable {
    case low = "Low"
    case medium = "Medium"
    case high = "High"

    var minimumDistance: CGFloat {
        switch self {
        case .low: return 28
        case .medium: return 18
        case .high: return 10
        }
    }

    var localizedTitle: String {
        switch self {
        case .low: String(localized: "shelf.shake.low", defaultValue: "Low", comment: "Option for ShakeSensitivity.")
        case .medium: String(localized: "shelf.shake.medium", defaultValue: "Medium", comment: "Option for ShakeSensitivity.")
        case .high: String(localized: "shelf.shake.high", defaultValue: "High", comment: "Option for ShakeSensitivity.")
        }
    }
}

enum IconSize: String, CaseIterable {
    case small = "Small"
    case medium = "Medium"
    case large = "Large"

    var localizedTitle: String {
        switch self {
        case .small: String(localized: "shelf.iconSize.small", defaultValue: "Small", comment: "Option for IconSize.")
        case .medium: String(localized: "shelf.iconSize.medium", defaultValue: "Medium", comment: "Medium icon size.")
        case .large: String(localized: "shelf.iconSize.large", defaultValue: "Large", comment: "Option for IconSize.")
        }
    }
}

class PreferencesStore: ObservableObject {
    static let shared = PreferencesStore()
    
    private enum Key {
        static let alignment = "alignment"
        static let copyNewScreenshots = "copyNewScreenshots"
        static let dropToNotch = "dropToNotch"
        static let excludedDragApps = "excludedDragApps"
        static let iconSize = "iconSize"
        static let keepItemsAfterDrag = "keepItemsAfterDrag"
        static let launchAtLogin = "launchAtLogin"
        static let pointerShelfOffsetX = "pointerShelfOffsetX"
        static let pointerShelfOffsetY = "pointerShelfOffsetY"
        static let position = "position"
        static let shakeSensitivity = "shakeSensitivity"
        static let shelfSortOrder = "shelfSortOrder"
        static let shelfVerticalOffset = "shelfVerticalOffset"
        static let showBehavior = "showBehavior"
        static let showNearPointerOnShake = "showNearPointerOnShake"
        static let showNearScreenEdge = "showNearScreenEdge"
        static let showOnDragStart = "showOnDragStart"
        static let showOnShake = "showOnShake"
        static let showQuickActions = "showQuickActions"
        static let showPointerOnDragStart = "showPointerOnDragStart"
        static let showPointerOnShake = "showPointerOnShake"
        static let showSideShelfOnShake = "showSideShelfOnShake"
    }

    private let defaults: UserDefaults

    @Published var copyNewScreenshots: Bool {
        didSet { defaults.set(copyNewScreenshots, forKey: Key.copyNewScreenshots) }
    }

    @Published var shelfSortOrder: ShelfSortOrder {
        didSet { defaults.set(shelfSortOrder.rawValue, forKey: Key.shelfSortOrder) }
    }

    @Published var position: ShelfPosition {
        didSet { defaults.set(position.rawValue, forKey: Key.position) }
    }
    
    let legacyAlignment: ShelfAlignment
    var shelfVerticalOffset: CGFloat? {
        didSet { defaults.set(shelfVerticalOffset.map { Double($0) }, forKey: Key.shelfVerticalOffset) }
    }


    @Published var showBehavior: ShowBehavior {
        didSet { defaults.set(showBehavior.rawValue, forKey: Key.showBehavior) }
    }
    
    @Published var showNearScreenEdge: Bool {
        didSet { defaults.set(showNearScreenEdge, forKey: Key.showNearScreenEdge) }
    }

    @Published var showOnDragStart: Bool {
        didSet { defaults.set(showOnDragStart, forKey: Key.showOnDragStart) }
    }

    @Published var excludedDragApps: [String: String] {
        didSet { defaults.set(excludedDragApps, forKey: Key.excludedDragApps) }
    }

    @Published private(set) var showMenuBarIcon: Bool {
        didSet { defaults.set(showMenuBarIcon, forKey: "showMenuBarIcon") }
    }
    @Published private(set) var showDockIcon: Bool {
        didSet { defaults.set(showDockIcon, forKey: "showDockIcon") }
    }
    @Published var showingApplicationData = false
    @Published var showTemporaryDataFirst = false

    func setMenuBarIconVisible(_ visible: Bool) {
        if !visible && !showDockIcon { showDockIcon = true }
        showMenuBarIcon = visible
    }

    func setDockIconVisible(_ visible: Bool) {
        if !visible && !showMenuBarIcon { showMenuBarIcon = true }
        showDockIcon = visible
    }

    @Published var concurrentActions: Int {
        didSet { defaults.set(concurrentActions, forKey: "concurrentActions") }
    }
    @Published var showQuickActions: Bool {
        didSet { defaults.set(showQuickActions, forKey: Key.showQuickActions) }
    }
    @Published var showPointerOnDragStart: Bool {
        didSet { defaults.set(showPointerOnDragStart, forKey: Key.showPointerOnDragStart) }
    }

    @Published var showNearPointerOnShake: Bool {
        didSet { defaults.set(showNearPointerOnShake, forKey: Key.showPointerOnShake) }
    }

    static let pointerShelfPresetDistance = 150

    @Published var pointerShelfOffsetX: Int {
        didSet { defaults.set(pointerShelfOffsetX, forKey: Key.pointerShelfOffsetX) }
    }

    @Published var pointerShelfOffsetY: Int {
        didSet { defaults.set(pointerShelfOffsetY, forKey: Key.pointerShelfOffsetY) }
    }

    @Published var showOnShake: Bool {
        didSet { defaults.set(showOnShake, forKey: Key.showSideShelfOnShake) }
    }

    var anyShelfShowsOnShake: Bool { showOnShake || showNearPointerOnShake }

    @Published var shakeSensitivity: ShakeSensitivity {
        didSet { defaults.set(shakeSensitivity.rawValue, forKey: Key.shakeSensitivity) }
    }

    @Published var dropToNotch: Bool {
        didSet { defaults.set(dropToNotch, forKey: Key.dropToNotch) }
    }

    @Published var keepItemsAfterDrag: Bool {
        didSet { defaults.set(keepItemsAfterDrag, forKey: Key.keepItemsAfterDrag) }
    }
    
    @Published var iconSize: IconSize {
        didSet { defaults.set(iconSize.rawValue, forKey: Key.iconSize) }
    }
    
    @Published private(set) var launchAtLogin = false
    @Published private(set) var loginRequiresApproval = false
    @Published var loginError: String?

    func refreshLoginStatus() {
        let status = SMAppService.mainApp.status
        launchAtLogin = status == .enabled || status == .requiresApproval
        loginRequiresApproval = status == .requiresApproval
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        loginError = nil
        do {
            if enabled && SMAppService.mainApp.status != .enabled && SMAppService.mainApp.status != .requiresApproval {
                try SMAppService.mainApp.register()
            } else if !enabled && SMAppService.mainApp.status != .notRegistered {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            loginError = String(localized: "settings.login.error", defaultValue: "Could not update launch at login. Install a signed copy of Plupo in Applications and try again.")
        }
        refreshLoginStatus()
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let dockVisible = defaults.bool(forKey: "showDockIcon")
        self.showDockIcon = dockVisible
        self.showMenuBarIcon = !dockVisible || (defaults.object(forKey: "showMenuBarIcon") as? Bool ?? true)
        self.copyNewScreenshots = defaults.bool(forKey: Key.copyNewScreenshots)
        self.shelfSortOrder = defaults.string(forKey: Key.shelfSortOrder)
            .flatMap(ShelfSortOrder.init(rawValue:)) ?? .oldestFirst
        self.concurrentActions = min(8, max(1, defaults.object(forKey: "concurrentActions") as? Int ?? 3))
        self.showQuickActions = defaults.bool(forKey: Key.showQuickActions)
        self.showPointerOnDragStart = defaults.bool(forKey: Key.showPointerOnDragStart)
        self.pointerShelfOffsetX = defaults.integer(forKey: Key.pointerShelfOffsetX)
        self.pointerShelfOffsetY = defaults.object(forKey: Key.pointerShelfOffsetY) as? Int
            ?? Self.pointerShelfPresetDistance
        self.position = ShelfPosition(rawValue: defaults.string(forKey: Key.position) ?? "") ?? .right
        self.shelfVerticalOffset = (defaults.object(forKey: Key.shelfVerticalOffset) as? Double).map { CGFloat($0) }
        self.legacyAlignment = ShelfAlignment(rawValue: defaults.string(forKey: Key.alignment) ?? "") ?? .center
        self.showBehavior = ShowBehavior(rawValue: defaults.string(forKey: Key.showBehavior) ?? "") ?? .dragStarts
        self.dropToNotch = defaults.object(forKey: Key.dropToNotch) as? Bool ?? true
        let edgeActivation = defaults.object(forKey: Key.showNearScreenEdge) as? Bool
            ?? defaults.object(forKey: Key.showOnDragStart) as? Bool ?? true
        self.showNearScreenEdge = edgeActivation
        self.showOnDragStart = defaults.object(forKey: Key.showOnDragStart) as? Bool ?? true
        self.shakeSensitivity = ShakeSensitivity(rawValue: defaults.string(forKey: Key.shakeSensitivity) ?? "") ?? .medium
        self.excludedDragApps = defaults.dictionary(forKey: Key.excludedDragApps) as? [String: String] ?? [:]
        let legacyShake = defaults.bool(forKey: Key.showOnShake)
        let legacyPointer = defaults.bool(forKey: Key.showNearPointerOnShake)
        self.showOnShake = defaults.object(forKey: Key.showSideShelfOnShake) as? Bool
            ?? (legacyShake && !legacyPointer)
        self.showNearPointerOnShake = defaults.object(forKey: Key.showPointerOnShake) as? Bool
            ?? (legacyShake && legacyPointer)
        self.keepItemsAfterDrag = defaults.object(forKey: Key.keepItemsAfterDrag) as? Bool ?? false
        self.iconSize = IconSize(rawValue: defaults.string(forKey: Key.iconSize) ?? "") ?? .medium
        defaults.set(edgeActivation, forKey: Key.showNearScreenEdge)
        defaults.removeObject(forKey: Key.launchAtLogin)
        refreshLoginStatus()
    }
}
