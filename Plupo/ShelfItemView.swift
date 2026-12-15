//
//  ShelfItemView.swift
//  Plupo
//
//  Created by Antigravity on 06.06.2026.
//

import SwiftUI
import AppKit

struct ShelfItemView: View {
    let item: ShelfItem
    @ObservedObject var viewModel: ShelfViewModel
    
    @State private var isHovering = false
    @EnvironmentObject var prefs: PreferencesStore
    
    var body: some View {
        HStack(spacing: 8) {
            // Icon / Thumbnail representation
            thumbnailView
                .frame(width: thumbnailSize, height: thumbnailSize)
                .cornerRadius(6)
                .shadow(color: Color.black.opacity(0.15), radius: 2, x: 0, y: 1)
            
            // Text details
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title)
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .foregroundColor(.primary)
                    .lineLimit(viewModel.showsShelfDetails ? 2 : 1)
                    .help(item.title)

                Text(item.isInTrash ? String(localized: "files.trash.status", defaultValue: "Original in Trash") : item.subtitle)
                    .font(.system(size: 9, weight: .regular, design: .rounded))
                    .foregroundColor(.secondary)
                    .lineLimit(1)
            }
            
            if item.isInTrash {
                Image(systemName: "trash")
                    .foregroundStyle(.secondary)
                    .help("files.trash.help")
            }
            Spacer()
            
            // Action Buttons (visible on hover)
            if isHovering {
                actionButtons
                    .transition(.opacity.combined(with: .scale(scale: 0.95)))
            }
        }
        .padding(6)
        .frame(height: viewModel.showsShelfDetails ? max(cardHeight, 54) : cardHeight)
        .background(
            RoundedRectangle(cornerRadius: 10)
                .fill(Color(NSColor.windowBackgroundColor).opacity(0.4))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(viewModel.selectedIDs.contains(item.id) ? Color.accentColor : Color.primary.opacity(0.08), lineWidth: 1)
        )
        .contentShape(RoundedRectangle(cornerRadius: 10))
        .overlay(alignment: .leading) {
            NativeDragSource(item: item, viewModel: viewModel, preview: showQuickLook)
                .help("shelf.selection.help")
                // Keep native dragging away from the hover action buttons.
                .padding(.trailing, isHovering ? 66 : 0)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(item.title)
        .accessibilityValue(item.isInTrash ? String(localized: "files.trash.status", defaultValue: "Original in Trash") : item.subtitle)
        .accessibilityAddTraits(viewModel.selectedIDs.contains(item.id) ? .isSelected : [])
        .accessibilityAction(named: Text("shelf.select")) { viewModel.select(item.id, extending: false) }
        .accessibilityAction(named: Text("preview.quickLook")) { showQuickLook() }
        .accessibilityAction(named: Text(item.isLocked ? String(localized: "shelf.accessibility.unlock", defaultValue: "Unlock") : String(localized: "shelf.accessibility.lock", defaultValue: "Lock"))) { viewModel.toggleLock(for: item) }
        .accessibilityAction(named: Text("shelf.action.remove")) { viewModel.removeItem(item) }
        .onHover { hovering in
            withAnimation(.easeInOut(duration: 0.15)) {
                isHovering = hovering
            }
        }

    }
    
    // Custom Thumbnail View
    @ViewBuilder
    private var thumbnailView: some View {
        if case .text(let text) = item.content, let color = ShelfColor(text) {
            Color(nsColor: color.appKitColor)
        } else {
            Image(nsImage: item.thumbnail)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .padding(4)
                .background(Color.primary.opacity(0.04))
        }
    }
    
    // Action Buttons
    private var actionButtons: some View {
        HStack(spacing: 4) {
            // Quick Look Button
            Button(action: { showQuickLook() }) {
                Image(systemName: "eye.fill")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundColor(.secondary)
            }
            .buttonStyle(CardActionButtonStyle())
            .help("preview.quickLook")
            
            // Lock Button
            Button {
                viewModel.toggleLock(for: item, allItems: NSEvent.modifierFlags.contains(.option))
            } label: {
                Image(systemName: item.isLocked ? "lock.fill" : "lock.open.fill")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundColor(item.isLocked ? .accentColor : .secondary)
            }
            .buttonStyle(CardActionButtonStyle())
            .help(item.isLocked ? String(localized: "shelf.unlock.help", defaultValue: "Unlock item. Option-click to unlock all items.")
                                : String(localized: "shelf.lock.help", defaultValue: "Lock item. Option-click to lock all items."))
            
            // Remove Button
            Button(action: { viewModel.removeItem(item) }) {
                Image(systemName: "xmark")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundColor(.red.opacity(0.8))
            }
            .buttonStyle(CardActionButtonStyle())
            .help("shelf.remove.help")
        }
    }
    
    // Quick Look implementation
    private func showQuickLook() {
        PreviewController.shared.show(item)
    }

    // Size settings based on Preferences
    private var cardHeight: CGFloat {
        switch prefs.iconSize {
        case .small: return 42
        case .medium: return 52
        case .large: return 64
        }
    }
    
    private var thumbnailSize: CGFloat {
        switch prefs.iconSize {
        case .small: return 30
        case .medium: return 40
        case .large: return 50
        }
    }
}

private struct CardActionButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .frame(width: 18, height: 18)
            .background(Color(NSColor.controlBackgroundColor).opacity(0.8))
            .clipShape(Circle())
    }
}
