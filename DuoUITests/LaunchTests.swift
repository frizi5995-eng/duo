import XCTest

/// End-to-end flows on the iOS Simulator. Everything except `LiveNetworkTests` runs with the app's network
/// switched off (`-duoOffline`), so these tests also prove that the core flows do not need a connection.
class DuoUITestCase: XCTestCase {
    var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
    }

    func launch(_ extra: [String] = [], reset: Bool = true, language: String = "ru", locale: String = "ru_RU") {
        app = XCUIApplication()
        app.launchArguments = ["-duoUITest", "-AppleLanguages", "(\(language))", "-AppleLocale", locale] + (reset ? ["-duoResetData"] : []) + extra
        // If the app's main thread ever stalls, it writes its call stack next to the screenshots.
        if let dir = ProcessInfo.processInfo.environment["DUO_SHOT_DIR"], !dir.isEmpty {
            app.launchEnvironment["DUO_DIAG_DIR"] = dir
        }
        app.launch()
        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 60), "tab bar did not appear — app failed to launch")
    }

    func el(_ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    @discardableResult
    func waitFor(_ element: XCUIElement, _ what: String, timeout: TimeInterval = 15) -> XCUIElement {
        XCTAssertTrue(element.waitForExistence(timeout: timeout), "\(what) did not appear")
        return element
    }

    func type(_ text: String, into id: String) {
        let field = waitFor(el(id), "field \(id)")
        field.tap()
        field.typeText(text)
    }

    func tab(_ title: String) {
        app.tabBars.buttons[title].tap()
    }

    func goBack() {
        app.navigationBars.buttons.element(boundBy: 0).tap()
    }

    /// Opens the quick-add sheet with "+", enters text and saves.
    func quickAdd(_ text: String, section: String? = nil) {
        el("add-button").tap()
        type(text, into: "quickadd-field")
        if let section { app.segmentedControls.buttons[section].firstMatch.tap() }
        waitFor(el("quickadd-save"), "save button").tap()
    }

    func staticText(containing text: String) -> XCUIElement {
        app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
    }

    /// Any element whose label contains the text. SwiftUI exposes a row either as a static text or as a button
    /// carrying the text, depending on how the row is built.
    func labeled(_ text: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
    }
}

final class TrendFlowTests: DuoUITestCase {

