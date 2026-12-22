package dev.magictiles.android.game

import org.junit.Test

class GamePlaybackGainTest {
    @Test fun startup() = GamePlaybackGainScenarios.startupLevelsAndNoInitialDuplicate()
    @Test fun updates() = GamePlaybackGainScenarios.updatesOnOwnerAndCaptureReadSubscribeGap()
    @Test fun ownerThread() = GamePlaybackGainScenarios.queuedUpdatesUseLatestValueOnPlayerThread()
    @Test fun lifecycle() = GamePlaybackGainScenarios.unsubscribeBeforeReleaseIgnoresQueuedAndLateCallbacks()
    @Test fun normalization() = GamePlaybackGainScenarios.invalidGainFallsBackWithoutWritingBack()
}
