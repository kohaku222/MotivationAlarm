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
}
