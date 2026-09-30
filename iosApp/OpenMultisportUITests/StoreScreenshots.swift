import XCTest

/// Captures the App Store screenshots from inside the simulator, one language
/// per app launch. Not a test of the app: a camera that knows where the tabs
/// are. Driven by two environment variables (prefixed TEST_RUNNER_ on the
/// xcodebuild command line):
///
///   OM_LANGS      comma-separated language codes, default "en"
///   OM_SHOT_DIR   directory to write <lang>/<screen>.png into
///   OM_DEVICE_MODE  "generate" (default; the demo card set up on this simulator)
///                   or "copy" (impersonate the demo's registered device)
///
/// The demo provider is forced through launch arguments, so nothing here can
/// touch a real account. See docs/STORE-LISTING.md for the capture recipe.
final class StoreScreenshots: XCTestCase {

    private var env: [String: String] { ProcessInfo.processInfo.environment }

    override func setUpWithError() throws {
        continueAfterFailure = true
    }

    private func demoApp(language: String) -> XCUIApplication {
        let locales = ["en": "en_US", "cs": "cs_CZ", "sk": "sk_SK", "bg": "bg_BG", "hr": "hr_HR", "tr": "tr_TR"]
        let app = XCUIApplication()
        app.launchArguments = [
            "-AppleLanguages", "(\(language))",
            "-AppleLocale", locales[language] ?? language,
            "-provider", "demo",
            "-region", "cz",
            "-loginDeviceMode", env["OM_DEVICE_MODE"] ?? "generate",
            "-developerMode", "0",
            "-reviewMode", "0",
        ]
        return app
    }

    private func settle(_ seconds: TimeInterval) {
        RunLoop.current.run(until: Date().addingTimeInterval(seconds))
    }

    private func save(_ name: String) {
        let shot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: shot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        guard let dir = env["OM_SHOT_DIR"] else { return }
        let url = URL(fileURLWithPath: dir).appendingPathComponent(name)
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try shot.pngRepresentation.write(to: url)
        } catch {
            XCTFail("could not write \(url.path): \(error)")
        }
    }

    /// System prompts (notifications, most likely) sit in SpringBoard, not in
    /// the app. Take the rightmost button, which is the permissive one.
    private func dismissSystemAlerts() {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let alert = springboard.alerts.firstMatch
        guard alert.waitForExistence(timeout: 1.5) else { return }
        let buttons = alert.buttons
        if buttons.count > 0 { buttons.element(boundBy: buttons.count - 1).tap() }
        settle(1)
    }

    /// The iOS 26 tab bar answers `buttons` inconsistently once a tab other
    /// than the first is selected, so tabs are hit by position: three equal
    /// slots across the bar. Reads the label back for the log.
    private func selectTab(_ app: XCUIApplication, _ index: Int) {
        let bar = app.tabBars.firstMatch
        XCTAssertTrue(bar.waitForExistence(timeout: 5), "no tab bar")
        let labels = bar.buttons.allElementsBoundByIndex.map(\.label)
        let button = bar.buttons.element(boundBy: index)
        if labels.count >= 3, button.exists, button.isHittable {
            button.tap()
        } else {
            bar.coordinate(withNormalizedOffset: CGVector(dx: (Double(index) + 0.5) / 3.0, dy: 0.5)).tap()
        }
        settle(2)
        let after = bar.buttons.allElementsBoundByIndex.map { "\($0.label)\($0.isSelected ? "*" : "")" }
        NSLog("StoreScreenshots: tab \(index) of \(labels) -> \(after)")
        if index < after.count, !after[index].hasSuffix("*") {
            bar.coordinate(withNormalizedOffset: CGVector(dx: (Double(index) + 0.5) / 3.0, dy: 0.5)).tap()
            settle(2)
        }
    }

    func testPhoneScreens() {
        let languages = (env["OM_LANGS"] ?? "en").split(separator: ",").map(String.init)
        for language in languages {
            let app = demoApp(language: language)
            app.launch()
            settle(3)
            dismissSystemAlerts()

            // A previous run may have left the card on a watch: the panel then
            // offers one button, which brings it back - behind a confirmation
            // sheet whose primary button carries the same word. Once the sheet
            // is up the panel's button is covered, so the hittable match is
            // the sheet's.
            let reclaim = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'iPhone'"))
            if reclaim.firstMatch.exists {
                reclaim.firstMatch.tap()
                settle(2)
                let candidates = reclaim.allElementsBoundByIndex
                NSLog("StoreScreenshots: reclaim candidates \(candidates.map { "\($0.label)\($0.isHittable ? "*" : "")" })")
                if let confirm = candidates.last(where: { $0.isHittable }) {
                    confirm.tap()
                }
                settle(4)
                // The watch's acknowledgement arrives as one more sheet, with
                // a localized "Done". The card's whereabouts are persisted, so
                // a relaunch starts clean instead of guessing that label.
                app.terminate()
                app.launch()
                settle(3)
                dismissSystemAlerts()
            }
            settle(1)
            save("\(language)/card.png")

            selectTab(app, 1)
            dismissSystemAlerts()
            save("\(language)/alerts.png")

            selectTab(app, 2)
            dismissSystemAlerts()
            save("\(language)/settings.png")

            selectTab(app, 0)
            app.terminate()
        }
    }

    /// Hands the demo card to the paired watch, so the watch can be captured
    /// afterwards with `xcrun simctl io <watch> screenshot`.
    func testHandCardToWatch() {
        let app = demoApp(language: "en")
        app.launch()
        settle(3)
        dismissSystemAlerts()
        let transfer = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'Watch'")).firstMatch
        XCTAssertTrue(transfer.waitForExistence(timeout: 5), "no transfer control on the card screen")
        transfer.tap()
        settle(3)
        // A confirmation sheet, if the app shows one, has the same verb.
        let confirm = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'Transfer'")).firstMatch
        if confirm.exists { confirm.tap() }
        settle(10)
        save("en/card-on-watch.png")
    }
}
