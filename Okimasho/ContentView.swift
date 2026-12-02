//
//  ContentView.swift
//  Okimasho
//
//  Created by 池田　聖 on 2025/12/20.
//

import SwiftUI
import AVFoundation

struct ContentView: View {
    @ObservedObject private var scheduler = AlarmScheduler.shared
    @StateObject private var alarmStorage = AlarmStorage.shared

    @State private var showSetAlarm = false
    @State private var showEditAlarm = false
    @State private var showQRScanner = false

    // 編集中のアラームIDを追跡
    @State private var editingAlarmId: UUID? = nil

    // 録音UX改善: 選択シート・アクションシート用状態
    @State private var showVoiceActionSheet = false      // 未録音時の選択
    @State private var showRecordedActionSheet = false   // 録音済み時の選択
    @State private var showDirectRecorder = false        // 新規録音（名前なし）
    @State private var showRecordingLibrary = false      // ライブラリから選択
    @State private var showSaveToLibraryDialog = false   // ライブラリ保存ダイアログ
    @State private var showDeleteVoiceConfirm = false    // 録音削除確認
    @State private var showDeleteAlarmConfirm = false    // アラーム削除確認
    @State private var alarmToDeleteId: UUID? = nil      // 削除対象のアラームID
    @State private var recordingNameInput = ""           // 保存時の名前入力

    // QRコード管理用状態
    @State private var showQRCodeActionSheet = false     // QR設定済み時のアクションシート
    @State private var showDeleteQRConfirm = false       // QR削除確認
    @State private var showVoiceNeedsCode = false        // コードなしで声をタップしたときの案内

    // 設定・起床前ロック
    @AppStorage(AppSettings.lockLeadMinutesKey) private var lockLeadMinutes = AppSettings.defaultLockLeadMinutes
    @State private var unlockingAlarm: Alarm? = nil              // ロック解除画面を出しているアラーム
    @State private var pendingLockedAction: (() -> Void)? = nil  // ロックが外れたら実行する操作
    @State private var didUnlock = false
    /// ロックを外したアラームの録音（外したあとに再生する）
    @State private var unlockedVoiceURL: URL? = nil
    /// ロック解除後に再生中の録音
    @State private var unlockPlaybackURL: URL? = nil
    /// ロックを外したアラームと、その許可の期限（確定するまでの間に再ロックされないように）
    @State private var unlockGrant: (id: UUID, expires: Date)? = nil
    /// ロックを外してから、変更を確定できる時間
    private let unlockGrantDuration: TimeInterval = 5 * 60

