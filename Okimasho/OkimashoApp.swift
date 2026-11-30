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

    var body: some Scene {
        WindowGroup {
            ZStack {
                // 下のタブ: アラーム一覧と設定
                TabView {
                    Tab("アラーム", systemImage: "alarm.fill") {
                        ContentView()
                    }
                    Tab("設定", systemImage: "gearshape.fill") {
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
                        let hasVoice = alarm.hasVoiceRecording
                        let voiceURL = alarm.voiceRecordingURL
                        print("🔔 アラーム解除: hasVoice=\(hasVoice), voiceURL=\(voiceURL?.absoluteString ?? "nil")")
                        alarmStorage.dismissAlarm()
                        // 音声が録音されている場合はモチベーション再生へ
                        if hasVoice, let url = voiceURL {
                            print("🎵 モチベーション再生開始: \(url.lastPathComponent)")
                            dismissedAlarmAudioURL = url
                            showMotivationPlayback = true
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
                }
            }
        }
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
