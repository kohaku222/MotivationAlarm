//
//  OkimashoTests.swift
//  OkimashoTests
//
//  Created by 池田　聖 on 2025/12/20.
//

import XCTest
import AVFoundation
@testable import Okimasho

final class OkimashoTests: XCTestCase {

    // MARK: - 保存済みコードの使用中判定

    func testAlarmsUsingCodeReturnsOnlyMatchingAlarms() {
        let a = Alarm(time: Date(), qrCode: "fridge")
        let b = Alarm(time: Date(), qrCode: "door")
        let c = Alarm(time: Date(), qrCode: "fridge")
        let d = Alarm(time: Date(), qrCode: nil)

        let result = AlarmStorage.alarms(in: [a, b, c, d], using: "fridge")

        XCTAssertEqual(result.map(\.id), [a.id, c.id])
    }

    func testAlarmsUsingCodeIncludesDisabledAlarms() {
        // オフのアラームも、オンに戻せば同じQRで解除するので「使用中」扱い
        let a = Alarm(time: Date(), isEnabled: false, qrCode: "fridge")

        let result = AlarmStorage.alarms(in: [a], using: "fridge")

        XCTAssertEqual(result.map(\.id), [a.id])
    }

    func testAlarmsUsingCodeReturnsEmptyWhenUnused() {
        let a = Alarm(time: Date(), qrCode: "door")

        XCTAssertTrue(AlarmStorage.alarms(in: [a], using: "fridge").isEmpty)
    }

    // MARK: - 鳴動中の記録の復元

    func testRestoredRingingIDIsKeptOnlyIfAlarmStillExists() {
        let a = Alarm(time: Date())
        XCTAssertEqual(AlarmStorage.restoredRingingID(saved: a.id.uuidString, alarms: [a]), a.id)
        // 削除されたアラームを指していたら復元しない（設定が「ロック中」のまま固まるのを防ぐ）
        XCTAssertNil(AlarmStorage.restoredRingingID(saved: UUID().uuidString, alarms: [a]))
        XCTAssertNil(AlarmStorage.restoredRingingID(saved: nil, alarms: [a]))
        XCTAssertNil(AlarmStorage.restoredRingingID(saved: "broken", alarms: [a]))
    }

    // MARK: - 使用中の録音

    func testAlarmsUsingRecordingMatchesByFileName() {
        // アラームは録音のフルパスを持つが、端末内の場所が変わってもファイル名で判定する
        let a = Alarm(time: Date(), voiceRecordingURL: URL(fileURLWithPath: "/old/path/rec_1.m4a"))
        let b = Alarm(time: Date(), isEnabled: false, voiceRecordingURL: URL(fileURLWithPath: "/new/path/rec_1.m4a"))
        let c = Alarm(time: Date(), voiceRecordingURL: URL(fileURLWithPath: "/new/path/rec_2.m4a"))
        let d = Alarm(time: Date())

        let result = AlarmStorage.alarms(in: [a, b, c, d], usingRecording: "rec_1.m4a")

        XCTAssertEqual(result.map(\.id), [a.id, b.id])
    }

    func testDecodingRebasesRecordingURLToCurrentDocuments() throws {
        // アプリの更新・入れ直しで保存場所が変わっても、ファイル名から今の Documents を指す
        let old = Alarm(time: Date(), voiceRecordingURL: URL(fileURLWithPath: "/var/old-container/Documents/rec_1.m4a"))
        let data = try JSONEncoder().encode(old)

        let decoded = try JSONDecoder().decode(Alarm.self, from: data)

        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        XCTAssertEqual(decoded.voiceRecordingURL, documents.appendingPathComponent("rec_1.m4a"))
    }

    // MARK: - 緊急脱出の静かな時間

