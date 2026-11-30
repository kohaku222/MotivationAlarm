//
//  AlarmScheduler.swift
//  Okimasho
//
//  AlarmKit（iOS 26+）でアラームを鳴らす仕組み。
//
//  しつこさの仕組み:
//  1. 本アラーム: 指定した曜日の指定時刻に鳴る（システムが鳴らすので、タスクキル・集中モード・マナーモードでも鳴る）
//     くり返さないアラームは次の1回だけ日時指定で予約し、解除したらオフにする
//  2. 追いかけアラーム: 本アラームの後に一定間隔で鳴る1回限りのアラームを事前に予約しておく
//     （停止時の処理が動かなかった場合や、自動停止した場合の保険）
//  3. 鳴らし直し: QRコード付きのアラームを解除せずに止めたら、少し後にもう一度鳴らす
//  QRコードで解除（またはQRなしアラームを停止）した時点で、追いかけと鳴らし直しをすべて取り消す。
//
//  予約の変更（schedule / cancel / 鳴らし直し / 同期）は serialized() で必ず1つずつ実行する。
//  AlarmKit の予約は await を挟むため、並行に走ると記録と実際の予約がずれるため。
//

import Foundation
import SwiftUI
import AlarmKit
import AppIntents

// MARK: - アラームに付けるメタデータ

struct OkimashoAlarmMetadata: AlarmMetadata {
    /// アプリ側の Alarm.id
    var appAlarmID: UUID
}

// MARK: - スケジューラ

@MainActor
final class AlarmScheduler: ObservableObject {
    static let shared = AlarmScheduler()

    // MARK: 設定値（実機での確認結果に合わせて調整する）

    /// 追いかけアラームの件数
    nonisolated static let followUpCount = 10
    /// 追いかけアラームの間隔（秒）
    nonisolated static let followUpInterval: TimeInterval = 3 * 60
    /// 解除せずに止めたとき、もう一度鳴らすまでの時間（秒）。設定の「猶予時間」
    static var reRingDelay: TimeInterval { TimeInterval(AppSettings.graceSeconds) }
    /// 最後のアラームが鳴り始めてから「鳴動時間帯」とみなす猶予（秒）
    static let windowGrace: TimeInterval = 5 * 60
    /// 解除直後に届いた古い「鳴動中」通知を無視する時間（秒）
    static let dismissGrace: TimeInterval = 10
    /// QR 読み取り画面の制限時間（秒）。この間はアプリ内の音を止める。設定の「猶予時間」
    static var scanTimeLimit: TimeInterval { TimeInterval(AppSettings.graceSeconds) }
    /// 緊急脱出: 正しく1文字進んでから、音が鳴り出すまでの時間（秒）
    static let escapeQuietTime: TimeInterval = 15
    /// 緊急脱出中に AlarmKit の追いかけを後ろ倒しする幅（秒）。残りが半分を切ったら延ばし直す
    static let escapeHoldChunk: TimeInterval = 120
    /// 解除作業の制限時間が切れてから AlarmKit が鳴り始めるまでの余裕（秒）
    static let holdOffMargin: TimeInterval = 10
    /// アラーム音（バンドル内のファイル名）
    static let soundName = "alarm.caf"

    @Published private(set) var authorizationState: AlarmManager.AuthorizationState
    /// 直近の予約エラー（画面に表示する）
    @Published private(set) var lastErrorMessage: String?

    var isAuthorized: Bool { authorizationState == .authorized }

    /// アプリのアラームごとの、AlarmKit 側の予約情報
    private struct Record: Codable {
        /// 追いかけ・鳴らし直しアラームの ID（本アラームの ID はアプリの Alarm.id と同じ）
        var followUpIDs: [UUID] = []
        /// 次の本アラームの鳴動予定時刻
        var windowStart: Date?
        /// 最後の追いかけ・鳴らし直しの予定時刻
        var windowEnd: Date?
    }

