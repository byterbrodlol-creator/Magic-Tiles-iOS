import Foundation

@main struct OfflineQueueTests {
    static func main() {
        let a = UUID(), b = UUID(), c = UUID(), d = UUID()
        var queue = OfflineQueue()
        queue.reconcile([a,b,c,d])
        queue.select(a, from: [a,b,c,d])
        precondition(queue.upcoming == [b,c,d])
        precondition(queue.progressIndex == 0 && queue.progressCount == 4)
        queue.moveUpcoming(d, before: b)
        precondition(queue.upcoming == [d,b,c])
        precondition(queue.progressDestination(1) == 1)
        precondition(queue.advance(automatic: false) == d)
        precondition(queue.progressIndex == 1 && queue.progressCount == 4)
        precondition(queue.progressDestination(-1) == 0)
        precondition(queue.previous() == a)
        precondition(queue.upcoming == [d,b,c])
        precondition(queue.progressIndex == 0 && queue.progressCount == 4)
        queue.repeatMode = .one
        precondition(queue.transitionTarget == nil)
        precondition(queue.advance(automatic: true) == a)
        precondition(queue.progressIndex == 0)
        queue.repeatMode = .off
        precondition(queue.transitionTarget == d)
        queue.setShuffle(true)
        let first = queue.nextPreview
        precondition(queue.advance(automatic: false) == first)
        precondition(queue.progressIndex == 1)
        queue.setShuffle(false)
        precondition(queue.upcoming == [d,b,c].filter { Optional($0) != first })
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
        precondition(shuffled.upcoming != oldUpcoming && !shuffled.shuffle)
        precondition(shuffled.current == a && shuffled.history.isEmpty)
        shuffled.remove(b)
        shuffled.remove(c)
        let remaining = shuffled.upcoming
        shuffled.shuffleUpcoming()
        precondition(shuffled.upcoming == remaining)

        var preview = OfflineQueue()
        preview.reconcile([a,b,c,d])
        preview.select(b, from: [a,b,c,d])
        precondition(preview.upcoming == [c,d,a])
        preview.setShuffle(true)
        precondition(preview.upcoming != [c,d,a])
        preview.setShuffle(false)
        precondition(preview.upcoming == [c,d,a])
        preview.setShuffle(true)
        preview.playNext(a)
        preview.playNext(b)
        preview.playNext(UUID())
        precondition(preview.nextPreview == a && preview.current == b)
        preview.setShuffle(false)
        precondition(preview.upcoming == [a,c,d])
        precondition(preview.advance(automatic: false) == a)
        precondition(preview.progressIndex == 1 && preview.progressCount == 4)
        preview.setShuffle(true)
        preview.remove(c)
        preview.setShuffle(false)
        precondition(preview.upcoming == [d])
        precondition(preview.advance(automatic: false) == d)
        precondition(preview.progressIndex == 2 && preview.progressCount == 3)
        precondition(preview.advance(automatic: true) == nil)
        precondition(preview.transitionTarget == nil)
        precondition(preview.progressDestination(1) == 0)
        let nextCycle = preview.nextPreview
        precondition(nextCycle == a && preview.advance(automatic: false) == nextCycle)
        precondition(preview.progressIndex == 0 && preview.progressCount == 4)
        precondition(preview.upcoming == [b,c,d])
        // Re-selecting while shuffled resets the saved source sequence.
        preview.setShuffle(true)
        preview.select(c, from: [d,c,b])
        preview.setShuffle(false)
        precondition(preview.upcoming == [b,d] && preview.progressCount == 3)
        for gap in 2...3 {
            let songs = (0..<18).map { _ in UUID() }
            let extras = (0..<10).map { _ in UUID() }
            var smart = OfflineQueue()
            smart.reconcile(songs + extras)
            smart.select(songs[0], from: songs)
            precondition(smart.shuffleMode == .off)
            smart.cycleShuffle()
            let shuffled = smart.upcoming
            precondition(smart.shuffleMode == .regular && smart.shuffle && !smart.smartShuffle)
            smart.arrangeWave(extras, gap: { gap })
            precondition(smart.upcoming == shuffled && smart.waveSlots.isEmpty)
            smart.cycleShuffle()
            precondition(smart.shuffleMode == .smart && smart.upcoming == shuffled)
            smart.arrangeWave([songs[0]] + extras + extras + songs, gap: { gap })
            precondition(Set(smart.upcoming).count == smart.upcoming.count)
            precondition(Set(songs.dropFirst()).isSubset(of: Set(smart.upcoming)))
            precondition(!smart.isWavePick(songs[0]) && smart.waveSlots.count == songs.count / gap)
            var run = 1
            for id in smart.upcoming {
                if smart.isWavePick(id) { precondition(run == gap); run = 0 }
                else { run += 1 }
            }
            let data = try! JSONEncoder().encode(smart)
            var copy = try! JSONDecoder().decode(OfflineQueue.self, from: data)
            precondition(copy.smartShuffle && copy.waveSlots == smart.waveSlots)
            copy.cycleShuffle()
            precondition(copy.shuffleMode == .off && !copy.shuffle && copy.waveSlots.isEmpty)
            precondition(copy.upcoming == Array(songs.dropFirst()))
            let temp = UUID()
            smart.arrangeWave([temp] + songs, gap: { gap })
            precondition(smart.waveSlots.first == temp && smart.upcoming.count == songs.count)
            for _ in 0..<gap { _ = smart.advance(automatic: true) }
            precondition(smart.current == temp)
            let saved = smart.bookmark(excluding: [temp])
            precondition(saved.safeForRestore && saved.current != temp && !saved.upcoming.contains(temp))
            let played = Set(smart.history + [temp])
            smart.arrangeWave(songs + [temp] + extras, gap: { gap })
            precondition(played.isDisjoint(with: smart.upcoming))
            smart.shuffleUpcoming()
            var previousWasWave = true
            for id in smart.upcoming {
                let wave = smart.isWavePick(id)
                precondition(!(previousWasWave && wave))
                previousWasWave = wave
            }
            smart.cycleShuffle()
            precondition(smart.shuffleMode == .off && smart.current == temp && smart.isWavePick(temp))
            precondition(!smart.bookmark(excluding: [temp]).isWavePick(temp))
            precondition(smart.upcoming == songs.filter { !played.contains($0) })
            smart.cycleShuffle()
            precondition(smart.shuffle && !smart.smartShuffle && smart.waveSlots.isEmpty)
            precondition(Set(smart.upcoming).isSubset(of: Set(songs)))
            smart.cycleShuffle()
            smart.arrangeWave([temp] + extras, gap: { gap })
            precondition(smart.upcoming.firstIndex(where: smart.isWavePick) == gap)
            precondition(played.isDisjoint(with: smart.upcoming))
        }
        print("Offline queue and Smart Shuffle tests passed")
    }
}