    var body: some View {
        ZStack {
            // 背景グラデーション
            LinearGradient(
                colors: [
                    Color(.systemBackground),
                    Color.blue.opacity(0.05)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()

            VStack(spacing: 0) {
                // ヘッダー
                headerView
                    .padding(.horizontal, 20)
                    .padding(.top, 10)

                // アラーム許可の警告（許可されていない場合）
                if !scheduler.isAuthorized {
                    notificationWarningView
                        .padding(.horizontal, 20)
                        .padding(.top, 10)
                } else if let message = scheduler.lastErrorMessage {
                    // 予約エラー（鳴らないおそれがある）
                    Label(message, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundColor(.red)
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 10).fill(Color.red.opacity(0.1)))
                        .padding(.horizontal, 20)
                        .padding(.top, 10)
                }

                // 現在時刻と次のアラーム（1分ごとに更新）
                TimelineView(.everyMinute) { context in
                    VStack(spacing: 12) {
                        TimeDisplayView(size: .extraLarge)

                        Text(currentDateString)
                            .font(.subheadline)
                            .foregroundColor(.secondary)

                        nextAlarmView(now: context.date)
                    }
                }
                .padding(.top, 32)
                .padding(.bottom, 24)

                // アラーム表示エリア
                ScrollView {
                    TimelineView(.everyMinute) { context in
                    VStack(spacing: 20) {
                        if alarmStorage.alarms.isEmpty {
                            emptyStateView
                        } else {
                            ForEach(sortedAlarms) { alarm in
                                AlarmCardView(
                                    alarm: alarm,
                                    now: context.date,
                                    isLocked: isLocked(alarm, at: context.date),
                                    onToggle: {
                                        if alarm.isEnabled {
                                            // 押した時点の「オフにする」を保留する（反転だと、解除中に状態が変わると逆になる）
                                            runUnlocked(alarm) { setEnabled(id: alarm.id, false) }
                                        } else {
                                            setEnabled(id: alarm.id, true)
                                        }
                                    },
                                    onDelete: {
                                        runUnlocked(alarm) {
                                            alarmToDeleteId = alarm.id
                                            showDeleteAlarmConfirm = true
                                        }
                                    },
                                    onRecordVoice: {
                                        editingAlarmId = alarm.id
                                        if !alarm.hasQRCode {
                                            showVoiceNeedsCode = true          // 声はコード付きだけ → 案内
                                        } else if alarm.hasVoiceRecording {
                                            showRecordedActionSheet = true   // 録音済み → 管理メニュー
                                        } else {
                                            showVoiceActionSheet = true      // 未録音 → 新規/選択
                                        }
                                    },
                                    onSetupQR: {
                                        if alarm.hasQRCode {
                                            // QR設定済み → 管理メニュー（変更・解除はロックの対象）
                                            runUnlocked(alarm) {
                                                editingAlarmId = alarm.id
                                                showQRCodeActionSheet = true
                                            }
                                        } else {
                                            editingAlarmId = alarm.id
                                            showQRScanner = true          // QR未設定 → 選択画面
                                        }
                                    },
                                    onEditTime: {
                                        runUnlocked(alarm) {
                                            editingAlarmId = alarm.id
                                            showEditAlarm = true
                                        }
                                    }
                                )
                            }
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.bottom, 100) // 追加ボタンの余白
                    }
                }

                Spacer()
            }
            // iPad で横に広がりすぎないよう、読みやすい幅で中央に置く
            .frame(maxWidth: 640)

            // 追加ボタン（常に表示）
            VStack {
                Spacer()
                // 右下に置く（カードの中身に重ならないように）
                HStack {
                    Spacer()
                    addButton
                }
                .padding(.trailing, 20)
                .padding(.bottom, 16)
            }
        }
        .sheet(isPresented: $showSetAlarm) {
            AlarmEditorView(title: "アラームを追加", onSave: createAlarm)
        }
        // 起床前ロックの解除。外れたら、止めていた操作を実行する
        .sheet(item: $unlockingAlarm, onDismiss: {
            if didUnlock, let url = unlockedVoiceURL {
                // 録音があれば先に流し、聞き終えてから元の操作に進む
                print("🔓 起床前ロック解除 → 録音を再生: \(url.lastPathComponent)")
                unlockPlaybackURL = url
                ReminderNotifications.shared.markPlayed(url)
            } else {
                if didUnlock {
                    pendingLockedAction?()
                }
                pendingLockedAction = nil
            }
            didUnlock = false
            unlockedVoiceURL = nil
        }) { alarm in
            LockUnlockView(alarm: alarm) {
                didUnlock = true
                unlockGrant = (alarm.id, Date().addingTimeInterval(unlockGrantDuration))
                unlockedVoiceURL = alarm.voiceRecordingURL.flatMap {
                    FileManager.default.fileExists(atPath: $0.path) ? $0 : nil
                }
            }
        }
        // ロック解除後の録音再生。閉じたら止めていた操作を実行する
        .fullScreenCover(isPresented: Binding(
            get: { unlockPlaybackURL != nil },
            set: { if !$0 { unlockPlaybackURL = nil } }
        ), onDismiss: {
            // 録音を聞いている間に許可の期限が切れないよう、ここから数え直す
            if let id = unlockGrant?.id {
                unlockGrant = (id, Date().addingTimeInterval(unlockGrantDuration))
            }
            pendingLockedAction?()
            pendingLockedAction = nil
        }) {
            if let url = unlockPlaybackURL {
                MotivationPlaybackView(audioURL: url) {
                    unlockPlaybackURL = nil
                }
            }
        }
        // 鳴り始めたら開いている画面をすべて閉じ、鳴動画面を出す（シート越しに削除・変更させない）
        .onChange(of: alarmStorage.ringingAlarmId) { _, id in
            guard id != nil else { return }
            closeAllSheets()
        }
        .sheet(isPresented: $showDirectRecorder) {
            // 新規録音（名前なしで直接アラームに紐づける）
            VoiceRecorderView(existingURL: editingAlarmVoiceURL) { url in
                saveVoiceRecording(url: url)
            }
        }
        .sheet(isPresented: $showRecordingLibrary) {
            // ライブラリから選択
            SavedRecordingListView { url in
                saveVoiceRecording(url: url)
            }
        }
        .sheet(isPresented: $showQRScanner) {
            SavedCodeListView { code in
                saveQRCode(code: code)
            }
        }
        .sheet(isPresented: $showEditAlarm) {
            if let id = editingAlarmId,
               let alarm = alarmStorage.getAlarm(id: id) {
                AlarmEditorView(title: "アラームを編集", alarm: alarm, onSave: updateAlarm)
            }
        }
        // 未録音時の選択シート
        .confirmationDialog("録音方法を選択", isPresented: $showVoiceActionSheet, titleVisibility: .visible) {
            Button("新規録音") {
                showDirectRecorder = true
            }
            Button("保存済みから選択") {
                showRecordingLibrary = true
            }
            Button("キャンセル", role: .cancel) {}
        }
        // 録音済み時のアクションシート
        .confirmationDialog("録音の管理", isPresented: $showRecordedActionSheet, titleVisibility: .visible) {
            Button("再録音") {
                showDirectRecorder = true
            }
            Button("ライブラリに保存") {
                recordingNameInput = ""
                showSaveToLibraryDialog = true
            }
            Button("別の録音を選択") {
                showRecordingLibrary = true
            }
            Button("削除", role: .destructive) {
                showDeleteVoiceConfirm = true
            }
            Button("キャンセル", role: .cancel) {}
        }
        // ライブラリ保存ダイアログ
        .alert("ライブラリに保存", isPresented: $showSaveToLibraryDialog) {
            TextField("録音の名前", text: $recordingNameInput)
            Button("保存") {
                saveCurrentRecordingToLibrary()
            }
            Button("キャンセル", role: .cancel) {}
        } message: {
            Text("この録音に名前をつけて保存します")
        }
        // 録音削除確認ダイアログ
        .alert("録音を削除", isPresented: $showDeleteVoiceConfirm) {
            Button("削除", role: .destructive) {
                deleteVoiceRecording()
            }
            Button("キャンセル", role: .cancel) {}
        } message: {
            Text(deleteVoiceConfirmMessage)
        }
        // アラーム削除確認ダイアログ
        .alert("アラームを削除", isPresented: $showDeleteAlarmConfirm) {
            Button("削除", role: .destructive) {
                if let id = alarmToDeleteId {
                    commitGuarded(id: id) { deleteAlarm(id: id) }
                }
                alarmToDeleteId = nil
            }
            Button("キャンセル", role: .cancel) {
                alarmToDeleteId = nil
            }
        } message: {
            Text(deleteAlarmConfirmMessage)
        }
        // 声はコード付きのアラームだけ。コードを登録するよう案内する
        .alert("声を流すにはコードが必要です", isPresented: $showVoiceNeedsCode) {
            Button("コードを登録する") {
                showQRScanner = true
            }
            if editingAlarmVoiceURL != nil {
                Button("録音を外す", role: .destructive) {
                    showDeleteVoiceConfirm = true
                }
            }
            Button("キャンセル", role: .cancel) {
                editingAlarmId = nil
            }
        } message: {
            Text("QRコードかバーコードを登録したアラームだけ、止めたあとに自分の声が流れます。")
        }
        // QRコード設定済み時のアクションシート
        .confirmationDialog("QRコードの管理", isPresented: $showQRCodeActionSheet, titleVisibility: .visible) {
            Button("別のコードを選択") {
                showQRScanner = true
            }
            Button("設定を解除", role: .destructive) {
                showDeleteQRConfirm = true
            }
            Button("キャンセル", role: .cancel) {}
        }
        // QRコード削除確認ダイアログ
        .alert("コードの設定を解除", isPresented: $showDeleteQRConfirm) {
            Button("解除", role: .destructive) {
                if let id = editingAlarmId {
                    commitGuarded(id: id) { deleteQRCode() }
                }
            }
            Button("キャンセル", role: .cancel) {}
        } message: {
            Text("このアラームからコード（QR・バーコード）の設定を解除しますか？\nアラームを止めるときにスキャンが不要になります。")
        }
    }

    // 編集中アラームの録音URL
    private var editingAlarmVoiceURL: URL? {
        guard let id = editingAlarmId else { return nil }
        return alarmStorage.getAlarm(id: id)?.voiceRecordingURL
    }

    // 録音削除確認メッセージ
    private var deleteVoiceConfirmMessage: String {
        guard let url = editingAlarmVoiceURL else {
            return "この録音をアラームから削除しますか？"
        }
        let fileName = url.lastPathComponent
        let isInLibrary = SavedRecordingStorage.shared.findRecording(by: fileName) != nil
        if isInLibrary {
            return "この録音をアラームから削除しますか？\nライブラリには残ります。"
        } else {
            return "この録音をアラームから削除しますか？\n\n⚠️ この録音はライブラリに保存されていないため、完全に削除されます。"
        }
    }

    // アラーム削除確認メッセージ
    private var deleteAlarmConfirmMessage: String {
        guard let id = alarmToDeleteId,
              let alarm = alarmStorage.getAlarm(id: id) else {
            return "このアラームを削除しますか？"
        }

        // 録音がない場合
        guard let url = alarm.voiceRecordingURL else {
            return "このアラームを削除しますか？"
        }

        // 録音がある場合、ライブラリに保存されているかチェック
        let fileName = url.lastPathComponent
        let isInLibrary = SavedRecordingStorage.shared.findRecording(by: fileName) != nil
        if isInLibrary {
            return "このアラームを削除しますか？\n設定されている録音はライブラリに残ります。"
        } else {
            return "このアラームを削除しますか？\n\n⚠️ 設定されている録音はライブラリに保存されていないため、一緒に削除されます。"
        }
    }

    // いずれかの設定画面が開いているかどうか
    // MARK: - Views

    private var headerView: some View {
        HStack {
            HStack(spacing: 8) {
                Image(systemName: "moon.fill")
                    .foregroundColor(.blue)
                Text("起きまsho")
                    .font(.subheadline)
                    .foregroundColor(.secondary)
            }

            Spacer()
        }
    }

    /// 次に鳴るアラーム（どれも鳴らないなら、そう表示する）
    private func nextAlarmView(now: Date) -> some View {
        let upcoming = alarmStorage.alarms
            .filter(\.isEnabled)
            .compactMap { alarm in alarm.nextFireDate(after: now).map { (alarm, $0) } }
            .min { $0.1 < $1.1 }
        let text: String
        if let (alarm, date) = upcoming {
            text = "次のアラーム  \(Alarm.dayLabel(for: date, now: now)) \(alarm.timeString)（\(Alarm.countdownText(from: now, to: date))）"
        } else {
            text = "オンのアラームはありません"
        }
        let hasNext = upcoming != nil
        return Label(text, systemImage: hasNext ? "bell.fill" : "bell.slash.fill")
            .font(.subheadline.weight(.semibold))
            .foregroundColor(hasNext ? .blue : .secondary)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(Capsule().fill((hasNext ? Color.blue : Color.gray).opacity(0.12)))
    }

    private var notificationWarningView: some View {
        HStack {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundColor(.orange)
            Text("アラームが許可されていません")
                .font(.caption)
            Spacer()
            Button("設定") {
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    UIApplication.shared.open(url)
                }
            }
            .font(.caption)
            .foregroundColor(.blue)
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 10)
                .fill(Color.orange.opacity(0.1))
        )
    }

