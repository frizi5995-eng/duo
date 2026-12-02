import XCTest

/// 1.3 atmosphere: the active section, tab or collection decides the full-screen background; one intensity setting.
/// Screenshots of every theme in light and dark mode are written for the visual review.
final class ThemeTests: DuoUITestCase {

    /// Collection chip → theme (the names come from the sample data).
    private let collections: [(chip: String, shot: String, firstItem: String)] = [
        ("Зима", "winter", "Снежный ангел вдвоём"),
        ("Италия зимой", "alpine", "Снежный ангел вдвоём"),
        ("Новогодние", "christmas", "Фото в зеркале лифта"),
        ("Романтика", "romance", "Переход на закате у моря"),
        ("Летние", "summer", "Переход на закате у моря"),
        ("Италия летом", "mediterranean", "Паста по рецепту из Рима"),
        ("Весна", "spring", "Фото в зеркале лифта"),
        ("Осень", "autumn", "Танец на кухне под старую песню"),
        ("Италия 2026", "travel", "Переход на закате у моря"),
    ]

    private func tour(_ suffix: String) {
        waitFor(app.staticTexts["Переход на закате у моря"], "seeded trends")
        shot("70-trends-all-neutral-\(suffix)", app: app)
        var previous: String?
        for c in collections {
            tapChip(c.chip)                    // selecting another chip switches the filter directly
            waitFor(app.staticTexts[c.firstItem], "items of \(c.chip)")
            sleep(1)
            shot("71-trends-\(c.shot)-\(suffix)", app: app)
            previous = c.chip
        }
        if let previous { tapChip(previous) }   // back to «Все»

        // The detail screen keeps the atmosphere of the collection it was opened from, and the list keeps it after.
        tapChip("Зима")
        app.staticTexts["Снежный ангел вдвоём"].tap()
        waitFor(el("trend-open-original-large"), "trend detail")
        sleep(1)
        shot("72-trend-detail-winter-\(suffix)", app: app)
        goBack()
        waitFor(app.staticTexts["Снежный ангел вдвоём"], "back in the winter collection")
        shot("73-trends-winter-after-back-\(suffix)", app: app)
        tapChip("Зима")

        // Wishlist: each tab has its own atmosphere.
        tab("Wishlist")
        waitFor(app.staticTexts["Кольцо с лунным камнем"], "wishlist")
        sleep(1)
        shot("74-wishlist-partner-romance-\(suffix)", app: app)
        app.segmentedControls.buttons["Мои"].firstMatch.tap()
        waitFor(app.staticTexts["Наушники"], "my wishes")
        sleep(1)
        shot("75-wishlist-mine-classic-\(suffix)", app: app)
        app.segmentedControls.buttons["Наши"].firstMatch.tap()
        waitFor(app.staticTexts["Проектор для кино дома"], "our wishes")
        sleep(1)
        shot("76-wishlist-ours-together-\(suffix)", app: app)
        app.segmentedControls.buttons["Её"].firstMatch.tap()
        app.staticTexts["Кольцо с лунным камнем"].tap()
        waitFor(el("wish-title"), "wish detail")
        sleep(1)
        shot("77-wish-detail-romance-\(suffix)", app: app)
        goBack()

        // Ideas follow the selected collection too.
        tab("Идеи")
        waitFor(app.staticTexts["Покататься на коньках"], "ideas")
        tapChip("Зима")
        sleep(1)
        shot("78-ideas-winter-\(suffix)", app: app)
        tapChip("Зима")
        tab("Тренды")
    }

    func testThemesLight() {
        launch(["-duoOffline", "-duoSeedDemo", "-duoLight"])
        tour("light")
    }

    func testThemesDark() {
        launch(["-duoOffline", "-duoSeedDemo", "-duoDark"])
        tour("dark")
    }

    /// An empty collection still shows its atmosphere; the manual override is optional and sticks.
    func testEmptyCollectionAndManualOverride() {
        launch(["-duoOffline", "-duoSeedDemo"])
        waitFor(app.staticTexts["Переход на закате у моря"], "seeded trends")
        revealChip("collection-add").tap()
        let field = waitFor(app.alerts.textFields.firstMatch, "name field")
        field.typeText("Зимний вечер")
        app.alerts.buttons["Сохранить"].tap()
        waitFor(app.staticTexts["Ничего не найдено"], "empty collection")
        sleep(1)
        shot("79-empty-collection-winter", app: app)

        // Manual theme through the chip's menu: optional, and it overrides the automatic one.
        revealChip("Зимний вечер").press(forDuration: 1.2)
        waitFor(app.buttons["Тема"], "theme menu item").tap()
        waitFor(el("theme-auto"), "theme picker")
        sleep(1)
        shot("80-theme-picker", app: app)
        for _ in 0..<3 where !(el("theme-autumn").exists && el("theme-autumn").frame.maxY < app.windows.firstMatch.frame.maxY - 40) {
            el("theme-neutral").exists ? el("theme-neutral").swipeUp() : app.swipeUp()
            sleep(1)
        }
        waitFor(el("theme-autumn"), "autumn in the picker").tap()
        sleep(1)
        shot("81-empty-collection-manual-autumn", app: app)
    }