    func testSaveLinkDuplicatesEditCollectionsFiltersAndPersistence() {
        launch(["-duoOffline"])
        waitFor(app.staticTexts["Здесь будут тренды"], "empty state")
        shot("01-trends-empty", app: app)

        // 1. Save a TikTok link.
        el("add-button").tap()
        type("https://www.tiktok.com/@scout2015/video/6718335390845095173?is_from_webapp=1", into: "quickadd-field")
        waitFor(el("quickadd-detected"), "detected platform row")
        XCTAssertTrue(app.staticTexts["TikTok"].exists, "the link type was not recognised")
        shot("02-quick-add", app: app)
        el("quickadd-save").tap()
        waitFor(el("trend-open-original"), "saved trend card")

        // 2. The same video through another link form must be caught as a duplicate.
        el("add-button").tap()
        type("https://m.tiktok.com/@scout2015/video/6718335390845095173?_r=1", into: "quickadd-field")
        el("quickadd-save").tap()
        waitFor(el("quickadd-duplicate"), "duplicate notice")
        shot("03-duplicate", app: app)
        app.buttons["Отмена"].tap()
        XCTAssertEqual(app.buttons.matching(identifier: "trend-open-original").count, 1, "duplicate created a second card")

        // 3. Detail: saved offline → marked as waiting for a connection, nothing invented.
        el("trend-card").tap()
        waitFor(el("trend-open-original-large"), "trend detail")
        XCTAssertTrue(labeled("Превью загрузится").exists, "offline item is not marked as pending")
        XCTAssertEqual(el("trend-title").label, "TikTok", "without metadata the title must be the platform name")

        // 4. Manual title.
        el("trend-menu").tap()
        app.buttons["Изменить"].tap()
        type("Sunset transition", into: "trend-edit-title")
        el("trend-edit-done").tap()
        XCTAssertEqual(waitFor(el("trend-title"), "title").label, "Sunset transition")

        // 5. Note, collection, filmed.
        type("Shoot in Amalfi", into: "trend-note")
        waitFor(el("keyboard-done"), "keyboard Done button").tap()
        app.swipeUp()
        waitFor(el("trend-collections"), "collections button").tap()
        type("Italy 2026", into: "collection-new-field")
        el("collection-new-add").tap()
        waitFor(labeled("Italy 2026"), "new collection row")
        el("collections-done").tap()
        waitFor(labeled("Italy 2026"), "collection tag on the trend")
        app.swipeUp()
        let filmed = waitFor(app.switches["trend-filmed"], "filmed switch")
        filmed.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        if (filmed.value as? String) != "1" { filmed.switches.firstMatch.tap() }
        XCTAssertEqual(filmed.value as? String, "1", "the «Мы это сняли» switch did not turn on")
        waitFor(labeled("Прикрепить наше фото"), "attach own media option")
        shot("04-trend-detail-filmed", app: app)

        // 6. Filters on the grid.
        goBack()
        waitFor(app.staticTexts["Sunset transition"], "card with the new title")
        app.buttons["Не снято"].tap()
        XCTAssertTrue(app.staticTexts["Ничего не найдено"].waitForExistence(timeout: 5), "filmed trend is still shown under «Не снято»")
        app.buttons["Снято"].tap()
        waitFor(app.staticTexts["Sunset transition"], "trend under «Снято»")
        app.buttons["Italy 2026"].tap()
        XCTAssertTrue(app.staticTexts["Sunset transition"].exists)
        shot("05-trends-filtered", app: app)

        // 7. Restart: data persists, and the app reopens on the last used section.
        tab("Идеи")
        waitFor(app.navigationBars["Идеи"], "ideas section")
        app.terminate()
        launch(["-duoOffline"], reset: false)
        waitFor(app.navigationBars["Идеи"], "last used section after restart")
        tab("Тренды")
        waitFor(app.staticTexts["Sunset transition"], "trend after restart")
        el("trend-card").tap()
        waitFor(el("trend-open-original-large"), "trend detail after restart")
        XCTAssertTrue(labeled("Italy 2026").exists, "collection membership was lost on restart")
        shot("06-after-restart", app: app)
    }
}

final class WishlistFlowTests: DuoUITestCase {

    func testAddEditSwitchOwnerAndExportPreview() {
        launch(["-duoOffline", "-duoSeedDemo"])
        tab("Wishlist")
        waitFor(app.staticTexts["Кольцо с лунным камнем"], "seeded wish")
        shot("10-wishlist", app: app)

        // Add by name only.
        el("wish-add").tap()
        app.buttons["Ссылка или название"].tap()
        type("Test wish 123", into: "quickadd-field")
        waitFor(el("quickadd-save"), "save button").tap()
        waitFor(app.staticTexts["Test wish 123"], "new wish in the list")

        // Fill in a price on the detail screen.
        app.staticTexts["Test wish 123"].tap()
        type("49 EUR", into: "wish-price")
        shot("11-wish-detail", app: app)
        goBack()
        waitFor(app.staticTexts["49 EUR"], "price in the list")

        // Owner switch.
        app.segmentedControls.buttons["Мои"].firstMatch.tap()
        waitFor(app.staticTexts["Наушники"], "my wishes")
        XCTAssertFalse(app.staticTexts["Test wish 123"].exists)
        app.segmentedControls.buttons["Её"].firstMatch.tap()
        waitFor(app.staticTexts["Test wish 123"], "partner wishes")

        // Export: preview in all three formats; private note and status never appear.
        el("wish-export").tap()
        waitFor(el("export-preview"), "export preview")
        sleep(1)
        shot("12-export-image", app: app)
        app.segmentedControls.buttons["PDF"].firstMatch.tap()
        sleep(2)
        shot("13-export-pdf", app: app)
        app.segmentedControls.buttons["Текст"].firstMatch.tap()
        waitFor(staticText(containing: "1. "), "text preview")
        XCTAssertTrue(staticText(containing: "Её wishlist").exists)
        XCTAssertTrue(staticText(containing: "https://shop.example.com/item/1").exists, "text export has no link")
        XCTAssertFalse(staticText(containing: "Сюрприз на годовщину").exists, "the private note leaked into the export")
        shot("14-export-text", app: app)

        // The system share sheet opens from the preview.
        waitFor(el("export-share"), "share button").tap()
        let sheet = app.otherElements["ActivityListView"]
        let copy = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] %@ OR label CONTAINS[c] %@", "Скопировать", "Copy")).firstMatch
        XCTAssertTrue(sheet.waitForExistence(timeout: 15) || copy.waitForExistence(timeout: 5), "system share sheet did not open")
        shot("15-share-sheet", app: app)
    }
}

