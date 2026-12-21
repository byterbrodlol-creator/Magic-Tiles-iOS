import XCTest
import Foundation

final class ApplePlayerUITests: XCTestCase {
    @MainActor private lazy var app = XCUIApplication(bundleIdentifier: "com.byterbrod.spectrum.visual")

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
    }

    @MainActor private func control(_ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    @MainActor private func waitForHittable(_ control: XCUIElement, timeout: TimeInterval = 5) {
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == true AND hittable == true"), object: control)
        let result = XCTWaiter.wait(for: [ready], timeout: timeout)
        XCTAssertEqual(result, .completed, app.debugDescription)
    }

    @MainActor func testClassicInteractions() { exercise("Apple Music Classic") }
    @MainActor func testLiquidInteractions() throws {
        if #unavailable(iOS 26) { throw XCTSkip("Liquid Glass requires iOS 26.") }
        exercise("Apple Music Liquid Glass")
    }

    @MainActor func testWeeklyHandleContinuity() { exerciseWeeklyHandle("Spectrum") }
    @MainActor func testWeeklyClassicHandleContinuity() { exerciseWeeklyHandle("Apple Music Classic") }
    @MainActor func testWeeklyLiquidHandleContinuity() throws {
        if #unavailable(iOS 26) { throw XCTSkip("Liquid Glass requires iOS 26.") }
        exerciseWeeklyHandle("Apple Music Liquid Glass")
    }

    @MainActor private func exerciseWeeklyHandle(_ appearance: String) {
        app.launchEnvironment["SPECTRUM_QA_CASE"] = "weekly"
        app.launchEnvironment["WEEKLY_DEVICE"] = "interaction"
        app.launchArguments = ["-MT.offlinePlayer.appearance", appearance,
                               "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        defer { app.terminate() }
        let handle = control("weekly.handle")
        waitForHittable(handle, timeout: 30)
        XCTAssertLessThanOrEqual(handle.frame.width, 149)
        XCTAssertLessThanOrEqual(handle.frame.height, 49)
        let origin = handle.frame.midY
        let close = control("weekly.close")
        @MainActor func pull(_ y: CGFloat) {
            let from = handle.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            from.press(forDuration: 0.15, thenDragTo: from.withOffset(CGVector(dx: 0, dy: y)))
        }
        pull(120)
        waitForHittable(close)
        XCTAssertGreaterThan(handle.frame.midY, origin)
        XCTAssertLessThanOrEqual(handle.frame.width, 149)
        XCTAssertLessThanOrEqual(handle.frame.height, 49)
        XCTAssertFalse(close.frame.intersects(handle.frame))
        pull(-140)
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == false"), object: close)], timeout: 5), .completed)
        let deadline = Date().addingTimeInterval(5)
        while abs(handle.frame.midY - origin) > 3 && Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
        XCTAssertEqual(handle.frame.midY, origin, accuracy: 3)
        waitForHittable(handle)
        handle.tap()
        waitForHittable(close)
        close.tap()
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == false"), object: close)], timeout: 5), .completed)
    }

    @MainActor func testWeeklySettingsThemeLabelsKeepTheirPosition() {
        app.launchEnvironment["SPECTRUM_QA_CASE"] = "settings"
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        defer { app.terminate() }

        let choices = (0..<3).map { control("music.appearance.\($0)") }
        waitForHittable(choices[0], timeout: 30)
        let startingFrames = choices.map { $0.frame }
        for choice in choices where choice.isEnabled {
            waitForHittable(choice)
            choice.tap()
            let selected = XCTNSPredicateExpectation(predicate: NSPredicate(format: "selected == true"), object: choice)
            XCTAssertEqual(XCTWaiter.wait(for: [selected], timeout: 5), .completed, app.debugDescription)
            for (button, original) in zip(choices, startingFrames) {
                XCTAssertEqual(button.frame.midX, original.midX, accuracy: 1)
                XCTAssertEqual(button.frame.midY, original.midY, accuracy: 1)
            }
        }
        if #available(iOS 26, *), choices[2].isSelected {
            let mini = control("apple-player-open")
            waitForHittable(mini)
            let shot = XCTAttachment(screenshot: app.screenshot())
            shot.name = "Liquid Glass settings with floating mini player"
            shot.lifetime = .keepAlways
            add(shot)
        }
        // Do not leak the changed theme to other launch scenarios.
        choices[0].tap()
    }

    @MainActor func testLibrarySelection() {
        app.launchEnvironment["SPECTRUM_QA_CASE"] = "library"
        app.launchArguments = ["-MT.offlinePlayer.appearance", "Spectrum",
                               "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        defer { app.terminate() }
        let menu = control("music-library-actions")
        waitForHittable(menu, timeout: 30)
        menu.tap()
        let pick = app.buttons.matching(NSPredicate(
            format: "identifier == %@ OR label == %@", "music-library-select", "Select tracks")).firstMatch
        waitForHittable(pick)
        pick.tap()
        let first = control("music-library-select-1")
        let second = control("music-library-select-2")
        let addTracks = control("music-library-add")
        let remove = control("music-library-delete")
        waitForHittable(first)
        XCTAssertFalse(remove.isEnabled)
        first.tap()
        second.tap()
        XCTAssertTrue(first.isSelected && second.isSelected)
        XCTAssertTrue(addTracks.isEnabled)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "Spectrum – selected tracks"
        shot.lifetime = .keepAlways
        add(shot)
        remove.tap()
        let cancel = app.alerts.buttons["Cancel"].firstMatch
        waitForHittable(cancel)
        cancel.tap()
        waitForHittable(second)
        XCTAssertTrue(first.isSelected && second.isSelected)
        addTracks.tap()
        let newList = control("music-library-new-playlist")
        waitForHittable(newList)
        app.buttons["Done"].firstMatch.tap()
        let exit = control("music-library-cancel")
        waitForHittable(exit)
        exit.tap()
        waitForHittable(menu)
        XCTAssertFalse(first.exists)
    }

    @MainActor func testSpectrumShuffle() {
        app.launchEnvironment["SPECTRUM_QA_CASE"] = "spectrum"
        app.launchArguments = ["-MT.offlinePlayer.appearance", "Spectrum",
                               "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        defer { app.terminate() }
        exerciseShuffle("Spectrum")
    }

    @MainActor private func exerciseShuffle(_ appearance: String) {
        let button = control("player-shuffle")
        waitForHittable(button, timeout: 20)
        XCTAssertEqual(button.value as? String, "Off")
        let original = button.frame
        for state in ["On", "Smart Shuffle", "Off"] {
            button.tap()
            let updated = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", state), object: button)
            XCTAssertEqual(XCTWaiter.wait(for: [updated], timeout: 5), .completed, app.debugDescription)
            XCTAssertEqual(button.isSelected, state != "Off")
            XCTAssertEqual(button.frame, original)
            if state == "Smart Shuffle" {
                let shot = XCTAttachment(screenshot: app.screenshot())
                shot.name = "\(appearance) – smart shuffle"
                shot.lifetime = .keepAlways
                add(shot)
            }
        }
    }

    @MainActor func testClassicLibraryEnd() { playLastSong("Apple Music Classic") }
    @MainActor func testLiquidLibraryEnd() throws {
        if #unavailable(iOS 26) { throw XCTSkip("Liquid Glass requires iOS 26.") }
        playLastSong("Apple Music Liquid Glass")
    }

    @MainActor private func playLastSong(_ appearance: String) {
        app.launchEnvironment["SPECTRUM_QA_CASE"] = "apple-library-end"
        app.launchArguments = ["-MT.offlinePlayer.appearance", appearance,
                               "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        defer { app.terminate() }
        let mini = control("apple-player-open")
        waitForHittable(mini, timeout: 20)
        let songs = app.buttons["Songs"].firstMatch
        waitForHittable(songs)
        songs.tap()
        let first = control("apple-song-1")
        XCTAssertTrue(first.waitForExistence(timeout: 5))
        let last = control("apple-song-24")
        for _ in 0..<4 {
            if last.exists && last.frame.maxY < mini.frame.minY { break }
            app.swipeUp()
        }
        XCTAssertTrue(last.waitForExistence(timeout: 5), app.debugDescription)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "\(appearance) – bottom of Songs"
        shot.lifetime = .keepAlways
        add(shot)
        XCTAssertLessThan(last.frame.maxY, mini.frame.minY)
        XCTAssertTrue(last.isHittable)
        last.tap()
        let playing = control("music.mini.toggle")
        let resumed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", "Pause"), object: playing)
        XCTAssertEqual(XCTWaiter.wait(for: [resumed], timeout: 5), .completed)
        mini.tap()
        let cover = control("apple-player-large-cover")
        XCTAssertTrue(cover.waitForExistence(timeout: 5))
        XCTAssertEqual(cover.label, "Library track 24")
    }

    // Both 44 pt rails must retain a drag that ends outside their vertical
    // bounds, commit the final x coordinate, then accept the very next tap.
    @MainActor private func exerciseSliders(_ rail: XCUIElement) {
        @MainActor func point(_ slider: XCUIElement, _ x: CGFloat) -> XCUICoordinate {
            slider.coordinate(withNormalizedOffset: .init(dx: x, dy: 0.5))
        }
        @MainActor func dragOffRail(_ slider: XCUIElement, to x: CGFloat) {
            let end = point(slider, x).withOffset(.init(dx: 0, dy: -38))
            point(slider, 0.8).press(forDuration: 0.12, thenDragTo: end,
                                     withVelocity: .slow, thenHoldForDuration: 0.1)
        }
        @MainActor func expectPosition(_ range: ClosedRange<Int>) {
            let committed = NSPredicate(format: "value IN %@", range.map { String(format: "0:%02d", $0) })
            XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: committed, object: rail)], timeout: 4), .completed)
        }
        waitForHittable(rail)
        point(rail, 0.8).tap()
        expectPosition(10...14)
        dragOffRail(rail, to: 0.43)
        expectPosition(5...7) // Paused 15 s fixture.
        point(rail, 0.08).tap()
        expectPosition(0...2)
        // Pulling straight up is neither a seek nor a waveform shortcut.
        let verticalStart = point(rail, 0.8)
        verticalStart.press(forDuration: 0.12, thenDragTo: verticalStart.withOffset(.init(dx: 0, dy: -45)),
                            withVelocity: .slow, thenHoldForDuration: 0.1)
        expectPosition(0...2)
        XCTAssertTrue(rail.isHittable)

        let volume = control("apple-player-volume")
        waitForHittable(volume)
        let percent = NumberFormatter()
        percent.locale = Locale(identifier: "en_US")
        percent.numberStyle = .percent
        @MainActor func expectVolume(_ level: Double) {
            let text = volume.value as? String ?? ""
            XCTAssertEqual(percent.number(from: text)?.doubleValue ?? -1, level, accuracy: 0.03, text)
        }
        point(volume, 0.8).tap()
        expectVolume(0.8)
        dragOffRail(volume, to: 0.25)
        expectVolume(0.25)
        point(volume, 0.6).tap()
        expectVolume(0.6)
        expectPosition(0...2)
    }

    @MainActor private func exerciseMiniProgress(_ appearance: String, row: XCUIElement, mini: XCUIElement) {
        waitForHittable(row)
        waitForHittable(mini)
        XCTAssertTrue((mini.value as? String ?? "").isEmpty)
        row.tap()
        let option = app.switches["apple-mini-progress-toggle"].firstMatch
        waitForHittable(option)
        // SwiftUI can expose the whole row as the switch. Tap the trailing thumb.
        let thumb = option.coordinate(withNormalizedOffset: .init(dx: 1, dy: 0.5))
            .withOffset(.init(dx: -25, dy: 0))
        thumb.tap()
        // The lyric tap left this 15-second fixture paused at 0:03.
        let enabled = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "20%"), object: mini)
        XCTAssertEqual(XCTWaiter.wait(for: [enabled], timeout: 5), .completed, app.debugDescription)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "\(appearance) – mini progress enabled"
        shot.lifetime = .keepAlways
        add(shot)
        thumb.tap()
        let hidden = NSPredicate(format: "exists == true AND (value == nil OR value == '')")
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: hidden, object: mini)], timeout: 5), .completed)
        app.buttons["Back"].firstMatch.tap()
        waitForHittable(row)
    }

    @MainActor private func exercise(_ appearance: String) {
        app.launchEnvironment["SPECTRUM_QA_CASE"] = "apple-gestures"
        app.launchArguments = ["-MT.offlinePlayer.appearance", appearance,
                               "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        defer { app.terminate() }
        let grabber = control("apple-player-grabber")
        let mini = control("apple-player-open")
        XCTAssertTrue(grabber.waitForExistence(timeout: 20), app.debugDescription)
        waitForHittable(grabber)
        // The small grabber is outside the scrolling content and remains a button.
        grabber.tap()
        XCTAssertTrue(mini.waitForExistence(timeout: 5))
        XCTAssertTrue(mini.isHittable)
        let settingsTab = control("apple-dock-settings")
        waitForHittable(settingsTab)
        if appearance == "Apple Music Liquid Glass", #available(iOS 26, *) {
            let from = control("apple-dock-library")
            XCTAssertTrue(from.isHittable)
            from.coordinate(withNormalizedOffset: .init(dx: 0.5, dy: 0.5))
                .press(forDuration: 0.12, thenDragTo: settingsTab.coordinate(withNormalizedOffset: .init(dx: 0.5, dy: 0.5)))
        } else {
            settingsTab.tap()
        }
        let appearanceRow = app.buttons.containing(.staticText, identifier: "Appearance").firstMatch
        waitForHittable(appearanceRow)
        XCTAssertFalse(app.staticTexts["Smart Shuffle"].firstMatch.exists)
        XCTAssertFalse(grabber.exists)
        // A partial hold on the physical center tab must still open the player.
        app.coordinate(withNormalizedOffset: .zero)
            .withOffset(.init(dx: app.frame.midX, dy: settingsTab.frame.midY))
            .press(forDuration: appearance == "Apple Music Liquid Glass" ? 0.34 : 0.05)
        XCTAssertTrue(grabber.waitForExistence(timeout: 5))

        let start = grabber.coordinate(withNormalizedOffset: .init(dx: 0.5, dy: 0.5))
        // A short, slow drag should settle without closing. The longer drag should close.
        start.press(forDuration: 0.15, thenDragTo: start.withOffset(.init(dx: 0, dy: 20)),
                    withVelocity: .slow, thenHoldForDuration: 0.2)
        XCTAssertTrue(grabber.isHittable)
        start.press(forDuration: 0.15, thenDragTo: start.withOffset(.init(dx: 0, dy: 155)))
        XCTAssertTrue(mini.waitForExistence(timeout: 5))
        waitForHittable(appearanceRow)
        if appearance == "Apple Music Liquid Glass" {
            let point = mini.coordinate(withNormalizedOffset: .init(dx: 0.50, dy: 0.50))
            point.press(forDuration: 0.1, thenDragTo: point.withOffset(.init(dx: 0, dy: -162)))
        } else {
            mini.tap()
        }
        XCTAssertTrue(grabber.waitForExistence(timeout: 5))

        let rail = control("apple-player-seek")
        exerciseSliders(rail)

        let largeCover = control("apple-player-large-cover")
        let smallCover = control("apple-player-artwork")
        let addToPlaylist = app.buttons["Add to playlist"].firstMatch
        let originalTitle = largeCover.label
        for pane in ["lyrics", "queue"] {
            let switcher = control("apple-pane-" + pane)
            XCTAssertTrue(switcher.isHittable)
            switcher.tap()
            XCTAssertTrue(smallCover.waitForExistence(timeout: 5), app.debugDescription)
            XCTAssertTrue(switcher.isSelected)
            XCTAssertFalse(largeCover.exists)
            if pane == "lyrics" {
                let line = app.buttons["Second sample line"].firstMatch
                waitForHittable(line)
                XCTAssertFalse(app.staticTexts["Words without timestamps animate approximately"].firstMatch.exists)
                XCTAssertFalse(line.isSelected)
                line.tap()
                XCTAssertTrue(line.isSelected)
                XCTAssertEqual(rail.value as? String, "0:03")
            } else {
                exerciseShuffle(appearance)
            }
            let shot = XCTAttachment(screenshot: app.screenshot())
            shot.name = "\(appearance) – \(pane)"
            shot.lifetime = .keepAlways
            add(shot)

            // Both panes already have a scrubber. Verify a single tap restores
            // the large artwork, with the same paused track and position.
            let pausedAt = rail.value as? String
            // Tap the center of the painted 52 pt image. XCUIElement.tap()
            // can choose an alternate hit point outside the intended target.
            let rect = smallCover.frame
            XCTAssertEqual(rect.width, 52, accuracy: 1)
            XCTAssertEqual(rect.height, 52, accuracy: 1)
            XCTAssertTrue(app.frame.contains(rect))
            app.coordinate(withNormalizedOffset: .zero)
                .withOffset(CGVector(dx: rect.midX, dy: rect.midY)).tap()
            XCTAssertTrue(largeCover.waitForExistence(timeout: 5), app.debugDescription)
            XCTAssertEqual(largeCover.label, originalTitle)
            XCTAssertFalse(smallCover.exists)
            XCTAssertFalse(switcher.isSelected)
            XCTAssertFalse(addToPlaylist.exists)
            XCTAssertTrue(rail.isHittable)
            XCTAssertEqual(rail.value as? String, pausedAt)
        }

        // The ellipsis must still present track actions independently.
        control("apple-player-more").tap()
        XCTAssertTrue(addToPlaylist.waitForExistence(timeout: 4), app.debugDescription)
        let actions = XCTAttachment(screenshot: app.screenshot())
        actions.name = "\(appearance) – player actions"
        actions.lifetime = .keepAlways
        add(actions)
        addToPlaylist.tap()
        let sheet = app.navigationBars["Add to playlist"].firstMatch
        XCTAssertTrue(sheet.waitForExistence(timeout: 4))
        sheet.buttons["Done"].firstMatch.tap()
        XCTAssertTrue(grabber.waitForExistence(timeout: 5))
        grabber.tap()
        let settings = app.buttons["Settings"].firstMatch
        XCTAssertTrue(settings.waitForExistence(timeout: 5))
        settings.tap()
        exerciseMiniProgress(appearance, row: appearanceRow, mini: mini)
        // The last settings row must scroll above the dock, not underneath it.
        let help = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Help")).firstMatch
        // A sliver of the row can be hittable while the center is behind the mini player.
        for _ in 0..<4 {
            if help.exists && help.frame.maxY < mini.frame.minY && help.isHittable { break }
            app.coordinate(withNormalizedOffset: .init(dx: 0.5, dy: 0.58)).press(forDuration: 0.1,
                thenDragTo: app.coordinate(withNormalizedOffset: .init(dx: 0.5, dy: 0.25)))
        }
        waitForHittable(help)
        XCTAssertLessThan(help.frame.maxY, mini.frame.minY)
        help.tap()
        XCTAssertTrue(app.staticTexts["Hold Play to switch modes"].firstMatch.waitForExistence(timeout: 4))
    }
}