    private let manager = AlarmManager.shared
    private let recordsKey = "alarmKitRecords"
    private var records: [UUID: Record] = [:] {
        didSet { saveRecords() }
    }
    /// 予約変更の待ち行列の末尾
    private var queueTail: Task<Void, Never>?
    /// 解除した時刻（解除直後の古い鳴動通知を無視するため）
    private var dismissedAt: [UUID: Date] = [:]

    private init() {
        authorizationState = AlarmManager.shared.authorizationState
        loadRecords()
        observeUpdates()
        log("初期化: 許可状態=\(authorizationState), 記録=\(records.count)件")
    }

    // MARK: - 許可

    func requestAuthorization() async {
        do {
            authorizationState = try await manager.requestAuthorization()
            log("許可リクエスト結果: \(authorizationState)")
        } catch {
            log("⚠️ 許可リクエストエラー: \(error)")
        }
    }

    private func ensureAuthorized() async -> Bool {
        if authorizationState == .notDetermined {
            await requestAuthorization()
        }
        return isAuthorized
    }

    // MARK: - 公開操作（すべて1つずつ順番に実行する）

    /// アラームを（再）予約する。無効なアラームは取り消すだけ。
    func schedule(_ alarm: Alarm) async {
        await serialized { await self.scheduleNow(alarm) }
    }

    /// アラームを（本アラーム・追いかけ・鳴らし直しすべて）取り消す
    func cancel(appAlarmID: UUID) async {
        await serialized { self.cancelNow(appAlarmID: appAlarmID) }
    }

    /// 解除が完了したとき。追いかけ・鳴らし直しを取り消して、次回分を予約し直す。
    /// くり返さないアラームはオフにする。
    func didDismiss(_ alarm: Alarm) async {
        var alarm = alarm
        if alarm.isOneShot {
            AlarmStorage.shared.updateAlarm(id: alarm.id) { $0.isEnabled = false }
            alarm.isEnabled = false
            log("解除完了: \(alarm.timeString)（1回だけ）→ オフにする")
        } else {
            log("解除完了: \(alarm.timeString) → 追いかけを取り消して次回分を予約")
        }
        await serialized { await self.scheduleNow(alarm) }
    }

    /// 解除した瞬間に呼ぶ（同期）。鳴っているものを即座に止め、直後の古い鳴動通知を無視させる。
    /// 次回分の予約し直しは didDismiss で行う。
    func silenceImmediately(appAlarmID: UUID) {
        dismissedAt[appAlarmID] = Date()
        try? manager.stop(id: appAlarmID)
        for id in records[appAlarmID]?.followUpIDs ?? [] {
            try? manager.cancel(id: id)
        }
    }

    /// 解除作業（QR 読み取り・緊急脱出）を始めたとき。
    /// 作業中に AlarmKit の追いかけ・鳴らし直しが割り込まないよう、制限時間の後ろへずらす。
    /// 作業中にアプリを閉じられても、制限時間が切れればまた鳴る。
    func holdOff(appAlarmID: UUID, for duration: TimeInterval) async {
        let until = Date().addingTimeInterval(duration + Self.holdOffMargin)
        await serialized { await self.holdOffNow(appAlarmID: appAlarmID, until: until) }
    }

    /// 後ろ倒し後の追いかけの予定時刻（until から追いかけの間隔で followUpCount 件）
    nonisolated static func holdOffDates(until: Date) -> [Date] {
        (0..<followUpCount).map { until.addingTimeInterval(Double($0) * followUpInterval) }
    }

    /// アプリが前面に来たときに、予約状態をアプリのアラーム一覧に合わせる
    func resyncAll() async {
        await serialized { await self.resyncNow() }
    }

