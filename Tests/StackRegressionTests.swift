import Foundation

enum StackRegressionTests {
    // Verify the flattened contents even when a stack is currently collapsed.
    private static func check(_ model: ShelfViewModel, _ expected: [ShelfItem]) {
        let ids = expected.map(\.id)
        precondition(model.items.map(\.id) == ids && Set(ids).count == ids.count)
        let groups = Set(model.stacks.map(\.id))
        precondition(groups.count == model.stacks.count && groups.isDisjoint(with: ids))
        precondition(model.expandedStacks.isSubset(of: groups))
        let members = model.stacks.flatMap(\.members)
        precondition(members.count == Set(members).count && Set(members).isSubset(of: ids))
        for stack in model.stacks {
            precondition(stack.members.count >= 2)
            precondition(model.stackItems(stack).map(\.id) == stack.members)
        }
        for order in ShelfSortOrder.allCases {
            let displayed = model.displayItems(sortedBy: order)
            let visible = model.displayRows(sortedBy: order)
            var seen = Set<UUID>()
            let expectedRows = displayed.flatMap { item -> [UUID] in
                guard let group = model.stack(for: item) else { return [item.id] }
                let header = seen.insert(group.id).inserted ? [group.id] : []
                return model.expandedStacks.contains(group.id) ? header + [item.id] : header
            }
            precondition(visible.map(\.id) == expectedRows)
            precondition(displayed.allSatisfy { expectedRows.contains(model.displayRowID(for: $0)) })
            precondition(displayed.count == ids.count && Set(displayed.map(\.id)) == Set(ids))
            for stack in model.stacks {
                let start = displayed.firstIndex { $0.id == stack.members[0] }!
                let rows = displayed[start...].prefix(stack.members.count)
                precondition(rows.map(\.id) == stack.members)
                precondition(rows.allSatisfy { model.stack(for: $0)?.id == stack.id })
            }
        }
    }

