//
//  ReminderNotifications.swift
//  Okimasho
//
//  端末の中だけで完結する通知（ローカル通知）。外部には何も送らない。
//  1. 寝る前の録音リマインド: 寝る時刻の30分前に「明日の朝の自分に声を残そう」と知らせる。
//     明日のコード付きアラームの声が「もう聞いた声」か「声なし」の夜だけ出す。タップすると録音画面が開く。
//     明日のアラームが1つも入っていない夜は入れ忘れの確認、コードなしのアラームだけの夜は
//     コードと声の登録の案内（週1回まで）を出す（どちらもタップでアラーム一覧）。
//  2. 起きられたかの質問: コードか緊急脱出で解除した2時間後に、通知のボタンで答えてもらう。
//

import Foundation
import UserNotifications

@MainActor
final class ReminderNotifications: NSObject, ObservableObject {
    static let shared = ReminderNotifications()

    // MARK: 設定

    static let enabledKey = "bedtimeReminderEnabled"
    static let bedtimeKey = "bedtimeMinutes"
    /// 寝る時刻の初期値（0時からの分）。23:30
    static let defaultBedtimeMinutes = 23 * 60 + 30
    /// 寝る時刻の何分前に知らせるか（固定）
    nonisolated static let leadMinutes = 30
    /// 何晩先まで予約しておくか（アプリを開かない日が続いても届くように）
    nonisolated static let plannedNights = 7
    /// 次のアラームが通知からこの時間以内に鳴るときだけ知らせる（「明日の朝」のアラーム）
    nonisolated static let nextAlarmWindow: TimeInterval = 18 * 3600
    /// 解除してから「起きられた？」を聞くまで
    nonisolated static let wakeCheckDelay: TimeInterval = 2 * 3600

    private static let playedKey = "playedRecordingFiles"
    private static let bedtimePrefix = "bedtime-"
    private static let wakeCheckPrefix = "wake-check-"
    static let wakeCheckCategory = "WAKE_CHECK"

    static var isEnabled: Bool { UserDefaults.standard.bool(forKey: enabledKey) }
    static var bedtimeMinutes: Int {
        UserDefaults.standard.object(forKey: bedtimeKey) as? Int ?? defaultBedtimeMinutes
    }

    /// 寝る前のリマインドの文面。{時刻} は明日のアラームの時刻に置き換える
    static let bedtimeMessages: [(title: String, body: String)] = [
        ("明日の自分に、ひとこと", "今のやる気を声に残そう。{時刻}の自分が受け取ります"),
        ("声は新しいほど効く", "聞き慣れた声より、今夜の声のほうが目が覚めます。30秒だけ録ってみよう"),
        ("明日の朝、何をしたい？", "やりたいことを今の自分の声で。{時刻}に聞くと動き出せます"),
        ("今日の自分、おつかれさま", "明日の自分にも一言どうぞ。コードを読んだあとに流れます"),
        ("寝る前の10秒", "「起きたらまずシャワー」。それだけで明日の朝が変わります"),
        ("明日の{時刻}に届けよう", "今夜のやる気は、今夜しか録れません"),
        ("二度寝しない作戦", "寝ぼけた自分を説得できるのは、今の自分だけ"),
        ("そろそろおやすみの時間", "その前に、明日の自分へのエールを一つ"),
    ]

    /// 明日のアラームが入っていない夜の文面
    static let missingAlarmMessage = (title: "明日のアラームが入っていません",
                                      body: "入れ忘れていませんか？ タップしてアラームを確認しましょう")
    /// 明日がコードなしのアラームだけの夜の文面（週1回まで）
    static let needsCodeMessage = (title: "明日の朝、自分の声で起きませんか？",
                                   body: "{時刻}のアラームにコードを登録すると、止めたあとに今夜の自分の声が流れます")
    /// コードなしの人への案内の間隔
    nonisolated static let needsCodeInterval: TimeInterval = 7 * 24 * 3600
    private static let needsCodeDatesKey = "needsCodeReminderDates"

    // MARK: 画面に伝える状態

