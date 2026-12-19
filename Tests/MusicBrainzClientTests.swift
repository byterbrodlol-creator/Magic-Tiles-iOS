import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

@main struct MusicBrainzClientTests {
    private static let mbid = "f81368fc-077a-4492-a6a2-7f4e3b362533"
    private static let json = Data("""
    {"recordings":[{"id":"\(mbid)","title":"A Song","length":185000,"artist-credit":[{"artist":{"id":"\(mbid)","name":"The Artist"}}],"first-release-date":"1999-02-01","releases":[{"title":"Early Bootleg","date":"1997","status":"Bootleg"},{"title":"Album","date":"1999","status":"Official"}],"tags":[{"name":"tag","count":2}],"genres":[{"name":"rock","count":1}]},{"id":"bad","title":"ignore"}]}
    """.utf8)
    private final class FakeClock: @unchecked Sendable {
        private let lock = NSLock()
        private var value: UInt64 = 10
        func ticks() -> UInt64 { lock.withLock { value } }
        func advance(_ nanos: UInt64) { lock.withLock { value += nanos } }
        var timing: MusicBrainzClient.Timing {
            .init(ticks: { self.ticks() }, date: { Date(timeIntervalSince1970: 1_734_500_000 + Double(self.ticks()) / 1e9) },
                  sleep: { nanos in try Task.checkCancellation(); self.advance(nanos); await Task.yield() })
        }
    }

    private actor Server {
        let clock: FakeClock
        var sent: [UInt64] = []
        var next: Int?
        init(_ clock: FakeClock) { self.clock = clock }
        func set(status: Int) { next = status }
        func requests() -> [UInt64] { sent }
        func perform(_ request: URLRequest) throws -> MusicBrainzClient.HTTPResult {
            precondition(request.httpMethod == "GET")
            precondition(request.url?.host == "musicbrainz.org")
            precondition(request.value(forHTTPHeaderField: "User-Agent")?.contains("github.com/byterbrodlol-creator/Magic-Tiles-iOS") == true)
            precondition(request.value(forHTTPHeaderField: "Authorization") == nil)
            sent.append(clock.ticks())
            if let next { self.next = nil; return .init(data: Data(), status: next, retryAfter: "120") }
            let query = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "query" })?.value
            if query?.contains("Tricky") == true {
                precondition(request.url?.absoluteString.contains("%2B") == true)
                precondition(query == #"artistname:"Tricky + \" OR \\ X""#)
            }
            if query?.contains("tag:") == true, request.url?.path.hasSuffix("/recording") == true {
                precondition(query == #"artistname:"The Artist" AND (tag:"calm" OR tag:"high energy")"#)
            }
            if request.url?.path.hasSuffix("/artist") == true {
                precondition(query == #"artist:"The Artist""# || query == #"tag:"indie pop""#)
                return .init(data: Data("""
                {"artists":[{"id":"\(mbid)","name":"The Artist","tags":[]}]}
                """.utf8), status: 200)
            }
            if request.url?.path.hasSuffix("/release-group") == true {
                return .init(data: Data("""
                {"release-groups":[{"id":"\(mbid)","title":"Album","first-release-date":"1999"}]}
                """.utf8), status: 200)
            }
            return .init(data: json, status: 200)
        }
    }

    static func main() async throws {
        let clock = FakeClock(), dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let file = dir.appendingPathComponent("metadata.json")
        defer { try? FileManager.default.removeItem(at: dir) }
        let server = Server(clock)
        let client = MusicBrainzClient(cacheURL: file, timing: clock.timing, transport: { try await server.perform($0) })
        let recordings = try await client.recordings(artist: "The Artist", title: "A Song")
        let first = try needSingle(recordings)
        precondition(first.duration == 185 && first.releaseYear == 1999 && first.album == "Album")
        precondition(first.genre == "rock" && first.tags == ["tag"] && first.artistID == mbid)
        let repeated = try await client.recordings(artist: "The Artist", title: "A Song")
        let initialCount = await server.requests().count
        precondition(repeated == recordings && initialCount == 1)
        async let artists = client.artists(named: "The Artist")
        async let albums = client.albums(named: "Album", artist: "The Artist")
        async let escaped = client.recordings(artist: #"Tricky + " OR \ X"#)
        let (people, releases, escapedRows) = try await (artists, albums, escaped)
        precondition(people.first?.id == mbid && releases.first?.releaseYear == 1999 && escapedRows.count == 1)
        let timings = await server.requests()
        precondition(timings.count == 4 && zip(timings, timings.dropFirst()).allSatisfy { $1 - $0 >= 1_000_000_000 })
        let offlineClient = MusicBrainzClient(cacheURL: file, timing: clock.timing, transport: { _ in
            fatalError("offline cache must not connect")
        })
        let offline = try await offlineClient.recordings(artist: "The Artist", title: "A Song", offline: true)
        let absent = try await offlineClient.recordings(artist: "Never retrieved", offline: true)
        precondition(offline == recordings && absent.isEmpty)
        clock.advance(8 * 86_400 * 1_000_000_000)
        await server.set(status: 503)
        let stale = try await client.recordings(artist: "The Artist", title: "A Song")
        precondition(stale == recordings)
        do {
            _ = try await client.recordings(artist: "No cache")
            preconditionFailure("must respect server backoff")
        } catch MusicBrainzClient.Failure.overloaded {}
        let throttledCount = await server.requests().count
        precondition(throttledCount == 5)
        let cancelled = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await client.recordings(artist: "Cancelled")
        }
        do { _ = try await cancelled.value; preconditionFailure("must cancel") }
        catch is CancellationError {}
        clock.advance(61 * 86_400 * 1_000_000_000)
        let expired = try await offlineClient.recordings(artist: "The Artist", title: "A Song", offline: true)
        precondition(expired.isEmpty)
        let moodClock = FakeClock()
        let moodServer = Server(moodClock)
        let moodClient = MusicBrainzClient(timing: moodClock.timing, transport: { try await moodServer.perform($0) })
        _ = try await moodClient.recordings(artist: "The Artist")
        _ = try await moodClient.recordings(artist: "The Artist", moodTags: ["high energy", "calm", "calm"])
        _ = try await moodClient.recordings(artist: "The Artist", moodTags: ["calm", "high energy"])
        _ = try await moodClient.recordings(artist: "The Artist", offset: 16)
        _ = try await moodClient.recordings(artist: "The Artist", offset: 16)
        _ = try await moodClient.recordings(artist: "The Artist", offset: 32)
        _ = try await moodClient.artists(tagged: "indie pop")
        _ = try await moodClient.artists(tagged: "indie pop")
        let moodTimings = await moodServer.requests()
        precondition(moodTimings.count == 5 && zip(moodTimings, moodTimings.dropFirst()).allSatisfy { $1 - $0 >= 1_000_000_000 })
        print("MusicBrainz metadata, quoted search, concurrent rate cap, persistent offline cache, backoff and cancellation passed")
    }

    static func needSingle<T>(_ rows: [T]) throws -> T {
        guard rows.count == 1, let first = rows.first else { throw MusicBrainzClient.Failure.invalidResponse }
        return first
    }
}
