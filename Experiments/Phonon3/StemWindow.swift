import Foundation

// A streaming overlap-add scheduler. Each input and output channel is planar.
// Output order: vocals L/R, drums L/R, bass L/R, other L/R.
struct StemWindow {
    enum Failure: Error { case invalidGeometry, invalidInput, invalidPrediction }
    let size: Int
    let overlap: Int
    init(size: Int, overlap: Int) throws {
        guard size > 1, overlap > 0, overlap <= size / 2 else { throw Failure.invalidGeometry }
        self.size = size; self.overlap = overlap
    }

    func run(read: (Int) throws -> [[Float]], predict: ([[Float]]) throws -> [[Float]],
             emit: ([[Float]]) throws -> Void, check: () throws -> Void = {}) throws {
        let hop = size - overlap
        var input = [[], []] as [[Float]]
        var tail: [[Float]]? = nil
        var eof = false
        while true {
            try check()
            while input[0].count < size && !eof {
                let requested = size - input[0].count
                let block = try read(requested)
                guard block.count == 2, block[0].count == block[1].count,
                      block[0].count <= requested,
                      block.allSatisfy({ $0.allSatisfy(\.isFinite) }) else { throw Failure.invalidInput }
                if block[0].isEmpty { eof = true; break }
                for c in 0..<2 { input[c].append(contentsOf: block[c]) }
            }
            let valid = input[0].count
            if valid == 0 { break }
            // If EOF falls in the already predicted overlap, emit it exactly once.
            if eof, let tail, valid <= overlap {
                try emit(tail.map { Array($0.prefix(valid)) }); break
            }
            var padded = input
            for c in 0..<2 { padded[c].append(contentsOf: repeatElement(0, count: size-valid)) }
            var output = try predict(padded)
            guard output.count == 8, output.allSatisfy({ $0.count == size && $0.allSatisfy(\.isFinite) }) else {
                throw Failure.invalidPrediction
            }
            try check()
            if let tail {
                for c in 0..<8 { for i in 0..<min(overlap,valid) {
                    let t = Float(i+1) / Float(overlap+1)
                    output[c][i] = tail[c][i] * (1-t) + output[c][i] * t
                } }
            }
            let count = eof ? valid : hop
            try emit(output.map { Array($0.prefix(count)) })
            if eof { break }
            tail = output.map { Array($0.suffix(overlap)) }
            for c in 0..<2 { input[c].removeFirst(hop) }
        }
    }
}
