//
//  WakeRecord.swift
//  Okimasho
//
//  起きられたかの記録。コード（QR・バーコード）か緊急脱出でアラームを止めた1回ごとに1件できる。
//  解除の数時間後に通知で「起きられた／二度寝した／記録しない」を聞き、あとから直せる。
//  端末の中（UserDefaults）だけに保存する。分析の形は未定なので、今は記録だけ。
//

import Foundation

struct WakeRecord: Identifiable, Codable, Equatable {
    enum Result: String, Codable, CaseIterable {
        case unanswered
        case awake
        case overslept
        case skipped

        var label: String {
            switch self {
            case .unanswered: return "未回答"
            case .awake: return "起きられた"
            case .overslept: return "二度寝した"
            case .skipped: return "記録しない"
            }
        }

        /// 答えとして選べるもの（未回答以外）
        static let answers: [Result] = [.awake, .overslept, .skipped]
    }

    var id: UUID = UUID()
    var alarmID: UUID
    /// 鳴ったアラームの時刻（"HH:mm"）とラベル。アラームを消したあとも一覧で分かるように写しておく
    var alarmTime: String
    var alarmLabel: String?
    /// 解除した日時
    var dismissedAt: Date
    var result: Result = .unanswered
}

final class WakeRecordStorage: ObservableObject {
    static let shared = WakeRecordStorage()

    /// 古いものから捨てる上限（1日2回でも1年分以上）
    static let maxCount = 800
    private let key = "wakeRecords"
    private let defaults: UserDefaults

    @Published private(set) var records: [WakeRecord] = []

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: key),
           let saved = try? JSONDecoder().decode([WakeRecord].self, from: data) {
            records = saved
        }
    }

    /// 解除したときに呼ぶ。新しい記録を先頭に足して返す
    @discardableResult
    func add(for alarm: Alarm, at date: Date = Date()) -> WakeRecord {
        let record = WakeRecord(alarmID: alarm.id, alarmTime: alarm.timeString, alarmLabel: alarm.label, dismissedAt: date)
        records = Self.adding(record, to: records)
        save()
        print("📝 [WakeRecord] 記録を追加: \(record.alarmTime) id=\(record.id)")
        return record
    }

    func setResult(_ result: WakeRecord.Result, for id: UUID) {
        guard let index = records.firstIndex(where: { $0.id == id }) else {
            print("⚠️ [WakeRecord] 記録が見つかりません: \(id)")
            return
        }
        records[index].result = result
        save()
        print("📝 [WakeRecord] \(records[index].alarmTime) → \(result.label)")
    }

    func record(id: UUID) -> WakeRecord? {
        records.first { $0.id == id }
    }

    /// アプリを開いたときに聞く記録: 聞く時刻を過ぎた最新の未回答。そのあとに別の解除があれば聞かない
    func pendingQuestion(now: Date = Date(), delay: TimeInterval) -> WakeRecord? {
        Self.pendingQuestion(in: records, now: now, delay: delay)
    }

    static func pendingQuestion(in records: [WakeRecord], now: Date, delay: TimeInterval) -> WakeRecord? {
        guard let latest = records.first, latest.result == .unanswered,
              now.timeIntervalSince(latest.dismissedAt) >= delay else { return nil }
        return latest
    }

    static func adding(_ record: WakeRecord, to records: [WakeRecord]) -> [WakeRecord] {
        Array(([record] + records).prefix(maxCount))
    }

    private func save() {
        if let data = try? JSONEncoder().encode(records) {
            defaults.set(data, forKey: key)
        }
    }
}