    private var emptyStateView: some View {
        VStack(spacing: 16) {
            Image(systemName: "moon.zzz.fill")
                .font(.system(size: 48))
                .foregroundColor(.gray.opacity(0.5))

            Text("アラームがありません")
                .font(.headline)

            Text("下のボタンから新しいアラームを作成しましょう")
                .font(.subheadline)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(40)
        .frame(maxWidth: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 20)
                .fill(Color(.systemBackground))
                .shadow(color: .black.opacity(0.05), radius: 10, x: 0, y: 4)
        )
    }

    private var addButton: some View {
        Button(action: { showSetAlarm = true }) {
            ZStack {
                Circle()
                    .fill(
                        LinearGradient(
                            colors: [.blue, .blue.opacity(0.8)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 70, height: 70)
                    .shadow(color: .blue.opacity(0.4), radius: 15, x: 0, y: 8)

                Image(systemName: "plus")
                    .font(.system(size: 30, weight: .medium))
                    .foregroundColor(.white)
            }
        }
        .accessibilityLabel("アラームを追加")
    }

    // MARK: - Computed Properties

    private var currentDateString: String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ja_JP")
        formatter.dateFormat = "yyyy年M月d日（EEEE）"
        return formatter.string(from: Date())
    }

    /// 時刻順に並べたアラーム
    private var sortedAlarms: [Alarm] {
        alarmStorage.alarms.sorted { ($0.hour, $0.minute) < ($1.hour, $1.minute) }
    }

    // MARK: - 起床前ロック

    private func isLocked(_ alarm: Alarm, at now: Date = Date()) -> Bool {
        alarm.isLocked(at: now, leadTime: TimeInterval(lockLeadMinutes * 60))
    }

    /// ロックを外したばかり（許可の期限内）か
    private func hasUnlockGrant(_ id: UUID) -> Bool {
        guard let grant = unlockGrant else { return false }
        return grant.id == id && Date() < grant.expires
    }

    /// 起床前ロック中なら解除画面を出し、外れてから action を実行する。ロック中でなければすぐ実行する
    private func runUnlocked(_ alarm: Alarm, _ action: @escaping () -> Void) {
        guard isLocked(alarm), !hasUnlockGrant(alarm.id) else {
            action()
            return
        }
        print("🔒 起床前ロック中のため解除画面を表示: \(alarm.timeString)")
        pendingLockedAction = action
        didUnlock = false
        unlockingAlarm = alarm
    }

    /// 変更を確定する直前の確認。画面を開いてから確定するまでにロックがかかった・鳴り始めた場合は確定しない
    private func commitGuarded(id: UUID, _ action: () -> Void) {
        guard let alarm = alarmStorage.getAlarm(id: id) else { return }
        if alarmStorage.ringingAlarmId == id {
            print("🔒 鳴動中のアラームは変更できません: \(alarm.timeString)")
            return
        }
        if isLocked(alarm), !hasUnlockGrant(id) {
            print("🔒 確定時に起床前ロック中だったため変更しません: \(alarm.timeString)")
            return
        }
        action()
    }

    private func closeAllSheets() {
        // 鳴り始めたら、ロック解除後に保留していた操作（オフにする等）は実行しない
        pendingLockedAction = nil
        unlockPlaybackURL = nil
        showSetAlarm = false
        showEditAlarm = false
        showQRScanner = false
        showVoiceActionSheet = false
        showRecordedActionSheet = false
        showDirectRecorder = false
        showRecordingLibrary = false
        showSaveToLibraryDialog = false
        showDeleteVoiceConfirm = false
        showDeleteAlarmConfirm = false
        showQRCodeActionSheet = false
        showDeleteQRConfirm = false
        showVoiceNeedsCode = false
        unlockingAlarm = nil
    }

    // MARK: - Actions

    private func createAlarm(time: Date, weekdays: Set<Int>, label: String?, sound: AlarmSound) {
        let newAlarm = Alarm(time: time, label: label, weekdays: weekdays, sound: sound)
        alarmStorage.addAlarm(newAlarm)
        reschedule(id: newAlarm.id)
        showSetAlarm = false
    }

    private func setEnabled(id: UUID, _ isEnabled: Bool) {
        alarmStorage.updateAlarm(id: id) { alarm in
            alarm.isEnabled = isEnabled
        }
        reschedule(id: id)
    }

    /// AlarmKit の予約をアラームの最新状態に合わせる（無効なら取り消し）
    private func reschedule(id: UUID) {
        guard let alarm = alarmStorage.getAlarm(id: id) else { return }
        Task {
            await AlarmScheduler.shared.schedule(alarm)
        }
    }

    private func deleteAlarm(id: UUID) {
        alarmStorage.deleteAlarm(id: id)
    }

    private func saveVoiceRecording(url: URL) {
        guard let id = editingAlarmId else { return }
        alarmStorage.updateAlarm(id: id) { alarm in
            alarm.voiceRecordingURL = url
        }
        editingAlarmId = nil
    }

    private func saveQRCode(code: String) {
        guard let id = editingAlarmId else { return }
        let apply = {
            alarmStorage.updateAlarm(id: id) { alarm in
                alarm.qrCode = code
            }
        }
        // QR の新規登録はロックしない。登録済みの QR を別のものに変えるときだけ確認する
        if alarmStorage.getAlarm(id: id)?.hasQRCode == true {
            commitGuarded(id: id, apply)
        } else {
            apply()
        }
        editingAlarmId = nil
    }

    // QRコードの設定を解除
    private func deleteQRCode() {
        guard let id = editingAlarmId else { return }
        alarmStorage.updateAlarm(id: id) { alarm in
            alarm.qrCode = nil
        }
        editingAlarmId = nil
    }

    /// 編集を保存する（iOS のアラームと同じく、編集したらオンにする）
    private func updateAlarm(time: Date, weekdays: Set<Int>, label: String?, sound: AlarmSound) {
        guard let id = editingAlarmId else { return }
        commitGuarded(id: id) {
            alarmStorage.updateAlarm(id: id) { alarm in
                alarm.time = time
                alarm.weekdays = weekdays
                alarm.label = label
                alarm.sound = sound
                alarm.isEnabled = true
            }
            reschedule(id: id)
        }
        showEditAlarm = false
        editingAlarmId = nil
    }

    // 録音を削除（アラームとの紐づけを解除）
    private func deleteVoiceRecording() {
        guard let id = editingAlarmId,
              let alarm = alarmStorage.getAlarm(id: id),
              let url = alarm.voiceRecordingURL else { return }

        // ライブラリに保存されていない録音のみファイルを削除
        let fileName = url.lastPathComponent
        let isInLibrary = SavedRecordingStorage.shared.findRecording(by: fileName) != nil
        if !isInLibrary {
            AudioManager.shared.deleteRecording(url: url)
            print("録音ファイルを削除: \(url)")
        } else {
            print("ライブラリの録音なのでファイルは保持: \(fileName)")
        }

        // アラームとの紐づけを解除
        alarmStorage.updateAlarm(id: id) { alarm in
            alarm.voiceRecordingURL = nil
        }
        editingAlarmId = nil
    }

    // 現在の録音をライブラリに保存
    private func saveCurrentRecordingToLibrary() {
        guard let id = editingAlarmId,
              let alarm = alarmStorage.getAlarm(id: id),
              let url = alarm.voiceRecordingURL else {
            editingAlarmId = nil
            return
        }

        // 既にライブラリに存在するか確認
        let fileName = url.lastPathComponent
        if SavedRecordingStorage.shared.findRecording(by: fileName) != nil {
            print("既にライブラリに保存されています: \(fileName)")
            editingAlarmId = nil
            return
        }

        // 録音時間を取得
        let duration = AudioManager.shared.getAudioDuration(url: url)
        let name = recordingNameInput.isEmpty ? "録音 \(SavedRecordingStorage.shared.savedRecordings.count + 1)" : recordingNameInput

        _ = SavedRecordingStorage.shared.addRecording(name: name, url: url, duration: duration)
        print("ライブラリに保存: \(name)")
        editingAlarmId = nil
    }
}

// MARK: - アラームの作成・編集画面

struct AlarmEditorView: View {
    @Environment(\.dismiss) private var dismiss
    let title: String
    var onSave: (Date, Set<Int>, String?, AlarmSound) -> Void

