//
//  AlarmSoundPlayer.swift
//  Okimasho
//
//  アラーム音再生を管理するシングルトン
//  通知受信時に即座に再生を開始し、AlarmRingingViewと共有する
//

import Foundation
import AVFoundation
import AudioToolbox

class AlarmSoundPlayer: NSObject, ObservableObject {
    static let shared = AlarmSoundPlayer()

    @Published var isPlaying = false

    private var audioPlayer: AVAudioPlayer?
    private var vibrationTimer: Timer?
    /// QR 読み取り中など、意図して一時停止しているか
    private var isPaused = false
    /// 鳴らしているアラームの音（緊急脱出で録音から戻すときに使う）
    private var alarmSoundURL: URL? = AlarmSound.standard.url

    private override init() {
        super.init()
        // 音声入力・電話などで音が途切れたら、終わったあとに自動で再開する
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleInterruption),
            name: AVAudioSession.interruptionNotification,
            object: nil
        )
    }

    @objc private func handleInterruption(_ notification: Notification) {
        guard let raw = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
              AVAudioSession.InterruptionType(rawValue: raw) == .ended else {
            print("⏸ 音声が中断されました")
            return
        }
        guard isPlaying, !isPaused else { return }
        try? AVAudioSession.sharedInstance().setActive(true)
        audioPlayer?.play()
        print("▶️ 中断が終わったので再生を再開")
    }

    // MARK: - 音の切り替え（緊急脱出中に録音を流す）

    /// 鳴っている音を別のファイルのループ再生に切り替える。url が nil ならアラーム音に戻す。
    /// 読み込めなければ今の音を鳴らし続ける。
    func switchSound(to url: URL?) {
        guard isPlaying else { return }
        guard let target = url ?? alarmSoundURL else { return }
        do {
            let player = try AVAudioPlayer(contentsOf: target)
            player.numberOfLoops = -1
            player.volume = 1.0
            audioPlayer?.stop()
            audioPlayer = player
            isPaused = false
            player.play()
            print("🔁 音を切り替え: \(target.lastPathComponent)")
        } catch {
            print("⚠️ 音の切り替えに失敗（今の音を続ける）: \(error.localizedDescription)")
        }
    }

    // MARK: - 再生開始（即座に）

    func startAlarm(sound: AlarmSound = .standard) {
        // 既に再生中なら何もしない
        guard !isPlaying else {
            print("アラーム既に再生中")
            return
        }

        print("🔊 AlarmSoundPlayer: 即座に再生開始")

        // オーディオセッションを設定
        do {
            let audioSession = AVAudioSession.sharedInstance()
            try audioSession.setCategory(.playback, mode: .default, options: [])
            try audioSession.setActive(true)
        } catch {
            print("オーディオセッション設定エラー: \(error.localizedDescription)")
        }

        // 強制的に音量をMAXに設定
        VolumeManager.shared.startForceMaxVolume()

        // AVAudioPlayerで再生（CAF形式を使用）。選んだ音がなければいつもの音
        alarmSoundURL = sound.url ?? AlarmSound.standard.url
        if let url = alarmSoundURL {
            do {
                audioPlayer = try AVAudioPlayer(contentsOf: url)
                audioPlayer?.numberOfLoops = -1
                audioPlayer?.volume = 1.0
                audioPlayer?.play()
                isPlaying = true
                print("▶️ アラーム音再生開始: \(url.lastPathComponent)")
            } catch {
                print("AVAudioPlayer作成エラー: \(error.localizedDescription)")
                playSystemSoundLoop()
            }
        } else {
            print("アラーム音のファイルが見つからないためシステム音を使用")
            playSystemSoundLoop()
        }

        // バイブレーション開始
        startVibration()
    }

    // MARK: - 一時停止（QRスキャン中）

    func pauseAlarm() {
        isPaused = true
        audioPlayer?.pause()
        vibrationTimer?.invalidate()
        vibrationTimer = nil
        VolumeManager.shared.stopForceMaxVolume(restoreVolume: false)
        print("⏸ アラーム一時停止")
    }

    // MARK: - 再開（QRスキャン失敗/タイムアウト時）

    func resumeAlarm() {
        guard isPlaying else { return }
        isPaused = false
        VolumeManager.shared.startForceMaxVolume()
        audioPlayer?.play()
        startVibration()
        print("▶️ アラーム再開")
    }

    // MARK: - 完全停止

    /// アラーム音を停止する
    /// - Parameter deactivateSession: trueの場合、オーディオセッションも非アクティブにする（デフォルトfalse）
    func stopAlarm(deactivateSession: Bool = false) {
        audioPlayer?.stop()
        audioPlayer = nil

        vibrationTimer?.invalidate()
        vibrationTimer = nil

        VolumeManager.shared.stopForceMaxVolume(restoreVolume: true)

        isPlaying = false
        isPaused = false

        // 明示的に指定された場合のみセッションを非アクティブに
        // （モチベーション再生に移行する場合はセッションを維持する必要がある）
        if deactivateSession {
            do {
                try AVAudioSession.sharedInstance().setActive(false)
            } catch {
                print("オーディオセッション停止エラー: \(error.localizedDescription)")
            }
        }

        print("⏹ アラーム完全停止")
    }

    // MARK: - Private

    private func startVibration() {
        // 一時停止と再開をくり返してもタイマーが増えないように、前のものを止めてから作る
        vibrationTimer?.invalidate()
        AudioServicesPlaySystemSound(kSystemSoundID_Vibrate)
        vibrationTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            if self?.isPlaying == true {
                AudioServicesPlaySystemSound(kSystemSoundID_Vibrate)
            }
        }
    }

    private func playSystemSoundLoop() {
        isPlaying = true
        vibrationTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] timer in
            if self?.isPlaying == true {
                AudioServicesPlayAlertSound(SystemSoundID(1005))
                AudioServicesPlaySystemSound(kSystemSoundID_Vibrate)
            } else {
                timer.invalidate()
            }
        }
    }
}
