import Foundation

/// State transitions for one transfer. The caller keeps a token to discard callbacks
/// belonging to a previous attempt.
struct OnlineTransferState: Equatable {
    enum Phase: Equatable { case transferring, importing, failed, cancelled, completed }

    private(set) var phase: Phase = .transferring
    private(set) var progress: Double?

    mutating func report(_ value: Double) {
        guard phase == .transferring, value.isFinite else { return }
        let fraction = min(1, max(0, value))
        if fraction > (progress ?? -1) { progress = fraction }
    }

    mutating func beginImport() {
        guard phase == .transferring else { return }
        phase = .importing
    }

    mutating func succeed() {
        guard phase == .importing else { return }
        phase = .completed
    }

    mutating func fail() {
        guard phase == .transferring || phase == .importing else { return }
        phase = .failed
    }

    mutating func cancel() {
        guard phase == .transferring else { return }
        phase = .cancelled
        progress = nil
    }
}
