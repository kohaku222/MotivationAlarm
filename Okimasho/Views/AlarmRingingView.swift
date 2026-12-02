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
            // 背景。下のアラーム一覧が透けないよう、不透明な地の上に赤を重ねる
            Color(.systemBackground)
                .ignoresSafeArea()
            // パルスアニメーション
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

                        Button("コードが手元にない（緊急脱出）") {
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
            soundPlayer.startAlarm(sound: alarm.sound)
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

/// 緊急脱出の「音が鳴るまで」の時間。正しく入力が進むたびに戻る。
/// 間違えた・消した（正しい文字数が一番進んだところを超えない）ときは戻らないので、適当に打ち続けて黙らせることはできない。
struct EscapeQuietWindow {
    let limit: TimeInterval
    private(set) var deadline: Date
    /// これまでに一番進んだ正しい文字数
    private(set) var bestCount = 0

    init(limit: TimeInterval, start: Date) {
        self.limit = limit
        deadline = start.addingTimeInterval(limit)
    }

    /// 正しい文字数が一番進んだところを超えたら、静かな時間を戻して true を返す
    mutating func registerProgress(correctCount: Int, at now: Date) -> Bool {
        guard correctCount > bestCount else { return false }
        bestCount = correctCount
        deadline = now.addingTimeInterval(limit)
        return true
    }

    func remaining(at now: Date) -> TimeInterval {
        max(0, deadline.timeIntervalSince(now))
    }

    func isExpired(at now: Date) -> Bool {
        remaining(at: now) <= 0
    }
}

/// QR が手元にないときに、長いランダム文字列を入力して止める画面。
/// 鳴動中（isRinging）は、開いたら音を止める。正しく入力が進むたびに「音が鳴るまで」のカウントダウンが戻り、
/// 手が止まって時間切れになると録音（なければアラーム音）が鳴る。また正しく進めば止まる。
/// 起床前ロックの解除にも使う（そのときは音を鳴らさず、時間の制限もない）。
struct EmergencyEscapeView: View {
    let alarm: Alarm
    var isRinging: Bool = true
    var onEscape: () -> Void

    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var soundPlayer = AlarmSoundPlayer.shared

    @State private var code = EscapeCode.random()
    @State private var input = ""
    @State private var quiet = EscapeQuietWindow(limit: AlarmScheduler.escapeQuietTime, start: Date())
    @State private var now = Date()
    /// 時間切れで音が鳴っているか
    @State private var isSounding = false
    /// AlarmKit の追いかけをいつまで後ろ倒ししてあるか
    @State private var heldUntil = Date.distantPast
    @State private var tickTimer: Timer?
    @State private var isCompleted = false
    @FocusState private var isFocused: Bool

    private var correctCount: Int { code.correctPrefixCount(input) }
    private var remaining: TimeInterval { quiet.remaining(at: now) }

    /// 再生できる録音があればその URL
    private var voiceURL: URL? {
        guard let url = alarm.voiceRecordingURL,
              FileManager.default.fileExists(atPath: url.path) else { return nil }
        return url
    }

    var body: some View {
        VStack(spacing: 20) {
            if isRinging {
                quietBar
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
            guard !isCompleted else { return }
            if code.isComplete(newValue) {
                isCompleted = true
                print("🚪 緊急脱出: 入力完了")
                tickTimer?.invalidate()
                onEscape()
                dismiss()
                return
            }
            guard isRinging else { return }
            let current = Date()
            if quiet.registerProgress(correctCount: code.correctPrefixCount(newValue), at: current) {
                now = current
                if isSounding {
                    print("🚪 緊急脱出: 入力が進んだので音を止める")
                }
                silence()
                extendHoldIfNeeded()
            }
        }
        .onAppear {
            print("🚪 緊急脱出: 開始（鳴動中=\(isRinging), 録音=\(voiceURL?.lastPathComponent ?? "なし")）")
            isFocused = true
            guard isRinging else { return }
            quiet = EscapeQuietWindow(limit: AlarmScheduler.escapeQuietTime, start: Date())
            now = Date()
            silence()
            extendHoldIfNeeded()
            tickTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { _ in
                now = Date()
                if !isSounding, quiet.isExpired(at: now) {
                    startSound()
                }
            }
        }
        .onDisappear {
            tickTimer?.invalidate()
            tickTimer = nil
            if isRinging, !isCompleted {
                // やめた → 解除画面に戻り、アラーム音を鳴らす
                print("🚪 緊急脱出: やめた → アラーム音に戻す")
                soundPlayer.switchSound(to: nil)
                soundPlayer.resumeAlarm()
            }
        }
    }

    /// 「音が鳴るまで あと N秒」のバー
    private var quietBar: some View {
        let isUrgent = isSounding || remaining <= 5
        return VStack(spacing: 4) {
            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    Rectangle().fill(Color.gray.opacity(0.3)).frame(height: 4)
                    Rectangle()
                        .fill(isUrgent ? Color.red : Color.orange)
                        .frame(width: geometry.size.width * (remaining / quiet.limit), height: 4)
                        .animation(.linear(duration: 0.5), value: remaining)
                }
            }
            .frame(height: 4)
            Text(isSounding
                 ? "音が鳴っています。入力を進めると止まります"
                 : "音が鳴るまで あと\(Int(remaining.rounded(.up)))秒（1文字進むと戻ります）")
                .font(.caption)
                .foregroundColor(isUrgent ? .red : .secondary)
        }
    }

    private func silence() {
        soundPlayer.pauseAlarm()
        isSounding = false
    }

    private func startSound() {
        print("🚪 緊急脱出: 入力が止まったので音を鳴らす（録音=\(voiceURL?.lastPathComponent ?? "なし")）")
        soundPlayer.switchSound(to: voiceURL)
        soundPlayer.resumeAlarm()
        isSounding = true
    }

    /// 入力中に AlarmKit の追いかけが割り込まないよう、残りが半分を切ったら後ろ倒しを延ばす。
    /// アプリを閉じられても、最後に延ばしたところから最大 escapeHoldChunk＋余裕 でまた鳴る。
    private func extendHoldIfNeeded() {
        let chunk = AlarmScheduler.escapeHoldChunk
        guard heldUntil.timeIntervalSinceNow < chunk / 2 else { return }
        heldUntil = Date().addingTimeInterval(chunk + AlarmScheduler.holdOffMargin)
        Task {
            await AlarmScheduler.shared.holdOff(appAlarmID: alarm.id, for: chunk)
        }
    }
}

// MARK: - 起床前ロックの解除

/// 起床前ロック中のアラーム（QR 付きのみ）を変更する前に出す画面。QR のスキャンか緊急脱出でロックを外す。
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

                Text("\(alarm.timeString) のアラームが近いので、オフ・削除・変更するには、登録したコードのスキャンか緊急脱出が必要です。\n二度寝を防ぐための仕組みです。")
                    .font(.subheadline)
                    .foregroundColor(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24)

                Spacer()

                VStack(spacing: 12) {
                    Button {
                        showScanner = true
                    } label: {
                        Label("コードをスキャンして解除", systemImage: "qrcode.viewfinder")
                            .font(.headline)
                            .foregroundColor(.white)
                            .frame(maxWidth: .infinity)
                            .padding()
                            .background(Color.blue)
                            .cornerRadius(16)
                    }
                    Button("コードが手元にない（緊急脱出・\(EscapeCode.length)文字を入力）") {
                        showEscape = true
                    }
                    .font(.footnote)
                    .foregroundColor(.secondary)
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