    /// リマインドの通知がタップされた → このアラームの録音画面を開く
    @Published var pendingRecordAlarmID: UUID?
    /// 「明日のアラームが入っていません」「コードを登録しませんか」がタップされた → アラーム一覧を開く
    @Published var pendingShowAlarms = false
    /// 起きられたかの通知がタップされた → アプリで聞く
    @Published var pendingWakeQuestionID: UUID?
    /// 通知の許可が拒否されているか（設定画面の案内用）
    @Published private(set) var isDenied = false

    private var center: UNUserNotificationCenter { .current() }

    private override init() {
        super.init()
    }

    /// アプリ起動時に呼ぶ（通知のタップ・ボタンを受け取れるように、起動直後に登録する）
    func activate() {
        center.delegate = self
        let actions = WakeRecord.Result.answers.map { result in
            UNNotificationAction(identifier: result.rawValue, title: result.label, options: [])
        }
        let category = UNNotificationCategory(identifier: Self.wakeCheckCategory, actions: actions,
                                              intentIdentifiers: [], options: [])
        center.setNotificationCategories([category])
        log("通知の受け取りを登録")
    }

    // MARK: 許可

    /// 通知の許可を求める。許可されたら true
    @discardableResult
    func requestAuthorization() async -> Bool {
        do {
            let granted = try await center.requestAuthorization(options: [.alert, .sound])
            isDenied = !granted
            log("通知の許可: \(granted ? "許可" : "拒否")")
            return granted
        } catch {
            log("⚠️ 通知の許可を求められませんでした: \(error.localizedDescription)")
            return false
        }
    }

    private func isAuthorized() async -> Bool {
        let status = await center.notificationSettings().authorizationStatus
        isDenied = status == .denied
        return status == .authorized || status == .provisional
    }

    // MARK: 寝る前の録音リマインド

