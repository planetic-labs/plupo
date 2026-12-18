//
//  ShelfView.swift
//  Plupo
//
//  Created by Antigravity on 06.06.2026.
//

import SwiftUI
import UniformTypeIdentifiers

struct ShelfView: View {
    @ObservedObject var viewModel: ShelfViewModel
    var isPointerDropTarget = false
    @State private var isTargeted = false
    @EnvironmentObject var prefs: PreferencesStore
    
    var body: some View {
        ZStack {
            // Vibancy Acrylic Background
            VisualEffectView()
                .cornerRadius(12)
            
            if isPointerDropTarget {
                Image(systemName: "square.and.arrow.down")
                    .font(.system(size: 25, weight: .medium))
                    .foregroundStyle(isTargeted ? Color.accentColor : Color.primary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .accessibilityLabel("shelf.drop.accessibility")
            } else if viewModel.isCollapsed {
                Button {
                    WindowManager.shared.expandShelf()
                } label: {
                    Image(systemName: prefs.position == .left ? "chevron.right" : "chevron.left")
                        .font(.system(size: 10, weight: .semibold))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("shelf.expand")
                .help("shelf.expand")
            } else {
                VStack(spacing: 0) {
                    // Header (App Name / Controls)
                    headerView
                        .padding(.horizontal, 10)
                        .padding(.top, 10)
                        .padding(.bottom, 6)
                
                
                    OperationList(queue: viewModel.operations)
                    // Content area
                    if viewModel.items.isEmpty {
                        placeholderView
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        ScrollView(.vertical, showsIndicators: viewModel.showsShelfDetails) {
                            ScrollViewReader { proxy in
                                LazyVStack(spacing: 8) {
                                    ForEach(viewModel.displayRows(sortedBy: prefs.shelfSortOrder)) { row in
                                        if let stack = row.header {
                                            stackHeader(stack, first: row.item)
                                                .id(row.id)
                                        } else {
                                            ShelfItemView(item: row.item, viewModel: viewModel)
                                                .padding(.leading, row.indented ? 8 : 0)
                                                .id(row.id)
                                        }
                                    }
                                }
                                .padding(8)
                                .onChange(of: viewModel.keyboardRowID) {
                                    if let id = viewModel.keyboardRowID { proxy.scrollTo(id) }
                                }
                                .onChange(of: viewModel.items.count) {
                                    // Auto scroll to latest item
                                    if let lastItem = viewModel.items.last {
                                        withAnimation(.easeOut(duration: 0.2)) {
                                            let target = viewModel.displayRowID(for: lastItem)
                                            let anchor: UnitPoint? = switch prefs.shelfSortOrder {
                                            case .oldestFirst: .bottom
                                            case .newestFirst: .top
                                            case .name, .type, .largestFirst, .smallestFirst: nil
                                            }
                                            proxy.scrollTo(target, anchor: anchor)
                                        }
                                    }
                                }
                            }
                        }
                    }
                
                
                    if let message = viewModel.persistenceMessage {
                        Text(message)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .padding(8)
                    }

                    if let status = viewModel.fileTransferStatus {
                        HStack {
                            Text(status)
                                .font(.caption2)
                                .lineLimit(1)
                            Spacer()
                            Button("common.cancel") {
                                viewModel.fileTransferCancelled = true
                                viewModel.fileTransferStatus = String(localized: "files.transfer.finishing", defaultValue: "Finishing current file…")
                            }
                            .controlSize(.small)
                        }
                        .padding(8)
                    }

                    if let error = viewModel.dropError {
                        HStack(alignment: .top) {
                            Text(error).font(.caption2).foregroundStyle(.secondary)
                            Button { viewModel.dismissDropError() } label: {
                                Image(systemName: "xmark")
                            }
                            .buttonStyle(.plain)
                            .help("shelf.message.dismiss")
                        }
                        .padding(8)
                    }

                    // Footer (Action Controls)
                    footerView
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                }
            }
        }
        .contentShape(Rectangle())
        .edgesIgnoringSafeArea(.all)
        .overlay(
            // Highlight border when dragging files over Plupo
            RoundedRectangle(cornerRadius: 12)
                .stroke(isTargeted ? Color.accentColor : Color.primary.opacity(0.12), lineWidth: isTargeted ? 2 : 1)
                .allowsHitTesting(false)
        )
        // Set up drop destination
        .onDrop(of: ShelfImportPolicy.shelfTypes, isTargeted: $isTargeted) { providers in
            return viewModel.handleDroppedProviders(providers)
        }
    }
    
    private func stackHeader(_ stack: ShelfViewModel.Stack, first: ShelfItem) -> some View {
        let expanded = viewModel.expandedStacks.contains(stack.id)
        return HStack(spacing: 4) {
            Label(String(localized: "shelf.stack.fileCount", defaultValue: "\(stack.members.count) files"), systemImage: "square.stack")
                .font(.system(size: 11, weight: .semibold))
                .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
                .contentShape(Rectangle())
                .overlay {
                    NativeDragSource(item: first, viewModel: viewModel, stack: stack) {
                        viewModel.toggleStack(stack.id)
                    }
                    .help("shelf.stack.drag")
                }
            Button {
                viewModel.toggleStack(stack.id)
            } label: {
                Image(systemName: expanded ? "chevron.down" : "chevron.right")
            }
            .buttonStyle(.plain)
            .accessibilityLabel(expanded ? String(localized: "shelf.stack.collapse", defaultValue: "Collapse stack") : String(localized: "shelf.stack.expand", defaultValue: "Expand stack"))
        }
        .padding(.horizontal, 8)
        .background(.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 10))
        .accessibilityElement(children: .combine)
        .accessibilityValue(expanded ? String(localized: "shelf.stack.expanded", defaultValue: "Expanded") : String(localized: "shelf.stack.collapsed", defaultValue: "Collapsed"))
        .accessibilityAction(named: Text(expanded ? String(localized: "shelf.stack.collapse", defaultValue: "Collapse stack") : String(localized: "shelf.stack.expand", defaultValue: "Expand stack"))) {
            viewModel.toggleStack(stack.id)
        }
    }

    // Header View
    private var headerView: some View {
        HStack {
            Text("app.name")
                .fixedSize(horizontal: true, vertical: false)
                .font(.system(size: 12, weight: .bold, design: .rounded))
                .foregroundColor(.primary.opacity(0.8))
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 4)
                    .onChanged { _ in WindowManager.shared.moveShelfWithPointer() }
                    .onEnded { _ in WindowManager.shared.finishMovingShelf() })
                .help("shelf.move.help")

            if !viewModel.items.isEmpty || viewModel.showsShelfDetails {
                let title = viewModel.showsShelfDetails
                    ? String(localized: "shelf.compact", defaultValue: "Return to Compact Shelf")
                    : String(localized: "shelf.details", defaultValue: "Show Shelf Details")
                Button {
                    WindowManager.shared.toggleShelfDetails()
                } label: {
                    headerIcon(viewModel.showsShelfDetails
                               ? "arrow.down.right.and.arrow.up.left"
                               : "arrow.up.left.and.arrow.down.right")
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(verbatim: title))
                .help(Text(verbatim: title))
            }

            // Clear All Button
            if !viewModel.items.isEmpty {
                Menu {
                    Picker("shelf.sort.title", selection: $prefs.shelfSortOrder) {
                        ForEach(ShelfSortOrder.allCases, id: \.self) { order in
                            Text(order.localizedTitle).tag(order)
                        }
                    }
                } label: {
                    headerIcon("arrow.up.arrow.down", pointSize: 10)
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .accessibilityLabel("shelf.sort.help")
                .help("shelf.sort.help")

                Button(action: {
                    withAnimation(.spring()) {
                        viewModel.clearAll()
                    }
                }) {
                    headerIcon("trash")
                }
                .buttonStyle(.plain)
                .help("shelf.clearUnlocked")
            }
        }
    }
    
