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

    func testPrecisionEditing() {
        app.launch()
        tap("编辑样片逆光")
        tap("一键优化")
        tap("tool-局部")
        tap("面部补光")
        XCTAssertTrue(app.buttons["隐藏选区"].waitForExistence(timeout:15))
        snapshot("LocalFace")
        tap("隐藏选区")
        app.sliders["EV"].adjust(toNormalizedSliderPosition:0.65)
        snapshot("FaceLight")
        tap("＋ 选区")
        tap("圆形")
        let radius = app.sliders["半径"]
        XCTAssertTrue(radius.waitForExistence(timeout:5))
        radius.adjust(toNormalizedSliderPosition:0.35)
        snapshot("LocalRadial")
        tap("precision-apply")
        tap("撤销")
        tap("重做")
        tap("tool-专业")
        app.sliders["饱和度"].adjust(toNormalizedSliderPosition:0.68)
        snapshot("Professional")
        tap("RGB 曲线")
        let curve = app.descendants(matching:.any)["曲线控制点"].firstMatch
        XCTAssertTrue(curve.waitForExistence(timeout:4))
        curve.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:0.5)).press(forDuration:0.2,
            thenDragTo:curve.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:0.33)))
        snapshot("Curves")
        tap("色彩分级")
        app.sliders["色相"].adjust(toNormalizedSliderPosition:0.18)
        app.sliders["饱和度"].adjust(toNormalizedSliderPosition:0.38)
        snapshot("Grading")
        tap("取消")
        XCTAssertTrue(app.buttons["已优化"].waitForExistence(timeout:6))
        tap("tool-裁切")
        tap("透视")
        app.sliders["垂直"].adjust(toNormalizedSliderPosition:0.71)
        snapshot("Perspective")
        tap("precision-apply")
        tap("完成裁切")
        snapshot("EditAfterLocal")
    }

    func testSeparatePortraitRegions() {
        app.launch()
        tap("编辑样片逆光")
        tap("tool-局部")
        for (key,name) in [("面部补光","FaceSelection"),("皮肤","SkinSelection"),
                           ("人物","PersonSelection"),("背景","BackgroundSelection")] {
            tap(key)
            XCTAssertTrue(app.buttons["隐藏选区"].waitForExistence(timeout:15))
            XCTAssertTrue(app.buttons["1 "+key].waitForExistence(timeout:5))
            if key == "皮肤" { tap("纹理") }
            snapshot(name)
            if key == "面部补光" {
                tap("隐藏选区")
                snapshot("FaceDefault")
            }
            tap("移除选区")
        }
        tap("取消")
        XCTAssertTrue(app.buttons["智能出片"].waitForExistence(timeout:4))
        XCTAssertFalse(app.buttons["撤销"].isEnabled)
    }

    func testBackViewAndGradient() {
        app.launch()
        tap("编辑样片海风")
        tap("tool-局部")
        tap("人物")
        XCTAssertTrue(app.buttons["1 人物"].waitForExistence(timeout:15))
        snapshot("BackView")
        tap("移除选区")
        tap("渐变")
        XCTAssertTrue(app.buttons["1 渐变"].waitForExistence(timeout:4))
        let image = app.descendants(matching:.any)["precision-photo"].firstMatch
        XCTAssertTrue(image.waitForExistence(timeout:5))
        image.coordinate(withNormalizedOffset:CGVector(dx:0.53,dy:0.11)).press(forDuration:0.15,
            thenDragTo:image.coordinate(withNormalizedOffset:CGVector(dx:0.46,dy:0.52)))
        snapshot("LinearGradient")
        tap("precision-apply")
        tap("撤销")
        XCTAssertFalse(app.buttons["撤销"].isEnabled)
    }

    func testLocalSelectionAndResampling() {
        app.launch()
        tap("编辑样片海风")
        tap("tool-局部")
        tap("天空")
        XCTAssertTrue(app.buttons["隐藏选区"].waitForExistence(timeout:15))
        let image = app.descendants(matching:.any)["precision-photo"].firstMatch
        XCTAssertTrue(image.waitForExistence(timeout:6))
        func point(_ x: CGFloat,_ y: CGFloat) -> XCUICoordinate {
            image.coordinate(withNormalizedOffset:CGVector(dx:x,dy:y))
        }
        snapshot("SkySelection")
        tap("＋ 选区")
        tap("画笔")
        point(0.18,0.58).press(forDuration:0.1,thenDragTo:point(0.72,0.62))
        tap("橡皮")
        point(0.4,0.58).press(forDuration:0.1,thenDragTo:point(0.5,0.62))
        snapshot("EraseBrush")
        tap("撤一笔")
        tap("＋ 选区")
        tap("污点修复")
        point(0.35,0.24).press(forDuration:0.1,thenDragTo:point(0.60,0.22))
        let count = app.staticTexts["已修复 1 / 100"]
        XCTAssertTrue(count.waitForExistence(timeout:4))
        point(0.60,0.22).press(forDuration:0.15,thenDragTo:point(0.48,0.36))
        XCTAssertTrue(count.exists)
        snapshot("MoveSpot")
        tap("撤销修复")
        XCTAssertTrue(app.staticTexts["已修复 0 / 100"].exists)
        tap("取消")
        XCTAssertTrue(app.buttons["智能出片"].waitForExistence(timeout:4))
        XCTAssertFalse(app.buttons["撤销"].isEnabled)
    }

    func testPersonalProReuse() {
        app.launch()
        tap("编辑样片逆光")
        tap("tool-专业")
        let saturation = app.sliders["饱和度"]
        XCTAssertTrue(saturation.waitForExistence(timeout:4))
        saturation.adjust(toNormalizedSliderPosition:0.76)
        tap("precision-apply")
        tap("智能出片")
        tap("存为个人滤镜")
        XCTAssertTrue(app.buttons["仅专业调色"].waitForExistence(timeout:5))
        snapshot("SaveProfessional")
        tap("仅专业调色")
        tap("保存")
        XCTAssertTrue(app.buttons["专业调色"].waitForExistence(timeout:6))
        snapshot("ProFilterSaved")
        tap("取消")
        XCTAssertEqual(app.buttons["智能出片"].value as? String,"未应用")
        tap("完成编辑")
        tap("导入照片")
        tap("体验 4 张内置样片")
        let grid = app.collectionViews["library-grid"]
        XCTAssertTrue(grid.cells.element(boundBy: 3).waitForExistence(timeout: 12))
        grid.cells.element(boundBy: 0).tap()
        tap("编辑照片")
        tap("智能出片")
        tap("我的滤镜")
        tap("专业调色")
        tap("应用")
        XCTAssertEqual(app.buttons["智能出片"].value as? String,"专业调色")
        snapshot("ProFilterReuse")
        tap("撤销")
        XCTAssertEqual(app.buttons["智能出片"].value as? String,"未应用")
    }

    func testCancelSystemReferencePreservesDraft() {
        app.launch()
        tap("编辑样片逆光")
        tap("智能出片")
        tap("参考图")
        tap("图库与样片")
        tap("参考样片金山")
        let sync = app.switches["同步明暗"]
        XCTAssertTrue(sync.waitForExistence(timeout: 8))
        sync.coordinate(withNormalizedOffset: CGVector(dx: 0.86, dy: 0.5)).tap()
        XCTAssertEqual(sync.value as? String, "1")
        tap("smart-photo-picker")
        // 取消系统选择器，只校验已有的内置参考图，不选取用户的私人照片。
        let cancel = app.buttons["取消"].firstMatch
        XCTAssertTrue(cancel.waitForExistence(timeout: 10), String(app.debugDescription.suffix(1500)))
        cancel.tap()
        XCTAssertTrue(sync.waitForExistence(timeout: 8))
        XCTAssertEqual(sync.value as? String, "1")
        let apply = app.buttons["应用"].firstMatch
        let ready = expectation(for: NSPredicate(format: "enabled == true"), evaluatedWith: apply)
        wait(for: [ready], timeout: 8)
        XCTAssertTrue(app.buttons["存为个人滤镜"].firstMatch.isEnabled)
        XCTAssertTrue(app.buttons["导出配方"].firstMatch.isEnabled)
        snapshot("SmartAfterPickerCancel")
        apply.tap()
        let smart = app.buttons["智能出片"]
        XCTAssertTrue(smart.waitForExistence(timeout: 6))
        XCTAssertEqual(smart.value as? String, "参考图调色")
        tap("撤销")
        XCTAssertEqual(smart.value as? String, "未应用")
    }

    func testSmartStudioDraftAndReuse() {
        app.launch()
        tap("编辑样片逆光")
        tap("奶油")
        tap("一键优化")
        tap("智能出片")
        tap("更多风格")
        tap("冷调")
        snapshot("SmartPicks")
        let preview = app.images["智能出片预览"]
        XCTAssertTrue(preview.waitForExistence(timeout: 6))
        preview.press(forDuration: 3)
        XCTAssertTrue(preview.waitForExistence(timeout: 3))
        snapshot("SmartAfterCompare")
        tap("取消")
        XCTAssertTrue(app.buttons["已优化"].waitForExistence(timeout: 5))
        tap("tool-滤镜")
        XCTAssertTrue(app.buttons["奶油"].isSelected)
        tap("智能出片")
        tap("参考图")
        tap("图库与样片")
        tap("参考样片金山")
        let sync = app.switches["同步明暗"]
        XCTAssertTrue(sync.waitForExistence(timeout: 8))
        XCTAssertEqual(sync.value as? String, "0")
        sync.coordinate(withNormalizedOffset: CGVector(dx: 0.86, dy: 0.5)).tap()
        XCTAssertEqual(sync.value as? String, "1")
        snapshot("SmartReference")
        tap("存为个人滤镜")
        tap("保存")
        XCTAssertTrue(app.buttons["参考图调色"].waitForExistence(timeout: 6))
        snapshot("SmartSaved")
        tap("应用")
        let smart = app.buttons["智能出片"]
        XCTAssertTrue(smart.waitForExistence(timeout: 6))
        XCTAssertEqual(smart.value as? String, "参考图调色")
        tap("撤销")
        XCTAssertEqual(smart.value as? String, "未应用")
        XCTAssertTrue(app.buttons["已优化"].exists)
        tap("重做")
        XCTAssertEqual(smart.value as? String, "参考图调色")
        tap("完成编辑")
        XCTAssertTrue(app.buttons["导入照片"].waitForExistence(timeout: 5))
        app.terminate()
        app.launch()
        tap("导入照片")
        tap("体验 4 张内置样片")
        let grid = app.collectionViews["library-grid"]
        XCTAssertTrue(grid.cells.element(boundBy: 3).waitForExistence(timeout: 12))
        grid.cells.element(boundBy: 0).tap()
        tap("编辑照片")
        tap("智能出片")
        tap("我的滤镜")
        tap("参考图调色")
        tap("应用")
        XCTAssertTrue(smart.waitForExistence(timeout: 6))
        XCTAssertEqual(smart.value as? String, "参考图调色")
        snapshot("SmartReuse")
        tap("撤销")
        tap("tool-滤镜")
        if !app.buttons["films-我的"].isHittable { app.buttons["films-日常"].swipeLeft() }
        tap("films-我的")
        tap("个人滤镜参考图调色")
        XCTAssertEqual(smart.value as? String, "参考图调色")
        XCTAssertTrue(app.buttons["个人滤镜参考图调色"].isSelected)
        snapshot("SmartQuickReuse")
    }

    func testStorageAndBackup() throws {
        app.launch()
        tap("导入照片")
        tap("体验 4 张内置样片")
        let grid = app.collectionViews["library-grid"]
        XCTAssertTrue(grid.cells.element(boundBy:3).waitForExistence(timeout:12))
        snapshot("GalleryWithStorage")
        tap("空间与备份")
        XCTAssertTrue(app.buttons["释放预览缓存"].waitForExistence(timeout:8))
        snapshot("Storage")
        tap("释放预览缓存")
        tap("好")
        tap("创建图库备份")
        let save = app.buttons.matching(NSPredicate(format:"label == '存储' OR label == '保存' OR identifier == 'Save'")).firstMatch
        if !save.waitForExistence(timeout:10) {
            snapshot("ArchiveDestination")
            XCTFail("未打开文件导出框 "+String(app.debugDescription.suffix(3000)))
            return
        }
        snapshot("ArchiveDestination")
        // 默认只验证选择器和取消。完整写入限定在明确指定的本地测试模拟器。
        if ProcessInfo.processInfo.environment["XINGCHEN_SAVE_TEST_ARCHIVE"] == "1" {
            XCTAssertTrue(app.staticTexts["我的iPhone"].exists)
            let field = app.descendants(matching:.any)["DOCPicker.filenameTextField"].firstMatch
            let name = field.exists ? (field.value as? String ?? "星辰-iOS-") : "星辰-iOS-"
            save.tap()
            XCTAssertTrue(app.staticTexts["图库备份已导出"].waitForExistence(timeout:8))
            snapshot("BackupSuccess")
            tap("从备份恢复")
            XCTAssertTrue(app.buttons["选择备份文件"].waitForExistence(timeout:5))
            snapshot("ConfirmRestore")
            tap("选择备份文件")
            var file = app.descendants(matching:.any).matching(NSPredicate(format:"label BEGINSWITH %@",name)).firstMatch
            if !file.waitForExistence(timeout:6) {
                snapshot("RestoreBrowser")
                if app.buttons["浏览"].exists { app.buttons["浏览"].tap() }
                if app.staticTexts["我的iPhone"].exists { app.staticTexts["我的iPhone"].firstMatch.tap() }
                file = app.descendants(matching:.any).matching(NSPredicate(format:"label BEGINSWITH %@",name)).firstMatch
            }
            XCTAssertTrue(file.waitForExistence(timeout:5))
            snapshot("RestoreFile")
            file.tap()
            if app.buttons["打开"].waitForExistence(timeout:2) { app.buttons["打开"].tap() }
            let result = app.staticTexts.matching(NSPredicate(format:"label CONTAINS '跳过已有项目 4 个'")).firstMatch
            if !result.waitForExistence(timeout:8) { snapshot("RestoreFailed");XCTFail("未恢复");return }
            snapshot("Restored")
            tap("好")
        } else {
            // 系统文件选择器在不同 iOS 版本使用不同的工具栏，通过下滑整张卡片取消。
            let origin = app.coordinate(withNormalizedOffset:.zero)
            let start = origin.withOffset(CGVector(dx:app.frame.midX,dy:save.frame.midY-16))
            start.press(forDuration:0.15,thenDragTo:origin.withOffset(CGVector(dx:app.frame.midX,dy:app.frame.height*0.9)))
            guard app.buttons["DOCPicker.actionButton"].waitForNonExistence(timeout:6) else {
                snapshot("PickerCancelState")
                XCTFail("保存窗口未取消")
                return
            }
            tap("从备份恢复")
            XCTAssertTrue(app.buttons["选择备份文件"].waitForExistence(timeout:5))
            snapshot("ConfirmRestore")
            if app.buttons["取消"].exists { tap("取消") }
            else {
                let outside = app.otherElements["PopoverDismissRegion"]
                XCTAssertTrue(outside.exists)
                outside.coordinate(withNormalizedOffset:CGVector(dx:0.25,dy:0.2)).tap()
            }
        }
        tap("完成")
        XCTAssertTrue(grid.cells.element(boundBy:3).waitForExistence(timeout:8))
    }

    func testUSBEntry() throws {
        app.launch()
        tap("导入照片")
        tap("USB 直连相机")
        let system = XCUIApplication(bundleIdentifier:"com.apple.springboard")
        if system.alerts.firstMatch.waitForExistence(timeout:3) {
            let deny = system.alerts.firstMatch.buttons["不允许"]
            if deny.exists { deny.tap() }
        }
        XCTAssertTrue(app.buttons["重新检测"].waitForExistence(timeout:6))
        snapshot("USBCamera")
        tap("完成")
        XCTAssertTrue(app.buttons["图库"].exists)
    }

    func testVideoPickerWhenProvided() throws {
        app.launch()
        tap("导入照片")
        tap("从系统照片选择")
        let movie = app.images.matching(NSPredicate(format:"label BEGINSWITH '视频, 四秒钟'")).firstMatch
        // 冷启动的系统照片服务会先显示“正在加载”。等到它完成后再判断测试素材是否缺失。
        guard movie.waitForExistence(timeout:30) else {
            snapshot("PhotoPicker")
            if app.staticTexts["正在加载…"].exists || app.activityIndicators.firstMatch.exists {
                XCTFail("系统照片选择器未能加载")
                return
            }
            throw XCTSkip("请先在独立模拟器导入 3.5 秒测试视频")
        }
        snapshot("VideoPicker")
        movie.tap()
        if app.buttons["添加"].waitForExistence(timeout:2) { tap("添加") }
        else if app.buttons["完成"].exists { tap("完成") }
        else { XCTFail("未找到系统照片选择确认按钮");return }
        let video = app.buttons["视频 1"]
        guard video.waitForExistence(timeout:10) else {
            snapshot("MovieImportState")
            XCTFail("视频没有完成导入")
            return
        }
        video.tap()
        let clip = app.buttons.matching(NSPredicate(format:"label CONTAINS '0:03'")).firstMatch
        XCTAssertTrue(clip.waitForExistence(timeout:6))
        snapshot("VideoShelf")
        clip.tap()
        XCTAssertTrue(app.buttons["存入系统照片"].waitForExistence(timeout:6))
        snapshot("VideoPlayer")
    }

    func testFriendPicksAfterTransfer() {
        app.launch()
        demo()
        tap("tab-相机相册")
        XCTAssertTrue(app.cells["DEMO_0001.JPG"].waitForExistence(timeout: 8))
        tap("选择")
        tap("全选已加载")
        tap("download-selected")
        XCTAssertTrue(app.staticTexts["已完成 3 / 3"].waitForExistence(timeout: 12))
        tap("去图库修图")
        tap("筛选与排序")
        tap("好友选片")
        tap("取消")
        XCTAssertTrue(app.buttons["选择"].waitForExistence(timeout: 5))
        tap("筛选与排序")
        tap("好友选片")
        let field = app.textViews["选片清单"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("demo_0001.jpg\nDEMO_0002.JPG\nunknown.jpg\ndemo_0001.jpg")
        tap("预览匹配结果")
        XCTAssertTrue(app.staticTexts["unknown.jpg"].waitForExistence(timeout: 5))
        snapshot("FriendMatch")
        tap("确认选中 2 张")
        XCTAssertTrue(app.staticTexts["已选 2 张"].waitForExistence(timeout: 5))
        tap("导出")
        tap("复制选片清单")
        XCTAssertTrue(app.staticTexts["已复制 2 个文件名"].waitForExistence(timeout: 5))
        snapshot("FriendCopy")
        tap("关闭")
        tap("调色")
        tap("逐张自动优化")
        tap("应用到 2 张")
        tap("撤销上次批量调整")
        tap("撤销批量调整")
        XCTAssertTrue(app.buttons["选择"].waitForExistence(timeout: 5))
    }

    func testSmartReview() {
        app.launch()
        tap("导入照片")
        tap("体验 4 张内置样片")
        let grid = app.collectionViews["library-grid"]
        XCTAssertTrue(grid.cells.element(boundBy:3).waitForExistence(timeout:12))
        tap("智能选片")
        XCTAssertTrue(app.buttons["作为一组比较"].waitForExistence(timeout:30))
        snapshot("ReviewAuto")
        tap("作为一组比较")
        tap("只选推荐")
        let picked = app.buttons.matching(NSPredicate(format:"label BEGINSWITH '取消勾选'")).firstMatch
        XCTAssertTrue(picked.waitForExistence(timeout:5))
        XCTAssertTrue(app.staticTexts["推荐"].waitForExistence(timeout:5))
        snapshot("ReviewPick")
        tap("review-pick")
        XCTAssertTrue(app.staticTexts["已选 1 张"].waitForExistence(timeout:5))
        tap("取消")
        XCTAssertTrue(grid.cells.element(boundBy:3).exists)
    }

    func testSmartBatchSelection() {
        app.launch()
        tap("编辑样片金山")
        tap("智能出片")
        tap("切换场景")
        tap("雪景")
        tap("蓝调")
        tap("存为个人滤镜")
        tap("保存")
        tap("取消")
        tap("完成编辑")
        tap("导入照片")
        tap("体验 4 张内置样片")
        let grid = app.collectionViews["library-grid"]
        XCTAssertTrue(grid.cells.element(boundBy: 3).waitForExistence(timeout: 12))
        tap("选择")
        for i in 0...2 { grid.cells.element(boundBy: i).tap() }
        tap("调色")
        tap("个人滤镜 · 批量预览")
        XCTAssertTrue(app.buttons["应用到 3 张"].waitForExistence(timeout: 8))
        tap("夜行.jpg")
        XCTAssertTrue(app.buttons["应用到 2 张"].waitForExistence(timeout: 6))
        XCTAssertEqual(app.buttons["夜行.jpg"].firstMatch.value as? String, "已排除")
        snapshot("SmartBatch")
        tap("应用到 2 张")
        tap("撤销上次批量调整")
        tap("撤销批量调整")
        XCTAssertTrue(app.buttons["选择"].waitForExistence(timeout: 5))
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

    func testCameraWiFiSetup() {
        app.launch()
        tap("connect-camera")
        XCTAssertTrue(app.buttons["scan-wifi"].waitForExistence(timeout: 5))
        snapshot("NewConnection")
        tap("路由器 STA")
        XCTAssertTrue(app.textFields["router-ip"].waitForExistence(timeout: 4))
        XCTAssertFalse(app.buttons["router-connect"].isEnabled)
        snapshot("STANetwork")
        tap("相机直连 AP")
        tap("manual-wifi")
        let field = app.textFields["camera-ssid"]
        XCTAssertTrue(field.waitForExistence(timeout: 4))
        XCTAssertFalse(app.buttons["join-camera"].isEnabled)
        field.tap()
        field.typeText("Z50II_TEST")
        let password = app.secureTextFields.firstMatch
        XCTAssertTrue(password.waitForExistence(timeout: 3))
        password.tap()
        password.typeText("sampleonly")
        XCTAssertTrue(app.buttons["join-camera"].isEnabled)
        snapshot("NetworkForm")
        tap("返回")
        XCTAssertTrue(app.buttons["scan-wifi"].waitForExistence(timeout: 4))
        tap("standby-guide")
        app.swipeUp()
        XCTAssertTrue(app.staticTexts["待机后半按快门"].waitForExistence(timeout: 4))
        snapshot("WakeGuide")
        tap("demo-camera")
        XCTAssertTrue(app.staticTexts["演示模式"].waitForExistence(timeout: 10))
    }

    func testLibrarySweepAndLightbox() {
        app.launch()
        tap("导入照片")
        tap("体验 4 张内置样片")
        let grid = app.collectionViews["library-grid"]
        let last = grid.cells.element(boundBy: 2)
        XCTAssertTrue(last.waitForExistence(timeout: 12))
        snapshot("LibraryBrowse")
        tap("选择")
        let first = grid.cells.element(boundBy: 0)
        let center = CGVector(dx: 0.5, dy: 0.5)
        first.coordinate(withNormalizedOffset: center).press(forDuration: 0.08, thenDragTo: last.coordinate(withNormalizedOffset: center),
                                                         withVelocity: .slow, thenHoldForDuration: 0.10)
        XCTAssertTrue(app.staticTexts["已选 3 张"].waitForExistence(timeout: 4))
        snapshot("LibrarySweep")
        last.press(forDuration: 0.6)
        XCTAssertTrue(app.buttons["取消选中"].waitForExistence(timeout: 6))
        tap("取消选中")
        tap("返回图库")
        XCTAssertTrue(app.staticTexts["已选 2 张"].waitForExistence(timeout: 4))
        tap("取消")
        first.tap()
        let quality = app.staticTexts["camera-detail-quality"]
        let loaded = expectation(for: NSPredicate(format: "label CONTAINS '图库原片'"), evaluatedWith: quality)
        wait(for: [loaded], timeout: 8)
        snapshot("LibraryPreview")
        app.swipeLeft()
        tap("编辑照片")
        XCTAssertTrue(app.buttons["tool-调节"].waitForExistence(timeout: 8))
        tap("完成编辑")
        XCTAssertTrue(grid.waitForExistence(timeout: 5))
    }

    func testCameraNEFPreviewWhenProvided() throws {
        app.launchEnvironment["FRAMEPORT_TEST_CAMERA_NEF"] = "1"
        app.launch()
        demo()
        tap("tab-相机相册")
        if app.cells["DEMO_0003.JPG"].exists { throw XCTSkip("未提供无损 NEF 样片") }
        let photo = app.cells["DEMO_0060.NEF"]
        XCTAssertTrue(photo.waitForExistence(timeout: 6))
        snapshot("NEFPage")
        photo.tap()
        let quality = app.staticTexts["camera-detail-quality"]
        let preview = expectation(for: NSPredicate(format: "label CONTAINS '1620 × 1080'"), evaluatedWith: quality)
        wait(for: [preview], timeout: 9)
        snapshot("NEFPreview")
        let center = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.44))
        center.doubleTap()
        let full = expectation(for: NSPredicate(format: "label CONTAINS '5568 × 3712'"), evaluatedWith: quality)
        wait(for: [full], timeout: 9)
        snapshot("NEFZoom")
        tap("传入这张原片")
        XCTAssertTrue(app.staticTexts["已完成 1 / 1"].waitForExistence(timeout: 12))
        tap("去图库修图")
        XCTAssertTrue(app.cells["DEMO_0060.NEF"].waitForExistence(timeout: 8))
    }

    func testKeepSelectionAcrossCardFilters() {
        app.launch()
        demo()
        tap("tab-相机相册")
        let first = app.cells["DEMO_0001.JPG"]
        XCTAssertTrue(first.waitForExistence(timeout: 8))
        tap("选择")
        first.tap()
        XCTAssertTrue(app.staticTexts["已选 1 张"].waitForExistence(timeout: 3))
        app.segmentedControls.buttons["视频"].tap()
        XCTAssertTrue(app.staticTexts["已选的 1 项在其他筛选中，将一并传入"].waitForExistence(timeout: 5))
        snapshot("KeptAcrossFilter")
        app.segmentedControls.buttons["JPEG / HEIF"].tap()
        XCTAssertTrue(first.isSelected)
        tap("download-selected")
        XCTAssertTrue(app.staticTexts["已完成 1 / 1"].waitForExistence(timeout: 12))
    }

    func testCameraSweep() {
        app.launchEnvironment["FRAMEPORT_TEST_MANY"] = "1"
        app.launch()
        demo()
        tap("tab-相机相册")
        let first = app.cells["DEMO_0081.JPG"]
        let third = app.cells["DEMO_0079.JPG"]
        XCTAssertTrue(first.waitForExistence(timeout: 8))
        snapshot("Browse")
        tap("选择")
        let center = CGVector(dx: 0.5, dy: 0.5)
        let start = first.coordinate(withNormalizedOffset: center)
        let end = third.coordinate(withNormalizedOffset: center)
        start.press(forDuration: 0.08, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.15)
        snapshot("Sweep")
        XCTAssertTrue(app.staticTexts["已选 3 张"].waitForExistence(timeout: 3))
        end.press(forDuration: 0.08, thenDragTo: start, withVelocity: .slow, thenHoldForDuration: 0.12)
        XCTAssertTrue(app.staticTexts["已选 0 张"].waitForExistence(timeout: 3))
        let grid = app.collectionViews["camera-grid"]
        XCTAssertTrue(grid.exists)
        let edge = grid.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.99))
        let row = Int((grid.frame.height - 135) / (grid.frame.width / 3))
        let anchor = app.cells[String(format: "DEMO_%04d.JPG", 81 - max(0, row) * 3)]
        XCTAssertTrue(anchor.isHittable)
        anchor.coordinate(withNormalizedOffset: center).press(forDuration: 0.08, thenDragTo: edge, withVelocity: .slow, thenHoldForDuration: 3.5)
        snapshot("EdgeSweep")
        XCTAssertTrue(app.buttons["download-selected"].exists)
        XCTAssertFalse(first.exists && first.isHittable)
        let count = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH '已选 '")).firstMatch.label
        XCTAssertGreaterThan(Int(count.filter { $0.isNumber }) ?? 0, 30)
        XCTAssertFalse(app.buttons["继续加载"].exists)
        tap("取消")
        XCTAssertFalse(app.buttons["download-selected"].exists)
        XCTAssertTrue(app.buttons["选择"].exists)
        grid.swipeUp()
        grid.swipeUp()
        grid.swipeUp()
        snapshot("NextPage")
        XCTAssertTrue(app.staticTexts["81 张"].waitForExistence(timeout: 6))
    }

    func testCameraLoupe() {
        app.launch()
        demo()
        tap("tab-相机相册")
        let tile = app.cells["DEMO_0003.JPG"]
        XCTAssertTrue(tile.waitForExistence(timeout: 8))
        tile.tap()
        let quality = app.staticTexts["camera-detail-quality"]
        let detail = NSPredicate(format: "label CONTAINS '原片预览'")
        let loaded = expectation(for: detail, evaluatedWith: quality)
        wait(for: [loaded], timeout: 8)
        snapshot("LargePreview")
        let center = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.44))
        center.doubleTap()
        XCTAssertTrue(app.staticTexts["双击还原，再左右滑动切换照片"].waitForExistence(timeout: 4))
        snapshot("ZoomPreview")
        center.doubleTap()
        XCTAssertTrue(app.staticTexts["左右滑动切换 · 双击或捏合放大"].waitForExistence(timeout: 4))
        app.swipeLeft()
        XCTAssertTrue(app.staticTexts["DEMO_0002.JPG"].waitForExistence(timeout: 4))
        tap("选中这张")
        tap("下一张")
        XCTAssertTrue(app.staticTexts["DEMO_0001.JPG"].waitForExistence(timeout: 4))
        tap("选中这张")
        tap("返回相机相册")
        XCTAssertTrue(app.staticTexts["已选 2 张"].waitForExistence(timeout: 4))
        XCTAssertTrue(app.buttons["download-selected"].exists)
    }

    func testDemoTransferAndBatch() {
        app.launch()
        demo()
        tap("tab-相机相册")
        XCTAssertTrue(app.cells["DEMO_0001.JPG"].waitForExistence(timeout: 8))
        tap("选择")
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
        app.cells["海风.jpg"].tap()
        tap("编辑照片")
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

    func testRemoteAssist() {
        app.launch()
        demo()
        tap("tab-遥控")
        tap("实时直方图")
        tap("开启取景")
        let feed = app.descendants(matching:.any)["live-feed"].firstMatch
        XCTAssertTrue(feed.waitForExistence(timeout:10))
        feed.coordinate(withNormalizedOffset:CGVector(dx:0.38,dy:0.57)).tap()
        snapshot("TouchFocus")
        let group = app.buttons["合影 · 10 秒后拍 3 张"]
        if !group.isHittable { app.swipeUp() }
        tap("合影 · 10 秒后拍 3 张")
        tap("拍摄")
        snapshot("GroupCountdown")
        tap("停止拍摄")
        tap("退出合影")
        tap("拍摄")
        let button = app.buttons["回看新照片"]
        XCTAssertTrue(button.waitForExistence(timeout:12))
        if !button.isHittable { app.swipeDown() }
        button.tap()
        XCTAssertTrue(app.staticTexts["DEMO_0004.JPG"].waitForExistence(timeout:7))
        snapshot("Postview")
        tap("完成")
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
        XCTAssertTrue(app.cells["DEMO_0004.JPG"].waitForExistence(timeout: 8))
    }

    func testRawWhenProvided() throws {
        app.launchEnvironment["FRAMEPORT_TEST_RAW"] = "1"
        app.launch()
        guard app.buttons["tool-RAW"].waitForExistence(timeout: 15) else {
            throw XCTSkip("模拟器中未放入可显影的无损 NEF，请复核文件测试结果。")
        }
        let slider = app.sliders["RAW 曝光"]
        snapshot("RawInitial")
        XCTAssertTrue(slider.waitForExistence(timeout: 4), app.debugDescription)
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
