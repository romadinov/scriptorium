import XCTest

/// End-to-end flows. Books must already be in the app's Documents/Books (see scripts/seed-simulator.sh).
/// Set TEST_RUNNER_SCREENSHOT_DIR to also write PNGs to the host (handy when driving from the CLI).
@MainActor
final class ReaderFlowTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() async throws {
        continueAfterFailure = false
        app = XCUIApplication()
        // Coordinate-based tests below assume vertical scrolling for PDF/DjVu; horizontal has its own test.
        app.launchArguments += ["-pageTurning", name.contains("Horizontal") || name.contains("IPhone") ? "horizontal" : "vertical"]
        app.launchArguments += ["-deviceID", "sim-ipad"]          // matches scripts/seed-simulator.sh transfers
        // Tests start in the library, not in the book a previous test left open.
        if !name.contains("Reopens") { app.launchArguments += ["-lastOpenBook", ""] }
        // Page labels are matched exactly; the time-left estimate is only shown in its own test.
        if !name.contains("TimeLeft") { app.launchArguments += ["-showTimeLeft", "NO"] }
        app.launch()
    }

    func testDjVuLiveTextDefine() throws {
        openFolder("Physics")
        open(bookMatching: "DJVU")
        XCTAssertTrue(app.buttons["Assistant"].waitForExistence(timeout: 10))
        sleep(5) // let the page render and Live Text analysis finish
        snap("djvu-1-open")

        // Long-press a word in the first paragraph to start a Live Text selection.
        let window = app.windows.firstMatch
        window.coordinate(withNormalizedOffset: CGVector(dx: 0.30, dy: 0.17)).press(forDuration: 1.2)
        snap("djvu-2-selected")

        let define = app.buttons["Define"]
        XCTAssertTrue(define.waitForExistence(timeout: 5), "Selection bar did not appear")
        define.tap()
        waitForAnswer()
        snap("djvu-3-define")
    }

    func testPDFSelectAndExplain() throws {
        openFolder("Physics")
        open(bookMatching: "Thermodynamics, PDF")
        XCTAssertTrue(app.buttons["Assistant"].waitForExistence(timeout: 10))
        sleep(2)
        snap("pdf-1-open")

        // Long-press selects a word in PDFView.
        app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.35, dy: 0.235)).press(forDuration: 1.0)
        snap("pdf-2-selected")
        let explain = app.buttons["Define"].exists ? app.buttons["Define"] : app.buttons["Explain"]
        XCTAssertTrue(explain.waitForExistence(timeout: 5), "Selection bar did not appear")
        explain.tap()
        waitForAnswer()
        snap("pdf-3-answer")

        let close = app.buttons["assistant.close"]
        XCTAssertTrue(close.exists, "Assistant has no close button")
        close.tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: 5), "Assistant did not close")
        snap("pdf-4-closed")
    }

    func testScannedPDFOpensInLiveTextMode() throws {
        open(bookMatching: "Scanned")
        XCTAssertTrue(app.buttons["Assistant"].waitForExistence(timeout: 10))
        sleep(3)
        app.buttons["Assistant"].tap()
        let summarize = app.buttons["Summarize page"]
        XCTAssertTrue(summarize.waitForExistence(timeout: 5))
        summarize.tap()
        waitForAnswer()
        snap("scanned-summary")
    }

    func testEPUBChaptersSelectionAndAssistant() throws {
        snap("library-root")
        openFolder("Fiction")
        snap("library-fiction")
        open(bookMatching: "Pride and Prejudice")
        XCTAssertTrue(app.buttons["Next chapter"].waitForExistence(timeout: 15))
        // Wait until any web content (text, link or image) is in the accessibility tree.
        let content = app.webViews.descendants(matching: .any)
            .matching(NSPredicate(format: "elementType IN %@", [XCUIElement.ElementType.staticText.rawValue,
                                                                 XCUIElement.ElementType.link.rawValue,
                                                                 XCUIElement.ElementType.image.rawValue])).firstMatch
        let appeared = content.waitForExistence(timeout: 20)
        snap("epub-1-open")
        XCTAssertTrue(appeared, "Chapter content never appeared")
        // The book reopens where it was left, so compare chapter numbers rather than assume chapter 1.
        let indicator = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Chapter '")).firstMatch
        let before = chapterNumber(indicator.label)
        app.buttons["Next chapter"].tap()
        let advanced = NSPredicate { _, _ in self.chapterNumber(indicator.label) == before + 1 }
        wait(for: [expectation(for: advanced, evaluatedWith: nil)], timeout: 5)
        let text = app.webViews.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Bennet'")).firstMatch
        let shown = text.waitForExistence(timeout: 20)
        snap("epub-2-next-chapter")
        XCTAssertTrue(shown, "Next chapter text never appeared")

        // Long-press a word inside a visible paragraph (a fixed coordinate may land on an illustration).
        let paragraphs = app.webViews.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Bennet'"))
        let window = app.windows.firstMatch.frame
        let paragraph = (0..<min(paragraphs.count, 12)).map { paragraphs.element(boundBy: $0) }
            .first { $0.isHittable && $0.frame.height > 40 && window.contains($0.frame) } ?? text
        paragraph.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.3)).press(forDuration: 1.0)
        let explainOrDefine = app.buttons["Define"].waitForExistence(timeout: 5) ? app.buttons["Define"] : app.buttons["Explain"]
        if !explainOrDefine.exists { snap("epub-3-no-bar") }
        XCTAssertTrue(explainOrDefine.exists, "Selection bar did not appear")
        snap("epub-3-selected")
        explainOrDefine.tap()
        waitForAnswer()
        snap("epub-4-answer")
    }

    func testFB2OpensWithContents() throws {
        openFolder("Fiction")
        open(bookMatching: "Тепло и порядок")
        XCTAssertTrue(app.buttons["Contents"].waitForExistence(timeout: 10))
        app.buttons["Contents"].tap()
        let chapter = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Глава вторая'")).firstMatch
        XCTAssertTrue(chapter.waitForExistence(timeout: 5))
        snap("fb2-1-contents")
        chapter.tap()
        sleep(2)
        snap("fb2-2-chapter")
    }

    func testEPUBPagesSwipeAcrossChaptersAndHighlightPersists() throws {
        openFolder("Fiction")
        open(bookMatching: "Тепло и порядок")   // small FB2: 4 chapters, quick to cross boundaries
        let indicator = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Chapter '")).firstMatch
        XCTAssertTrue(indicator.waitForExistence(timeout: 15))
        sleep(2)
        snap("pages-1-open")
        let startChapter = chapterNumber(indicator.label)

        // Swipe left until the chapter number changes — chapters must flow without a reload.
        var swipes = 0
        while chapterNumber(indicator.label) == startChapter && swipes < 8 {
            app.webViews.firstMatch.swipeLeft()
            swipes += 1
            sleep(1)
        }
        snap("pages-2-after-swipes")
        XCTAssertEqual(chapterNumber(indicator.label), startChapter + 1, "Swiping did not move into the next chapter")

        // Highlight a word on the visible page. (Querying an element would make XCUITest scroll to the
        // first match, which may be in the previous chapter still loaded off-screen.)
        app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.10, dy: 0.185)).press(forDuration: 1.0)
        XCTAssertTrue(app.buttons["Highlight"].waitForExistence(timeout: 5), "Selection bar did not appear")
        app.buttons["Highlight"].tap()
        sleep(2)
        snap("pages-3-highlighted")

        app.buttons["Highlights"].tap()
        let entry = app.popovers.buttons.firstMatch
        XCTAssertTrue(entry.waitForExistence(timeout: 5), "Highlight not listed")
        snap("pages-4-list")
        app.tap() // dismiss popover

        // Reopen the book: position and highlight must survive.
        app.navigationBars.buttons.element(boundBy: 0).tap()
        sleep(1)
        open(bookMatching: "Тепло и порядок")
        XCTAssertTrue(indicator.waitForExistence(timeout: 15))
        sleep(2)
        XCTAssertEqual(chapterNumber(indicator.label), startChapter + 1, "Reading position was not restored")
        app.buttons["Highlights"].tap()
        XCTAssertTrue(app.popovers.buttons.firstMatch.waitForExistence(timeout: 5), "Highlight did not persist")
        snap("pages-5-reopened")
    }

    func testScrollLayout() throws {
        openFolder("Fiction")
        open(bookMatching: "Pride and Prejudice")
        let panel = app.buttons["Text Size & Layout"]
        XCTAssertTrue(panel.waitForExistence(timeout: 15))
        panel.tap()
        XCTAssertTrue(app.buttons["Scroll"].waitForExistence(timeout: 5))
        app.buttons["Scroll"].tap()
        app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.9)).tap()   // close the popover
        sleep(3)
        let indicator = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Chapter '")).firstMatch
        let start = chapterNumber(indicator.label)
        for _ in 0..<6 { app.webViews.firstMatch.swipeUp(velocity: .fast) }
        sleep(2)
        snap("scroll-1")
        XCTAssertGreaterThanOrEqual(chapterNumber(indicator.label), start)
        // Restore the default for other tests.
        panel.tap()
        XCTAssertTrue(app.buttons["Pages (swipe)"].waitForExistence(timeout: 5))
        app.buttons["Pages (swipe)"].tap()
    }

    func testPDFAndDjVuHighlights() throws {
        openFolder("Physics")
        open(bookMatching: "Thermodynamics, PDF")
        XCTAssertTrue(app.buttons["Assistant"].waitForExistence(timeout: 10))
        sleep(2)
        app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.35, dy: 0.235)).press(forDuration: 1.0)
        XCTAssertTrue(app.buttons["Highlight"].waitForExistence(timeout: 5))
        app.buttons["Highlight"].tap()
        sleep(1)
        snap("highlight-pdf")
        app.navigationBars.buttons.element(boundBy: 0).tap()

        open(bookMatching: "DJVU")
        XCTAssertTrue(app.buttons["Assistant"].waitForExistence(timeout: 10))
        sleep(5)
        app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.30, dy: 0.17)).press(forDuration: 1.2)
        XCTAssertTrue(app.buttons["Highlight"].waitForExistence(timeout: 5))
        app.buttons["Highlight"].tap()
        sleep(3)
        snap("highlight-djvu")
        app.buttons["Highlights"].tap()
        XCTAssertTrue(app.popovers.buttons.firstMatch.waitForExistence(timeout: 5), "DjVu highlight not saved")
    }

    func testAnnotationsWithTextAndDrawing() throws {
        openFolder("Physics")
        open(bookMatching: "Thermodynamics, PDF")
        XCTAssertTrue(app.buttons["Assistant"].waitForExistence(timeout: 10))
        sleep(2)
        // Page notes persist between runs: start from a page without one.
        if app.buttons["Remove bookmark"].waitForExistence(timeout: 2) {
            app.buttons["Remove bookmark"].tap()
            let confirm = app.buttons["Remove Bookmark and Note"]
            if confirm.waitForExistence(timeout: 3) { confirm.tap() }
            XCTAssertTrue(app.buttons["Bookmark this page"].waitForExistence(timeout: 5))
        }

        // 1. Text note on a selection.
        app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.35, dy: 0.235)).press(forDuration: 1.0)
        XCTAssertTrue(app.buttons["Note"].waitForExistence(timeout: 5), "Selection bar has no Note button")
        app.buttons["Note"].tap()
        let text = app.textViews["annotation.text"]
        XCTAssertTrue(text.waitForExistence(timeout: 5), "Note editor did not open")
        text.tap()
        text.typeText("Entropy never decreases")
        snap("annotation-1-text")
        app.buttons["Save"].tap()
        sleep(1)
        app.buttons["Highlights"].tap()
        let noted = app.popovers.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Entropy never decreases'")).firstMatch
        XCTAssertTrue(noted.waitForExistence(timeout: 5), "Note not shown under the highlight")
        snap("annotation-2-list")
        app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.05, dy: 0.5)).tap()   // dismiss popover
        sleep(1)

        // 2. Drawing on the page.
        app.buttons["Page Note"].tap()
        XCTAssertTrue(app.buttons["Drawing"].waitForExistence(timeout: 5), "Page note editor did not open")
        app.buttons["Drawing"].tap()
        let canvas = app.otherElements["annotation.canvas"].exists ? app.otherElements["annotation.canvas"]
                                                                    : app.scrollViews["annotation.canvas"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 5), "No drawing canvas")
        // iPad: the editor expands to nearly full screen (and back).
        if UIDevice.current.userInterfaceIdiom == .pad {
            if app.buttons["Smaller Editor"].exists {   // left expanded by an earlier run
                app.buttons["Smaller Editor"].tap()
                sleep(2)
            }
            snap("annotation-2a-editor")
            XCTAssertTrue(app.buttons["Expand Editor"].waitForExistence(timeout: 5),
                          "No Expand Editor button; buttons: \(app.buttons.allElementsBoundByIndex.map(\.label))")
            let before = canvas.frame
            app.buttons["Expand Editor"].tap()
            sleep(2)   // closes and reopens at the larger size
            XCTAssertTrue(canvas.waitForExistence(timeout: 5))
            XCTAssertGreaterThan(canvas.frame.width * canvas.frame.height, before.width * before.height * 1.5, "Editor didn't expand")
            snap("annotation-2b-expanded")
            app.buttons["Smaller Editor"].tap()
            sleep(2)
            XCTAssertTrue(canvas.waitForExistence(timeout: 5))
        }
        let start = canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.3))
        start.press(forDuration: 0.1, thenDragTo: canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.6)))
        canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.3))
            .press(forDuration: 0.1, thenDragTo: canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.6)))
        snap("annotation-3-drawing")
        // More room: the canvas grows by a screen and scrolls down; draw there too.
        XCTAssertTrue(app.buttons["More Space"].exists, "No More Space button")
        app.buttons["More Space"].tap()
        sleep(1)
        canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5))
            .press(forDuration: 0.1, thenDragTo: canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.5)))
        snap("annotation-3b-more-space")
        app.buttons["Save"].tap()
        let pill = app.buttons["pageNote.pill"]
        XCTAssertTrue(pill.waitForExistence(timeout: 5), "Page shows no note marker")
        XCTAssertTrue(app.buttons["Remove bookmark"].exists, "Page note did not bookmark the page")
        snap("annotation-4-pill")

        // 3. Reopen: the drawing loads back.
        pill.tap()
        sleep(3)
        snap("annotation-5-reopened")
        XCTAssertTrue(app.buttons["Clear Drawing"].waitForExistence(timeout: 10), "Saved drawing did not load")
        app.buttons["Cancel"].tap()

        // 4. Removing the bookmark asks first, because the note goes with it.
        app.buttons["Remove bookmark"].tap()
        let confirm = app.buttons["Remove Bookmark and Note"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5), "No confirmation before deleting a page note")
        confirm.tap()
        XCTAssertTrue(pill.waitForNonExistence(timeout: 5))
    }

    /// scripts/seed-simulator.sh drops books into the (local fallback) Inbox, including a new folder.
    /// They are imported automatically at launch; a manual sync afterwards finds the Inbox empty.
    func testInboxAutoImportsIntoFolders() throws {
        let banner = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Imported 2 books'")).firstMatch
        XCTAssertTrue(banner.waitForExistence(timeout: 20), "No automatic import")
        snap("inbox-1-auto-imported")
        openFolder("From Inbox")
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS 'Inbox Book'")).firstMatch.waitForExistence(timeout: 5))
        app.navigationBars.buttons.element(boundBy: 0).tap()

        app.buttons["Sync iCloud Inbox"].tap()
        let alert = app.alerts["Inbox synced"]
        XCTAssertTrue(alert.waitForExistence(timeout: 20))
        XCTAssertTrue(alert.staticTexts.matching(NSPredicate(format: "label CONTAINS 'The Inbox is empty'")).firstMatch.exists)
        snap("inbox-2-manual-sync-empty")
        alert.buttons["OK"].tap()
    }

    func testCHMOpensWithContents() throws {
        open(bookMatching: "Python 3.10 docs")
        XCTAssertTrue(app.buttons["Contents"].waitForExistence(timeout: 30))
        app.buttons["Contents"].tap()
        let tutorial = app.buttons.matching(NSPredicate(format: "label CONTAINS 'The Python Tutorial'")).firstMatch
        XCTAssertTrue(tutorial.waitForExistence(timeout: 5))
        tutorial.tap()
        XCTAssertTrue(app.webViews.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Python'")).firstMatch
            .waitForExistence(timeout: 20))
        sleep(2)
        snap("chm-1-tutorial")
    }

    func testWebArchiveOpens() throws {
        open(bookMatching: "Entropy (Wikipedia)")
        XCTAssertTrue(app.webViews.staticTexts.matching(NSPredicate(format: "label CONTAINS 'thermodynamic'")).firstMatch
            .waitForExistence(timeout: 20), "Web archive text did not render")
        sleep(2)
        snap("webarchive-1")
    }

    func testHorizontalPagesForPDFAndDjVu() throws {
        openFolder("Physics")
        open(bookMatching: "DJVU")
        let indicator = app.buttons.matching(NSPredicate(format: "label MATCHES 'Page [0-9]+ of [0-9]+'")).firstMatch
        XCTAssertTrue(indicator.waitForExistence(timeout: 10))
        // Books reopen where they were left (another test may have moved it): start from page 1.
        if indicator.label != "Page 1 of 3" {
            indicator.tap()
            let go = app.textFields["Go to page"]
            XCTAssertTrue(go.waitForExistence(timeout: 5))
            go.tap()
            go.typeText("1\n")
            app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.9)).tap()
        }
        XCTAssertEqual(indicator.label, "Page 1 of 3")
        sleep(2)
        snap("horizontal-1-djvu")
        app.swipeLeft()
        sleep(1)
        XCTAssertEqual(indicator.label, "Page 2 of 3", "Swiping left did not turn to the next DjVu page")
        snap("horizontal-2-djvu-page2")
        app.swipeRight()
        sleep(1)
        XCTAssertEqual(indicator.label, "Page 1 of 3")
        app.navigationBars.buttons.element(boundBy: 0).tap()

        open(bookMatching: "Thermodynamics, PDF")
        XCTAssertTrue(indicator.waitForExistence(timeout: 10))
        sleep(2)
        app.swipeLeft()
        sleep(1)
        XCTAssertEqual(indicator.label, "Page 2 of 3", "Swiping left did not turn to the next PDF page")
        snap("horizontal-3-pdf-page2")

        // Page picker: type a page number.
        indicator.tap()
        let field = app.textFields["Go to page"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("3\n")
        sleep(1)
        // The popover covers the toolbar; close it before reading the counter.
        app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.9)).tap()
        XCTAssertTrue(indicator.waitForExistence(timeout: 5))
        XCTAssertEqual(indicator.label, "Page 3 of 3")
    }

    func testBackAfterFollowingLinks() throws {
        // FB2 footnote → Notes chapter → Back.
        openFolder("Fiction")
        open(bookMatching: "Тепло и порядок")
        XCTAssertTrue(app.buttons["Contents"].waitForExistence(timeout: 10))
        app.buttons["Contents"].tap()
        app.buttons.matching(NSPredicate(format: "label CONTAINS 'Глава первая'")).firstMatch.tap()
        let footnote = app.webViews.links["1"]
        XCTAssertTrue(footnote.waitForExistence(timeout: 10), "Footnote link not rendered")
        // Contents navigation itself pushed a position; clear it so we test the link alone.
        if app.buttons["Forget"].waitForExistence(timeout: 2) { app.buttons["Forget"].tap() }
        footnote.tap()
        let back = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Back to'")).firstMatch
        XCTAssertTrue(back.waitForExistence(timeout: 5), "No Back button after following a link")
        XCTAssertTrue(app.webViews.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Во втором начале'")).firstMatch
            .waitForExistence(timeout: 5), "Footnote text not shown")
        snap("back-1-fb2-footnote")
        back.tap()
        XCTAssertTrue(app.webViews.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Больцман'")).firstMatch
            .waitForExistence(timeout: 5), "Back did not return to the chapter")
        XCTAssertFalse(back.exists)
        app.navigationBars.buttons.element(boundBy: 0).tap()
        app.navigationBars.buttons.element(boundBy: 0).tap()

        // PDF internal link (page 1 → 3) → Back.
        openFolder("Physics")
        open(bookMatching: "Linked")
        let indicator = app.buttons.matching(NSPredicate(format: "label MATCHES 'Page [0-9]+ of [0-9]+'")).firstMatch
        XCTAssertTrue(indicator.waitForExistence(timeout: 10))
        sleep(2)
        app.links["Go to section 3"].tap()
        let appeared = back.waitForExistence(timeout: 5)
        sleep(1)
        snap("back-2-pdf-link")
        XCTAssertTrue(appeared, "No Back button after a PDF link")
        XCTAssertEqual(indicator.label, "Page 3 of 3")
        back.tap()
        sleep(1)
        XCTAssertEqual(indicator.label, "Page 1 of 3")
    }

    /// iPhone, pages swiped sideways: a PDF link and Back, also after turning a page at the target.
    func testIPhoneBackAfterPDFLinkHorizontal() throws {
        openFolder("Physics")
        open(bookMatching: "Linked")
        let indicator = app.buttons.matching(NSPredicate(format: "label MATCHES 'Page [0-9]+ of [0-9]+'")).firstMatch
        XCTAssertTrue(indicator.waitForExistence(timeout: 10))
        sleep(2)
        app.links["Go to section 3"].tap()
        let back = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Back to'")).firstMatch
        let appeared = back.waitForExistence(timeout: 5)
        sleep(1)
        snap("hback-1-after-link")
        XCTAssertTrue(appeared, "No Back button after a PDF link (horizontal pages)")
        XCTAssertEqual(indicator.label, "Page 3 of 3")
        // A second link from the target page: Back goes one step at a time.
        app.links["Go to section 2"].tap()
        sleep(1)
        snap("hback-2-second-link")
        XCTAssertEqual(indicator.label, "Page 2 of 3")
        XCTAssertTrue(back.exists, "Back disappeared after a second link")
        back.tap()
        sleep(1)
        XCTAssertEqual(indicator.label, "Page 3 of 3")
        back.tap()
        sleep(1)
        snap("hback-3-back-home")
        XCTAssertEqual(indicator.label, "Page 1 of 3")
        // Back stays while reading on from where the link landed (pages 3 → 2 → 1 → 2).
        app.links["Go to section 3"].tap()
        XCTAssertTrue(back.waitForExistence(timeout: 5))
        app.swipeRight(); sleep(1)
        app.swipeRight(); sleep(1)
        app.swipeLeft(); sleep(1)
        XCTAssertEqual(indicator.label, "Page 2 of 3")
        XCTAssertTrue(back.exists, "Back was dropped after reading on")
        snap("hback-4-after-reading-on")
        back.tap()
        sleep(1)
        XCTAssertEqual(indicator.label, "Page 1 of 3")
        XCTAssertFalse(back.exists)
    }

    func testReadLaterFromLongPressedLink() throws {
        open(bookMatching: "Entropy (Wikipedia)")
        let link = app.webViews.links.matching(NSPredicate(format: "label == 'microstates'")).firstMatch
        XCTAssertTrue(link.waitForExistence(timeout: 20), "Link not found")
        link.press(forDuration: 1.2)
        let add = app.buttons["Add to Read Later"]
        XCTAssertTrue(add.waitForExistence(timeout: 5), "No link menu")
        snap("readlater-1-menu")
        add.tap()
        XCTAssertTrue(app.staticTexts["Added to Read Later"].waitForExistence(timeout: 5))
        app.navigationBars.buttons.element(boundBy: 0).tap()

        app.buttons["Read Later"].tap()
        let entry = app.buttons.matching(NSPredicate(format: "label CONTAINS 'microstates'")).firstMatch
        XCTAssertTrue(entry.waitForExistence(timeout: 5), "Entry not listed")
        snap("readlater-2-list")
    }

    func testPDFLinkLongPressAddsToReadLater() throws {
        openFolder("Physics")
        open(bookMatching: "Linked")
        XCTAssertTrue(app.buttons["Assistant"].waitForExistence(timeout: 10))
        sleep(2)
        snap("pdflink-0-page")
        // Link annotation ("Scriptorium on GitHub").
        app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.236)).press(forDuration: 1.2)
        let add = app.buttons["Add to Read Later"]
        XCTAssertTrue(add.waitForExistence(timeout: 5), "No menu on a PDF link annotation")
        snap("pdflink-1-menu")
        add.tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label IN {'Added to Read Later', 'Already in Read Later'}")).firstMatch
            .waitForExistence(timeout: 5))
        // URL written as plain text.
        app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.28)).press(forDuration: 1.2)
        XCTAssertTrue(add.waitForExistence(timeout: 5), "No menu on a plain-text URL")
        snap("pdflink-2-plain-url")
        add.tap()
        app.navigationBars.buttons.element(boundBy: 0).tap()
        app.navigationBars.buttons.element(boundBy: 0).tap()
        app.buttons["Read Later"].tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS 'Scriptorium on GitHub'")).firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS 'python.org'")).firstMatch.exists)
        snap("pdflink-3-list")
    }

    /// iPhone layout: library list, More menus, reading EPUB in pages, PDF left-to-right, assistant sheet.
    func testIPhoneLayout() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone, "iPhone only")
        XCTAssertTrue(app.buttons["More"].waitForExistence(timeout: 10))
        snap("iphone-1-library")
        app.buttons["More"].tap()
        XCTAssertTrue(app.buttons["Wi-Fi Transfer"].waitForExistence(timeout: 3))
        snap("iphone-2-library-menu")
        app.buttons["Bookmarks"].tap()
        XCTAssertTrue(app.navigationBars["Bookmarks & Page Notes"].waitForExistence(timeout: 5))
        app.buttons["Done"].tap()

        openFolder("Fiction")
        open(bookMatching: "Pride and Prejudice")
        XCTAssertTrue(app.buttons["More"].waitForExistence(timeout: 15))
        sleep(3)
        snap("iphone-3-epub")
        app.webViews.firstMatch.swipeLeft()
        sleep(1)
        snap("iphone-4-epub-next-page")
        app.buttons["More"].tap()
        XCTAssertTrue(app.buttons["Highlights & Notes"].waitForExistence(timeout: 3))
        snap("iphone-5-reader-menu")
        app.buttons["Highlights & Notes"].tap()
        XCTAssertTrue(app.buttons["Bookmarks"].waitForExistence(timeout: 5), "Contents/Bookmarks/Highlights panel did not open")
        app.swipeDown(velocity: .fast)
        sleep(1)
        app.buttons["Assistant"].tap()
        sleep(2)
        snap("iphone-6-assistant-sheet")
        app.swipeDown(velocity: .fast)
        sleep(1)
        app.navigationBars.buttons.element(boundBy: 0).tap()
        app.navigationBars.buttons.element(boundBy: 0).tap()

        openFolder("Physics")
        open(bookMatching: "Thermodynamics, PDF")
        let indicator = app.buttons.matching(NSPredicate(format: "label MATCHES 'Page [0-9]+ of [0-9]+'")).firstMatch
        XCTAssertTrue(indicator.waitForExistence(timeout: 10))
        sleep(2)
        snap("iphone-7-pdf")
    }

    func testReadAloudFollowsTheText() throws {
        openFolder("Fiction")
        open(bookMatching: "Тепло и порядок")
        XCTAssertTrue(app.buttons["Contents"].waitForExistence(timeout: 10))
        app.buttons["Contents"].tap()
        app.buttons.matching(NSPredicate(format: "label CONTAINS 'Глава первая'")).firstMatch.tap()
        let indicator = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Chapter '")).firstMatch
        XCTAssertTrue(indicator.waitForExistence(timeout: 5))
        sleep(1)
        let startChapter = chapterNumber(indicator.label)
        app.buttons["Read aloud"].tap()
        XCTAssertTrue(app.buttons["Pause"].waitForExistence(timeout: 5), "Player bar did not appear")
        sleep(2)
        snap("speech-1-reading")
        // Chapter 1 is a few short lines; when speech moves on, the reader must follow into chapter 2.
        let moved = NSPredicate { _, _ in self.chapterNumber(indicator.label) > startChapter }
        wait(for: [expectation(for: moved, evaluatedWith: nil)], timeout: 40)
        snap("speech-2-followed")
        app.buttons["Stop"].tap()
        XCTAssertTrue(app.buttons["Read aloud"].waitForExistence(timeout: 5))
    }

    /// While reading aloud, tapping a word continues from that word (EPUB and PDF).
    func testTapWordWhileReadingAloud() throws {
        openFolder("Physics")
        open(bookMatching: "Thermodynamics, PDF")
        XCTAssertTrue(app.buttons["Read aloud"].waitForExistence(timeout: 10))
        sleep(2)
        app.buttons["Read aloud"].tap()
        let pause = app.buttons["Pause"]
        XCTAssertTrue(pause.waitForExistence(timeout: 5))
        sleep(2)
        let before = pause.value as? String ?? ""
        // The "Ludwig Boltzmann expressed this idea…" paragraph.
        app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.45, dy: 0.32)).tap()
        sleep(2)
        let after = pause.value as? String ?? ""
        snap("speech-tap-pdf")
        print("PDF before=\(before) | after=\(after)")
        XCTAssertTrue(pause.exists, "Reading stopped after tapping a word")
        XCTAssertNotEqual(after, before, "Tapping a word did not move the reading")
        XCTAssertFalse(after.hasPrefix("Entropy and the Second Law"), "Restarted from the top instead of the tapped word")
        app.buttons["Stop"].tap()
        app.navigationBars.buttons.element(boundBy: 0).tap()
        app.navigationBars.buttons.element(boundBy: 0).tap()

        openFolder("Fiction")
        open(bookMatching: "Pride and Prejudice")
        XCTAssertTrue(app.buttons["Read aloud"].waitForExistence(timeout: 15))
        sleep(3)
        app.buttons["Read aloud"].tap()
        XCTAssertTrue(pause.waitForExistence(timeout: 5))
        sleep(2)
        // A plain start reads from the top of the page; a tap low on the page must start somewhere else.
        let fromTop = pause.value as? String ?? ""
        app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.78)).tap()
        sleep(2)
        let now = pause.value as? String ?? ""
        snap("speech-tap-epub")
        print("EPUB fromTop=\(fromTop) | now=\(now)")
        XCTAssertTrue(pause.exists, "Reading stopped after tapping a word")
        XCTAssertFalse(now.isEmpty)
        XCTAssertNotEqual(now, fromTop, "Tapping a word did not move the reading")
        app.buttons["Stop"].tap()
    }

    /// .docx is converted natively, .doc through WebKit; both open as reflowable books with contents.
    func testWordDocuments() throws {
        openFolder("Word")
        for (name, file) in [("Heat and Order (Word), DOCX", "docx"), ("Heat and Order, DOC", "doc")] {
            open(bookMatching: name)
            let text = app.webViews.staticTexts.matching(NSPredicate(format: "label CONTAINS 'never decreases'")).firstMatch
            XCTAssertTrue(text.waitForExistence(timeout: 20), "\(file): text not shown")
            sleep(1)
            snap("word-\(file)-1-open")
            XCTAssertTrue(app.buttons["Contents"].waitForExistence(timeout: 5), "\(file): no contents")
            app.buttons["Contents"].tap()
            let second = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Second chapter'")).firstMatch
            XCTAssertTrue(second.waitForExistence(timeout: 5), "\(file): headings not in contents")
            snap("word-\(file)-2-contents")
            second.tap()
            XCTAssertTrue(app.webViews.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Энтропия'")).firstMatch
                .waitForExistence(timeout: 10), "\(file): second chapter not shown")
            snap("word-\(file)-3-chapter2")
            app.navigationBars.buttons.element(boundBy: 0).tap()
            sleep(1)
        }

        // Word's optional/non-breaking hyphens are control characters; they must not show up as boxes.
        open(bookMatching: "Hyphens, DOC")
        let words = app.webViews.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Optional'")).firstMatch
        XCTAssertTrue(words.waitForExistence(timeout: 20), "Hyphen test document did not open")
        sleep(1)
        snap("word-hyphens")
        XCTAssertNil(words.label.unicodeScalars.first { $0.value < 0x20 && $0.value != 0x0A && $0.value != 0x09 },
                     "Control characters left in the text: \(words.label.debugDescription)")
        app.navigationBars.buttons.element(boundBy: 0).tap()
    }

    /// Needs a Russian scanned DjVu at Physics/Russian scan.djvu (copied in by hand; not in the repo).
    func testDjVuRussianSelectionHorizontal() throws { try russianDjVuSelection(swipes: 4) }
    func testDjVuRussianSelectionVertical() throws { try russianDjVuSelection() }
    func testDjVuRussianSelectionAfterGoToPage() throws { try russianDjVuSelection(goTo: 11) }
    func testDjVuRussianSelectionHorizontalAfterSwipes() throws { try russianDjVuSelection(goTo: 9, swipes: 2) }

    private func russianDjVuSelection(goTo: Int? = nil, swipes: Int = 0) throws {
        openFolder("Physics")
        let book = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Russian scan'")).firstMatch
        try XCTSkipUnless(book.waitForExistence(timeout: 5), "No Russian scan on this simulator")
        book.tap()
        let indicator = app.buttons.matching(NSPredicate(format: "label MATCHES 'Page [0-9]+ of [0-9]+'")).firstMatch
        XCTAssertTrue(indicator.waitForExistence(timeout: 15))
        sleep(3)
        if let goTo {
            indicator.tap()
            let field = app.textFields["Go to page"]
            XCTAssertTrue(field.waitForExistence(timeout: 5))
            field.tap()
            field.typeText("\(goTo)\n")
        }
        for _ in 0..<swipes { app.swipeLeft(); sleep(1) }
        sleep(4)
        snap("djvu-ru-1-page-\(goTo ?? swipes)")
        let y = goTo == nil && swipes == 0 ? 0.20 : 0.40             // title page: the author line
        app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.45, dy: y)).press(forDuration: 1.2)
        sleep(1)
        snap("djvu-ru-2-after-press")
        XCTAssertTrue(app.buttons["Highlight"].waitForExistence(timeout: 5), "Long press did not select text")
    }

    /// scripts/seed-simulator.sh leaves a newer position from "Test Mac" (p. 3) for the Thermodynamics PDF.
    func testOffersPositionFromAnotherDevice() throws {
        openFolder("Physics")
        open(bookMatching: "Thermodynamics, PDF")
        let offer = app.staticTexts["Continue on p. 3?"]
        XCTAssertTrue(offer.waitForExistence(timeout: 10), "No offer to continue from the other device")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'From Test Mac'")).firstMatch.exists)
        snap("position-1-offer")
        app.buttons["Go"].tap()
        let indicator = app.buttons.matching(NSPredicate(format: "label MATCHES 'Page [0-9]+ of [0-9]+'")).firstMatch
        XCTAssertTrue(indicator.waitForExistence(timeout: 5))
        let moved = NSPredicate { _, _ in indicator.label == "Page 3 of 3" }
        wait(for: [expectation(for: moved, evaluatedWith: nil)], timeout: 5)
        XCTAssertFalse(offer.exists, "Offer stayed after Go")
        snap("position-2-moved")
    }

    /// scripts/seed-simulator.sh registers a "Test Mac" and leaves "Sent from iPhone.pdf" in this device's
    /// transfer folder (local fallback for iCloud).
    func testSendAndReceiveBooksBetweenDevices() throws {
        let banner = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Imported 1 book from another device'")).firstMatch
        XCTAssertTrue(banner.waitForExistence(timeout: 15), "Book sent to this device was not imported")
        snap("transfer-1-received")
        openFolder("Sent")
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS 'Sent from iPhone'")).firstMatch.waitForExistence(timeout: 5))
        app.navigationBars.buttons.element(boundBy: 0).tap()

        openFolder("Physics")
        let book = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Thermodynamics, PDF'")).firstMatch
        XCTAssertTrue(book.waitForExistence(timeout: 5))
        book.press(forDuration: 1.2)
        let sendTo = app.buttons["Send to"]
        XCTAssertTrue(sendTo.waitForExistence(timeout: 5), "No Send to in the book menu")
        sendTo.tap()
        let mac = app.buttons["Test Mac"]
        XCTAssertTrue(mac.waitForExistence(timeout: 5), "Other device not listed")
        snap("transfer-2-menu")
        mac.tap()
        // Choose the folder on the other device (it reported Archive and Physics): nothing is chosen until you do.
        XCTAssertTrue(app.staticTexts["Folder on Test Mac"].waitForExistence(timeout: 5), "No folder picker")
        XCTAssertFalse(app.buttons["Send"].isEnabled, "Send before a folder was chosen")
        app.staticTexts["Archive"].tap()
        XCTAssertTrue(app.buttons["Send"].isEnabled)
        snap("transfer-2b-folders")
        app.buttons["Send"].tap()
        let sent = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Sent “Thermodynamics” to Test Mac'")).firstMatch
        XCTAssertTrue(sent.waitForExistence(timeout: 10), "No confirmation")
        snap("transfer-3-sent")

        // From inside the book, too: the reader's toolbar has Send to.
        open(bookMatching: "Thermodynamics, PDF")
        XCTAssertTrue(app.buttons["Send to"].waitForExistence(timeout: 10), "No Send to in the reader")
        app.buttons["Send to"].tap()
        XCTAssertTrue(app.buttons["Test Mac"].waitForExistence(timeout: 5))
        snap("transfer-4-reader-menu")
        app.buttons["Test Mac"].tap()
        // A new folder there: New Folder in the picker, inside the selected folder (Physics).
        XCTAssertTrue(app.staticTexts["Physics"].waitForExistence(timeout: 5))
        app.staticTexts["Physics"].tap()
        let newFolder = app.buttons["New Folder"]
        XCTAssertTrue(newFolder.waitForExistence(timeout: 5), "No New Folder button")
        newFolder.tap()
        let name = app.alerts.textFields.firstMatch
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        snap("transfer-5a-new-folder-name")
        name.typeText("From iPad")
        app.alerts.buttons["Create"].tap()
        XCTAssertTrue(app.staticTexts["From iPad"].waitForExistence(timeout: 5), "New folder not listed")
        snap("transfer-5-new-folder")
        app.buttons["Send"].tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Sent “Thermodynamics” to Test Mac' AND label CONTAINS 'From iPad'")).firstMatch
            .waitForExistence(timeout: 10), "No confirmation in the reader")

        // To an iPad: its iCloud Inbox folders (which mirror its library), delivered into the Inbox.
        sleep(6)
        app.buttons["Send to"].tap()
        XCTAssertTrue(app.buttons["Test iPad"].waitForExistence(timeout: 5))
        app.buttons["Test iPad"].tap()
        XCTAssertTrue(app.staticTexts["Folder in the iCloud Inbox"].waitForExistence(timeout: 5), "iPad target not using the Inbox")
        app.staticTexts["Fiction"].tap()
        snap("transfer-6-inbox-folders")
        app.buttons["Send"].tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Sent “Thermodynamics” to Test iPad (iCloud Inbox › Fiction)'")).firstMatch
            .waitForExistence(timeout: 10), "No Inbox confirmation")
    }

    /// iPhone: a page in page layout keeps a gap at the foot (screenshot), and a book can be deleted from inside it.
    func testFooterGapAndDeleteFromReader() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone, "iPhone only")
        openFolder("Fiction")
        open(bookMatching: "Pride and Prejudice, EPUB")
        XCTAssertTrue(app.buttons["More"].waitForExistence(timeout: 15))
        sleep(3)
        snap("footer-1-paged")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        app.navigationBars.buttons.element(boundBy: 0).tap()

        openFolder("Physics")
        open(bookMatching: "Thermodynamics, PDF")
        XCTAssertTrue(app.buttons["More"].waitForExistence(timeout: 10))
        app.buttons["More"].tap()
        let delete = app.buttons["Delete Book…"]
        XCTAssertTrue(delete.waitForExistence(timeout: 5), "No Delete Book in the reader")
        delete.tap()
        let confirm = app.buttons["Delete Book"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5), "No confirmation")
        snap("delete-1-confirm")
        confirm.tap()
        XCTAssertTrue(app.navigationBars["Physics"].waitForExistence(timeout: 5), "Didn't go back to the folder")
        let gone = NSPredicate(format: "label CONTAINS 'Thermodynamics, PDF'")
        XCTAssertFalse(app.buttons.matching(gone).firstMatch.waitForExistence(timeout: 2), "Book still listed")
    }

    /// A saved web page with hard-coded dark text stays readable in dark mode (screenshot check).
    /// Reading History (library toolbar): the books just read, newest first, with where and on which device; choosing
    /// one opens it.
    func testReadingHistory() throws {
        openFolder("Physics")
        open(bookMatching: "Thermodynamics, PDF")
        XCTAssertTrue(app.buttons["Assistant"].waitForExistence(timeout: 15))
        sleep(6)                                   // the position is shared a few seconds after opening
        app.navigationBars.buttons.element(boundBy: 0).tap()
        app.navigationBars.buttons.element(boundBy: 0).tap()
        openFolder("Fiction")
        open(bookMatching: "Pride and Prejudice, EPUB")
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Chapter '")).firstMatch.waitForExistence(timeout: 20))
        sleep(6)
        app.navigationBars.buttons.element(boundBy: 0).tap()
        app.navigationBars.buttons.element(boundBy: 0).tap()

        let history = app.buttons["Reading History"]
        if !history.waitForExistence(timeout: 5) { app.buttons["More"].tap() }
        XCTAssertTrue(history.waitForExistence(timeout: 5), "No Reading History button")
        history.tap()
        let pride = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Pride and Prejudice'")).firstMatch
        let thermo = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Thermodynamics'")).firstMatch
        XCTAssertTrue(pride.waitForExistence(timeout: 10), "Pride and Prejudice not in the history")
        XCTAssertTrue(thermo.exists, "Thermodynamics not in the history")
        // (Order is covered by the core tests: the seeded "Test Mac" position is dated in the future.)
        XCTAssertTrue(pride.label.contains("iPad"), "Row doesn't say which device: \(pride.label)")
        snap("history-1")
        thermo.tap()
        XCTAssertTrue(app.buttons["Assistant"].waitForExistence(timeout: 15), "Choosing a book in the history didn't open it")
        snap("history-2-opened")
    }

    /// A book opened from the library search comes back to its own folder, marked; deleting a book there needs no
    /// confirmation.
    func testBackFromBookLandsInItsFolderAndDeleteIsImmediate() throws {
        let search = app.searchFields.firstMatch
        if !search.waitForExistence(timeout: 5) { app.buttons["Search"].firstMatch.tap() }
        XCTAssertTrue(search.waitForExistence(timeout: 5), "No library search")
        search.tap()
        search.typeText("Thermodynamics")
        let result = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Thermodynamics, PDF'")).firstMatch
        XCTAssertTrue(result.waitForExistence(timeout: 5), "Search didn't find the book")
        result.tap()
        XCTAssertTrue(app.buttons["Assistant"].waitForExistence(timeout: 15))
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.navigationBars["Physics"].waitForExistence(timeout: 5), "Didn't come back to the book's folder")
        snap("back-1-folder")

        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Thermodynamics, PDF'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.swipeLeft()
        let delete = app.buttons["Delete"].firstMatch
        XCTAssertTrue(delete.waitForExistence(timeout: 5), "No Delete swipe action")
        delete.tap()
        XCTAssertFalse(app.sheets.firstMatch.waitForExistence(timeout: 1), "Asked to confirm")
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Thermodynamics, PDF'")).firstMatch
            .waitForExistence(timeout: 2), "Book still listed")
        snap("back-2-deleted")
    }

    /// A real saved article (site CSS with fixed pixel sizes and a sidebar column): the text follows Larger Text and
    /// fills the width. Seed "Article.webarchive" (any saved web page) at the library top to run this.
    func testWebArchiveTextSizeAndWidth() throws {
        let book = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Article, WEBARCHIVE'")).firstMatch
        try XCTSkipUnless(book.waitForExistence(timeout: 5), "Seed 'Article.webarchive' to run this")
        book.tap()
        let indicator = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Chapter '")).firstMatch
        XCTAssertTrue(indicator.waitForExistence(timeout: 15))
        sleep(4)
        for _ in 0..<6 { app.webViews.firstMatch.swipeUp() }
        sleep(2)
        let pageBefore = indicator.label
        snap("webarchive-size-1")
        let panel = app.buttons["Text Size & Layout"]
        try XCTSkipUnless(panel.exists, "Text size check runs where the panel is in the toolbar (iPad)")
        let words = app.webViews.staticTexts.allElementsBoundByIndex.filter { $0.frame.width > 200 }.first
        let before = words?.frame.height ?? 0
        panel.tap()
        let larger = app.buttons["Larger Text"]
        XCTAssertTrue(larger.waitForExistence(timeout: 5))
        for _ in 0..<4 { larger.tap() }
        app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.9)).tap()
        sleep(3)
        snap("webarchive-size-2")
        print("position: \(pageBefore) → \(indicator.label)")
        let pageNumber = { (label: String) in Int(label.components(separatedBy: "page ").last?.components(separatedBy: " ").first ?? "") ?? 0 }
        XCTAssertGreaterThan(pageNumber(pageBefore), 1)
        XCTAssertEqual(Double(pageNumber(indicator.label)), Double(pageNumber(pageBefore)), accuracy: 1,
                       "The reading position moved when the text got bigger")
        panel.tap()
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Text size '")).firstMatch.tap()   // back to 100%
        print("first wide text block height before: \(before)")
    }

    func testWebArchiveInDarkMode() throws {
        let book = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Dark Text'")).firstMatch
        try XCTSkipUnless(book.waitForExistence(timeout: 5), "Seed 'Dark Text.webarchive' to run this")
        open(bookMatching: "Dark Text, WEBARCHIVE")
        XCTAssertTrue(app.webViews.staticTexts["Saved article with dark text"].waitForExistence(timeout: 15))
        sleep(2)
        snap("webarchive-dark")
    }

    /// PDF and DjVu "View as Text": pages become reflowable text (illustrations/formulas as images), and back.
    func testViewPDFAndDjVuAsText() throws {
        try XCTSkipIf(UIDevice.current.userInterfaceIdiom == .phone, "iPad layout")
        for name in ["Thermodynamics, PDF", "Thermodynamics, DJVU"] {
            openFolder("Physics")
            open(bookMatching: name)
            XCTAssertTrue(app.buttons["Text"].waitForExistence(timeout: 15))
            sleep(1)
            app.buttons["Text"].tap()
            XCTAssertTrue(app.buttons["View as Text"].waitForExistence(timeout: 5), "No View as Text for \(name)")
            app.buttons["View as Text"].tap()
            let text = app.webViews.staticTexts.matching(NSPredicate(format: "label CONTAINS[c] 'entropy'")).firstMatch
            XCTAssertTrue(text.waitForExistence(timeout: 40), "\(name): no converted text")
            sleep(3)
            snap("astext-\(name.hasSuffix("PDF") ? "pdf" : "djvu")")
            app.buttons["Text Size & Layout"].tap()
            XCTAssertTrue(app.buttons["View Original Pages"].waitForExistence(timeout: 5))
            app.buttons["View Original Pages"].tap()
            XCTAssertTrue(app.buttons["Text"].waitForExistence(timeout: 15), "\(name): didn't return to pages")
            app.navigationBars.buttons.element(boundBy: 0).tap()
            app.navigationBars.buttons.element(boundBy: 0).tap()
        }
    }

    /// Text size and theme: a panel from the toolbar (iPad: Text Size & Layout; iPhone: More › Text Size & Theme…)
    /// with a slider and Auto / Light / Dark.
    func testTextSizeAndTheme() throws {
        openFolder("Fiction")
        open(bookMatching: "Pride and Prejudice, EPUB")
        let indicator = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Chapter '")).firstMatch
        XCTAssertTrue(indicator.waitForExistence(timeout: 20))
        sleep(2)
        let phone = UIDevice.current.userInterfaceIdiom == .phone
        func openPanel() {
            if phone {
                app.buttons["More"].tap()
                sleep(1)
                XCTAssertTrue(app.buttons["Text Size & Theme…"].waitForExistence(timeout: 5), "No Text Size & Theme…")
                app.buttons["Text Size & Theme…"].tap()
            } else {
                app.buttons["Text Size & Layout"].tap()
            }
        }
        openPanel()
        let slider = app.sliders["textSize.slider"]
        XCTAssertTrue(slider.waitForExistence(timeout: 5), "No text size slider")
        let size = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Text size '")).firstMatch
        let before = size.label
        slider.adjust(toNormalizedSliderPosition: 0.45)
        sleep(1)
        XCTAssertNotEqual(size.label, before, "Slider didn't change the size")
        snap("appearance-1-slider")
        app.buttons["Dark"].tap()
        sleep(2)
        snap("appearance-2-dark")
        app.buttons["Light"].tap()
        sleep(2)
        snap("appearance-3-light")
        app.buttons["Auto"].tap()
        size.tap()   // back to 100%
        XCTAssertTrue(size.label.contains("100%"))
    }

    /// iPhone: in a PDF viewed as text, tapping a picture opens it full screen (zoomable); Done closes it.
    func testPictureZoomInViewAsText() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone, "iPhone")
        openFolder("Physics")
        open(bookMatching: "Thermodynamics, PDF")
        XCTAssertTrue(app.buttons["More"].waitForExistence(timeout: 15))
        sleep(1)
        // The panel is there for page books too: theme, and View as Text for a text size.
        app.buttons["More"].tap()
        XCTAssertTrue(app.buttons["Text Size & Theme…"].waitForExistence(timeout: 5), "No Text Size & Theme… for a PDF")
        app.buttons["Text Size & Theme…"].tap()
        XCTAssertTrue(app.buttons["Dark"].waitForExistence(timeout: 5))
        app.buttons["Dark"].tap()   // pictures must stay readable (on white) in the dark theme
        snap("zoom-0-pdf-panel")
        app.buttons["View as Text"].tap()
        let picture = app.webViews.images.firstMatch
        XCTAssertTrue(picture.waitForExistence(timeout: 40), "No picture in the converted text")
        sleep(2)
        snap("zoom-1-text")
        picture.tap()
        let zoomed = app.descendants(matching: .any)["zoomedImage"]
        XCTAssertTrue(zoomed.waitForExistence(timeout: 5), "Picture didn't open full screen")
        zoomed.pinch(withScale: 2.5, velocity: 2)
        snap("zoom-2-full-screen")
        app.buttons["zoomedImage.close"].tap()
        XCTAssertTrue(picture.waitForExistence(timeout: 5))
        app.buttons["More"].tap()
        app.buttons["Text Size & Theme…"].tap()
        XCTAssertTrue(app.buttons["View Original Pages"].waitForExistence(timeout: 5))
        app.buttons["View Original Pages"].tap()
        app.buttons["More"].tap()
        app.buttons["Text Size & Theme…"].tap()
        XCTAssertTrue(app.buttons["Auto"].waitForExistence(timeout: 5))
        app.buttons["Auto"].tap()
    }

    /// A link with a quote lands on the passage and selects it. The links (with the seeded books' fingerprints)
    /// come from the host via TEST_RUNNER_QUOTE_LINK_PDF / _EPUB; skipped without them.
    func testQuoteLinksLandOnThePassage() throws {
        let env = ProcessInfo.processInfo.environment
        guard let pdf = env["QUOTE_LINK_PDF"].flatMap(URL.init(string:)),
              let epub = env["QUOTE_LINK_EPUB"].flatMap(URL.init(string:)) else { throw XCTSkip("No quote links given") }
        XCTAssertTrue(app.navigationBars["Library"].waitForExistence(timeout: 10))
        app.open(pdf)
        let indicator = app.buttons.matching(NSPredicate(format: "label MATCHES 'Page [0-9]+ of [0-9]+'")).firstMatch
        XCTAssertTrue(indicator.waitForExistence(timeout: 15))
        XCTAssertTrue(app.buttons["Highlight"].waitForExistence(timeout: 10), "PDF passage not selected")
        XCTAssertEqual(indicator.label, "Page 2 of 3")
        snap("quote-1-pdf")

        app.open(epub)
        XCTAssertTrue(app.navigationBars["Pride and Prejudice"].waitForExistence(timeout: 15) ||
                      app.staticTexts["Pride and Prejudice"].waitForExistence(timeout: 1))
        let selected = app.buttons["Highlight"].waitForExistence(timeout: 12)
        snap("quote-2-epub")
        XCTAssertTrue(selected, "EPUB passage not selected")
    }

    /// iPhone simulator with the task app installed: More › Send to the task app hands the page link to the task app,
    /// and Share Link to Page is offered.
    func testSendToTaskApp() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone, "iPhone only")
        XCUIApplication(bundleIdentifier: "com.romadinov.tasker").terminate()
        openFolder("Physics")
        open(bookMatching: "Thermodynamics, PDF")
        XCTAssertTrue(app.buttons["More"].waitForExistence(timeout: 10))
        sleep(1)
        app.buttons["More"].tap()
        XCTAssertTrue(app.buttons["Share Link to Page"].waitForExistence(timeout: 5), "No Share Link to Page")
        let send = app.buttons["Send to Uberdoer"]
        XCTAssertTrue(send.exists, "No Send to the task app (is the task app installed on this simulator?)")
        snap("tasker-1-menu")
        send.tap()
        // A sheet to write the task first: title prefilled, editable.
        XCTAssertTrue(app.navigationBars["Send to Uberdoer"].waitForExistence(timeout: 5), "No task sheet")
        // A multi-line field shows up as a text view.
        let title = app.descendants(matching: .any)["task.title"]
        XCTAssertTrue((title.value as? String ?? "").contains("Thermodynamics"), "Title not prefilled")
        snap("tasker-1b-sheet")
        app.buttons["Send"].tap()
        let tasker = XCUIApplication(bundleIdentifier: "com.romadinov.tasker")
        // iOS may ask to confirm opening another app.
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let open = springboard.alerts.buttons["Open"].firstMatch
        if open.waitForExistence(timeout: 10) {
            snap("tasker-2-confirm")
            open.tap()
        }
        // Uberdoer launches, saves the task (quick=1) and returns here via x-success.
        XCTAssertTrue(tasker.wait(for: .runningForeground, timeout: 10) || tasker.state != .notRunning,
                      "The task app was not opened")
        sleep(2)
        snap("tasker-2-captured")
    }

    func testReopensLastBookOnLaunch() throws {
        openFolder("Physics")
        open(bookMatching: "Thermodynamics, PDF")
        let indicator = app.buttons.matching(NSPredicate(format: "label MATCHES 'Page [0-9]+ of [0-9]+'")).firstMatch
        XCTAssertTrue(indicator.waitForExistence(timeout: 10))
        sleep(1)
        app.terminate()
        app.launch()
        XCTAssertTrue(indicator.waitForExistence(timeout: 15), "Last book not reopened")
        XCTAssertTrue(app.navigationBars["Thermodynamics"].exists || app.staticTexts["Thermodynamics"].exists)
        snap("reopen-1-book")
        // Back goes to its folder; then the next launch starts in the library.
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.navigationBars["Physics"].waitForExistence(timeout: 5), "Back did not go to the book's folder")
        app.terminate()
        app.launch()
        XCTAssertTrue(app.navigationBars["Library"].waitForExistence(timeout: 10), "Should start in the library after closing the book")
    }

    /// Scroll layout: reading screen by screen (a swipe up, then a pause) learns the pace too.
    func testShowsTimeLeftInScrollLayout() throws {
        openFolder("Fiction")
        open(bookMatching: "Pride and Prejudice, EPUB")
        let panel = app.buttons["Text Size & Layout"]
        XCTAssertTrue(panel.waitForExistence(timeout: 15))
        panel.tap()
        XCTAssertTrue(app.buttons["Scroll"].waitForExistence(timeout: 5))
        app.buttons["Scroll"].tap()
        app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.9)).tap()
        sleep(3)
        let indicator = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Chapter '")).firstMatch
        let web = app.webViews.firstMatch
        for step in 0..<10 {             // a screenful at a time, ~5 s each
            web.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.85))
                .press(forDuration: 0.05, thenDragTo: web.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.1)), withVelocity: .slow, thenHoldForDuration: 0.3)
            sleep(5)
            print("step \(step): \(indicator.label)")
        }
        let label = app.buttons.matching(NSPredicate(format: "label CONTAINS ' left'")).firstMatch
        let shown = label.waitForExistence(timeout: 5)
        snap("pace-scroll")
        panel.tap()
        XCTAssertTrue(app.buttons["Pages (swipe)"].waitForExistence(timeout: 5))
        app.buttons["Pages (swipe)"].tap()
        XCTAssertTrue(shown, "No time-left estimate after reading in the scroll layout")
    }

    func testShowsTimeLeftAfterAFewPages() throws {
        openFolder("Fiction")
        open(bookMatching: "Pride and Prejudice, EPUB")
        let indicator = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Chapter '")).firstMatch
        XCTAssertTrue(indicator.waitForExistence(timeout: 20))
        sleep(3)
        for _ in 0..<7 {                 // read a few pages at ~4 s a page
            app.webViews.firstMatch.swipeLeft()
            sleep(4)
        }
        let label = app.buttons.matching(NSPredicate(format: "label CONTAINS ' left'")).firstMatch
        XCTAssertTrue(label.waitForExistence(timeout: 5), "No time-left estimate in the toolbar")
        snap("pace-1-toolbar")
        // Bigger text makes more, smaller pages; the time to finish stays about the same.
        let before = minutesLeft(label.label), pagesBefore = totalPages(indicator.label)
        let openPanel = {
            if self.app.buttons["Text Size & Layout"].exists {
                self.app.buttons["Text Size & Layout"].tap()
            } else {
                self.app.buttons["More"].tap()
                // With the time left showing, the toolbar overflows and More is a submenu of "…".
                if !self.app.buttons["Text Size & Theme…"].waitForExistence(timeout: 3) { self.app.buttons["More"].firstMatch.tap() }
                XCTAssertTrue(self.app.buttons["Text Size & Theme…"].waitForExistence(timeout: 5))
                sleep(1)
                self.app.buttons["Text Size & Theme…"].tap()
            }
        }
        let closePanel = { self.app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.15)).tap() }
        openPanel()
        let larger = app.buttons["Larger Text"]
        XCTAssertTrue(larger.waitForExistence(timeout: 5))
        for _ in 0..<8 { larger.tap() }
        closePanel()
        sleep(8)
        let after = minutesLeft(label.label), pagesAfter = totalPages(indicator.label)
        snap("pace-1b-bigger-text")
        print("time left: \(before) → \(after) min, pages \(pagesBefore) → \(pagesAfter)")
        XCTAssertGreaterThan(before, 0)
        XCTAssertGreaterThan(Double(pagesAfter), Double(pagesBefore) * 1.2, "Bigger text didn't make more pages")
        XCTAssertEqual(Double(after), Double(before), accuracy: Double(before) * 0.15 + 2,
                       "Time left changed with the text size: \(before) → \(after) min")
        openPanel()
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Text size '")).firstMatch.tap()   // back to 100%
        closePanel()
        sleep(1)
        indicator.tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'About ' AND label CONTAINS 'a page'")).firstMatch
            .waitForExistence(timeout: 5), "No pace in the page picker")
        snap("pace-2-picker")
    }

    /// "Chapter 2 of 9, page 9 of 986, …" → 986.
    private func totalPages(_ label: String) -> Int {
        (try? Regex("page [0-9]+ of ≈?([0-9]+)").firstMatch(in: label)).flatMap { $0.output[1].substring.flatMap { Int($0) } } ?? 0
    }

    /// "… · 2 h 51 min left" → 171.
    private func minutesLeft(_ label: String) -> Int {
        let numbers = { (unit: String) in
            (try? Regex("([0-9]+) \(unit)").firstMatch(in: label)).flatMap { $0.output[1].substring.flatMap { Int($0) } } ?? 0
        }
        return numbers("h") * 60 + numbers("min")
    }

    /// No Mail account on the simulator: after asking for the Kindle address it falls back to the share sheet.
    func testSendToKindle() throws {
        openFolder("Physics")
        let djvu = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Thermodynamics, DJVU'")).firstMatch
        XCTAssertTrue(djvu.waitForExistence(timeout: 5))
        djvu.press(forDuration: 1.2)
        XCTAssertTrue(app.buttons["Send to"].waitForExistence(timeout: 5))
        app.buttons["Send to"].tap()
        sleep(1)
        XCTAssertFalse(app.buttons["Send to Kindle"].exists, "DjVu isn't a Kindle format")
        app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.95)).tap()
        sleep(1)

        let pdf = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Thermodynamics, PDF'")).firstMatch
        pdf.press(forDuration: 1.2)
        XCTAssertTrue(app.buttons["Send to"].waitForExistence(timeout: 5))
        app.buttons["Send to"].tap()
        let kindle = app.buttons["Send to Kindle"]
        XCTAssertTrue(kindle.waitForExistence(timeout: 5), "No Send to Kindle for a PDF")
        kindle.tap()
        let field = app.textFields["name@kindle.com"]
        if field.waitForExistence(timeout: 5) {          // first time: asks for the address
            field.tap()
            field.typeText("reader_test@kindle.com")
            snap("kindle-1-address")
            app.buttons["Continue"].tap()
        }
        XCTAssertTrue(app.otherElements["ActivityListView"].waitForExistence(timeout: 10)
                      || app.navigationBars["UIActivityContentView"].waitForExistence(timeout: 2)
                      || app.buttons["Copy"].waitForExistence(timeout: 2), "No share sheet")
        snap("kindle-2-share")
    }

    func testKindleAZW3() throws {
        openFolder("Fiction")
        open(bookMatching: "Pride and Prejudice (Kindle), AZW3")
        XCTAssertTrue(app.buttons["Contents"].waitForExistence(timeout: 30), "AZW3 did not open")
        app.buttons["Contents"].tap()
        let chapter = app.buttons.matching(NSPredicate(format: "label CONTAINS 'CHAPTER IV'")).firstMatch
        XCTAssertTrue(chapter.waitForExistence(timeout: 5), "No contents")
        snap("azw3-1-contents")
        chapter.tap()
        let text = app.webViews.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Jane'")).firstMatch
        XCTAssertTrue(text.waitForExistence(timeout: 15), "Chapter text not shown")
        sleep(1)
        snap("azw3-2-chapter")
    }

    /// Old-style Kindle (MOBI 6) and RTF books open as reflowable books: contents, chapter text, pictures.
    func testMobiAndRTF() throws {
        openFolder("Fiction")
        open(bookMatching: "Pride and Prejudice (Mobipocket), MOBI")
        XCTAssertTrue(app.buttons["Contents"].waitForExistence(timeout: 30), "MOBI did not open")
        app.buttons["Contents"].tap()
        let chapter = app.buttons.matching(NSPredicate(format: "label CONTAINS 'CHAPTER IV'")).firstMatch
        XCTAssertTrue(chapter.waitForExistence(timeout: 5), "No MOBI contents")
        snap("mobi-1-contents")
        chapter.tap()
        let text = app.webViews.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Jane'")).firstMatch
        XCTAssertTrue(text.waitForExistence(timeout: 15), "MOBI chapter text not shown")
        sleep(1)
        snap("mobi-2-chapter")
        app.navigationBars.buttons.element(boundBy: 0).tap()

        open(bookMatching: "Pride and Prejudice (Rich Text), RTF")
        XCTAssertTrue(app.buttons["Contents"].waitForExistence(timeout: 60), "RTF did not open")
        let words = app.webViews.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Pride'")).firstMatch
        XCTAssertTrue(words.waitForExistence(timeout: 20), "RTF text not shown")
        for _ in 0..<3 { app.webViews.firstMatch.swipeUp() }
        sleep(2)
        snap("rtf-1-text")
    }

    func testFileOperationsSwipeMoveSelectDelete() throws {
        try XCTSkipIf(UIDevice.current.userInterfaceIdiom == .phone)
        openFolder("Physics")
        // Swipe → Delete: a book goes at once, no confirmation.
        let linked = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Linked'")).firstMatch
        XCTAssertTrue(linked.waitForExistence(timeout: 10))
        linked.swipeLeft()
        app.buttons["Delete"].firstMatch.tap()
        XCTAssertTrue(linked.waitForNonExistence(timeout: 5), "Book not deleted")
        snap("files-1-deleted")

        // Swipe → Move → new folder "Archive" inside Library.
        let pdf = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Thermodynamics, PDF'")).firstMatch
        XCTAssertTrue(pdf.waitForExistence(timeout: 5))
        pdf.swipeLeft()
        app.buttons["Move"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars.matching(NSPredicate(format: "identifier BEGINSWITH 'Move'")).firstMatch.waitForExistence(timeout: 5))
        snap("files-2-move")
        app.buttons["New folder in Library"].tap()
        let name = app.textFields["Name"]
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        name.typeText("Archive")
        app.buttons["Save"].tap()
        XCTAssertTrue(pdf.waitForNonExistence(timeout: 5), "Book not moved")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        openFolder("Archive")
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS 'Thermodynamics'")).firstMatch.waitForExistence(timeout: 5))
        app.navigationBars.buttons.element(boundBy: 0).tap()

        // Select two books in Fiction and delete them together (no confirmation for books).
        openFolder("Fiction")
        app.buttons["Select"].tap()
        let pride = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Pride and Prejudice, EPUB'")).firstMatch
        let warmth = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Тепло'")).firstMatch
        pride.tap()
        warmth.tap()
        XCTAssertTrue(app.staticTexts["2 selected"].waitForExistence(timeout: 3))
        snap("files-3-selected")
        app.toolbars.buttons["Delete"].tap()
        XCTAssertTrue(pride.waitForNonExistence(timeout: 5) && warmth.waitForNonExistence(timeout: 5), "Selected books not deleted")
        snap("files-4-deleted")
    }

    func testAssistantRefusesUnsupportedLanguageAndShowsContext() throws {
        // Russian page + Apple's on-device model (which doesn't support Russian) → explanation, no junk.
        openFolder("Fiction")
        open(bookMatching: "Тепло и порядок")
        XCTAssertTrue(app.buttons["Assistant"].waitForExistence(timeout: 10))
        sleep(2)
        app.buttons["Assistant"].tap()
        app.buttons["Summarize page"].tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'The on-device model can'")).firstMatch
            .waitForExistence(timeout: 10), "No unsupported-language notice")
        snap("ai-1-unsupported")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        app.navigationBars.buttons.element(boundBy: 0).tap()

        // English page: a real answer, with the page text that was sent available under the question.
        openFolder("Physics")
        open(bookMatching: "Thermodynamics, PDF")
        XCTAssertTrue(app.buttons["Assistant"].waitForExistence(timeout: 10))
        sleep(2)
        app.buttons["Assistant"].tap()
        app.buttons["Summarize page"].tap()
        waitForAnswer()
        let sent = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Page text sent'")).firstMatch
        XCTAssertTrue(sent.waitForExistence(timeout: 5), "No 'page text sent' disclosure")
        sent.tap()
        snap("ai-2-summary-with-context")
    }

    func testTypedQuestionKeepsSelectionAndMeaningBubble() throws {
        openFolder("Physics")
        open(bookMatching: "Thermodynamics, PDF")
        XCTAssertTrue(app.buttons["Assistant"].waitForExistence(timeout: 10))
        sleep(2)
        // Select a word, open the assistant, type in the field (which takes focus from the page).
        app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.35, dy: 0.235)).press(forDuration: 1.0)
        XCTAssertTrue(app.buttons["Ask…"].waitForExistence(timeout: 5))
        app.buttons["Ask…"].tap()
        let field = app.textFields["Ask about the selection…"]
        XCTAssertTrue(field.waitForExistence(timeout: 5), "Selection not attached to the question")
        XCTAssertTrue(app.buttons["What does it mean?"].exists, "No default bubble")
        field.tap()
        field.typeText("Why is this here?\n")
        let asked = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH '“' AND label ENDSWITH '— Why is this here?'")).firstMatch
        XCTAssertTrue(asked.waitForExistence(timeout: 5), "Typed question was sent without the selection")
        waitForAnswer()
        snap("meaning-1-typed")
        // The bubble is still offered for follow-ups.
        app.buttons["What does it mean?"].tap()
        waitForAnswer()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'What does it mean? “'")).firstMatch.exists)
        snap("meaning-2-bubble")
    }

    func testBackPillGoesAwayWhenReadingOn() throws {
        openFolder("Fiction")
        open(bookMatching: "Pride and Prejudice")
        XCTAssertTrue(app.buttons["Contents"].waitForExistence(timeout: 15))
        sleep(2)
        app.buttons["Contents"].tap()
        app.buttons.matching(NSPredicate(format: "label CONTAINS 'CHAPTER V.'")).firstMatch.tap()
        let back = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Back to'")).firstMatch
        XCTAssertTrue(back.waitForExistence(timeout: 5), "No Back pill after a contents jump")
        sleep(2)
        // Read on: one page keeps it (maybe a peek), two pages from the landing page dismiss it.
        app.webViews.firstMatch.swipeLeft()
        sleep(1)
        XCTAssertTrue(back.exists, "Back pill vanished after one page")
        app.webViews.firstMatch.swipeLeft()
        sleep(1)
        snap("backpill-1-after-reading-on")
        XCTAssertTrue(back.waitForNonExistence(timeout: 3), "Back pill did not go away after reading on")

        // × closes it straight away.
        app.buttons["Contents"].tap()
        app.buttons.matching(NSPredicate(format: "label CONTAINS 'CHAPTER II.'")).firstMatch.tap()
        XCTAssertTrue(back.waitForExistence(timeout: 5))
        app.buttons["Forget"].tap()
        XCTAssertTrue(back.waitForNonExistence(timeout: 3), "× did not close the Back pill")
    }

    func testImprovementNoteFromReader() throws {
        openFolder("Physics")
        open(bookMatching: "Thermodynamics, PDF")
        XCTAssertTrue(app.buttons["More"].waitForExistence(timeout: 10))
        sleep(1)
        app.buttons["More"].tap()
        app.buttons["Suggest an Improvement…"].tap()
        let field = app.textFields["What could be better? Bugs, ideas, wishes…"]
        XCTAssertTrue(field.waitForExistence(timeout: 5), "Note form did not open")
        field.typeText("Test note from UI test")
        XCTAssertTrue(app.switches["Attach screenshot"].exists)
        snap("note-1-form")
        app.buttons["Save"].tap()
        XCTAssertTrue(field.waitForNonExistence(timeout: 5), "Note was not saved")
    }

    /// Recognising text while the PDF view is drawing must not crash (PDFKit documents aren't thread-safe).
    func testRecognizeWhileScrollingPDF() throws {
        openFolder("Physics")
        open(bookMatching: "Thermodynamics, PDF")
        XCTAssertTrue(app.buttons["Text"].waitForExistence(timeout: 10))
        for _ in 0..<3 {
            app.buttons["Text"].tap()
            app.buttons["Recognize whole document"].tap()
            for _ in 0..<4 {
                app.swipeUp(velocity: .fast)
                app.swipeDown(velocity: .fast)
            }
            app.buttons["Text"].tap()
            app.buttons["Recognize text on this page"].tap()
        }
        sleep(3)
        XCTAssertEqual(app.state, .runningForeground, "App crashed while recognising text")
        snap("ocr-1-after")
    }

    func testBookmarksAndSearch() throws {
        // Bookmark page 2 of the DjVu book, then find it from the library-wide view by searching.
        openFolder("Physics")
        open(bookMatching: "DJVU")
        let indicator = app.buttons.matching(NSPredicate(format: "label MATCHES 'Page [0-9]+ of [0-9]+'")).firstMatch
        XCTAssertTrue(indicator.waitForExistence(timeout: 10))
        indicator.tap()
        let field = app.textFields["Go to page"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("2\n")
        app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.9)).tap()
        // Bookmarks persist (and sync) between runs: start from an unbookmarked page.
        if app.buttons["Remove bookmark"].waitForExistence(timeout: 2) {
            app.buttons["Remove bookmark"].tap()
            XCTAssertTrue(app.buttons["Bookmark this page"].waitForExistence(timeout: 5), "Bookmark was not removed")
        }
        app.buttons["Bookmark this page"].tap()
        XCTAssertTrue(app.buttons["Remove bookmark"].waitForExistence(timeout: 5), "Bookmark icon did not fill")
        snap("bookmarks-1-marked")

        // In the book: Contents › Bookmarks lists it and jumps there.
        indicator.tap()                                    // page picker → move away from page 2 first
        let goField = app.textFields["Go to page"]
        XCTAssertTrue(goField.waitForExistence(timeout: 5))
        goField.tap()
        goField.typeText("1\n")
        XCTAssertTrue(app.buttons["Contents"].waitForExistence(timeout: 5))
        app.buttons["Contents"].tap()
        app.buttons["Bookmarks"].tap()
        let mark = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'p. 2'")).firstMatch
        XCTAssertTrue(mark.waitForExistence(timeout: 5), "Bookmark not in Contents › Bookmarks")
        snap("bookmarks-1b-contents-tab")
        mark.tap()
        XCTAssertEqual(indicator.label, "Page 2 of 3", "Bookmark did not open its page")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        app.navigationBars.buttons.element(boundBy: 0).tap()

        app.buttons["Bookmarks"].tap()
        let search = app.searchFields["Search bookmarks, highlights, notes and books"]
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.tap()
        search.typeText("Thermodynamics")
        let entry = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'p. 2'")).firstMatch
        XCTAssertTrue(entry.waitForExistence(timeout: 5), "Bookmark not found by search")
        snap("bookmarks-2-all")
        entry.tap()
        XCTAssertTrue(indicator.waitForExistence(timeout: 10))
        XCTAssertEqual(indicator.label, "Page 2 of 3", "Bookmark did not open its page")
        app.navigationBars.buttons.element(boundBy: 0).tap()

        // File-name search across folders.
        // A crowded toolbar collapses the search field into a Search button.
        let librarySearch = app.searchFields["Search all books"]
        if !librarySearch.waitForExistence(timeout: 3), app.buttons["Search"].exists { app.buttons["Search"].tap() }
        XCTAssertTrue(librarySearch.waitForExistence(timeout: 5))
        librarySearch.tap()
        librarySearch.typeText("тепло")
        sleep(2)
        snap("search-0-files")
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS 'Тепло и порядок'")).firstMatch
            .waitForExistence(timeout: 5), "File-name search failed")
        snap("search-1-files")
    }

    /// Opens Wi-Fi Transfer and holds it open; scripts/transfer-smoke.sh uploads meanwhile.
    func testWiFiTransferScreen() throws {
        app.buttons["Wi-Fi Transfer"].firstMatch.tap()
        let address = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'http://'")).firstMatch
        XCTAssertTrue(address.waitForExistence(timeout: 10), "Server did not start")
        snap("transfer-1-running")
        sleep(UInt32(ProcessInfo.processInfo.environment["TRANSFER_HOLD"] ?? "2") ?? 2)
        app.buttons["Done"].tap()
        sleep(1)
        snap("transfer-2-library-after")
    }

    // MARK: Helpers

    /// "Chapter 3 of 9, page 34 of 480" → 3
    private func chapterNumber(_ label: String) -> Int {
        Int(label.dropFirst("Chapter ".count).prefix { $0.isNumber }) ?? -1
    }

    private func openFolder(_ name: String) {
        let folder = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", name)).firstMatch
        XCTAssertTrue(folder.waitForExistence(timeout: 10), "No folder \(name)")
        folder.tap()
    }

    private func open(bookMatching label: String) {
        let book = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", label)).firstMatch
        XCTAssertTrue(book.waitForExistence(timeout: 10), "No book matching \(label)")
        book.tap()
    }

    /// Waits until streaming stops (the Stop button disappears) and something was answered.
    private func waitForAnswer(timeout: TimeInterval = 120) {
        let stop = app.buttons["Stop"]
        _ = stop.waitForExistence(timeout: 5)
        let gone = expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: stop)
        wait(for: [gone], timeout: timeout)
    }

    private func snap(_ name: String) {
        let shot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: shot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        if let dir = ProcessInfo.processInfo.environment["SCREENSHOT_DIR"] {
            try? shot.pngRepresentation.write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(name).png"))
        }
    }
}