    @State private var time: Date
    @State private var weekdays: Set<Int>
    @State private var label: String
    @State private var sound: AlarmSound

    /// alarm が nil なら新規作成（今の時刻・毎日・いつもの音）
    init(title: String, alarm: Alarm? = nil, onSave: @escaping (Date, Set<Int>, String?, AlarmSound) -> Void) {
        self.title = title
        self.onSave = onSave
        _time = State(initialValue: alarm?.time ?? Date())
        _weekdays = State(initialValue: alarm?.weekdays ?? Alarm.everyDay)
        _label = State(initialValue: alarm?.label ?? "")
        _sound = State(initialValue: alarm?.sound ?? .standard)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    DatePicker("時刻", selection: $time, displayedComponents: .hourAndMinute)
                        .datePickerStyle(.wheel)
                        .labelsHidden()
                        .frame(maxWidth: .infinity)
                }

                Section {
                    HStack(spacing: 6) {
                        ForEach(Alarm.displayOrder, id: \.self) { day in
                            weekdayButton(day)
                        }
                    }
                    .frame(maxWidth: .infinity)

                    HStack(spacing: 8) {
                        presetButton("毎日", Alarm.everyDay)
                        presetButton("平日", Alarm.weekdaysOnly)
                        presetButton("週末", Alarm.weekend)
                        presetButton("くり返さない", [])
                    }
                    .frame(maxWidth: .infinity)
                } header: {
                    Text("くり返し")
                } footer: {
                    if weekdays.isEmpty {
                        Text("次の1回だけ鳴り、解除したら自動でオフになります。")
                    }
                }

