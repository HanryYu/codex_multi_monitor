import Foundation

// swiftc Sources/CodexMonitor/Models/AntigravityQuota.swift Sources/CodexMonitor/Services/AccountDisplayOrder.swift scripts/test_account_display_order.swift -o /tmp/test_account_display_order
@main
enum AccountDisplayOrderTests {
    static func main() {
        testBucketDisplaySort()
        testAntigravityReorderAndPersistence()
        print("Account display order & Antigravity bucket sort tests passed.")
    }

    static func testBucketDisplaySort() {
        let unsorted = [
            bucket("3p-weekly"),
            bucket("other-daily"),
            bucket("3p-5h"),
            bucket("gemini-weekly"),
            bucket("gemini-5h"),
            bucket("gemini-daily")
        ]
        let sortedIDs = unsorted.sorted(by: AntigravityQuotaBucket.displaySort).map(\.id)
        precondition(
            sortedIDs == ["gemini-5h", "gemini-daily", "gemini-weekly", "3p-5h", "3p-weekly", "other-daily"],
            "Unexpected Antigravity bucket display order: \(sortedIDs)"
        )
    }

    static func testAntigravityReorderAndPersistence() {
        let suite = "CodexMonitor.AccountDisplayOrderTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let a = UUID(), b = UUID(), c = UUID(), d = UUID()
        let initial = AccountDisplayOrder.orderedItems(
            accountIDs: [a, b, c],
            includeAntigravity: true,
            defaults: defaults
        )
        precondition(initial == [.antigravity, .account(a), .account(b), .account(c)])

        // Drag Antigravity between A and B.
        let afterMoveMiddle = AccountDisplayOrder.move(
            items: initial,
            fromOffsets: IndexSet(integer: 0),
            toOffset: 2,
            defaults: defaults
        )
        precondition(afterMoveMiddle == [a, b, c])
        let middleItems = AccountDisplayOrder.orderedItems(
            accountIDs: afterMoveMiddle,
            includeAntigravity: true,
            defaults: defaults
        )
        precondition(middleItems == [.account(a), .antigravity, .account(b), .account(c)])

        // Hide A: Antigravity stays before B and C.
        let visibleWithoutA = AccountDisplayOrder.orderedVisibleItems(
            allAccountIDs: [a, b, c],
            visibleAccountIDs: Set([b, c]),
            includeAntigravity: true,
            defaults: defaults
        )
        precondition(visibleWithoutA == [.antigravity, .account(b), .account(c)])

        // Delete A: Antigravity still stays before B.
        let afterDeleteA = AccountDisplayOrder.orderedItems(
            accountIDs: [b, c],
            includeAntigravity: true,
            defaults: defaults
        )
        precondition(afterDeleteA == [.antigravity, .account(b), .account(c)])

        // Drag C above Antigravity -> [A, C, AG, B].
        let accountsAfterDraggingC = AccountDisplayOrder.move(
            items: middleItems,
            fromOffsets: IndexSet(integer: 3),
            toOffset: 1,
            defaults: defaults
        )
        precondition(accountsAfterDraggingC == [a, c, b])
        let reorderedItems = AccountDisplayOrder.orderedItems(
            accountIDs: accountsAfterDraggingC,
            includeAntigravity: true,
            defaults: defaults
        )
        precondition(reorderedItems == [.account(a), .account(c), .antigravity, .account(b)])

        // Drag Antigravity to the very bottom -> [A, C, B, AG].
        let accountsAfterMoveBottom = AccountDisplayOrder.move(
            items: reorderedItems,
            fromOffsets: IndexSet(integer: 2),
            toOffset: 4,
            defaults: defaults
        )
        precondition(accountsAfterMoveBottom == [a, c, b])
        let bottomItems = AccountDisplayOrder.orderedItems(
            accountIDs: accountsAfterMoveBottom,
            includeAntigravity: true,
            defaults: defaults
        )
        precondition(bottomItems == [.account(a), .account(c), .account(b), .antigravity])

        // Adding a new account D appends after B/AG appropriately while keeping AG after B.
        let withNewAccount = AccountDisplayOrder.orderedItems(
            accountIDs: [a, c, b, d],
            includeAntigravity: true,
            defaults: defaults
        )
        precondition(withNewAccount == [.account(a), .account(c), .account(b), .antigravity, .account(d)])

        // Drag Antigravity back to top -> [AG, A, C, B].
        let accountsAfterMoveTop = AccountDisplayOrder.move(
            items: bottomItems,
            fromOffsets: IndexSet(integer: 3),
            toOffset: 0,
            defaults: defaults
        )
        precondition(accountsAfterMoveTop == [a, c, b])
        let topItems = AccountDisplayOrder.orderedItems(
            accountIDs: accountsAfterMoveTop,
            includeAntigravity: true,
            defaults: defaults
        )
        precondition(topItems == [.antigravity, .account(a), .account(c), .account(b)])
    }

    static func bucket(_ id: String) -> AntigravityQuotaBucket {
        AntigravityQuotaBucket(id: id, remainingFraction: 0.5, remainingAmount: nil, resetAt: nil, disabled: false)
    }
}
