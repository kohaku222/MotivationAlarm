//
//  AlarmStorage.swift
//  Okimasho
//
//  Created by Claude on 2025/12/20.
//

import Foundation

class AlarmStorage: ObservableObject {
    static let shared = AlarmStorage()

    private let key = "savedAlarms"
    private let ringingKey = "ringingAlarmId"

    @Published var alarms: [Alarm] = [] {
        didSet {
            saveAlarms()
            // 寝る前のリマインドは、次のアラームとその声で出すかが決まる
            Task { @MainActor in
                await ReminderNotifications.shared.refresh()
            }
        }
    }

    // 鳴動中のアラームID（タスクキルしても保持）
    @Published var ringingAlarmId: UUID? = nil {
        didSet {
            if let id = ringingAlarmId {
                UserDefaults.standard.set(id.uuidString, forKey: ringingKey)
            } else {
                UserDefaults.standard.removeObject(forKey: ringingKey)
            }
            print("鳴動中アラームID: \(ringingAlarmId?.uuidString ?? "なし")")
        }
    }

    // 鳴動中のアラームを取得
    var ringingAlarm: Alarm? {
        guard let id = ringingAlarmId else { return nil }
        return alarms.first { $0.id == id }
    }

    /// 指定したコードで解除するアラーム（オフのものも含む）
    func alarmsUsing(code: String) -> [Alarm] {
        Self.alarms(in: alarms, using: code)
    }

    static func alarms(in alarms: [Alarm], using code: String) -> [Alarm] {
        alarms.filter { $0.qrCode == code }
    }

    /// 指定した録音ファイルを使っているアラーム（オフのものも含む）
    func alarmsUsing(recording fileName: String) -> [Alarm] {
        Self.alarms(in: alarms, usingRecording: fileName)
    }

    static func alarms(in alarms: [Alarm], usingRecording fileName: String) -> [Alarm] {
        alarms.filter { $0.voiceRecordingURL?.lastPathComponent == fileName }
    }

    // 鳴動状態かどうか（後方互換性のため）
    var isRinging: Bool {
        ringingAlarmId != nil
    }

    private init() {
        loadAlarms()
        // 鳴動状態を復元
        let saved = UserDefaults.standard.string(forKey: ringingKey)
        if let id = Self.restoredRingingID(saved: saved, alarms: alarms) {
            ringingAlarmId = id
            print("前回のアラームが未解除です: \(id.uuidString)")
        } else if saved != nil {
            // 鳴動中の記録が残っていたが、そのアラームはもうない
            UserDefaults.standard.removeObject(forKey: ringingKey)
            print("⚠️ 存在しないアラームの鳴動記録を消しました: \(saved ?? "")")
        }
    }

    /// 保存されていた鳴動中のアラーム ID。そのアラームがまだあるときだけ復元する
    static func restoredRingingID(saved: String?, alarms: [Alarm]) -> UUID? {
        guard let saved, let id = UUID(uuidString: saved),
              alarms.contains(where: { $0.id == id }) else { return nil }
        return id
    }

    // MARK: - アラーム発火
    func triggerAlarm(id: UUID) {
        ringingAlarmId = id
    }

    // MARK: - アラーム解除（QRスキャン成功時、またはQRなしアラームの停止時に呼ぶ）
    func dismissAlarm() {
        guard let id = ringingAlarmId else { return }
        let alarm = getAlarm(id: id)
        // 鳴っているものは即座に止める（解除状態にする前に。古い鳴動通知で解除画面が復活しないように）
        // dismissAlarm は画面操作または App Intent からメインスレッドで呼ばれる
        MainActor.assumeIsolated {
            AlarmScheduler.shared.silenceImmediately(appAlarmID: id)
        }
        ringingAlarmId = nil
        print("アラームを正式に解除しました")
        // 次回分を予約し直す
        if let alarm {
            Task { @MainActor in
                await AlarmScheduler.shared.didDismiss(alarm)
            }
            // コード（または緊急脱出）で止めたときだけ、2時間後に「起きられた？」を聞く。
            // コードなしのアラームは1タップで止まるふつうのアラームなので記録しない
            if alarm.hasQRCode {
                let record = WakeRecordStorage.shared.add(for: alarm)
                Task { @MainActor in
                    await ReminderNotifications.shared.scheduleWakeCheck(for: record)
                }
            }
        }
    }