    private func headerIcon(_ name: String, pointSize: CGFloat = 11) -> Image {
        let configuration = NSImage.SymbolConfiguration(pointSize: pointSize, weight: .regular)
            .applying(NSImage.SymbolConfiguration(paletteColors: [.secondaryLabelColor]))
        // The native menu button can override the label's SwiftUI font and tint.
        if let symbol = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(configuration) {
            return Image(nsImage: symbol).renderingMode(.original)
        }
        return Image(systemName: name)
    }

    // Footer View
    private var footerView: some View {
        HStack {
            // Preferences Button
            Button(action: {
                WindowManager.shared.showPreferencesWindow()
            }) {
                Image(systemName: "gearshape.fill")
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
            }
            .buttonStyle(.plain)
            .help("shelf.settings")
            
            Spacer()
            
            // Item Counter
            Text(String(localized: "shelf.itemCount", defaultValue: "\(viewModel.items.count) items"))
                .font(.system(size: 10, weight: .semibold, design: .rounded))
                .foregroundColor(.secondary)
            Spacer()
            
            // Hide Panel Button
            Button(action: {
                WindowManager.shared.minimizeShelf()
            }) {
                Image(systemName: "chevron.right.2")
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                    .rotationEffect(.degrees(prefs.position == .left ? 180 : 0))
            }
            .buttonStyle(.plain)
            .help("shelf.minimize")
        }
    }
    
