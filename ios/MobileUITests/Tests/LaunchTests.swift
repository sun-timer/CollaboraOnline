// -*- Mode: swift; tab-width: 4; indent-tabs-mode: nil; c-basic-offset: 4; fill-column: 100 -*-
/*
 * Copyright the Collabora Online contributors.
 *
 * SPDX-License-Identifier: MPL-2.0
 *
 * This Source Code Form is subject to the terms of the Mozilla Public
 * License, v. 2.0. If a copy of the MPL was not distributed with this
 * file, You can obtain one at http://mozilla.org/MPL/2.0/.
 */

import XCTest

final class LaunchTests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = UIDeviceOrientation.landscapeLeft
    }
    
    @MainActor
    func testLaunchPerformance() throws {
        let app = XCUIApplication()

        measure(metrics: [XCTApplicationLaunchMetric()]) {
            Launch.fileBrowser(app: app)
            app.terminate()
        }
    }

    @MainActor
    func testOpenOdt() throws {
        let app = XCUIApplication()
        Launch.precopyTestFile(app: app, filename: "hello.odt")

        Launch.testFile(app: app, filename: "hello.odt")
            
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = "Document"
        attachment.lifetime = .keepAlways
        add(attachment)
        
        app.terminate()
    }

    @MainActor
    func testHomeSearchKeyboardAccessoryAndDismiss() throws {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        Launch.fileBrowser(app: app)
        app.textFields["homeSearchField"].tap()
        let previous = app.buttons["keyboard.previousInput"]
        let next = app.buttons["keyboard.nextInput"]
        XCTAssert(previous.waitForExistence(timeout: 5), "Keyboard accessory did not appear for home search")
        XCTAssert(next.exists, "Keyboard next control was missing")
        XCTAssertFalse(previous.isEnabled, "Home search is the first and only editable input")
        XCTAssertFalse(next.isEnabled, "Home search is the first and only editable input")
        let dismiss = app.buttons["keyboard.dismiss"]
        XCTAssert(dismiss.exists, "Keyboard dismiss button was missing")
        dismiss.tap()
        XCTAssert(app.keyboards.firstMatch.waitForNonExistence(timeout: 3), "Dismiss button should end editing")
        app.terminate()
    }

    @MainActor
    func testModelDrawerFocusAndKeyboardNavigation() throws {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        Launch.fileBrowser(app: app)
        app.buttons["homeAvatarButton"].tap()
        let modelRow = app.buttons["aiModelRow-0"]
        XCTAssert(modelRow.waitForExistence(timeout: 5), "Settings drawer did not open")
        XCTAssertFalse(app.keyboards.firstMatch.exists, "Opening the drawer must not focus a model field")
        modelRow.tap()

        XCTAssert(app.buttons["aiModelConfigBack"].waitForExistence(timeout: 5), "Model detail did not open")
        XCTAssertFalse(app.keyboards.firstMatch.exists, "Opening model detail must not focus an input")
        let name = app.textFields["aiModelConfig.name"]
        XCTAssert(name.waitForExistence(timeout: 5), "Model name input was missing")
        name.tap()
        XCTAssert(app.buttons["keyboard.previousInput"].waitForExistence(timeout: 5), "Keyboard previous control was missing")
        XCTAssert(app.buttons["keyboard.nextInput"].isEnabled, "The model form has a following visible input")
        app.buttons["keyboard.nextInput"].tap()
        let provider = app.textFields["aiModelConfig.provider"]
        provider.typeText("codex-nav-test")
        XCTAssertEqual(provider.value as? String, "codex-nav-test", "Next should focus the provider input")
        app.buttons["keyboard.nextInput"].tap()
        let url = app.textFields["aiModelConfig.url"]
        let existingURL = url.value as? String ?? ""
        XCTAssertFalse(existingURL.isEmpty, "Model URL should retain the existing test-device configuration")
        url.typeText("-codex-nav-regression")
        XCTAssertEqual(url.value as? String, existingURL + "-codex-nav-regression", "Next should focus the existing URL input")

        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = "Model input keyboard accessory"
        attachment.lifetime = .keepAlways
        add(attachment)
        app.buttons["keyboard.dismiss"].tap()
        XCTAssert(app.keyboards.firstMatch.waitForNonExistence(timeout: 3), "Dismiss button should end editing")
        app.terminate()
    }

    @MainActor
    func testDocumentPinchSmokeThenHomeKeyboard() throws {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        Launch.precopyTestFile(app: app, filename: "hello.odt")
        Launch.testFile(app: app, filename: "hello.odt")
        let editor = app.webViews.containing(.other, identifier: "Online Editor").firstMatch
        XCTAssert(editor.waitForExistence(timeout: 10), "Document editor was not available for pinch smoke")
        for _ in 0..<4 {
            editor.pinch(withScale: 1.5, velocity: 1.0)
            editor.pinch(withScale: 0.7, velocity: -1.0)
        }

        let backButton = app.buttons["返回"]
        XCTAssert(backButton.waitForExistence(timeout: 5), "Native document back button was missing")
        backButton.tap()
        XCTAssert(app.textFields["homeSearchField"].waitForExistence(timeout: 5), "Home did not appear after returning from the document")
        let search = app.textFields["homeSearchField"]
        search.tap()
        XCTAssert(app.buttons["keyboard.dismiss"].waitForExistence(timeout: 5), "Keyboard accessory did not return after document close")
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = "Pinch then home keyboard smoke"
        attachment.lifetime = .keepAlways
        add(attachment)
        app.buttons["keyboard.dismiss"].tap()
        XCTAssert(app.keyboards.firstMatch.waitForNonExistence(timeout: 3), "Dismiss button should end editing")
        app.terminate()
    }

    @MainActor
    func testWriterSearchCaseSensitivityAndNoMatchOnRealCore() throws {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        Launch.precopyTestFile(app: app, filename: "mobile-search-regression.docx")
        Launch.testFile(app: app, filename: "mobile-search-regression.docx")

        let searchButton = app.buttons["查找替换"]
        XCTAssert(searchButton.waitForExistence(timeout: 10), "Document search toolbar button was missing")
        searchButton.tap()
        let webView = app.webViews.containing(.other, identifier: "Online Editor").firstMatch
        let query = webView.searchFields["请输入查找内容"]
        XCTAssert(query.waitForExistence(timeout: 10), "Find field did not appear")
        query.tap()
        query.typeText("let")
        webView.buttons["下一处"].tap()
        let matchAttachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        matchAttachment.name = "Real Core case-insensitive Let search for manual review"
        matchAttachment.lifetime = .keepAlways
        add(matchAttachment)

        webView.buttons["查找设置"].tap()
        let caseSensitive = webView.switches["区分大小写"]
        XCTAssert(caseSensitive.waitForExistence(timeout: 5), "Case-sensitive option was not accessible")
        caseSensitive.tap()
        webView.buttons["返回"].tap()
        XCTAssert(webView.staticTexts["未查到到关键词"].waitForExistence(timeout: 10), "Case-sensitive search should report a missing result")

        webView.buttons["查找设置"].tap()
        caseSensitive.tap()
        webView.buttons["返回"].tap()
        XCTAssert(webView.staticTexts["未查到到关键词"].waitForNonExistence(timeout: 5), "Turning case sensitivity off should clear the no-match message")

        webView.buttons["关闭"].tap()
        searchButton.tap()
        let freshQuery = webView.searchFields["请输入查找内容"]
        XCTAssert(freshQuery.waitForExistence(timeout: 5), "Find field did not reopen")
        freshQuery.tap()
        freshQuery.typeText("NoMatchXYZ")
        webView.buttons["下一处"].tap()
        XCTAssert(webView.staticTexts["未查到到关键词"].waitForExistence(timeout: 10), "Preview search should report a missing keyword")

        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = "Real Core search case sensitivity"
        attachment.lifetime = .keepAlways
        add(attachment)
        app.terminate()
    }
    
    @MainActor
    func testWriterOpenPerformance() throws {
        let app = XCUIApplication()
        Launch.precopyTestFile(app: app, filename: "hello.odt")
        
        measure(metrics: [XCTClockMetric()]) {
            Launch.testFile(app: app, filename: "hello.odt")
            app.terminate()
        }
    }
    
    @MainActor
    func testCalcOpenPerformance() throws {
        let app = XCUIApplication()
        Launch.precopyTestFile(app: app, filename: "hello.ods")
        
        measure(metrics: [XCTClockMetric()]) {
            Launch.testFile(app: app, filename: "hello.ods")
            app.terminate()
        }
    }
    
    @MainActor
    func testImpressOpenPerformance() throws {
        let app = XCUIApplication()
        Launch.precopyTestFile(app: app, filename: "hello.odp")
        
        measure(metrics: [XCTClockMetric()]) {
            Launch.testFile(app: app, filename: "hello.odp")
            app.terminate()
        }
    }
    
    @MainActor
    func testWriterReopenPerformance() throws {
        let app = XCUIApplication()
        Launch.precopyTestFile(app: app, filename: "hello.odt")
        
        let measureOptions = XCTMeasureOptions()
        measureOptions.invocationOptions = [.manuallyStart, .manuallyStop]
        
        measure(
            metrics: [XCTClockMetric()],
            options: measureOptions
        ) {
            Launch.testFile(app: app, filename: "hello.odt")
            Lifecycle.closeDocument(app: app)
            
            startMeasuring()
            
            Launch.testFile(app: app, filename: "hello.odt")

            let webview = app.webViews.containing(.other, identifier: "Online Editor").firstMatch;
            XCTAssert(webview.waitForExistence(timeout: 10), "App did not open file in time")
            let loading = webview.staticTexts["Loading…"]
            XCTAssert(loading.waitForNonExistence(timeout: 120), "App did not finish loading in time")
            
            stopMeasuring()
            
            app.terminate()
        }
    }

    @MainActor
    private func openEditing(_ filename: String) -> XCUIApplication {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        Launch.precopyTestFile(app: app, filename: filename)
        Launch.testFile(app: app, filename: filename)
        let edit = app.buttons["编辑文档"]
        XCTAssert(edit.waitForExistence(timeout: 20))
        edit.tap()
        return app
    }
    @MainActor
    private func attachState(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
    @MainActor
    func testCreateWordPrompt() throws {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        Launch.fileBrowser(app: app)
        app.buttons["homeFab"].tap()
        app.staticTexts["新建文稿 (Word)"].tap()
        app.buttons["内容使用AI生成"].tap()
        let prompt = app.textViews["createWord.prompt"]
        XCTAssert(prompt.waitForExistence(timeout: 5))
        XCTAssertEqual(prompt.frame.height, 80, accuracy: 1)
        attachState("Word create prompt")
        prompt.tap()
        prompt.typeText("First line\nSecond line\nThird line\nFourth line\nFifth line")
        attachState("Word multiline with keyboard")
        app.buttons["keyboard.dismiss"].tap()
        XCTAssertGreaterThan(prompt.frame.height, 80)
        attachState("Word multiline prompt")
        app.terminate()
    }

    @MainActor
    func testSheetRenameAppearance() throws {
        let app = openEditing("hello.ods")
        let web = app.webViews.firstMatch
        XCTAssert(web.waitForExistence(timeout: 10))
        attachState("Calc tabs")
        web.coordinate(withNormalizedOffset: CGVector(dx: 0.19, dy: 0.974)).tap()
        let rename = app.buttons["calcSheetTabMenu.rename"]
        XCTAssert(rename.waitForExistence(timeout: 5))
        rename.tap()
        let field = app.textFields["calcSheetRename.name"]
        XCTAssert(field.waitForExistence(timeout: 5))
        XCTAssertEqual(field.frame.height, 43, accuracy: 1)
        let cancel = app.buttons["calcSheetRename.cancel"]
        let confirm = app.buttons["calcSheetRename.confirm"]
        XCTAssertEqual(confirm.frame.midY, cancel.frame.midY, accuracy: 1)
        XCTAssertGreaterThan(confirm.frame.minY, field.frame.maxY)
        attachState("Calc rename")
        app.buttons["calcSheetRename.cancel"].tap()
        app.terminate()
    }

    @MainActor
    func testPptBatchAppearance() throws {
        let app = openEditing("hello.odp")
        let ai = app.otherElements["bottomToolbarItem_AI功能"]
        XCTAssert(ai.waitForExistence(timeout: 10))
        ai.tap()
        let batch = app.webViews.buttons["格式批量处理"]
        XCTAssert(batch.waitForExistence(timeout: 8))
        batch.tap()
        let run = app.webViews.buttons["开始执行"]
        XCTAssert(run.waitForExistence(timeout: 5))
        XCTAssertFalse(run.isEnabled)
        app.webViews.staticTexts["删除多余空行"].firstMatch.tap()
        XCTAssertTrue(run.isEnabled)
        attachState("PPT batch")
        app.terminate()
    }

    @MainActor
    func testWordAIControls() throws {
        let app = openEditing("hello.odt")
        let ai = app.otherElements["bottomToolbarItem_AI功能"]
        XCTAssert(ai.waitForExistence(timeout: 10))
        ai.tap()
        let outline = app.webViews.buttons["生成大纲"]
        XCTAssert(outline.waitForExistence(timeout: 8))
        outline.tap()
        XCTAssert(app.webViews.buttons["开始生成"].waitForExistence(timeout: 5))
        attachState("Word outline")
        app.webViews.buttons.matching(identifier: "关闭").allElementsBoundByIndex.last?.tap()
        let image = app.webViews.buttons["AI图片"]
        XCTAssert(image.waitForExistence(timeout: 5))
        image.tap()
        let ratio = app.webViews.otherElements["图片比例"]
        XCTAssert(ratio.waitForExistence(timeout: 5))
        ratio.tap()
        attachState("Word ratios")
        app.terminate()
    }

    @MainActor
    func testImpressFunctionPanelsRestoreToolbarWithoutKeyboard() throws {
        let app = openEditing("hello.odp")
        let function = app.otherElements["bottomToolbarItem_功能"]
        XCTAssert(function.waitForExistence(timeout: 10))
        function.tap()
        let collapse = app.webViews.buttons["收起"]
        XCTAssert(collapse.waitForExistence(timeout: 10))
        XCTAssertFalse(function.isHittable)
        let common = app.webViews.buttons["常用"]
        let y = common.frame.midY / app.frame.height
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.58, dy: y)).press(forDuration: 0.05,
            thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.08, dy: y)))
        app.webViews.buttons["布局"].tap()
        XCTAssertFalse(app.keyboards.firstMatch.exists)
        let first = app.webViews.buttons["标题幻灯片"].firstMatch
        let next = app.webViews.buttons["两栏内容"].firstMatch
        XCTAssertLessThan(first.frame.width, app.frame.width / 3)
        XCTAssertGreaterThan(first.frame.height, 70)
        XCTAssertGreaterThan(next.frame.minY, first.frame.maxY)
        attachState("Impress layout panel without duplicate toolbar")
        collapse.tap()
        XCTAssert(function.waitForExistence(timeout: 5))
        XCTAssertTrue(function.isHittable)
        XCTAssertFalse(app.keyboards.firstMatch.exists)
        attachState("Impress toolbar restored")
        app.terminate()
    }
    @MainActor
    func testWriterLayoutAndCurrentDocumentMarker() throws {
        let app = openEditing("hello.odt")
        let function = app.otherElements["bottomToolbarItem_功能"]
        XCTAssert(function.waitForExistence(timeout: 10))
        function.tap()
        let layout = app.webViews.buttons["布局"]
        XCTAssert(layout.waitForExistence(timeout: 10))
        layout.tap()
        XCTAssertFalse(function.isHittable)
        XCTAssertFalse(app.keyboards.firstMatch.exists)
        attachState("Writer layout without quick toolbar")
        app.webViews.buttons["收起"].tap()
        app.buttons["已打开文档"].tap()
        let current = app.cells["documentTabs.current"]
        XCTAssert(current.waitForExistence(timeout: 5))
        XCTAssertEqual(current.value as? String, "当前文件")
        attachState("Current document badge")
        app.terminate()
    }
    @MainActor
    func testCalcLongPressSelectionSmoke() throws {
        let app = openEditing("hello.ods")
        let web = app.webViews.firstMatch
        XCTAssert(web.waitForExistence(timeout: 10))
        web.coordinate(withNormalizedOffset: CGVector(dx: 0.65, dy: 0.3)).press(forDuration: 0.8)
        attachState("Calc long press target")
        XCTAssertFalse(app.keyboards.firstMatch.exists)
        let repeatTarget = web.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.65))
        repeatTarget.tap()
        Thread.sleep(forTimeInterval: 6)
        repeatTarget.tap()
        XCTAssertFalse(app.keyboards.firstMatch.exists, "Expired click identity must not open input")
        repeatTarget.press(forDuration: 0.8)
        XCTAssert(web.buttons["复制"].waitForExistence(timeout: 5))
        attachState("Calc selection after expired click identity")
        app.terminate()
    }

    @MainActor
    func testZZCalcIdleSelectionRecovery() throws {
        guard ProcessInfo.processInfo.environment["RUN_IOS_LONG_IDLE_TEST"] == "1" else {
            throw XCTSkip("Set RUN_IOS_LONG_IDLE_TEST=1 for the 15-minute idle regression")
        }
        let app = openEditing("hello.ods")
        let web = app.webViews.firstMatch
        XCTAssert(web.waitForExistence(timeout: 10))
        let target = web.coordinate(withNormalizedOffset: CGVector(dx: 0.65, dy: 0.3))
        target.press(forDuration: 0.8)
        XCTAssert(web.buttons["复制"].waitForExistence(timeout: 5))
        // Leave the foreground editor entirely untouched for fifteen minutes.
        for minute in 1...15 {
            Thread.sleep(forTimeInterval: 60)
            print("CALC_IDLE_MINUTE", minute)
            if minute == 1 || minute == 5 { attachState("Calc foreground idle \(minute) minutes") }
        }
        web.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.65)).tap()
        web.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.65)).press(forDuration: 0.8)
        XCTAssert(web.buttons["复制"].waitForExistence(timeout: 10), "Selection menu must bind to a real cursor after idle")
        XCTAssertFalse(app.keyboards.firstMatch.exists)
        attachState("Calc new selection after 15 minutes")
        XCUIDevice.shared.press(.home)
        Thread.sleep(forTimeInterval: 2)
        app.activate()
        web.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.55)).press(forDuration: 0.8)
        XCTAssert(web.buttons["复制"].waitForExistence(timeout: 10))
        attachState("Calc selection after background resume")
        app.terminate()
    }

    @MainActor
    func testPptExplicitKeyboardDismissalSurvivesFormattingPanels() throws {
        let app = openEditing("hello.odp")
        let function = app.otherElements["bottomToolbarItem_功能"]
        XCTAssert(function.waitForExistence(timeout: 10))
        function.tap()
        let keyboard = app.webViews.buttons["键盘"]
        XCTAssert(keyboard.waitForExistence(timeout: 5))
        keyboard.tap()
        XCTAssert(app.keyboards.firstMatch.waitForExistence(timeout: 5), "Explicit keyboard entry must still work")
        let dismiss = app.buttons["document.keyboard.dismiss"]
        XCTAssert(dismiss.waitForExistence(timeout: 5))
        dismiss.tap()
        XCTAssert(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
        function.tap()
        XCTAssert(app.webViews.buttons["收起"].waitForExistence(timeout: 5))
        app.webViews.buttons["插入"].tap()
        XCTAssertFalse(app.keyboards.firstMatch.exists)
        app.webViews.buttons["收起"].tap()
        let char = app.otherElements["bottomToolbarItem_字符"]
        let bar = app.scrollViews.containing(.other, identifier: "bottomToolbarItem_功能").firstMatch
        for _ in 0..<3 where !char.isHittable { bar.swipeLeft() }
        XCTAssertTrue(char.isHittable)
        char.tap()
        XCTAssert(app.webViews.descendants(matching: .any).matching(identifier: "粗体").firstMatch.waitForExistence(timeout: 5))
        XCTAssertFalse(app.keyboards.firstMatch.exists)
        attachState("PPT keyboard remains dismissed across function and character panels")
        app.terminate()
    }

    @MainActor
    func testCalcIdleOneMinuteTransportBoundary() throws {
        let app = openEditing("hello.ods")
        let web = app.webViews.firstMatch
        web.coordinate(withNormalizedOffset: CGVector(dx: 0.65, dy: 0.3)).press(forDuration: 0.8)
        XCTAssert(web.buttons["复制"].waitForExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 65)
        let target = web.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.65))
        target.tap()
        Thread.sleep(forTimeInterval: 1)
        target.press(forDuration: 0.8)
        XCTAssert(web.buttons["复制"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.keyboards.firstMatch.exists)
        attachState("Calc cursor restored after 65 seconds idle")
        XCUIDevice.shared.press(.home)
        Thread.sleep(forTimeInterval: 2)
        app.activate()
        web.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.55)).press(forDuration: 0.8)
        XCTAssert(web.buttons["复制"].waitForExistence(timeout: 10))
        attachState("Calc selection after background resume")
        app.terminate()
    }
}