    // MARK: - 保存

    private func saveAlarms() {
        do {
            let data = try JSONEncoder().encode(alarms)
            UserDefaults.standard.set(data, forKey: key)
            print("アラームを保存しました（\(alarms.count)件）")
        } catch {
            print("アラーム保存エラー: \(error.localizedDescription)")
        }
    }

    // MARK: - 読み込み

    private func loadAlarms() {
        guard let data = UserDefaults.standard.data(forKey: key) else {
            print("保存されたアラームがありません")
            return
        }

        do {
            alarms = try JSONDecoder().decode([Alarm].self, from: data)
            print("アラームを読み込みました（\(alarms.count)件）")
        } catch {
            print("アラーム読み込みエラー: \(error.localizedDescription)")
            // 旧形式からのマイグレーション試行
            migrateFromSingleAlarm()
        }
    }

    // 旧形式（単一アラーム）からのマイグレーション
    private func migrateFromSingleAlarm() {
        let oldKey = "savedAlarm"
        guard let data = UserDefaults.standard.data(forKey: oldKey) else { return }

        do {
            let oldAlarm = try JSONDecoder().decode(Alarm.self, from: data)
            alarms = [oldAlarm]
            // 旧キーを削除
            UserDefaults.standard.removeObject(forKey: oldKey)
            print("旧形式からマイグレーションしました")
        } catch {
            print("マイグレーションエラー: \(error.localizedDescription)")
        }
    }

    // MARK: - 追加

    func addAlarm(_ alarm: Alarm) {
        alarms.append(alarm)
    }

    // MARK: - 更新

    func updateAlarm(id: UUID, _ update: (inout Alarm) -> Void) {
        if let index = alarms.firstIndex(where: { $0.id == id }) {
            update(&alarms[index])
        }
    }

    /// アラームの声を新しい録音に差し替える。前の録音は、ライブラリにも他のアラームにもなければファイルを消す
    func replaceVoice(id: UUID, with url: URL) {
        guard let old = getAlarm(id: id)?.voiceRecordingURL else {
            updateAlarm(id: id) { $0.voiceRecordingURL = url }
            return
        }
        updateAlarm(id: id) { $0.voiceRecordingURL = url }
        let fileName = old.lastPathComponent
        let isInLibrary = SavedRecordingStorage.shared.findRecording(by: fileName) != nil
        if fileName != url.lastPathComponent, !isInLibrary, alarmsUsing(recording: fileName).isEmpty {
            AudioManager.shared.deleteRecording(url: old)
            print("差し替えた前の録音を削除: \(fileName)")
        }
    }

    // MARK: - 削除

    func deleteAlarm(id: UUID) {
        if let index = alarms.firstIndex(where: { $0.id == id }) {
            let alarm = alarms[index]
            // 録音ファイルを削除（ライブラリに保存されていない場合のみ）
            if let url = alarm.voiceRecordingURL {
                let fileName = url.lastPathComponent
                let isInLibrary = SavedRecordingStorage.shared.findRecording(by: fileName) != nil
                if !isInLibrary {
                    AudioManager.shared.deleteRecording(url: url)
                }
            }
            // AlarmKit の予約を取り消す
            Task { @MainActor in
                await AlarmScheduler.shared.cancel(appAlarmID: alarm.id)
            }
            // 配列から削除
            alarms.remove(at: index)
        }
    }

    // MARK: - アラーム取得

    func getAlarm(id: UUID) -> Alarm? {
        alarms.first { $0.id == id }
    }
}
