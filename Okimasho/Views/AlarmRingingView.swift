//
//  AlarmRingingView.swift
//  Okimasho
//
//  Created by Claude on 2025/12/20.
//

import SwiftUI
import AVFoundation
import AudioToolbox

struct AlarmRingingView: View {
    let alarm: Alarm
    var onStop: () -> Void

    @State private var isAnimating = false
    @State private var showScanner = false
    @State private var showEscape = false

    // 共有アラーム音プレーヤー
    @ObservedObject private var soundPlayer = AlarmSoundPlayer.shared

    var body: some View {
        ZStack {
            // 背景（パルスアニメーション）
            Color.red
                .opacity(isAnimating ? 0.3 : 0.1)
                .ignoresSafeArea()
                .animation(.easeInOut(duration: 0.5).repeatForever(autoreverses: true), value: isAnimating)

            VStack(spacing: 40) {
                Spacer()

                // ベルアイコン（揺れるアニメーション）
                Image(systemName: "bell.fill")
                    .font(.system(size: 80))
                    .foregroundColor(.red)
                    .rotationEffect(.degrees(isAnimating ? 15 : -15))
                    .animation(.easeInOut(duration: 0.2).repeatForever(autoreverses: true), value: isAnimating)

                // 時刻表示
                Text(alarm.timeString)
                    .font(.system(size: 72, weight: .light, design: .rounded))

                Text("アラーム")
                    .font(.title2)
                    .foregroundColor(.secondary)

                Spacer()

                // QRコードが登録されている場合
                if alarm.hasQRCode {
                    VStack(spacing: 20) {
                        Text("QR/バーコードをスキャンして解除")
                            .font(.headline)

                        Button(action: {
                            soundPlayer.pauseAlarm()
                            showScanner = true
                            Task {
                                await AlarmScheduler.shared.holdOff(appAlarmID: alarm.id, for: AlarmScheduler.scanTimeLimit)
                            }
                        }) {
                            HStack {
                                Image(systemName: "qrcode.viewfinder")
                                    .font(.system(size: 24))
                                Text("スキャンして解除")
                                    .font(.headline)
                            }
                            .foregroundColor(.white)
                            .frame(maxWidth: .infinity)
                            .padding()
                            .background(Color.blue)
                            .cornerRadius(16)
                        }
                        .padding(.horizontal, 40)

                        Button("QRが手元にない（緊急脱出）") {
                            showEscape = true
                        }
                        .font(.footnote)
                        .foregroundColor(.secondary)
                    }
                } else {
                    // QRコードが登録されていない場合は直接停止
                    Button(action: {
                        soundPlayer.stopAlarm()
                        onStop()
                    }) {
                        Text("アラームを停止")
                            .font(.headline)
                            .foregroundColor(.white)
                            .frame(maxWidth: .infinity)
                            .padding()
                            .background(Color.red)
                            .cornerRadius(16)
                    }
                    .padding(.horizontal, 40)
                }

                Spacer()
            }
        }
        .onAppear {
            isAnimating = true
            // 共有プレーヤーでアラーム開始（既に再生中なら何もしない）
            soundPlayer.startAlarm()
        }
        .onDisappear {
            // タスクキル時は音声のみ停止（通知は継続）
            soundPlayer.stopAlarm()
        }
        .sheet(isPresented: $showScanner, onDismiss: {
            // スキャナーが閉じたらアラーム再開（成功時以外）
            if soundPlayer.isPlaying {
                soundPlayer.resumeAlarm()
            }
        }) {
            CodeScannerView(
                isSetup: false,
                registeredCode: alarm.qrCode,
                timeLimit: AlarmScheduler.scanTimeLimit
            ) { code, _ in
                if code == alarm.qrCode {
                    soundPlayer.stopAlarm()
                    onStop()
                }
            }
        }
        // fullScreenCover だと下の画面の onDisappear が呼ばれて音が止まるので sheet にする
        .sheet(isPresented: $showEscape) {
            EmergencyEscapeView(alarm: alarm) {
                soundPlayer.stopAlarm()
                onStop()
            }
            .interactiveDismissDisabled()
        }
    }
}

// MARK: - 緊急脱出

