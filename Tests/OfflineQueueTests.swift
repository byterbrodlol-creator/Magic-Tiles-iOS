import Foundation

@main struct OfflineQueueTests {
    static func main() {
        let a = UUID(), b = UUID(), c = UUID(), d = UUID()
        var queue = OfflineQueue()
        queue.reconcile([a,b,c,d])
        queue.select(a, from: [a,b,c,d])
        precondition(queue.upcoming == [b,c,d])
        queue.moveUpcoming(d, before: b)
        precondition(queue.upcoming == [d,b,c])
        precondition(queue.advance(automatic: false) == d)
        precondition(queue.previous() == a)
        precondition(queue.upcoming == [d,b,c])
        queue.repeatMode = .one
        precondition(queue.advance(automatic: true) == a)
        queue.repeatMode = .off
        queue.shuffle = true
        precondition(queue.advance(automatic: false, randomIndex: { _ in 2 }) == c)
        queue.reconcile([a,b,c])
        precondition(!queue.upcoming.contains(d))
        precondition(OfflineQueue.replacingVisible([a,b,c,d], with: [d,b]) == [a,d,c,b])
        precondition(OfflineQueue.unique([a,b,a]) == [a,b])
        print("Offline queue tests passed")
    }
}
