//
//  OkimashoUITests.swift
//  OkimashoUITests
//
//  Created by 池田　聖 on 2025/12/20.
//

import XCTest

final class OkimashoUITests: XCTestCase {

    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        // 初回の案内を飛ばす（前のテストで作ったアラームは残るので、要素は firstMatch で探す）
        app.launchArguments += ["-hasCompletedSetup", "YES"]
        app.launch()
        allowAlarmsIfAsked()
    }

    /// アラームの許可ダイアログが出ていたら「許可」を押す
    private func allowAlarmsIfAsked() {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let allow = springboard.buttons["許可"]
        if allow.waitForExistence(timeout: 3) {
            allow.tap()
        }
    }

    /// アラームを1つ作る（今の時刻・毎日）
    private func addAlarm() {
        app.buttons["アラームを追加"].tap()
        app.buttons["保存"].tap()
        XCTAssertTrue(app.staticTexts["毎日"].firstMatch.waitForExistence(timeout: 3))
    }

    private var editorTitle: XCUIElement { app.navigationBars["アラームを編集"] }

    func testTappingCardBodyOpensEditor() {
        addAlarm()

        // 時刻以外（くり返しの表示）をタップしても編集画面が開く
        app.staticTexts["毎日"].firstMatch.tap()

        XCTAssertTrue(editorTitle.waitForExistence(timeout: 3))
    }

    func testTogglingSwitchDoesNotOpenEditor() {
        addAlarm()

        app.switches.firstMatch.tap()

        XCTAssertTrue(app.staticTexts["オフ（鳴りません）"].firstMatch.waitForExistence(timeout: 3))
        XCTAssertFalse(editorTitle.exists)
    }
}