    /// システムの停止ボタンが押されたとき（StopAlarmIntent から呼ばれる）
    func handleSystemStop(kitAlarmID: UUID, appAlarmID: UUID) async {
        try? manager.stop(id: kitAlarmID)
        let storage = AlarmStorage.shared
        guard let alarm = storage.getAlarm(id: appAlarmID) else {
            log("⚠️ 停止: 対応するアラームが見つかりません \(appAlarmID)")
            return
        }
        if alarm.hasQRCode {
            // QR で解除するまで終わらない
            log("停止されたがQR未解除 → 鳴らし直す")
            storage.triggerAlarm(id: alarm.id)
            await serialized { await self.scheduleReRingNow(for: alarm) }
        } else {
            log("QRなしアラームを停止 → 解除完了")
            if storage.ringingAlarmId == alarm.id {
                storage.dismissAlarm()  // 内部で silenceImmediately と didDismiss が呼ばれる
            } else {
                silenceImmediately(appAlarmID: alarm.id)
                await didDismiss(alarm)
            }
        }
    }

    /// 「QRで解除」「アプリを開く」ボタンが押されたとき（OpenAlarmIntent から呼ばれる）
    func handleOpenApp(kitAlarmID: UUID, appAlarmID: UUID) async {
        try? manager.stop(id: kitAlarmID)
        guard let alarm = AlarmStorage.shared.getAlarm(id: appAlarmID) else {
            log("⚠️ アプリを開く: 対応するアラームが見つかりません \(appAlarmID)")
            return
        }
        log("アプリで解除画面を表示: \(alarm.timeString)")
        AlarmStorage.shared.triggerAlarm(id: alarm.id)
        // 解除せずにアプリを閉じられた場合の保険
        await serialized { await self.scheduleReRingNow(for: alarm) }
    }

    // MARK: - 直列実行

    /// 前の操作が終わってから operation を実行し、終わるまで待つ
    private func serialized(_ operation: @escaping @MainActor () async -> Void) async {
        let previous = queueTail
        let task = Task { @MainActor in
            await previous?.value
            await operation()
        }
        queueTail = task
        await task.value
    }

    // MARK: - 実処理（serialized の中からだけ呼ぶ）

    private func scheduleNow(_ alarm: Alarm) async {
        guard alarm.isEnabled else {
            cancelNow(appAlarmID: alarm.id)
            log("無効なので取り消し: \(alarm.timeString)")
            return
        }
        guard await ensureAuthorized() else {
            // 許可がないときは既存の予約に触らない
            lastErrorMessage = "アラームが許可されていないため予約できません"
            log("⚠️ AlarmKit が許可されていないため予約できません")
            return
        }
        // 鳴動予定時刻は予約処理（await）の前に確定させる
        guard let nextFire = nextFireDate(for: alarm) else {
            log("⚠️ 次の鳴動時刻を計算できません")
            return
        }
        cancelNow(appAlarmID: alarm.id)

        // 1. 本アラーム（選んだ曜日にくり返す。くり返さないなら次の1回だけ）
        let mainSchedule: AlarmKit.Alarm.Schedule
        if alarm.isOneShot {
            mainSchedule = .fixed(nextFire)
        } else {
            let relative = AlarmKit.Alarm.Schedule.Relative(
                time: .init(hour: alarm.hour, minute: alarm.minute),
                repeats: .weekly(alarm.weekdays.sorted().map(Self.localeWeekday))
            )
            mainSchedule = .relative(relative)
        }
        guard await scheduleKitAlarm(id: alarm.id, schedule: mainSchedule, for: alarm) else {
            lastErrorMessage = "\(alarm.timeString) のアラームを予約できませんでした"
            return
        }

        // 2. 次の鳴動に対する追いかけアラーム
        var record = Record(windowStart: nextFire, windowEnd: nextFire)
        records[alarm.id] = record
        for i in 1...Self.followUpCount {
            let date = nextFire.addingTimeInterval(Double(i) * Self.followUpInterval)
            let id = UUID()
            guard await scheduleKitAlarm(id: id, schedule: .fixed(date), for: alarm) else {
                lastErrorMessage = "追いかけアラームの一部を予約できませんでした（\(i - 1)/\(Self.followUpCount)件）"
                break
            }
            record.followUpIDs.append(id)
            record.windowEnd = date
            records[alarm.id] = record
        }
        if record.followUpIDs.count == Self.followUpCount {
            lastErrorMessage = nil
        }
        log("予約完了: \(alarm.timeString)（\(alarm.repeatDescription)）次回=\(nextFire.formatted()) 追いかけ=\(record.followUpIDs.count)件")
    }

