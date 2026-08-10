import Foundation
@testable import GlidexCore

final class TestErrorDeliveryScheduler: @unchecked Sendable {
    private let lock = NSLock()
    private var deliveries: [TouchSessionErrorRouter.Delivery] = []

    var schedule: @Sendable (@escaping TouchSessionErrorRouter.Delivery) -> Void {
        { [weak self] delivery in
            self?.append(delivery)
        }
    }

    @MainActor
    func runAll() {
        while true {
            lock.lock()
            guard !deliveries.isEmpty else {
                lock.unlock()
                return
            }
            let pending = deliveries
            deliveries.removeAll()
            lock.unlock()
            for delivery in pending {
                delivery()
            }
        }
    }

    private func append(_ delivery: @escaping TouchSessionErrorRouter.Delivery) {
        lock.lock()
        deliveries.append(delivery)
        lock.unlock()
    }
}