                Section {
                    NavigationLink {
                        AlarmSoundPickerView(selection: $sound)
                    } label: {
                        LabeledContent("アラーム音", value: sound.label)
                    }
                }

                Section {
                    TextField("例: 1限がある日", text: $label)
                } header: {
                    Text("ラベル（任意）")
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("キャンセル") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        let trimmed = label.trimmingCharacters(in: .whitespacesAndNewlines)
                        onSave(time, weekdays, trimmed.isEmpty ? nil : trimmed, sound)
                    }
                    .fontWeight(.semibold)
                }
            }
        }
    }

    private func weekdayButton(_ day: Int) -> some View {
        let isOn = weekdays.contains(day)
        return Button {
            if isOn { weekdays.remove(day) } else { weekdays.insert(day) }
        } label: {
            Text(Alarm.weekdaySymbols[day - 1])
                .font(.subheadline.weight(.semibold))
                .frame(width: 38, height: 38)
                .background(Circle().fill(isOn ? Color.blue : Color.gray.opacity(0.15)))
                .foregroundColor(isOn ? .white : .primary)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(Alarm.weekdaySymbols[day - 1])曜日")
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private func presetButton(_ title: String, _ days: Set<Int>) -> some View {
        Button(title) { weekdays = days }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .tint(weekdays == days ? .blue : .gray)
    }
}

// MARK: - アラーム音の選択

/// アラーム音を選ぶ。タップすると選んで試聴する（もう一度タップで止める）
struct AlarmSoundPickerView: View {
    @Binding var selection: AlarmSound
    @State private var player: AVAudioPlayer?
    @State private var playing: AlarmSound?

    var body: some View {
        List(AlarmSound.allCases) { sound in
            Button {
                selection = sound
                togglePreview(sound)
            } label: {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(sound.label).foregroundColor(.primary)
                        if let detail = sound.detail {
                            Text(detail).font(.caption).foregroundColor(.secondary)
                        }
                    }
                    Spacer()
                    if playing == sound {
                        Image(systemName: "speaker.wave.2.fill").foregroundColor(.blue)
                    }
                    if selection == sound {
                        Image(systemName: "checkmark").foregroundColor(.blue).fontWeight(.semibold)
                    }
                }
            }
        }
        .navigationTitle("アラーム音")
        .navigationBarTitleDisplayMode(.inline)
        .onDisappear { stopPreview() }
    }

    private func togglePreview(_ sound: AlarmSound) {
        if playing == sound {
            stopPreview()
            return
        }
        stopPreview()
        guard let url = sound.url else {
            print("⚠️ [AlarmSound] 音のファイルがありません: \(sound.fileName)")
            return
        }
        do {
            // マナーモードでも試聴できるようにする
            try AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
            try AVAudioSession.sharedInstance().setActive(true)
            let newPlayer = try AVAudioPlayer(contentsOf: url)
            newPlayer.play()
            player = newPlayer
            playing = sound
            print("🔈 [AlarmSound] 試聴: \(sound.fileName)")
        } catch {
            print("⚠️ [AlarmSound] 試聴できませんでした: \(error.localizedDescription)")
        }
    }

    private func stopPreview() {
        guard let current = player else { return }
        current.stop()
        player = nil
        playing = nil
        // ほかのアプリの音（音楽など）を元に戻す
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}

#Preview {
    ContentView()
}