    private func cancelNow(appAlarmID: UUID) {
        try? manager.cancel(id: appAlarmID)
        for id in records[appAlarmID]?.followUpIDs ?? [] {
            try? manager.cancel(id: id)
        }
        records[appAlarmID] = nil
    }

    private func holdOffNow(appAlarmID: UUID, until: Date) async {
        guard let alarm = AlarmStorage.shared.getAlarm(id: appAlarmID) else {
            log("⚠️ 後ろ倒し: 対応するアラームが見つかりません \(appAlarmID)")
            return
        }
        // 鳴っているものを止め、予約済みの追いかけ・鳴らし直しを取り消す（本アラームのくり返しの予約は残す）
        try? manager.stop(id: appAlarmID)
        var record = records[appAlarmID] ?? Record(windowStart: Date())
        for id in record.followUpIDs {
            try? manager.cancel(id: id)
        }
        record.followUpIDs = []
        records[appAlarmID] = record

        for date in Self.holdOffDates(until: until) {
            let id = UUID()
            guard await scheduleKitAlarm(id: id, schedule: .fixed(date), for: alarm) else {
                lastErrorMessage = "解除作業後のアラームを予約できませんでした"
                break
            }
            record.followUpIDs.append(id)
            record.windowEnd = date
            records[appAlarmID] = record
        }
        log("解除作業中のため後ろ倒し: 次=\(until.formatted(date: .omitted, time: .standard)) 件数=\(record.followUpIDs.count)")
    }

    private func scheduleReRingNow(for alarm: Alarm) async {
        let date = Date().addingTimeInterval(Self.reRingDelay)
        let id = UUID()
        guard await scheduleKitAlarm(id: id, schedule: .fixed(date), for: alarm) else {
            lastErrorMessage = "鳴らし直しを予約できませんでした"
            return
        }
        var record = records[alarm.id] ?? Record(windowStart: Date())
        record.followUpIDs.append(id)
        record.windowEnd = max(record.windowEnd ?? date, date)
        records[alarm.id] = record
        log("鳴らし直しを予約: \(date.formatted(date: .omitted, time: .standard))")
    }

