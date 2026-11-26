//
//  OkimashoTests.swift
//  OkimashoTests
//
//  Created by 池田　聖 on 2025/12/20.
//

import XCTest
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
}
