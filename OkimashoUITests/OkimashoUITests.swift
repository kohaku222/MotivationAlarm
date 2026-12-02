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

// MARK: - App Store 用のスクショ

/// App Store 用のスクショを撮る。ふだんのテストでは飛ばし、撮るときだけ環境変数を付けて動かす:
/// TEST_RUNNER_OKIMASHO_SCREENSHOTS=1 xcodebuild test ... -only-testing:OkimashoUITests/AppStoreScreenshots
/// 撮った画像はテスト結果（.xcresult）の添付として残る。
final class AppStoreScreenshots: XCTestCase {

    private var app: XCUIApplication!
    private let morningID = UUID()
    private let napID = UUID()

    override func setUpWithError() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["OKIMASHO_SCREENSHOTS"] == "1",
                          "スクショを撮るときだけ動かす")
        continueAfterFailure = false
    }

    // MARK: 見本データ

    private func time(hour: Int, minute: Int) -> Date {
        Calendar.current.date(bySettingHour: hour, minute: minute, second: 0, of: Date())!
    }

    private func alarm(id: UUID, time: Date, enabled: Bool, qr: String?, voice: Bool, label: String?, weekdays: [Int]) -> [String: Any] {
        var json: [String: Any] = [
            "id": id.uuidString,
            "time": time.timeIntervalSinceReferenceDate,
            "isEnabled": enabled,
            "weekdays": weekdays,
        ]
        if let qr { json["qrCode"] = qr }
        if let label { json["label"] = label }
        if voice { json["voiceRecordingURL"] = "file:///sample/voice.m4a" }
        return json
    }

    /// UserDefaults の値を起動引数で渡す（データは "<16進>" の形）
    private func dataArgument(_ object: Any) -> String {
        let data = try! JSONSerialization.data(withJSONObject: object)
        return "<" + data.map { String(format: "%02x", $0) }.joined() + ">"
    }

    private func launch(alarms: [[String: Any]], ringing: UUID? = nil) {
        let codes: [[String: Any]] = [
            ["id": UUID().uuidString, "name": "洗面所のQR", "code": "okimasho-sample-1",
             "codeType": "org.iso.QRCode", "createdAt": Date().timeIntervalSinceReferenceDate],
            ["id": UUID().uuidString, "name": "洗剤のバーコード", "code": "4900000000000",
             "codeType": "org.gs1.EAN-13", "createdAt": Date().timeIntervalSinceReferenceDate],
        ]
        app = XCUIApplication()
        app.launchArguments += [
            "-hasCompletedSetup", "YES",
            "-lockLeadMinutes", "60",
            "-savedAlarms", dataArgument(alarms),
            "-savedCodes", dataArgument(codes),
        ]
        // 前の撮影の「鳴動中」が残らないよう、鳴らさないときは空にする
        app.launchArguments += ["-ringingAlarmId", ringing?.uuidString ?? ""]
        app.launch()
        let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["許可"]
        if allow.waitForExistence(timeout: 3) {
            allow.tap()
        }
    }

    /// 平日 6:30（オン・QR・録音）と 週末 9:00（オフ）
    private var homeAlarms: [[String: Any]] {
        [
            alarm(id: morningID, time: time(hour: 6, minute: 30), enabled: true, qr: "okimasho-sample-1",
                  voice: true, label: "1限がある日", weekdays: [2, 3, 4, 5, 6]),
            alarm(id: UUID(), time: time(hour: 9, minute: 0), enabled: false, qr: nil,
                  voice: false, label: nil, weekdays: [1, 7]),
        ]
    }

    /// 40分後に鳴る（起床前ロック中）アラーム
    private var lockedAlarms: [[String: Any]] {
        [alarm(id: napID, time: Date().addingTimeInterval(40 * 60), enabled: true, qr: "4900000000000",
               voice: true, label: "仮眠のあと", weekdays: [1, 2, 3, 4, 5, 6, 7])]
    }

    private func shot(_ name: String) {
        sleep(1)
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    // MARK: 撮影

    func test1Home() {
        launch(alarms: homeAlarms)
        XCTAssertTrue(app.staticTexts["オフ（鳴りません）"].firstMatch.waitForExistence(timeout: 5))
        shot("1_home")
    }

    func test2Ringing() {
        launch(alarms: homeAlarms, ringing: morningID)
        XCTAssertTrue(app.buttons["スキャンして解除"].firstMatch.waitForExistence(timeout: 5))
        shot("2_ringing")
    }

    func test3Lock() {
        launch(alarms: lockedAlarms)
        let toggle = app.switches.firstMatch
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        toggle.tap()
        XCTAssertTrue(app.staticTexts["起床前ロック中"].waitForExistence(timeout: 5))
        shot("3_lock")
    }

    func test4Escape() {
        launch(alarms: homeAlarms, ringing: morningID)
        app.buttons["コードが手元にない（緊急脱出）"].firstMatch.tap()
        // 表示されたランダム文字列の先頭を入力して、進み具合が見える状態にする
        let codeText = app.staticTexts.matching(NSPredicate(format: "label MATCHES %@", "^[a-z0-9]{5}( [a-z0-9]{1,5})+$")).firstMatch
        XCTAssertTrue(codeText.waitForExistence(timeout: 5))
        let prefix = String(codeText.label.replacingOccurrences(of: " ", with: "").prefix(17))
        app.textFields.firstMatch.typeText(prefix)
        // シミュレーターのキーボードの初回の案内が出ていたら閉じる
        let keyboardTip = app.buttons["Continue"]
        if keyboardTip.waitForExistence(timeout: 1) {
            keyboardTip.tap()
        }
        shot("4_escape")
    }

    func test5Editor() {
        launch(alarms: homeAlarms)
        app.staticTexts["平日・1限がある日"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["アラームを編集"].waitForExistence(timeout: 5))
        shot("5_editor")
    }

    func test6Settings() {
        launch(alarms: homeAlarms)
        app.tabBars.buttons["設定"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["設定"].waitForExistence(timeout: 5))
        shot("6_settings")
    }

    /// 夜: 朝の自分に向けて録音する画面
    func test7Recorder() {
        // 声はコード付きのアラームだけ（1.1〜）。コード付きで録音なしのアラームから開く
        launch(alarms: [alarm(id: morningID, time: time(hour: 6, minute: 30), enabled: true, qr: "okimasho-sample-1",
                              voice: false, label: "1限がある日", weekdays: [2, 3, 4, 5, 6])])
        app.buttons["声を録音"].firstMatch.tap()
        app.buttons["新規録音"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["モチベーションメッセージ"].waitForExistence(timeout: 5))
        shot("7_recorder")
    }

    /// 朝: 解除したあと、前の晩の自分の声が流れる画面（緊急脱出を最後まで入力して出す）
    func test8Playback() {
        launch(alarms: homeAlarms, ringing: morningID)
        app.buttons["コードが手元にない（緊急脱出）"].firstMatch.tap()
        let codeText = app.staticTexts.matching(NSPredicate(format: "label MATCHES %@", "^[a-z0-9]{5}( [a-z0-9]{1,5})+$")).firstMatch
        XCTAssertTrue(codeText.waitForExistence(timeout: 5))
        let keyboardTip = app.buttons["Continue"]
        if keyboardTip.waitForExistence(timeout: 1) {
            keyboardTip.tap()
        }
        app.textFields.firstMatch.typeText(codeText.label.replacingOccurrences(of: " ", with: ""))
        XCTAssertTrue(app.staticTexts["あなたからのメッセージです"].waitForExistence(timeout: 10))
        shot("8_playback")
    }
}