    // Empty State Placeholder
    private var placeholderView: some View {
        VStack(spacing: 8) {
            Image(systemName: "arrow.down.doc.fill")
                .font(.system(size: 24))
                .foregroundColor(.secondary.opacity(0.6))
            
            Text("shelf.drop.prompt")
                .font(.system(size: 11, weight: .medium, design: .rounded))
                .foregroundColor(.secondary.opacity(0.7))
                .multilineTextAlignment(.center)
        }
        .help("shelf.drop.prompt")
        .accessibilityLabel("shelf.drop.prompt")
        .opacity(isTargeted ? 0.4 : 1.0)
    }
}

private struct OperationList: View {
    @ObservedObject var queue: ShelfOperations

    var body: some View {
        if !queue.cards.isEmpty {
            ScrollView {
                VStack(spacing: 5) {
                    ForEach(queue.cards) { card in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 5) {
                                Image(systemName: card.symbol).foregroundStyle(.secondary)
                                Text(verbatim: card.title).font(.caption.bold()).lineLimit(1).truncationMode(.middle)
                                Spacer(minLength: 0)
                                switch card.phase {
                                case .running where card.external:
                                    Button { queue.dismiss(card.id) } label: { Image(systemName: "stop.circle") }
                                        .help("operations.stop").accessibilityLabel("operations.stop")
                                case .waiting, .running:
                                    Button { queue.dismiss(card.id) } label: { Image(systemName: "xmark.circle") }
                                        .help("operations.cancel").accessibilityLabel("operations.cancel")
                                case .failed:
                                    Button { queue.dismiss(card.id) } label: { Image(systemName: "xmark") }
                                        .help("shelf.message.dismiss").accessibilityLabel("shelf.message.dismiss")
                                default: EmptyView()
                                }
                            }
                            switch card.phase {
                            case .waiting: Text("operations.waiting").foregroundStyle(.secondary)
                            case .stopping: Text("operations.stopping").foregroundStyle(.secondary)
                            case .running:
                                HStack(spacing: 5) {
                                    if let fraction = card.fraction {
                                        ProgressView(value: fraction).progressViewStyle(.linear)
                                        Text(fraction, format: .percent.precision(.fractionLength(0))).monospacedDigit()
                                    } else {
                                        ProgressView().controlSize(.mini)
                                        if card.message == nil { Text("operations.running") }
                                    }
                                }
                                if let message = card.message {
                                    Text(verbatim: message).lineLimit(1).help(Text(verbatim: message))
                                }
                            case .done(let text):
                                HStack(spacing: 4) {
                                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                                    Text(verbatim: text)
                                }
                            case .failed(let reason):
                                Text(verbatim: reason).lineLimit(2).foregroundStyle(.red).help(Text(verbatim: reason))
                                if card.allowsRetry {
                                    Button("operations.retry") { queue.retry(card.id) }.foregroundStyle(Color.accentColor)
                                }
                            }
                        }
                        .buttonStyle(.plain)
                        .font(.caption2)
                        .padding(8)
                        .background(.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 9))
                        .transition(.opacity.combined(with: .move(edge: .top)))
                    }
                }
                .padding(.horizontal, 8)
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(maxHeight: min(185, CGFloat(queue.cards.count) * 84))
            .animation(.easeOut(duration: 0.18), value: queue.cards.map(\.id))
        }
    }
}
