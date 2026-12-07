import Foundation
@main struct StemWindowTests {
    static func main() throws {
        let window = try StemWindow(size: 16, overlap: 4)
        for count in 0...128 {
            var pos = 0
            var result = [[Float]](repeating: [], count: 8)
            try window.run(read: { limit in
                let n = min(count-pos,limit,3)
                let left = (pos..<pos+n).map(Float.init)
                pos += n
                return [left,left.map { -$0 }]
            }, predict: { audio in
                (0..<8).map { audio[$0 % 2] }
            }, emit: { block in
                for c in 0..<8 { result[c].append(contentsOf:block[c]) }
            })
            for c in 0..<8 {
                precondition(result[c].count == count)
                for i in 0..<count { precondition(abs(result[c][i]-Float(i)*(c%2==0 ? 1 : -1)) < 0.0001) }
            }
        }
        do {
            try window.run(read:{_ in [[1],[1]]}, predict:{_ in []}, emit:{_ in})
            fatalError("bad prediction accepted")
        } catch StemWindow.Failure.invalidPrediction {}
        print("129 length and overlap cases passed; malformed prediction rejected")
    }
}
