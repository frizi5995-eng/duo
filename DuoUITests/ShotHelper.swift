import XCTest

extension XCTestCase {
    /// Saves a screenshot twice: as a test attachment (kept in the result bundle) and, when CI passes
    /// DUO_SHOT_DIR, as a plain PNG file so it can be reviewed without Xcode.
    func shot(_ name: String, app: XCUIApplication) {
        let screenshot = app.windows.firstMatch.exists ? XCUIScreen.main.screenshot() : app.screenshot()
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        if let dir = ProcessInfo.processInfo.environment["DUO_SHOT_DIR"], !dir.isEmpty {
            let url = URL(fileURLWithPath: dir).appendingPathComponent(name + ".png")
            try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
            try? screenshot.pngRepresentation.write(to: url)
        }
    }
}
