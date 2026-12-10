import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Owns the ordering of writes and invalidates queued messages when a socket is replaced.
@MainActor final class MultiplayerSocket {
    private(set) var task: URLSessionWebSocketTask?
    private(set) var pendingWrite: Task<Void, Never>?
    private var sequence = 0
    private var generation = 0

    func beginSession() {
        close()
        sequence = 0
    }

    func attach(_ socket: URLSessionWebSocketTask) {
        close()
        task = socket
        socket.resume()
    }

    func close() {
        generation += 1
        pendingWrite?.cancel()
        pendingWrite = nil
        task?.cancel(with: .goingAway, reason: nil)
        task = nil
    }

    func send(_ type: String, fields: [String: Any]) {
        guard let socket = task else { return }
        sequence += 1
        var object = fields
        object["type"] = type
        object["v"] = 1
        object["seq"] = sequence
        guard let data = try? JSONSerialization.data(withJSONObject: object),
              let value = String(data: data, encoding: .utf8) else { return }
        let previous = pendingWrite
        let sentGeneration = generation
        pendingWrite = Task { [weak self] in
            await previous?.value
            guard self?.generation == sentGeneration, !Task.isCancelled else { return }
            if type == "relayChunk" {
                do { try await Task.sleep(nanoseconds: 50_000_000) }
                catch { return }
            }
            guard self?.generation == sentGeneration, !Task.isCancelled else { return }
            do { try await socket.send(.string(value)) }
            catch { socket.cancel(with: .goingAway, reason: nil) }
        }
    }

    deinit {
        pendingWrite?.cancel()
        task?.cancel(with: .goingAway, reason: nil)
    }
}
