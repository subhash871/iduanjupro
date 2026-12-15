import XCTest

/// Native, clearly labelled sparse-data fixture: no made-up missing rating or heat fields.
final class DetailLayoutUITests: XCTestCase {
    func testSparseMetricsAndScrolledLayout() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchEnvironment = ["STV_ROUTE": "detail:ui-detail-sparse"]
        app.launch()
        let stats = app.descendants(matching: .any)["detail.stats"].firstMatch
        XCTAssertTrue(stats.waitForExistence(timeout: 10))
        XCTAssertLessThanOrEqual(stats.frame.height, 64, "Sparse metric card must never expand vertically")
        XCTAssertTrue(app.staticTexts["40.3 万"].exists)
        XCTAssertFalse(app.staticTexts["观众评分"].exists)
        XCTAssertFalse(app.staticTexts["全网热度"].exists)
        app.buttons["31-48"].firstMatch.tap()
        app.swipeUp()
        sleep(2)
        let bar = app.descendants(matching: .any)["detail.playbar"].firstMatch
        XCTAssertTrue(bar.waitForExistence(timeout: 4))
        let att = XCTAttachment(screenshot: app.screenshot()); att.name = "detail-scrolled-native"; att.lifetime = .keepAlways; add(att)
        print("DETAIL_SCROLLED_READY"); sleep(5)
    }

    func testDetailSwipeBackDoesNotCrashAndRestoresTabBar() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchEnvironment["STV_HERO_STILL"] = "1"
        app.launch()
        let card = app.descendants(matching: .any)["home.card"].firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 25), "home card did not load")
        let home = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'home.page.'")).firstMatch
        if home.exists { home.swipeUp() }
        Thread.sleep(forTimeInterval: 0.8)

        func openFirstVisibleCard() {
            let target = app.descendants(matching: .any).matching(identifier: "home.card").allElementsBoundByIndex
                .first { $0.frame.minY > 120 && $0.frame.maxY < app.frame.height - 110 } ?? card
            app.coordinate(withNormalizedOffset: .zero)
                .withOffset(CGVector(dx: target.frame.midX, dy: target.frame.midY)).tap()
            XCTAssertTrue(app.descendants(matching: .any)["screen.detail"].firstMatch.waitForExistence(timeout: 10), "detail did not open")
            Thread.sleep(forTimeInterval: 0.8)
        }

        let win = app.windows.firstMatch

        // 1. Edge swipe right back from detail -> home (no crash, tab bar restored)
        openFirstVisibleCard()
        win.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: 0.5))
            .press(forDuration: 0.05, thenDragTo: win.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.5)))
        Thread.sleep(forTimeInterval: 1.0)
        XCTAssertEqual(app.state, .runningForeground, "app crashed after edge swipe back")
        XCTAssertTrue(home.waitForExistence(timeout: 8), "did not return to home after edge swipe")
        XCTAssertTrue(app.descendants(matching: .any)["tab.0"].firstMatch.isHittable, "bottom tab bar did not restore after edge swipe")

        // 2. Cancelled swipe right stays on detail, then full swipe returns cleanly
        openFirstVisibleCard()
        win.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: 0.5))
            .press(forDuration: 0.05, thenDragTo: win.coordinate(withNormalizedOffset: CGVector(dx: 0.14, dy: 0.5)))
        Thread.sleep(forTimeInterval: 0.8)
        XCTAssertEqual(app.state, .runningForeground, "app crashed after cancelled swipe")
        XCTAssertTrue(app.descendants(matching: .any)["screen.detail"].firstMatch.exists, "cancelled swipe should stay on detail")

        win.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: 0.5))
            .press(forDuration: 0.05, thenDragTo: win.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.5)))
        Thread.sleep(forTimeInterval: 1.0)
        XCTAssertEqual(app.state, .runningForeground, "app crashed after second swipe back")
        XCTAssertTrue(home.waitForExistence(timeout: 8), "did not return to home after second swipe")
        XCTAssertTrue(app.descendants(matching: .any)["tab.0"].firstMatch.isHittable, "bottom tab bar did not restore after second swipe")

        // 3. Back button pop also works cleanly without crashing
        openFirstVisibleCard()
        let backBtn = app.descendants(matching: .any)["nav.back"].firstMatch
        XCTAssertTrue(backBtn.waitForExistence(timeout: 5), "nav.back missing")
        backBtn.tap()
        Thread.sleep(forTimeInterval: 1.0)
        XCTAssertEqual(app.state, .runningForeground, "app crashed after back button tap")
        XCTAssertTrue(home.waitForExistence(timeout: 8), "did not return to home after back tap")
        XCTAssertTrue(app.descendants(matching: .any)["tab.0"].firstMatch.isHittable, "bottom tab bar did not restore after back tap")
    }
}