    func testEscapeQuietWindowExtendsOnlyWhenProgressIsMade() {
        let start = Date(timeIntervalSince1970: 0)
        var window = EscapeQuietWindow(limit: 15, start: start)
        XCTAssertEqual(window.remaining(at: start), 15)

        // 10秒後に2文字正しく進んだ → そこから15秒
        XCTAssertTrue(window.registerProgress(correctCount: 2, at: start.addingTimeInterval(10)))
        XCTAssertEqual(window.remaining(at: start.addingTimeInterval(10)), 15)

        // 間違えた・消した（正しい文字数が増えない）→ 延びない
        XCTAssertFalse(window.registerProgress(correctCount: 2, at: start.addingTimeInterval(20)))
        XCTAssertFalse(window.registerProgress(correctCount: 1, at: start.addingTimeInterval(21)))
        XCTAssertEqual(window.remaining(at: start.addingTimeInterval(21)), 4)

        // 消したあと打ち直しても、一番進んだところを超えるまでは延びない
        XCTAssertFalse(window.registerProgress(correctCount: 2, at: start.addingTimeInterval(22)))
        XCTAssertTrue(window.registerProgress(correctCount: 3, at: start.addingTimeInterval(23)))

        // 時間切れ
        XCTAssertTrue(window.isExpired(at: start.addingTimeInterval(23 + 15)))
        XCTAssertEqual(window.remaining(at: start.addingTimeInterval(100)), 0)
    }

    // MARK: - 緊急脱出の文字列

    func testEscapeCodeHasFixedLengthAndUnambiguousCharacters() {
        let code = EscapeCode.random()

        XCTAssertEqual(code.text.count, EscapeCode.length)
        XCTAssertTrue(code.text.allSatisfy { EscapeCode.characters.contains($0) })
        // 見間違えやすい文字は使わない
        XCTAssertFalse(code.text.contains { "0o1lI".contains($0) })
    }

    func testEscapeCodeIsDifferentEachTime() {
        XCTAssertNotEqual(EscapeCode.random().text, EscapeCode.random().text)
    }

    func testEscapeCodeMatchingIgnoresSpacesAndCase() {
        let code = EscapeCode(text: "abcde23456")

        XCTAssertTrue(code.isComplete("ABCDE 23456"))
        XCTAssertFalse(code.isComplete("abcde2345"))
        XCTAssertEqual(code.correctPrefixCount("abcXe"), 3)
        XCTAssertFalse(code.hasMistake("abc de"))
        XCTAssertTrue(code.hasMistake("abX"))
    }

    // MARK: - 解除作業中の後ろ倒し

    func testHoldOffDatesStartAtUntilAndFollowTheInterval() {
        let until = Date(timeIntervalSince1970: 1_000)

        let dates = AlarmScheduler.holdOffDates(until: until)

        XCTAssertEqual(dates.count, AlarmScheduler.followUpCount)
        XCTAssertEqual(dates.first, until)
        XCTAssertEqual(dates[1].timeIntervalSince(dates[0]), AlarmScheduler.followUpInterval)
    }

    // MARK: - 曜日・くり返し

