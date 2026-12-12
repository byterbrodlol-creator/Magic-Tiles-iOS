import Foundation
import SpectrumNativeProbe

/// Experimental FFI adapter, not yet linked into the production player.
/// Owns exactly one handle. All calls are serialized on MainActor;
/// the Rust worker performs network/audio work on its own threads.
@MainActor final class NativeProbe {
    enum Phase: UInt32 {
        case idle = 0, connecting, loading, playing, paused, ended, failed, stopped
    }
    struct Snapshot {
        let phase: Phase
        let position: TimeInterval
    }
    private var handle: OpaquePointer?
    func start(clientID: String, accessToken: String, trackURI: String) -> Bool {
        stop()
        handle = clientID.withCString { client in
            accessToken.withCString { token in
                trackURI.withCString { uri in spectrum_probe_start(client, token, uri) }
            }
        }
        return handle != nil
    }
    var snapshot: Snapshot {
        guard let handle = handle else { return Snapshot(phase: .idle, position: 0) }
        let value = spectrum_probe_snapshot(handle)
        return Snapshot(phase: Phase(rawValue: UInt32(value >> 32)) ?? .failed,
                        position: Double(UInt32(truncatingIfNeeded: value)) / 1000)
    }
    @discardableResult func pause() -> Bool { command(1) }
    @discardableResult func resume() -> Bool { command(2) }
    @discardableResult func seek(_ seconds: TimeInterval) -> Bool {
        guard seconds.isFinite, seconds >= 0, seconds <= Double(UInt32.max) / 1000 else { return false }
        return command(3, UInt32(seconds * 1000))
    }
    private func command(_ action: UInt32, _ value: UInt32 = 0) -> Bool {
        guard let handle = handle else { return false }
        return spectrum_probe_command(handle, action, value)
    }
    func stop() {
        if let handle = handle { spectrum_probe_destroy(handle) }
        handle = nil
    }
    deinit { if let handle = handle { spectrum_probe_destroy(handle) } }
}
