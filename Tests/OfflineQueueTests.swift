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
        var shuffled = OfflineQueue()
        shuffled.reconcile([a,b,c,d])
        shuffled.select(a, from: [a,b,c,d])
        let oldUpcoming = shuffled.upcoming
        shuffled.shuffleUpcoming()
        precondition(Set(shuffled.upcoming) == Set(oldUpcoming))
        precondition(shuffled.upcoming != oldUpcoming)
        precondition(shuffled.current == a && shuffled.history.isEmpty)
        shuffled.remove(b)
        shuffled.remove(c)
        let remaining = shuffled.upcoming
        shuffled.shuffleUpcoming()
        precondition(shuffled.upcoming == remaining)
        var preview = OfflineQueue()
        preview.reconcile([a,b,c,d])
        preview.select(a, from: [a,b,c,d])
        preview.shuffle = true
        preview.shuffleUpcoming()
        let advertised = preview.nextPreview
        precondition(preview.advance(automatic: false, randomIndex: { _ in 0 }) == advertised)
        preview.select(a, from: [a,b,c,d])
        preview.playNext(c)
        precondition(preview.nextPreview == c)
        precondition(preview.upcoming == [c,b,d])
        preview.playNext(a)
        preview.playNext(UUID())
        precondition(preview.upcoming == [c,b,d] && preview.current == a)
        precondition(preview.advance(automatic: false, randomIndex: { _ in 0 }) == c)
        print("Offline queue tests passed")
    }
}
