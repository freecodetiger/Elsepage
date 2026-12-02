import XCTest

/// Selection and removal on the collapsed shelf.
///
/// Grid covers no longer carry a context menu — their long press belongs to
/// drag-to-reorder and drag-to-delete (see `LibraryReorderUITests`). The
/// collapsed shelf keeps its menu so a single book can still be removed.
final class LibraryInteractionUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-onboarding.hasCompleted", "YES", "-seed-library"]
        app.launch()
        XCTAssertTrue(app.buttons["书架"].waitForExistence(timeout: 60), "书架没有出现")
    }

    func testCurrentBookContextMenuOffersRemoval() throws {
        let book = app.buttons["library.shelf.center"]
        guard book.waitForExistence(timeout: 10) else {
            throw XCTSkip("书架没有书")
        }

        book.press(forDuration: 1.0)
        let remove = app.buttons["从书架移除"]
        XCTAssertTrue(remove.waitForExistence(timeout: 5), "长按当前书没有出现“从书架移除”")
        XCTAssertFalse(app.webViews.firstMatch.exists, "长按把书打开了，而不是打开菜单")
    }

    func testShelfSwipeSelectsABookWithoutOpeningIt() throws {
        let center = app.buttons["library.shelf.center"]
        guard center.waitForExistence(timeout: 10), app.buttons["全部书籍"].exists else {
            throw XCTSkip("测试书架需要多本书")
        }

        let initialLabel = center.label
        center.swipeLeft(velocity: .slow)

        let changedBook = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == true AND label != %@", initialLabel),
            object: center
        )
        wait(for: [changedBook], timeout: 5)
        XCTAssertFalse(app.webViews.firstMatch.exists, "横滑应选中书，抬手时不进入阅读器")

        center.tap()
        XCTAssertTrue(app.webViews.firstMatch.waitForExistence(timeout: 10), "点选中的封面应打开阅读器")
    }

    func testCollapsedShelfReturnsToTheSameHeightAfterPullAndGridRoundTrip() {
        let center = app.buttons["library.shelf.center"]
        let search = app.buttons["搜索"]
        let expand = app.buttons["全部书籍"]
        XCTAssertTrue(center.waitForExistence(timeout: 10))
        XCTAssertTrue(search.exists)
        XCTAssertTrue(expand.waitForExistence(timeout: 10))
        XCTAssertTrue(expand.isHittable)

        let restingY = center.frame.minY
        XCTAssertLessThan(restingY - search.frame.maxY, 96, "折叠书架上方有异常留白")

        center.swipeDown(velocity: .slow)
        XCTAssertEqual(center.frame.minY, restingY, accuracy: 4, "松手后书架应回到原位")

        expand.tap()
        let back = app.buttons["返回书架顶部"]
        XCTAssertTrue(back.waitForExistence(timeout: 5))
        XCTAssertTrue(back.isHittable)
        XCTAssertLessThan(center.frame.minY, restingY - 40, "全部书籍应向下滚动页面")
        back.tap()
        XCTAssertTrue(center.waitForExistence(timeout: 5))
        XCTAssertEqual(center.frame.minY, restingY, accuracy: 4, "收拢应恢复折叠书架的位置")
        XCTAssertTrue(expand.isHittable)
    }

    func testShortVerticalDragMovesShelfAndGridTogether() {
        let center = app.buttons["library.shelf.center"]
        XCTAssertTrue(center.waitForExistence(timeout: 10))
        let back = app.buttons["返回书架顶部"]
        XCTAssertTrue(back.waitForExistence(timeout: 10))
        let shelfY = center.frame.midY
        let gridY = back.frame.midY
        XCTAssertGreaterThan(gridY, shelfY, "网格应排在横向书架下方")

        let cover = center.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        cover.press(forDuration: 0.02, thenDragTo: cover.withOffset(CGVector(dx: 0, dy: -72)),
                    withVelocity: .slow, thenHoldForDuration: 0.2)

        XCTAssertTrue(center.isHittable, "短拖后应停在同时可见的中间位置")
        XCTAssertTrue(back.isHittable)
        let offset = shelfY - center.frame.midY
        XCTAssertGreaterThan(offset, 24, "短拖应立即滚动页面")
        XCTAssertLessThan(offset, 108, "短拖不应直接跳到网格")
        XCTAssertEqual(gridY - back.frame.midY, offset, accuracy: 3, "两个区段应以相同距离滚动")

        let page = app.scrollViews["library.shelf.vertical"]
        let middle = page.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        middle.press(forDuration: 0.02, thenDragTo: middle.withOffset(CGVector(dx: 0, dy: offset + 20)),
                     withVelocity: .slow, thenHoldForDuration: 0.2)
        XCTAssertEqual(center.frame.midY, shelfY, accuracy: 4, "向下拖应沿同一页面返回书架")
    }
}
