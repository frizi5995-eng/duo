import XCTest

/// Runs in CI right after the previous release was installed on the simulator and filled with its sample data,
/// and this build was installed over it (exactly what SideStore does on an update). Checks that nothing was lost.
final class UpgradeTests: DuoUITestCase {

    func testDataFromThePreviousVersionSurvivesTheUpdate() throws {
        guard ProcessInfo.processInfo.environment["DUO_UPGRADE_CHECK"] == "1" else {
            throw XCTSkip("runs only in the CI upgrade step, after the previous version was installed and filled")
        }
        // No reset, no sample data: only what the previous version saved.
        launch(["-duoOffline"], reset: false)

        // Trends, their covers (files in the media folder), notes and collections.
        waitFor(labeled("Переход на закате у моря"), "trend saved by the previous version", timeout: 30)
        XCTAssertTrue(labeled("Танец на кухне под старую песню").exists)
        let covered = app.descendants(matching: .any).matching(identifier: "trend-card")
            .matching(NSPredicate(format: "value == %@", "cover"))
        XCTAssertGreaterThanOrEqual(covered.count, 2, "covers saved by the previous version are missing")
        XCTAssertTrue(labeled("Италия 2026").exists, "collection lost")
        shot("60-upgrade-trends", app: app)

        labeled("Переход на закате у моря").tap()
        waitFor(el("trend-open-original-large"), "trend detail")
        shot("61-upgrade-trend-detail", app: app)
        // The note is the value of an editable text field, not a label.
        let note = waitFor(el("trend-note"), "note field")
        XCTAssertEqual(note.value as? String, "Снять в Амальфи на второй день", "private note lost")
        XCTAssertTrue(labeled("Обязательно снять").exists, "second collection of the trend lost")
        goBack()

        // Wishlist with photos, prices and statuses.
        tab("Wishlist")
        waitFor(labeled("Кольцо с лунным камнем"), "wish saved by the previous version")
        XCTAssertTrue(labeled("129 €").exists, "price lost")
        XCTAssertTrue(labeled("Шарф из кашемира").exists)
        shot("62-upgrade-wishlist", app: app)

        // Ideas, including the finished one.
        tab("Идеи")
        waitFor(labeled("Покататься на коньках"), "idea saved by the previous version")
        app.buttons["Сделано"].tap()
        waitFor(labeled("Римские каникулы"), "finished idea")

        // The new version copied the database before opening it.
        el("settings-button").tap()
        waitFor(el("backup-export"), "settings")
        app.swipeUp()
        waitFor(el("store-snapshot"), "automatic database copy made before the update")
        shot("63-upgrade-settings", app: app)
    }
}

final class PartnerNameTests: DuoUITestCase {

    /// The partner's name is not in the code: it is typed once in Settings and then labels her wishlist.
    func testPartnerNameFromSettingsLabelsTheWishlist() {
        launch(["-duoOffline", "-duoSeedDemo"])
        tab("Wishlist")
        waitFor(app.segmentedControls.buttons["Её"].firstMatch, "default label of the partner's wishlist")
        el("settings-button").tap()
        type("Кейт", into: "partner-name")
        el("settings-done").tap()
        waitFor(app.segmentedControls.buttons["Кейт"].firstMatch, "wishlist tab renamed from Settings")
        el("wish-export").tap()
        app.segmentedControls.buttons["Текст"].firstMatch.tap()
        waitFor(labeled("Wishlist: Кейт"), "export heading with the name")
        shot("49-partner-name", app: app)
    }
}
