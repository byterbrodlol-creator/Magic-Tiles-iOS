// Staged into the existing ApplePlayerUITests.swift only, never the app target.
extension ApplePlayerUITests {
    @MainActor func testLoadedSpectrumReferencePair() throws {
        try loadedThemePair(slug: "loaded-spectrum", target: 0)
    }

    @MainActor func testLoadedLiquidReferencePair() throws {
        guard #available(iOS 26, *) else {
            XCTFail("Pinned iOS 26.5 is required; no Classic fallback")
            return
        }
        try loadedThemePair(slug: "loaded-liquid", target: 2)
    }

    @MainActor private func loadedThemePair(slug: String, target: Int) throws {
        let liquid = target == 2
        let first = "012 / A very long bilingual title"
        let second = "Second cover"
        let titlePredicate = { (title: String) in NSPredicate(format: "label BEGINSWITH %@", title) }
        let hot = { (e: XCUIElement) in e.exists && e.isHittable }
        func seekSeconds(_ seconds: String) -> Int? {
            let units = seconds.split(separator: ":").compactMap { Int($0) }
            return units.count == 2 ? units[0]*60 + units[1] : nil
        }
        func wait(_ label: String, _ check: () -> Bool) -> Bool {
            let deadline = Date().addingTimeInterval(12)
            repeat {
                if check() { return true }
                RunLoop.current.run(until: Date().addingTimeInterval(0.10))
            } while Date() < deadline
            XCTFail(label)
            return false
        }
        func bottomButton(_ prefix: String) -> XCUIElement? {
            app.buttons.matching(titlePredicate(prefix)).allElementsBoundByIndex.filter {
                hot($0) && $0.frame.midY > app.frame.minY + 0.72 * app.frame.height
            }.max { $0.frame.midY < $1.frame.midY }
        }
        func nearBottomLabel(_ prefix: String) -> Bool {
            app.staticTexts.matching(titlePredicate(prefix)).allElementsBoundByIndex.contains {
                $0.exists && $0.frame.midY > app.frame.minY + 0.72 * app.frame.height &&
                    $0.frame.midX > app.frame.minX && $0.frame.midX < app.frame.maxX
            }
        }
        func shot(_ scene: String) {
            let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            a.name = slug + "-" + scene
            a.lifetime = .keepAlways
            add(a)
        }
        // Do not launch with an appearance argument: the real Settings tap must write
        // the production preference. The standalone fixture seeds a neutral Classic.
        app.launchEnvironment = ["SPECTRUM_QA_CASE":"paired-loaded-themes",
                                 "SPECTRUM_QA_EXPORT_ASSETS":"1",
                                 "SPECTRUM_QA_EXPORT_CASE":slug, "TZ":"UTC"]
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        defer { app.terminate() }
        XCTAssertEqual(app.frame.width, 402, accuracy: 1)
        XCTAssertEqual(app.frame.height, 874, accuracy: 1)

        let classicSettings = control("apple-dock-settings")
        waitForHittable(classicSettings, timeout: 35)
        classicSettings.tap()
        let choice = control("music.appearance.\(target)")
        waitForHittable(choice)
        XCTAssertTrue(control("music.appearance.1").isSelected)
        XCTAssertFalse(choice.isSelected)
        choice.tap()
        guard wait("Appearance selection did not reach actual Settings AX state", { hot(choice) && choice.isSelected }) else { return }
        XCTAssertFalse(control("music.appearance.1").isSelected)
        let selectedLabel = choice.label
        XCTAssertEqual(selectedLabel, liquid ? "iOS 26" : "Spectrum")

        func libraryDock() -> XCUIElement? {
            liquid ? control("apple-dock-library") : bottomButton("Music library")
        }
        func tapLibraryDock() {
            if let dock = libraryDock() { waitForHittable(dock); dock.tap() }
            else { XCTFail("Actual bottom Library dock hit target missing") }
        }
        guard wait("The selected theme's Library dock did not mount", {
            libraryDock().map(hot) ?? false
        }) else { return }
        tapLibraryDock()
        let libraryHeader = app.staticTexts[liquid ? "Music library" : "MUSIC LIBRARY"].firstMatch
        let appleMini = control("apple-player-open")
        func libraryWitness(_ title: String) -> Bool {
            guard let dock = libraryDock(), hot(dock), dock.isSelected, libraryHeader.exists else { return false }
            if liquid {
                return hot(appleMini) && (appleMini.label.contains(title) || nearBottomLabel(title))
            }
            return bottomButton(title) != nil
        }
        guard wait("Missing actual loaded mini with matching selected track", { libraryWitness(first) }) else { return }
        if liquid {
            XCTAssertTrue(app.buttons["Songs"].firstMatch.exists)
            XCTAssertTrue(app.buttons["Albums"].firstMatch.exists)
        } else {
            XCTAssertTrue(app.staticTexts.matching(titlePredicate(second)).firstMatch.exists)
            XCTAssertTrue(app.staticTexts.matching(titlePredicate("Third cover")).firstMatch.exists)
            XCTAssertFalse(appleMini.exists)
        }
        let libraryHeaderLabel = libraryHeader.label
        shot("library")

        func openPlayer() {
            if liquid {
                waitForHittable(appleMini)
                let from = appleMini.coordinate(withNormalizedOffset: .init(dx: 0.45, dy: 0.5))
                from.press(forDuration: 0.1, thenDragTo: from.withOffset(.init(dx: 0, dy: -162)))
            } else if let mini = bottomButton(first) {
                mini.tap()
            } else {
                XCTFail("Spectrum mini cover/title hit target not found")
            }
        }
        let rail = liquid ? control("apple-player-seek") : app.descendants(matching: .any).matching(identifier: "Seek").firstMatch
        let grabber = control("apple-player-grabber")
        let play = app.buttons["Play"].firstMatch
        openPlayer()
        waitForHittable(rail)
        guard wait("First selected track not paused at 0 in the real player", {
            let visible = liquid ? self.control("apple-player-large-cover").label.hasPrefix(first)
                : self.app.staticTexts.matching(titlePredicate(first)).firstMatch.exists
            return hot(rail) && hot(play) && visible && seekSeconds(rail.value as? String ?? "") == 0
        }) else { return }
        if liquid { waitForHittable(grabber) }
        else { XCTAssertFalse(grabber.exists) }
        let originalClock = rail.value as? String ?? ""
        shot("player")

        let from = rail.coordinate(withNormalizedOffset: .init(dx: 0.1, dy: liquid ? 0.45 : 0.8))
        let to = rail.coordinate(withNormalizedOffset: .init(dx: 0.46, dy: liquid ? 0.45 : 0.8))
        from.press(forDuration: 0.12, thenDragTo: to)
        guard wait("Physical seek did not commit while paused", {
            guard let seconds = seekSeconds(rail.value as? String ?? "") else { return false }
            return (3...10).contains(seconds) && hot(play)
        }) else { return }
        let soughtClock = rail.value as? String ?? ""
        if liquid {
            let p = grabber.coordinate(withNormalizedOffset: .init(dx: 0.5, dy: 0.5))
            p.press(forDuration: 0.15, thenDragTo: p.withOffset(.init(dx: 0, dy: 20)),
                    withVelocity: .slow, thenHoldForDuration: 0.2)
            waitForHittable(rail)
            XCTAssertEqual(rail.value as? String, soughtClock)
            p.press(forDuration: 0.15, thenDragTo: p.withOffset(.init(dx: 0, dy: 155)))
        } else {
            tapLibraryDock()
        }
        guard wait("Library did not restore the loaded first track", { libraryWitness(first) }) else { return }
        openPlayer()
        guard wait("Proven paused seek was lost on reopening",{ hot(rail) && (rail.value as? String) == soughtClock && hot(play) }) else { return }
        if liquid { grabber.tap() } else { tapLibraryDock() }

        guard wait("Loaded Library unexpectedly changed before mini transport", { libraryWitness(first) }) else { return }
        let miniToggle = liquid ? control("music.mini.toggle") : app.buttons["Play"].firstMatch
        waitForHittable(miniToggle)
        miniToggle.tap()
        let miniPause = liquid ? control("music.mini.toggle") : app.buttons["Pause"].firstMatch
        guard wait("Real mini play did not present Pause", { hot(miniPause) && miniPause.label == "Pause" }) else { return }
        miniPause.tap()
        guard wait("Real mini pause did not restore Play", { hot(miniToggle) && miniToggle.label == "Play" }) else { return }
        let next = liquid ? control("music.mini.next") : app.buttons["Next"].firstMatch
        waitForHittable(next)
        next.tap()
        guard wait("Real mini next did not select the next synthetic track", { libraryWitness(second) }) else { return }

        let report: [String: Any] = [
            "schema":"magic-ios-loaded-theme-xcui/v1", "slug":slug, "appearanceLabel":selectedLabel,
            "appearanceAXSelected":true, "previousAppearanceAXSelected":false, "libraryHeader":libraryHeaderLabel,
            "firstTitlePrefix":first, "nextTitlePrefix":second, "pausedClockAtEndpoints":originalClock,
            "viewportPt":[402,874], "physicalOpen":liquid ? "swipe-mini-up" : "tap-spectrum-mini",
            "physicalReturn":liquid ? "short-grabber-stays, long-grabber-dismisses" : "tap-spectrum-library-dock",
            "physicalSeekClock":soughtClock, "samePausedSeekOnReopen":true, "physicalMiniPlayPauseNext":true,
            "noFrameTimingClaim":true,
        ]
        let attachment = XCTAttachment(data: try JSONSerialization.data(withJSONObject: report, options: [.sortedKeys]),
                                       uniformTypeIdentifier: "public.json")
        attachment.name = slug + "-receipt"
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
