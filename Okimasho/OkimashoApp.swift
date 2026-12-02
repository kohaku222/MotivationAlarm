//
//  OkimashoApp.swift
//  Okimasho
//
//  Created by 池田　聖 on 2025/12/20.
//

import SwiftUI
import AVFoundation

@main
struct OkimashoApp: App {
    @StateObject private var alarmStorage = AlarmStorage.shared
    @Environment(\.scenePhase) private var scenePhase

    // モチベーション再生状態
    @State private var showMotivationPlayback = false
    @State private var dismissedAlarmAudioURL: URL? = nil

    // ライブラリ保存確認
    @State private var showSaveToLibraryPrompt = false
    @State private var recordingToSaveURL: URL? = nil
    @State private var recordingSaveName = ""

    // 初回セットアップガイド
    @State private var showSetupGuide = false

    // 起きられたかの質問（通知を見逃したとき・通知をタップしたときにアプリで聞く）
    @ObservedObject private var reminders = ReminderNotifications.shared
    @State private var wakeQuestion: WakeRecord? = nil
    /// 答えた直後の「取り消す」表示
    @State private var answeredRecord: WakeRecord? = nil
    /// 寝る前のリマインドから開いた録音画面のアラーム
    @State private var bedtimeRecordAlarm: Alarm? = nil
    /// 下のタブ（0: アラーム、1: 設定）
    @State private var selectedTab = 0

    init() {
        // 通知のタップ・ボタンを受け取れるよう、起動直後に登録する
        ReminderNotifications.shared.activate()
    }