/// 緊急脱出で入力させるランダムな文字列
struct EscapeCode {
    /// 文字数（入力に90秒ほどかかる量。実機で調整する）
    static let length = 60
    /// 使う文字（見間違えやすい 0 o 1 l i は除く）
    static let characters = Array("abcdefghjkmnpqrstuvwxyz23456789")

    let text: String

    static func random() -> EscapeCode {
        EscapeCode(text: String((0..<length).map { _ in characters.randomElement()! }))
    }

    /// 5文字ごとに区切った表示用の文字列
    var grouped: String {
        stride(from: 0, to: text.count, by: 5).map { start in
            let from = text.index(text.startIndex, offsetBy: start)
            let to = text.index(from, offsetBy: 5, limitedBy: text.endIndex) ?? text.endIndex
            return String(text[from..<to])
        }.joined(separator: " ")
    }

    /// 入力を比較用にそろえる（空白・改行を除いて小文字に）
    static func normalize(_ input: String) -> String {
        String(input.lowercased().filter { !$0.isWhitespace })
    }

    /// 先頭から何文字目まで正しく入力できているか
    func correctPrefixCount(_ input: String) -> Int {
        zip(Self.normalize(input), text).prefix { $0 == $1 }.count
    }

    func hasMistake(_ input: String) -> Bool {
        let normalized = Self.normalize(input)
        return correctPrefixCount(input) < min(normalized.count, text.count) || normalized.count > text.count
    }

    func isComplete(_ input: String) -> Bool {
        Self.normalize(input) == text
    }
}

/// QR が手元にないときに、長いランダム文字列を入力して止める画面。
/// 鳴動中（isRinging）は、入力中も録音（なければアラーム音）を鳴らし続け、追いかけを後ろ倒しする。
/// 起床前ロックの解除にも使う（そのときは音を鳴らさない）。
struct EmergencyEscapeView: View {
    let alarm: Alarm
    var isRinging: Bool = true
    var onEscape: () -> Void

    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var soundPlayer = AlarmSoundPlayer.shared

    @State private var code = EscapeCode.random()
    @State private var input = ""
    @State private var remainingTime = AlarmScheduler.escapeTimeLimit
    @State private var countdownTimer: Timer?
    @State private var isCompleted = false
    @FocusState private var isFocused: Bool

    private var limit: TimeInterval { AlarmScheduler.escapeTimeLimit }
    private var correctCount: Int { code.correctPrefixCount(input) }

    /// 再生できる録音があればその URL
    private var voiceURL: URL? {
        guard let url = alarm.voiceRecordingURL,
              FileManager.default.fileExists(atPath: url.path) else { return nil }
        return url
    }

    var body: some View {
        VStack(spacing: 20) {
            // 制限時間バー
            VStack(spacing: 4) {
                GeometryReader { geometry in
                    ZStack(alignment: .leading) {
                        Rectangle().fill(Color.gray.opacity(0.3)).frame(height: 4)
                        Rectangle()
                            .fill(remainingTime > 30 ? Color.orange : Color.red)
                            .frame(width: geometry.size.width * (remainingTime / limit), height: 4)
                            .animation(.linear(duration: 0.1), value: remainingTime)
                    }
                }
                .frame(height: 4)
                Text("残り \(Int(remainingTime))秒")
                    .font(.caption)
                    .foregroundColor(remainingTime > 30 ? .secondary : .red)
            }

            HStack {
                Button("やめる") { dismiss() }
                Spacer()
            }

            Text(isRinging ? "緊急脱出" : "ロックを解除")
                .font(.title.bold())
            Text(isRinging ? "下の文字を入力すると止まります（空白は入力しなくてOK）" : "下の文字を入力するとロックが外れます（空白は入力しなくてOK）")
                .font(.subheadline)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)

            Text(code.grouped)
                .font(.system(.title3, design: .monospaced))
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding()
                .background(Color.gray.opacity(0.1))
                .cornerRadius(12)
                .textSelection(.disabled)

            TextField("ここに入力", text: $input, axis: .vertical)
                .font(.system(.body, design: .monospaced))
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.asciiCapable)
                .focused($isFocused)
                .padding()
                .overlay(
                    RoundedRectangle(cornerRadius: 12)
                        .stroke(code.hasMistake(input) ? Color.red : Color.gray.opacity(0.4), lineWidth: 2)
                )

