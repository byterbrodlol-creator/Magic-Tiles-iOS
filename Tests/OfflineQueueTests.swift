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
        var reshuffled = OfflineQueue()
        reshuffled.reconcile([a,b,c,d])
        reshuffled.select(a, from: [a,b,c,d])
        reshuffled.reshuffleUpcoming(randomIndex: { $0 - 1 })
        precondition(reshuffled.upcoming == [c,d,b])
        precondition(reshuffled.current == a)
        reshuffled.playNext(b)
        precondition(reshuffled.nextPreview == b)
        reshuffled.shuffle = true
        precondition(reshuffled.advance(automatic: false, randomIndex: { _ in 0 }) == b)
        precondition(reshuffled.upcoming == [c,d])
        print("Offline queue tests passed")
    }
}
