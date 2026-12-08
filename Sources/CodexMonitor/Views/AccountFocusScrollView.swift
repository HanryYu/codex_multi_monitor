import AppKit
import SwiftUI

final class MenuBarAccountNavigation: ObservableObject {
    static let antigravityAnchor = "antigravity-quota"

    struct Request: Equatable {
        let id = UUID()
        let accountID: UUID?
        var antigravity = false
        let createdAt = Date()

        var target: AnyHashable? {
            if antigravity { return MenuBarAccountNavigation.antigravityAnchor }
            return accountID
        }
    }

    @Published private(set) var request = Request(accountID: nil)
    private var alignedOnShowRequestID: UUID?

    func focus(accountID: UUID?) {
        request = Request(accountID: accountID)
    }

    func focusAntigravity() {
        request = Request(accountID: nil, antigravity: true)
    }

    func consumePopoverShowAlignment(for current: Request) -> AnyHashable? {
        guard alignedOnShowRequestID != current.id,
              let target = current.target,
              Date().timeIntervalSince(current.createdAt) < 0.5 else {
            return nil
        }
        alignedOnShowRequestID = current.id
        return target
    }
}

struct AccountFocusScrollView<Content: View>: View {
    @ObservedObject var navigation: MenuBarAccountNavigation
    @ViewBuilder let content: () -> Content

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                content()
            }
            .task(id: navigation.request) {
                guard let target = navigation.request.target else { return }
                await Task.yield()
                guard !Task.isCancelled else { return }
                scrollWithoutAnimation(proxy: proxy, target: target)
            }
            .onReceive(NotificationCenter.default.publisher(for: NSPopover.didShowNotification)) { _ in
                let request = navigation.request
                guard let target = navigation.consumePopoverShowAlignment(for: request) else { return }
                DispatchQueue.main.async {
                    guard navigation.request.id == request.id else { return }
                    scrollWithoutAnimation(proxy: proxy, target: target)
                }
            }
        }
    }

    private func scrollWithoutAnimation(proxy: ScrollViewProxy, target: AnyHashable) {
        var transaction = Transaction(animation: nil)
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            proxy.scrollTo(target, anchor: .top)
        }
    }
}