    /// 予約を今のアラーム・設定に合わせて作り直す。アラームや声が変わったとき、アプリが前面に来たときに呼ぶ
    func refresh() async {
        let pending = await center.pendingNotificationRequests()
        center.removePendingNotificationRequests(
            withIdentifiers: pending.map(\.identifier).filter { $0.hasPrefix(Self.bedtimePrefix) })
        guard Self.isEnabled else { return }
        guard await isAuthorized() else {
            log("通知が許可されていないので、リマインドを予約しません")
            return
        }

        // コードなしの人への案内は週1回まで。すでに届いた最後の日を覚えておく
        let now = Date()
        let scheduled = (UserDefaults.standard.array(forKey: Self.needsCodeDatesKey) as? [Date]) ?? []
        let lastNeedsCode = scheduled.filter { $0 <= now }.max()

        let plan = Self.plan(alarms: AlarmStorage.shared.alarms, played: playedFiles,
                             bedtimeMinutes: Self.bedtimeMinutes, now: now, lastNeedsCode: lastNeedsCode)
        let newNeedsCode = plan.compactMap { entry -> Date? in
            if case .needsCode = entry.kind { return entry.date } else { return nil }
        }
        UserDefaults.standard.set((lastNeedsCode.map { [$0] } ?? []) + newNeedsCode, forKey: Self.needsCodeDatesKey)

        var lastMessage = -1
        for (index, entry) in plan.enumerated() {
            let content = UNMutableNotificationContent()
            content.sound = .default
            switch entry.kind {
            case .recordVoice(let alarm):
                // 前の晩と同じ文面が続かないようにする
                var message = Int.random(in: 0..<Self.bedtimeMessages.count)
                if message == lastMessage { message = (message + 1) % Self.bedtimeMessages.count }
                lastMessage = message
                content.title = Self.bedtimeMessages[message].title.replacingOccurrences(of: "{時刻}", with: alarm.timeString)
                content.body = Self.bedtimeMessages[message].body.replacingOccurrences(of: "{時刻}", with: alarm.timeString)
                content.userInfo = ["alarmID": alarm.id.uuidString]
            case .missingAlarm:
                content.title = Self.missingAlarmMessage.title
                content.body = Self.missingAlarmMessage.body
                content.userInfo = ["showAlarms": true]
            case .needsCode(let alarm):
                content.title = Self.needsCodeMessage.title
                content.body = Self.needsCodeMessage.body.replacingOccurrences(of: "{時刻}", with: alarm.timeString)
                content.userInfo = ["showAlarms": true]
            }
            let components = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: entry.date)
            let request = UNNotificationRequest(
                identifier: "\(Self.bedtimePrefix)\(index)", content: content,
                trigger: UNCalendarNotificationTrigger(dateMatching: components, repeats: false))
            do {
                try await center.add(request)
            } catch {
                log("⚠️ リマインドを予約できませんでした: \(error.localizedDescription)")
            }
        }
        log("リマインドを予約: \(plan.map { "\($0.date.formatted(date: .abbreviated, time: .shortened))→\($0.kind.logLabel)" })")
    }

    /// 寝る前に何を知らせるか
    enum ReminderKind {
        /// 声を残すよう勧める（明日のコード付きアラーム）
        case recordVoice(Alarm)
        /// 明日のアラームが入っていない
        case missingAlarm
        /// 明日はコードなしのアラームだけ → コードと声の登録を勧める（週1回まで）
        case needsCode(Alarm)

        var alarm: Alarm? {
            switch self {
            case .recordVoice(let alarm), .needsCode(let alarm): return alarm
            case .missingAlarm: return nil
            }
        }

        var logLabel: String {
            switch self {
            case .recordVoice(let alarm): return "声 \(alarm.timeString)"
            case .missingAlarm: return "アラームなし"
            case .needsCode(let alarm): return "コード案内 \(alarm.timeString)"
            }
        }
    }

    /// 寝る前のリマインドを出す日時と内容。寝る時刻の30分前に、そこから18時間以内（明日の朝）を見て、
    /// - オンのアラームが1つもない → 入れ忘れの確認
    /// - コード付きのアラームがあり、その声が「もう聞いた声」か「声なし」 → 声を残すよう勧める（声が新しければ出さない）
    /// - コードなしのアラームだけ → コードと声の登録を勧める。前回から7日たっていないなら出さない
    /// 声が流れるのはコード付きのアラームだけ。未来の夜は、それまでに鳴るコード付きアラームの声を聞いたものとして判定する。
    nonisolated static func plan(alarms: [Alarm], played: Set<String>, bedtimeMinutes: Int, now: Date,
                                 lastNeedsCode: Date? = nil,
                                 nights: Int = plannedNights,
                                 calendar: Calendar = .current) -> [(date: Date, kind: ReminderKind)] {
        let enabled = alarms.filter(\.isEnabled)
        let withCode = enabled.filter(\.hasQRCode)
        let reminderMinutes = ((bedtimeMinutes - leadMinutes) % 1440 + 1440) % 1440
        let today = calendar.startOfDay(for: now)
        var result: [(date: Date, kind: ReminderKind)] = []
        var lastNeedsCode = lastNeedsCode

        /// date のあと、明日の朝までに最初に鳴るアラーム
        func nextAlarm(in candidates: [Alarm], after date: Date) -> Alarm? {
            candidates
                .compactMap { alarm in alarm.nextFireDate(after: date, calendar: calendar).map { (alarm, $0) } }
                .filter { $0.1.timeIntervalSince(date) <= nextAlarmWindow }
                .min { $0.1 < $1.1 }?.0
        }

        for night in 0...nights {
            guard let day = calendar.date(byAdding: .day, value: night, to: today),
                  let date = calendar.date(byAdding: .minute, value: reminderMinutes, to: day),
                  date > now else { continue }
            guard let firstAlarm = nextAlarm(in: enabled, after: date) else {
                result.append((date, .missingAlarm))
                continue
            }
            guard let alarm = nextAlarm(in: withCode, after: date) else {
                // コードなしのアラームだけ。案内は週1回まで
                let isDue = lastNeedsCode.map { date.timeIntervalSince($0) >= needsCodeInterval } ?? true
                if isDue {
                    result.append((date, .needsCode(firstAlarm)))
                    lastNeedsCode = date
                }
                continue
            }

            // 今から通知までに鳴るコード付きアラームの声は、聞いたものとして扱う
            var heard = played
            for other in withCode {
                guard let file = other.voiceRecordingURL?.lastPathComponent,
                      let first = other.nextFireDate(after: now, calendar: calendar), first < date else { continue }
                heard.insert(file)
            }
            let isStale = alarm.voiceRecordingURL.map { heard.contains($0.lastPathComponent) } ?? true
            if isStale { result.append((date, .recordVoice(alarm))) }
        }
        return Array(result.prefix(nights))
    }

    // MARK: 聞いた声

    /// コードのあとや起床前ロックの解除後に流した録音のファイル名
    var playedFiles: Set<String> {
        Set(UserDefaults.standard.stringArray(forKey: Self.playedKey) ?? [])
    }

    /// 録音を流したら呼ぶ。「もう聞いた声」になり、次の夜に新しい声を勧める
    func markPlayed(_ url: URL) {
        var files = playedFiles
        guard files.insert(url.lastPathComponent).inserted else { return }
        UserDefaults.standard.set(Array(files), forKey: Self.playedKey)
        log("聞いた声に追加: \(url.lastPathComponent)")
        Task { await refresh() }
    }

    // MARK: 起きられたかの質問

    /// 解除したときに呼ぶ。2時間後に「起きられた？」を聞く
    func scheduleWakeCheck(for record: WakeRecord) async {
        guard await isAuthorized() else {
            log("通知が許可されていないので、起きられたかはアプリを開いたときに聞きます")
            return
        }
        let content = UNMutableNotificationContent()
        content.title = "今朝は起きられましたか？"
        content.body = "\(record.alarmTime)のアラームのあと、二度寝しなかったか記録しましょう。長押しで答えられます"
        content.sound = .default
        content.categoryIdentifier = Self.wakeCheckCategory
        content.userInfo = ["recordID": record.id.uuidString]
        let request = UNNotificationRequest(
            identifier: Self.wakeCheckPrefix + record.id.uuidString, content: content,
            trigger: UNTimeIntervalNotificationTrigger(timeInterval: Self.wakeCheckDelay, repeats: false))
        do {
            try await center.add(request)
            log("起きられたかの質問を予約: \(record.alarmTime)（2時間後）")
        } catch {
            log("⚠️ 起きられたかの質問を予約できませんでした: \(error.localizedDescription)")
        }
    }

    /// アプリで答えたら、まだ届いていない・残っている質問の通知を消す
    func clearWakeCheck(for recordID: UUID) {
        let id = Self.wakeCheckPrefix + recordID.uuidString
        center.removePendingNotificationRequests(withIdentifiers: [id])
        center.removeDeliveredNotifications(withIdentifiers: [id])
    }

    private func log(_ message: String) {
        print("🔔 [Reminder] \(message)")
    }
}

