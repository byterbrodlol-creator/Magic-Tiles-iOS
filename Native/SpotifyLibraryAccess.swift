#if SPOTIFY_EDITION
import Foundation
import AuthenticationServices
import CryptoKit
import UIKit
import Combine

/// Read-only, opt-in adapter. No audio, account passwords, persistent tokens,
/// chart generation, or modification of the Spotify library.
@MainActor final class SpotifyLibraryAccess: NSObject, ObservableObject, ASWebAuthenticationPresentationContextProviding {
    struct Entry: Identifiable {
        let id: String
        let title: String
        let subtitle: String
        let url: URL
    }
    private struct ExternalURLs: Decodable { let spotify: URL? }
    private struct Artist: Decodable { let name: String }
    private struct Track: Decodable {
        let id: String?
        let name: String
        let artists: [Artist]
        let external_urls: ExternalURLs
    }
    private struct Saved: Decodable { let track: Track? }
    private struct Playlist: Decodable {
        let id: String
        let name: String
        let external_urls: ExternalURLs
    }
    private struct Page<T: Decodable>: Decodable {
        let items: [T?]
        let next: URL?
    }
    private struct Token: Decodable { let access_token: String }
    private enum Failure: Error { case invalidResponse, unavailable, authorization }
    static let redirect = "com.byterbrod.magictiles.spotify://callback"
    static var clientID: String? {
        guard Bundle.main.object(forInfoDictionaryKey: "SpotifyLibraryApproved") as? Bool == true,
              let id = Bundle.main.object(forInfoDictionaryKey: "SpotifyClientID") as? String,
              !id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return id
    }
    @Published private(set) var entries: [Entry] = []
    @Published private(set) var connected = false
    @Published private(set) var busy = false
    @Published private(set) var failed = false
    @Published private(set) var playlists = false
    private var token: String?
    private var next: URL?
    private var session: ASWebAuthenticationSession?
    private var work: Task<Void, Never>?
    private var generation = UUID()

    func connect() {
        guard !busy, let clientID = Self.clientID else { return }
        disconnect()
        busy = true
        let verifier = UUID().uuidString.replacingOccurrences(of: "-", with: "") + UUID().uuidString.replacingOccurrences(of: "-", with: "")
        let state = UUID().uuidString
        let challenge = Data(SHA256.hash(data: Data(verifier.utf8))).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
        var parts = URLComponents(string: "https://accounts.spotify.com/authorize")!
        parts.queryItems = [URLQueryItem(name: "client_id", value: clientID),
                            URLQueryItem(name: "response_type", value: "code"),
                            URLQueryItem(name: "redirect_uri", value: Self.redirect),
                            URLQueryItem(name: "scope", value: "user-library-read playlist-read-private playlist-read-collaborative"),
                            URLQueryItem(name: "state", value: state),
                            URLQueryItem(name: "code_challenge_method", value: "S256"),
                            URLQueryItem(name: "code_challenge", value: challenge)]
        guard let url = parts.url else { busy = false; failed = true; return }
        let current = generation
        let auth = ASWebAuthenticationSession(url: url, callbackURLScheme: "com.byterbrod.magictiles.spotify") { [weak self] url, error in
            Task { @MainActor in
                guard let self = self, self.generation == current else { return }
                self.session = nil
                guard error == nil, let url = url, url.scheme == "com.byterbrod.magictiles.spotify", url.host == "callback",
                      let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
                      query.first(where: { $0.name == "state" })?.value == state,
                      let code = query.first(where: { $0.name == "code" })?.value else {
                    self.busy = false; self.failed = error == nil; return
                }
                self.work = Task { [weak self] in
                    guard let self = self else { return }
                    do {
                        var request = URLRequest(url: URL(string: "https://accounts.spotify.com/api/token")!)
                        request.httpMethod = "POST"
                        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
                        let fields = ["grant_type": "authorization_code", "code": code, "redirect_uri": Self.redirect, "client_id": clientID, "code_verifier": verifier]
                        request.httpBody = Data(fields.map { Self.encode($0.key) + "=" + Self.encode($0.value) }.joined(separator: "&").utf8)
                        let (data, response) = try await URLSession.shared.data(for: request)
                        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw Failure.authorization }
                        let token = try JSONDecoder().decode(Token.self, from: data).access_token
                        guard !Task.isCancelled, self.generation == current else { return }
                        self.token = token; self.connected = true; self.busy = false
                        self.load(playlists: false)
                    } catch {
                        guard !Task.isCancelled, self.generation == current else { return }
                        self.busy = false; self.failed = true
                    }
                }
            }
        }
        auth.presentationContextProvider = self
        session = auth
        if !auth.start() { session = nil; busy = false; failed = true }
    }

    private static func encode(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")) ?? ""
    }

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows).first(where: \.isKeyWindow) ?? ASPresentationAnchor()
    }

    func disconnect() {
        generation = UUID()
        session?.cancel(); session = nil
        work?.cancel(); work = nil
        token = nil; entries = []; next = nil; connected = false; busy = false; failed = false
    }

    func load(playlists: Bool) {
        guard connected, !busy else { return }
        self.playlists = playlists
        entries = []; next = URL(string: playlists ? "https://api.spotify.com/v1/me/playlists?limit=20" : "https://api.spotify.com/v1/me/tracks?limit=20")
        loadMore()
    }

    var hasMore: Bool { next != nil }
    func loadMore() {
        guard !busy, let token = token, let url = next,
              url.scheme == "https", url.host == "api.spotify.com", url.path == (playlists ? "/v1/me/playlists" : "/v1/me/tracks") else { return }
        busy = true; failed = false
        let current = generation
        let playlistMode = playlists
        work = Task { [weak self] in
            guard let self = self else { return }
            do {
                var request = URLRequest(url: url)
                request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
                let (data, response) = try await URLSession.shared.data(for: request)
                guard !Task.isCancelled, self.generation == current else { return }
                if (response as? HTTPURLResponse)?.statusCode == 401 {
                    self.disconnect(); self.failed = true; return
                }
                guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw Failure.invalidResponse }
                let result: ([Entry], URL?)
                if playlistMode {
                    let page = try JSONDecoder().decode(Page<Playlist>.self, from: data)
                    result = (page.items.compactMap { item in
                        guard let item = item, let url = item.external_urls.spotify, Self.allowed(url) else { return nil }
                        return Entry(id: item.id, title: item.name, subtitle: "Spotify", url: url)
                    }, page.next)
                } else {
                    let page = try JSONDecoder().decode(Page<Saved>.self, from: data)
                    result = (page.items.compactMap { item in
                        guard let item = item?.track, let id = item.id, let url = item.external_urls.spotify, Self.allowed(url) else { return nil }
                        return Entry(id: id, title: item.name, subtitle: item.artists.map(\.name).joined(separator: ", "), url: url)
                    }, page.next)
                }
                var seen = Set(self.entries.map(\.id))
                self.entries.append(contentsOf: result.0.filter { seen.insert($0.id).inserted })
                self.next = result.1
                self.busy = false
            } catch {
                guard !Task.isCancelled, self.generation == current else { return }
                self.busy = false; self.failed = true
            }
        }
    }
    private static func allowed(_ url: URL) -> Bool { url.scheme == "https" && url.host == "open.spotify.com" }
}

#endif
