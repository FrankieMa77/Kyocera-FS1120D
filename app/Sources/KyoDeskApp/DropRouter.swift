import Foundation

@MainActor
final class DropRouter {
    private var handler: (([URL]) -> Void)?
    private var pending: [URL] = []

    func route(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        if let handler {
            handler(urls)
        } else {
            pending.append(contentsOf: urls)
        }
    }

    func attach(_ handler: @escaping ([URL]) -> Void) {
        self.handler = handler
        guard !pending.isEmpty else { return }
        let waiting = pending
        pending = []
        handler(waiting)
    }

    var pendingCount: Int { pending.count }
}
