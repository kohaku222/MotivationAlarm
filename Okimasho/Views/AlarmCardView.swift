//
//  AlarmCardView.swift
//  Okimasho
//
//  Created by Claude on 2025/12/20.
//

import SwiftUI

struct AlarmCardView: View {
    let alarm: Alarm
    /// 今の時刻（「あと何時間」の表示に使う。親が1分ごとに更新する）
    var now: Date = Date()
    /// 起床前ロック中か
    var isLocked: Bool = false
    var onToggle: () -> Void
    var onDelete: () -> Void
    var onRecordVoice: () -> Void
    var onSetupQR: () -> Void
    var onEditTime: () -> Void

    // 保存されたコード名を取得
    private var savedCodeName: String? {
        guard let qrCode = alarm.qrCode else { return nil }
        return SavedCodeStorage.shared.findCode(by: qrCode)?.name
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            // 上部: 時刻・くり返し と オン／オフ（カードのどこをタップしても編集画面が開く）
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(alarm.timeString)
                        .font(.system(size: 44, weight: alarm.isEnabled ? .medium : .light, design: .rounded))
                        .monospacedDigit()
                        .foregroundColor(alarm.isEnabled ? .primary : .secondary)

                    Text(subtitle)
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                }

                Spacer()

                Toggle("アラームのオン／オフ", isOn: Binding(
                    get: { alarm.isEnabled },
                    set: { _ in onToggle() }
                ))
                .labelsHidden()
                .tint(.blue)
            }

            // 状態: いつ鳴るか／オフで鳴らないか
            statusLine

            // 機能ボタン
            HStack(spacing: 12) {
                // 声を録音ボタン
                Button(action: onRecordVoice) {
                    HStack(spacing: 8) {
                        Image(systemName: "mic.fill")
                            .font(.system(size: 14))
                        Text(alarm.hasVoiceRecording ? "録音済み" : "声を録音")
                            .font(.subheadline)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(voiceIsActive ? Color.blue : Color.gray.opacity(0.1))
                    .foregroundColor(voiceIsActive ? .white : .primary)
                    .cornerRadius(10)
                    // 声はコード付きのアラームだけ。コードがないうちは薄く見せ、タップで理由を案内する
                    .opacity(alarm.hasQRCode ? 1 : 0.45)
                }

                // QRを登録ボタン
                Button(action: onSetupQR) {
                    HStack(spacing: 8) {
                        Image(systemName: "qrcode")
                            .font(.system(size: 14))
                        Text(qrButtonLabel)
                            .font(.subheadline)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(alarm.hasQRCode ? Color.blue : Color.gray.opacity(0.1))
                    .foregroundColor(alarm.hasQRCode ? .white : .primary)
                    .cornerRadius(10)
                }

                // 削除ボタン
                Button(action: onDelete) {
                    Image(systemName: isLocked ? "lock.fill" : "trash")
                        .font(.system(size: 16))
                        .foregroundColor(isLocked ? .orange : .red)
                        .padding(12)
                        .background((isLocked ? Color.orange : Color.red).opacity(0.1))
                        .cornerRadius(10)
                }
                .accessibilityLabel("削除")
            }

            // 使い方のヒント（どちらも任意）
            if let hint {
                Text(hint)
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
        }
        .padding(20)
        .background(
            RoundedRectangle(cornerRadius: 20)
                .fill(alarm.isEnabled ? Color(.systemBackground) : Color(.secondarySystemBackground))
                .shadow(color: .black.opacity(alarm.isEnabled ? 0.1 : 0), radius: 10, x: 0, y: 4)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 20)
                .stroke(borderColor, lineWidth: 2)
        )
        .opacity(alarm.isEnabled ? 1 : 0.6)
        .animation(.easeInOut(duration: 0.2), value: alarm.isEnabled)
        // ボタン・スイッチ以外の部分をタップしたら編集（中のボタンは自分の動作が優先される）
        .contentShape(RoundedRectangle(cornerRadius: 20))
        .onTapGesture(perform: onEditTime)
        .accessibilityAction(named: Text("編集"), onEditTime)
    }

    // MARK: - 部品

    @ViewBuilder
    private var statusLine: some View {
        if alarm.isEnabled, let next = alarm.nextFireDate(after: now) {
            let when = "\(Alarm.dayLabel(for: next, now: now)) \(alarm.timeString)に鳴ります（\(Alarm.countdownText(from: now, to: next))）"
            Label(isLocked ? "起床前ロック中・\(when)" : when,
                  systemImage: isLocked ? "lock.fill" : "bell.fill")
                .font(.footnote.weight(.semibold))
                .foregroundColor(isLocked ? .orange : .blue)
        } else {
            Label("オフ（鳴りません）", systemImage: "bell.slash.fill")
                .font(.footnote.weight(.semibold))
                .foregroundColor(.secondary)
        }
    }

    private var borderColor: Color {
        guard alarm.isEnabled else { return .clear }
        return isLocked ? .orange : .blue
    }

    /// 「毎日・朝の目覚まし」
    private var subtitle: String {
        [alarm.repeatDescription, alarm.label].compactMap { $0 }.joined(separator: "・")
    }

    // QRボタンのラベル
    private var qrButtonLabel: String {
        if let name = savedCodeName {
            return name
        } else if alarm.hasQRCode {
            return "コード設定済み"
        } else {
            return "QR・バーコード"
        }
    }

    /// 声が流れる状態か（コード付きで録音あり）
    private var voiceIsActive: Bool {
        alarm.hasQRCode && alarm.hasVoiceRecording
    }

    /// QR・録音はどちらも任意。足りないものの使いみちを案内する
    private var hint: String? {
        if !alarm.hasQRCode {
            return "QRコードかバーコード（洗剤や本など身近なものでOK）を登録すると、布団から出てスキャンしないと止まらなくなり、止めたあとに自分の声も流せます"
        } else if !alarm.hasVoiceRecording {
            return "声を録音すると、止めたあとに再生されます"
        }
        return nil
    }
}

#Preview {
    VStack(spacing: 20) {
        AlarmCardView(
            alarm: Alarm(time: Date().addingTimeInterval(1800), isEnabled: true),
            isLocked: true,
            onToggle: {},
            onDelete: {},
            onRecordVoice: {},
            onSetupQR: {},
            onEditTime: {}
        )

        AlarmCardView(
            alarm: Alarm(
                time: Date(),
                isEnabled: false,
                voiceRecordingURL: URL(string: "file://test"),
                qrCode: "test-qr",
                label: "朝の目覚まし",
                weekdays: Alarm.weekdaysOnly
            ),
            onToggle: {},
            onDelete: {},
            onRecordVoice: {},
            onSetupQR: {},
            onEditTime: {}
        )
    }
    .padding()
    .background(Color(.systemGray6))
}