final class IdeasAndSettingsTests: DuoUITestCase {

    func testIdeasRandomDoneAndBackupExport() {
        launch(["-duoOffline", "-duoSeedDemo"])
        tab("Идеи")
        waitFor(app.staticTexts["Покататься на коньках"], "seeded idea")
        shot("20-ideas", app: app)

        // New idea from the keyboard.
        quickAdd("Test idea 123")
        waitFor(labeled("Test idea 123"), "new idea")

        // Random pick among ideas that are not done.
        el("idea-random").tap()
        let title = waitFor(el("random-idea-title"), "random idea")
        let first = title.label
        XCTAssertNotEqual(first, "Посмотреть «Римские каникулы»", "a finished idea was offered")
        shot("21-random-idea", app: app)
        el("random-another").tap()
        XCTAssertNotEqual(el("random-idea-title").label, first, "«Ещё одну» showed the same idea")
        app.buttons["Открыть"].tap()
        waitFor(el("idea-title"), "idea detail")
        goBack()

        // Mark the new idea as done: it leaves the default list and appears under «Сделано».
        // The newest idea is the first row.
        app.buttons.matching(identifier: "idea-done").firstMatch.tap()
        app.buttons["Сделано"].tap()
        waitFor(labeled("Римские каникулы"), "done ideas")
        XCTAssertTrue(labeled("Test idea 123").exists, "the idea marked as done is missing under «Сделано»")
        shot("22-ideas-done", app: app)

        // Settings and backup export.
        el("settings-button").tap()
        waitFor(el("backup-export"), "settings")
        shot("30-settings", app: app)
        el("backup-export").tap()
        let sheet = app.otherElements["ActivityListView"]
        let files = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] %@ OR label CONTAINS[c] %@", "Файлы", "Files")).firstMatch
        XCTAssertTrue(sheet.waitForExistence(timeout: 30) || files.waitForExistence(timeout: 5), "backup file was not offered for sharing")
        shot("31-backup-share", app: app)
    }
}

final class AppearanceTests: DuoUITestCase {

    private func tour(_ suffix: String) {
        waitFor(app.staticTexts["Переход на закате у моря"], "seeded trends")
        sleep(1)
        shot("40-trends-\(suffix)", app: app)
        app.staticTexts["Переход на закате у моря"].tap()
        waitFor(el("trend-open-original-large"), "trend detail")
        sleep(1)
        shot("41-trend-detail-\(suffix)", app: app)
        app.swipeUp()
        shot("42-trend-detail-bottom-\(suffix)", app: app)
        goBack()
        tab("Wishlist")
        waitFor(app.staticTexts["Кольцо с лунным камнем"], "wishlist")
        shot("43-wishlist-\(suffix)", app: app)
        tab("Идеи")
        waitFor(app.staticTexts["Покататься на коньках"], "ideas")
        shot("44-ideas-\(suffix)", app: app)
        el("settings-button").tap()
        waitFor(el("backup-export"), "settings")
        shot("45-settings-\(suffix)", app: app)
    }

