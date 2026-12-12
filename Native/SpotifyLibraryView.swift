#if SPOTIFY_EDITION && !SPOTIFY_NATIVE_TEST
import SwiftUI

@MainActor struct SpotifyLibraryView: View {
    @StateObject private var access = SpotifyLibraryAccess()
    @Environment(\.dismiss) private var dismiss
    @State private var webURL: URL?
    var accent: Color = Color(red: 0.114, green: 0.725, blue: 0.329)
    let beforeOpeningSpotify: () -> Void
    private let green = Color(red: 0.114, green: 0.725, blue: 0.329)
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Spotify").font(.system(size: 30, weight: .heavy)).italic()
                Spacer()
                Button { dismiss() } label: { Image(systemName: "xmark").frame(width: 44, height: 44) }.accessibilityLabel(L10n.text("Close"))
            }
            if SpotifyLibraryAccess.clientID == nil {
                Text(L10n.text("Spotify experimental web note")).font(.subheadline).foregroundStyle(.secondary)
                Button {
                    beforeOpeningSpotify()
                    webURL = URL(string: "https://open.spotify.com/")
                } label: {
                    Label(L10n.text("Spotify web player"), systemImage: "play.rectangle")
                        .font(.subheadline.bold()).frame(maxWidth: .infinity, minHeight: 48)
                        .background(green).foregroundStyle(.black)
                }.buttonStyle(.plain)
            } else if access.connected {
                HStack {
                    Button(L10n.text("Favorites")) { access.load(playlists: false) }
                        .foregroundStyle(access.playlists ? Color.secondary : green)
                    Spacer()
                    Button(L10n.text("Playlists")) { access.load(playlists: true) }
                        .foregroundStyle(access.playlists ? green : Color.secondary)
                    Spacer()
                    Button(L10n.text("Spotify disconnect")) { access.disconnect() }
                }.font(.caption.bold()).disabled(access.busy)
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(access.entries) { item in
                            Button {
                                beforeOpeningSpotify()
                                webURL = item.url
                            } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(item.title).font(.subheadline.bold()).lineLimit(1)
                                        Text(item.subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                    }
                                    Spacer()
                                    Image(systemName: "arrow.up.right").foregroundStyle(green)
                                }.frame(minHeight: 60).contentShape(Rectangle())
                            }.buttonStyle(.plain)
                            Divider()
                        }
                        if access.hasMore {
                            Button(L10n.text("Spotify more")) { access.loadMore() }.padding(12).disabled(access.busy)
                        }
                    }
                }
            } else {
                Text(L10n.text("Spotify read only")).font(.subheadline).foregroundStyle(.secondary)
                Button { access.connect() } label: {
                    Text(L10n.text("Spotify connect")).font(.subheadline.bold())
                        .frame(maxWidth: .infinity, minHeight: 48).background(green).foregroundStyle(.black)
                }.buttonStyle(.plain).disabled(access.busy)
            }
            if access.busy { ProgressView().frame(maxWidth: .infinity) }
            if access.failed { Text(L10n.text("Spotify connection failed")).font(.caption).foregroundStyle(.secondary) }
            Spacer(minLength: 0)
        }.padding(16).background(SpectrumStyle.base.ignoresSafeArea()).foregroundStyle(.white)
            .preferredColorScheme(.dark)
            .fullScreenCover(isPresented: Binding(get: { webURL != nil }, set: { if !$0 { webURL = nil } })) {
                if let url = webURL { SpotifyWebPlayerView(url: url) }
            }
            .onDisappear { if webURL == nil { access.disconnect() } }
    }
}

#endif