    private func resyncNow() async {
        let storage = AlarmStorage.shared
        if storage.isRinging {
            log("鳴動中のため同期をスキップ")
            return
        }
        let kitAlarms = (try? manager.alarms) ?? []

        // 今まさに鳴っているアラームがあれば、解除画面を出す（QR を迂回させない）
        for kitAlarm in kitAlarms where kitAlarm.state == .alerting {
            if let appID = appAlarmID(for: kitAlarm.id), !isRecentlyDismissed(appID) {
                log("鳴動中のアラームを検知 → 解除画面を表示")
                storage.triggerAlarm(id: appID)
                return
            }
        }

        // 鳴動時間帯の途中でアプリを開いた（＝まだ解除していない）なら、解除画面を出す
        let now = Date()
        for alarm in storage.alarms where alarm.isEnabled && !isRecentlyDismissed(alarm.id) {
            if let record = records[alarm.id],
               let start = record.windowStart, let end = record.windowEnd,
               start <= now, now <= end.addingTimeInterval(Self.windowGrace) {
                log("鳴動時間帯の途中 → 解除画面を表示: \(alarm.timeString)")
                storage.triggerAlarm(id: alarm.id)
                return
            }
        }

        for var alarm in storage.alarms {
            // くり返さないアラームが、アプリを開かないうちに鳴り終わっていたらオフにする
            // （鳴動時間帯が過ぎていて、AlarmKit に本アラームの予約が残っていない場合だけ。許可がないときは判断しない）
            if alarm.isOneShot, alarm.isEnabled, isAuthorized,
               let end = records[alarm.id]?.windowEnd,
               end.addingTimeInterval(Self.windowGrace) < now,
               !kitAlarms.contains(where: { $0.id == alarm.id }) {
                storage.updateAlarm(id: alarm.id) { $0.isEnabled = false }
                alarm.isEnabled = false
                log("1回だけのアラームが鳴り終わっていたのでオフにする: \(alarm.timeString)")
            }
            await scheduleNow(alarm)
        }

        // どのアラームにも属さない予約を掃除する（直列実行中なので、予約途中のものは存在しない）
        let knownIDs = Set(storage.alarms.map(\.id) + records.values.flatMap(\.followUpIDs))
        for kitAlarm in (try? manager.alarms) ?? [] where !knownIDs.contains(kitAlarm.id) {
            try? manager.cancel(id: kitAlarm.id)
            log("不明な予約を削除: \(kitAlarm.id)")
        }
        log("同期完了: アラーム\(storage.alarms.count)件")
    }

    /// AlarmKit にアラームを1件予約する
    private func scheduleKitAlarm(id: UUID, schedule: AlarmKit.Alarm.Schedule, for alarm: Alarm) async -> Bool {
        let title = alarm.label ?? "起きる時間です！"
        let alert = AlarmPresentation.Alert(
            title: LocalizedStringResource(stringLiteral: title),
            secondaryButton: AlarmButton(
                text: alarm.hasQRCode ? "スキャンして解除" : "アプリを開く",
                textColor: .white,
                systemImageName: alarm.hasQRCode ? "qrcode.viewfinder" : "alarm"
            ),
            secondaryButtonBehavior: .custom
        )
        let attributes = AlarmAttributes<OkimashoAlarmMetadata>(
            presentation: AlarmPresentation(alert: alert),
            metadata: OkimashoAlarmMetadata(appAlarmID: alarm.id),
            tintColor: .orange
        )
        let configuration = AlarmManager.AlarmConfiguration<OkimashoAlarmMetadata>.alarm(
            schedule: schedule,
            attributes: attributes,
            stopIntent: StopAlarmIntent(kitAlarmID: id, appAlarmID: alarm.id),
            secondaryIntent: OpenAlarmIntent(kitAlarmID: id, appAlarmID: alarm.id),
            sound: .named(Self.soundName)
        )
        do {
            _ = try await manager.schedule(id: id, configuration: configuration)
            return true
        } catch {
            log("⚠️ 予約エラー(\(id)): \(error)")
            return false
        }
    }

    // MARK: - 監視

    private func observeUpdates() {
        Task { [weak self] in
            guard let self else { return }
            for await state in self.manager.authorizationUpdates {
                self.authorizationState = state
                self.log("許可状態の変更: \(state)")
            }
        }
        Task { [weak self] in
            guard let self else { return }
            for await kitAlarms in self.manager.alarmUpdates {
                self.handleAlarmUpdates(kitAlarms)
            }
        }
    }

    /// アプリが起動している間にアラームが鳴り始めたら、アプリ側も鳴動状態にする
    private func handleAlarmUpdates(_ kitAlarms: [AlarmKit.Alarm]) {
        let storage = AlarmStorage.shared
        for kitAlarm in kitAlarms where kitAlarm.state == .alerting {
            guard let appID = appAlarmID(for: kitAlarm.id), !isRecentlyDismissed(appID) else { continue }
            if storage.ringingAlarmId != appID {
                log("鳴動を検知: \(kitAlarm.id)")
                storage.triggerAlarm(id: appID)
            }
        }
    }