    /// 日本時間の固定カレンダー（テストの結果がタイムゾーンで変わらないように）
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Tokyo")!
        return calendar
    }

    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }

    /// 指定した時刻に鳴るアラーム
    private func alarm(hour: Int, minute: Int, weekdays: Set<Int>, isEnabled: Bool = true, qrCode: String? = "qr") -> Alarm {
        Alarm(time: date(2026, 1, 1, hour, minute), isEnabled: isEnabled, qrCode: qrCode, weekdays: weekdays)
    }

    // 2026-11-30 は月曜日
    func testNextFireDateEveryDayIsTodayIfTimeIsAhead() {
        let a = alarm(hour: 7, minute: 0, weekdays: Alarm.everyDay)
        XCTAssertEqual(a.nextFireDate(after: date(2026, 11, 30, 6, 0), calendar: calendar), date(2026, 11, 30, 7, 0))
    }

    func testNextFireDateEveryDayIsTomorrowIfTimeHasPassed() {
        let a = alarm(hour: 7, minute: 0, weekdays: Alarm.everyDay)
        XCTAssertEqual(a.nextFireDate(after: date(2026, 11, 30, 7, 0), calendar: calendar), date(2026, 12, 1, 7, 0))
    }

    func testNextFireDateSkipsDaysNotSelected() {
        // 平日のみ。金曜 8:00 の次は月曜 7:00
        let a = alarm(hour: 7, minute: 0, weekdays: Alarm.weekdaysOnly)
        XCTAssertEqual(a.nextFireDate(after: date(2026, 12, 4, 8, 0), calendar: calendar), date(2026, 12, 7, 7, 0))
    }

    func testNextFireDateOneShotIsNextMatchingTime() {
        let a = alarm(hour: 7, minute: 0, weekdays: [])
        XCTAssertTrue(a.isOneShot)
        XCTAssertEqual(a.nextFireDate(after: date(2026, 11, 30, 23, 0), calendar: calendar), date(2026, 12, 1, 7, 0))
    }

    func testRepeatDescription() {
        XCTAssertEqual(alarm(hour: 7, minute: 0, weekdays: Alarm.everyDay).repeatDescription, "毎日")
        XCTAssertEqual(alarm(hour: 7, minute: 0, weekdays: Alarm.weekdaysOnly).repeatDescription, "平日")
        XCTAssertEqual(alarm(hour: 7, minute: 0, weekdays: Alarm.weekend).repeatDescription, "週末")
        XCTAssertEqual(alarm(hour: 7, minute: 0, weekdays: []).repeatDescription, "1回だけ")
        // 月曜始まりで並べる
        XCTAssertEqual(alarm(hour: 7, minute: 0, weekdays: [1, 2, 4]).repeatDescription, "月・水・日")
    }

    func testDecodingOldAlarmWithoutWeekdaysRepeatsEveryDay() throws {
        // 曜日が入る前に保存されたデータは「毎日」として読む
        let old = Alarm(time: Date(), label: "old")
        var json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(old)) as! [String: Any]
        json.removeValue(forKey: "weekdays")
        let data = try JSONSerialization.data(withJSONObject: json)

        let decoded = try JSONDecoder().decode(Alarm.self, from: data)

        XCTAssertEqual(decoded.weekdays, Alarm.everyDay)
        XCTAssertEqual(decoded.label, "old")
    }

    // MARK: - 起床前ロック

    func testLockedWithinLeadTimeBeforeNextFire() {
        let a = alarm(hour: 7, minute: 0, weekdays: Alarm.everyDay)
        XCTAssertTrue(a.isLocked(at: date(2026, 11, 30, 6, 30), leadTime: 3600, calendar: calendar))
        XCTAssertTrue(a.isLocked(at: date(2026, 11, 30, 6, 0), leadTime: 3600, calendar: calendar))
        XCTAssertFalse(a.isLocked(at: date(2026, 11, 30, 5, 59), leadTime: 3600, calendar: calendar))
    }

    func testNotLockedWhenDisabledOrLockIsOff() {
        let off = alarm(hour: 7, minute: 0, weekdays: Alarm.everyDay, isEnabled: false)
        XCTAssertFalse(off.isLocked(at: date(2026, 11, 30, 6, 30), leadTime: 3600, calendar: calendar))
        let on = alarm(hour: 7, minute: 0, weekdays: Alarm.everyDay)
        XCTAssertFalse(on.isLocked(at: date(2026, 11, 30, 6, 30), leadTime: 0, calendar: calendar))
    }

    func testNotLockedWithoutQRCode() {
        // QR なしのアラームは鳴っても1タップで止まる普通のアラームなので、事前にロックしない
        let a = alarm(hour: 7, minute: 0, weekdays: Alarm.everyDay, qrCode: nil)
        XCTAssertFalse(a.isLocked(at: date(2026, 11, 30, 6, 30), leadTime: 3600, calendar: calendar))
    }

    func testNotLockedOnDayWhenAlarmDoesNotRing() {
        // 平日のみのアラームは、日曜 6:30 にはロックしない（次に鳴るのは月曜）
        let a = alarm(hour: 7, minute: 0, weekdays: Alarm.weekdaysOnly)
        XCTAssertFalse(a.isLocked(at: date(2026, 12, 6, 6, 30), leadTime: 3600, calendar: calendar))
    }

    // MARK: - 次のアラームの表示

    func testCountdownText() {
        let now = date(2026, 11, 30, 0, 48)
        XCTAssertEqual(Alarm.countdownText(from: now, to: date(2026, 11, 30, 7, 0)), "あと6時間12分")
        XCTAssertEqual(Alarm.countdownText(from: now, to: date(2026, 11, 30, 1, 0)), "あと12分")
        XCTAssertEqual(Alarm.countdownText(from: now, to: now.addingTimeInterval(30)), "まもなく")
    }

    func testDayLabel() {
        let now = date(2026, 11, 30, 22, 0)  // 月曜
        XCTAssertEqual(Alarm.dayLabel(for: date(2026, 11, 30, 23, 0), now: now, calendar: calendar), "今日")
        XCTAssertEqual(Alarm.dayLabel(for: date(2026, 12, 1, 7, 0), now: now, calendar: calendar), "明日")
        XCTAssertEqual(Alarm.dayLabel(for: date(2026, 12, 3, 7, 0), now: now, calendar: calendar), "木曜")
    }

    // MARK: - 設定

    func testSettingLabels() {
        XCTAssertEqual(AppSettings.lockLeadLabel(0), "オフ")
        XCTAssertEqual(AppSettings.lockLeadLabel(60), "1時間前")
        XCTAssertEqual(AppSettings.lockLeadLabel(90), "1時間30分前")
        XCTAssertEqual(AppSettings.lockLeadLabel(30), "30分前")
        XCTAssertEqual(AppSettings.graceLabel(30), "30秒")
        XCTAssertEqual(AppSettings.graceLabel(90), "1分30秒")
        XCTAssertEqual(AppSettings.graceLabel(120), "2分")
    }

    // MARK: - 寝る前の録音リマインド

    private func voice(_ name: String) -> URL {
        URL(fileURLWithPath: "/tmp/\(name).m4a")
    }

    /// 結果を (日時, 種類, アラーム) で返す。種類は "voice" / "missing" / "code"
    private func plan(_ alarms: [Alarm], played: Set<String> = [], bedtime: Int = 23 * 60 + 30,
                      now: Date, lastNeedsCode: Date? = nil, nights: Int = 3) -> [(date: Date, kind: String, alarm: Alarm?)] {
        ReminderNotifications.plan(alarms: alarms, played: played, bedtimeMinutes: bedtime, now: now,
                                   lastNeedsCode: lastNeedsCode, nights: nights, calendar: calendar)
            .map { entry in
                switch entry.kind {
                case .recordVoice(let a): return (entry.date, "voice", a)
                case .missingAlarm: return (entry.date, "missing", nil)
                case .needsCode(let a): return (entry.date, "code", a)
                }
            }
    }

    func testReminderComesBeforeBedtimeWhenNextAlarmHasNoVoice() {
        // 月曜 20:00。寝る時刻 23:30 → 23:00 に、翌朝 7:00 のアラームのために知らせる
        let a = alarm(hour: 7, minute: 0, weekdays: Alarm.everyDay)
        let result = plan([a], now: date(2026, 11, 30, 20, 0))
        XCTAssertEqual(result.first?.date, date(2026, 11, 30, 23, 0))
        XCTAssertEqual(result.first?.alarm?.id, a.id)
        XCTAssertEqual(result.count, 3)
    }

    func testNoReminderTonightWhenVoiceIsFresh() {
        // まだ聞いていない声 → 今夜は出さない。明日の朝に聞くので、明日の夜からは出す
        var a = alarm(hour: 7, minute: 0, weekdays: Alarm.everyDay)
        a.voiceRecordingURL = voice("fresh")
        let result = plan([a], now: date(2026, 11, 30, 20, 0))
        XCTAssertEqual(result.first?.date, date(2026, 12, 1, 23, 0))
    }

    func testReminderTonightWhenVoiceWasAlreadyHeard() {
        var a = alarm(hour: 7, minute: 0, weekdays: Alarm.everyDay)
        a.voiceRecordingURL = voice("old")
        let result = plan([a], played: ["old.m4a"], now: date(2026, 11, 30, 20, 0))
        XCTAssertEqual(result.first?.date, date(2026, 11, 30, 23, 0))
    }

    func testMissingAlarmReminderWhenNoAlarmTheNextMorning() {
        // 平日だけのアラーム。金曜・土曜の夜は「明日のアラームが入っていない」、日曜の夜は声のリマインド
        let a = alarm(hour: 7, minute: 0, weekdays: Alarm.weekdaysOnly)
        let result = plan([a], now: date(2026, 12, 4, 20, 0))  // 金曜
        XCTAssertEqual(result.map(\.date), [date(2026, 12, 4, 23, 0), date(2026, 12, 5, 23, 0), date(2026, 12, 6, 23, 0)])
        XCTAssertNil(result[0].alarm)
        XCTAssertNil(result[1].alarm)
        XCTAssertEqual(result[2].alarm?.id, a.id)
        XCTAssertEqual(result.map(\.kind), ["missing", "missing", "voice"])
    }

    func testMissingAlarmReminderWhenAllAlarmsAreOff() {
        let a = alarm(hour: 7, minute: 0, weekdays: Alarm.everyDay, isEnabled: false)
        let result = plan([a], now: date(2026, 11, 30, 20, 0))
        XCTAssertEqual(result.first?.date, date(2026, 11, 30, 23, 0))
        XCTAssertNotNil(result.first)
        XCTAssertNil(result.first?.alarm)
    }

    func testCodeGuideAtMostWeeklyWhenOnlyAlarmsWithoutCode() {
        // コードなしのアラームだけ → コードと声の登録を案内。7日に1回だけ（今夜と1週間後）
        let a = alarm(hour: 7, minute: 0, weekdays: Alarm.everyDay, qrCode: nil)
        let result = plan([a], now: date(2026, 11, 30, 20, 0), nights: 7)
        XCTAssertEqual(result.map(\.kind), ["code", "code"])
        XCTAssertEqual(result.map(\.date), [date(2026, 11, 30, 23, 0), date(2026, 12, 7, 23, 0)])
        XCTAssertEqual(result.first?.alarm?.id, a.id)
    }

    func testCodeGuideWaitsAWeekSinceLastOne() {
        let a = alarm(hour: 7, minute: 0, weekdays: Alarm.everyDay, qrCode: nil)
        // 前回は2日前の夜 → 次は5日後の夜
        let result = plan([a], now: date(2026, 11, 30, 20, 0), lastNeedsCode: date(2026, 11, 28, 23, 0), nights: 7)
        XCTAssertEqual(result.map(\.date), [date(2026, 12, 5, 23, 0)])
    }

    func testReminderSkipsAlarmWithoutCodeAndUsesCodeAlarm() {
        // 6:00 はコードなし、7:00 はコード付き → 7:00 のアラームに声を勧める
        let plain = alarm(hour: 6, minute: 0, weekdays: Alarm.everyDay, qrCode: nil)
        let coded = alarm(hour: 7, minute: 0, weekdays: Alarm.everyDay)
        let result = plan([plain, coded], now: date(2026, 11, 30, 20, 0))
        XCTAssertEqual(result.first?.alarm?.id, coded.id)
    }

    func testReminderAfterMidnightBedtime() {
        // 寝る時刻 0:30 → 0:00 に知らせる（日付は次の日）
        let a = alarm(hour: 7, minute: 0, weekdays: Alarm.everyDay)
        let result = plan([a], bedtime: 30, now: date(2026, 11, 30, 20, 0))
        XCTAssertEqual(result.first?.date, date(2026, 12, 1, 0, 0))
    }

    func testReminderSkipsTimeAlreadyPassed() {
        let a = alarm(hour: 7, minute: 0, weekdays: Alarm.everyDay)
        let result = plan([a], now: date(2026, 11, 30, 23, 10))
        XCTAssertEqual(result.first?.date, date(2026, 12, 1, 23, 0))
    }

    // MARK: - 起床の記録

    private func record(minutesAgo: Double, result: WakeRecord.Result = .unanswered, now: Date) -> WakeRecord {
        WakeRecord(alarmID: UUID(), alarmTime: "07:00", alarmLabel: nil,
                   dismissedAt: now.addingTimeInterval(-minutesAgo * 60), result: result)
    }

    func testPendingQuestionAfterDelay() {
        let now = date(2026, 12, 1, 10, 0)
        let delay: TimeInterval = 2 * 3600
        XCTAssertNotNil(WakeRecordStorage.pendingQuestion(in: [record(minutesAgo: 121, now: now)], now: now, delay: delay))
        XCTAssertNil(WakeRecordStorage.pendingQuestion(in: [record(minutesAgo: 60, now: now)], now: now, delay: delay))
        XCTAssertNil(WakeRecordStorage.pendingQuestion(in: [record(minutesAgo: 300, result: .awake, now: now)], now: now, delay: delay))
        XCTAssertNil(WakeRecordStorage.pendingQuestion(in: [], now: now, delay: delay))
    }

    func testPendingQuestionOnlyForLatestRecord() {
        // 新しい解除があれば、前の未回答は聞かない
        let now = date(2026, 12, 1, 10, 0)
        let records = [record(minutesAgo: 30, now: now), record(minutesAgo: 600, now: now)]
        XCTAssertNil(WakeRecordStorage.pendingQuestion(in: records, now: now, delay: 2 * 3600))
    }

    func testWakeRecordsKeepNewestFirstWithinLimit() {
        let now = date(2026, 12, 1, 10, 0)
        let old = (0..<WakeRecordStorage.maxCount).map { record(minutesAgo: Double($0 + 1), now: now) }
        let newest = record(minutesAgo: 0, now: now)
        let result = WakeRecordStorage.adding(newest, to: old)
        XCTAssertEqual(result.count, WakeRecordStorage.maxCount)
        XCTAssertEqual(result.first?.id, newest.id)
        XCTAssertEqual(result.last?.id, old[WakeRecordStorage.maxCount - 2].id)
    }

    func testWakeRecordStorageSavesAndEditsResult() {
        let defaults = UserDefaults(suiteName: "wake-record-test-\(UUID())")!
        let storage = WakeRecordStorage(defaults: defaults)
        let a = alarm(hour: 7, minute: 0, weekdays: Alarm.everyDay)
        let added = storage.add(for: a, at: date(2026, 12, 1, 7, 5))
        storage.setResult(.overslept, for: added.id)
        // 読み込み直しても残っている
        let reloaded = WakeRecordStorage(defaults: defaults)
        XCTAssertEqual(reloaded.records.first?.result, .overslept)
        XCTAssertEqual(reloaded.records.first?.alarmTime, a.timeString)
    }

    // MARK: - アラーム音

    func testOldAlarmWithoutSoundUsesStandardSound() throws {
        let json = #"{"id":"\#(UUID().uuidString)","time":0,"isEnabled":true}"#
        let alarm = try JSONDecoder().decode(Alarm.self, from: Data(json.utf8))
        XCTAssertEqual(alarm.sound, .standard)
    }

    func testUnknownSoundFallsBackToStandard() throws {
        let json = #"{"id":"\#(UUID().uuidString)","time":0,"isEnabled":true,"sound":"removed_sound"}"#
        let alarm = try JSONDecoder().decode(Alarm.self, from: Data(json.utf8))
        XCTAssertEqual(alarm.sound, .standard)
    }

    func testSoundIsSavedAndLoaded() throws {
        let alarm = Alarm(time: Date(), sound: .turkish)
        let decoded = try JSONDecoder().decode(Alarm.self, from: JSONEncoder().encode(alarm))
        XCTAssertEqual(decoded.sound, .turkish)
    }

    func testEverySoundFileIsInTheAppAndUnder30Seconds() throws {
        for sound in AlarmSound.allCases {
            let url = try XCTUnwrap(sound.url, "\(sound.fileName) がアプリに入っていない")
            let player = try AVAudioPlayer(contentsOf: url)
            XCTAssertLessThan(player.duration, 30, "\(sound.fileName) は30秒未満にする")
        }
    }
}
