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
        let collapse = app.buttons["收拢书架"]
        XCTAssertTrue(collapse.waitForExistence(timeout: 5))
        collapse.tap()
        XCTAssertTrue(center.waitForExistence(timeout: 5))
        XCTAssertEqual(center.frame.minY, restingY, accuracy: 4, "收拢应恢复折叠书架的位置")
        XCTAssertTrue(expand.isHittable)
    }

    func testShortVerticalSwipeExpandsAndCollapsesTheShelf() {
        let center = app.buttons["library.shelf.center"]
        XCTAssertTrue(center.waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["全部书籍"].waitForExistence(timeout: 10))
        let cover = center.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        cover.press(forDuration: 0.02, thenDragTo: cover.withOffset(CGVector(dx: 0, dy: -72)),
                    withVelocity: .fast, thenHoldForDuration: 0)

        let collapse = app.buttons["收拢书架"]
        XCTAssertTrue(collapse.waitForExistence(timeout: 5), "短上滑应展开网格")
        let gridTop = collapse.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        gridTop.press(forDuration: 0.02, thenDragTo: gridTop.withOffset(CGVector(dx: 0, dy: 72)),
                      withVelocity: .fast, thenHoldForDuration: 0)
        XCTAssertTrue(center.waitForExistence(timeout: 5), "网格顶部短下拉应恢复书架")
    }
}
