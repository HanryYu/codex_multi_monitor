import Foundation

extension Notification.Name {
    static let accountDisplayOrderChanged = Notification.Name("CodexMonitor.accountDisplayOrderChanged")
}

enum AccountDisplayItem: Hashable, Identifiable {
    case account(UUID)
    case antigravity

    var id: String {
        switch self {
        case .account(let accountID):
            return "account:\(accountID.uuidString)"
        case .antigravity:
            return "antigravity"
        }
    }

    var accountID: UUID? {
        guard case .account(let accountID) = self else { return nil }
        return accountID
    }
}

struct AntigravityDisplayPosition: Codable, Equatable {
    var index: Int
    var afterAccountID: UUID?
    var beforeAccountID: UUID?
}

enum AccountDisplayOrder {
    static let antigravityPositionKey = "CodexMonitor.antigravityDisplayPosition"

    static func loadAntigravityPosition(defaults: UserDefaults = .standard) -> AntigravityDisplayPosition? {
        guard let data = defaults.data(forKey: antigravityPositionKey) else { return nil }
        return try? JSONDecoder().decode(AntigravityDisplayPosition.self, from: data)
    }

    static func saveAntigravityPosition(
        _ position: AntigravityDisplayPosition,
        defaults: UserDefaults = .standard
    ) {
        guard let data = try? JSONEncoder().encode(position) else { return }
        defaults.set(data, forKey: antigravityPositionKey)
        NotificationCenter.default.post(name: .accountDisplayOrderChanged, object: nil)
    }

    static func resolvedAntigravityIndex(
        in accountIDs: [UUID],
        defaults: UserDefaults = .standard
    ) -> Int {
        guard let position = loadAntigravityPosition(defaults: defaults) else {
            return 0
        }

        if position.index == 0, position.afterAccountID == nil {
            return 0
        }

        let afterIndex = position.afterAccountID.flatMap { accountIDs.firstIndex(of: $0) }
        let beforeIndex = position.beforeAccountID.flatMap { accountIDs.firstIndex(of: $0) }

        if position.beforeAccountID == nil, let afterIndex {
            return afterIndex + 1
        }
        if let afterIndex, let beforeIndex, afterIndex + 1 == beforeIndex {
            return beforeIndex
        }
        if let beforeIndex {
            return beforeIndex
        }
        if let afterIndex {
            return afterIndex + 1
        }

        return min(max(0, position.index), accountIDs.count)
    }

    static func orderedItems(
        accountIDs: [UUID],
        includeAntigravity: Bool,
        defaults: UserDefaults = .standard
    ) -> [AccountDisplayItem] {
        var items = accountIDs.map(AccountDisplayItem.account)
        guard includeAntigravity else { return items }
        let insertionIndex = resolvedAntigravityIndex(in: accountIDs, defaults: defaults)
        items.insert(.antigravity, at: min(max(0, insertionIndex), items.count))
        return items
    }

    static func orderedVisibleItems(
        allAccountIDs: [UUID],
        visibleAccountIDs: Set<UUID>,
        includeAntigravity: Bool,
        defaults: UserDefaults = .standard
    ) -> [AccountDisplayItem] {
        orderedItems(
            accountIDs: allAccountIDs,
            includeAntigravity: true,
            defaults: defaults
        ).filter { item in
            switch item {
            case .account(let id):
                return visibleAccountIDs.contains(id)
            case .antigravity:
                return includeAntigravity
            }
        }
    }

    @discardableResult
    static func move(
        items: [AccountDisplayItem],
        fromOffsets source: IndexSet,
        toOffset destination: Int,
        defaults: UserDefaults = .standard
    ) -> [UUID] {
        var updated = items
        let validOffsets = source.filter { updated.indices.contains($0) }
        let moved = validOffsets.map { updated[$0] }
        let adjustedDestination = destination - validOffsets.filter { $0 < destination }.count
        for index in validOffsets.sorted(by: >) {
            updated.remove(at: index)
        }
        updated.insert(contentsOf: moved, at: min(max(0, adjustedDestination), updated.count))

        let orderedAccountIDs = updated.compactMap(\.accountID)
        if let agIndex = updated.firstIndex(of: .antigravity) {
            let afterAccountID = updated[..<agIndex].last(where: { $0.accountID != nil })?.accountID
            let beforeAccountID = updated[(agIndex + 1)...].first(where: { $0.accountID != nil })?.accountID
            saveAntigravityPosition(
                AntigravityDisplayPosition(
                    index: agIndex,
                    afterAccountID: afterAccountID,
                    beforeAccountID: beforeAccountID
                ),
                defaults: defaults
            )
        }
        return orderedAccountIDs
    }
}