    static func run(at location: URL, defaults: UserDefaults) throws {
        let a = ShelfItem(content: .text("A"))
        let b = ShelfItem(content: .text("B"))
        let c = ShelfItem(content: .text("C"))
        let d = ShelfItem(content: .text("D"))
        let e = ShelfItem(content: .text("E"))
        let shelf = ShelfViewModel()
        let store = ShelfPersistence(model: shelf, location: location, defaults: defaults)

        let id = shelf.addItemsToFolderStack([a, b], continuing: nil)
        shelf.toggleStack(id)
        check(shelf, [a, b])
        shelf.removeItem(a)
        check(shelf, [b])
        precondition(shelf.stacks.isEmpty)
        shelf.addItemsToFolderStack([c], continuing: id)
        check(shelf, [b, c])
        shelf.restoreLastRemoved()
        check(shelf, [a, b, c])
        precondition(shelf.stacks == [.init(id: id, members: [a.id, b.id, c.id])])
        precondition(shelf.expandedStacks.contains(id))

        shelf.removeItem(a)
        check(shelf, [b, c])
        shelf.addItemsToFolderStack([d], continuing: id)
        shelf.toggleStack(id)
        check(shelf, [b, c, d])
        shelf.restoreLastRemoved()
        check(shelf, [a, b, c, d])
        precondition(shelf.stacks == [.init(id: id, members: [a.id, b.id, c.id, d.id])])
        precondition(!shelf.expandedStacks.contains(id), "Undo must respect a later collapse")
        store.close()

        // Continue the same group after launch, then split it while undo is pending.
        let resumed = ShelfViewModel()
        let resumedStore = ShelfPersistence(model: resumed, location: location, defaults: defaults)
        check(resumed, [a, b, c, d])
        resumed.removeItem(b)
        check(resumed, [a, c, d])
        resumed.splitStack(id)
        check(resumed, [a, c, d])
        let fresh = resumed.addItemsToFolderStack([e], continuing: id)
        check(resumed, [a, c, d, e])
        resumed.restoreLastRemoved()
        check(resumed, [a, b, c, d, e])
        precondition(fresh != id && resumed.stacks.isEmpty)
        resumedStore.close()

        let last = ShelfViewModel()
        let lastStore = ShelfPersistence(model: last, location: location, defaults: defaults)
        check(last, [a, b, c, d, e])
        precondition(last.stacks.isEmpty)
        let f = ShelfItem(content: .text("F"))
        last.addItemsToFolderStack([f, f, a], continuing: fresh)
        check(last, [a, b, c, d, e, f])
        precondition(last.stacks == [.init(id: fresh, members: [e.id, f.id])])
        lastStore.close()

        // Remove all of one group and part of another in the same operation.
        let mixed = ShelfViewModel()
        let first = mixed.addItemsToFolderStack([a, b], continuing: nil)
        let second = mixed.addItemsToFolderStack([c, d], continuing: nil)
        check(mixed, [a, b, c, d])
        mixed.finishDrag(itemIDs: [a.id, b.id, d.id], operation: .copy, keepItems: false)
        check(mixed, [c])
        mixed.addItemsToFolderStack([e], continuing: first)
        check(mixed, [c, e])
        mixed.addItemsToFolderStack([f], continuing: second)
        check(mixed, [c, e, f])
        mixed.restoreLastRemoved()
        check(mixed, [a, b, c, d, e, f])
        precondition(mixed.stacks == [.init(id: first, members: [a.id, b.id, e.id]),
                                      .init(id: second, members: [c.id, d.id, f.id])])

        let singleton = ShelfViewModel()
        singleton.addItems([a])
        let migrated = singleton.migrateFolderGroup(members: [a.id])!
        check(singleton, [a])
        singleton.addItemsToFolderStack([b], continuing: migrated)
        check(singleton, [a, b])
        singleton.removeItem(b)
        check(singleton, [a])
        singleton.splitStack(migrated)
        singleton.restoreLastRemoved()
        check(singleton, [a, b])
        precondition(singleton.stacks.isEmpty)

        // 0.1.11 could reference temporary cards that were never written.
        let bytes = try Data(contentsOf: location)
        var legacy = try PropertyListSerialization.propertyList(from: bytes, format: nil) as! [String: Any]
        legacy.removeValue(forKey: "version")
        func loadLegacy(_ stacks: [ShelfViewModel.Stack], blocked: Bool) throws {
            let data = try PropertyListEncoder().encode(stacks)
            legacy["stacks"] = try PropertyListSerialization.propertyList(from: data, format: nil)
            let original = try PropertyListSerialization.data(fromPropertyList: legacy, format: .binary, options: 0)
            try original.write(to: location)
            let model = ShelfViewModel()
            let restored = ShelfPersistence(model: model, location: location, defaults: defaults)
            if blocked {
                precondition(restored.loadResult == .failed)
                model.addItems([a])
            } else {
                precondition(restored.loadResult == .loaded)
                check(model, [a, b, c, d, e, f])
                precondition(model.stacks == [.init(id: first, members: [a.id, b.id])])
            }
            restored.close()
            let after = try Data(contentsOf: location)
            precondition(after == original, "Opening an old or invalid snapshot must not overwrite it")
        }
        let pair = ShelfViewModel.Stack(id: first, members: [a.id, b.id])
        try loadLegacy([pair, .init(id: second, members: [c.id, UUID()])], blocked: false)
        try loadLegacy([pair, .init(id: second, members: [b.id, c.id])], blocked: true)
        try loadLegacy([pair, .init(id: first, members: [c.id, d.id])], blocked: true)
        try loadLegacy([.init(id: a.id, members: [c.id, d.id])], blocked: true)
        try loadLegacy([.init(id: first, members: [a.id, a.id])], blocked: true)
        print("Passed stack undo, sorting and persistence checks")
    }
}