    var body: some Scene {
        WindowGroup {
            ZStack {
                // 下のタブ: アラーム一覧と設定
                TabView(selection: $selectedTab) {
                    Tab("アラーム", systemImage: "alarm.fill", value: 0) {
                        ContentView()
                    }
                    Tab("設定", systemImage: "gearshape.fill", value: 1) {
                        SettingsView()
                    }
                }
                // iPad でも iPhone と同じく、タブを画面の下に出す（iPad の標準は上）
                .environment(\.horizontalSizeClass, .compact)

                // アラーム鳴動画面（フルスクリーンオーバーレイ）
                // ringingAlarmIdがあればタスクキル後も表示
                if let alarm = alarmStorage.ringingAlarm {
                    AlarmRingingView(alarm: alarm) {
                        // アラームが正式に解除された時
                        // 声が流れるのはコード付きのアラームだけ（コードなしは、アプリを開かずに止められて流せないため）
                        let hasVoice = alarm.hasQRCode && alarm.hasVoiceRecording
                        let voiceURL = alarm.voiceRecordingURL
                        print("🔔 アラーム解除: hasVoice=\(hasVoice), voiceURL=\(voiceURL?.absoluteString ?? "nil")")
                        alarmStorage.dismissAlarm()
                        // 音声が録音されている場合はモチベーション再生へ
                        if hasVoice, let url = voiceURL {
                            print("🎵 モチベーション再生開始: \(url.lastPathComponent)")
                            dismissedAlarmAudioURL = url
                            showMotivationPlayback = true
                            // もう聞いた声になる → 次の夜に新しい声を勧める
                            ReminderNotifications.shared.markPlayed(url)
                        } else {
                            print("⚠️ 音声なし、またはURLがnil - セッション終了")
                            // モチベーション再生がないのでここでセッション終了
                            do {
                                try AVAudioSession.sharedInstance().setActive(false)
                            } catch {
                                print("⚠️ セッション非アクティブ化エラー: \(error.localizedDescription)")
                            }
                        }
                    }
                    .transition(.opacity)
                    .zIndex(1)
                }

                // モチベーション再生画面
                if showMotivationPlayback,
                   let audioURL = dismissedAlarmAudioURL {
                    MotivationPlaybackView(audioURL: audioURL) {
                        showMotivationPlayback = false
                        // ライブラリに未保存の場合は保存確認を表示
                        checkAndPromptToSave(url: audioURL)
                        dismissedAlarmAudioURL = nil
                    }
                    .transition(.opacity)
                    .zIndex(2)
                }

                // 答えた直後に数秒だけ「取り消す」を出す
                if let record = answeredRecord {
                    VStack {
                        Spacer()
                        HStack {
                            Text("記録しました: \(record.result.label)")
                            Spacer()
                            Button("取り消す") {
                                WakeRecordStorage.shared.setResult(.unanswered, for: record.id)
                                answeredRecord = nil
                                wakeQuestion = WakeRecordStorage.shared.record(id: record.id)
                            }
                            .fontWeight(.semibold)
                        }
                        .padding()
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
                        .padding(.horizontal)
                        .padding(.bottom, 60)
                    }
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .zIndex(3)
                    .task(id: record.id) {
                        try? await Task.sleep(for: .seconds(4))
                        if answeredRecord?.id == record.id { answeredRecord = nil }
                    }
                }
            }
            .alert("今朝は起きられましたか？", isPresented: Binding(
                get: { wakeQuestion != nil },
                set: { if !$0 { wakeQuestion = nil } }
            ), presenting: wakeQuestion) { record in
                ForEach(WakeRecord.Result.answers, id: \.self) { result in
                    Button(result.label, role: result == .skipped ? .cancel : nil) {
                        answer(record, result)
                    }
                }
            } message: { record in
                Text("\(record.alarmTime)のアラームのあと、二度寝しなかったか記録します")
            }
            .animation(.easeInOut, value: answeredRecord?.id)
            // 寝る前のリマインドをタップ → 次のアラームに声を録る
            .sheet(item: $bedtimeRecordAlarm) { alarm in
                VoiceRecorderView(
                    existingURL: nil,
                    title: "明日 \(alarm.timeString) の自分へ",
                    message: "朝の自分に向けて、今夜の声を残しましょう。\nコードを読んだあとに流れます"
                ) { url in
                    alarmStorage.replaceVoice(id: alarm.id, with: url)
                }
            }
            // 「明日のアラームが入っていません」をタップ → アラーム一覧へ
            .onChange(of: reminders.pendingShowAlarms, initial: true) { _, show in
                guard show else { return }
                reminders.pendingShowAlarms = false
                selectedTab = 0
            }
            .onChange(of: reminders.pendingRecordAlarmID, initial: true) { _, id in
                guard let id else { return }
                reminders.pendingRecordAlarmID = nil
                guard !alarmStorage.isRinging else { return }
                bedtimeRecordAlarm = alarmStorage.getAlarm(id: id)
            }
            // 鳴り始めたら録音画面は閉じる（鳴動画面の上に重ならないように）
            .onChange(of: alarmStorage.ringingAlarmId) { _, id in
                if id != nil {
                    bedtimeRecordAlarm = nil
                    wakeQuestion = nil
                }
            }
            .onChange(of: reminders.pendingWakeQuestionID, initial: true) { _, id in
                guard let id else { return }
                reminders.pendingWakeQuestionID = nil
                if let record = WakeRecordStorage.shared.record(id: id), record.result == .unanswered {
                    wakeQuestion = record
                }
            }
            .alert("ライブラリに保存しますか？", isPresented: $showSaveToLibraryPrompt) {
                TextField("録音の名前", text: $recordingSaveName)
                Button("保存") {
                    saveRecordingToLibrary()
                }
                Button("保存しない", role: .cancel) {
                    recordingToSaveURL = nil
                    recordingSaveName = ""
                }
            } message: {
                Text("この録音をライブラリに保存して再利用できるようにしますか？")
            }
            .animation(.easeInOut, value: alarmStorage.isRinging)
            .animation(.easeInOut, value: showMotivationPlayback)
            .onAppear {
                // 前回の未解除アラームがあればログ出力
                if alarmStorage.isRinging {
                    print("アプリ起動: 未解除のアラームがあります")
                }
                // 初回起動時はセットアップガイドを表示
                if !UserDefaults.standard.bool(forKey: "hasCompletedSetup") {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                        showSetupGuide = true
                    }
                }
            }
            .fullScreenCover(isPresented: $showSetupGuide) {
                SetupGuideView {
                    showSetupGuide = false
                }
            }
            .onChange(of: scenePhase, initial: true) { _, phase in
                // 前面に来るたびに AlarmKit の予約をアラーム一覧に合わせる
                guard phase == .active else { return }
                Task {
                    await AlarmScheduler.shared.resyncAll()
                    await ReminderNotifications.shared.refresh()
                }
                // 通知で答えていない「起きられた？」があれば聞く（鳴っている・声を流しているときは聞かない）
                if !alarmStorage.isRinging, !showMotivationPlayback, wakeQuestion == nil,
                   let record = WakeRecordStorage.shared.pendingQuestion(delay: ReminderNotifications.wakeCheckDelay) {
                    wakeQuestion = record
                }
            }
        }
    }

    /// 起きられたかの答えを記録し、残っている通知を消す
    private func answer(_ record: WakeRecord, _ result: WakeRecord.Result) {
        WakeRecordStorage.shared.setResult(result, for: record.id)
        ReminderNotifications.shared.clearWakeCheck(for: record.id)
        wakeQuestion = nil
        answeredRecord = WakeRecordStorage.shared.record(id: record.id)
    }

    // 録音がライブラリに未保存かチェックして保存確認を表示
    private func checkAndPromptToSave(url: URL) {
        let fileName = url.lastPathComponent
        // 既にライブラリに保存されている場合はスキップ
        if SavedRecordingStorage.shared.findRecording(by: fileName) != nil {
            print("この録音は既にライブラリに保存されています")
            return
        }
        // 保存確認を表示
        recordingToSaveURL = url
        recordingSaveName = ""
        showSaveToLibraryPrompt = true
    }

    // 録音をライブラリに保存
    private func saveRecordingToLibrary() {
        guard let url = recordingToSaveURL else { return }

        let duration = AudioManager.shared.getAudioDuration(url: url)
        let name = recordingSaveName.isEmpty
            ? "録音 \(SavedRecordingStorage.shared.savedRecordings.count + 1)"
            : recordingSaveName

        _ = SavedRecordingStorage.shared.addRecording(name: name, url: url, duration: duration)
        print("ライブラリに保存: \(name)")

        recordingToSaveURL = nil
        recordingSaveName = ""
    }
}