            HStack {
                Text("\(correctCount) / \(EscapeCode.length) 文字")
                    .font(.headline)
                Spacer()
                if code.hasMistake(input) {
                    Text("間違いがあります")
                        .font(.subheadline)
                        .foregroundColor(.red)
                }
            }

            Spacer()
        }
        .padding()
        .onChange(of: input) { _, newValue in
            guard !isCompleted, code.isComplete(newValue) else { return }
            isCompleted = true
            print("🚪 緊急脱出: 入力完了")
            countdownTimer?.invalidate()
            onEscape()
            dismiss()
        }
        .onAppear {
            print("🚪 緊急脱出: 開始（鳴動中=\(isRinging), 録音=\(voiceURL?.lastPathComponent ?? "なし")）")
            isFocused = true
            if isRinging {
                soundPlayer.switchSound(to: voiceURL)
                Task {
                    await AlarmScheduler.shared.holdOff(appAlarmID: alarm.id, for: limit)
                }
            }
            countdownTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { _ in
                if remainingTime > 0 {
                    remainingTime -= 1
                } else {
                    print("🚪 緊急脱出: 時間切れ")
                    countdownTimer?.invalidate()
                    dismiss()
                }
            }
        }
        .onDisappear {
            countdownTimer?.invalidate()
            countdownTimer = nil
            if isRinging, !isCompleted {
                // やめた・時間切れ → アラーム音に戻す
                soundPlayer.switchSound(to: nil)
            }
        }
    }
}

// MARK: - 起床前ロックの解除

/// 起床前ロック中のアラームを変更する前に出す画面。QR のスキャンか緊急脱出でロックを外す。
struct LockUnlockView: View {
    let alarm: Alarm
    var onUnlock: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var showScanner = false
    @State private var showEscape = false
    /// QR か緊急脱出に成功したか（子の画面が閉じきってから、この画面も閉じる）
    @State private var isUnlocked = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 24) {
                Image(systemName: "lock.fill")
                    .font(.system(size: 56))
                    .foregroundColor(.orange)
                    .padding(.top, 32)

                Text("起床前ロック中")
                    .font(.title2.bold())

                Text("\(alarm.timeString) のアラームが近いので、オフ・削除・変更するには\(alarm.hasQRCode ? "QRのスキャンか" : "")緊急脱出が必要です。\n二度寝を防ぐための仕組みです。")
                    .font(.subheadline)
                    .foregroundColor(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24)

                Spacer()

                VStack(spacing: 12) {
                    if alarm.hasQRCode {
                        Button {
                            showScanner = true
                        } label: {
                            Label("QRをスキャンして解除", systemImage: "qrcode.viewfinder")
                                .font(.headline)
                                .foregroundColor(.white)
                                .frame(maxWidth: .infinity)
                                .padding()
                                .background(Color.blue)
                                .cornerRadius(16)
                        }
                    }
                    Button {
                        showEscape = true
                    } label: {
                        Text("緊急脱出（\(EscapeCode.length)文字を入力）")
                            .font(alarm.hasQRCode ? .subheadline : .headline)
                            .foregroundColor(alarm.hasQRCode ? .secondary : .white)
                            .frame(maxWidth: .infinity)
                            .padding()
                            .background(alarm.hasQRCode ? Color.clear : Color.orange)
                            .cornerRadius(16)
                    }
                }
                .padding(.horizontal, 32)
                .padding(.bottom, 32)
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("やめる") { dismiss() }
                }
            }
        }
        .sheet(isPresented: $showScanner, onDismiss: finishIfUnlocked) {
            CodeScannerView(isSetup: false, registeredCode: alarm.qrCode, timeLimit: nil) { code, _ in
                if code == alarm.qrCode {
                    print("🔓 起床前ロック: QR で解除")
                    isUnlocked = true
                }
            }
        }
        .sheet(isPresented: $showEscape, onDismiss: finishIfUnlocked) {
            EmergencyEscapeView(alarm: alarm, isRinging: false) {
                print("🔓 起床前ロック: 緊急脱出で解除")
                isUnlocked = true
            }
            .interactiveDismissDisabled()
        }
    }

    private func finishIfUnlocked() {
        guard isUnlocked else { return }
        onUnlock()
        dismiss()
    }
}

#Preview {
    AlarmRingingView(
        alarm: Alarm(time: Date(), isEnabled: true, qrCode: "test")
    ) {
        print("Stopped")
    }
}