// MARK: - 通知のタップ・ボタン

extension ReminderNotifications: UNUserNotificationCenterDelegate {
    // async 版のデリゲートを使うと、iOS が「完了の合図」を裏のスレッドから UIKit に返し、
    // 'Call must be made on main thread' で落ちる（2026-12-02 実機で確認）。
    // そのため完了ハンドラ版を使い、処理と完了の合図をメインスレッドで行う

    /// アプリを開いているときも通知を出す
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            willPresent notification: UNNotification,
                                            withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        DispatchQueue.main.async {
            completionHandler([.banner, .sound])
        }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            didReceive response: UNNotificationResponse,
                                            withCompletionHandler completionHandler: @escaping () -> Void) {
        let userInfo = response.notification.request.content.userInfo
        let action = response.actionIdentifier
        let alarmID = (userInfo["alarmID"] as? String).flatMap(UUID.init(uuidString:))
        let recordID = (userInfo["recordID"] as? String).flatMap(UUID.init(uuidString:))
        let showAlarms = userInfo["showAlarms"] as? Bool ?? false
        print("🔔 [Reminder] 通知の応答: action=\(action) alarm=\(alarmID?.uuidString ?? "-") record=\(recordID?.uuidString ?? "-")")
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                if let recordID {
                    if let result = WakeRecord.Result(rawValue: action) {
                        // 通知のボタンで答えた（アプリは開かない）
                        WakeRecordStorage.shared.setResult(result, for: recordID)
                    } else if action == UNNotificationDefaultActionIdentifier {
                        self.pendingWakeQuestionID = recordID
                    }
                } else if showAlarms, action == UNNotificationDefaultActionIdentifier {
                    self.log("アラームの確認・コードの案内がタップされた → アラーム一覧を開く")
                    self.pendingShowAlarms = true
                } else if let alarmID, action == UNNotificationDefaultActionIdentifier {
                    self.log("リマインドがタップされた → 録音画面を開く")
                    self.pendingRecordAlarmID = alarmID
                }
            }
            completionHandler()
        }
    }
}
