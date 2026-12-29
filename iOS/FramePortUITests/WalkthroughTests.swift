import XCTest

@MainActor
final class WalkthroughTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() async throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launchEnvironment["FRAMEPORT_TEST_LIBRARY"] = UUID().uuidString
    }

    private func snapshot(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.lifetime = .keepAlways
        attachment.name = name
        add(attachment)
    }

    private func tap(_ key: String, file: StaticString = #filePath, line: UInt = #line) {
        let button = app.buttons[key].firstMatch
        guard button.waitForExistence(timeout: 8) else {
            XCTFail("未找到 \(key)：" + app.debugDescription, file: file, line: line)
            return
        }
        if !button.isHittable { app.swipeUp() }
        button.tap()
    }

    private func demo() {
        tap("connect-camera")
        XCTAssertTrue(app.buttons["demo-camera"].waitForExistence(timeout: 5))
        snapshot("Connect")
        tap("demo-camera")
        XCTAssertTrue(app.staticTexts["演示模式"].waitForExistence(timeout: 10))
    }

    private func verifyOptimizationLayout(_ scene: String) {
        let photo = app.descendants(matching: .any)["editor-photo"].firstMatch
        XCTAssertTrue(photo.waitForExistence(timeout: 10))
        let tools = app.buttons["tool-调节"]
        let save = app.buttons["保存与分享"]
        let before = [photo.frame, tools.frame, save.frame]
        XCTAssertFalse(before[0].isEmpty)
        snapshot(scene + "Before")

        func check(_ step: String) {
            let current = [photo.frame, tools.frame, save.frame]
            print("LAYOUT", scene, step, "之前", before, "当前", current)
            snapshot(scene + step)
            XCTAssertEqual(current, before, "\(step) 改变了照片、工具栏或保存按钮的位置及尺寸")
        }

        tap("一键优化")
        XCTAssertTrue(app.buttons["已优化"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["自动优化"].waitForExistence(timeout: 5))
        check("On")
        tap("已优化")
        XCTAssertTrue(app.buttons["一键优化"].waitForExistence(timeout: 5))
        check("Off")
        tap("tool-滤镜")
        check("Filters")
    }

    private func verifyEditorInsets(_ name: String) {
        let back = app.buttons["完成编辑"]
        let save = app.buttons["保存与分享"]
        XCTAssertTrue(back.waitForExistence(timeout: 5))
        XCTAssertTrue(save.waitForExistence(timeout: 5))
        let screen = app.windows.firstMatch.frame
        let top = back.frame.minY - screen.minY
        let bottom = screen.maxY - save.frame.maxY
        print("INSETS", name, "screen", screen, "top", top, "bottom", bottom)
        snapshot(name)
        // 17 Pro 的刘海和手势区均应在控件外；同时防止正常页面重复预留。
        if screen.size == CGSize(width: 402, height: 874) {
            XCTAssertTrue((60...76).contains(top), "顶部按钮压住了状态栏或留白重复")
            XCTAssertTrue((34...50).contains(bottom), "底部按钮占用手势区或留白重复")
        }
        XCTAssertTrue(back.isHittable && save.isHittable)
    }

    private func verifyWatermarkScreen(_ name: String) {
        app.launch()
        tap("编辑样片海风")
        tap("一键优化")
        tap("tool-水印")
        tap("尼康参数水印")
        tap("4:3")
        tap("tool-滤镜")
        tap("暖胶片")
        verifyEditorInsets(name + "Marked")
        tap("放大查看")
        tap("关闭预览")
        tap("保存与分享")
        tap("关闭")
        verifyEditorInsets(name + "Return")
        tap("已优化")
        verifyEditorInsets(name + "Off")
    }

    func testEditorSafeArea() {
        verifyWatermarkScreen("Normal")
    }

    func testEditorSafeAreaWithFullscreenParent() {
        app.launchEnvironment["FRAMEPORT_TEST_EDGE_TO_EDGE"] = "1"
        verifyWatermarkScreen("Edge")
    }

    func testOptimizationKeepsPortraitStill() {
        app.launch()
        tap("编辑样片逆光")
        tap("奶油")
        verifyOptimizationLayout("Portrait")
        XCTAssertTrue(app.buttons["奶油"].isSelected)
    }

    func testOptimizationKeepsNEFStillWhenProvided() throws {
        app.launchEnvironment["FRAMEPORT_TEST_RAW"] = "1"
        app.launch()
        guard app.buttons["tool-RAW"].waitForExistence(timeout: 15) else { throw XCTSkip("没有 NEF 原片样本") }
        verifyOptimizationLayout("NEF")
    }

    func testPortraitFiltersAndLiveSlider() {
        app.launch()
        tap("编辑样片逆光")
        tap("films-人像")
        tap("奶油")
        XCTAssertTrue(app.buttons["奶油"].isSelected)
        snapshot("PeopleFilters")
        let favorite = app.buttons["蜜桃"]
        favorite.press(forDuration: 0.8)
        tap("收藏到常用")
        tap("films-常用")
        XCTAssertTrue(app.buttons["蜜桃"].isHittable)
        app.buttons["蜜桃"].press(forDuration: 0.8)
        tap("取消收藏")
        tap("一键优化")
        let amount = app.sliders["强度"].firstMatch
        XCTAssertTrue(amount.waitForExistence(timeout: 5))
        amount.adjust(toNormalizedSliderPosition: 0.66)
        snapshot("AutoPeople")
        tap("曝光")
        let light = app.sliders["曝光"].firstMatch
        XCTAssertTrue(light.waitForExistence(timeout: 3))
        snapshot("BeforeDrag")
        light.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .press(forDuration: 0.2, thenDragTo: light.coordinate(withNormalizedOffset: CGVector(dx: 0.79, dy: 0.5)),
                   withVelocity: XCUIGestureVelocity(rawValue: 35), thenHoldForDuration: 0.3)
        snapshot("AfterDrag")
        tap("撤销")
        tap("tool-水印")
        tap("尼康参数水印")
        tap("4:3")
        snapshot("PeopleMark")
    }

    func testEditor() {
        app.launch()
        XCTAssertTrue(app.staticTexts["星辰"].waitForExistence(timeout: 5))
        snapshot("Home")
        tap("编辑样片金山")
        tap("通透")
        tap("一键优化")
        XCTAssertTrue(app.buttons["已优化"].waitForExistence(timeout: 3))
        snapshot("Editor")
        tap("tool-裁切")
        tap("1:1")
        tap("旋转")
        tap("撤销")
        tap("重做")
        tap("tool-边框")
        tap("参数卡")
        tap("收藏")
        snapshot("Mat")
        tap("保存与分享")
        XCTAssertTrue(app.navigationBars["保存与分享"].waitForExistence(timeout: 4))
        snapshot("Export")
        tap("关闭")
        tap("完成编辑")
        tap("tab-图库")
        tap("已调色")
        XCTAssertTrue(app.descendants(matching: .any)["金山.jpg"].firstMatch.waitForExistence(timeout: 6))
    }

    func testFreeHandCropAndAdjustment() {
        app.launch()
        tap("编辑样片海风")
        tap("tool-裁切")
        let overlay = app.descendants(matching: .any)["crop-window"].firstMatch
        XCTAssertTrue(overlay.waitForExistence(timeout: 6))
        let initial = overlay.value as? String
        snapshot("FreeCropStart")
        let start = overlay.coordinate(withNormalizedOffset: CGVector(dx: 0.975, dy: 0.975))
        start.press(forDuration: 0.1, thenDragTo: overlay.coordinate(withNormalizedOffset: CGVector(dx: 0.72, dy: 0.62)))
        let smaller = overlay.value as? String
        XCTAssertNotEqual(smaller, initial)
        let center = overlay.coordinate(withNormalizedOffset: CGVector(dx: 0.36, dy: 0.32))
        center.press(forDuration: 0.1, thenDragTo: overlay.coordinate(withNormalizedOffset: CGVector(dx: 0.55, dy: 0.57)))
        XCTAssertNotEqual(overlay.value as? String, smaller)
        snapshot("FreeCropMove")
        tap("撤销")
        XCTAssertEqual(overlay.value as? String, smaller)
        tap("重做")
        tap("完成裁切")
        let slider = app.sliders["曝光"].firstMatch
        XCTAssertTrue(slider.waitForExistence(timeout: 5))
        slider.adjust(toNormalizedSliderPosition: 0.6)
        snapshot("Cropped")
        tap("tool-裁切")
        tap("1:1")
        tap("旋转")
        tap("镜像")
        tap("重置裁切")
        XCTAssertEqual(overlay.value as? String, initial)
    }

    func testDemoTransferAndBatch() {
        app.launch()
        demo()
        tap("tab-相机相册")
        XCTAssertTrue(app.buttons["DEMO_0001.JPG"].waitForExistence(timeout: 8))
        tap("全选已加载")
        snapshot("Card")
        tap("download-selected")
        XCTAssertTrue(app.staticTexts["已完成 3 / 3"].waitForExistence(timeout: 12))
        snapshot("Queue")
        tap("去图库修图")
        tap("选择")
        tap("全选")
        tap("调色")
        tap("逐张自动优化")
        tap("应用到 3 张")
        XCTAssertTrue(app.buttons["撤销上次批量调整"].waitForExistence(timeout: 5))
        snapshot("Batch")
        tap("撤销上次批量调整")
        tap("撤销批量调整")
        XCTAssertTrue(app.buttons["撤销上次批量调整"].waitForNonExistence(timeout: 5))
    }

    func testCameraMarkAndBatch() {
        app.launch()
        tap("编辑样片海风")
        tap("tool-水印")
        tap("尼康参数水印")
        tap("4:3")
        XCTAssertTrue(app.staticTexts["示例参数"].waitForExistence(timeout: 4))
        tap("字体手记")
        XCTAssertTrue(app.buttons["字体手记"].isSelected)
        snapshot("NikonMark")
        tap("调整水印参数")
        XCTAssertTrue(app.navigationBars["参数水印"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["4:3"].firstMatch.isSelected)
        tap("字色胶片橙")
        XCTAssertTrue(app.buttons["字色胶片橙"].isSelected)
        snapshot("NikonFields")
        tap("应用")
        tap("文字签名")
        XCTAssertTrue(app.switches["显示日期"].waitForExistence(timeout: 5))
        tap("取消")
        tap("撤销")
        tap("重做")
        tap("完成编辑")
        tap("tab-图库")
        tap("选择")
        tap("全选")
        tap("水印")
        tap("字体胶片")
        tap("9:16")
        let blur = app.sliders["背景虚化"]
        XCTAssertTrue(blur.waitForExistence(timeout: 4))
        blur.adjust(toNormalizedSliderPosition: 0.4)
        snapshot("BatchMark")
        tap("应用到 1 张")
        XCTAssertTrue(app.buttons["撤销上次批量调整"].waitForExistence(timeout: 5))
        tap("撤销上次批量调整")
        tap("撤销批量调整")
        tap("海风.jpg")
        tap("tool-水印")
        snapshot("RestoredMark")
        XCTAssertTrue(app.buttons["4:3"].isSelected)
        XCTAssertTrue(app.buttons["字体手记"].isSelected)
        tap("保存与分享")
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS '成片包含参数水印'")).firstMatch.waitForExistence(timeout: 5))
    }

    func testRawCameraMarkWhenProvided() throws {
        app.launchEnvironment["FRAMEPORT_TEST_RAW"] = "1"
        app.launch()
        guard app.buttons["tool-RAW"].waitForExistence(timeout: 15) else { throw XCTSkip("没有 NEF 原片样本") }
        tap("tool-水印")
        tap("尼康参数水印")
        XCTAssertTrue(app.staticTexts["Nikon Z 50II"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["24mm f/4.2 1/50s ISO100"].waitForExistence(timeout: 5))
        tap("4:3")
        snapshot("NikonRaw")
        tap("保存与分享")
        tap("保存到系统照片")
        XCTAssertTrue(app.staticTexts["已保存 1 张至系统照片。"].waitForExistence(timeout: 22))
        snapshot("NikonSaved")
    }

    func testSaveToSimulatorPhotos() throws {
        guard ProcessInfo.processInfo.environment["SIMULATOR_DEVICE_NAME"] != nil else {
            throw XCTSkip("仅在测试模拟器执行添加照片")
        }
        app.launch()
        tap("编辑样片夜行")
        tap("一键优化")
        tap("保存与分享")
        tap("保存到系统照片")
        XCTAssertTrue(app.staticTexts["已保存 1 张至系统照片。"].waitForExistence(timeout: 12))
        snapshot("Saved")
        tap("好")
    }

    func testRemote() {
        app.launch()
        demo()
        tap("tab-遥控")
        tap("开启取景")
        tap("setting-ISO")
        tap("800")
        XCTAssertTrue(app.staticTexts["800"].firstMatch.waitForExistence(timeout: 4))
        snapshot("Remote")
        tap("拍摄")
        XCTAssertTrue(app.staticTexts["已生成演示照片"].waitForExistence(timeout: 8))
        tap("tab-相机相册")
        XCTAssertTrue(app.buttons["DEMO_0004.JPG"].waitForExistence(timeout: 8))
    }

    func testRawWhenProvided() throws {
        app.launchEnvironment["FRAMEPORT_TEST_RAW"] = "1"
        app.launch()
        guard app.buttons["tool-RAW"].waitForExistence(timeout: 15) else {
            throw XCTSkip("模拟器中未放入可显影的无损 NEF，请复核文件测试结果。")
        }
        let slider = app.sliders["RAW 曝光"]
        XCTAssertTrue(slider.waitForExistence(timeout: 4))
        tap("机内色彩")
        XCTAssertTrue(app.descendants(matching: .any)["前往尼康云创挑选机身配方 ↗"].firstMatch.waitForExistence(timeout: 4))
        snapshot("EmbeddedNEF")
        tap("RAW 显影")
        XCTAssertTrue(slider.waitForExistence(timeout: 4))
        slider.adjust(toNormalizedSliderPosition: 0.58)
        tap("白平衡")
        tap("曝光")
        snapshot("RAW")
        tap("放大查看")
        XCTAssertTrue(app.buttons["关闭预览"].waitForExistence(timeout: 4))
        tap("关闭预览")
        tap("tool-滤镜")
        tap("奶油")
        tap("保存与分享")
        XCTAssertTrue(app.navigationBars["保存与分享"].waitForExistence(timeout: 4))
    }
}
