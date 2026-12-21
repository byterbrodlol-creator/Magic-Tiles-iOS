import Foundation

struct CustomMapStore {
    private(set) var maps: [String: EditableMap]
    private let write: ([String: EditableMap]) -> Void

    init(
        maps: [String: EditableMap] = LocalProgressStore.read("MT.customMaps", fallback: [:]),
        write: @escaping ([String: EditableMap]) -> Void = { LocalProgressStore.write($0, key: "MT.customMaps") }
    ) {
        self.maps = maps
        self.write = write
    }

    private static func key(_ fingerprint: String, _ mode: String, _ engine: ChartEngine) -> String {
        fingerprint + "|" + mode + (engine == .phonon ? "|Phonon" : "")
    }

    func map(fingerprint: String, mode: Difficulty, engine: ChartEngine) -> EditableMap? {
        maps[Self.key(fingerprint, mode.rawValue, engine)]
    }

    mutating func save(_ map: EditableMap, for engine: ChartEngine) {
        maps[Self.key(map.fingerprint, map.mode, engine)] = map
        write(maps)
    }

    mutating func importCharts(_ charts: [EditableMap], fingerprint: String) {
        for var map in charts {
            var origin = map.provenance ?? .unknown
            origin.imported = true
            map.provenance = origin
            maps[Self.key(fingerprint, map.mode, .adaptive)] = map
            maps[Self.key(fingerprint, map.mode, .phonon)] = map
        }
        write(maps)
    }

    mutating func remove(fingerprint: String, mode: Difficulty, engine: ChartEngine) {
        maps.removeValue(forKey: Self.key(fingerprint, mode.rawValue, engine))
        write(maps)
    }

    mutating func removeAll(fingerprint: String) {
        removeAll(fingerprints: [fingerprint])
    }

    mutating func removeAll(fingerprints: Set<String>) {
        let remaining = maps.filter { !fingerprints.contains($0.value.fingerprint) }
        guard maps.count != remaining.count else { return }
        maps = remaining
        write(maps)
    }
}