    /// The intensity slider: live preview, 0 % = plain Duo, and the value survives a restart.
    func testIntensitySettingPersists() {
        launch(["-duoOffline", "-duoSeedDemo"])
        el("settings-button").tap()
        let slider = waitFor(el("theme-intensity"), "intensity slider")
        waitFor(el("intensity-preview"), "live preview")
        shot("82-settings-intensity-65", app: app)
        slider.adjust(toNormalizedSliderPosition: 0.25)
        sleep(1)
        let value = (slider.value as? String) ?? ""
        XCTAssertFalse(value.hasPrefix("65"), "the slider did not move (\(value))")
        shot("83-settings-intensity-changed", app: app)
        el("settings-done").tap()
        app.terminate()

        launch(["-duoOffline"], reset: false)
        el("settings-button").tap()
        let again = waitFor(el("theme-intensity"), "intensity slider after restart")
        XCTAssertEqual(again.value as? String, value, "the intensity was not kept after a restart")
    }

    /// The same screen at 0, 25, 65 and 100 %.
    func testIntensityLevels() {
        for level in [0, 25, 65, 100] {
            launch(["-duoOffline", "-duoSeedDemo", "-themeIntensity", "\(level)"])
            waitFor(app.staticTexts["Переход на закате у моря"], "trends")
            tapChip("Зима")
            waitFor(app.staticTexts["Снежный ангел вдвоём"], "winter collection")
            sleep(1)
            shot("84-intensity-\(level)-winter", app: app)
            tab("Wishlist")
            waitFor(app.staticTexts["Кольцо с лунным камнем"], "wishlist")
            sleep(1)
            shot("85-intensity-\(level)-wishlist", app: app)
            app.terminate()
        }
    }

    /// The quick-save setup sheet opens from Settings.
    func testQuickSaveSetup() {
        launch(["-duoOffline"])
        el("settings-button").tap()
        waitFor(el("quick-save-setup"), "quick save button").tap()
        waitFor(el("open-shortcuts"), "setup steps")
        shot("86-quick-save-setup", app: app)
    }
}

/// Launch time, first Wishlist render, frame pacing while scrolling and memory, in a Release build (CI step
/// "Performance"), with the themes off (0 %) and on. The app measures itself (`PerfProbe`), because UI queries over
/// hundreds of rows are slower than what they would measure. Skipped in the ordinary UI test run.
final class PerformanceTests: DuoUITestCase {

    override func setUpWithError() throws {
        guard ProcessInfo.processInfo.environment["DUO_PERF"] == "1" else {
            throw XCTSkip("runs only in the CI performance step (Release build)")
        }
        continueAfterFailure = false
    }

    private func perfApp(_ label: String, intensity: Int, extra: [String] = []) -> XCUIApplication {
        let a = XCUIApplication()
        a.launchArguments = ["-duoUITest", "-duoOffline", "-AppleLanguages", "(ru)", "-AppleLocale", "ru_RU",
                             "-themeIntensity", "\(intensity)", "-lastSection", "trends",
                             "-duoPerfProbe", "-duoPerfLabel", label] + extra
        if let dir = ProcessInfo.processInfo.environment["DUO_SHOT_DIR"] { a.launchEnvironment["DUO_DIAG_DIR"] = dir }
        return a
    }

    /// Fills the store once (400 trends in «Зима», 200 wishes); the measured launches only read it.
    private func prepare() {
        launch(["-duoOffline", "-duoSeedDemo", "-duoManyItems"])
        waitFor(el("trend-card"), "sample data", timeout: 90)
        sleep(2)
        app.terminate()
    }

    func testLaunchAndFirstWishlistRender() {
        prepare()
        for (label, intensity) in [("plain", 0), ("themed65", 65), ("themed100", 100)] {
            for _ in 0..<5 {
                let a = perfApp(label, intensity: intensity)
                a.launch()
                sleep(4)
                a.tabBars.buttons["Wishlist"].tap()
                sleep(3)
                a.terminate()
            }
        }
    }

    func testScrolling() {
        prepare()
        for (label, intensity, wishlist) in [("scroll_trends_plain", 0, false), ("scroll_trends_winter100", 100, false),
                                             ("scroll_wishlist_plain", 0, true), ("scroll_wishlist_romance100", 100, true)] {
            for _ in 0..<3 {
                let a = perfApp(label, intensity: intensity, extra: ["-duoPerfFrames", "10", "-duoPerfFramesDelay", "6"])
                a.launch()
                sleep(2)
                if wishlist { a.tabBars.buttons["Wishlist"].tap() } else { tapChip("Зима", in: a) }
                sleep(3)
                for _ in 0..<4 { a.swipeUp(velocity: .fast) }
                for _ in 0..<3 { a.swipeDown(velocity: .fast) }
                sleep(6)
                a.terminate()
            }
        }
    }
}