    func testLightAppearance() {
        launch(["-duoOffline", "-duoSeedDemo", "-duoLight"])
        tour("light")
    }

    func testDarkAppearance() {
        launch(["-duoOffline", "-duoSeedDemo", "-duoDark"])
        tour("dark")
    }

    /// The second interface language: every visible label must come from en.lproj, not from the Russian keys.
    func testEnglishLocalization() {
        launch(["-duoOffline", "-duoSeedDemo"], language: "en", locale: "en_US")
        waitFor(app.navigationBars["Trends"], "English title of the trends section")
        XCTAssertTrue(app.buttons["To film"].exists && app.buttons["Filmed"].exists, "filter chips are not translated")
        shot("47-trends-en", app: app)
        tab("Wishlist")
        waitFor(app.segmentedControls.buttons["Mine"].firstMatch, "English owner switch")
        XCTAssertTrue(app.buttons["Wanted"].exists && app.buttons["Bought"].exists && app.buttons["Gifted"].exists)
        tab("Ideas")
        waitFor(app.navigationBars["Ideas"], "English title of the ideas section")
        XCTAssertTrue(app.buttons["To do"].exists)
        el("settings-button").tap()
        waitFor(app.navigationBars["Settings"], "English settings")
        XCTAssertTrue(labeled("Create a backup").exists && labeled("Restore from a backup").exists && labeled("Quick save").exists)
        shot("48-settings-en", app: app)
    }

    func testFastScrollingThroughALongGrid() {
        launch(["-duoOffline", "-duoSeedDemo", "-duoManyItems"])
        waitFor(el("trend-card"), "grid")
        for _ in 0..<6 { app.swipeUp(velocity: .fast) }
        for _ in 0..<3 { app.swipeDown(velocity: .fast) }
        XCTAssertEqual(app.state, .runningForeground, "the app did not survive fast scrolling")
        shot("46-long-grid", app: app)
    }
}

/// Collection themes (1.2): automatic theme from the name, the picker, a manual theme, the wishlist theme and the
/// themed detail screens — in light and dark mode, for the screenshot review.
final class ThemeTests: DuoUITestCase {

    private func themes(_ suffix: String) {
        waitFor(app.staticTexts["Переход на закате у моря"], "seeded trends")
        app.buttons["Зима"].tap()
        waitFor(app.staticTexts["Снежный ангел вдвоём"], "winter collection")
        sleep(1)
        shot("50-collection-winter-\(suffix)", app: app)
        app.staticTexts["Снежный ангел вдвоём"].tap()
        waitFor(el("trend-open-original-large"), "trend detail")
        sleep(1)
        shot("51-trend-detail-winter-\(suffix)", app: app)
        goBack()
        app.buttons["Зима"].tap()

        // Manual theme for «Италия 2026» through the chip's menu.
        app.buttons["Италия 2026"].press(forDuration: 1.2)
        waitFor(app.buttons["Тема"], "theme menu item").tap()
        waitFor(el("theme-neutral"), "theme picker")
        sleep(1)
        shot("52-theme-picker-\(suffix)", app: app)
        // The picker opens at half height; the last themes are below.
        for _ in 0..<3 where !el("theme-autumn").isHittable {
            el("theme-neutral").exists ? el("theme-neutral").swipeUp() : app.swipeUp()
            sleep(1)
        }
        waitFor(el("theme-autumn"), "autumn theme in the picker").tap()
        app.buttons["Италия 2026"].tap()
        waitFor(app.staticTexts["Паста по рецепту из Рима"], "italy collection")
        sleep(1)
        shot("53-collection-autumn-\(suffix)", app: app)

        // Wishlist: soft romance theme by default; the detail screen shows what the shop states.
        tab("Wishlist")
        waitFor(app.staticTexts["Кольцо с лунным камнем"], "wishlist")
        shot("54-wishlist-romance-\(suffix)", app: app)
        app.staticTexts["Кольцо с лунным камнем"].tap()
        waitFor(el("wish-title"), "wish detail")
        app.swipeUp()
        waitFor(el("wish-refresh-price"), "shop details")
        XCTAssertTrue(labeled("Lumi").exists, "brand is not shown")
        XCTAssertTrue(el("wish-regular-price").exists, "the price before the discount is not shown")
        shot("55-wish-detail-shop-\(suffix)", app: app)
    }

