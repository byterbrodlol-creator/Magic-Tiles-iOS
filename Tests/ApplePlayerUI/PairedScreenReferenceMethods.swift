
import CryptoKit

extension ApplePlayerUITests {
    @MainActor func testPairedScreenEndpoints() throws {
        let nonce=UUID().uuidString
        var rows:[[String:Any]]=[]
        func appLaunch(_ lane:String) {
            app.launchEnvironment=["PAIRED_NONCE":nonce,"PAIRED_LANE":lane,"TZ":"UTC"]
            app.launchArguments=["-AppleLanguages","(ru)","-AppleLocale","ru_RU"]
            app.launch()
            XCTAssertEqual(app.state,.runningForeground)
            XCTAssertEqual(app.frame.width,402,accuracy:0.1)
            XCTAssertEqual(app.frame.height,874,accuracy:0.1)
        }
        func title(_ text:String) -> XCUIElement {
            app.staticTexts.matching(NSPredicate(format:"label ==[c] %@",text)).firstMatch
        }
        func button(_ text:String) -> XCUIElement {
            app.buttons.matching(NSPredicate(format:"label ==[c] %@",text)).firstMatch
        }
        func visible(_ e:XCUIElement) {
            XCTAssertTrue(e.waitForExistence(timeout:18))
            XCTAssertTrue(e.frame.intersects(app.frame))
        }
        func tap(_ e:XCUIElement) {
            waitForHittable(e,timeout:18); XCTAssertTrue(e.isEnabled); e.tap()
        }
        func next(_ name:String) { tap(button("ПРОДОЛЖИТЬ")); visible(title(name)) }
        func photo(_ id:String,_ entries:[(String,XCUIElement)]) throws {
            // Real clock: these are endpoints, never measurements of motion.
            RunLoop.current.run(until:Date().addingTimeInterval(0.85))
            var controls:[[String:Any]]=[]
            for (name,e) in entries {
                visible(e)
                let f=e.frame
                controls.append(["name":name,"boundsPt":[f.minX,f.minY,f.width,f.height],"label":e.label,
                                 "enabled":e.isEnabled,"selected":e.isSelected])
            }
            XCTAssertEqual(app.state,.runningForeground)
            let raw=XCUIScreen.main.screenshot().pngRepresentation
            let hash=SHA256.hash(data:raw).map{String(format:"%02x",$0)}.joined()
            let shot=XCTAttachment(data:raw,uniformTypeIdentifier:"public.png")
            shot.name="paired-"+id; shot.lifetime = .keepAlways; add(shot)
            rows.append(["case":id,"sha256":hash,"nodes":controls])
        }

        appLaunch("intro")
        defer{app.terminate()}
        visible(title("ВЫБЕРИ СВОЙ ЯЗЫК"))
        next("ТВОЯ МУЗЫКА. ТВОЙ МИР.")
        try photo("welcome",[("header",title("ТВОЯ МУЗЫКА. ТВОЙ МИР.")),("first",title("Твой аккаунт")),("next",button("ПРОДОЛЖИТЬ"))])
        next("ТВОЙ АККАУНТ");next("ТВОЙ ПРОФИЛЬ");next("ВЫБЕРИ ДВИЖОК");next("ТВОЙ СПЕКТР")
        let classic=button("Классика"), minimal=button("Минимализм"), segment=button("Spectrum")
        tap(classic); XCTAssertTrue(classic.isSelected)
        tap(minimal); XCTAssertTrue(minimal.isSelected); XCTAssertFalse(classic.isSelected)
        XCTAssertTrue(segment.isSelected)
        try photo("appearance",[("header",title("ТВОЙ СПЕКТР")),("style",segment),("selected",minimal)])

        tap(button("Пропустить настройку"))
        var settings=button("Настройки")
        tap(settings)
        let game=app.buttons.matching(NSPredicate(format:"label BEGINSWITH[c] %@", "Игра")).firstMatch
        let ap=app.buttons.matching(NSPredicate(format:"label BEGINSWITH[c] %@", "Оформление")).firstMatch
        try photo("game-settings",[("header",title("НАСТРОЙКИ")),("appearance",ap),("gameplay",game)])
        tap(game)
        try photo("gameplay-settings",[("heading",title("ДВИЖОК КАРТ")),("adaptive",button("Adaptive")),("phonon",button("Phonon"))])
        app.terminate()

        appLaunch("portal")
        let library=button("Медиатека")
        visible(library)
        settings=button("Настройки"); tap(settings)
        let profile=app.buttons.matching(NSPredicate(format:"label CONTAINS[c] %@","Мой профиль")).firstMatch
        tap(profile)
        let heading=title("АККАУНТ"), user=app.textFields.firstMatch, pass=app.secureTextFields.firstMatch
        let submit=app.buttons.matching(NSPredicate(format:"label == %@ AND enabled == false","ВОЙТИ")).firstMatch
        let handle=control("weekly.handle")
        visible(submit); XCTAssertFalse(submit.isEnabled); XCTAssertFalse(app.keyboards.firstMatch.exists)
        try photo("guest",[("header",heading),("username",user),("password",pass),("submit",submit),
                           ("guest",title("Музыкальная статистика")),("handle",handle)])
        tap(handle)
        let close=control("weekly.close"), story=control("weekly.story")
        let prev=button("Предыдущая неделя"), following=button("Следующая неделя")
        visible(prev);visible(following);visible(story)
        XCTAssertFalse(prev.isEnabled); XCTAssertFalse(following.isEnabled); XCTAssertFalse(story.isEnabled)
        let graph=button("График"), ring=button("Круговая диаграмма")
        tap(graph);XCTAssertTrue(graph.isSelected);tap(ring);XCTAssertTrue(ring.isSelected)
        let weekLabel=app.buttons.matching(NSPredicate(format:"label MATCHES %@",#"^[0-9]{1,2}.*[–-].*[0-9]{1,2}.*[а-яА-ЯёЁ].*$"#)).firstMatch
        try photo("weekly",[("date",weekLabel),("chart",ring),("story",story),("previous",prev),("next",following),("close",close)])
        tap(close);visible(heading);waitForHittable(handle)
        let meta=XCTAttachment(data:try JSONSerialization.data(withJSONObject:["nonce":nonce,"cases":rows],
                        options:[.sortedKeys]),uniformTypeIdentifier:"public.json")
        meta.name="paired-receipt";meta.lifetime = .keepAlways;add(meta)
    }
}