/// Safari → Share → Duo in the simulator, with the share test build installed (CI step "Share extension end to
/// end"). Informational: a simulator does not prove that SideStore signs the extension correctly on a phone.
final class ShareExtensionTests: DuoUITestCase {

    override func setUpWithError() throws {
        guard ProcessInfo.processInfo.environment["DUO_SHARE_E2E"] == "1" else {
            throw XCTSkip("runs only against the share test build")
        }
        continueAfterFailure = false
    }

    private func note(_ line: String) {
        guard let dir = ProcessInfo.processInfo.environment["DUO_SHOT_DIR"], !dir.isEmpty else { return }
        let url = URL(fileURLWithPath: dir).appendingPathComponent("share-e2e.txt")
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let old = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        try? (old + line + "\n").write(to: url, atomically: true, encoding: .utf8)
    }

    private func tapFirst(_ app: XCUIApplication, labels: [String], timeout: TimeInterval = 5) -> Bool {
        for label in labels {
            let e = app.buttons.matching(NSPredicate(format: "identifier == %@ OR label == %@", label, label)).firstMatch
            if e.waitForExistence(timeout: timeout) { e.tap(); return true }
        }
        return false
    }

    func testSafariShareSavesIntoDuo() throws {
        // Empty Duo, then leave it.
        launch(["-duoOffline"])
        app.terminate()

        let safari = XCUIApplication(bundleIdentifier: "com.apple.mobilesafari")
        safari.open(URL(string: "https://www.youtube.com/shorts/xCSifKKaw2M")!)
        XCTAssertTrue(safari.wait(for: .runningForeground, timeout: 30), "Safari did not open")
        sleep(6)
        shot("90-share-safari", app: safari)

        // Safari 26+: Share sits in the page menu (≡ at the left of the address field).
        var opened = tapFirst(safari, labels: ["ShareButton", "Share", "Поделиться"], timeout: 3)
        if !opened {
            var menuOpened = tapFirst(safari, labels: ["PageFormatMenuButton", "Page Menu", "Меню страницы", "MoreButton", "More", "Ещё"], timeout: 3)
            if !menuOpened {
                // Fallback: the small button at the left inside the address bar at the bottom.
                let frame = safari.windows.firstMatch.frame
                let candidates = safari.buttons.allElementsBoundByIndex.filter {
                    $0.frame.midY > frame.height * 0.85 && $0.frame.midX > frame.width * 0.2 && $0.frame.midX < frame.width * 0.45
                }
                note("bottom buttons: \(safari.buttons.allElementsBoundByIndex.filter { $0.frame.midY > frame.height * 0.85 }.map { "\($0.identifier)|\($0.label)" })")
                if let b = candidates.first { b.tap(); menuOpened = true }
            }
            sleep(1)
            shot("90b-share-page-menu", app: safari)
            if menuOpened { opened = tapFirst(safari, labels: ["ShareButton", "Share", "Поделиться", "Share…", "Поделиться…"], timeout: 5) }
        }
        note("share sheet opened: \(opened)")
        XCTAssertTrue(opened, "could not open Safari's share sheet")
        sleep(2)
        shot("91-share-sheet", app: safari)

        let duo = safari.descendants(matching: .any).matching(NSPredicate(format: "label == 'Duo'")).firstMatch
        let found = duo.waitForExistence(timeout: 10)
        note("Duo in the share sheet: \(found)")
        XCTAssertTrue(found, "Duo is not listed in the share sheet")
        duo.tap()
        sleep(2)
        shot("92-share-extension-card", app: safari)
        let saved = safari.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Сохранено в Duo'")).firstMatch.waitForExistence(timeout: 5)
        note("extension card says saved: \(saved)")

        // Open Duo: the link is imported from the shared inbox.
        launch(["-duoOffline"], reset: false)
        let card = waitFor(el("trend-card"), "trend saved through the Share extension", timeout: 20)
        note("trend in Duo after the share: \(card.exists)")
        shot("93-share-imported", app: app)

        // The diagnostics screen sees the embedded extension and its last run.
        el("settings-button").tap()
        app.swipeUp()
        waitFor(el("share-diagnostics"), "diagnostics entry").tap()
        let verdict = waitFor(el("share-diag-verdict"), "diagnostics verdict")
        note("diagnostics verdict: \(verdict.label)")
        shot("94-share-diagnostics", app: app)
        app.swipeUp()
        shot("95-share-diagnostics-more", app: app)
        XCTAssertTrue(verdict.label.contains("запускалось"), "diagnostics did not see the extension run: \(verdict.label)")
    }
}
