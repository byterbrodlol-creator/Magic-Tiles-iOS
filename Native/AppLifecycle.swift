import SwiftUI
import AVFoundation

struct AppLifecycle: ViewModifier {
    let game: Game
    let soloGame: Game
    let onlineGame: Game
    let multiplayer: MultiplayerClient
    let accounts: AccountStore
    let social: SocialStore
    @Environment(\.scenePhase) private var phase

    private var socialTaskID: String {
        [accounts.owner ?? "", String(phase == .active), String(game.playing)].joined(separator: "|")
    }

    private func observingAudio(_ content: Content) -> some View {
        content
            .onChange(of: phase) { value in if value != .active {game.pauseForInterruption()}else{accounts.retry()} }
            .onReceive(NotificationCenter.default.publisher(for:AVAudioSession.interruptionNotification).receive(on:RunLoop.main)){notification in
                if (notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt)==AVAudioSession.InterruptionType.began.rawValue,game.playing,!game.failed {game.pauseForInterruption()}
            }
            .onReceive(NotificationCenter.default.publisher(for:AVAudioSession.routeChangeNotification).receive(on:RunLoop.main)){notification in
                if (notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt)==AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue,game.playing,!game.failed {game.pauseForInterruption()}
            }
    }

    func body(content: Content) -> some View {
        observingAudio(content)
            .task(id:phase) {
                guard phase == .active else { return }
                CloudAccountManager.shared.attach(soloGame)
                while !Task.isCancelled {
                    do { try await Task.sleep(nanoseconds:60_000_000_000) } catch { break }
                    CloudAccountManager.shared.checkAutomatic()
                }
            }
            .onAppear { multiplayer.game=soloGame;multiplayer.matchGame=onlineGame;multiplayer.accounts=accounts;accounts.start(game:soloGame);soloGame.refreshMetadata();soloGame.syncProgress() }
            .task {
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds:45_000_000_000)
                    if !Task.isCancelled && phase == .active && !game.playing { await accounts.sync() }
                }
            }
            .task(id: socialTaskID){
                social.bind(accounts.owner)
                guard accounts.signedIn,phase == .active else{return}
                while !Task.isCancelled{
                    if game.playing{await social.pulse(accounts)}
                    else{await social.refresh(accounts)}
                    if Task.isCancelled{return}
                    try? await Task.sleep(nanoseconds:game.playing ? 45_000_000_000:15_000_000_000)
                }
            }
            .onReceive(NotificationCenter.default.publisher(for:NSUbiquitousKeyValueStore.didChangeExternallyNotification)){_ in if !game.playing{game.syncProgress()}}
            .onOpenURL { url in if url.pathExtension.lowercased()=="vion" && !soloGame.loading && !onlineGame.playing {soloGame.loadMany([url])} }
    }
}