    // MARK: - ヘルパー

    private func appAlarmID(for kitAlarmID: UUID) -> UUID? {
        if AlarmStorage.shared.getAlarm(id: kitAlarmID) != nil {
            return kitAlarmID
        }
        return records.first { $0.value.followUpIDs.contains(kitAlarmID) }?.key
    }

    private func isRecentlyDismissed(_ appAlarmID: UUID) -> Bool {
        guard let date = dismissedAt[appAlarmID] else { return false }
        return Date().timeIntervalSince(date) < Self.dismissGrace
    }

    private func nextFireDate(for alarm: Alarm) -> Date? {
        alarm.nextFireDate(after: Date())
    }

    /// Calendar の weekday（1=日 〜 7=土）を AlarmKit の曜日に変換する
    nonisolated private static func localeWeekday(_ weekday: Int) -> Locale.Weekday {
        let days: [Locale.Weekday] = [.sunday, .monday, .tuesday, .wednesday, .thursday, .friday, .saturday]
        return days[(weekday - 1) % 7]
    }

    private func saveRecords() {
        do {
            let data = try JSONEncoder().encode(records)
            UserDefaults.standard.set(data, forKey: recordsKey)
        } catch {
            log("⚠️ 記録の保存エラー: \(error)")
        }
    }

    private func loadRecords() {
        guard let data = UserDefaults.standard.data(forKey: recordsKey) else { return }
        do {
            records = try JSONDecoder().decode([UUID: Record].self, from: data)
        } catch {
            log("⚠️ 記録の読み込みエラー: \(error)")
        }
    }

    private func log(_ message: String) {
        print("⏰ [AlarmScheduler] \(message)")
    }
}

// MARK: - App Intents（アラームのボタンから呼ばれる）

/// システムの停止ボタン
struct StopAlarmIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "アラームを停止"
    static let description = IntentDescription("鳴っているアラームを停止します")
    static let isDiscoverable = false

    @Parameter(title: "AlarmKit ID") var kitAlarmID: String
    @Parameter(title: "Alarm ID") var appAlarmID: String

    init() {
        kitAlarmID = ""
        appAlarmID = ""
    }

    init(kitAlarmID: UUID, appAlarmID: UUID) {
        self.kitAlarmID = kitAlarmID.uuidString
        self.appAlarmID = appAlarmID.uuidString
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        print("⏰ [StopAlarmIntent] 実行 kit=\(kitAlarmID) app=\(appAlarmID)")
        if let kitID = UUID(uuidString: kitAlarmID), let appID = UUID(uuidString: appAlarmID) {
            await AlarmScheduler.shared.handleSystemStop(kitAlarmID: kitID, appAlarmID: appID)
        }
        return .result()
    }
}

/// 「QRで解除」「アプリを開く」ボタン（アプリを開いて解除画面を出す）
struct OpenAlarmIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "解除画面を開く"
    static let description = IntentDescription("アプリを開いてアラームの解除画面を表示します")
    static let isDiscoverable = false
    static let openAppWhenRun = true

    @Parameter(title: "AlarmKit ID") var kitAlarmID: String
    @Parameter(title: "Alarm ID") var appAlarmID: String

    init() {
        kitAlarmID = ""
        appAlarmID = ""
    }

    init(kitAlarmID: UUID, appAlarmID: UUID) {
        self.kitAlarmID = kitAlarmID.uuidString
        self.appAlarmID = appAlarmID.uuidString
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        print("⏰ [OpenAlarmIntent] 実行 kit=\(kitAlarmID) app=\(appAlarmID)")
        if let kitID = UUID(uuidString: kitAlarmID), let appID = UUID(uuidString: appAlarmID) {
            await AlarmScheduler.shared.handleOpenApp(kitAlarmID: kitID, appAlarmID: appID)
        }
        return .result()
    }
}