    func testThemesLight() {
        launch(["-duoOffline", "-duoSeedDemo", "-duoLight"])
        themes("light")
    }

    func testThemesDark() {
        launch(["-duoOffline", "-duoSeedDemo", "-duoDark"])
        themes("dark")
    }
}

/// Real links, real network. Runs only when CI passes DUO_LIVE_NETWORK=1; results are written next to the screenshots.
final class LiveNetworkTests: DuoUITestCase {

    func testRealLinksGetPreviews() throws {
        guard ProcessInfo.processInfo.environment["DUO_LIVE_NETWORK"] == "1" else {
            throw XCTSkip("live network checks are switched off for this run")
        }
        launch()
        let links: [(String, String)] = [
            ("YouTube", "https://www.youtube.com/shorts/xCSifKKaw2M?feature=share"),
            ("Pinterest", "https://www.pinterest.com/pin/858146903966145189/"),
            ("Instagram", "https://www.instagram.com/reel/DHbVbT4Jx0c/?igsh=abc"),
            ("TikTok", "https://www.tiktok.com/@tiktok/video/7710348513128828191"),
        ]
        var report: [String] = []
        var withPreview = 0
        let cards = app.descendants(matching: .any).matching(identifier: "trend-card")
        let covered = cards.matching(NSPredicate(format: "value == %@", "cover"))
        for (index, link) in links.enumerated() {
            quickAdd(link.1)
            XCTAssertTrue(cards.firstMatch.waitForExistence(timeout: 15), "\(link.0): card was not created")
            XCTAssertEqual(app.buttons.matching(identifier: "trend-open-original").count, index + 1)
            // Give the preview up to 45 s to arrive: one more card must get its cover.
            let deadline = Date().addingTimeInterval(45)
            var cover = false
            while Date() < deadline {
                if covered.count >= withPreview + 1 { cover = true; break }
                sleep(2)
            }
            if cover { withPreview += 1 }
            report.append("\(link.0): cover=\(cover ? "yes" : "NO")")
        }
        sleep(2)
        let titles = cards.allElementsBoundByIndex.map { $0.staticTexts.firstMatch.label }
        report.append("cards with a cover: \(withPreview) of \(links.count)")
        report.append("titles shown: " + titles.joined(separator: " | "))
        let untitled = titles.filter { ["YouTube", "Pinterest", "Instagram", "TikTok", ""].contains($0) }
        report.append("cards still showing only the platform name: \(untitled.count)")
        shot("50-live-previews", app: app)

        // Opening the original leaves Duo for the browser (or the platform's app).
        el("trend-card").tap()
        waitFor(el("trend-open-original-large"), "trend detail")
        shot("51-live-detail", app: app)
        el("trend-open-original-large").tap()
        let safari = XCUIApplication(bundleIdentifier: "com.apple.mobilesafari")
        let opened = safari.wait(for: .runningForeground, timeout: 20)
        report.append("open original → Safari in foreground: \(opened ? "yes" : "NO")")
        app.activate()

        if let dir = ProcessInfo.processInfo.environment["DUO_SHOT_DIR"], !dir.isEmpty {
            try? report.joined(separator: "\n").write(toFile: dir + "/live-network.txt", atomically: true, encoding: .utf8)
        }
        let attachment = XCTAttachment(string: report.joined(separator: "\n"))
        attachment.name = "live-network"
        attachment.lifetime = .keepAlways
        add(attachment)
        XCTAssertGreaterThan(withPreview, 0, "no platform returned a preview:\n" + report.joined(separator: "\n"))
        XCTAssertTrue(opened, "the original did not open in the browser")
    }
}
